-- MySQL unit tests for sp_MergeLakes (mysql/script02_Proc.sql): the news half of MSSQL dbo.sp_MergeLakes. After two
-- water bodies are merged in SQL Server, CALL sp_MergeLakes(<merged lake>, <survivor>) moves every news article of
-- the merged lake to the survivor. Same arguments, same order as the MSSQL procedure.
--
-- STRUCTURE: one stored PROCEDURE per test, each with its own EXIT HANDLER and its own transaction, rolled back at
-- the end (see envfish-db/CLAUDE.md "Structure MySQL unit tests"). Tests assert on the news rows, not on the
-- procedure's result row (MySQL cannot capture a CALLed procedure's result set).
SET NAMES utf8mb4;

DELIMITER //

-- ----------------------------------------------------------------
-- TEST 1: every article of the merged lake moves to the survivor
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_01_merge_moves_articles //
CREATE PROCEDURE test_01_merge_moves_articles()
BEGIN
    DECLARE v_on_to INT;
    DECLARE v_on_from INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SELECT 'TEST 1 FAIL: unexpected SQL error' AS message;
    END;

    START TRANSACTION;
    INSERT INTO news (news_id, news_title, news_publish, lake_id) VALUES
        ('c1000000-0000-0000-0000-000000000001', 'Merged lake story 1', 1, 'f1000000-0000-0000-0000-00000000000a'),
        ('c1000000-0000-0000-0000-000000000002', 'Merged lake story 2', 0, 'f1000000-0000-0000-0000-00000000000a');

    CALL sp_MergeLakes('f1000000-0000-0000-0000-00000000000a', 'f1000000-0000-0000-0000-00000000000b');

    SELECT COUNT(*) INTO v_on_to FROM news
     WHERE news_id IN ('c1000000-0000-0000-0000-000000000001', 'c1000000-0000-0000-0000-000000000002')
       AND lake_id = 'f1000000-0000-0000-0000-00000000000b';
    SELECT COUNT(*) INTO v_on_from FROM news WHERE lake_id = 'f1000000-0000-0000-0000-00000000000a';

    SELECT CASE WHEN v_on_to = 2 AND v_on_from = 0
                THEN 'TEST 1 PASS: both articles moved to the survivor'
                ELSE 'TEST 1 FAIL: articles not moved to the survivor' END AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 2: articles of other lakes and the survivor's own articles stay as they are
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_02_merge_keeps_other_lakes //
CREATE PROCEDURE test_02_merge_keeps_other_lakes()
BEGIN
    DECLARE v_other INT;
    DECLARE v_own INT;
    DECLARE v_none INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SELECT 'TEST 2 FAIL: unexpected SQL error' AS message;
    END;

    START TRANSACTION;
    INSERT INTO news (news_id, news_title, news_publish, lake_id) VALUES
        ('c2000000-0000-0000-0000-000000000001', 'Other lake story', 1, 'f2000000-0000-0000-0000-00000000000c'),
        ('c2000000-0000-0000-0000-000000000002', 'Survivor story', 1, 'f2000000-0000-0000-0000-00000000000b'),
        ('c2000000-0000-0000-0000-000000000003', 'No lake story', 1, NULL);

    CALL sp_MergeLakes('f2000000-0000-0000-0000-00000000000a', 'f2000000-0000-0000-0000-00000000000b');

    SELECT COUNT(*) INTO v_other FROM news
     WHERE news_id = 'c2000000-0000-0000-0000-000000000001' AND lake_id = 'f2000000-0000-0000-0000-00000000000c';
    SELECT COUNT(*) INTO v_own FROM news
     WHERE news_id = 'c2000000-0000-0000-0000-000000000002' AND lake_id = 'f2000000-0000-0000-0000-00000000000b';
    SELECT COUNT(*) INTO v_none FROM news
     WHERE news_id = 'c2000000-0000-0000-0000-000000000003' AND lake_id IS NULL;

    SELECT CASE WHEN v_other = 1 AND v_own = 1 AND v_none = 1
                THEN 'TEST 2 PASS: other lakes and survivor articles unchanged'
                ELSE 'TEST 2 FAIL: an article of another lake was changed' END AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 3: a merge is not an edit -- edit_stamp, stamp, news_stamp and has_photo0 stay
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_03_merge_is_not_an_edit //
CREATE PROCEDURE test_03_merge_is_not_an_edit()
BEGIN
    DECLARE v_same INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SELECT 'TEST 3 FAIL: unexpected SQL error' AS message;
    END;

    START TRANSACTION;
    INSERT INTO news (news_id, news_title, news_publish, lake_id, news_stamp, stamp, edit_stamp, news_photo0) VALUES
        ('c3000000-0000-0000-0000-000000000001', 'Photo story', 1, 'f3000000-0000-0000-0000-00000000000a',
         '2025-05-01 10:00:00', '2025-05-02 10:00:00', NULL, 0x0102),
        ('c3000000-0000-0000-0000-000000000002', 'Edited story', 1, 'f3000000-0000-0000-0000-00000000000a',
         '2025-06-01 10:00:00', '2025-06-02 10:00:00', '2025-06-03 10:00:00', NULL);

    CALL sp_MergeLakes('f3000000-0000-0000-0000-00000000000a', 'f3000000-0000-0000-0000-00000000000b');

    SELECT COUNT(*) INTO v_same FROM news
     WHERE lake_id = 'f3000000-0000-0000-0000-00000000000b'
       AND ((news_id = 'c3000000-0000-0000-0000-000000000001' AND news_stamp = '2025-05-01 10:00:00'
             AND stamp = '2025-05-02 10:00:00' AND edit_stamp IS NULL AND has_photo0 = 1)
         OR (news_id = 'c3000000-0000-0000-0000-000000000002' AND news_stamp = '2025-06-01 10:00:00'
             AND stamp = '2025-06-02 10:00:00' AND edit_stamp = '2025-06-03 10:00:00' AND has_photo0 = 0));

    SELECT CASE WHEN v_same = 2
                THEN 'TEST 3 PASS: moved articles keep their stamps and photo flag'
                ELSE 'TEST 3 FAIL: the move changed a stamp or the photo flag' END AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 4: merging a lake into itself is refused and changes nothing
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_04_merge_same_id_refused //
CREATE PROCEDURE test_04_merge_same_id_refused()
BEGIN
    DECLARE v_kept INT;
    DECLARE v_refused INT DEFAULT 0;

    START TRANSACTION;
    INSERT INTO news (news_id, news_title, news_publish, lake_id) VALUES
        ('c4000000-0000-0000-0000-000000000001', 'Same lake story', 1, 'f4000000-0000-0000-0000-00000000000a');
    BEGIN
        DECLARE EXIT HANDLER FOR SQLSTATE '45000' SET v_refused = 1;
        CALL sp_MergeLakes('f4000000-0000-0000-0000-00000000000a', 'f4000000-0000-0000-0000-00000000000a');
    END;
    SELECT COUNT(*) INTO v_kept FROM news
     WHERE news_id = 'c4000000-0000-0000-0000-000000000001' AND lake_id = 'f4000000-0000-0000-0000-00000000000a';

    SELECT CASE WHEN v_refused = 1 AND v_kept = 1
                THEN 'TEST 4 PASS: a merge into itself is refused'
                ELSE 'TEST 4 FAIL: a merge into itself was not refused' END AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 5: a missing id is refused
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_05_merge_null_id_refused //
CREATE PROCEDURE test_05_merge_null_id_refused()
BEGIN
    DECLARE v_kept INT;
    DECLARE v_refused INT DEFAULT 0;

    START TRANSACTION;
    INSERT INTO news (news_id, news_title, news_publish, lake_id) VALUES
        ('c5000000-0000-0000-0000-000000000001', 'Null target story', 1, 'f5000000-0000-0000-0000-00000000000a');
    BEGIN
        DECLARE EXIT HANDLER FOR SQLSTATE '45000' SET v_refused = 1;
        CALL sp_MergeLakes('f5000000-0000-0000-0000-00000000000a', NULL);
    END;
    SELECT COUNT(*) INTO v_kept FROM news
     WHERE news_id = 'c5000000-0000-0000-0000-000000000001' AND lake_id = 'f5000000-0000-0000-0000-00000000000a';

    SELECT CASE WHEN v_refused = 1 AND v_kept = 1
                THEN 'TEST 5 PASS: a NULL survivor id is refused'
                ELSE 'TEST 5 FAIL: a NULL survivor id was not refused' END AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 6: a second run moves nothing more (same ids, upper case GUIDs)
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_06_merge_rerun_and_case //
CREATE PROCEDURE test_06_merge_rerun_and_case()
BEGIN
    DECLARE v_on_to INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SELECT 'TEST 6 FAIL: unexpected SQL error' AS message;
    END;

    START TRANSACTION;
    INSERT INTO news (news_id, news_title, news_publish, lake_id) VALUES
        ('c6000000-0000-0000-0000-000000000001', 'Case story', 1, 'f6000000-0000-0000-0000-00000000000a');

    CALL sp_MergeLakes('F6000000-0000-0000-0000-00000000000A', 'F6000000-0000-0000-0000-00000000000B');
    CALL sp_MergeLakes('F6000000-0000-0000-0000-00000000000A', 'F6000000-0000-0000-0000-00000000000B');

    SELECT COUNT(*) INTO v_on_to FROM news
     WHERE news_id = 'c6000000-0000-0000-0000-000000000001' AND lake_id = 'f6000000-0000-0000-0000-00000000000b';

    SELECT CASE WHEN v_on_to = 1
                THEN 'TEST 6 PASS: upper case ids match, re-run is harmless'
                ELSE 'TEST 6 FAIL: upper case ids or a re-run went wrong' END AS message;
    ROLLBACK;
END //

DELIMITER ;

CALL test_01_merge_moves_articles();
CALL test_02_merge_keeps_other_lakes();
CALL test_03_merge_is_not_an_edit();
CALL test_04_merge_same_id_refused();
CALL test_05_merge_null_id_refused();
CALL test_06_merge_rerun_and_case();

DROP PROCEDURE IF EXISTS test_01_merge_moves_articles;
DROP PROCEDURE IF EXISTS test_02_merge_keeps_other_lakes;
DROP PROCEDURE IF EXISTS test_03_merge_is_not_an_edit;
DROP PROCEDURE IF EXISTS test_04_merge_same_id_refused;
DROP PROCEDURE IF EXISTS test_05_merge_null_id_refused;
DROP PROCEDURE IF EXISTS test_06_merge_rerun_and_case;
