-- MySQL envmap unit tests: the map_zone table (country / state / region / county / municipality boundaries), its functions
-- (script02_Funct.sql) and write procedures (script02_Proc.sql) used by the envmap service MapZoneController.
-- Added 2026-12-09. One PROCEDURE per test, own handler, own transaction, ROLLBACK.
SET NAMES utf8mb4;

DELIMITER //

-- ----------------------------------------------------------------
-- TEST 1: insert of the four levels (case and blanks normalised); list ordered country, state, county,
--         municipality; GeoJSON Feature with x = longitude and bbox [west, south, east, north]
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_01 //
CREATE PROCEDURE test_01()
BEGIN
    DECLARE a INT; DECLARE b INT; DECLARE c INT; DECLARE d INT;
    DECLARE sa VARCHAR(16); DECLARE sb VARCHAR(16); DECLARE sc VARCHAR(16); DECLARE sd VARCHAR(16);
    DECLARE v JSON; DECLARE g JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 1 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    DELETE FROM map_zone WHERE map_zone_country = 'ZZ';
    CALL sp_map_zone_insert('Municipality', 'zz', 'al', NULL, ' Bibb ', ' Centreville ', '0113264', NULL, NULL,
        '{"type":"Polygon","coordinates":[[[-87.2,32.9],[-87.1,32.9],[-87.1,33.0],[-87.2,32.9]]]}', d, sd);
    CALL sp_map_zone_insert('county', 'ZZ', 'AL', NULL, 'Bibb', NULL, '01007', ' Bibb County ', 'https://example.org/c',
        '{"type":"Polygon","coordinates":[[[-87.5,32.8],[-86.9,32.8],[-86.9,33.2],[-87.5,33.2],[-87.5,32.8]]]}', c, sc);
    CALL sp_map_zone_insert('state', 'ZZ', 'AL', NULL, '', '', NULL, 'Alabama', NULL,
        '{"type":"Polygon","coordinates":[[[-88.5,30],[-84.9,30],[-84.9,35],[-88.5,35],[-88.5,30]]]}', b, sb);
    CALL sp_map_zone_insert('country', 'ZZ', NULL, NULL, NULL, NULL, NULL, NULL, NULL,
        '{"type":"MultiPolygon","coordinates":[[[[-125,25],[-66,25],[-66,49],[-125,49],[-125,25]]]]}', a, sa);
    SET v = fn_map_zone_list_json('zz', NULL, NULL, NULL, NULL, NULL);
    SET g = fn_map_zone_geojson(c);
    SELECT IF(CONCAT(sa, sb, sc, sd) = 'createdcreatedcreatedcreated' AND JSON_LENGTH(v) = 4
              AND JSON_EXTRACT(v, '$[0].id') = a AND JSON_EXTRACT(v, '$[1].id') = b
              AND JSON_EXTRACT(v, '$[2].id') = c AND JSON_EXTRACT(v, '$[3].id') = d
              AND JSON_CONTAINS(v, JSON_OBJECT('id', d, 'level', 'municipality', 'state', 'AL', 'county', 'Bibb',
                                               'municipality', 'Centreville', 'code', '0113264'))
              AND JSON_EXTRACT(v, '$[1].county') IS NOT NULL AND JSON_TYPE(JSON_EXTRACT(v, '$[1].county')) = 'NULL'
              AND JSON_EXTRACT(g, '$.type') = 'Feature' AND JSON_EXTRACT(g, '$.properties.name') = 'Bibb County'
              AND JSON_EXTRACT(g, '$.properties.bbox') = CAST('[-87.5, 32.8, -86.9, 33.2]' AS JSON)
              AND JSON_EXTRACT(g, '$.geometry.coordinates[0][1]') = CAST('[-86.9, 32.8]' AS JSON)
              AND fn_map_zone_geojson(-1) IS NULL,
              'TEST 1 PASS: four levels stored, list order, GeoJSON and bbox',
              CONCAT('TEST 1 FAIL: ', CONCAT_WS('/', sa, sb, sc, sd), ' ', COALESCE(CAST(v AS CHAR), 'NULL'))) AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 2: names that do not fit the level, and an unknown level, are 'invalid_level'; nothing is written
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_02 //
CREATE PROCEDURE test_02()
BEGIN
    DECLARE i INT; DECLARE s1 VARCHAR(16); DECLARE s2 VARCHAR(16); DECLARE s3 VARCHAR(16); DECLARE s4 VARCHAR(16);
    DECLARE s5 VARCHAR(16); DECLARE n INT;
    DECLARE sq LONGTEXT DEFAULT '{"type":"Polygon","coordinates":[[[-80,45],[-79,45],[-79,46],[-80,45]]]}';
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 2 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    DELETE FROM map_zone WHERE map_zone_country = 'ZZ';
    CALL sp_map_zone_insert('country', 'ZZ', 'ON', NULL, NULL, NULL, NULL, NULL, NULL, sq, i, s1);
    CALL sp_map_zone_insert('state', 'ZZ', NULL, NULL, NULL, NULL, NULL, NULL, NULL, sq, i, s2);
    CALL sp_map_zone_insert('county', 'ZZ', 'ON', NULL, NULL, NULL, NULL, NULL, NULL, sq, i, s3);
    CALL sp_map_zone_insert('municipality', 'ZZ', 'ON', NULL, 'Muskoka', NULL, NULL, NULL, NULL, sq, i, s4);
    CALL sp_map_zone_insert('parish', 'ZZ', 'ON', NULL, NULL, NULL, NULL, NULL, NULL, sq, i, s5);
    SELECT COUNT(*) INTO n FROM map_zone WHERE map_zone_country = 'ZZ';
    SELECT IF(CONCAT_WS(',', s1, s2, s3, s4, s5) = 'invalid_level,invalid_level,invalid_level,invalid_level,invalid_level'
              AND n = 0 AND i IS NULL,
              'TEST 2 PASS: level / name mismatch refused',
              CONCAT('TEST 2 FAIL: ', CONCAT_WS(',', s1, s2, s3, s4, s5), ' n=', n)) AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 3: the same area twice (other case) is 'duplicate' with the first id; a town of the same name in another
