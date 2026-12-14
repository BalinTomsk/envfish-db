-- MySQL envmap unit tests: NHDPlus / WBD modelling tables and park (script01_createTable.sql, 2026-12-14).
-- One PROCEDURE per test, own handler, own transaction, ROLLBACK.
SET NAMES utf8mb4;

DELIMITER //

-- ----------------------------------------------------------------
-- TEST 1: a flowline loads long-lat, keeps an exact HR NHDPlusID and is found by a bounding box
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_01 //
CREATE PROCEDURE test_01()
BEGIN
    DECLARE v_ok INT;
    DECLARE v_box INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 1 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO nhd_flowline (comid, nhd_release, vpu_id, reach_code, ftype, fcode, nhd_flowline_shape)
    VALUES (55000900000001, 'HR', '0420', '04200001000123', 460, 46006,
            ST_GeomFromText('LINESTRING(-79.25 43.10, -79.20 43.15)', 4326, 'axis-order=long-lat'));
    SELECT COUNT(*) INTO v_ok FROM nhd_flowline
     WHERE comid = 55000900000001 AND ST_Longitude(ST_StartPoint(nhd_flowline_shape)) = -79.25
       AND ST_Latitude(ST_StartPoint(nhd_flowline_shape)) = 43.10;
    SET @box = ST_GeomFromText('POLYGON((-79.3 43.0, -79.1 43.0, -79.1 43.2, -79.3 43.2, -79.3 43.0))', 4326, 'axis-order=long-lat');
    SELECT COUNT(*) INTO v_box FROM nhd_flowline WHERE MBRIntersects(nhd_flowline_shape, @box) AND comid = 55000900000001;
    SELECT IF(v_ok = 1 AND v_box = 1, 'TEST 1 PASS: flowline id exact, long-lat kept, bbox finds it',
                                      'TEST 1 FAIL: flowline id, axis order or bbox wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 2: nhd_release other than V2 / HR is refused (CK_nhd_catchment_release)
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_02 //
CREATE PROCEDURE test_02()
BEGIN
    DECLARE v_refused INT DEFAULT 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 2 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    BEGIN
        DECLARE CONTINUE HANDLER FOR 3819 SET v_refused = 1;
        INSERT INTO nhd_catchment (feature_id, nhd_release, vpu_id, nhd_catchment_shape)
        VALUES (900001, 'H2', '04',
                ST_GeomFromText('POLYGON((-79.3 43.0, -79.1 43.0, -79.1 43.2, -79.3 43.0))', 4326, 'axis-order=long-lat'));
    END;
    SELECT IF(v_refused = 1, 'TEST 2 PASS: unknown nhd_release refused',
                             'TEST 2 FAIL: CK_nhd_catchment_release missing') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 3: PlusFlow keeps headwater (0 -> x) and terminal (x -> 0) links, refuses 0 -> 0, walks upstream by to_comid
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_03 //
CREATE PROCEDURE test_03()
BEGIN
    DECLARE v_refused INT DEFAULT 0;
    DECLARE v_up INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 3 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO nhd_plusflow (from_comid, to_comid, nhd_release, vpu_id, direction)
    VALUES (0, 900001, 'V2', '04', 712), (0, 900002, 'V2', '04', 712),
           (900001, 900003, 'V2', '04', 709), (900002, 900003, 'V2', '04', 709), (900003, 0, 'V2', '04', 713);
    BEGIN
        DECLARE CONTINUE HANDLER FOR 3819 SET v_refused = 1;
        INSERT INTO nhd_plusflow (from_comid, to_comid, nhd_release, vpu_id) VALUES (0, 0, 'V2', '04');
    END;
    SELECT COUNT(*) INTO v_up FROM nhd_plusflow WHERE to_comid = 900003;
    SELECT IF(v_refused = 1 AND v_up = 2, 'TEST 3 PASS: 2 reaches flow into 900003, 0 -> 0 refused',
                                          'TEST 3 FAIL: PlusFlow links or CK_nhd_plusflow_ends wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 4: VAA navigation: dn_hydro_seq of a reach finds the reach just downstream
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_04 //
CREATE PROCEDURE test_04()
BEGIN
    DECLARE v_dn BIGINT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 4 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO nhd_flowline_vaa (comid, nhd_release, vpu_id, hydro_seq, dn_hydro_seq, level_path_id, terminal_path_id)
    VALUES (900001, 'V2', '04', 300, 200, 100, 100), (900003, 'V2', '04', 200, 100, 100, 100),
           (900004, 'V2', '04', 100, 0, 100, 100);
    SELECT d.comid INTO v_dn FROM nhd_flowline_vaa u JOIN nhd_flowline_vaa d ON d.hydro_seq = u.dn_hydro_seq
     WHERE u.comid = 900001;
    SELECT IF(v_dn = 900003, 'TEST 4 PASS: dn_hydro_seq leads to the next reach downstream',
                             'TEST 4 FAIL: VAA downstream walk wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 5: wbd_huc level comes from the code length; an odd-length code is refused
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_05 //
CREATE PROCEDURE test_05()
BEGIN
    DECLARE v_level INT;
    DECLARE v_refused INT DEFAULT 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 5 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO wbd_huc (huc, wbd_huc_name, wbd_huc_shape)
    VALUES ('041201040501', 'Test Creek',
            ST_GeomFromText('POLYGON((-79.3 43.0, -79.1 43.0, -79.1 43.2, -79.3 43.2, -79.3 43.0))', 4326, 'axis-order=long-lat'));
    SELECT huc_level INTO v_level FROM wbd_huc WHERE huc = '041201040501';
    BEGIN
        DECLARE CONTINUE HANDLER FOR 3819 SET v_refused = 1;
        INSERT INTO wbd_huc (huc, wbd_huc_shape)
        VALUES ('04120', ST_GeomFromText('POLYGON((-79.3 43.0, -79.1 43.0, -79.1 43.2, -79.3 43.0))', 4326, 'axis-order=long-lat'));
    END;
    SELECT IF(v_level = 12 AND v_refused = 1, 'TEST 5 PASS: HUC12 has level 12, a 5-digit code is refused',
                                              'TEST 5 FAIL: huc_level or CK_wbd_huc_code wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 6: a point finds its HUC8 and HUC12; the HUC12's parent HUC8 is its 8-digit prefix
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_06 //
CREATE PROCEDURE test_06()
BEGIN
    DECLARE v_at INT;
    DECLARE v_parent VARCHAR(16);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 6 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO wbd_huc (huc, wbd_huc_shape) VALUES
        ('04120104', ST_GeomFromText('POLYGON((-80 42, -78 42, -78 44, -80 44, -80 42))', 4326, 'axis-order=long-lat')),
        ('041201040501', ST_GeomFromText('POLYGON((-79.3 43.0, -79.1 43.0, -79.1 43.2, -79.3 43.2, -79.3 43.0))', 4326, 'axis-order=long-lat')),
        ('041201040502', ST_GeomFromText('POLYGON((-79.9 42.1, -79.7 42.1, -79.7 42.3, -79.9 42.3, -79.9 42.1))', 4326, 'axis-order=long-lat'));
    SET @pt = ST_GeomFromText('POINT(-79.2 43.1)', 4326, 'axis-order=long-lat');
    SELECT COUNT(*) INTO v_at FROM wbd_huc WHERE huc LIKE '0412010%' AND ST_Contains(wbd_huc_shape, @pt);
    SELECT p.huc INTO v_parent FROM wbd_huc c JOIN wbd_huc p ON p.huc = LEFT(c.huc, 8) WHERE c.huc = '041201040501';
    SELECT IF(v_at = 2 AND v_parent = '04120104', 'TEST 6 PASS: point is in HUC8 + one HUC12, prefix gives parent',
                                                  'TEST 6 FAIL: WBD point or parent lookup wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 7: park is unique per (source, source id); an unknown IUCN category is refused
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_07 //
CREATE PROCEDURE test_07()
BEGIN
    DECLARE v_dup INT DEFAULT 0;
    DECLARE v_refused INT DEFAULT 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 7 FAIL: unexpected SQL error' AS message; END;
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
    SELECT IF(v_dup = 1 AND v_refused = 1, 'TEST 7 PASS: park source id unique, IUCN VII refused',
                                           'TEST 7 FAIL: UK_park_source or CK_park_iucn wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 8: a point inside a park finds it, a point outside does not
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_08 //
CREATE PROCEDURE test_08()
BEGIN
    DECLARE v_in INT;
    DECLARE v_out INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 8 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO park (park_country, park_state, park_name, park_level, park_source, park_source_id, park_shape)
    VALUES ('US', 'MT', 'Test National Park', 'federal', 'NPS', 'ZZTP',
            ST_GeomFromText('POLYGON((-114 48.5, -113.5 48.5, -113.5 49, -114 49, -114 48.5))', 4326, 'axis-order=long-lat'));
    SELECT COUNT(*) INTO v_in FROM park WHERE park_source_id = 'ZZTP'
       AND ST_Contains(park_shape, ST_GeomFromText('POINT(-113.8 48.7)', 4326, 'axis-order=long-lat'));
    SELECT COUNT(*) INTO v_out FROM park WHERE park_source_id = 'ZZTP'
       AND ST_Contains(park_shape, ST_GeomFromText('POINT(-112.8 48.7)', 4326, 'axis-order=long-lat'));
    SELECT IF(v_in = 1 AND v_out = 0, 'TEST 8 PASS: point in park found, point outside not',
                                      'TEST 8 FAIL: park point lookup wrong') AS message;
    ROLLBACK;
END //

DELIMITER ;

CALL test_01();
CALL test_02();
CALL test_03();
CALL test_04();
CALL test_05();
CALL test_06();
CALL test_07();
CALL test_08();

DROP PROCEDURE IF EXISTS test_01;
DROP PROCEDURE IF EXISTS test_02;
DROP PROCEDURE IF EXISTS test_03;
DROP PROCEDURE IF EXISTS test_04;
DROP PROCEDURE IF EXISTS test_05;
DROP PROCEDURE IF EXISTS test_06;
DROP PROCEDURE IF EXISTS test_07;
DROP PROCEDURE IF EXISTS test_08;
