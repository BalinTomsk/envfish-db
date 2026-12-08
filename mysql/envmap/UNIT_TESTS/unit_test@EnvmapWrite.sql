-- MySQL envmap unit tests: the lake_map write procedures (script02_Proc.sql) used by the envmap service, and
-- sp_merge_lakes (tests 8-9).
-- One PROCEDURE per test, own handler, own transaction, ROLLBACK.
SET NAMES utf8mb4;

DELIMITER //

-- ----------------------------------------------------------------
-- TEST 1: insert stores a file, lower-cases the owner; the list and the bytes read it back
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_01 //
CREATE PROCEDURE test_01()
BEGIN
    DECLARE v_id INT; DECLARE v_st VARCHAR(16); DECLARE v JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 1 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL sp_lake_map_insert('A55CAADF-2892-E811-9104-00155D007B12', _binary'\x89PNGfake', 2, 1, 'src', 'me', '',
                            'map.png', NULL, 45.5, -79.1, NULL, '2026-12-01 10:00:00', v_id, v_st);
    SET v = fn_lake_map_list_json('a55caadf-2892-e811-9104-00155d007b12');
    SELECT IF(v_st = 'created' AND v_id > 0
              AND JSON_EXTRACT(v, CONCAT('$[', JSON_LENGTH(v) - 1, '].label')) IS NOT NULL
              AND JSON_CONTAINS(v, JSON_OBJECT('id', v_id, 'label', 'map.png', 'kind', 1))
              AND fn_lake_map_pic('a55caadf-2892-e811-9104-00155d007b12', v_id) = _binary'\x89PNGfake',
              'TEST 1 PASS: insert stores the file, list and bytes read it',
              'TEST 1 FAIL: insert or read-back wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 2: the same file twice on one water body is 'existing' with the first id; on another water body it is new
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_02 //
CREATE PROCEDURE test_02()
BEGIN
    DECLARE v_a INT; DECLARE v_b INT; DECLARE v_c INT;
    DECLARE s_a VARCHAR(16); DECLARE s_b VARCHAR(16); DECLARE s_c VARCHAR(16);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 2 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL sp_lake_map_insert('0e012b12-849c-20c3-8532-2f7a21cfcc58', _binary'pdfbytes', 8, 2, '', '', '', 'a.pdf',
                            NULL, NULL, NULL, NULL, NULL, v_a, s_a);
    CALL sp_lake_map_insert('0e012b12-849c-20c3-8532-2f7a21cfcc58', _binary'pdfbytes', 8, 2, 'x', 'y', '', 'b.pdf',
                            NULL, NULL, NULL, NULL, NULL, v_b, s_b);
    CALL sp_lake_map_insert('1e012b12-849c-20c3-8532-2f7a21cfcc58', _binary'pdfbytes', 8, 2, '', '', '', 'a.pdf',
                            NULL, NULL, NULL, NULL, NULL, v_c, s_c);
    SELECT IF(s_a = 'created' AND s_b = 'existing' AND v_b = v_a AND s_c = 'created' AND v_c <> v_a,
              'TEST 2 PASS: dedup per water body (owner, hash)',
              'TEST 2 FAIL: dedup wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 3: two different links (no file) on one water body are two rows; the bytes are empty, not NULL
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_03 //
CREATE PROCEDURE test_03()
BEGIN
    DECLARE v_a INT; DECLARE v_b INT; DECLARE s_a VARCHAR(16); DECLARE s_b VARCHAR(16);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 3 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL sp_lake_map_insert('2e012b12-849c-20c3-8532-2f7a21cfcc58', NULL, 0, 4, NULL, NULL, 'https://a.example/1',
                            NULL, NULL, NULL, NULL, NULL, NULL, v_a, s_a);
    CALL sp_lake_map_insert('2e012b12-849c-20c3-8532-2f7a21cfcc58', NULL, 0, 4, NULL, NULL, 'https://a.example/2',
                            NULL, NULL, NULL, NULL, NULL, NULL, v_b, s_b);
    SELECT IF(s_a = 'created' AND s_b = 'created' AND v_a <> v_b
              AND JSON_LENGTH(fn_lake_map_list_json('2e012b12-849c-20c3-8532-2f7a21cfcc58')) = 2
              AND LENGTH(fn_lake_map_pic('2e012b12-849c-20c3-8532-2f7a21cfcc58', v_a)) = 0,
              'TEST 3 PASS: two links are two rows with empty bytes',
              'TEST 3 FAIL: link rows wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 4: update changes metadata and keeps the bytes when p_pic is NULL; another owner gets 'not_found'
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_04 //
CREATE PROCEDURE test_04()
BEGIN
    DECLARE v_id INT; DECLARE s VARCHAR(16); DECLARE s_up VARCHAR(16); DECLARE s_other VARCHAR(16);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 4 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL sp_lake_map_insert('3e012b12-849c-20c3-8532-2f7a21cfcc58', _binary'jpgbytes', 1, 8, 's', 'a', '', 'p.jpg',
                            NULL, NULL, NULL, NULL, NULL, v_id, s);
    CALL sp_lake_map_update('3e012b12-849c-20c3-8532-2f7a21cfcc58', v_id, NULL, 1, 1, 'new src', 'new author', '',
                            'p.jpg', 'bay', 46.0, -80.0, 'tag', NULL, s_up);
    CALL sp_lake_map_update('4e012b12-849c-20c3-8532-2f7a21cfcc58', v_id, NULL, 1, 1, 'x', 'x', '', 'p.jpg',
                            NULL, NULL, NULL, NULL, NULL, s_other);
    SELECT IF(s_up = 'updated' AND s_other = 'not_found'
              AND JSON_CONTAINS(fn_lake_map_list_json('3e012b12-849c-20c3-8532-2f7a21cfcc58'),
                                JSON_OBJECT('id', v_id, 'kind', 1, 'source', 'new src', 'location', 'bay'))
              AND fn_lake_map_pic('3e012b12-849c-20c3-8532-2f7a21cfcc58', v_id) = _binary'jpgbytes',
              'TEST 4 PASS: update keeps bytes, owner check holds',
              'TEST 4 FAIL: update wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 5: update with new bytes replaces them; an update that equals another row is 'duplicate', nothing written
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_05 //
CREATE PROCEDURE test_05()
BEGIN
    DECLARE v_a INT; DECLARE v_b INT; DECLARE s VARCHAR(16); DECLARE s_new VARCHAR(16); DECLARE s_dup VARCHAR(16);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 5 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL sp_lake_map_insert('5e012b12-849c-20c3-8532-2f7a21cfcc58', _binary'one', 2, 1, '', '', '', 'a.png',
                            NULL, NULL, NULL, NULL, NULL, v_a, s);
    CALL sp_lake_map_insert('5e012b12-849c-20c3-8532-2f7a21cfcc58', _binary'two', 2, 1, '', '', '', 'b.png',
                            NULL, NULL, NULL, NULL, NULL, v_b, s);
    CALL sp_lake_map_update('5e012b12-849c-20c3-8532-2f7a21cfcc58', v_a, _binary'three', 2, 1, '', '', '', 'a.png',
                            NULL, NULL, NULL, NULL, NULL, s_new);
    CALL sp_lake_map_update('5e012b12-849c-20c3-8532-2f7a21cfcc58', v_a, _binary'two', 2, 1, '', '', '', 'a.png',
                            NULL, NULL, NULL, NULL, NULL, s_dup);
    SELECT IF(s_new = 'updated' AND s_dup = 'duplicate'
              AND fn_lake_map_pic('5e012b12-849c-20c3-8532-2f7a21cfcc58', v_a) = _binary'three',
              'TEST 5 PASS: bytes replaced, duplicate update refused',
              'TEST 5 FAIL: byte replace or duplicate check wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 6: delete only removes a row of its own water body
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_06 //
CREATE PROCEDURE test_06()
BEGIN
    DECLARE v_id INT; DECLARE s VARCHAR(16); DECLARE s_other VARCHAR(16); DECLARE s_del VARCHAR(16);
    DECLARE s_again VARCHAR(16);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 6 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL sp_lake_map_insert('6e012b12-849c-20c3-8532-2f7a21cfcc58', _binary'gpx', 23, 1, '', '', '', 't.gpx',
                            NULL, NULL, NULL, NULL, NULL, v_id, s);
    CALL sp_lake_map_delete('7e012b12-849c-20c3-8532-2f7a21cfcc58', v_id, s_other);
    CALL sp_lake_map_delete('6e012b12-849c-20c3-8532-2f7a21cfcc58', v_id, s_del);
    CALL sp_lake_map_delete('6e012b12-849c-20c3-8532-2f7a21cfcc58', v_id, s_again);
    SELECT IF(s_other = 'not_found' AND s_del = 'deleted' AND s_again = 'not_found'
              AND JSON_LENGTH(fn_lake_map_list_json('6e012b12-849c-20c3-8532-2f7a21cfcc58')) = 0,
              'TEST 6 PASS: delete checks the owner',
              'TEST 6 FAIL: delete wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 7: insert without an owner is refused (SQLSTATE 45000)
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_07 //
CREATE PROCEDURE test_07()
BEGIN
    DECLARE v_id INT; DECLARE s VARCHAR(16); DECLARE v_refused INT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR SQLSTATE '45000' SET v_refused = 1;
    START TRANSACTION;
    CALL sp_lake_map_insert(NULL, _binary'x', 1, 8, '', '', '', 'x.jpg', NULL, NULL, NULL, NULL, NULL, v_id, s);
    SELECT IF(v_refused = 1, 'TEST 7 PASS: insert without owner refused',
                             'TEST 7 FAIL: insert without owner accepted') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 8: sp_merge_lakes unites a shape type the survivor has, moves the type it lacks, moves dams / waterfalls,
--         drops a map file the survivor already has and moves the other; a second run finds nothing
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_08 //
CREATE PROCEDURE test_08()
BEGIN
    DECLARE v_a DOUBLE; DECLARE v_b DOUBLE; DECLARE v_len DOUBLE;
    DECLARE r JSON; DECLARE r2 JSON;
    DECLARE v_to_shapes INT; DECLARE v_from_left INT; DECLARE v_bar INT; DECLARE v_maps INT; DECLARE v_stamp_kept INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 8 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    -- merged row 8e01..: a river line (type 1) and an outline (type 2); survivor 9e01..: a river line (type 1)
    INSERT INTO Lake_Shape (lake_id, Lake_Shape_id, Lake_Shape_shape, Lake_Shape_type, Lake_Shape_stamp) VALUES
      ('8e012b12-849c-20c3-8532-2f7a21cfcc58', 900081,
       ST_GeomFromText('LINESTRING(-179.5 -84.5, -179.4 -84.4)', 4326, 'axis-order=long-lat'), 1, '2026-01-01 00:00:00'),
      ('8e012b12-849c-20c3-8532-2f7a21cfcc58', 900082,
       ST_GeomFromText('POLYGON((-179.0 -84.0, -178.9 -84.0, -178.9 -83.9, -179.0 -84.0))', 4326, 'axis-order=long-lat'), 2,
       '2026-01-02 00:00:00'),
      ('9e012b12-849c-20c3-8532-2f7a21cfcc58', 900083,
       ST_GeomFromText('LINESTRING(-170.5 -84.5, -170.4 -84.4)', 4326, 'axis-order=long-lat'), 1, '2026-01-03 00:00:00');
    SELECT len_m INTO v_a FROM Lake_Shape_index WHERE Lake_Shape_id = 900081;
    SELECT len_m INTO v_b FROM Lake_Shape_index WHERE Lake_Shape_id = 900083;
    INSERT INTO lake_dam (lake_dam_id, lake_id, lat, lon, link_method, bar_deg)
    VALUES ('a0000000-0000-4000-8000-000000000081', '8e012b12-849c-20c3-8532-2f7a21cfcc58', -84.45, -179.45, 'manual', 45);
    INSERT INTO lake_waterfall (lake_waterfall_id, lake_id, lat, lon, link_method)
    VALUES ('a0000000-0000-4000-8000-000000000082', '8e012b12-849c-20c3-8532-2f7a21cfcc58', -84.45, -179.44, 'manual');
    INSERT INTO lake_map (lake_map_id, lake_map_ownerid, lake_map_pic, lake_map_source, lake_map_author, lake_map_link,
                          lake_map_hash) VALUES
      (900081, '8e012b12-849c-20c3-8532-2f7a21cfcc58', _binary'same', '', '', '', 0x81),
      (900082, '8e012b12-849c-20c3-8532-2f7a21cfcc58', _binary'only', '', '', '', 0x82),
      (900083, '9e012b12-849c-20c3-8532-2f7a21cfcc58', _binary'same', '', '', '', 0x81);

    CALL sp_merge_lakes('8E012B12-849C-20C3-8532-2F7A21CFCC58', '9e012b12-849c-20c3-8532-2f7a21cfcc58', r);
    CALL sp_merge_lakes('8e012b12-849c-20c3-8532-2f7a21cfcc58', '9e012b12-849c-20c3-8532-2f7a21cfcc58', r2);

    SELECT COUNT(*) INTO v_to_shapes FROM Lake_Shape
     WHERE lake_id = '9e012b12-849c-20c3-8532-2f7a21cfcc58' AND Lake_Shape_id IN (900082, 900083);
    SELECT (SELECT COUNT(*) FROM Lake_Shape WHERE lake_id = '8e012b12-849c-20c3-8532-2f7a21cfcc58')
         + (SELECT COUNT(*) FROM Lake_Shape WHERE Lake_Shape_id = 900081)
         + (SELECT COUNT(*) FROM Lake_Shape_index WHERE lake_id = '8e012b12-849c-20c3-8532-2f7a21cfcc58')
      INTO v_from_left;
    SELECT len_m INTO v_len FROM Lake_Shape_index WHERE Lake_Shape_id = 900083;
    SELECT COUNT(*) INTO v_stamp_kept FROM Lake_Shape WHERE Lake_Shape_id = 900082 AND Lake_Shape_stamp = '2026-01-02 00:00:00';
    SELECT (SELECT COUNT(*) FROM lake_dam WHERE lake_dam_id = 'a0000000-0000-4000-8000-000000000081'
                                            AND lake_id = '9e012b12-849c-20c3-8532-2f7a21cfcc58' AND bar_deg = 45)
         + (SELECT COUNT(*) FROM lake_waterfall WHERE lake_waterfall_id = 'a0000000-0000-4000-8000-000000000082'
                                                  AND lake_id = '9e012b12-849c-20c3-8532-2f7a21cfcc58')
      INTO v_bar;
    SELECT COUNT(*) INTO v_maps FROM lake_map
     WHERE (lake_map_ownerid = '9e012b12-849c-20c3-8532-2f7a21cfcc58' AND lake_map_id IN (900082, 900083))
        OR lake_map_id = 900081;
    SELECT IF(v_to_shapes = 2 AND v_from_left = 0 AND ABS(v_len - (v_a + v_b)) < 1 AND v_stamp_kept = 1 AND v_bar = 2
              AND v_maps = 2
              AND r = JSON_OBJECT('shapesUnited', 1, 'shapesMoved', 1, 'dams', 1, 'waterfalls', 1, 'mapsMoved', 1, 'mapsDropped', 1)
              AND r2 = JSON_OBJECT('shapesUnited', 0, 'shapesMoved', 0, 'dams', 0, 'waterfalls', 0, 'mapsMoved', 0, 'mapsDropped', 0),
              'TEST 8 PASS: merge unites, moves shapes / barriers / maps; second run does nothing',
              CONCAT('TEST 8 FAIL: ', COALESCE(CAST(r AS CHAR), 'NULL'), ' to_shapes=', v_to_shapes, ' left=', v_from_left,
                     ' len=', ROUND(v_len), ' a+b=', ROUND(v_a + v_b), ' stamp=', v_stamp_kept, ' bar=', v_bar,
                     ' maps=', v_maps)) AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 9: sp_merge_lakes refuses a water body merged into itself (any case) and a NULL id
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_09 //
CREATE PROCEDURE test_09()
BEGIN
    DECLARE r JSON; DECLARE v_refused INT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR SQLSTATE '45000' SET v_refused = v_refused + 1;
    START TRANSACTION;
    CALL sp_merge_lakes('8e012b12-849c-20c3-8532-2f7a21cfcc58', '8E012B12-849C-20C3-8532-2F7A21CFCC58', r);
    CALL sp_merge_lakes(NULL, '8e012b12-849c-20c3-8532-2f7a21cfcc58', r);
    CALL sp_merge_lakes('8e012b12-849c-20c3-8532-2f7a21cfcc58', NULL, r);
    SELECT IF(v_refused = 3, 'TEST 9 PASS: merge into itself / NULL id refused',
                             'TEST 9 FAIL: merge into itself / NULL id accepted') AS message;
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

DROP PROCEDURE IF EXISTS test_01;
DROP PROCEDURE IF EXISTS test_02;
DROP PROCEDURE IF EXISTS test_03;
DROP PROCEDURE IF EXISTS test_04;
DROP PROCEDURE IF EXISTS test_05;
DROP PROCEDURE IF EXISTS test_06;
DROP PROCEDURE IF EXISTS test_07;
DROP PROCEDURE IF EXISTS test_08;
DROP PROCEDURE IF EXISTS test_09;