--         county is a new row; a point and a self-intersecting polygon are 'invalid_shape'
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_03 //
CREATE PROCEDURE test_03()
BEGIN
    DECLARE i1 INT; DECLARE i2 INT; DECLARE i3 INT; DECLARE i4 INT;
    DECLARE s1 VARCHAR(16); DECLARE s2 VARCHAR(16); DECLARE s3 VARCHAR(16); DECLARE s4 VARCHAR(16); DECLARE s5 VARCHAR(16);
    DECLARE n INT;
    DECLARE sq LONGTEXT DEFAULT '{"type":"Polygon","coordinates":[[[-80,45],[-79,45],[-79,46],[-80,45]]]}';
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 3 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    DELETE FROM map_zone WHERE map_zone_country = 'ZZ';
    CALL sp_map_zone_insert('municipality', 'ZZ', 'ON', NULL, 'Muskoka', 'Bracebridge', NULL, NULL, NULL, sq, i1, s1);
    CALL sp_map_zone_insert('municipality', 'zz', 'on', NULL, 'MUSKOKA', 'bracebridge', NULL, 'x', NULL, sq, i2, s2);
    CALL sp_map_zone_insert('municipality', 'ZZ', 'ON', NULL, 'Haliburton', 'Bracebridge', NULL, NULL, NULL, sq, i3, s3);
    CALL sp_map_zone_insert('state', 'ZZ', 'QC', NULL, NULL, NULL, NULL, NULL, NULL,
        '{"type":"Point","coordinates":[-80,45]}', i4, s4);
    CALL sp_map_zone_insert('state', 'ZZ', 'QC', NULL, NULL, NULL, NULL, NULL, NULL,
        '{"type":"Polygon","coordinates":[[[-80,45],[-79,46],[-79,45],[-80,46],[-80,45]]]}', i4, s5);
    SELECT COUNT(*) INTO n FROM map_zone WHERE map_zone_country = 'ZZ';
    SELECT IF(s1 = 'created' AND s2 = 'duplicate' AND i2 = i1 AND s3 = 'created' AND i3 <> i1
              AND s4 = 'invalid_shape' AND s5 = 'invalid_shape' AND i4 IS NULL AND n = 2,
              'TEST 3 PASS: duplicate refused, same name in other county accepted, bad shapes refused',
              CONCAT('TEST 3 FAIL: ', CONCAT_WS(',', s1, s2, s3, s4, s5), ' n=', n)) AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 4: list filters: state, level, county, query (part of a name, % taken literally) and limit
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_04 //
CREATE PROCEDURE test_04()
BEGIN
    DECLARE i INT; DECLARE s VARCHAR(16);
    DECLARE sq LONGTEXT DEFAULT '{"type":"Polygon","coordinates":[[[-80,45],[-79,45],[-79,46],[-80,45]]]}';
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 4 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    DELETE FROM map_zone WHERE map_zone_country = 'ZZ';
    CALL sp_map_zone_insert('state', 'ZZ', 'ON', NULL, NULL, NULL, NULL, 'Ontario', NULL, sq, i, s);
    CALL sp_map_zone_insert('county', 'ZZ', 'ON', NULL, 'Muskoka', NULL, NULL, NULL, NULL, sq, i, s);
    CALL sp_map_zone_insert('municipality', 'ZZ', 'ON', NULL, 'Muskoka', 'Bracebridge', NULL, NULL, NULL, sq, i, s);
    CALL sp_map_zone_insert('municipality', 'ZZ', 'ON', NULL, 'Muskoka', 'Huntsville', NULL, NULL, NULL, sq, i, s);
    CALL sp_map_zone_insert('municipality', 'ZZ', 'ON', NULL, NULL, 'Toronto', NULL, NULL, NULL, sq, i, s);
    CALL sp_map_zone_insert('state', 'ZZ', 'QC', NULL, NULL, NULL, NULL, NULL, NULL, sq, i, s);
    SELECT IF(JSON_LENGTH(fn_map_zone_list_json('ZZ', 'on', NULL, NULL, NULL, NULL)) = 5
              AND JSON_LENGTH(fn_map_zone_list_json('ZZ', NULL, 'MUNICIPALITY', NULL, NULL, NULL)) = 3
              AND JSON_LENGTH(fn_map_zone_list_json('ZZ', 'ON', 'municipality', 'muskoka', NULL, NULL)) = 2
              AND JSON_EXTRACT(fn_map_zone_list_json('ZZ', NULL, NULL, NULL, 'ntsv', NULL), '$[0].municipality') = 'Huntsville'
              AND JSON_LENGTH(fn_map_zone_list_json('ZZ', NULL, NULL, NULL, 'musk', NULL)) = 3
              AND JSON_LENGTH(fn_map_zone_list_json('ZZ', NULL, NULL, NULL, '%', NULL)) = 0
              AND JSON_LENGTH(fn_map_zone_list_json('ZZ', NULL, NULL, NULL, NULL, 2)) = 2
              AND JSON_EXTRACT(fn_map_zone_list_json('ZZ', NULL, NULL, NULL, NULL, 2), '$[0].name') = 'Ontario'
              AND JSON_LENGTH(fn_map_zone_list_json('ZY', NULL, NULL, NULL, NULL, NULL)) = 0,
              'TEST 4 PASS: list filters and limit',
              CONCAT('TEST 4 FAIL: ', CAST(fn_map_zone_list_json('ZZ', NULL, NULL, NULL, NULL, NULL) AS CHAR))) AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 5: update keeps NULL arguments, '' clears; a level change must fit the names; duplicate key refused;
