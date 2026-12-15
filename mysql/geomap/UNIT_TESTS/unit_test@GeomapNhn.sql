-- MySQL geomap unit tests: National Hydro Network tables nhn_* (script01_createTable.sql, 2026-12-14).
-- One PROCEDURE per test, own handler, own transaction, ROLLBACK.
SET NAMES utf8mb4;

DELIMITER //

-- ----------------------------------------------------------------
-- TEST 1: every nhn_* table is in the general tablespace `geomap`
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_01 //
CREATE PROCEDURE test_01()
BEGIN
    DECLARE v_n INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION SELECT 'TEST 1 FAIL: unexpected SQL error' AS message;
    SELECT COUNT(*) INTO v_n FROM information_schema.innodb_tables t
      JOIN information_schema.innodb_tablespaces s ON s.space = t.space
     WHERE s.name = 'geomap'
       AND LOWER(t.name) IN (LOWER(CONCAT(DATABASE(), '/nhn_work_unit')), LOWER(CONCAT(DATABASE(), '/nhn_flow')),
                             LOWER(CONCAT(DATABASE(), '/nhn_junction')), LOWER(CONCAT(DATABASE(), '/nhn_waterbody')),
                             LOWER(CONCAT(DATABASE(), '/nhn_obstacle')));
    SELECT IF(v_n = 5, 'TEST 1 PASS: all 5 nhn tables are in tablespace geomap',
                       'TEST 1 FAIL: an nhn table is missing or outside geomap') AS message;
END //

