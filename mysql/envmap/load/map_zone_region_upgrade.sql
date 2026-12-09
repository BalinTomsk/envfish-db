-- 2026-12-09 (second change): the region level of map_zone on an envmap that has the first map_zone version.
-- Adds map_zone_region, rebuilds map_zone_key / UK_map_zone / CK_map_zone_level, replaces the six map_zone routines
-- (sp_map_zone_insert / _update take p_region after p_state: deploy envmap 0.5.0 right after this).
-- Run with the binlog ON (envmap replicates), on ONE server only.
SET NAMES utf8mb4;
USE envmap;
ALTER TABLE map_zone
    DROP CHECK CK_map_zone_level,
    DROP INDEX UK_map_zone,
    DROP COLUMN map_zone_key,
    ADD COLUMN map_zone_region VARCHAR(100) NULL AFTER map_zone_state;
ALTER TABLE map_zone
    ADD COLUMN map_zone_key           VARCHAR(400)  GENERATED ALWAYS AS (CONCAT_WS('|', map_zone_level, map_zone_country,
                               COALESCE(map_zone_state, ''), COALESCE(map_zone_region, ''), COALESCE(map_zone_county, ''),
                               COALESCE(map_zone_municipality, ''))) STORED NOT NULL,
    ADD UNIQUE KEY UK_map_zone (map_zone_key),
    ADD CONSTRAINT CK_map_zone_level CHECK (
           (map_zone_level = 'country' AND map_zone_state IS NULL AND map_zone_region IS NULL
                AND map_zone_county IS NULL AND map_zone_municipality IS NULL)
        OR (map_zone_level = 'state' AND map_zone_state IS NOT NULL AND map_zone_region IS NULL
                AND map_zone_county IS NULL AND map_zone_municipality IS NULL)
        OR (map_zone_level = 'region' AND map_zone_state IS NOT NULL AND map_zone_region IS NOT NULL
                AND map_zone_county IS NULL AND map_zone_municipality IS NULL)
        OR (map_zone_level = 'county' AND map_zone_state IS NOT NULL AND map_zone_region IS NULL
                AND map_zone_county IS NOT NULL AND map_zone_municipality IS NULL)
        OR (map_zone_level = 'municipality' AND map_zone_state IS NOT NULL AND map_zone_region IS NULL
                AND map_zone_municipality IS NOT NULL));

DELIMITER //
DROP FUNCTION IF EXISTS fn_map_zone_list_json //
CREATE FUNCTION fn_map_zone_list_json(p_country CHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
                                      p_state VARCHAR(3) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
                                      p_level VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
                                      p_county VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
                                      p_query VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
                                      p_limit INT)