--         a new shape sets the stamp; delete
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_05 //
CREATE PROCEDURE test_05()
BEGIN
    DECLARE a INT; DECLARE b INT; DECLARE s VARCHAR(16);
    DECLARE u1 VARCHAR(16); DECLARE u2 VARCHAR(16); DECLARE u3 VARCHAR(16); DECLARE u4 VARCHAR(16);
    DECLARE u5 VARCHAR(16); DECLARE d1 VARCHAR(16); DECLARE d2 VARCHAR(16); DECLARE g JSON;
    DECLARE sq LONGTEXT DEFAULT '{"type":"Polygon","coordinates":[[[-80,45],[-79,45],[-79,46],[-80,45]]]}';
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 5 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    DELETE FROM map_zone WHERE map_zone_country = 'ZZ';
    CALL sp_map_zone_insert('county', 'ZZ', 'ON', NULL, 'Muskoka', NULL, 'C1', 'Muskoka DM', 'src', sq, a, s);
    CALL sp_map_zone_insert('county', 'ZZ', 'ON', NULL, 'Haliburton', NULL, NULL, NULL, NULL, sq, b, s);
    UPDATE map_zone SET map_zone_stamp = '2020-01-01' WHERE map_zone_id = a;
    CALL sp_map_zone_update(a, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '', NULL, NULL, u1);      -- clear name only
    CALL sp_map_zone_update(a, NULL, NULL, NULL, NULL, 'Haliburton', NULL, NULL, NULL, NULL, NULL, u2); -- = row b
    CALL sp_map_zone_update(a, 'state', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, u3); -- county still set
    CALL sp_map_zone_update(a, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"type":"Point","coordinates":[1,1]}', u4);
    CALL sp_map_zone_update(a, 'municipality', NULL, NULL, NULL, NULL, 'Gravenhurst', NULL, NULL, NULL,
        '{"type":"Polygon","coordinates":[[[-79.5,44.9],[-79.3,44.9],[-79.3,45.0],[-79.5,44.9]]]}', u5);
    SET g = fn_map_zone_geojson(a);
    CALL sp_map_zone_delete(b, d1);
    CALL sp_map_zone_delete(b, d2);
    SELECT IF(u1 = 'updated' AND u2 = 'duplicate' AND u3 = 'invalid_level' AND u4 = 'invalid_shape' AND u5 = 'updated'
              AND JSON_EXTRACT(g, '$.properties.level') = 'municipality'
              AND JSON_EXTRACT(g, '$.properties.county') = 'Muskoka'
              AND JSON_EXTRACT(g, '$.properties.municipality') = 'Gravenhurst'
              AND JSON_EXTRACT(g, '$.properties.code') = 'C1' AND JSON_EXTRACT(g, '$.properties.source') = 'src'
              AND JSON_TYPE(JSON_EXTRACT(g, '$.properties.name')) = 'NULL'
              AND JSON_UNQUOTE(JSON_EXTRACT(g, '$.properties.stamp')) > '2026'
              AND d1 = 'deleted' AND d2 = 'not_found'
              AND (SELECT COUNT(*) FROM map_zone WHERE map_zone_country = 'ZZ') = 1,
              'TEST 5 PASS: update keep / clear, level check, duplicate, shape, stamp, delete',
              CONCAT('TEST 5 FAIL: ', CONCAT_WS(',', u1, u2, u3, u4, u5, d1, d2), ' ', COALESCE(CAST(g AS CHAR), 'NULL'))) AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 6: update of an unknown id is 'not_found'; the at-point lookup returns every nested level, filters by
