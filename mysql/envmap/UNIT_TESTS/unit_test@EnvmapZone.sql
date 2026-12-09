-- MySQL envmap unit tests: the regulation_zone table, its functions (script02_Funct.sql) and write procedures
-- (script02_Proc.sql) used by the envmap service RegulationZoneController. Added 2026-12-09.
-- One PROCEDURE per test, own handler, own transaction, ROLLBACK.
SET NAMES utf8mb4;

DELIMITER //

-- ----------------------------------------------------------------
-- TEST 1: insert stores a polygon (upper-case country/state, trimmed name); list and GeoJSON read it back with
--         x = longitude, and the bbox is [west, south, east, north]
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_01 //
CREATE PROCEDURE test_01()
BEGIN
    DECLARE v_id INT; DECLARE v_st VARCHAR(16); DECLARE v JSON; DECLARE g JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 1 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    DELETE FROM regulation_zone WHERE regulation_zone_country = 'ZZ';
    CALL sp_regulation_zone_insert('zz', ' on ', 10, ' FMZ 10 ', 'https://example.org/fmz',
        '{"type":"Polygon","coordinates":[[[-80,45],[-79,45],[-79,46],[-80,46],[-80,45]]]}', v_id, v_st);
    SET v = fn_regulation_zone_list_json('ZZ', 'ON');
    SET g = fn_regulation_zone_geojson(v_id);
    SELECT IF(v_st = 'created' AND v_id > 0 AND JSON_LENGTH(v) = 1
              AND JSON_CONTAINS(v, JSON_OBJECT('id', v_id, 'country', 'ZZ', 'state', 'ON', 'zone', 10,
                                               'name', 'FMZ 10', 'source', 'https://example.org/fmz'))
              AND JSON_EXTRACT(v, '$[0].bbox') = CAST('[-80, 45, -79, 46]' AS JSON)
              AND JSON_EXTRACT(g, '$.type') = 'Feature'
              AND JSON_EXTRACT(g, '$.properties.zone') = 10
              AND JSON_EXTRACT(g, '$.geometry.type') = 'Polygon'
              AND JSON_EXTRACT(g, '$.geometry.coordinates[0][1]') = CAST('[-79, 45]' AS JSON)
              AND fn_regulation_zone_geojson(-1) IS NULL,
              'TEST 1 PASS: zone insert, list, bbox and GeoJSON',
              CONCAT('TEST 1 FAIL: ', COALESCE(v_st, 'NULL'), ' ', COALESCE(CAST(v AS CHAR), 'NULL'), ' ',
                     COALESCE(CAST(g AS CHAR), 'NULL'))) AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 2: the same country/state/zone twice is 'duplicate' with the first id and writes nothing; the same zone number
