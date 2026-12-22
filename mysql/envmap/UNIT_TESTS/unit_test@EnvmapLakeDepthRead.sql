-- MySQL envmap unit tests: fn_lake_depth_geojson (script02_Funct.sql, 2026-12-22), the depth contours of one water body.
-- One PROCEDURE per test, own handler, own transaction, ROLLBACK. Shapes sit near the south pole, away from real data.
SET NAMES utf8mb4;

DELIMITER //

DROP PROCEDURE IF EXISTS t_outline //
CREATE PROCEDURE t_outline(IN p_lake CHAR(36), IN p_id INT, IN p_wkt LONGTEXT)
BEGIN
    INSERT INTO Lake_Shape (lake_id, Lake_Shape_id, Lake_Shape_shape, Lake_Shape_type)
    VALUES (p_lake, p_id, ST_GeomFromText(p_wkt, 4326, 'axis-order=long-lat'), 2);
END //

DROP PROCEDURE IF EXISTS t_depth //
CREATE PROCEDURE t_depth(IN p_lake CHAR(36), IN p_src VARCHAR(10), IN p_id VARCHAR(64), IN p_kind VARCHAR(4),
                         IN p_m DECIMAL(7,2), IN p_year SMALLINT, IN p_wkt LONGTEXT)
BEGIN
    INSERT INTO lake_depth (lake_id, depth_country, depth_kind, depth_m, depth_year, depth_source, depth_source_id, depth_shape)
    VALUES (p_lake, 'CA', p_kind, p_m, p_year, p_src, p_id, ST_GeomFromText(p_wkt, 4326, 'axis-order=long-lat'));
END //