--         country / level, [] outside, NULL for a bad point
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_06 //
CREATE PROCEDURE test_06()
BEGIN
    DECLARE i INT; DECLARE s VARCHAR(16); DECLARE u VARCHAR(16); DECLARE v JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 6 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    DELETE FROM map_zone WHERE map_zone_country IN ('ZY', 'ZZ');
    CALL sp_map_zone_update(-1, NULL, NULL, NULL, NULL, NULL, NULL, NULL, 'x', NULL, NULL, u);
    CALL sp_map_zone_insert('state', 'ZZ', 'AL', NULL, NULL, NULL, NULL, NULL, NULL,
        '{"type":"Polygon","coordinates":[[[-88.5,30],[-84.9,30],[-84.9,35],[-88.5,35],[-88.5,30]]]}', i, s);
    CALL sp_map_zone_insert('county', 'ZZ', 'AL', NULL, 'Bibb', NULL, NULL, NULL, NULL,
        '{"type":"Polygon","coordinates":[[[-87.5,32.8],[-86.9,32.8],[-86.9,33.2],[-87.5,33.2],[-87.5,32.8]]]}', i, s);
    CALL sp_map_zone_insert('municipality', 'ZZ', 'AL', NULL, 'Bibb', 'Centreville', NULL, NULL, NULL,
        '{"type":"Polygon","coordinates":[[[-87.2,32.9],[-87.1,32.9],[-87.1,33.0],[-87.2,33.0],[-87.2,32.9]]]}', i, s);
    CALL sp_map_zone_insert('state', 'ZY', 'XX', NULL, NULL, NULL, NULL, NULL, NULL,
        '{"type":"Polygon","coordinates":[[[-88,32],[-86,32],[-86,34],[-88,34],[-88,32]]]}', i, s);
    SET v = fn_map_zone_at_json(NULL, NULL, -87.15, 32.95);
    SELECT IF(u = 'not_found' AND JSON_LENGTH(v) = 4
              AND JSON_EXTRACT(v, '$[1].level') = 'state' AND JSON_EXTRACT(v, '$[1].country') = 'ZZ'
              AND JSON_EXTRACT(v, '$[2].level') = 'county' AND JSON_EXTRACT(v, '$[3].municipality') = 'Centreville'
              AND JSON_LENGTH(fn_map_zone_at_json('zz', NULL, -87.15, 32.95)) = 3
              AND JSON_EXTRACT(fn_map_zone_at_json('ZZ', 'County', -87.15, 32.95), '$[0].county') = 'Bibb'
              AND JSON_LENGTH(fn_map_zone_at_json('ZZ', NULL, -87.4, 32.85)) = 2
              AND JSON_LENGTH(fn_map_zone_at_json('ZZ', NULL, 10, 10)) = 0
              AND fn_map_zone_at_json(NULL, NULL, 200, 10) IS NULL,
              'TEST 6 PASS: update not_found; every level at a point, filters',
              CONCAT('TEST 6 FAIL: ', u, ' ', COALESCE(CAST(v AS CHAR), 'NULL'))) AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 7: the region level: state + region, no county / municipality; other levels refuse a region; a region sits
