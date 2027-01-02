-- MySQL envdata unit tests: water forecasts (sp_water_forecast_save / _observe, sp_clean_old_water_forecast and the
-- views v_water_forecast_day / v_water_forecast_issue). One procedure per test, each rolled back.
SET NAMES utf8mb4;

DELIMITER //

DROP PROCEDURE IF EXISTS t_station //
CREATE PROCEDURE t_station()
BEGIN
    INSERT INTO station (station_id, mli, ws_id, country, lat, lon, loc_name, master_stamp, mirror_stamp)
    VALUES (90001, 'F01', UUID(), 'CA', 45, -79, 'test', UTC_TIMESTAMP(), UTC_TIMESTAMP());
END //

-- TEST 1: a forecast is stored with its lead days
DROP PROCEDURE IF EXISTS test_01 //
CREATE PROCEDURE test_01()
BEGIN
    DECLARE v_n INT;
    DECLARE v_txt VARCHAR(200);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 1 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL t_station();
    CALL sp_water_forecast_save('F01', 'discharge', '2026-12-27', 'v1', 0.2,
         '[{"d":"2026-12-28","v":10.5,"lo":9,"hi":12},{"d":"2026-12-29","v":11,"lo":null,"hi":null}]', v_n);
    SELECT GROUP_CONCAT(CONCAT_WS('/', lead_day, value, lo, hi) ORDER BY dt) INTO v_txt
      FROM v_water_forecast_issue WHERE mli = 'F01' AND param = 'discharge';
    SELECT IF(v_n = 2 AND v_txt = '1/10.5/9/12,2/11', 'TEST 1 PASS: forecast stored with lead days and interval',
                                                      'TEST 1 FAIL: forecast rows are wrong') AS message;
    ROLLBACK;
END //

-- TEST 2: the same issue day again updates the rows and keeps the observed value
DROP PROCEDURE IF EXISTS test_02 //
CREATE PROCEDURE test_02()
BEGIN
    DECLARE v_n INT;
    DECLARE v_txt VARCHAR(200);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 2 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL t_station();
    CALL sp_water_forecast_save('F01', 'level', '2026-12-27', 'v1', NULL, '[{"d":"2026-12-28","v":1.5}]', v_n);
    CALL sp_water_forecast_observe('F01', 'level', '[{"d":"2026-12-28","v":1.4}]', v_n);
    CALL sp_water_forecast_save('F01', 'level', '2026-12-27', 'v2', NULL, '[{"d":"2026-12-28","v":1.6}]', v_n);
    SELECT GROUP_CONCAT(CONCAT_WS('/', value, observed, model_version)) INTO v_txt FROM v_water_forecast_issue WHERE mli = 'F01';
    SELECT IF(v_txt = '1.6/1.4/v2', 'TEST 2 PASS: a rerun updates the row and keeps observed',
                                    'TEST 2 FAIL: rerun duplicated or lost data') AS message;
    ROLLBACK;
END //

-- TEST 3: v_water_forecast_day shows only the newest issue per day, separately for each parameter
DROP PROCEDURE IF EXISTS test_03 //
CREATE PROCEDURE test_03()
BEGIN
    DECLARE v_n INT;
    DECLARE v_txt VARCHAR(200);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 3 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL t_station();
    CALL sp_water_forecast_save('F01', 'discharge', '2026-12-26', 'v1', NULL, '[{"d":"2026-12-27","v":1},{"d":"2026-12-28","v":2}]', v_n);
    CALL sp_water_forecast_save('F01', 'discharge', '2026-12-27', 'v1', NULL, '[{"d":"2026-12-28","v":3}]', v_n);
    CALL sp_water_forecast_save('F01', 'level', '2026-12-26', 'v1', NULL, '[{"d":"2026-12-28","v":9}]', v_n);
    SELECT GROUP_CONCAT(CONCAT_WS('/', param, value) ORDER BY param, dt) INTO v_txt FROM v_water_forecast_day WHERE sid = 90001;
    SELECT IF(v_txt = 'discharge/1,discharge/3,level/9', 'TEST 3 PASS: only the newest issue per day and parameter',
                                                         'TEST 3 FAIL: view shows the wrong issue') AS message;
    ROLLBACK;
