-- envmap/script02_Funct.sql: the read surface of envmap. The map service reads ONLY through these functions,
-- never the tables. Each is a stored FUNCTION (not a procedure) so its result can be asserted from SQL
-- (UNIT_TESTS/unit_test@EnvmapRead.sql); callers use SELECT fn_...(...).
-- Idempotent: every function drops itself first, so the file can be re-run on a live envmap.
--
-- Ported from the MSSQL envionx readers (mssql/script02_Funct.sql): fn_shapes_bbox_geojson, fn_lake_shape_geojson,
-- fn_lake_barriers_json, fn_lake_map_list, fn_lake_map_handler. Differences, all because envmap has no `lake` table
-- and MySQL has no geography Reduce:
--   * no lakeName / locType in the output (the caller resolves names by lakeId);
--   * an unknown lake and a lake with no rows look the same: NULL from fn_lake_shape_geojson, empty arrays elsewhere;
--   * simplification is ST_Simplify (Douglas-Peucker) on the shape with its SRID dropped, i.e. in plain degrees
--     (x = longitude, y = latitude), with the metre tolerance divided by 111,320 m per degree. Near the poles that
--     keeps a little more detail east-west than MSSQL Reduce does; it never keeps less;
--   * fn_shapes_bbox_geojson selects by bounding-rectangle overlap on the Lake_Shape_index cache (lon/lat rectangle,
--     length - see script01_createTable.sql), not by exact intersection: a shape whose rectangle touches the box but
--     whose line does not is also returned. Exact geodesic intersection of large outlines costs too much CPU on the
--     droplet. A shape crossing the antimeridian has a -180..180 rectangle and is returned for every box at its latitude;
--   * a simplified shape that collapses to a point is left out; a GeometryCollection stays one GeoJSON
--     GeometryCollection feature (MSSQL splits it into one feature per part).
-- Coordinates: GeoJSON [lon, lat], 6 decimals (~0.1 m).
-- Caller of every function: the envmap service (efcs-backend/service/envmap, MySqlEnvmapStore); docapi calls that service.

DELIMITER //

-- ------------------------------------------------------------------------------------------------------------
-- fn_shape_length_m: geodesic length of a shape in metres - line length, polygon outer-ring perimeter, the sum over
--   the parts of a multi-geometry / collection; points count 0. The size measure of fn_shapes_bbox_geojson (shapes
--   shorter than 2 screen pixels are left out, longest first) and of fn_lake_shape_geojson's @detail tolerance.
--   Same measure as MSSQL geography STLength(), except that holes are not added to a polygon's perimeter.
--   ST_GeometryType names a collection GEOMCOLLECTION (MySQL 8); GEOMETRYCOLLECTION is kept as well. Until 2026-12-07
--   only the second was checked, so 11 collections (a line plus a stray point) had length 0 in Lake_Shape_index.
-- ------------------------------------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS fn_shape_length_m //
CREATE FUNCTION fn_shape_length_m(p_g GEOMETRY)
RETURNS DOUBLE
DETERMINISTIC NO SQL
BEGIN
    DECLARE v_type VARCHAR(32);
    DECLARE v_part GEOMETRY;
    DECLARE v_n INT;
    DECLARE v_i INT DEFAULT 1;
    DECLARE v_len DOUBLE DEFAULT 0;
    IF p_g IS NULL THEN
        RETURN NULL;
    END IF;
    SET v_type = ST_GeometryType(p_g);
    IF v_type IN ('LINESTRING', 'MULTILINESTRING') THEN
        RETURN ST_Length(p_g);
    ELSEIF v_type = 'POLYGON' THEN
        RETURN ST_Length(ST_ExteriorRing(p_g));
    ELSEIF v_type IN ('MULTIPOLYGON', 'GEOMCOLLECTION', 'GEOMETRYCOLLECTION') THEN
        SET v_n = ST_NumGeometries(p_g);
        WHILE v_i <= v_n DO
            SET v_part = ST_GeometryN(p_g, v_i);
            SET v_type = ST_GeometryType(v_part);
            IF v_type IN ('LINESTRING', 'MULTILINESTRING') THEN
                SET v_len = v_len + ST_Length(v_part);
            ELSEIF v_type = 'POLYGON' THEN
                SET v_len = v_len + ST_Length(ST_ExteriorRing(v_part));
            END IF;
            SET v_i = v_i + 1;
        END WHILE;
        RETURN v_len;
    END IF;
    RETURN 0;
END //

