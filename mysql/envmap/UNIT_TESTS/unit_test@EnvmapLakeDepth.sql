-- MySQL envmap unit tests: lake_depth (script01_createTable.sql, 2026-12-21).
-- One PROCEDURE per test, own handler, own transaction, ROLLBACK.
SET NAMES utf8mb4;

DELIMITER //

-- ----------------------------------------------------------------
-- TEST 1: a contour is unique per (source, source id); a negative depth and a wrong kind are refused
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_01 //
CREATE PROCEDURE test_01()
BEGIN
    DECLARE v_dup INT DEFAULT 0;
    DECLARE v_neg INT DEFAULT 0;
    DECLARE v_kind INT DEFAULT 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 1 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    SET @ln = ST_GeomFromText('LINESTRING(-93.9 46.2, -93.8 46.3)', 4326, 'axis-order=long-lat');
    INSERT INTO lake_depth (depth_lake_ref, depth_country, depth_state, depth_kind, depth_m, depth_source, depth_source_id, depth_shape)
    VALUES ('48000200', 'US', 'MN', 'line', 6.10, 'MNDNR', 'zzt-1', @ln);
    BEGIN
        DECLARE CONTINUE HANDLER FOR 1062 SET v_dup = 1;
        INSERT INTO lake_depth (depth_country, depth_kind, depth_m, depth_source, depth_source_id, depth_shape)
        VALUES ('US', 'line', 6.10, 'MNDNR', 'zzt-1', @ln);
    END;
    BEGIN
        DECLARE CONTINUE HANDLER FOR 3819 SET v_neg = 1;
        INSERT INTO lake_depth (depth_country, depth_kind, depth_m, depth_source, depth_source_id, depth_shape)
        VALUES ('US', 'line', -1, 'MNDNR', 'zzt-2', @ln);
    END;
    BEGIN
        DECLARE CONTINUE HANDLER FOR 3819 SET v_kind = 1;
        INSERT INTO lake_depth (depth_country, depth_kind, depth_m, depth_source, depth_source_id, depth_shape)
        VALUES ('US', 'dot', 1, 'MNDNR', 'zzt-3', @ln);
    END;
    SELECT IF(v_dup = 1 AND v_neg = 1 AND v_kind = 1, 'TEST 1 PASS: source id unique, bad depth and kind refused',
                                                       'TEST 1 FAIL: lake_depth key or checks wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 2: depth_to_m below depth_m is refused; a band 3 m to 6 m is kept
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_02 //
CREATE PROCEDURE test_02()
BEGIN
    DECLARE v_bad INT DEFAULT 0;
    DECLARE v_ok INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 2 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    SET @pg = ST_GeomFromText('POLYGON((-93.9 46.2, -93.8 46.2, -93.8 46.3, -93.9 46.2))', 4326, 'axis-order=long-lat');
    INSERT INTO lake_depth (depth_country, depth_kind, depth_m, depth_to_m, depth_source, depth_source_id, depth_shape)
    VALUES ('US', 'area', 3, 6, 'MNDNR', 'zzt-4', @pg);
    BEGIN
        DECLARE CONTINUE HANDLER FOR 3819 SET v_bad = 1;
        INSERT INTO lake_depth (depth_country, depth_kind, depth_m, depth_to_m, depth_source, depth_source_id, depth_shape)
        VALUES ('US', 'area', 6, 3, 'MNDNR', 'zzt-5', @pg);
    END;
    SELECT COUNT(*) INTO v_ok FROM lake_depth WHERE depth_source_id = 'zzt-4' AND depth_to_m = 6;
    SELECT IF(v_bad = 1 AND v_ok = 1, 'TEST 2 PASS: band 3-6 m kept, 6-3 m refused',
                                      'TEST 2 FAIL: depth_to_m check wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 3: contours of one lake come back by lake_id in depth order; a point lookup finds the area
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_03 //
CREATE PROCEDURE test_03()
BEGIN
    DECLARE v_first DECIMAL(7,2);
    DECLARE v_in INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 3 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    SET @id = '00000000-0000-7000-8000-00000000zzt3';
    INSERT INTO lake_depth (lake_id, depth_country, depth_kind, depth_m, depth_source, depth_source_id, depth_shape) VALUES
      (@id, 'US', 'line', 9.14, 'MNDNR', 'zzt-6', ST_GeomFromText('LINESTRING(-93.9 46.2, -93.8 46.3)', 4326, 'axis-order=long-lat')),
      (@id, 'US', 'line', 3.05, 'MNDNR', 'zzt-7', ST_GeomFromText('LINESTRING(-93.9 46.21, -93.8 46.31)', 4326, 'axis-order=long-lat'));
    SELECT depth_m INTO v_first FROM lake_depth WHERE lake_id = @id ORDER BY depth_m LIMIT 1;
    INSERT INTO lake_depth (depth_country, depth_kind, depth_m, depth_source, depth_source_id, depth_shape)
    VALUES ('US', 'area', 0, 'MNDNR', 'zzt-8',
            ST_GeomFromText('POLYGON((-93 46, -92.9 46, -92.9 46.1, -93 46.1, -93 46))', 4326, 'axis-order=long-lat'));
    SELECT COUNT(*) INTO v_in FROM lake_depth WHERE depth_source_id = 'zzt-8'
       AND ST_Contains(depth_shape, ST_GeomFromText('POINT(-92.95 46.05)', 4326, 'axis-order=long-lat'));
    SELECT IF(v_first = 3.05 AND v_in = 1, 'TEST 3 PASS: shallowest contour first, point lookup finds area',
                                           'TEST 3 FAIL: lake_depth lookup wrong') AS message;
    ROLLBACK;
END //

DELIMITER ;

CALL test_01();
CALL test_02();
CALL test_03();
DROP PROCEDURE IF EXISTS test_01;
DROP PROCEDURE IF EXISTS test_02;
DROP PROCEDURE IF EXISTS test_03;
