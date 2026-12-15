-- MySQL geomap unit tests: Canadian Hydrospatial Network tables chn_* (script01_createTable.sql, 2026-12-14).
-- One PROCEDURE per test, own handler, own transaction, ROLLBACK.
SET NAMES utf8mb4;

DELIMITER //

-- ----------------------------------------------------------------
-- TEST 1: every chn_* table is in the general tablespace `geomap`
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_01 //
CREATE PROCEDURE test_01()
BEGIN
    DECLARE v_n INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION SELECT 'TEST 1 FAIL: unexpected SQL error' AS message;
    SELECT COUNT(*) INTO v_n FROM information_schema.innodb_tables t
      JOIN information_schema.innodb_tablespaces s ON s.space = t.space
     WHERE s.name = 'geomap'
       AND LOWER(t.name) IN (LOWER(CONCAT(DATABASE(), '/chn_flowline')), LOWER(CONCAT(DATABASE(), '/chn_flowline_vaa')),
                             LOWER(CONCAT(DATABASE(), '/chn_catchment')), LOWER(CONCAT(DATABASE(), '/chn_waterbody')),
                             LOWER(CONCAT(DATABASE(), '/chn_hydrolocation')), LOWER(CONCAT(DATABASE(), '/chn_work_unit')));
    SELECT IF(v_n = 6, 'TEST 1 PASS: all 6 chn tables are in tablespace geomap',
                       'TEST 1 FAIL: a chn table is missing or outside geomap') AS message;
END //

