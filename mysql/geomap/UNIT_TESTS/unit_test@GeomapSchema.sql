-- MySQL geomap unit tests: placement of the geomap tables (script01_createTable.sql, 2026-12-14).
-- One PROCEDURE per test, own handler.
SET NAMES utf8mb4;

DELIMITER //

-- ----------------------------------------------------------------
-- TEST 1: every geomap table is in the general tablespace `geomap`
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_01 //
CREATE PROCEDURE test_01()
BEGIN
    DECLARE v_n INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION SELECT 'TEST 1 FAIL: unexpected SQL error' AS message;
    -- INNODB_TABLES names a table 'db/table' (lower case where lower_case_table_names is set)
    SELECT COUNT(*) INTO v_n FROM information_schema.innodb_tables t
      JOIN information_schema.innodb_tablespaces s ON s.space = t.space
     WHERE s.name = 'geomap'
       AND LOWER(t.name) IN (LOWER(CONCAT(DATABASE(), '/nhd_flowline')), LOWER(CONCAT(DATABASE(), '/nhd_catchment')),
                             LOWER(CONCAT(DATABASE(), '/nhd_plusflow')), LOWER(CONCAT(DATABASE(), '/nhd_flowline_vaa')),
                             LOWER(CONCAT(DATABASE(), '/wbd_huc')));
    SELECT IF(v_n = 5, 'TEST 1 PASS: all 5 tables are in tablespace geomap',
                       'TEST 1 FAIL: a table is outside tablespace geomap') AS message;
END //

DELIMITER ;

CALL test_01();

DROP PROCEDURE IF EXISTS test_01;
