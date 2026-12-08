-- MySQL envmap unit tests: the read functions of the map service (script02_Funct.sql).
-- One PROCEDURE per test, own handler, own transaction, ROLLBACK.
SET NAMES utf8mb4;

DELIMITER //

DROP PROCEDURE IF EXISTS t_shape //
CREATE PROCEDURE t_shape(IN p_lake CHAR(36), IN p_id INT, IN p_wkt LONGTEXT, IN p_type INT)
BEGIN
    INSERT INTO Lake_Shape (lake_id, Lake_Shape_id, Lake_Shape_shape, Lake_Shape_type)
    VALUES (p_lake, p_id, ST_GeomFromText(p_wkt, 4326, 'axis-order=long-lat'), p_type);
END //

-- ----------------------------------------------------------------
-- TEST 1: fn_shapes_bbox_geojson finds a river line crossing the box, [lon, lat] order, kind "line"
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_01 //
CREATE PROCEDURE test_01()
BEGIN
    DECLARE v JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 1 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL t_shape('0d012b12-849c-20c3-8532-2f7a21cfcc58', 900001, 'LINESTRING(-179.5 -84.5, -179.4 -84.4)', 1);
    SET v = fn_shapes_bbox_geojson(-179.9, -84.9, -179.0, -84.0, 22, NULL);
    SELECT IF(JSON_LENGTH(v, '$.features') = 1
              AND JSON_EXTRACT(v, '$.features[0].properties.id') = 900001
              AND JSON_UNQUOTE(JSON_EXTRACT(v, '$.features[0].properties.lakeId')) = '0d012b12-849c-20c3-8532-2f7a21cfcc58'
              AND JSON_UNQUOTE(JSON_EXTRACT(v, '$.features[0].properties.kind')) = 'line'
              AND JSON_EXTRACT(v, '$.features[0].geometry.coordinates[0][0]') = -179.5
              AND JSON_EXTRACT(v, '$.truncated') = CAST('false' AS JSON),
              'TEST 1 PASS: bbox returns the crossing line in [lon, lat]',
              'TEST 1 FAIL: bbox feature wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 2: fn_shapes_bbox_geojson leaves out a shape outside the box and refuses a box wider than 5 degrees
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_02 //
CREATE PROCEDURE test_02()
BEGIN
    DECLARE v JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 2 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL t_shape('0d012b12-849c-20c3-8532-2f7a21cfcc58', 900002, 'LINESTRING(-170.5 -84.5, -170.4 -84.4)', 1);
    SET v = fn_shapes_bbox_geojson(-179.9, -84.9, -179.0, -84.0, 22, NULL);
    SELECT IF(JSON_LENGTH(v, '$.features') = 0 AND fn_shapes_bbox_geojson(-179.9, -84.9, -170.0, -84.0, 10, NULL) IS NULL,
              'TEST 2 PASS: outside shape left out, 9.9-degree box refused',
              'TEST 2 FAIL: bbox filter or box check wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 3: at a low zoom a tiny shape is left out and a long one is simplified to its two ends
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_03 //
CREATE PROCEDURE test_03()
BEGIN
    DECLARE v JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 3 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL t_shape('0d012b12-849c-20c3-8532-2f7a21cfcc58', 900003, 'LINESTRING(-179.5 -84.5, -179.49 -84.4999)', 1);
    CALL t_shape('1d012b12-849c-20c3-8532-2f7a21cfcc58', 900004,
                 'LINESTRING(-179.8 -84.8, -179.5 -84.50001, -179.1 -84.1)', 1);
    SET v = fn_shapes_bbox_geojson(-179.9, -84.9, -179.0, -84.0, 5, NULL);
    SELECT IF(JSON_LENGTH(v, '$.features') = 1 AND JSON_EXTRACT(v, '$.features[0].properties.id') = 900004
              AND JSON_LENGTH(v, '$.features[0].geometry.coordinates') = 2,
              'TEST 3 PASS: zoom 5 drops the tiny shape, simplifies the long one',
              'TEST 3 FAIL: zoom simplification wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 4: @limit keeps the largest shapes first and sets truncated
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_04 //
CREATE PROCEDURE test_04()
BEGIN
    DECLARE v JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 4 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL t_shape('0d012b12-849c-20c3-8532-2f7a21cfcc58', 900005, 'LINESTRING(-179.5 -84.5, -179.4 -84.4)', 1);
    CALL t_shape('0d012b12-849c-20c3-8532-2f7a21cfcc58', 900006, 'LINESTRING(-179.8 -84.8, -179.1 -84.1)', 1);
    SET v = fn_shapes_bbox_geojson(-179.9, -84.9, -179.0, -84.0, 22, 1);
    SELECT IF(JSON_LENGTH(v, '$.features') = 1 AND JSON_EXTRACT(v, '$.features[0].properties.id') = 900006
              AND JSON_EXTRACT(v, '$.truncated') = CAST('true' AS JSON),
              'TEST 4 PASS: limit 1 keeps the longest shape, truncated true',
              'TEST 4 FAIL: limit / truncated wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 5: fn_lake_shape_geojson returns the lake's line + outline, line first; NULL for a lake with no shape
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_05 //
CREATE PROCEDURE test_05()
BEGIN
    DECLARE v JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 5 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL t_shape('2d012b12-849c-20c3-8532-2f7a21cfcc58', 900008,
                 'POLYGON((-79.3 45.4, -79.1 45.4, -79.1 45.6, -79.3 45.6, -79.3 45.4))', 2);
    CALL t_shape('2d012b12-849c-20c3-8532-2f7a21cfcc58', 900007, 'LINESTRING(-79.25 45.5, -79.2 45.55)', 1);
    SET v = fn_lake_shape_geojson('2d012b12-849c-20c3-8532-2f7a21cfcc58', NULL);
    SELECT IF(JSON_LENGTH(v, '$.features') = 2
              AND JSON_UNQUOTE(JSON_EXTRACT(v, '$.features[0].properties.kind')) = 'line'
              AND JSON_UNQUOTE(JSON_EXTRACT(v, '$.features[1].geometry.type')) = 'Polygon'
              AND JSON_EXTRACT(v, '$.features[1].geometry.coordinates[0][0][0]') = -79.3
              AND fn_lake_shape_geojson('3d012b12-849c-20c3-8532-2f7a21cfcc58', NULL) IS NULL,
              'TEST 5 PASS: lake shapes line first, NULL without shapes',
              'TEST 5 FAIL: fn_lake_shape_geojson wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 6: fn_lake_shape_geojson with @detail simplifies a many-vertex line to fewer vertices
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_06 //
CREATE PROCEDURE test_06()
BEGIN
    DECLARE v_full JSON;
    DECLARE v_map JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 6 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL t_shape('2d012b12-849c-20c3-8532-2f7a21cfcc58', 900009,
      'LINESTRING(-79 45, -78.9 45.001, -78.8 45, -78.7 45.001, -78.6 45, -78.5 45.001, -78.4 45, -78.3 45.001, -78.2 45)', 1);
    SET v_full = fn_lake_shape_geojson('2d012b12-849c-20c3-8532-2f7a21cfcc58', NULL);
    SET v_map  = fn_lake_shape_geojson('2d012b12-849c-20c3-8532-2f7a21cfcc58', 3);
    SELECT IF(JSON_LENGTH(v_full, '$.features[0].geometry.coordinates') = 9
              AND JSON_LENGTH(v_map, '$.features[0].geometry.coordinates') < 9,
              'TEST 6 PASS: detail 3 reduces the 9-vertex line',
              'TEST 6 FAIL: @detail simplification wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 7: fn_barriers_bbox_geojson returns dams and waterfalls in the box as points, named first
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_07 //
CREATE PROCEDURE test_07()
BEGIN
    DECLARE v JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 7 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO lake_dam (lake_dam_id, lake_dam_name, lake_dam_type, lat, lon, bar_deg)
    VALUES ('a0000000-0000-4000-8000-000000000001', NULL, NULL, -84.5, -179.5, NULL),
           ('a0000000-0000-4000-8000-000000000002', 'Test Dam', 'Dam', -84.6, -179.6, 90),
           ('a0000000-0000-4000-8000-000000000003', 'Far Dam', 'Dam', -80.0, -179.6, NULL);
    INSERT INTO lake_waterfall (lake_waterfall_id, lake_waterfall_name, lat, lon)
    VALUES ('b0000000-0000-4000-8000-000000000001', 'Test Falls', -84.7, -179.7);
    SET v = fn_barriers_bbox_geojson(-179.9, -84.9, -179.0, -84.0, NULL);
    SELECT IF(JSON_LENGTH(v, '$.features') = 3
              AND JSON_UNQUOTE(JSON_EXTRACT(v, '$.features[2].properties.id')) = 'a0000000-0000-4000-8000-000000000001'
              AND JSON_UNQUOTE(JSON_EXTRACT(v, '$.features[0].properties.barrier')) IN ('dam', 'waterfall')
              AND JSON_EXTRACT(v, '$.features[0].geometry.coordinates[0]') < -179
              AND JSON_EXTRACT(v, '$.features[0].properties.barDeg') = 90
              AND JSON_TYPE(JSON_EXTRACT(v, '$.features[2].properties.barDeg')) = 'NULL',
              'TEST 7 PASS: 3 barriers in the box, unnamed last, [lon, lat], barDeg',
              'TEST 7 FAIL: fn_barriers_bbox_geojson wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 8: fn_lake_barriers_json lists one water body's waterfalls and dams; [] when it has none
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_08 //
CREATE PROCEDURE test_08()
BEGIN
    DECLARE v JSON;
    DECLARE v_none JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 8 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO lake_dam (lake_dam_id, lake_id, lake_dam_name, CGNDB, lat, lon, link_method, link_distance_m, bar_deg)
    VALUES ('a0000000-0000-4000-8000-000000000011', '4d012b12-849c-20c3-8532-2f7a21cfcc58', 'Dam B', 'ZZT11', 45, -79,
            'chn_network', 12, 35);
    INSERT INTO lake_waterfall (lake_waterfall_id, lake_id, lake_waterfall_name, lat, lon, link_method)
    VALUES ('b0000000-0000-4000-8000-000000000011', '4d012b12-849c-20c3-8532-2f7a21cfcc58', 'Falls A', 45.1, -79,
            'manual');
    SET v = fn_lake_barriers_json('4d012b12-849c-20c3-8532-2f7a21cfcc58');
    SET v_none = fn_lake_barriers_json('5d012b12-849c-20c3-8532-2f7a21cfcc58');
    SELECT IF(JSON_LENGTH(v, '$.dams') = 1 AND JSON_LENGTH(v, '$.waterfalls') = 1
              AND JSON_UNQUOTE(JSON_EXTRACT(v, '$.dams[0].CGNDB')) = 'ZZT11'
              AND JSON_EXTRACT(v, '$.dams[0].linkDistanceM') = 12
              AND JSON_UNQUOTE(JSON_EXTRACT(v, '$.waterfalls[0].linkMethod')) = 'manual'
              AND JSON_EXTRACT(v, '$.dams[0].barDeg') = 35
              AND JSON_TYPE(JSON_EXTRACT(v, '$.waterfalls[0].barDeg')) = 'NULL'
              AND JSON_LENGTH(v_none, '$.dams') = 0 AND JSON_LENGTH(v_none, '$.waterfalls') = 0,
              'TEST 8 PASS: lake barriers listed, empty arrays when none',
              'TEST 8 FAIL: fn_lake_barriers_json wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 9: fn_lake_map_list_json lists a water body's maps oldest first, without the file bytes
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_09 //
CREATE PROCEDURE test_09()
BEGIN
    DECLARE v JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 9 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO lake_map (lake_map_id, lake_map_ownerid, lake_map_pic, lake_map_source, lake_map_author, lake_map_link,
                          lake_map_label, lake_map_type, lake_map_kind, lake_map_hash, lake_map_stamp)
    VALUES (900011, '4d012b12-849c-20c3-8532-2f7a21cfcc58', 0x89504E47, 'src', 'me', '', 'b.png', 2, 1, 0x02, '2026-02-01'),
           (900010, '4d012b12-849c-20c3-8532-2f7a21cfcc58', 0x89504E47, 'src', 'me', '', 'a.png', 2, 1, 0x01, '2026-01-01');
    SET v = fn_lake_map_list_json('4d012b12-849c-20c3-8532-2f7a21cfcc58');
    SELECT IF(JSON_LENGTH(v) = 2 AND JSON_EXTRACT(v, '$[0].id') = 900010
              AND JSON_UNQUOTE(JSON_EXTRACT(v, '$[1].label')) = 'b.png'
              AND JSON_CONTAINS_PATH(v, 'one', '$[0].pic') = 0
              AND JSON_LENGTH(fn_lake_map_list_json('5d012b12-849c-20c3-8532-2f7a21cfcc58')) = 0,
              'TEST 9 PASS: maps listed oldest first, no bytes, [] when none',
              'TEST 9 FAIL: fn_lake_map_list_json wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 10: fn_lake_map_pic serves the bytes only to the owning water body
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_10 //
CREATE PROCEDURE test_10()
BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 10 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO lake_map (lake_map_id, lake_map_ownerid, lake_map_pic, lake_map_source, lake_map_author, lake_map_link,
                          lake_map_hash)
    VALUES (900012, '4d012b12-849c-20c3-8532-2f7a21cfcc58', 0x89504E470D0A, 'src', 'me', '', 0x03);
    SELECT IF(fn_lake_map_pic('4d012b12-849c-20c3-8532-2f7a21cfcc58', 900012) = 0x89504E470D0A
              AND fn_lake_map_pic('5d012b12-849c-20c3-8532-2f7a21cfcc58', 900012) IS NULL,
              'TEST 10 PASS: map bytes served to the owner only',
              'TEST 10 FAIL: fn_lake_map_pic wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 11: a shape bigger than the default 256 KB sort buffer still comes back (bbox and whole-lake reads)
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_11 //
CREATE PROCEDURE test_11()
BEGIN
    DECLARE v_wkt LONGTEXT DEFAULT 'LINESTRING(';
    DECLARE v_i INT DEFAULT 0;
    DECLARE v JSON;
    DECLARE v_lake JSON;
    DECLARE v_sort BIGINT DEFAULT @@SESSION.sort_buffer_size;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 11 FAIL: unexpected SQL error' AS message; END;
    SET SESSION sort_buffer_size = 262144;
    WHILE v_i < 20000 DO
        SET v_wkt = CONCAT(v_wkt, IF(v_i = 0, '', ','), -179.8 + v_i * 0.00003, ' ', -84.5 + (v_i % 2) * 0.0001);
        SET v_i = v_i + 1;
    END WHILE;
    START TRANSACTION;
    CALL t_shape('6d012b12-849c-20c3-8532-2f7a21cfcc58', 900013, CONCAT(v_wkt, ')'), 2);
    CALL t_shape('6d012b12-849c-20c3-8532-2f7a21cfcc58', 900014, 'LINESTRING(-179.5 -84.5, -179.4 -84.4)', 1);
    SET v = fn_shapes_bbox_geojson(-179.9, -84.9, -179.0, -84.0, 22, NULL);
    SET v_lake = fn_lake_shape_geojson('6d012b12-849c-20c3-8532-2f7a21cfcc58', NULL);
    SELECT IF(JSON_LENGTH(v, '$.features') = 2 AND JSON_LENGTH(v, '$.features[0].geometry.coordinates') = 20000
              AND JSON_LENGTH(v_lake, '$.features') = 2 AND @@SESSION.sort_buffer_size = 262144,
              'TEST 11 PASS: 20,000-point shape read, sort buffer restored',
              'TEST 11 FAIL: large shape read wrong') AS message;
    ROLLBACK;
    SET SESSION sort_buffer_size = v_sort;
END //

-- ----------------------------------------------------------------
-- TEST 12: Lake_Shape_index follows Lake_Shape: insert adds the row (length, rectangle), update moves it, delete drops it
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_12 //
CREATE PROCEDURE test_12()
BEGIN
    DECLARE v_ins INT;
    DECLARE v_upd INT;
    DECLARE v_del INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 12 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL t_shape('7d012b12-849c-20c3-8532-2f7a21cfcc58', 900015, 'LINESTRING(-179.5 -84.5, -179.4 -84.4)', 1);
    SELECT COUNT(*) INTO v_ins FROM Lake_Shape_index
     WHERE lake_id = '7d012b12-849c-20c3-8532-2f7a21cfcc58' AND Lake_Shape_id = 900015 AND Lake_Shape_type = 1
       AND len_m BETWEEN 11000 AND 12000 AND MBRCovers(env, ST_GeomFromText('POINT(-179.5 -84.5)', 0));
    UPDATE Lake_Shape SET Lake_Shape_shape = ST_GeomFromText('LINESTRING(-170.5 -84.5, -170.4 -84.4)', 4326, 'axis-order=long-lat')
     WHERE Lake_Shape_id = 900015;
    SELECT COUNT(*) INTO v_upd FROM Lake_Shape_index WHERE Lake_Shape_id = 900015 AND MBRCovers(env, ST_GeomFromText('POINT(-170.5 -84.5)', 0))
       AND NOT MBRCovers(env, ST_GeomFromText('POINT(-179.5 -84.5)', 0));
    DELETE FROM Lake_Shape WHERE Lake_Shape_id = 900015;
    SELECT COUNT(*) INTO v_del FROM Lake_Shape_index WHERE Lake_Shape_id = 900015;
    SELECT IF(v_ins = 1 AND v_upd = 1 AND v_del = 0, 'TEST 12 PASS: Lake_Shape_index follows insert, update, delete',
                                                     'TEST 12 FAIL: Lake_Shape_index out of step') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 13: sp_lake_shape_index_fill rebuilds one water body's missing index rows (and the bbox read finds it again)
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_13 //
CREATE PROCEDURE test_13()
BEGIN
    DECLARE v_gone INT;
    DECLARE v_back INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 13 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL t_shape('7d012b12-849c-20c3-8532-2f7a21cfcc58', 900016, 'LINESTRING(-179.5 -84.5, -179.4 -84.4)', 1);
    DELETE FROM Lake_Shape_index WHERE lake_id = '7d012b12-849c-20c3-8532-2f7a21cfcc58';
    SET v_gone = JSON_LENGTH(fn_shapes_bbox_geojson(-179.9, -84.9, -179.0, -84.0, 22, NULL), '$.features');
    CALL sp_lake_shape_index_fill('7d012b12-849c-20c3-8532-2f7a21cfcc58');
    SET v_back = JSON_LENGTH(fn_shapes_bbox_geojson(-179.9, -84.9, -179.0, -84.0, 22, NULL), '$.features');
    SELECT IF(v_gone = 0 AND v_back = 1, 'TEST 13 PASS: index fill brings the shape back to the bbox read',
                                         'TEST 13 FAIL: sp_lake_shape_index_fill wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 14: fn_lake_map_pic_size / fn_lake_map_pic_part read a file in byte ranges, owner only
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_14 //
CREATE PROCEDURE test_14()
BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 14 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO lake_map (lake_map_id, lake_map_ownerid, lake_map_pic, lake_map_source, lake_map_author, lake_map_link,
                          lake_map_hash)
    VALUES (900014, '4d012b12-849c-20c3-8532-2f7a21cfcc58', 0x89504E470D0A1A0A0102, 'src', 'me', '', 0x04);
    SELECT IF(fn_lake_map_pic_size('4d012b12-849c-20c3-8532-2f7a21cfcc58', 900014) = 10
              AND fn_lake_map_pic_size('5d012b12-849c-20c3-8532-2f7a21cfcc58', 900014) IS NULL
              AND fn_lake_map_pic_part('4d012b12-849c-20c3-8532-2f7a21cfcc58', 900014, 0, 4) = 0x89504E47
              AND fn_lake_map_pic_part('4d012b12-849c-20c3-8532-2f7a21cfcc58', 900014, 8, 4) = 0x0102
              AND LENGTH(fn_lake_map_pic_part('4d012b12-849c-20c3-8532-2f7a21cfcc58', 900014, 10, 4)) = 0
              AND fn_lake_map_pic_part('5d012b12-849c-20c3-8532-2f7a21cfcc58', 900014, 0, 4) IS NULL,
              'TEST 14 PASS: file size and byte ranges, owner only',
              'TEST 14 FAIL: fn_lake_map_pic_size / _part wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 15: a collection (a line plus a stray point, ST_GeometryType GEOMCOLLECTION) has the line's length, in
--          fn_shape_length_m and in Lake_Shape_index (was 0 until 2026-12-07: Salt River, 11 shapes)
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_15 //
CREATE PROCEDURE test_15()
BEGIN
    DECLARE v_line DOUBLE; DECLARE v_coll DOUBLE; DECLARE v_idx DOUBLE;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 15 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    SET v_line = fn_shape_length_m(ST_GeomFromText('LINESTRING(-179.5 -84.5, -179.4 -84.4)', 4326, 'axis-order=long-lat'));
    SET v_coll = fn_shape_length_m(ST_GeomFromText('GEOMETRYCOLLECTION(POINT(-179.6 -84.6), LINESTRING(-179.5 -84.5, -179.4 -84.4))',
                                                   4326, 'axis-order=long-lat'));
    CALL t_shape('6d012b12-849c-20c3-8532-2f7a21cfcc58', 900115,
                 'GEOMETRYCOLLECTION(POINT(-179.6 -84.6), LINESTRING(-179.5 -84.5, -179.4 -84.4))', 1);
    SELECT len_m INTO v_idx FROM Lake_Shape_index WHERE Lake_Shape_id = 900115;
    SELECT IF(v_line > 11000 AND ABS(v_coll - v_line) < 0.001 AND ABS(v_idx - v_line) < 0.001,
              'TEST 15 PASS: a collection has its line length (function and index)',
              CONCAT('TEST 15 FAIL: line ', v_line, ' collection ', v_coll, ' index ', v_idx)) AS message;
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
CALL test_09();
CALL test_10();
CALL test_11();
CALL test_12();
CALL test_13();
CALL test_14();
CALL test_15();

DROP PROCEDURE IF EXISTS test_01;
DROP PROCEDURE IF EXISTS test_02;
DROP PROCEDURE IF EXISTS test_03;
DROP PROCEDURE IF EXISTS test_04;
DROP PROCEDURE IF EXISTS test_05;
DROP PROCEDURE IF EXISTS test_06;
DROP PROCEDURE IF EXISTS test_07;
DROP PROCEDURE IF EXISTS test_08;
DROP PROCEDURE IF EXISTS test_09;
DROP PROCEDURE IF EXISTS test_10;
DROP PROCEDURE IF EXISTS test_11;
DROP PROCEDURE IF EXISTS test_12;
DROP PROCEDURE IF EXISTS test_13;
DROP PROCEDURE IF EXISTS test_14;
DROP PROCEDURE IF EXISTS test_15;
DROP PROCEDURE IF EXISTS t_shape;
