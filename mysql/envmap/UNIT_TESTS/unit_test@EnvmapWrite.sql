-- MySQL envmap unit tests: the lake_map write procedures (script02_Proc.sql) used by the envmap service.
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
