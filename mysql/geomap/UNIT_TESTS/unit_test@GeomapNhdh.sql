-- MySQL geomap unit tests: plain NHD High Resolution tables nhdh_* (Alaska; script01_createTable.sql, 2026-12-14).
-- One PROCEDURE per test, own handler, own transaction, ROLLBACK.
SET NAMES utf8mb4;

DELIMITER //

-- ----------------------------------------------------------------
-- TEST 1: every nhdh_* table is in the general tablespace `geomap`
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_01 //
CREATE PROCEDURE test_01()
BEGIN
    DECLARE v_n INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION SELECT 'TEST 1 FAIL: unexpected SQL error' AS message;
    SELECT COUNT(*) INTO v_n FROM information_schema.innodb_tables t
      JOIN information_schema.innodb_tablespaces s ON s.space = t.space
     WHERE s.name = 'geomap'
       AND LOWER(t.name) IN (LOWER(CONCAT(DATABASE(), '/nhdh_flowline')), LOWER(CONCAT(DATABASE(), '/nhdh_flow')),
                             LOWER(CONCAT(DATABASE(), '/nhdh_waterbody')), LOWER(CONCAT(DATABASE(), '/nhdh_feature')));
    SELECT IF(v_n = 4, 'TEST 1 PASS: all 4 nhdh tables are in tablespace geomap',
                       'TEST 1 FAIL: an nhdh table is missing or outside geomap') AS message;
END //

-- ----------------------------------------------------------------
-- TEST 2: a flowline keeps a GUID permanent id, derives hu8 from its reach code, long-lat order
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_02 //
CREATE PROCEDURE test_02()
BEGIN
    DECLARE v_ok INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 2 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO nhdh_flowline (permanent_identifier, hu4, reach_code, ftype, fcode, nhdh_flowline_shape)
    VALUES ('{00007BA7-5233-425D-90B5-0115F3B653CC}', '1907', '19070506001759', 460, 46006,
            ST_GeomFromText('LINESTRING(-147.7 64.8, -147.6 64.85)', 4326, 'axis-order=long-lat'));
    SELECT COUNT(*) INTO v_ok FROM nhdh_flowline
     WHERE permanent_identifier = '{00007BA7-5233-425D-90B5-0115F3B653CC}' AND hu8 = '19070506'
       AND ABS(ST_Longitude(ST_StartPoint(nhdh_flowline_shape)) + 147.7) < 1e-9;
    SELECT IF(v_ok = 1, 'TEST 2 PASS: GUID id, hu8 from reach code, long-lat kept',
                        'TEST 2 FAIL: id, hu8 or axis order wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 3: NHDFlow walks to the next flowline downstream; one link per (from, to)
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_03 //
CREATE PROCEDURE test_03()
BEGIN
    DECLARE v_dn INT;
    DECLARE v_dup INT DEFAULT 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 3 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO nhdh_flowline (permanent_identifier, hu4, nhdh_flowline_shape) VALUES
      ('36561519', '1907', ST_GeomFromText('LINESTRING(-147.7 64.8, -147.6 64.85)', 4326, 'axis-order=long-lat')),
      ('36578191', '1907', ST_GeomFromText('LINESTRING(-147.6 64.85, -147.5 64.9)', 4326, 'axis-order=long-lat'));
    INSERT INTO nhdh_flow (from_permanent_identifier, to_permanent_identifier, hu4, direction)
    VALUES ('36561519', '36578191', '1907', 709);
    SELECT COUNT(*) INTO v_dn FROM nhdh_flow x JOIN nhdh_flowline f ON f.permanent_identifier = x.to_permanent_identifier
     WHERE x.from_permanent_identifier = '36561519' AND f.permanent_identifier = '36578191';
    BEGIN
        DECLARE CONTINUE HANDLER FOR 1062 SET v_dup = 1;
        INSERT INTO nhdh_flow (from_permanent_identifier, to_permanent_identifier, hu4, direction)
        VALUES ('36561519', '36578191', '1907', 709);
    END;
    SELECT IF(v_dn = 1 AND v_dup = 1, 'TEST 3 PASS: flow reaches next flowline, one link per pair',
                                      'TEST 3 FAIL: flow link or PK wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 4: source_layer outside its allowed set is refused (CK_nhdh_waterbody_source, CK_nhdh_feature_source)
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_04 //
CREATE PROCEDURE test_04()
BEGIN
    DECLARE v_wb INT DEFAULT 0;
    DECLARE v_ft INT DEFAULT 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 4 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    BEGIN
        DECLARE CONTINUE HANDLER FOR 3819 SET v_wb = 1;
        INSERT INTO nhdh_waterbody (permanent_identifier, source_layer, hu4, nhdh_waterbody_shape)
        VALUES ('t4a', 'point', '1907',
                ST_GeomFromText('POLYGON((-147.7 64.8, -147.6 64.8, -147.6 64.9, -147.7 64.8))', 4326, 'axis-order=long-lat'));
    END;
    BEGIN
        DECLARE CONTINUE HANDLER FOR 3819 SET v_ft = 1;
        INSERT INTO nhdh_feature (permanent_identifier, source_layer, hu4, nhdh_feature_shape)
        VALUES ('t4b', 'area', '1907', ST_GeomFromText('POINT(-147.65 64.82)', 4326, 'axis-order=long-lat'));
    END;
    SELECT IF(v_wb = 1 AND v_ft = 1, 'TEST 4 PASS: wrong source_layer refused on both tables',
                                     'TEST 4 FAIL: CK_nhdh_*_source missing') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 5: a waterfall point (ftype 487) lies on a lake; the lake is found by GNIS id
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_05 //
CREATE PROCEDURE test_05()
BEGIN
    DECLARE v_in INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 5 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO nhdh_waterbody (permanent_identifier, source_layer, hu4, gnis_id, gnis_name, ftype, nhdh_waterbody_shape)
    VALUES ('t5wb', 'waterbody', '1907', '01400001', 'Test Lake', 390,
            ST_GeomFromText('POLYGON((-147.7 64.8, -147.6 64.8, -147.6 64.9, -147.7 64.9, -147.7 64.8))', 4326, 'axis-order=long-lat'));
    INSERT INTO nhdh_feature (permanent_identifier, source_layer, hu4, ftype, fcode, nhdh_feature_shape)
    VALUES ('t5pt', 'point', '1907', 487, 48700, ST_GeomFromText('POINT(-147.65 64.85)', 4326, 'axis-order=long-lat'));
    SELECT COUNT(*) INTO v_in FROM nhdh_feature p
      JOIN nhdh_waterbody w ON w.gnis_id = '01400001' AND ST_Contains(w.nhdh_waterbody_shape, p.nhdh_feature_shape)
     WHERE p.permanent_identifier = 't5pt' AND p.ftype = 487;
    SELECT IF(v_in = 1, 'TEST 5 PASS: waterfall found on its lake by GNIS id',
                        'TEST 5 FAIL: point-in-polygon on nhdh tables wrong') AS message;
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