RETURNS JSON
READS SQL DATA
BEGIN
    DECLARE v_list JSON DEFAULT NULL;
    DECLARE v_limit INT DEFAULT LEAST(GREATEST(COALESCE(p_limit, 500), 1), 5000);
    DECLARE v_query VARCHAR(160) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci
        DEFAULT CONCAT('%', REPLACE(REPLACE(REPLACE(TRIM(p_query), '\\', '\\\\'), '%', '\\%'), '_', '\\_'), '%');
    SELECT JSON_ARRAYAGG(JSON_OBJECT('id', z.map_zone_id, 'level', z.map_zone_level, 'country', z.map_zone_country,
                                     'state', z.map_zone_state, 'region', z.map_zone_region,
                                     'county', z.map_zone_county,
                                     'municipality', z.map_zone_municipality, 'code', z.map_zone_code,
                                     'name', z.map_zone_name, 'source', z.map_zone_source,
                                     'stamp', DATE_FORMAT(z.map_zone_stamp, '%Y-%m-%dT%H:%i:%sZ'),
                                     'bbox', fn_regulation_zone_bbox(z.map_zone_shape)))
           OVER (ORDER BY z.map_zone_country, z.map_zone_state, z.lvl, z.map_zone_region, z.map_zone_county,
                          z.map_zone_municipality
                 ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
      INTO v_list
      FROM (SELECT m.*, FIELD(m.map_zone_level, 'country', 'state', 'region', 'county', 'municipality') AS lvl
              FROM map_zone m
             WHERE (p_country IS NULL OR m.map_zone_country = UPPER(p_country))
               AND (p_state IS NULL OR m.map_zone_state = UPPER(p_state))
               AND (p_level IS NULL OR m.map_zone_level = LOWER(p_level))
               AND (p_county IS NULL OR m.map_zone_county = TRIM(p_county))
               AND (NULLIF(TRIM(p_query), '') IS NULL OR m.map_zone_name LIKE v_query
                    OR m.map_zone_region LIKE v_query OR m.map_zone_county LIKE v_query OR m.map_zone_municipality LIKE v_query)
             ORDER BY m.map_zone_country, m.map_zone_state, lvl, m.map_zone_region, m.map_zone_county,
                      m.map_zone_municipality
             LIMIT v_limit) z
     LIMIT 1;
    RETURN COALESCE(v_list, JSON_ARRAY());
END //

DROP FUNCTION IF EXISTS fn_map_zone_geojson //
CREATE FUNCTION fn_map_zone_geojson(p_zone_id INT)
RETURNS JSON
READS SQL DATA
BEGIN
    RETURN (SELECT JSON_OBJECT('type', 'Feature', 'id', z.map_zone_id,
                               'properties', JSON_OBJECT('id', z.map_zone_id, 'level', z.map_zone_level,
                                   'country', z.map_zone_country, 'state', z.map_zone_state,
                                   'region', z.map_zone_region, 'county', z.map_zone_county, 'municipality', z.map_zone_municipality,
                                   'code', z.map_zone_code, 'name', z.map_zone_name, 'source', z.map_zone_source,
                                   'stamp', DATE_FORMAT(z.map_zone_stamp, '%Y-%m-%dT%H:%i:%sZ'),
                                   'bbox', fn_regulation_zone_bbox(z.map_zone_shape)),
                               'geometry', ST_AsGeoJSON(z.map_zone_shape, 6))
              FROM map_zone z WHERE z.map_zone_id = p_zone_id);
END //

DROP FUNCTION IF EXISTS fn_map_zone_at_json //
CREATE FUNCTION fn_map_zone_at_json(p_country CHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
                                    p_level VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
                                    p_lon DOUBLE, p_lat DOUBLE)
RETURNS JSON
READS SQL DATA
BEGIN
    DECLARE v_point POINT;
    DECLARE v_list JSON DEFAULT NULL;
    IF p_lon IS NULL OR p_lat IS NULL OR p_lon NOT BETWEEN -180 AND 180 OR p_lat NOT BETWEEN -90 AND 90 THEN
        RETURN NULL;
    END IF;
    SET v_point = ST_PointFromText(CONCAT('POINT(', p_lon, ' ', p_lat, ')'), 4326, 'axis-order=long-lat');
    SELECT JSON_ARRAYAGG(JSON_OBJECT('id', z.map_zone_id, 'level', z.map_zone_level, 'country', z.map_zone_country,
                                     'state', z.map_zone_state, 'region', z.map_zone_region,
                                     'county', z.map_zone_county,
                                     'municipality', z.map_zone_municipality, 'code', z.map_zone_code,
                                     'name', z.map_zone_name, 'source', z.map_zone_source,
                                     'stamp', DATE_FORMAT(z.map_zone_stamp, '%Y-%m-%dT%H:%i:%sZ'),
                                     'bbox', fn_regulation_zone_bbox(z.map_zone_shape)))
           OVER (ORDER BY z.map_zone_country, z.map_zone_state,
                          FIELD(z.map_zone_level, 'country', 'state', 'region', 'county', 'municipality'),
                          z.map_zone_region, z.map_zone_county, z.map_zone_municipality
                 ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
      INTO v_list
      FROM map_zone z
     WHERE MBRContains(z.map_zone_shape, v_point)
       AND ST_Contains(z.map_zone_shape, v_point)
       AND (p_country IS NULL OR z.map_zone_country = UPPER(p_country))
       AND (p_level IS NULL OR z.map_zone_level = LOWER(p_level))
     LIMIT 1;
    RETURN COALESCE(v_list, JSON_ARRAY());
END //

DROP PROCEDURE IF EXISTS sp_map_zone_insert //
CREATE PROCEDURE sp_map_zone_insert(
    IN  p_level        VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_country      CHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_state        VARCHAR(3) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_region       VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_county       VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_municipality VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_code         VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_name         VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_source       VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_geojson      LONGTEXT,
    OUT p_zone_id      INT,
    OUT p_status       VARCHAR(16))
proc_body: BEGIN
    DECLARE v_level VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT LOWER(TRIM(p_level));
    DECLARE v_country CHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT UPPER(NULLIF(TRIM(p_country), ''));
    DECLARE v_state VARCHAR(3) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT UPPER(NULLIF(TRIM(p_state), ''));
    DECLARE v_region VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULLIF(TRIM(p_region), '');
    DECLARE v_county VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULLIF(TRIM(p_county), '');
    DECLARE v_muni VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULLIF(TRIM(p_municipality), '');
    DECLARE v_shape GEOMETRY DEFAULT NULL;
    SET p_zone_id = NULL, p_status = NULL;
    IF v_country IS NULL OR p_geojson IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'sp_map_zone_insert: level, country and shape are required';
    END IF;
    IF NOT ((v_level = 'country' AND v_state IS NULL AND v_region IS NULL AND v_county IS NULL AND v_muni IS NULL)
         OR (v_level = 'state' AND v_state IS NOT NULL AND v_region IS NULL AND v_county IS NULL AND v_muni IS NULL)
         OR (v_level = 'region' AND v_state IS NOT NULL AND v_region IS NOT NULL AND v_county IS NULL
             AND v_muni IS NULL)
         OR (v_level = 'county' AND v_state IS NOT NULL AND v_region IS NULL AND v_county IS NOT NULL
             AND v_muni IS NULL)
         OR (v_level = 'municipality' AND v_state IS NOT NULL AND v_region IS NULL AND v_muni IS NOT NULL)) OR v_level IS NULL THEN
        SET p_status = 'invalid_level';
        LEAVE proc_body;
    END IF;

    SELECT map_zone_id INTO p_zone_id FROM map_zone
     WHERE map_zone_key = CONCAT_WS('|', v_level, v_country, COALESCE(v_state, ''), COALESCE(v_region, ''),
                                    COALESCE(v_county, ''), COALESCE(v_muni, ''))
     LIMIT 1;
    IF p_zone_id IS NOT NULL THEN
        SET p_status = 'duplicate';
        LEAVE proc_body;
    END IF;
    SET v_shape = fn_regulation_zone_shape(p_geojson);
    IF v_shape IS NULL THEN
        SET p_status = 'invalid_shape';
        LEAVE proc_body;
    END IF;
    INSERT INTO map_zone (map_zone_level, map_zone_country, map_zone_state, map_zone_region, map_zone_county,
                          map_zone_municipality, map_zone_code, map_zone_name, map_zone_source, map_zone_shape)
    VALUES (v_level, v_country, v_state, v_region, v_county, v_muni, NULLIF(TRIM(p_code), ''), NULLIF(TRIM(p_name), ''),
            NULLIF(TRIM(p_source), ''), v_shape);
    SET p_zone_id = LAST_INSERT_ID(), p_status = 'created';
END //

DROP PROCEDURE IF EXISTS sp_map_zone_update //
CREATE PROCEDURE sp_map_zone_update(
    IN  p_zone_id      INT,
    IN  p_level        VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_country      CHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_state        VARCHAR(3) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_region       VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_county       VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_municipality VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_code         VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_name         VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_source       VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_geojson      LONGTEXT,
    OUT p_status       VARCHAR(16))
proc_body: BEGIN
    DECLARE v_found INT DEFAULT 0;
    DECLARE v_level VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_country CHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_state VARCHAR(3) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_region VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_county VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_muni VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_shape GEOMETRY DEFAULT NULL;
    SET p_status = NULL;

    SELECT 1, map_zone_level, map_zone_country, map_zone_state, map_zone_region, map_zone_county, map_zone_municipality
      INTO v_found, v_level, v_country, v_state, v_region, v_county, v_muni
      FROM map_zone WHERE map_zone_id = p_zone_id;
    IF v_found = 0 THEN
        SET p_status = 'not_found';
        LEAVE proc_body;
    END IF;
    SET v_level = COALESCE(LOWER(NULLIF(TRIM(p_level), '')), v_level),
        v_country = COALESCE(UPPER(NULLIF(TRIM(p_country), '')), v_country),
        v_state = IF(p_state IS NULL, v_state, UPPER(NULLIF(TRIM(p_state), ''))),
        v_region = IF(p_region IS NULL, v_region, NULLIF(TRIM(p_region), '')),
        v_county = IF(p_county IS NULL, v_county, NULLIF(TRIM(p_county), '')),
        v_muni = IF(p_municipality IS NULL, v_muni, NULLIF(TRIM(p_municipality), ''));
    IF NOT ((v_level = 'country' AND v_state IS NULL AND v_region IS NULL AND v_county IS NULL AND v_muni IS NULL)
         OR (v_level = 'state' AND v_state IS NOT NULL AND v_region IS NULL AND v_county IS NULL AND v_muni IS NULL)
         OR (v_level = 'region' AND v_state IS NOT NULL AND v_region IS NOT NULL AND v_county IS NULL
             AND v_muni IS NULL)
         OR (v_level = 'county' AND v_state IS NOT NULL AND v_region IS NULL AND v_county IS NOT NULL
             AND v_muni IS NULL)
         OR (v_level = 'municipality' AND v_state IS NOT NULL AND v_region IS NULL AND v_muni IS NOT NULL)) THEN
        SET p_status = 'invalid_level';
        LEAVE proc_body;
    END IF;
    IF EXISTS (SELECT 1 FROM map_zone
                WHERE map_zone_key = CONCAT_WS('|', v_level, v_country, COALESCE(v_state, ''),
                                               COALESCE(v_region, ''), COALESCE(v_county, ''), COALESCE(v_muni, ''))
                  AND map_zone_id <> p_zone_id) THEN
        SET p_status = 'duplicate';
        LEAVE proc_body;
    END IF;
    IF p_geojson IS NOT NULL THEN
        SET v_shape = fn_regulation_zone_shape(p_geojson);
        IF v_shape IS NULL THEN
            SET p_status = 'invalid_shape';
            LEAVE proc_body;
        END IF;
    END IF;

    UPDATE map_zone
       SET map_zone_level = v_level,
           map_zone_country = v_country,
           map_zone_state = v_state,
           map_zone_region = v_region,
           map_zone_county = v_county,
           map_zone_municipality = v_muni,
           map_zone_code = IF(p_code IS NULL, map_zone_code, NULLIF(TRIM(p_code), '')),
           map_zone_name = IF(p_name IS NULL, map_zone_name, NULLIF(TRIM(p_name), '')),
           map_zone_source = IF(p_source IS NULL, map_zone_source, NULLIF(TRIM(p_source), '')),
           map_zone_shape = COALESCE(v_shape, map_zone_shape),
           map_zone_stamp = IF(v_shape IS NULL, map_zone_stamp, UTC_TIMESTAMP(6))
     WHERE map_zone_id = p_zone_id;
    SET p_status = 'updated';
END //

DROP PROCEDURE IF EXISTS sp_map_zone_delete //
CREATE PROCEDURE sp_map_zone_delete(
    IN  p_zone_id INT,
    OUT p_status  VARCHAR(16))
BEGIN
    DELETE FROM map_zone WHERE map_zone_id = p_zone_id;
    SET p_status = IF(ROW_COUNT() > 0, 'deleted', 'not_found');
END //
DELIMITER ;
