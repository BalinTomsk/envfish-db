-- MySQL envmap unit tests: park (script01_createTable.sql, 2026-12-14; the NHDPlus / WBD tests moved to geomap).
-- One PROCEDURE per test, own handler, own transaction, ROLLBACK.
SET NAMES utf8mb4;

DELIMITER //

-- ----------------------------------------------------------------
-- TEST 1: park is unique per (source, source id); an unknown IUCN category is refused
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_01 //
CREATE PROCEDURE test_01()
BEGIN
    DECLARE v_dup INT DEFAULT 0;
    DECLARE v_refused INT DEFAULT 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 1 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    SET @sq = ST_GeomFromText('POLYGON((-79.3 45.4, -79.1 45.4, -79.1 45.6, -79.3 45.6, -79.3 45.4))', 4326, 'axis-order=long-lat');
    INSERT INTO park (park_country, park_state, park_name, park_level, park_iucn, park_source, park_source_id, park_shape)
    VALUES ('CA', 'ON', 'Test Provincial Park', 'state', 'II', 'CPCAD', 'zzt-1', @sq);
    BEGIN
        DECLARE CONTINUE HANDLER FOR 1062 SET v_dup = 1;
        INSERT INTO park (park_country, park_name, park_source, park_source_id, park_shape)
        VALUES ('CA', 'Test Provincial Park copy', 'CPCAD', 'zzt-1', @sq);
    END;
    BEGIN
        DECLARE CONTINUE HANDLER FOR 3819 SET v_refused = 1;
        INSERT INTO park (park_country, park_name, park_iucn, park_source, park_source_id, park_shape)
        VALUES ('CA', 'Test Bad Park', 'VII', 'CPCAD', 'zzt-2', @sq);
    END;
    SELECT IF(v_dup = 1 AND v_refused = 1, 'TEST 1 PASS: park source id unique, IUCN VII refused',
                                           'TEST 1 FAIL: UK_park_source or CK_park_iucn wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 2: a point inside a park finds it, a point outside does not
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_02 //
CREATE PROCEDURE test_02()
BEGIN
    DECLARE v_in INT;
    DECLARE v_out INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 2 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO park (park_country, park_state, park_name, park_level, park_source, park_source_id, park_shape)
    VALUES ('US', 'MT', 'Test National Park', 'federal', 'NPS', 'ZZTP',
            ST_GeomFromText('POLYGON((-114 48.5, -113.5 48.5, -113.5 49, -114 49, -114 48.5))', 4326, 'axis-order=long-lat'));
    SELECT COUNT(*) INTO v_in FROM park WHERE park_source_id = 'ZZTP'
       AND ST_Contains(park_shape, ST_GeomFromText('POINT(-113.8 48.7)', 4326, 'axis-order=long-lat'));
    SELECT COUNT(*) INTO v_out FROM park WHERE park_source_id = 'ZZTP'
       AND ST_Contains(park_shape, ST_GeomFromText('POINT(-112.8 48.7)', 4326, 'axis-order=long-lat'));
    SELECT IF(v_in = 1 AND v_out = 0, 'TEST 2 PASS: point in park found, point outside not',
                                      'TEST 2 FAIL: park point lookup wrong') AS message;
    ROLLBACK;
END //

DELIMITER ;

CALL test_01();
CALL test_02();

DROP PROCEDURE IF EXISTS test_01;
DROP PROCEDURE IF EXISTS test_02;