--         in another state is a new row
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_02 //
CREATE PROCEDURE test_02()
BEGIN
    DECLARE v_id INT; DECLARE v_st VARCHAR(16); DECLARE v_id2 INT; DECLARE v_st2 VARCHAR(16);
    DECLARE v_id3 INT; DECLARE v_st3 VARCHAR(16); DECLARE v_n INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 2 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    DELETE FROM regulation_zone WHERE regulation_zone_country = 'ZZ';
    CALL sp_regulation_zone_insert('ZZ', 'ON', 7, NULL, NULL,
        '{"type":"Polygon","coordinates":[[[-80,45],[-79,45],[-79,46],[-80,45]]]}', v_id, v_st);
    CALL sp_regulation_zone_insert('ZZ', 'on', 7, 'other', NULL,
        '{"type":"Polygon","coordinates":[[[-70,45],[-69,45],[-69,46],[-70,45]]]}', v_id2, v_st2);
    CALL sp_regulation_zone_insert('ZZ', 'QC', 7, NULL, NULL,
        '{"type":"Polygon","coordinates":[[[-70,45],[-69,45],[-69,46],[-70,45]]]}', v_id3, v_st3);
    SELECT COUNT(*) INTO v_n FROM regulation_zone WHERE regulation_zone_country = 'ZZ';
    SELECT IF(v_st = 'created' AND v_st2 = 'duplicate' AND v_id2 = v_id AND v_st3 = 'created' AND v_id3 <> v_id
              AND v_n = 2 AND JSON_LENGTH(fn_regulation_zone_list_json('ZZ', NULL)) = 2
              AND JSON_EXTRACT(fn_regulation_zone_list_json('zz', NULL), '$[1].state') = 'QC',
              'TEST 2 PASS: duplicate zone refused, other state accepted, list ordered',
              CONCAT('TEST 2 FAIL: ', v_st, '/', v_st2, '/', v_st3, ' n=', v_n)) AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 3: a point, a self-intersecting polygon and broken JSON are 'invalid_shape'; a MultiPolygon is accepted
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_03 //
CREATE PROCEDURE test_03()
BEGIN
    DECLARE v_id INT; DECLARE s1 VARCHAR(16); DECLARE s2 VARCHAR(16); DECLARE s3 VARCHAR(16); DECLARE s4 VARCHAR(16);
    DECLARE v_n INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 3 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    DELETE FROM regulation_zone WHERE regulation_zone_country = 'ZZ';
    CALL sp_regulation_zone_insert('ZZ', 'ON', 1, NULL, NULL, '{"type":"Point","coordinates":[-80,45]}', v_id, s1);
    CALL sp_regulation_zone_insert('ZZ', 'ON', 2, NULL, NULL,
        '{"type":"Polygon","coordinates":[[[-80,45],[-79,46],[-79,45],[-80,46],[-80,45]]]}', v_id, s2);
    CALL sp_regulation_zone_insert('ZZ', 'ON', 3, NULL, NULL, '{"type":"Polygon",', v_id, s3);
    SELECT COUNT(*) INTO v_n FROM regulation_zone WHERE regulation_zone_country = 'ZZ';
    CALL sp_regulation_zone_insert('ZZ', 'ON', 4, NULL, NULL,
        '{"type":"MultiPolygon","coordinates":[[[[-80,45],[-79,45],[-79,46],[-80,45]]],[[[-70,45],[-69,45],[-69,46],[-70,45]]]]}',
        v_id, s4);
    SELECT IF(s1 = 'invalid_shape' AND s2 = 'invalid_shape' AND s3 = 'invalid_shape' AND v_n = 0 AND s4 = 'created'
              AND JSON_EXTRACT(fn_regulation_zone_geojson(v_id), '$.geometry.type') = 'MultiPolygon'
              AND JSON_EXTRACT(fn_regulation_zone_geojson(v_id), '$.properties.bbox') = CAST('[-80, 45, -69, 46]' AS JSON),
              'TEST 3 PASS: invalid shapes refused, MultiPolygon stored',
              CONCAT('TEST 3 FAIL: ', COALESCE(s1, 'NULL'), '/', COALESCE(s2, 'NULL'), '/', COALESCE(s3, 'NULL'), '/',
                     COALESCE(s4, 'NULL'), ' n=', v_n)) AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 4: update: NULL keeps, '' clears, a new shape replaces it; not_found, duplicate and invalid_shape write nothing
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_04 //
CREATE PROCEDURE test_04()
BEGIN
    DECLARE v_a INT; DECLARE v_b INT; DECLARE v_st VARCHAR(16);
    DECLARE u1 VARCHAR(16); DECLARE u2 VARCHAR(16); DECLARE u3 VARCHAR(16); DECLARE u4 VARCHAR(16); DECLARE u5 VARCHAR(16);
    DECLARE g1 JSON; DECLARE g2 JSON; DECLARE g5 JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 4 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    DELETE FROM regulation_zone WHERE regulation_zone_country = 'ZZ';
    CALL sp_regulation_zone_insert('ZZ', 'ON', 1, 'one', 'src',
        '{"type":"Polygon","coordinates":[[[-80,45],[-79,45],[-79,46],[-80,45]]]}', v_a, v_st);
    CALL sp_regulation_zone_insert('ZZ', 'ON', 2, 'two', NULL,
        '{"type":"Polygon","coordinates":[[[-70,45],[-69,45],[-69,46],[-70,45]]]}', v_b, v_st);
    CALL sp_regulation_zone_update(v_a, NULL, NULL, NULL, 'renamed', '', NULL, u1);
    SET g1 = fn_regulation_zone_geojson(v_a);
    CALL sp_regulation_zone_update(v_a, NULL, NULL, 2, NULL, NULL, NULL, u2);
    CALL sp_regulation_zone_update(v_a, NULL, NULL, 5, NULL, NULL, '{"type":"Point","coordinates":[1,1]}', u3);
    SET g2 = fn_regulation_zone_geojson(v_a);
    CALL sp_regulation_zone_update(-1, NULL, NULL, NULL, 'x', NULL, NULL, u4);
    CALL sp_regulation_zone_update(v_a, NULL, 'qc', 3, NULL, NULL,
        '{"type":"Polygon","coordinates":[[[-60,45],[-59,45],[-59,46],[-60,45]]]}', u5);
    SET g5 = fn_regulation_zone_geojson(v_a);
    SELECT IF(u1 = 'updated' AND JSON_EXTRACT(g1, '$.properties.name') = 'renamed'
              AND JSON_TYPE(JSON_EXTRACT(g1, '$.properties.source')) = 'NULL'
              AND JSON_EXTRACT(g1, '$.properties.bbox') = CAST('[-80, 45, -79, 46]' AS JSON)
              AND u2 = 'duplicate' AND u3 = 'invalid_shape' AND u4 = 'not_found'
              AND JSON_EXTRACT(g2, '$.properties.zone') = 1
              AND u5 = 'updated' AND JSON_EXTRACT(g5, '$.properties.state') = 'QC'
              AND JSON_EXTRACT(g5, '$.properties.zone') = 3
              AND JSON_EXTRACT(g5, '$.properties.bbox') = CAST('[-60, 45, -59, 46]' AS JSON),
              'TEST 4 PASS: update keeps, clears, replaces; refusals write nothing',
              CONCAT('TEST 4 FAIL: ', COALESCE(u1, 'NULL'), '/', COALESCE(u2, 'NULL'), '/', COALESCE(u3, 'NULL'), '/',
                     COALESCE(u4, 'NULL'), '/', COALESCE(u5, 'NULL'), ' ', COALESCE(CAST(g5 AS CHAR), 'NULL'))) AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 5: delete: 'deleted' once, then 'not_found'
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_05 //
CREATE PROCEDURE test_05()
BEGIN
    DECLARE v_id INT; DECLARE v_st VARCHAR(16); DECLARE d1 VARCHAR(16); DECLARE d2 VARCHAR(16);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 5 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    DELETE FROM regulation_zone WHERE regulation_zone_country = 'ZZ';
    CALL sp_regulation_zone_insert('ZZ', 'ON', 1, NULL, NULL,
        '{"type":"Polygon","coordinates":[[[-80,45],[-79,45],[-79,46],[-80,45]]]}', v_id, v_st);
    CALL sp_regulation_zone_delete(v_id, d1);
    CALL sp_regulation_zone_delete(v_id, d2);
    SELECT IF(d1 = 'deleted' AND d2 = 'not_found' AND fn_regulation_zone_geojson(v_id) IS NULL,
              'TEST 5 PASS: delete once, then not_found',
              CONCAT('TEST 5 FAIL: ', COALESCE(d1, 'NULL'), '/', COALESCE(d2, 'NULL'))) AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 6: the stored shape is in place for a point lookup: a point inside (lon -79.5, lat 45.2) is contained, a point