--         between state and county in list and at-point order; region found by the query; update can clear it
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_07 //
CREATE PROCEDURE test_07()
BEGIN
    DECLARE i INT; DECLARE r INT; DECLARE s VARCHAR(16); DECLARE s1 VARCHAR(16); DECLARE s2 VARCHAR(16);
    DECLARE s3 VARCHAR(16); DECLARE s4 VARCHAR(16); DECLARE s5 VARCHAR(16); DECLARE u1 VARCHAR(16); DECLARE v JSON;
    DECLARE sq LONGTEXT DEFAULT '{"type":"Polygon","coordinates":[[[-80,45],[-79,45],[-79,46],[-80,46],[-80,45]]]}';
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 7 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    DELETE FROM map_zone WHERE map_zone_country = 'ZZ';
    CALL sp_map_zone_insert('state', 'ZZ', 'QC', NULL, NULL, NULL, NULL, NULL, NULL, sq, i, s);
    CALL sp_map_zone_insert('county', 'ZZ', 'QC', NULL, 'Les Laurentides', NULL, NULL, NULL, NULL, sq, i, s);
    CALL sp_map_zone_insert('Region', 'ZZ', 'qc', ' Laurentides ', NULL, NULL, '15', NULL, NULL, sq, r, s1);
    CALL sp_map_zone_insert('region', 'ZZ', 'QC', 'laurentides', NULL, NULL, NULL, NULL, NULL, sq, i, s2);
    CALL sp_map_zone_insert('region', 'ZZ', 'QC', NULL, NULL, NULL, NULL, NULL, NULL, sq, i, s3);
    CALL sp_map_zone_insert('county', 'ZZ', 'QC', 'Laurentides', 'Antoine-Labelle', NULL, NULL, NULL, NULL, sq, i, s4);
    CALL sp_map_zone_insert('region', 'ZZ', 'QC', 'Laurentides', 'Antoine-Labelle', NULL, NULL, NULL, NULL, sq, i, s5);
    CALL sp_map_zone_update(r, 'county', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, u1);
    SET v = fn_map_zone_list_json('ZZ', 'QC', NULL, NULL, NULL, NULL);
    SELECT IF(s1 = 'created' AND s2 = 'duplicate' AND s3 = 'invalid_level' AND s4 = 'invalid_level'
              AND s5 = 'invalid_level' AND u1 = 'invalid_level' AND JSON_LENGTH(v) = 3
              AND JSON_EXTRACT(v, '$[1].level') = 'region' AND JSON_EXTRACT(v, '$[1].region') = 'Laurentides'
              AND JSON_EXTRACT(v, '$[1].code') = '15' AND JSON_EXTRACT(v, '$[2].level') = 'county'
              AND JSON_EXTRACT(fn_map_zone_list_json('ZZ', NULL, 'REGION', NULL, NULL, NULL), '$[0].id') = r
              AND JSON_EXTRACT(fn_map_zone_list_json('ZZ', NULL, NULL, NULL, 'urentid', NULL), '$[0].id') = r
              AND JSON_EXTRACT(fn_map_zone_at_json('ZZ', NULL, -79.5, 45.5), '$[1].level') = 'region'
              AND JSON_EXTRACT(fn_map_zone_geojson(r), '$.properties.region') = 'Laurentides',
              'TEST 7 PASS: region level stored, checked, ordered and found',
              CONCAT('TEST 7 FAIL: ', CONCAT_WS(',', s1, s2, s3, s4, s5, u1), ' ', COALESCE(CAST(v AS CHAR), 'NULL'))) AS message;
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
