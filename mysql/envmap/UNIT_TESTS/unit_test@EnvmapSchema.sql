-- MySQL envmap unit tests: the map tables copied from MSSQL envionx (script01_createTable.sql).
-- One PROCEDURE per test, own handler, own transaction, ROLLBACK.
SET NAMES utf8mb4;

DELIMITER //

-- ----------------------------------------------------------------
-- TEST 1: every envmap table is in the general tablespace `envmap`
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_01 //
CREATE PROCEDURE test_01()
BEGIN
    DECLARE v_n INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION SELECT 'TEST 1 FAIL: unexpected SQL error' AS message;
    -- information_schema.tables.create_options does not show a general tablespace; INNODB_TABLES does
    -- (its name is 'db/table', lower case where lower_case_table_names is set).
    SELECT COUNT(*) INTO v_n FROM information_schema.innodb_tables t
      JOIN information_schema.innodb_tablespaces s ON s.space = t.space
     WHERE s.name = 'envmap'
       AND LOWER(t.name) IN (LOWER(CONCAT(DATABASE(), '/Lake_Shape')), LOWER(CONCAT(DATABASE(), '/lake_dam')),
                             LOWER(CONCAT(DATABASE(), '/lake_waterfall')), LOWER(CONCAT(DATABASE(), '/lake_map')),
                             LOWER(CONCAT(DATABASE(), '/lake_doc')),
                             LOWER(CONCAT(DATABASE(), '/regulation_zone')),
                             LOWER(CONCAT(DATABASE(), '/map_zone')),
                             LOWER(CONCAT(DATABASE(), '/nhd_flowline')), LOWER(CONCAT(DATABASE(), '/nhd_catchment')),
                             LOWER(CONCAT(DATABASE(), '/nhd_plusflow')), LOWER(CONCAT(DATABASE(), '/nhd_flowline_vaa')),
                             LOWER(CONCAT(DATABASE(), '/wbd_huc')), LOWER(CONCAT(DATABASE(), '/park')));
    SELECT IF(v_n = 13, 'TEST 1 PASS: all 13 tables are in tablespace envmap',
                       'TEST 1 FAIL: a table is outside tablespace envmap') AS message;
END //