--         with lon/lat swapped is not
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_06 //
CREATE PROCEDURE test_06()
BEGIN
    DECLARE v_id INT; DECLARE v_st VARCHAR(16); DECLARE v_in INT; DECLARE v_out INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 6 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    DELETE FROM regulation_zone WHERE regulation_zone_country = 'ZZ';
    CALL sp_regulation_zone_insert('ZZ', 'ON', 1, NULL, NULL,
        '{"type":"Polygon","coordinates":[[[-80,45],[-79,45],[-79,46],[-80,46],[-80,45]]]}', v_id, v_st);
    SELECT COUNT(*) INTO v_in FROM regulation_zone
     WHERE regulation_zone_id = v_id
       AND ST_Contains(regulation_zone_shape, ST_PointFromText('POINT(-79.5 45.2)', 4326, 'axis-order=long-lat'));
    SELECT COUNT(*) INTO v_out FROM regulation_zone
     WHERE regulation_zone_id = v_id
       AND ST_Contains(regulation_zone_shape, ST_PointFromText('POINT(45.2 -79.5)', 4326, 'axis-order=long-lat'));
    SELECT IF(v_in = 1 AND v_out = 0, 'TEST 6 PASS: point-in-zone lookup is in place',
              CONCAT('TEST 6 FAIL: in=', v_in, ' out=', v_out)) AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 7: overlapping zones of two countries (Lake Ontario: an ON FMZ and a NY DEC region with the same number):