-- ------------------------------------------------------------------------------------------------------------
-- fn_shapes_bbox_geojson: the water-body shapes (lake outlines, river lines) whose rectangle crosses a box, simplified
--   for a web-map zoom level, as a GeoJSON FeatureCollection. The map-tile read.
-- p_west/p_south/p_east/p_north: degrees (WGS 84). NULL for a box that is not one: a NULL edge, west >= east,
--   south >= north, latitude outside -85..85, longitude outside -180..180, or wider/taller than 5 degrees.
--   Boxes do not cross the antimeridian.
-- p_zoom: 0..22 (clamped). One screen pixel at that zoom (256-px tiles, the box's middle latitude) is the tolerance in
--   metres: shapes are simplified by it, and a shape shorter than 2 pixels (fn_shape_length_m) is left out.
-- p_limit: most features, longest first (NULL -> 500, clamped 1..2000); truncated = true when more qualified.
-- Returns {"type":"FeatureCollection","bbox":[w,s,e,n],"zoom","toleranceM","truncated",
--          "features":[{"type":"Feature","properties":{"id","lakeId","kind"},"geometry":{...}}]}
-- kind: "line" (Lake_Shape_type 1), "outline" (2), "shape" (other / NULL). Shapes are whole, not clipped to the box.
-- Sort buffer: the ordered feature list (JSON_ARRAYAGG ... OVER (ORDER BY ...)) sorts whole features, and one large
--   outline (Great Slave Lake at zoom 10: ~800 KB of GeoJSON) is bigger than the default 256 KB sort_buffer_size, which
--   fails with ERROR 1038 "Out of sort memory". The function raises the SESSION buffer to 64 MB (allocated only as far
--   as used) for its own query and puts the caller's value back on every exit, errors included.
-- ------------------------------------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS fn_shapes_bbox_geojson //
CREATE FUNCTION fn_shapes_bbox_geojson(p_west DOUBLE, p_south DOUBLE, p_east DOUBLE, p_north DOUBLE,
                                       p_zoom INT, p_limit INT)
RETURNS JSON
READS SQL DATA
BEGIN
    DECLARE v_z INT;
    DECLARE v_max INT;
    DECLARE v_tol DOUBLE;
    DECLARE v_box GEOMETRY;
    DECLARE v_total INT DEFAULT 0;
    DECLARE v_features JSON DEFAULT NULL;
    DECLARE v_sort BIGINT DEFAULT @@SESSION.sort_buffer_size;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN SET SESSION sort_buffer_size = v_sort; RESIGNAL; END;

    IF p_west IS NULL OR p_south IS NULL OR p_east IS NULL OR p_north IS NULL
       OR p_west >= p_east OR p_south >= p_north
       OR p_west < -180 OR p_east > 180 OR p_south < -85 OR p_north > 85
       OR p_east - p_west > 5 OR p_north - p_south > 5 THEN
        RETURN NULL;
    END IF;

    SET SESSION sort_buffer_size = GREATEST(v_sort, 67108864);
    SET v_z   = CASE WHEN p_zoom IS NULL OR p_zoom < 0 THEN 0 WHEN p_zoom > 22 THEN 22 ELSE p_zoom END;
    SET v_max = CASE WHEN p_limit IS NULL OR p_limit < 1 THEN 500 WHEN p_limit > 2000 THEN 2000 ELSE p_limit END;
    -- metres per pixel of a 256-px web-mercator tile at zoom v_z and the box's middle latitude
    SET v_tol = 156543.03392 * COS(RADIANS((p_south + p_north) / 2)) / POW(2, v_z);
    -- planar lon/lat box (SRID 0), matched against Lake_Shape_index.env: only the <= v_max shapes returned are read
    SET v_box = ST_GeomFromText(CONCAT('POLYGON((', p_west, ' ', p_south, ',', p_east, ' ', p_south, ',',
                                       p_east, ' ', p_north, ',', p_west, ' ', p_north, ',', p_west, ' ', p_south, '))'), 0);

    WITH hit AS (
        SELECT i.lake_id, i.Lake_Shape_id AS id, i.len_m AS len
          FROM Lake_Shape_index i
         WHERE MBRIntersects(i.env, v_box)
    ), ranked AS (
        SELECT h.lake_id, h.id, COUNT(*) OVER () AS total,
               ROW_NUMBER() OVER (ORDER BY h.len DESC, h.lake_id, h.id) AS rn
          FROM hit h
         WHERE h.len >= 2 * v_tol
    ), feat AS (
        SELECT r.rn, r.total,
               JSON_OBJECT('type', 'Feature',
                           'properties', JSON_OBJECT('id', s.Lake_Shape_id, 'lakeId', s.lake_id,
                                                     'kind', CASE s.Lake_Shape_type WHEN 1 THEN 'line'
                                                                                    WHEN 2 THEN 'outline' ELSE 'shape' END),
                           'geometry', g.geo) AS f
          FROM ranked r
          JOIN Lake_Shape s ON s.lake_id = r.lake_id AND s.Lake_Shape_id = r.id
          JOIN LATERAL (SELECT ST_AsGeoJSON(ST_Simplify(ST_SRID(s.Lake_Shape_shape, 0), v_tol / 111320), 6) AS geo) g
         WHERE r.rn <= v_max
           AND JSON_UNQUOTE(JSON_EXTRACT(g.geo, '$.type')) NOT IN ('Point', 'MultiPoint')
    )
    SELECT total, JSON_ARRAYAGG(f) OVER (ORDER BY rn ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
      INTO v_total, v_features
      FROM feat
     LIMIT 1;
    SET SESSION sort_buffer_size = v_sort;

    RETURN JSON_OBJECT('type', 'FeatureCollection',
                       'bbox', JSON_ARRAY(p_west, p_south, p_east, p_north),
                       'zoom', v_z,
                       'toleranceM', ROUND(v_tol, 2),
                       'truncated', IF(v_total > v_max, CAST('true' AS JSON), CAST('false' AS JSON)),
                       'features', COALESCE(v_features, JSON_ARRAY()));
END //

-- ------------------------------------------------------------------------------------------------------------
-- fn_lake_shape_geojson: the shapes of one water body as a GeoJSON FeatureCollection (Leaflet L.geoJSON).
-- NULL when the water body has no shape (or is unknown - envmap cannot tell the two apart).
-- p_detail: NULL or <= 0 = the shapes as stored. Otherwise each shape is simplified with one tolerance for the whole
--   water body, its total length (Lake_Shape_index.len_m) / p_detail metres, so the output stays near p_detail vertices
--   whatever the size.
-- Returns {"type":"FeatureCollection","lakeId",
--          "features":[{"type":"Feature","properties":{"id","kind"},"geometry":{...}}]}, ordered by type, then id.
-- Sort buffer: the ordered feature list (JSON_ARRAYAGG ... OVER (ORDER BY ...)) sorts whole features, and one large
--   outline (Great Slave Lake as stored: ~6 MB of GeoJSON) is bigger than the default 256 KB sort_buffer_size, which
--   fails with ERROR 1038 "Out of sort memory". The function raises the SESSION buffer to 64 MB (allocated only as far
--   as used) for its own query and puts the caller's value back on every exit, errors included.
-- ------------------------------------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS fn_lake_shape_geojson //
CREATE FUNCTION fn_lake_shape_geojson(p_lake_id CHAR(36) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, p_detail INT)
RETURNS JSON
READS SQL DATA
BEGIN
    DECLARE v_tol DOUBLE DEFAULT NULL;
    DECLARE v_features JSON DEFAULT NULL;
    DECLARE v_sort BIGINT DEFAULT @@SESSION.sort_buffer_size;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN SET SESSION sort_buffer_size = v_sort; RESIGNAL; END;

    IF NOT EXISTS (SELECT 1 FROM Lake_Shape WHERE lake_id = p_lake_id) THEN
        RETURN NULL;
    END IF;
    SET SESSION sort_buffer_size = GREATEST(v_sort, 67108864);
    IF p_detail > 0 THEN
        SELECT SUM(len_m) / p_detail / 111320 INTO v_tol
          FROM Lake_Shape_index WHERE lake_id = p_lake_id;
    END IF;

    WITH feat AS (
        SELECT s.Lake_Shape_type, s.Lake_Shape_id,
               JSON_OBJECT('type', 'Feature',
                           'properties', JSON_OBJECT('id', s.Lake_Shape_id,
                                                     'kind', CASE s.Lake_Shape_type WHEN 1 THEN 'line'
                                                                                    WHEN 2 THEN 'outline' ELSE 'shape' END),
                           'geometry', g.geo) AS f
          FROM Lake_Shape s
          JOIN LATERAL (SELECT IF(v_tol > 0, ST_AsGeoJSON(ST_Simplify(ST_SRID(s.Lake_Shape_shape, 0), v_tol), 6),
                                             ST_AsGeoJSON(s.Lake_Shape_shape, 6)) AS geo) g
         WHERE s.lake_id = p_lake_id
           AND JSON_UNQUOTE(JSON_EXTRACT(g.geo, '$.type')) NOT IN ('Point', 'MultiPoint')
    )
    SELECT JSON_ARRAYAGG(f) OVER (ORDER BY Lake_Shape_type, Lake_Shape_id
                                  ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
      INTO v_features
      FROM feat
     LIMIT 1;

    SET SESSION sort_buffer_size = v_sort;

    RETURN JSON_OBJECT('type', 'FeatureCollection', 'lakeId', p_lake_id,
                       'features', COALESCE(v_features, JSON_ARRAY()));
END //

-- ------------------------------------------------------------------------------------------------------------
-- fn_barriers_bbox_geojson: the dams (lake_dam) and waterfalls (lake_waterfall) inside a box, as GeoJSON points.
-- Same box rules as fn_shapes_bbox_geojson (NULL for a bad box). p_limit: NULL -> 500, clamped 1..2000; named
-- features first (by name), then unnamed, then by position; truncated = true when more were inside the box.
-- Returns {"type":"FeatureCollection","bbox","truncated",
--          "features":[{"type":"Feature","properties":{"id","barrier","name","type","lakeId","barDeg"},
--                       "geometry":{"type":"Point","coordinates":[lon,lat]}}]}
-- barrier: "dam" / "waterfall". Served by IX_lake_dam_lat_lon / IX_lake_waterfall_lat_lon.
-- ------------------------------------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS fn_barriers_bbox_geojson //
CREATE FUNCTION fn_barriers_bbox_geojson(p_west DOUBLE, p_south DOUBLE, p_east DOUBLE, p_north DOUBLE, p_limit INT)
RETURNS JSON
READS SQL DATA
BEGIN
    DECLARE v_max INT;
    DECLARE v_total INT DEFAULT 0;
    DECLARE v_features JSON DEFAULT NULL;

    IF p_west IS NULL OR p_south IS NULL OR p_east IS NULL OR p_north IS NULL
       OR p_west >= p_east OR p_south >= p_north
       OR p_west < -180 OR p_east > 180 OR p_south < -85 OR p_north > 85
       OR p_east - p_west > 5 OR p_north - p_south > 5 THEN
        RETURN NULL;
    END IF;
    SET v_max = CASE WHEN p_limit IS NULL OR p_limit < 1 THEN 500 WHEN p_limit > 2000 THEN 2000 ELSE p_limit END;

    WITH b AS (
        SELECT 'dam' AS barrier, lake_dam_id AS id, lake_dam_name AS name, lake_dam_type AS type, lake_id, lat, lon,
               bar_deg
          FROM lake_dam
         WHERE lat BETWEEN p_south AND p_north AND lon BETWEEN p_west AND p_east
        UNION ALL
        SELECT 'waterfall', lake_waterfall_id, lake_waterfall_name, lake_waterfall_type, lake_id, lat, lon, bar_deg
          FROM lake_waterfall
         WHERE lat BETWEEN p_south AND p_north AND lon BETWEEN p_west AND p_east
    ), ranked AS (
        SELECT b.*, COUNT(*) OVER () AS total,
               ROW_NUMBER() OVER (ORDER BY name IS NULL, name, lat, lon, id) AS rn
          FROM b
    ), feat AS (
        SELECT rn, total,
               JSON_OBJECT('type', 'Feature',
                           'properties', JSON_OBJECT('id', id, 'barrier', barrier, 'name', name, 'type', type,
                                                     'lakeId', lake_id, 'barDeg', bar_deg),
                           'geometry', JSON_OBJECT('type', 'Point', 'coordinates', JSON_ARRAY(lon, lat))) AS f
          FROM ranked
         WHERE rn <= v_max
    )
    SELECT total, JSON_ARRAYAGG(f) OVER (ORDER BY rn ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
      INTO v_total, v_features
      FROM feat
     LIMIT 1;

    RETURN JSON_OBJECT('type', 'FeatureCollection',
                       'bbox', JSON_ARRAY(p_west, p_south, p_east, p_north),
                       'truncated', IF(v_total > v_max, CAST('true' AS JSON), CAST('false' AS JSON)),
                       'features', COALESCE(v_features, JSON_ARRAY()));
END //

-- ------------------------------------------------------------------------------------------------------------
-- fn_lake_barriers_json: the waterfalls and dams linked to one water body (port of MSSQL fn_lake_barriers_json).
-- Returns {"lakeId","waterfalls":[{"id","name","type","CGNDB","chnFeatureId","cabdId","lat","lon","province",
--          "linkMethod","linkDistanceM","barDeg"}],"dams":[same fields]}; each array is [] when empty; NULL for a NULL id.
-- Named features first by name, then unnamed by position. linkMethod name_near is less certain than the CHN links.
-- ------------------------------------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS fn_lake_barriers_json //
CREATE FUNCTION fn_lake_barriers_json(p_lake_id CHAR(36) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci)
RETURNS JSON
READS SQL DATA
BEGIN
    DECLARE v_falls JSON DEFAULT NULL;
    DECLARE v_dams JSON DEFAULT NULL;
    IF p_lake_id IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT JSON_ARRAYAGG(JSON_OBJECT('id', lake_waterfall_id, 'name', lake_waterfall_name, 'type', lake_waterfall_type,
                                     'CGNDB', RTRIM(CGNDB), 'chnFeatureId', chn_feature_id, 'cabdId', cabd_id,
                                     'lat', lat, 'lon', lon, 'province', province, 'linkMethod', link_method,
                                     'linkDistanceM', link_distance_m, 'barDeg', bar_deg))
           OVER (ORDER BY lake_waterfall_name IS NULL, lake_waterfall_name, lat, lon
                 ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
      INTO v_falls
      FROM lake_waterfall WHERE lake_id = p_lake_id
     LIMIT 1;

    SELECT JSON_ARRAYAGG(JSON_OBJECT('id', lake_dam_id, 'name', lake_dam_name, 'type', lake_dam_type,
                                     'CGNDB', RTRIM(CGNDB), 'chnFeatureId', chn_feature_id, 'cabdId', cabd_id,
                                     'lat', lat, 'lon', lon, 'province', province, 'linkMethod', link_method,
                                     'linkDistanceM', link_distance_m, 'barDeg', bar_deg))
           OVER (ORDER BY lake_dam_name IS NULL, lake_dam_name, lat, lon
                 ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
      INTO v_dams
      FROM lake_dam WHERE lake_id = p_lake_id
     LIMIT 1;

    RETURN JSON_OBJECT('lakeId', p_lake_id,
                       'waterfalls', COALESCE(v_falls, JSON_ARRAY()),
                       'dams', COALESCE(v_dams, JSON_ARRAY()));
END //

-- ------------------------------------------------------------------------------------------------------------
-- fn_lake_map_list_json: every map / document / link attached to a water body, oldest first, WITHOUT the file bytes
-- (port of MSSQL fn_lake_map_list). Returns [{"id","type","kind","source","author","link","label","location",
-- "lat","lon","tag","stamp"}], [] when none. type: format (0 link, 1 jpg, 2 png, 8 pdf, ...); kind: 4 link, 1 map,
-- 2 document, 8 image. The bytes come from fn_lake_map_pic.
-- ------------------------------------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS fn_lake_map_list_json //
CREATE FUNCTION fn_lake_map_list_json(p_owner CHAR(36) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci)
RETURNS JSON
READS SQL DATA
BEGIN
    DECLARE v_list JSON DEFAULT NULL;
    SELECT JSON_ARRAYAGG(JSON_OBJECT('id', lake_map_id, 'type', lake_map_type, 'kind', lake_map_kind,
                                     'source', lake_map_source, 'author', lake_map_author, 'link', lake_map_link,
                                     'label', lake_map_label, 'location', lake_map_location,
                                     'lat', lake_map_lat, 'lon', lake_map_lon, 'tag', lake_map_tag,
                                     'stamp', DATE_FORMAT(lake_map_stamp, '%Y-%m-%dT%H:%i:%sZ')))
           OVER (ORDER BY lake_map_stamp, lake_map_id ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
      INTO v_list
      FROM lake_map WHERE lake_map_ownerid = p_owner
     LIMIT 1;
    RETURN COALESCE(v_list, JSON_ARRAY());
END //

-- ------------------------------------------------------------------------------------------------------------
-- fn_lake_map_pic: the bytes of one attached map / document, only for the water body that owns it (port of MSSQL
-- fn_lake_map_handler); NULL when the id is unknown or belongs to another water body. The label from
-- fn_lake_map_list_json gives the file name / MIME type.
-- ------------------------------------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS fn_lake_map_pic //
CREATE FUNCTION fn_lake_map_pic(p_owner CHAR(36) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, p_map_id INT)
RETURNS LONGBLOB
READS SQL DATA
BEGIN
    RETURN (SELECT lake_map_pic FROM lake_map WHERE lake_map_id = p_map_id AND lake_map_ownerid = p_owner);
END //

-- ------------------------------------------------------------------------------------------------------------
-- fn_lake_map_pic_size / fn_lake_map_pic_part: one attached file read in byte ranges, only for the water body that
-- owns it (NULL otherwise), so the envmap service can stream a file without holding it whole in memory (2026-12-03:
-- a 26.8 MB map read through fn_lake_map_pic OOM-killed the 160 MB service, since MySqlConnector buffers a whole row).
-- p_offset is 0-based; a range past the end returns an empty blob. On a warm buffer pool the size takes ~50 ms and a
-- 2 MiB part ~5 ms for the 26.8 MB row.
-- ------------------------------------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS fn_lake_map_pic_size //
CREATE FUNCTION fn_lake_map_pic_size(p_owner CHAR(36) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, p_map_id INT)
RETURNS BIGINT
READS SQL DATA
BEGIN
    RETURN (SELECT LENGTH(lake_map_pic) FROM lake_map WHERE lake_map_id = p_map_id AND lake_map_ownerid = p_owner);
END //

DROP FUNCTION IF EXISTS fn_lake_map_pic_part //
CREATE FUNCTION fn_lake_map_pic_part(p_owner CHAR(36) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, p_map_id INT,
                                     p_offset BIGINT, p_length INT)
RETURNS LONGBLOB
READS SQL DATA
BEGIN
    RETURN (SELECT SUBSTRING(lake_map_pic, p_offset + 1, p_length)
              FROM lake_map WHERE lake_map_id = p_map_id AND lake_map_ownerid = p_owner);
END //

-- ------------------------------------------------------------------------------------------------------------
-- fn_lake_doc_list_json: every document of a water body, oldest first, WITHOUT the bytes. Returns
-- [{"id","name","title","source","author","size","stamp"}], [] when none. The bytes come from fn_lake_doc_file_part.
-- ------------------------------------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS fn_lake_doc_list_json //
CREATE FUNCTION fn_lake_doc_list_json(p_lake CHAR(36) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci)
RETURNS JSON
READS SQL DATA
BEGIN
    DECLARE v_list JSON DEFAULT NULL;
    SELECT JSON_ARRAYAGG(JSON_OBJECT('id', lake_doc_id, 'name', lake_doc_name, 'title', lake_doc_title,
                                     'source', lake_doc_source, 'author', lake_doc_author, 'size', lake_doc_size,
                                     'stamp', DATE_FORMAT(lake_doc_stamp, '%Y-%m-%dT%H:%i:%sZ')))
           OVER (ORDER BY lake_doc_stamp, lake_doc_id ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
      INTO v_list
      FROM lake_doc WHERE lake_id = LOWER(p_lake)
     LIMIT 1;
    RETURN COALESCE(v_list, JSON_ARRAY());
END //

-- ------------------------------------------------------------------------------------------------------------
-- fn_lake_doc_file_part: at most p_length bytes of one document from the 0-based p_offset, only for the water body
-- that owns it (NULL otherwise); empty past the end. The service streams a file in parts (same reason as
-- fn_lake_map_pic_part: MySqlConnector buffers a whole row). The size is lake_doc_size in fn_lake_doc_list_json.
-- ------------------------------------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS fn_lake_doc_file_part //
CREATE FUNCTION fn_lake_doc_file_part(p_lake CHAR(36) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci, p_doc_id INT,
                                      p_offset BIGINT, p_length INT)
RETURNS LONGBLOB
READS SQL DATA
BEGIN
    RETURN (SELECT SUBSTRING(lake_doc_file, p_offset + 1, p_length)
              FROM lake_doc WHERE lake_doc_id = p_doc_id AND lake_id = LOWER(p_lake));
END //

-- ------------------------------------------------------------------------------------------------------------
-- fn_regulation_zone_bbox: [west, south, east, north] in degrees (6 decimals) of a SRID 4326 shape: the envelope of
-- the shape with SRID 0 (x = longitude, as Lake_Shape_index.env). Caller: fn_regulation_zone_list_json,
-- fn_regulation_zone_geojson.
-- ------------------------------------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS fn_regulation_zone_bbox //
CREATE FUNCTION fn_regulation_zone_bbox(p_shape GEOMETRY)
RETURNS JSON
DETERMINISTIC
BEGIN
    DECLARE v_env GEOMETRY;
    IF p_shape IS NULL THEN
        RETURN NULL;
    END IF;
    SET v_env = ST_Envelope(ST_SRID(p_shape, 0));
    IF ST_GeometryType(v_env) <> 'POLYGON' THEN
        RETURN NULL;
    END IF;
    RETURN JSON_ARRAY(ROUND(ST_X(ST_PointN(ST_ExteriorRing(v_env), 1)), 6),
                      ROUND(ST_Y(ST_PointN(ST_ExteriorRing(v_env), 1)), 6),
                      ROUND(ST_X(ST_PointN(ST_ExteriorRing(v_env), 3)), 6),
                      ROUND(ST_Y(ST_PointN(ST_ExteriorRing(v_env), 3)), 6));
END //

-- ------------------------------------------------------------------------------------------------------------
-- fn_regulation_zone_shape: the GeoJSON geometry p_geojson (Polygon or MultiPolygon, x = longitude) as a SRID 4326
-- shape, or NULL when it is not a valid polygon / multipolygon (wrong type, self-intersection, open ring, ...).
-- Z values are dropped. Caller: sp_regulation_zone_insert, sp_regulation_zone_update.
-- ------------------------------------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS fn_regulation_zone_shape //
CREATE FUNCTION fn_regulation_zone_shape(p_geojson LONGTEXT)
RETURNS GEOMETRY
DETERMINISTIC
BEGIN
    DECLARE v_shape GEOMETRY DEFAULT NULL;
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION SET v_shape = NULL;
    SET v_shape = ST_GeomFromGeoJSON(p_geojson, 2, 4326);
    IF v_shape IS NULL OR ST_GeometryType(v_shape) NOT IN ('POLYGON', 'MULTIPOLYGON') OR NOT ST_IsValid(v_shape) THEN
        RETURN NULL;
    END IF;
    RETURN v_shape;
END //

-- ------------------------------------------------------------------------------------------------------------
-- fn_regulation_zone_list_json: the regulation zones of a country (p_country) and state / province (p_state), ordered
-- by country, state, zone, WITHOUT the shape. NULL p_country = every country, NULL p_state = every state of the
-- country. Returns [{"id","country","state","zone","name","source","stamp","bbox":[west,south,east,north]}], [] when
-- none. Caller: envmap service MySqlEnvmapStore.ListRegulationZonesAsync (RegulationZoneController.ListZones).
-- ------------------------------------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS fn_regulation_zone_list_json //
CREATE FUNCTION fn_regulation_zone_list_json(p_country CHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
                                             p_state VARCHAR(3) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci)
RETURNS JSON
READS SQL DATA
BEGIN
    DECLARE v_list JSON DEFAULT NULL;
    SELECT JSON_ARRAYAGG(JSON_OBJECT('id', z.regulation_zone_id, 'country', z.regulation_zone_country,
                                     'state', z.regulation_zone_state, 'zone', z.regulation_zone_zone,
                                     'name', z.regulation_zone_name, 'source', z.regulation_zone_source,
                                     'stamp', DATE_FORMAT(z.regulation_zone_stamp, '%Y-%m-%dT%H:%i:%sZ'),
                                     'bbox', fn_regulation_zone_bbox(z.regulation_zone_shape)))
           OVER (ORDER BY z.regulation_zone_country, z.regulation_zone_state, z.regulation_zone_zone
                 ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
      INTO v_list
      FROM regulation_zone z
     WHERE (p_country IS NULL OR z.regulation_zone_country = UPPER(p_country))
       AND (p_state IS NULL OR z.regulation_zone_state = UPPER(p_state))
     LIMIT 1;
    RETURN COALESCE(v_list, JSON_ARRAY());
END //

-- ------------------------------------------------------------------------------------------------------------
-- fn_regulation_zone_geojson: one regulation zone as a GeoJSON Feature
-- {"type":"Feature","id",properties:{"id","country","state","zone","name","source","stamp","bbox"},"geometry"},
-- coordinates rounded to 6 decimals (about 0.1 m); NULL when the id is unknown.
-- Caller: envmap service MySqlEnvmapStore.RegulationZoneAsync (RegulationZoneController.GetZone).
-- ------------------------------------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS fn_regulation_zone_geojson //
CREATE FUNCTION fn_regulation_zone_geojson(p_zone_id INT)
RETURNS JSON
READS SQL DATA
BEGIN
    RETURN (SELECT JSON_OBJECT('type', 'Feature', 'id', z.regulation_zone_id,
                               'properties', JSON_OBJECT('id', z.regulation_zone_id,
                                   'country', z.regulation_zone_country, 'state', z.regulation_zone_state,
                                   'zone', z.regulation_zone_zone, 'name', z.regulation_zone_name,
                                   'source', z.regulation_zone_source,
                                   'stamp', DATE_FORMAT(z.regulation_zone_stamp, '%Y-%m-%dT%H:%i:%sZ'),
                                   'bbox', fn_regulation_zone_bbox(z.regulation_zone_shape)),
                               'geometry', ST_AsGeoJSON(z.regulation_zone_shape, 6))
              FROM regulation_zone z WHERE z.regulation_zone_id = p_zone_id);
END //

-- ------------------------------------------------------------------------------------------------------------
-- fn_regulation_zone_at_json: every regulation zone whose shape contains the point (p_lon, p_lat), as the items of
-- fn_regulation_zone_list_json, ordered by country, state, zone. Zones may overlap (a border lake is in an Ontario FMZ
-- and a New York DEC region; a special area lies on a regular zone), so this returns ALL of them and never picks one.
-- p_country / p_state (NULL = any) narrow it to one jurisdiction, as dbo.Tributaries.state does for a source / mouth.
-- NULL when the point is outside lon -180..180 / lat -90..90; [] when no zone contains it.
-- Caller: envmap service MySqlEnvmapStore.RegulationZonesAtAsync (RegulationZoneController.ZonesAt).
-- ------------------------------------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS fn_regulation_zone_at_json //
CREATE FUNCTION fn_regulation_zone_at_json(p_country CHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
                                           p_state VARCHAR(3) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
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
    SELECT JSON_ARRAYAGG(JSON_OBJECT('id', z.regulation_zone_id, 'country', z.regulation_zone_country,
                                     'state', z.regulation_zone_state, 'zone', z.regulation_zone_zone,
                                     'name', z.regulation_zone_name, 'source', z.regulation_zone_source,
                                     'stamp', DATE_FORMAT(z.regulation_zone_stamp, '%Y-%m-%dT%H:%i:%sZ'),
                                     'bbox', fn_regulation_zone_bbox(z.regulation_zone_shape)))
           OVER (ORDER BY z.regulation_zone_country, z.regulation_zone_state, z.regulation_zone_zone
                 ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
      INTO v_list
      FROM regulation_zone z
     WHERE MBRContains(z.regulation_zone_shape, v_point)
       AND ST_Contains(z.regulation_zone_shape, v_point)
       AND (p_country IS NULL OR z.regulation_zone_country = UPPER(p_country))
       AND (p_state IS NULL OR z.regulation_zone_state = UPPER(p_state))
     LIMIT 1;
    RETURN COALESCE(v_list, JSON_ARRAY());
END //

-- ------------------------------------------------------------------------------------------------------------
-- fn_regulation_zone_overlaps_json: the other zones whose shape shares area with zone p_zone_id (they overlap, or
-- one contains the other), any country or state: [{"id","country","state","zone","name"}], [] when none, NULL when
-- the id is unknown. Neighbours that only share a border line do not count. Overlaps are allowed (border waters,
-- special areas); this only reports them. Caller: envmap service MySqlEnvmapStore.RegulationZoneOverlapsAsync
-- (RegulationZoneController.CreateZone / UpdateZone, the "overlaps" warning).
-- ------------------------------------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS fn_regulation_zone_overlaps_json //
CREATE FUNCTION fn_regulation_zone_overlaps_json(p_zone_id INT)
RETURNS JSON
READS SQL DATA
BEGIN
    DECLARE v_shape GEOMETRY DEFAULT NULL;
    DECLARE v_list JSON DEFAULT NULL;
    SELECT regulation_zone_shape INTO v_shape FROM regulation_zone WHERE regulation_zone_id = p_zone_id;
    IF v_shape IS NULL THEN
        RETURN NULL;
    END IF;
    SELECT JSON_ARRAYAGG(JSON_OBJECT('id', o.regulation_zone_id, 'country', o.regulation_zone_country,
                                     'state', o.regulation_zone_state, 'zone', o.regulation_zone_zone,
                                     'name', o.regulation_zone_name))
           OVER (ORDER BY o.regulation_zone_country, o.regulation_zone_state, o.regulation_zone_zone
                 ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
      INTO v_list
      FROM regulation_zone o
     WHERE o.regulation_zone_id <> p_zone_id
       AND MBRIntersects(o.regulation_zone_shape, v_shape)
       AND (ST_Overlaps(o.regulation_zone_shape, v_shape) OR ST_Contains(o.regulation_zone_shape, v_shape)
            OR ST_Within(o.regulation_zone_shape, v_shape))
     LIMIT 1;
    RETURN COALESCE(v_list, JSON_ARRAY());
END //

-- ------------------------------------------------------------------------------------------------------------
-- fn_map_zone_list_json: the administrative areas (map_zone) of a country / state, WITHOUT the shape, ordered by
-- country, state, level (country, state, region, county, municipality), region, county, municipality. Every filter
-- is optional (NULL = any): p_country, p_state, p_level ('country' / 'state' / 'region' / 'county' / 'municipality'),
-- p_county (exact name, e.g. the municipalities of one county), p_query (part of the name, region, county or
-- municipality). At most p_limit rows (NULL = 500, capped at 5000).
-- Returns [{"id","level","country","state","region","county","municipality","code","name",
-- "source","stamp","bbox":[west,south,east,north]}], [] when none.
-- Caller: envmap service MySqlEnvmapStore.ListMapZonesAsync (MapZoneController.ListZones).
-- ------------------------------------------------------------------------------------------------------------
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

-- ------------------------------------------------------------------------------------------------------------
-- fn_map_zone_geojson: one administrative area as a GeoJSON Feature {"type":"Feature","id","properties":{the items
-- of fn_map_zone_list_json},"geometry"}, coordinates rounded to 6 decimals; NULL when the id is unknown.
-- Caller: envmap service MySqlEnvmapStore.MapZoneAsync (MapZoneController.GetZone).
-- ------------------------------------------------------------------------------------------------------------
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

-- ------------------------------------------------------------------------------------------------------------
-- fn_map_zone_at_json: every administrative area whose shape contains the point (p_lon, p_lat), as the items of
-- fn_map_zone_list_json, ordered country, state, region, county, municipality (so a point in Bibb County, Alabama gives the
-- US, AL and Bibb rows that are stored). p_country / p_level (NULL = any) narrow it. NULL when the point is outside
-- lon -180..180 / lat -90..90; [] when no area contains it.
-- Caller: envmap service MySqlEnvmapStore.MapZonesAtAsync (MapZoneController.ZonesAt).
-- ------------------------------------------------------------------------------------------------------------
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
    -- The shapes stay out of the window sort (the LIMIT keeps the derived table from being merged): sorting rows
    -- that carry them fails with 1038 Out of sort memory inside large areas such as Nunavut.
    SELECT JSON_ARRAYAGG(JSON_OBJECT('id', z.map_zone_id, 'level', z.map_zone_level, 'country', z.map_zone_country,
                                     'state', z.map_zone_state, 'region', z.map_zone_region,
                                     'county', z.map_zone_county,
                                     'municipality', z.map_zone_municipality, 'code', z.map_zone_code,
                                     'name', z.map_zone_name, 'source', z.map_zone_source,
                                     'stamp', DATE_FORMAT(z.map_zone_stamp, '%Y-%m-%dT%H:%i:%sZ'),
                                     'bbox', z.bbox))
           OVER (ORDER BY z.map_zone_country, z.map_zone_state,
                          FIELD(z.map_zone_level, 'country', 'state', 'region', 'county', 'municipality'),
                          z.map_zone_region, z.map_zone_county, z.map_zone_municipality
                 ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
      INTO v_list
      FROM (SELECT z.map_zone_id, z.map_zone_level, z.map_zone_country, z.map_zone_state, z.map_zone_region,
                   z.map_zone_county, z.map_zone_municipality, z.map_zone_code, z.map_zone_name,
                   z.map_zone_source, z.map_zone_stamp, fn_regulation_zone_bbox(z.map_zone_shape) AS bbox
              FROM map_zone z
             WHERE MBRContains(z.map_zone_shape, v_point)
               AND ST_Contains(z.map_zone_shape, v_point)
               AND (p_country IS NULL OR z.map_zone_country = UPPER(p_country))
               AND (p_level IS NULL OR z.map_zone_level = LOWER(p_level))
             LIMIT 1000) z
     LIMIT 1;
    RETURN COALESCE(v_list, JSON_ARRAY());
END //

DELIMITER ;