-- ----------------------------------------------------------------
-- TEST 2: WKB from SQL Server (x = longitude) loads with axis-order=long-lat and reads back in place
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_02 //
CREATE PROCEDURE test_02()
BEGIN
    DECLARE v_ok INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 2 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO Lake_Shape (lake_id, Lake_Shape_id, Lake_Shape_shape, Lake_Shape_type)
    VALUES ('0d012b12-849c-20c3-8532-2f7a21cfcc58', 900001,
            ST_GeomFromWKB(ST_AsWKB(ST_GeomFromText('LINESTRING(-79.25 45.5, -79.20 45.6)')), 4326, 'axis-order=long-lat'), 1);
    SELECT COUNT(*) INTO v_ok FROM Lake_Shape
     WHERE Lake_Shape_id = 900001 AND ST_SRID(Lake_Shape_shape) = 4326
       AND ST_Longitude(ST_StartPoint(Lake_Shape_shape)) = -79.25 AND ST_Latitude(ST_StartPoint(Lake_Shape_shape)) = 45.5;
    SELECT IF(v_ok = 1, 'TEST 2 PASS: long-lat WKB keeps longitude -79.25, latitude 45.5',
                        'TEST 2 FAIL: shape axis order is swapped') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 3: a bounding box finds a shape that crosses it and not one outside it
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_03 //
CREATE PROCEDURE test_03()
BEGIN
    DECLARE v_in INT;
    DECLARE v_out INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 3 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO Lake_Shape (lake_id, Lake_Shape_id, Lake_Shape_shape, Lake_Shape_type)
    VALUES ('0d012b12-849c-20c3-8532-2f7a21cfcc58', 900002,
            ST_GeomFromText('POLYGON((-79.3 45.4, -79.1 45.4, -79.1 45.6, -79.3 45.6, -79.3 45.4))', 4326, 'axis-order=long-lat'), 2),
           ('1d012b12-849c-20c3-8532-2f7a21cfcc58', 900003,
            ST_GeomFromText('POLYGON((-70.3 45.4, -70.1 45.4, -70.1 45.6, -70.3 45.6, -70.3 45.4))', 4326, 'axis-order=long-lat'), 2);
    SET @box = ST_GeomFromText('POLYGON((-79.2 45.5, -79.0 45.5, -79.0 45.7, -79.2 45.7, -79.2 45.5))', 4326, 'axis-order=long-lat');
    SELECT COUNT(*) INTO v_in  FROM Lake_Shape WHERE Lake_Shape_id = 900002 AND MBRIntersects(Lake_Shape_shape, @box);
    SELECT COUNT(*) INTO v_out FROM Lake_Shape WHERE Lake_Shape_id = 900003 AND MBRIntersects(Lake_Shape_shape, @box);
    SELECT IF(v_in = 1 AND v_out = 0, 'TEST 3 PASS: bbox finds the crossing shape only',
                                      'TEST 3 FAIL: bbox lookup wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 4: lake_dam keeps many NULL CGNDB (MSSQL filtered unique) but refuses a repeated CGNDB
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_04 //
CREATE PROCEDURE test_04()
BEGIN
    DECLARE v_dup INT DEFAULT 0;
    DECLARE v_n INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 4 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO lake_dam (lake_dam_id, lat, lon) VALUES ('a0000000-0000-4000-8000-000000000001', 45, -79),
                                                        ('a0000000-0000-4000-8000-000000000002', 45, -79);
    INSERT INTO lake_dam (lake_dam_id, CGNDB, lat, lon) VALUES ('a0000000-0000-4000-8000-000000000003', 'ZZT01', 45, -79);
    BEGIN
        DECLARE CONTINUE HANDLER FOR 1062 SET v_dup = 1;
        INSERT INTO lake_dam (lake_dam_id, CGNDB, lat, lon) VALUES ('a0000000-0000-4000-8000-000000000004', 'ZZT01', 45, -79);
    END;
    SELECT COUNT(*) INTO v_n FROM lake_dam WHERE lake_dam_id LIKE 'a0000000-0000-4000-8000-00000000000%';
    SELECT IF(v_dup = 1 AND v_n = 3, 'TEST 4 PASS: NULL CGNDB repeats, a real CGNDB is unique',
                                     'TEST 4 FAIL: lake_dam CGNDB uniqueness wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 5: lake_waterfall refuses a linked row without link_method (CK_lake_waterfall_linked)
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_05 //
CREATE PROCEDURE test_05()
BEGIN
    DECLARE v_refused INT DEFAULT 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 5 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    BEGIN
        DECLARE CONTINUE HANDLER FOR 3819 SET v_refused = 1;
        INSERT INTO lake_waterfall (lake_waterfall_id, lake_id, lat, lon)
        VALUES ('b0000000-0000-4000-8000-000000000001', '0d012b12-849c-20c3-8532-2f7a21cfcc58', 45, -79);
    END;
    SELECT IF(v_refused = 1, 'TEST 5 PASS: linked waterfall without link_method refused',
                             'TEST 5 FAIL: CK_lake_waterfall_linked missing') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 6: lake_map is unique per (owner, hash); the same file may attach to another water body
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_06 //
CREATE PROCEDURE test_06()
BEGIN
    DECLARE v_dup INT DEFAULT 0;
    DECLARE v_n INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 6 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO lake_map (lake_map_ownerid, lake_map_pic, lake_map_source, lake_map_author, lake_map_link, lake_map_hash)
    VALUES ('0d012b12-849c-20c3-8532-2f7a21cfcc58', 0x89504E47, 's', 'a', '', 0x01),
           ('1d012b12-849c-20c3-8532-2f7a21cfcc58', 0x89504E47, 's', 'a', '', 0x01);
    BEGIN
        DECLARE CONTINUE HANDLER FOR 1062 SET v_dup = 1;
        INSERT INTO lake_map (lake_map_ownerid, lake_map_pic, lake_map_source, lake_map_author, lake_map_link, lake_map_hash)
        VALUES ('0d012b12-849c-20c3-8532-2f7a21cfcc58', 0x89504E47, 's', 'a', '', 0x01);
    END;
    SELECT COUNT(*) INTO v_n FROM lake_map WHERE lake_map_hash = 0x01;
    SELECT IF(v_dup = 1 AND v_n = 2, 'TEST 6 PASS: lake_map unique per owner + hash',
                                     'TEST 6 FAIL: UK_lake_map wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 7: bar_deg takes 0..179 or NULL and refuses 180 (CK_lake_dam_bar, CK_lake_waterfall_bar)
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_07 //
CREATE PROCEDURE test_07()
BEGIN
    DECLARE v_refused INT DEFAULT 0;
    DECLARE v_n INT DEFAULT 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 7 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO lake_dam (lake_dam_id, lat, lon, bar_deg) VALUES ('a0000000-0000-4000-8000-000000000071', 45, -79, 0),
                                                                ('a0000000-0000-4000-8000-000000000072', 45, -79, 179),
                                                                ('a0000000-0000-4000-8000-000000000073', 45, -79, NULL);
    BEGIN
        DECLARE CONTINUE HANDLER FOR 3819 SET v_refused = v_refused + 1;
        INSERT INTO lake_dam (lake_dam_id, lat, lon, bar_deg) VALUES ('a0000000-0000-4000-8000-000000000074', 45, -79, 180);
        INSERT INTO lake_waterfall (lake_waterfall_id, lat, lon, bar_deg)
        VALUES ('b0000000-0000-4000-8000-000000000074', 45, -79, 180);
    END;
    SELECT COUNT(*) INTO v_n FROM lake_dam WHERE lake_dam_id LIKE 'a0000000-0000-4000-8000-00000000007%';
    SELECT IF(v_n = 3 AND v_refused = 2, 'TEST 7 PASS: bar_deg 0..179 / NULL kept, 180 refused',
                                         'TEST 7 FAIL: bar_deg checks wrong') AS message;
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

DROP PROCEDURE IF EXISTS test_01;
DROP PROCEDURE IF EXISTS test_02;
DROP PROCEDURE IF EXISTS test_03;
DROP PROCEDURE IF EXISTS test_04;
DROP PROCEDURE IF EXISTS test_05;
DROP PROCEDURE IF EXISTS test_06;
DROP PROCEDURE IF EXISTS test_07;
