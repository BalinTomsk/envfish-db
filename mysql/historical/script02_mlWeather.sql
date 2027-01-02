-- historical: weather of the ML forecast points (ml-water, efr-ml-water), new 2026-12-31.
-- A "point" is not a gauge: the station's own grid point (W0), a second point (W2) and the basin rain sampling points,
-- all keyed by the gauge's mli. Kept for good, like the rest of historical. CTRL only: the replication filter does not
-- carry `historical`. Only views and procedures are used by the service, never a table. Rerunnable.
SET SESSION sql_log_bin = 0;
CREATE DATABASE IF NOT EXISTS historical CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE historical;

-- One local day per point, newest download wins. Points other than W0 have precipitation, pressure and, for W2, no more.
CREATE TABLE IF NOT EXISTS ml_weather_day
(
    mli              VARCHAR(64) NOT NULL,
    point            VARCHAR(48) NOT NULL,
    dt               DATE        NOT NULL,
    precip_mm        DOUBLE      NULL,
    msl_hpa          DOUBLE      NULL,
    temperature_c    DOUBLE      NULL,
    rain_mm          DOUBLE      NULL,
    et0_mm           DOUBLE      NULL,
    radiation_mj_m2  DOUBLE      NULL,
    soil_moisture    DOUBLE      NULL,
    msl_min_hpa      DOUBLE      NULL,
    msl_max_hpa      DOUBLE      NULL,
    surface_hpa      DOUBLE      NULL,
    source           VARCHAR(32) NOT NULL,
    stamp            DATETIME    NOT NULL,
    PRIMARY KEY (mli, point, dt)
) DATA DIRECTORY = '/var/lib/mysql-historical';

-- The forecast of one run (12 UTC of issue_dt) for the following days; every issue day is kept.
CREATE TABLE IF NOT EXISTS ml_weather_forecast
(
    mli        VARCHAR(64) NOT NULL,
    point      VARCHAR(48) NOT NULL,
    issue_dt   DATE        NOT NULL,
    dt         DATE        NOT NULL,
    precip_mm  DOUBLE      NULL,
    msl_hpa    DOUBLE      NULL,
    model      VARCHAR(32) NOT NULL,
    stamp      DATETIME    NOT NULL,
    PRIMARY KEY (mli, point, issue_dt, dt)
) DATA DIRECTORY = '/var/lib/mysql-historical';

-- Called by: ml-water src/db.rs weather_days. The caller filters WHERE mli = ? AND dt >= ?.
CREATE OR REPLACE VIEW v_ml_weather_day AS
SELECT mli, point, dt, precip_mm, msl_hpa, temperature_c, rain_mm, et0_mm, radiation_mj_m2, soil_moisture
     , msl_min_hpa, msl_max_hpa, surface_hpa, source, stamp
  FROM ml_weather_day;

CREATE OR REPLACE VIEW v_ml_weather_forecast AS
SELECT mli, point, issue_dt, dt, precip_mm, msl_hpa, model, stamp
  FROM ml_weather_forecast;

DELIMITER //

-- p_rows = [{"d":"2026-12-29","precip":1.2,"msl":1018,"temp":..,"rain":..,"et0":..,"rad":..,"soil":..,"msl_min":..,
-- "msl_max":..,"sp":..}, ...]; a JSON null stays NULL. Inserts or replaces by (mli, point, d). p_count = rows received.
-- Called by: ml-water src/db.rs save_weather_days.
DROP PROCEDURE IF EXISTS sp_ml_weather_day_save //
CREATE PROCEDURE sp_ml_weather_day_save(IN p_mli VARCHAR(64), IN p_point VARCHAR(48), IN p_source VARCHAR(32),
                                        IN p_rows JSON, OUT p_count INT)
BEGIN
    SET p_count = COALESCE(JSON_LENGTH(p_rows), 0);
    INSERT INTO ml_weather_day (mli, point, dt, precip_mm, msl_hpa, temperature_c, rain_mm, et0_mm, radiation_mj_m2,
                                soil_moisture, msl_min_hpa, msl_max_hpa, surface_hpa, source, stamp)
    SELECT p_mli, p_point, j.d, j.precip, j.msl, j.temp, j.rain, j.et0, j.rad, j.soil, j.msl_min, j.msl_max, j.sp,
           p_source, UTC_TIMESTAMP()
      FROM JSON_TABLE(p_rows, '$[*]' COLUMNS (
               d DATE PATH '$.d', precip DOUBLE PATH '$.precip', msl DOUBLE PATH '$.msl', temp DOUBLE PATH '$.temp',
               rain DOUBLE PATH '$.rain', et0 DOUBLE PATH '$.et0', rad DOUBLE PATH '$.rad', soil DOUBLE PATH '$.soil',
               msl_min DOUBLE PATH '$.msl_min', msl_max DOUBLE PATH '$.msl_max', sp DOUBLE PATH '$.sp')) AS j
    ON DUPLICATE KEY UPDATE precip_mm = j.precip, msl_hpa = j.msl, temperature_c = j.temp, rain_mm = j.rain,
                            et0_mm = j.et0, radiation_mj_m2 = j.rad, soil_moisture = j.soil, msl_min_hpa = j.msl_min,
                            msl_max_hpa = j.msl_max, surface_hpa = j.sp, source = p_source, stamp = UTC_TIMESTAMP();
END //

-- p_rows as above; only d, precip and msl are used. Called by: ml-water src/db.rs save_weather_forecast.
DROP PROCEDURE IF EXISTS sp_ml_weather_forecast_save //
CREATE PROCEDURE sp_ml_weather_forecast_save(IN p_mli VARCHAR(64), IN p_point VARCHAR(48), IN p_issue_dt DATE,
                                             IN p_model VARCHAR(32), IN p_rows JSON, OUT p_count INT)
BEGIN
    SET p_count = COALESCE(JSON_LENGTH(p_rows), 0);
    INSERT INTO ml_weather_forecast (mli, point, issue_dt, dt, precip_mm, msl_hpa, model, stamp)
    SELECT p_mli, p_point, p_issue_dt, j.d, j.precip, j.msl, p_model, UTC_TIMESTAMP()
      FROM JSON_TABLE(p_rows, '$[*]' COLUMNS (
               d DATE PATH '$.d', precip DOUBLE PATH '$.precip', msl DOUBLE PATH '$.msl')) AS j
    ON DUPLICATE KEY UPDATE precip_mm = j.precip, msl_hpa = j.msl, model = p_model, stamp = UTC_TIMESTAMP();
END //

DELIMITER ;