-- ----------------------------------------------------------------
-- TEST 1: contours inside the outline come back shallowest first, [lon, lat]; the shoreline (0 m) and a neighbour
--         lake's contour (inside the envelope, outside the outline) are left out
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_01 //
CREATE PROCEDURE test_01()
BEGIN
    DECLARE v JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 1 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    -- an L-shaped lake: the envelope's upper right quarter is not water
    CALL t_outline('0e012b12-849c-20c3-8532-2f7a21cfcc58', 910001,
        'POLYGON((-170 -80, -169 -80, -169 -79.6, -169.6 -79.6, -169.6 -79, -170 -79, -170 -80))');
    CALL t_depth(NULL, 'ZZA', 'zzr-1', 'line', 6, 1958, 'LINESTRING(-169.9 -79.9, -169.8 -79.9, -169.8 -79.8)');
    CALL t_depth(NULL, 'ZZA', 'zzr-2', 'line', 2, 1960, 'MULTILINESTRING((-169.95 -79.95, -169.7 -79.95), (-169.9 -79.5, -169.8 -79.4))');
    CALL t_depth(NULL, 'ZZA', 'zzr-3', 'line', 0, 1958, 'LINESTRING(-169.99 -79.99, -169.1 -79.99)');
    CALL t_depth(NULL, 'ZZA', 'zzr-4', 'line', 4, 1978, 'LINESTRING(-169.3 -79.3, -169.2 -79.2)');
    SET v = fn_lake_depth_geojson('0e012b12-849c-20c3-8532-2f7a21cfcc58', NULL, NULL);
    SELECT IF(JSON_LENGTH(v, '$.features') = 2
              AND JSON_EXTRACT(v, '$.features[0].properties.depthM') = 2
              AND JSON_EXTRACT(v, '$.features[1].properties.depthM') = 6
              AND JSON_EXTRACT(v, '$.features[1].geometry.coordinates[0][0]') = -169.9
              AND JSON_EXTRACT(v, '$.maxDepthM') = 6
              AND JSON_EXTRACT(v, '$.yearFrom') = 1958 AND JSON_EXTRACT(v, '$.yearTo') = 1960
              AND JSON_UNQUOTE(JSON_EXTRACT(v, '$.source')) = 'ZZA'
              AND JSON_EXTRACT(v, '$.truncated') = CAST('false' AS JSON),
              'TEST 1 PASS: own contours only, shallowest first, no shoreline',
              'TEST 1 FAIL: contours of the outline wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 2: no outline -> NULL; an outline without contours -> empty features, not truncated
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_02 //
CREATE PROCEDURE test_02()
BEGIN
    DECLARE v JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 2 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL t_outline('1e012b12-849c-20c3-8532-2f7a21cfcc58', 910002, 'POLYGON((-160 -80, -159 -80, -159 -79, -160 -79, -160 -80))');
    SET v = fn_lake_depth_geojson('1e012b12-849c-20c3-8532-2f7a21cfcc58', 3000, 600);
    SELECT IF(fn_lake_depth_geojson('2e012b12-849c-20c3-8532-2f7a21cfcc58', 3000, 600) IS NULL
              AND JSON_LENGTH(v, '$.features') = 0
              AND JSON_EXTRACT(v, '$.truncated') = CAST('false' AS JSON),
              'TEST 2 PASS: NULL without an outline, empty without contours',
              'TEST 2 FAIL: missing outline or contours handled wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 3: two sources over one lake -> only the one with more depth levels; a contour matched to another lake is left out
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_03 //
CREATE PROCEDURE test_03()
BEGIN
    DECLARE v JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 3 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL t_outline('3e012b12-849c-20c3-8532-2f7a21cfcc58', 910003, 'POLYGON((-150 -80, -149 -80, -149 -79, -150 -79, -150 -80))');
    CALL t_depth(NULL, 'ZZA', 'zzr-5', 'line', 5, NULL, 'LINESTRING(-149.9 -79.9, -149.1 -79.9, -149.1 -79.1)');
    CALL t_depth(NULL, 'ZZB', 'zzr-6', 'line', 3, NULL, 'LINESTRING(-149.8 -79.8, -149.7 -79.8)');
    CALL t_depth('3e012b12-849c-20c3-8532-2f7a21cfcc58', 'ZZB', 'zzr-7', 'area', 6, NULL,
                 'POLYGON((-149.6 -79.6, -149.4 -79.6, -149.4 -79.4, -149.6 -79.6))');
    CALL t_depth('4e012b12-849c-20c3-8532-2f7a21cfcc58', 'ZZB', 'zzr-8', 'line', 9, NULL, 'LINESTRING(-149.5 -79.5, -149.3 -79.5)');
    SET v = fn_lake_depth_geojson('3e012b12-849c-20c3-8532-2f7a21cfcc58', NULL, NULL);
    SELECT IF(JSON_LENGTH(v, '$.features') = 2
              AND JSON_UNQUOTE(JSON_EXTRACT(v, '$.source')) = 'ZZB'
              AND JSON_UNQUOTE(JSON_EXTRACT(v, '$.features[1].properties.kind')) = 'area'
              AND JSON_UNQUOTE(JSON_EXTRACT(v, '$.features[1].geometry.type')) = 'Polygon',
              'TEST 3 PASS: one source per lake, another lake''s contour left out, area kept',
              'TEST 3 FAIL: source choice or lake_id filter wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 4: p_limit keeps the longest and says truncated; p_detail drops vertices; the session settings are restored
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_04 //
CREATE PROCEDURE test_04()
BEGIN
    DECLARE v JSON;
    DECLARE v_sort BIGINT DEFAULT @@SESSION.sort_buffer_size;
    DECLARE v_concat BIGINT DEFAULT @@SESSION.group_concat_max_len;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 4 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL t_outline('5e012b12-849c-20c3-8532-2f7a21cfcc58', 910004, 'POLYGON((-140 -80, -139 -80, -139 -79, -140 -79, -140 -80))');
    CALL t_depth(NULL, 'ZZA', 'zzr-9', 'line', 3, NULL,
                 'LINESTRING(-139.9 -79.9, -139.7 -79.8999, -139.5 -79.9, -139.3 -79.8999, -139.1 -79.9)');
    CALL t_depth(NULL, 'ZZA', 'zzr-10', 'line', 6, NULL, 'LINESTRING(-139.5 -79.5, -139.4 -79.5)');
    SET v = fn_lake_depth_geojson('5e012b12-849c-20c3-8532-2f7a21cfcc58', 100, 1);
    SELECT IF(JSON_LENGTH(v, '$.features') = 1
              AND JSON_EXTRACT(v, '$.features[0].properties.depthM') = 3
              AND JSON_LENGTH(v, '$.features[0].geometry.coordinates') = 2
              AND JSON_EXTRACT(v, '$.truncated') = CAST('true' AS JSON)
              AND @@SESSION.sort_buffer_size = v_sort AND @@SESSION.group_concat_max_len = v_concat,
              'TEST 4 PASS: longest kept, truncated, simplified, session settings restored',
              'TEST 4 FAIL: limit, detail or session settings wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 5: an outline over 2 degrees (Great Lakes) -> no features, truncated
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_05 //
CREATE PROCEDURE test_05()
BEGIN
    DECLARE v JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 5 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    CALL t_outline('6e012b12-849c-20c3-8532-2f7a21cfcc58', 910005, 'POLYGON((-130 -80, -127 -80, -127 -79, -130 -79, -130 -80))');
    CALL t_depth(NULL, 'ZZA', 'zzr-11', 'line', 3, NULL, 'LINESTRING(-129.5 -79.5, -129.4 -79.5)');
    SET v = fn_lake_depth_geojson('6e012b12-849c-20c3-8532-2f7a21cfcc58', 3000, 600);
    SELECT IF(JSON_LENGTH(v, '$.features') = 0 AND JSON_EXTRACT(v, '$.truncated') = CAST('true' AS JSON),
              'TEST 5 PASS: a Great-Lakes-size outline is refused, truncated',
              'TEST 5 FAIL: size guard wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 6: an outline larger than the default sort buffer (20,000 vertices, 320 KB; Lake Nipissing has 35,800) is read
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_06 //
CREATE PROCEDURE test_06()
BEGIN
    DECLARE v JSON;
    DECLARE v_wkt LONGTEXT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 6 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    SET SESSION group_concat_max_len = 4000000, cte_max_recursion_depth = 20001;
    WITH RECURSIVE n AS (SELECT 0 AS i UNION ALL SELECT i + 1 FROM n WHERE i < 19999)
    SELECT CONCAT('POLYGON((', GROUP_CONCAT(CONCAT(ROUND(-119.5 + 0.4 * COS(2 * PI() * i / 20000), 7), ' ',
                                                   ROUND(-79.5 + 0.4 * SIN(2 * PI() * i / 20000), 7)) ORDER BY i),
                  ',-119.1 -79.5))') INTO v_wkt FROM n;
    CALL t_outline('7e012b12-849c-20c3-8532-2f7a21cfcc58', 910006, v_wkt);
    CALL t_depth(NULL, 'ZZA', 'zzr-12', 'line', 3, NULL, 'LINESTRING(-119.5 -79.5, -119.4 -79.5)');
    SET v = fn_lake_depth_geojson('7e012b12-849c-20c3-8532-2f7a21cfcc58', 3000, 600);
    SELECT IF(JSON_LENGTH(v, '$.features') = 1, 'TEST 6 PASS: a 320 KB outline is read',
                                                'TEST 6 FAIL: large outline wrong') AS message;
    ROLLBACK;
END //

DELIMITER ;

CALL test_01();
CALL test_02();
CALL test_03();
CALL test_04();
CALL test_05();
CALL test_06();
DROP PROCEDURE IF EXISTS test_01;
DROP PROCEDURE IF EXISTS test_02;
DROP PROCEDURE IF EXISTS test_03;
DROP PROCEDURE IF EXISTS test_04;
DROP PROCEDURE IF EXISTS test_05;
DROP PROCEDURE IF EXISTS test_06;
DROP PROCEDURE IF EXISTS t_outline;
DROP PROCEDURE IF EXISTS t_depth;