--         both are stored; a point in the shared water returns BOTH unfiltered, ONE per country/state filter
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_07 //
CREATE PROCEDURE test_07()
BEGIN
    DECLARE v_on INT; DECLARE v_ny INT; DECLARE s1 VARCHAR(16); DECLARE s2 VARCHAR(16);
    DECLARE v_all JSON; DECLARE v_ca JSON; DECLARE v_ny_only JSON; DECLARE v_none JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 7 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    DELETE FROM regulation_zone WHERE regulation_zone_country IN ('ZY', 'ZZ');
    CALL sp_regulation_zone_insert('ZY', 'ON', 6, 'FMZ 6', NULL,
        '{"type":"Polygon","coordinates":[[[-80,43],[-76,43],[-76,44.5],[-80,44.5],[-80,43]]]}', v_on, s1);
    CALL sp_regulation_zone_insert('ZZ', 'NY', 6, 'Region 6', NULL,
        '{"type":"Polygon","coordinates":[[[-79,42.5],[-75,42.5],[-75,44],[-79,44],[-79,42.5]]]}', v_ny, s2);
    SET v_all = fn_regulation_zone_at_json(NULL, NULL, -77.5, 43.6);
    SET v_ca = fn_regulation_zone_at_json('zy', NULL, -77.5, 43.6);
    SET v_ny_only = fn_regulation_zone_at_json('ZZ', 'ny', -77.5, 43.6);
    SET v_none = fn_regulation_zone_at_json('ZZ', 'NY', -79.5, 44.2);
    SELECT IF(s1 = 'created' AND s2 = 'created'
              AND JSON_LENGTH(v_all) >= 2
              AND JSON_CONTAINS(v_all, JSON_OBJECT('id', v_on)) AND JSON_CONTAINS(v_all, JSON_OBJECT('id', v_ny))
              AND JSON_LENGTH(v_ca) = 1 AND JSON_EXTRACT(v_ca, '$[0].id') = v_on
              AND JSON_LENGTH(v_ny_only) = 1 AND JSON_EXTRACT(v_ny_only, '$[0].id') = v_ny
              AND JSON_LENGTH(v_none) = 0
              AND fn_regulation_zone_at_json(NULL, NULL, 200, 43) IS NULL,
              'TEST 7 PASS: cross-border overlap stored, point lookup returns both / one per filter',
              CONCAT('TEST 7 FAIL: ', COALESCE(s1, 'NULL'), '/', COALESCE(s2, 'NULL'), ' all=', COALESCE(CAST(v_all AS CHAR), 'NULL'),
                     ' ca=', COALESCE(CAST(v_ca AS CHAR), 'NULL'), ' ny=', COALESCE(CAST(v_ny_only AS CHAR), 'NULL'))) AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 8: overlaps report: a cross-border overlap and a contained special area count, a neighbour that only shares a
--         border line does not; unknown id is NULL
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_08 //
CREATE PROCEDURE test_08()
BEGIN
    DECLARE v_a INT; DECLARE v_b INT; DECLARE v_c INT; DECLARE v_d INT; DECLARE st VARCHAR(16);
    DECLARE v JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 8 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    DELETE FROM regulation_zone WHERE regulation_zone_country IN ('ZY', 'ZZ');
    -- a: ON zone; b: NY zone overlapping a; c: ON neighbour sharing a's east edge only; d: special area inside a
    CALL sp_regulation_zone_insert('ZY', 'ON', 1, NULL, NULL,
        '{"type":"Polygon","coordinates":[[[-80,45],[-79,45],[-79,46],[-80,46],[-80,45]]]}', v_a, st);
    CALL sp_regulation_zone_insert('ZZ', 'NY', 1, NULL, NULL,
        '{"type":"Polygon","coordinates":[[[-79.5,45],[-78,45],[-78,46],[-79.5,46],[-79.5,45]]]}', v_b, st);
    CALL sp_regulation_zone_insert('ZY', 'ON', 2, NULL, NULL,
        '{"type":"Polygon","coordinates":[[[-79,45],[-78,45],[-78,44],[-79,44],[-79,45]]]}', v_c, st);
    CALL sp_regulation_zone_insert('ZY', 'ON', 3, NULL, NULL,
        '{"type":"Polygon","coordinates":[[[-79.8,45.2],[-79.6,45.2],[-79.6,45.4],[-79.8,45.2]]]}', v_d, st);
    SET v = fn_regulation_zone_overlaps_json(v_a);
    SELECT IF(JSON_LENGTH(v) = 2 AND JSON_CONTAINS(v, JSON_OBJECT('id', v_b, 'country', 'ZZ'))
              AND JSON_CONTAINS(v, JSON_OBJECT('id', v_d)) AND NOT JSON_CONTAINS(v, JSON_OBJECT('id', v_c))
              AND JSON_LENGTH(fn_regulation_zone_overlaps_json(v_d)) = 1
              AND fn_regulation_zone_overlaps_json(-1) IS NULL,
              'TEST 8 PASS: overlaps report cross-border and contained zones, not edge neighbours',
              CONCAT('TEST 8 FAIL: ', COALESCE(CAST(v AS CHAR), 'NULL'))) AS message;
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
