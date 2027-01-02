-- envdata/deploy_water_forecast.sql: adds the water forecast objects to an EXISTING envdata database.
-- Same text as in script01_createTable.sql, script01_createView.sql and script02_Proc.sql (the sources). Rerunnable.
-- envdata replicates both ways between CTRL and the droplet: applied on one, it appears on the other. Run it with
-- envdata as the default database: mysql ... envdata < deploy_water_forecast.sql
SET NAMES utf8mb4;

-- ------------------------------------------------------------------------------------------------------------
-- water_forecast: the 7-day forecast of daily mean discharge (m3/s) and water level (m) per station, one row per
-- issue and target day (new, 2026-12-28; written by ml-water, the FISHFIND model service, efr-ml-water).
--   issue_dt   the last observed day the forecast starts from; dt = issue_dt + lead_day (1..7)
--   dt         a LOCAL STANDARD day (UTC-5, districts 05: UTC-6), unlike water_reading_day's UTC days
--   lo / hi    90% interval from the model's calibration period
--   skill      the model's day-7 test skill against "no change" (<= 0: no better than the last observation)
--   observed   the measured daily mean, filled in once the target day is over
-- Kept 90 days (sp_clean_old_water_forecast). ml-water is the only writer.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS water_forecast
(
    station_id     INT                         NOT NULL,
    param          ENUM('discharge', 'level')  NOT NULL,
    issue_dt       DATE                        NOT NULL,
    dt             DATE                        NOT NULL,
    lead_day       TINYINT                     NOT NULL,
    value          DOUBLE                      NOT NULL,
    lo             DOUBLE                      NULL,
    hi             DOUBLE                      NULL,
    skill          DOUBLE                      NULL,
    observed       DOUBLE                      NULL,
    model_version  VARCHAR(16)                 NOT NULL,
    stamp          DATETIME                    NOT NULL,
    CONSTRAINT pk_water_forecast PRIMARY KEY (station_id, param, dt, issue_dt),
    INDEX ix_water_forecast_dt (dt),
    CONSTRAINT fk_water_forecast_station FOREIGN KEY (station_id) REFERENCES station (station_id) ON DELETE CASCADE
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- v_water_forecast_issue: every kept forecast with its observed value, for scoring by lead day.
-- Called by: operations (accuracy checks).
-- ------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_water_forecast_issue AS
SELECT f.station_id AS sid, s.mli, f.param, f.issue_dt, f.dt, f.lead_day, f.value, f.lo, f.hi, f.skill, f.observed
     , f.model_version, f.stamp
  FROM water_forecast f
  JOIN station s ON s.station_id = f.station_id;

-- ------------------------------------------------------------------------------------------------------------
-- v_water_forecast_day: per station, day and parameter, the NEWEST forecast. discharge m3/s, level m, local standard
-- days. The caller filters WHERE sid = ? AND dt BETWEEN ? AND ? (a primary-key range).
-- Called by: no application yet (meant for env_service's forecast plot).
-- ------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_water_forecast_day AS
SELECT f.station_id AS sid, f.dt, f.param, f.issue_dt, f.lead_day, f.value, f.lo, f.hi, f.skill, f.observed
     , f.model_version, f.stamp
  FROM water_forecast f
 WHERE NOT EXISTS (SELECT 1 FROM water_forecast n
                    WHERE n.station_id = f.station_id AND n.param = f.param AND n.dt = f.dt AND n.issue_dt > f.issue_dt);

DELIMITER //

-- ============================================================================================================
-- Water forecast (FISHFIND model)
-- ============================================================================================================

-- Inserts or updates one station's forecast of one parameter for one issue day.
-- p_param: discharge (m3/s) or level (m). p_rows = [{"d":"2026-12-29","v":12.3,"lo":10.1,"hi":14.5}, ...], d = the
-- target day (after p_issue_dt). A repeated run of the same issue day overwrites its values and keeps `observed`.
-- p_count = rows received.
-- Called by: ml-water (Rust, efr-ml-water) src/db.rs save_forecast.
DROP PROCEDURE IF EXISTS sp_water_forecast_save //
CREATE PROCEDURE sp_water_forecast_save(IN p_mli VARCHAR(64), IN p_param VARCHAR(16), IN p_issue_dt DATE,
                                        IN p_model_version VARCHAR(16), IN p_skill DOUBLE, IN p_rows JSON,
                                        OUT p_count INT)
BEGIN
    DECLARE v_sid INT;
    SELECT station_id INTO v_sid FROM station WHERE mli = p_mli;
    IF v_sid IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'sp_water_forecast_save: unknown station mli';
    END IF;
    SET p_count = COALESCE(JSON_LENGTH(p_rows), 0);

    INSERT INTO water_forecast (station_id, param, issue_dt, dt, lead_day, value, lo, hi, skill, model_version, stamp)
    SELECT * FROM (
        SELECT v_sid AS sid, p_param AS param, p_issue_dt AS issue_dt, j.d AS dt, DATEDIFF(j.d, p_issue_dt) AS lead_day,
               j.v AS value, j.lo, j.hi, p_skill AS skill, p_model_version AS model_version, UTC_TIMESTAMP() AS stamp
          FROM JSON_TABLE(p_rows, '$[*]' COLUMNS (
                   d  DATE   PATH '$.d',
                   v  DOUBLE PATH '$.v',
                   lo DOUBLE PATH '$.lo',
                   hi DOUBLE PATH '$.hi')) j
         WHERE j.d > p_issue_dt AND j.v IS NOT NULL
    ) AS src
    ON DUPLICATE KEY UPDATE
        lead_day = src.lead_day, value = src.value, lo = src.lo, hi = src.hi, skill = src.skill,
        model_version = src.model_version, stamp = src.stamp;
END //

-- Writes the measured daily means next to the forecasts of those days (every issue). Days without a forecast, and
-- values already equal, are left alone. p_rows = [{"d":"2026-12-27","v":11.9}, ...]. p_count = rows changed.
-- Called by: ml-water (Rust, efr-ml-water) src/db.rs save_observed.
DROP PROCEDURE IF EXISTS sp_water_forecast_observe //
CREATE PROCEDURE sp_water_forecast_observe(IN p_mli VARCHAR(64), IN p_param VARCHAR(16), IN p_rows JSON, OUT p_count INT)
BEGIN
    DECLARE v_sid INT;
    SELECT station_id INTO v_sid FROM station WHERE mli = p_mli;
    IF v_sid IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'sp_water_forecast_observe: unknown station mli';
    END IF;

    UPDATE water_forecast f
      JOIN JSON_TABLE(p_rows, '$[*]' COLUMNS (d DATE PATH '$.d', v DOUBLE PATH '$.v')) j ON j.d = f.dt
       SET f.observed = j.v
     WHERE f.station_id = v_sid AND f.param = p_param AND j.v IS NOT NULL AND NOT (f.observed <=> j.v);
    SET p_count = ROW_COUNT();
END //

-- Deletes forecasts of days older than p_days_back days (NULL = 90).
-- Called by: ml-water (Rust, efr-ml-water) src/db.rs clean, after every run.
DROP PROCEDURE IF EXISTS sp_clean_old_water_forecast //
CREATE PROCEDURE sp_clean_old_water_forecast(IN p_days_back INT)
BEGIN
    DELETE FROM water_forecast WHERE dt < UTC_DATE() - INTERVAL COALESCE(p_days_back, 90) DAY;
END //

DELIMITER ;