END //

-- TEST 4: observe fills every issue of a day, ignores days without a forecast, and a repeat changes nothing
DROP PROCEDURE IF EXISTS test_04 //
CREATE PROCEDURE test_04()
BEGIN
    DECLARE v_n INT;
    DECLARE v_a INT;
    DECLARE v_b INT;
    DECLARE v_rows INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 4 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL t_station();
    CALL sp_water_forecast_save('F01', 'discharge', '2026-12-26', 'v1', NULL, '[{"d":"2026-12-28","v":2}]', v_n);
    CALL sp_water_forecast_save('F01', 'discharge', '2026-12-27', 'v1', NULL, '[{"d":"2026-12-28","v":3}]', v_n);
    CALL sp_water_forecast_observe('F01', 'discharge', '[{"d":"2026-12-28","v":2.5},{"d":"2026-12-20","v":7}]', v_a);
    CALL sp_water_forecast_observe('F01', 'discharge', '[{"d":"2026-12-28","v":2.5}]', v_b);
    SELECT COUNT(*) INTO v_rows FROM v_water_forecast_issue WHERE mli = 'F01' AND observed = 2.5;
    SELECT IF(v_a = 2 AND v_b = 0 AND v_rows = 2, 'TEST 4 PASS: observed reaches every issue once',
                                                  'TEST 4 FAIL: observed values are wrong') AS message;
    ROLLBACK;
END //

-- TEST 5: an unknown station is refused
DROP PROCEDURE IF EXISTS test_05 //
CREATE PROCEDURE test_05()
BEGIN
    DECLARE v_n INT;
    DECLARE EXIT HANDLER FOR SQLSTATE '45000' SELECT 'TEST 5 PASS: unknown station refused' AS message;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION SELECT 'TEST 5 FAIL: unexpected SQL error' AS message;
    CALL sp_water_forecast_save('NOPE', 'level', '2026-12-27', 'v1', NULL, '[{"d":"2026-12-28","v":1}]', v_n);
    SELECT 'TEST 5 FAIL: unknown station accepted' AS message;
END //

-- TEST 6: clean keeps 90 days
DROP PROCEDURE IF EXISTS test_06 //
CREATE PROCEDURE test_06()
BEGIN
    DECLARE v_n INT;
    DECLARE v_txt VARCHAR(200);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 6 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL t_station();
    CALL sp_water_forecast_save('F01', 'level', UTC_DATE() - INTERVAL 92 DAY, 'v1', NULL,
         JSON_ARRAY(JSON_OBJECT('d', UTC_DATE() - INTERVAL 91 DAY, 'v', 1), JSON_OBJECT('d', UTC_DATE() - INTERVAL 90 DAY, 'v', 2)), v_n);
    CALL sp_clean_old_water_forecast(NULL);
    SELECT GROUP_CONCAT(value) INTO v_txt FROM v_water_forecast_issue WHERE mli = 'F01';
    SELECT IF(v_txt = '2', 'TEST 6 PASS: forecasts older than 90 days deleted',
                           'TEST 6 FAIL: clean removed the wrong rows') AS message;
    ROLLBACK;
END //

DELIMITER ;

CALL test_01();
CALL test_02();
CALL test_03();
CALL test_04();
CALL test_05();
CALL test_06();

DROP PROCEDURE test_01;
DROP PROCEDURE test_02;
DROP PROCEDURE test_03;
DROP PROCEDURE test_04;
DROP PROCEDURE test_05;
DROP PROCEDURE test_06;
DROP PROCEDURE t_station;