-- ----------------------------------------------------------------
-- TEST 2: a flow keeps its 32-hex NID exactly, long-lat order and the CGNDB name id
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_02 //
CREATE PROCEDURE test_02()
BEGIN
    DECLARE v_ok INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 2 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO nhn_flow (nid, work_unit_code, flow_type, direction, name_id_1, name_1, nhn_flow_shape)
    VALUES (UNHEX('22f3ab98e8af42b5b63fb1ffcb1260a6'), '02LB000', 1, 1, '0c40c9e7849c20c3fb42e499239e915c',
            'Horse Creek', ST_GeomFromText('LINESTRING(-76.1 45.3, -76.0 45.35)', 4326, 'axis-order=long-lat'));
    SELECT COUNT(*) INTO v_ok FROM nhn_flow
     WHERE LOWER(HEX(nid)) = '22f3ab98e8af42b5b63fb1ffcb1260a6' AND name_id_1 = '0c40c9e7849c20c3fb42e499239e915c'
       AND ABS(ST_Longitude(ST_StartPoint(nhn_flow_shape)) + 76.1) < 1e-9;
    SELECT IF(v_ok = 1, 'TEST 2 PASS: flow NID, name id and long-lat kept',
                        'TEST 2 FAIL: flow NID, name id or axis order wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 3: downstream walk: a flow's to_junction is the next flow's from_junction, and the junction exists
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_03 //
CREATE PROCEDURE test_03()
BEGIN
    DECLARE v_dn INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 3 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO nhn_junction (nid, work_unit_code, junction_type, nhn_junction_shape)
    VALUES (UNHEX('000000000000000000000000000000f1'), '02LB000', 1,
            ST_GeomFromText('POINT(-76.0 45.35)', 4326, 'axis-order=long-lat'));
    INSERT INTO nhn_flow (nid, work_unit_code, flow_type, direction, from_junction, to_junction, nhn_flow_shape) VALUES
      (UNHEX('000000000000000000000000000000a1'), '02LB000', 1, 1, UNHEX('000000000000000000000000000000e1'),
       UNHEX('000000000000000000000000000000f1'),
       ST_GeomFromText('LINESTRING(-76.1 45.3, -76.0 45.35)', 4326, 'axis-order=long-lat')),
      (UNHEX('000000000000000000000000000000a2'), '02LB000', 1, 1, UNHEX('000000000000000000000000000000f1'),
       UNHEX('000000000000000000000000000000e2'),
       ST_GeomFromText('LINESTRING(-76.0 45.35, -75.9 45.4)', 4326, 'axis-order=long-lat'));
    SELECT COUNT(*) INTO v_dn FROM nhn_flow a
      JOIN nhn_junction j ON j.nid = a.to_junction
      JOIN nhn_flow b ON b.from_junction = j.nid
     WHERE a.nid = UNHEX('000000000000000000000000000000a1') AND b.nid = UNHEX('000000000000000000000000000000a2');
    SELECT IF(v_dn = 1, 'TEST 3 PASS: walk goes a1 -> junction f1 -> a2',
                        'TEST 3 FAIL: junction walk between flows wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 4: obstacle source must be obstacle / manmade and its dimension 0, 1 or 2 (CK_nhn_obstacle_*)
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_04 //
CREATE PROCEDURE test_04()
BEGIN
    DECLARE v_kind INT DEFAULT 0;
    DECLARE v_dim INT DEFAULT 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 4 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    BEGIN
        DECLARE CONTINUE HANDLER FOR 3819 SET v_kind = 1;
        INSERT INTO nhn_obstacle (nid, work_unit_code, source_layer, geom_dim, obstacle_type, nhn_obstacle_shape)
        VALUES (UNHEX('000000000000000000000000000000b1'), '02LB000', 'bridge', 0, 1,
                ST_GeomFromText('POINT(-76.0 45.35)', 4326, 'axis-order=long-lat'));
    END;
    BEGIN
        DECLARE CONTINUE HANDLER FOR 3819 SET v_dim = 1;
        INSERT INTO nhn_obstacle (nid, work_unit_code, source_layer, geom_dim, obstacle_type, nhn_obstacle_shape)
        VALUES (UNHEX('000000000000000000000000000000b2'), '02LB000', 'obstacle', 3, 1,
                ST_GeomFromText('POINT(-76.0 45.35)', 4326, 'axis-order=long-lat'));
    END;
    SELECT IF(v_kind = 1 AND v_dim = 1, 'TEST 4 PASS: unknown obstacle source and dimension refused',
                                        'TEST 4 FAIL: CK_nhn_obstacle_source / _dim missing') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 5: a falls point lies in its lake, found by the lake's CGNDB id; the work unit covers both
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_05 //
CREATE PROCEDURE test_05()
BEGIN
    DECLARE v_in INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 5 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO nhn_work_unit (work_unit_code, provinces, nhn_work_unit_shape)
    VALUES ('ZZ99000', 'ON',
            ST_GeomFromText('POLYGON((-76.5 45.0, -75.5 45.0, -75.5 45.6, -76.5 45.6, -76.5 45.0))', 4326, 'axis-order=long-lat'));
    INSERT INTO nhn_waterbody (nid, work_unit_code, definition, type_text, lake_id_1, lake_name_1, nhn_waterbody_shape)
    VALUES (UNHEX('000000000000000000000000000000c1'), 'ZZ99000', 4, 'Lake', '07a943dfba2111d892e2080020a0f4c9',
            'Lac Deschenes',
            ST_GeomFromText('POLYGON((-76.0 45.3, -75.9 45.3, -75.9 45.4, -76.0 45.4, -76.0 45.3))', 4326, 'axis-order=long-lat'));
    INSERT INTO nhn_obstacle (nid, work_unit_code, source_layer, geom_dim, obstacle_type, type_text, nhn_obstacle_shape)
    VALUES (UNHEX('000000000000000000000000000000d1'), 'ZZ99000', 'obstacle', 0, 1, 'Falls',
            ST_GeomFromText('POINT(-75.95 45.35)', 4326, 'axis-order=long-lat'));
    SELECT COUNT(*) INTO v_in FROM nhn_obstacle o
      JOIN nhn_waterbody w ON w.lake_id_1 = '07a943dfba2111d892e2080020a0f4c9'
                          AND ST_Contains(w.nhn_waterbody_shape, o.nhn_obstacle_shape)
      JOIN nhn_work_unit u ON u.work_unit_code = o.work_unit_code AND ST_Contains(u.nhn_work_unit_shape, o.nhn_obstacle_shape)
     WHERE o.nid = UNHEX('000000000000000000000000000000d1');
    SELECT IF(v_in = 1, 'TEST 5 PASS: falls found in its lake (CGNDB id) and work unit',
                        'TEST 5 FAIL: point-in-polygon on nhn tables wrong') AS message;
    ROLLBACK;
END //

DELIMITER ;

CALL test_01();
CALL test_02();
CALL test_03();
CALL test_04();
CALL test_05();

DROP PROCEDURE IF EXISTS test_01;
DROP PROCEDURE IF EXISTS test_02;
DROP PROCEDURE IF EXISTS test_03;
DROP PROCEDURE IF EXISTS test_04;
DROP PROCEDURE IF EXISTS test_05;