-- ----------------------------------------------------------------
-- TEST 2: a flowline keeps its UUID exactly, long-lat order and the CGNDB name id
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_02 //
CREATE PROCEDURE test_02()
BEGIN
    DECLARE v_ok INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 2 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO chn_flowline (feature_id, work_unit_code, feature_type, name_id, name_en, chn_flowline_shape)
    VALUES (UUID_TO_BIN('6f594e20-4b26-4b24-9aa6-73cd26c16744'), '01DM000', 1, 'a1e02387afd711d892e2080020a0f4c9',
            'Oxley Creek', ST_GeomFromText('LINESTRING(-63.9 45.9, -63.8 45.95)', 4326, 'axis-order=long-lat'));
    SELECT COUNT(*) INTO v_ok FROM chn_flowline
     WHERE BIN_TO_UUID(feature_id) = '6f594e20-4b26-4b24-9aa6-73cd26c16744'
       AND name_id = 'a1e02387afd711d892e2080020a0f4c9'
       AND ABS(ST_Longitude(ST_StartPoint(chn_flowline_shape)) + 63.9) < 1e-9;   -- SRID 4326 keeps radians: -63.89999999999999
    SELECT IF(v_ok = 1, 'TEST 2 PASS: flowline UUID, name id and long-lat kept',
                        'TEST 2 FAIL: flowline UUID, name id or axis order wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 3: VAA walks downstream to the next flowline; one VAA row per flowline (PK)
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_03 //
CREATE PROCEDURE test_03()
BEGIN
    DECLARE v_dn INT;
    DECLARE v_dup INT DEFAULT 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 3 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO chn_flowline (feature_id, work_unit_code, chn_flowline_shape) VALUES
      (UUID_TO_BIN('00000000-0000-0000-0000-0000000000a1'), '01DM000',
       ST_GeomFromText('LINESTRING(-63.9 45.9, -63.8 45.95)', 4326, 'axis-order=long-lat')),
      (UUID_TO_BIN('00000000-0000-0000-0000-0000000000a2'), '01DM000',
       ST_GeomFromText('LINESTRING(-63.8 45.95, -63.7 46.0)', 4326, 'axis-order=long-lat'));
    INSERT INTO chn_flowline_vaa (flowline_id, to_flowline_id, work_unit_code, hydro_seq, dn_hydro_seq) VALUES
      (UUID_TO_BIN('00000000-0000-0000-0000-0000000000a1'), UUID_TO_BIN('00000000-0000-0000-0000-0000000000a2'),
       '01DM000', 385537, 385535),
      (UUID_TO_BIN('00000000-0000-0000-0000-0000000000a2'), NULL, '01DM000', 385535, 0);
    SELECT COUNT(*) INTO v_dn FROM chn_flowline_vaa v JOIN chn_flowline f ON f.feature_id = v.to_flowline_id
     WHERE v.flowline_id = UUID_TO_BIN('00000000-0000-0000-0000-0000000000a1')
       AND f.feature_id = UUID_TO_BIN('00000000-0000-0000-0000-0000000000a2');
    BEGIN
        DECLARE CONTINUE HANDLER FOR 1062 SET v_dup = 1;
        INSERT INTO chn_flowline_vaa (flowline_id, work_unit_code)
        VALUES (UUID_TO_BIN('00000000-0000-0000-0000-0000000000a1'), '01DM000');
    END;
    SELECT IF(v_dn = 1 AND v_dup = 1, 'TEST 3 PASS: VAA reaches downstream flowline, one row each',
                                      'TEST 3 FAIL: VAA downstream link or PK wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 4: divergence outside 0 / 1 / 2 is refused (CK_chn_flowline_vaa_div)
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_04 //
CREATE PROCEDURE test_04()
BEGIN
    DECLARE v_refused INT DEFAULT 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 4 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    BEGIN
        DECLARE CONTINUE HANDLER FOR 3819 SET v_refused = 1;
        INSERT INTO chn_flowline_vaa (flowline_id, work_unit_code, divergence)
        VALUES (UUID_TO_BIN('00000000-0000-0000-0000-0000000000b1'), '01DM000', 9);
    END;
    SELECT IF(v_refused = 1, 'TEST 4 PASS: divergence 9 refused',
                             'TEST 4 FAIL: CK_chn_flowline_vaa_div missing') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 5: a dam point lies in its waterbody and in its work unit
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_05 //
CREATE PROCEDURE test_05()
BEGIN
    DECLARE v_in INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 5 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO chn_work_unit (work_unit_code, grade, area_sq_km, chn_work_unit_shape)
    VALUES ('ZZ99000', 'ABAA', 100,
            ST_GeomFromText('POLYGON((-64 45.8, -63.6 45.8, -63.6 46.1, -64 46.1, -64 45.8))', 4326, 'axis-order=long-lat'));
    INSERT INTO chn_waterbody (feature_id, work_unit_code, feature_type, chn_waterbody_shape)
    VALUES (UUID_TO_BIN('00000000-0000-0000-0000-0000000000c1'), 'ZZ99000', 0,
            ST_GeomFromText('POLYGON((-63.9 45.9, -63.8 45.9, -63.8 46.0, -63.9 46.0, -63.9 45.9))', 4326, 'axis-order=long-lat'));
    INSERT INTO chn_hydrolocation (feature_id, work_unit_code, feature_type, is_waterbody_outlet, chn_hydrolocation_shape)
    VALUES (UUID_TO_BIN('00000000-0000-0000-0000-0000000000d1'), 'ZZ99000', 2, 1,
            ST_GeomFromText('POINT(-63.85 45.95)', 4326, 'axis-order=long-lat'));
    SELECT COUNT(*) INTO v_in FROM chn_hydrolocation h
      JOIN chn_waterbody w ON ST_Contains(w.chn_waterbody_shape, h.chn_hydrolocation_shape)
      JOIN chn_work_unit u ON u.work_unit_code = h.work_unit_code AND ST_Contains(u.chn_work_unit_shape, h.chn_hydrolocation_shape)
     WHERE h.feature_id = UUID_TO_BIN('00000000-0000-0000-0000-0000000000d1');
    SELECT IF(v_in = 1, 'TEST 5 PASS: dam point found in its waterbody and work unit',
                        'TEST 5 FAIL: point-in-polygon on chn tables wrong') AS message;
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
