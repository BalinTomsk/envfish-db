-- envmap/script01_createTable.sql: tables of the map database.
-- Ported from envfish-db/mssql/script01_createTable.sql (Lake_Shape, lake_dam, lake_waterfall, lake_map) 2026-12-02.
-- Every table is in the general tablespace `envmap` (see script0.sql).

-- ------------------------------------------------------------------------------------------------------------
-- Lake_Shape: shapes of a water body. MSSQL geography (SRID 4326) -> GEOMETRY SRID 4326, which MySQL treats as
--   geographic (WGS 84, distances in metres). MySQL's axis order for SRID 4326 is latitude-longitude: load WKB
--   with ST_GeomFromWKB(wkb, 4326, 'axis-order=long-lat') (SQL Server writes x = longitude), and read back with
--   ST_AsGeoJSON / ST_Longitude / ST_Latitude, which know the order.
--   Lake_Shape_type: NULL legacy line, 1 river centre line, 2 water-body outline.
--   A SPATIAL index needs a NOT NULL column with an SRID attribute; it serves bounding-box lookups
--   (MBRIntersects / ST_Intersects) for map tiles, like MSSQL SIDX_Lake_Shape.
--   PK as MSSQL (lake_id, Lake_Shape_id); Lake_Shape_id keeps the MSSQL identity value. The MSSQL index
--   IDX_Lake_Shape (lake_id) is not repeated: the PK already starts with lake_id.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE Lake_Shape
(
    lake_id             CHAR(36)     NOT NULL,
    Lake_Shape_id       INT          NOT NULL AUTO_INCREMENT,
    Lake_Shape_shape    GEOMETRY     NOT NULL SRID 4326,
    Lake_Shape_type     INT          NULL,
    Lake_Shape_stamp    DATETIME(6)  NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_Lake_Shape PRIMARY KEY (lake_id, Lake_Shape_id),
    UNIQUE KEY UK_Lake_Shape_id (Lake_Shape_id),
    SPATIAL INDEX SIDX_Lake_Shape (Lake_Shape_shape)
) TABLESPACE = envmap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- Lake_Shape_index: envmap-only (not in MSSQL). A derived CACHE of Lake_Shape, one small row per shape, so the
--   map-tile read (fn_shapes_bbox_geojson) can find and rank the shapes of a box without reading every shape.
--   Measured 2026-12-02 on the droplet: a 5-degree box touches 12,940 shapes (64 MB); MBRIntersects on Lake_Shape had
--   to read them all, 6.4 s, plus 3 s of length; the tile took 20.8 s.
--   len_m: fn_shape_length_m (geodesic line length / outer perimeter, metres) - the "longest first" order and the
--          "shorter than 2 pixels" cut. env: the shape's lon/lat rectangle (ST_Envelope of the shape with SRID 0,
--          x = longitude), SRID 0 so the box test is planar and cheap.
--   Only the triggers on Lake_Shape (TR_Lake_Shape_index_*, script02_Proc.sql) write it; sp_lake_shape_index_fill
--   rebuilds it (after a bulk load, or if it is ever found out of step). Same rule as the MSSQL isFish cache.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE Lake_Shape_index
(
    lake_id             CHAR(36)     NOT NULL,
    Lake_Shape_id       INT          NOT NULL,
    Lake_Shape_type     INT          NULL,
    len_m               DOUBLE       NOT NULL,
    env                 GEOMETRY     NOT NULL SRID 0,
    CONSTRAINT PK_Lake_Shape_index PRIMARY KEY (lake_id, Lake_Shape_id),
    SPATIAL INDEX SIDX_Lake_Shape_index (env)
) TABLESPACE = envmap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- lake_waterfall: waterfalls (CGNDB / CHN / CABD). lake_waterfall_id is the MSSQL GUID (deterministic per source
--   key, the same on every node). lake_id NULL = not linked to a water body yet.
--   link_method: chn_network, chn_polygon, name_near, manual - required whenever lake_id is set.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE lake_waterfall
(
    lake_waterfall_id    CHAR(36)      NOT NULL,
    lake_id              CHAR(36)      NULL,
    lake_waterfall_name  VARCHAR(128)  NULL,
    lake_waterfall_type  VARCHAR(64)   NULL,
    CGNDB                VARCHAR(10)   NULL,
    chn_feature_id       CHAR(36)      NULL,
    cabd_id              VARCHAR(64)   NULL,
    lat                  DOUBLE        NOT NULL,
    lon                  DOUBLE        NOT NULL,
    province             CHAR(2)       NULL,
    link_method          VARCHAR(16)   NULL,
    link_distance_m      INT           NULL,
    bar_deg              SMALLINT      NULL,                -- map symbol rotation, see lake_dam
    lake_waterfall_stamp DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_lake_waterfall PRIMARY KEY (lake_waterfall_id),
    INDEX IX_lake_waterfall_lake (lake_id),
    INDEX IX_lake_waterfall_lat_lon (lat, lon),                -- map box lookups (fn_barriers_bbox_geojson)
    UNIQUE KEY UK_lake_waterfall_CGNDB (CGNDB),
    UNIQUE KEY UK_lake_waterfall_chn (chn_feature_id),
    UNIQUE KEY UK_lake_waterfall_cabd (cabd_id),
    CONSTRAINT CK_lake_waterfall_lat    CHECK (lat BETWEEN -90 AND 90),
    CONSTRAINT CK_lake_waterfall_lon    CHECK (lon BETWEEN -180 AND 180),
    CONSTRAINT CK_lake_waterfall_bar    CHECK (bar_deg BETWEEN 0 AND 179),
    CONSTRAINT CK_lake_waterfall_link   CHECK (link_method IN ('chn_network', 'chn_polygon', 'name_near', 'manual')),
    CONSTRAINT CK_lake_waterfall_linked CHECK (lake_id IS NULL OR link_method IS NOT NULL)
) TABLESPACE = envmap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- lake_dam: dams, same shape and rules as lake_waterfall.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE lake_dam
(
    lake_dam_id          CHAR(36)      NOT NULL,
    lake_id              CHAR(36)      NULL,
    lake_dam_name        VARCHAR(128)  NULL,
    lake_dam_type        VARCHAR(64)   NULL,
    CGNDB                VARCHAR(10)   NULL,
    chn_feature_id       CHAR(36)      NULL,
    cabd_id              VARCHAR(64)   NULL,
    lat                  DOUBLE        NOT NULL,
    lon                  DOUBLE        NOT NULL,
    province             CHAR(2)       NULL,
    link_method          VARCHAR(16)   NULL,
    link_distance_m      INT           NULL,
    -- Map symbol rotation in degrees (0..179, CSS clockwise): across a river, along a lake shore. Copied from MSSQL
    -- dbo.fn_lake_barrier_map.bar_deg by the export: it needs the nearest shape clipped to 1 km and the closest
    -- point on it (ShortestLineTo / STBoundary), which MySQL lacks. NULL = no shape within 1 km (small plain mark).
    bar_deg              SMALLINT      NULL,
    lake_dam_stamp       DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_lake_dam PRIMARY KEY (lake_dam_id),
    INDEX IX_lake_dam_lake (lake_id),
    INDEX IX_lake_dam_lat_lon (lat, lon),                      -- map box lookups (fn_barriers_bbox_geojson)
    UNIQUE KEY UK_lake_dam_CGNDB (CGNDB),
    UNIQUE KEY UK_lake_dam_chn (chn_feature_id),
    UNIQUE KEY UK_lake_dam_cabd (cabd_id),
    CONSTRAINT CK_lake_dam_lat    CHECK (lat BETWEEN -90 AND 90),
    CONSTRAINT CK_lake_dam_lon    CHECK (lon BETWEEN -180 AND 180),
    CONSTRAINT CK_lake_dam_bar    CHECK (bar_deg BETWEEN 0 AND 179),
    CONSTRAINT CK_lake_dam_link   CHECK (link_method IN ('chn_network', 'chn_polygon', 'name_near', 'manual')),
    CONSTRAINT CK_lake_dam_linked CHECK (lake_id IS NULL OR link_method IS NOT NULL)
) TABLESPACE = envmap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- lake_map: maps / documents of a water body (the Editor "Maps" tab), one uploaded file per row, or an external
--   link (lake_map_type = 0, url in lake_map_link). Many per water body; unique per (owner, hash).
--   lake_map_type: format 0 link, 1 jpg, 2 png, 8 pdf, 9 word, 10 xls, 20 kml, ...
--   lake_map_kind: editor category 4 link, 1 map, 2 document, 8 image.
--   lake_map_id keeps the MSSQL identity value.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE lake_map
(
    lake_map_id        INT            NOT NULL AUTO_INCREMENT,
    lake_map_ownerid   CHAR(36)       NULL,
    lake_map_pic       LONGBLOB       NOT NULL,
    lake_map_source    VARCHAR(255)   NOT NULL,
    lake_map_author    VARCHAR(255)   NOT NULL,
    lake_map_link      VARCHAR(256)   NOT NULL,
    lake_map_label     VARCHAR(256)   NULL,
    lake_map_location  VARCHAR(256)   NULL,
    lake_map_lat       DOUBLE         NULL,
    lake_map_lon       DOUBLE         NULL,
    lake_map_type      INT            NULL,
    lake_map_kind      INT            NULL,
    lake_map_tag       VARCHAR(256)   NULL,
    lake_map_hash      VARBINARY(256) NOT NULL,
    lake_map_stamp     DATETIME(6)    NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_lake_map PRIMARY KEY (lake_map_id),
    UNIQUE KEY UK_lake_map (lake_map_ownerid, lake_map_hash)
) TABLESPACE = envmap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- lake_doc: documents of a water body (PDF, Word, OpenDocument, RTF and plain-text formats), one uploaded file per
--   row. envmap-only (not in MSSQL), added 2026-12-07; the envmap service is its only writer
--   (sp_lake_doc_insert / sp_lake_doc_delete). Many per water body; unique per (lake_id, hash), hash = SHA1(bytes).
--   lake_doc_name: the original file name; its extension gives the format and the MIME type (service rule,
--   efcs-backend/service/envmap Maps/DocumentFileTypes.cs). lake_doc_size: LENGTH(lake_doc_file), kept so the list
--   does not read the bytes. The unique key starts with lake_id, so it also serves the per-water-body list.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE lake_doc
(
    lake_doc_id        INT            NOT NULL AUTO_INCREMENT,
    lake_id            CHAR(36)       NOT NULL,
    lake_doc_file      LONGBLOB       NOT NULL,
    lake_doc_size      BIGINT         NOT NULL,
    lake_doc_name      VARCHAR(255)   NOT NULL,
    lake_doc_title     VARCHAR(255)   NULL,
    lake_doc_source    VARCHAR(255)   NULL,
    lake_doc_author    VARCHAR(255)   NULL,
    lake_doc_hash      BINARY(20)     NOT NULL,
    lake_doc_stamp     DATETIME(6)    NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_lake_doc PRIMARY KEY (lake_doc_id),
    UNIQUE KEY UK_lake_doc (lake_id, lake_doc_hash),
    CONSTRAINT CK_lake_doc_size CHECK (lake_doc_size > 0)
) TABLESPACE = envmap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- regulation_zone: the boundary polygon of one fishing-regulation zone (an Ontario FMZ, a BC management unit, a New
--   York DEC region, ...). envmap-only (not in MSSQL), added 2026-12-09; the envmap service is its only writer
--   (sp_regulation_zone_insert / _update / _delete), admin callers only (docapi checks the role).
--   regulation_zone_zone is the zone number stored in MSSQL dbo.Tributaries.zone and dbo.regulations.zone_id, so a
--   zone of a source / mouth point is found by ST_Contains on this shape (the add-zone skill does it). One row per
--   (country, state, zone): sub-zones that share a number (Quebec) are one MULTIPOLYGON.
--   Shapes MAY overlap (border waters: an Ontario FMZ and a New York DEC region on Lake Ontario; a special area on a
--   regular zone). Nothing refuses an overlap: fn_regulation_zone_at_json returns every zone at a point (filter by the
--   point's country / state), fn_regulation_zone_overlaps_json reports them.
--   country: 'CA' / 'US'; state: the province / state code ('ON', 'AL'), upper case as dbo.Tributaries.state.
--   regulation_zone_shape: POLYGON or MULTIPOLYGON, SRID 4326 (axis order: see Lake_Shape), written from GeoJSON
--   (ST_GeomFromGeoJSON, x = longitude) and read back with ST_AsGeoJSON. The SPATIAL index serves point lookups.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE regulation_zone
(
    regulation_zone_id       INT           NOT NULL AUTO_INCREMENT,
    regulation_zone_country  CHAR(2)       NOT NULL,
    regulation_zone_state    VARCHAR(3)    NOT NULL,
    regulation_zone_zone     INT           NOT NULL,
    regulation_zone_name     VARCHAR(255)  NULL,
    regulation_zone_source   VARCHAR(255)  NULL,
    regulation_zone_shape    GEOMETRY      NOT NULL SRID 4326,
    regulation_zone_stamp    DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_regulation_zone PRIMARY KEY (regulation_zone_id),
    UNIQUE KEY UK_regulation_zone (regulation_zone_country, regulation_zone_state, regulation_zone_zone),
    SPATIAL INDEX SIDX_regulation_zone (regulation_zone_shape),
    CONSTRAINT CK_regulation_zone_zone CHECK (regulation_zone_zone BETWEEN 1 AND 9999)
) TABLESPACE = envmap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- map_zone: the boundary polygon of one administrative area that fishing regulations name: a country, a state /
--   province, a region (an area of a state / province above its counties: a Quebec administrative region, a
--   tourism / management region), a county (US county, Canadian county / district / regional municipality) or a
--   municipality (city, town, township). The region level was added 2026-12-09 (second change). envmap-only (not in MSSQL), added 2026-12-09; the envmap service is its only writer
--   (sp_map_zone_insert / _update / _delete), admin callers only (docapi checks the role).
--   map_zone_level says which of the name columns are set (CK_map_zone_level):
--     'country'      : country only
--     'state'        : country, state
--     'region'       : country, state, region
--     'county'       : country, state, county
--     'municipality' : country, state, municipality; county optional (the county the municipality is in)
--   country: 'CA' / 'US'; state: the province / state code ('ON', 'AL'), upper case as dbo.Tributaries.state.
--   county / municipality: the name as MSSQL stores it ("Bibb", "Muskoka"); compared case- and accent-insensitive.
--   map_zone_code: the official code when there is one (US FIPS "01007", StatCan CDUID / CSDUID), else NULL.
--   map_zone_key (generated) makes one row per (level, country, state, region, county, municipality); NULL parts are ''.
--   map_zone_shape: POLYGON or MULTIPOLYGON, SRID 4326, written from GeoJSON (x = longitude) and read back with
--   ST_AsGeoJSON, as regulation_zone (fn_regulation_zone_shape / _bbox serve both tables). Areas of different
--   levels nest, and areas may overlap: fn_map_zone_at_json returns every area at a point.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE map_zone
(
    map_zone_id            INT           NOT NULL AUTO_INCREMENT,
    map_zone_level         VARCHAR(12)   NOT NULL,
    map_zone_country       CHAR(2)       NOT NULL,
    map_zone_state         VARCHAR(3)    NULL,
    map_zone_region        VARCHAR(100)  NULL,
    map_zone_county        VARCHAR(100)  NULL,
    map_zone_municipality  VARCHAR(150)  NULL,
    map_zone_code          VARCHAR(20)   NULL,
    map_zone_name          VARCHAR(255)  NULL,
    map_zone_source        VARCHAR(255)  NULL,
    map_zone_shape         GEOMETRY      NOT NULL SRID 4326,
    map_zone_stamp         DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    map_zone_key           VARCHAR(400)  GENERATED ALWAYS AS (CONCAT_WS('|', map_zone_level, map_zone_country,
                               COALESCE(map_zone_state, ''), COALESCE(map_zone_region, ''), COALESCE(map_zone_county, ''),
                               COALESCE(map_zone_municipality, ''))) STORED NOT NULL,
    CONSTRAINT PK_map_zone PRIMARY KEY (map_zone_id),
    UNIQUE KEY UK_map_zone (map_zone_key),
    KEY IX_map_zone_place (map_zone_country, map_zone_state, map_zone_level),
    SPATIAL INDEX SIDX_map_zone (map_zone_shape),
    CONSTRAINT CK_map_zone_level CHECK (
           (map_zone_level = 'country' AND map_zone_state IS NULL AND map_zone_region IS NULL
                AND map_zone_county IS NULL AND map_zone_municipality IS NULL)
        OR (map_zone_level = 'state' AND map_zone_state IS NOT NULL AND map_zone_region IS NULL
                AND map_zone_county IS NULL AND map_zone_municipality IS NULL)
        OR (map_zone_level = 'region' AND map_zone_state IS NOT NULL AND map_zone_region IS NOT NULL
                AND map_zone_county IS NULL AND map_zone_municipality IS NULL)
        OR (map_zone_level = 'county' AND map_zone_state IS NOT NULL AND map_zone_region IS NULL
                AND map_zone_county IS NOT NULL AND map_zone_municipality IS NULL)
        OR (map_zone_level = 'municipality' AND map_zone_state IS NOT NULL AND map_zone_region IS NULL
                AND map_zone_municipality IS NOT NULL))
) TABLESPACE = envmap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- park: the boundary of one park or protected area in the US or Canada (2026-12-14, envmap-only, loaded from the
--   source files; no service writes it yet). Sources: US PAD-US (USGS Protected Areas Database, which carries the
--   national / state / local parks) or NPS boundaries; Canada CPCAD (Canadian Protected and Conserved Areas Database,
--   federal + provincial + territorial) or Parks Canada boundaries.
--   park_source + park_source_id: where the row came from ('PADUS' + its feature id, 'CPCAD' + ZONE_ID, 'NPS' + UNIT_CODE,
--   'PC' + its id), unique, so a reload replaces a park instead of adding a copy. Another source of the same park is
--   another row.
--   park_country 'US' / 'CA'; park_state: the state / province code ('ON', 'MT') of the park, NULL when it spans several
--   (park_states then lists them, 'ID,MT,WY').
--   park_type: the designation as the source names it ('National Park', 'State Park', 'Provincial Park', 'Wilderness
--   Area', 'National Wildlife Refuge', ...). park_level: who owns / runs it: federal, state (= province / territory),
--   local, tribal (US tribal, CA Indigenous), private, other. park_manager: the managing agency ('NPS', 'Parks Canada',
--   'Ontario Parks').
--   park_iucn: IUCN category Ia, Ib, II, III, IV, V, VI, or NULL (not reported / not applicable).
--   park_year: the year it was established, if known. park_area_sq_km: area from the source (not recomputed).
--   park_shape: POLYGON or MULTIPOLYGON, SRID 4326, x = longitude on load (see Lake_Shape); NAD83 sources stored as is.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE park
(
    park_id            INT           NOT NULL AUTO_INCREMENT,
    park_country       CHAR(2)       NOT NULL,
    park_state         VARCHAR(3)    NULL,
    park_states        VARCHAR(50)   NULL,
    park_name          VARCHAR(255)  NOT NULL,
    park_type          VARCHAR(100)  NULL,
    park_level         VARCHAR(8)    NULL,
    park_manager       VARCHAR(255)  NULL,
    park_iucn          VARCHAR(3)    NULL,
    park_year          SMALLINT      NULL,
    park_area_sq_km    DOUBLE        NULL,
    park_url           VARCHAR(512)  NULL,
    park_source        VARCHAR(10)   NOT NULL,
    park_source_id     VARCHAR(64)   NOT NULL,
    park_shape         GEOMETRY      NOT NULL SRID 4326,
    park_stamp         DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_park PRIMARY KEY (park_id),
    UNIQUE KEY UK_park_source (park_source, park_source_id),
    KEY IX_park_place (park_country, park_state, park_level),
    KEY IX_park_name (park_name),
    SPATIAL INDEX SIDX_park (park_shape),
    CONSTRAINT CK_park_country CHECK (park_country IN ('US', 'CA')),
    CONSTRAINT CK_park_level CHECK (park_level IS NULL
        OR park_level IN ('federal', 'state', 'local', 'tribal', 'private', 'other')),
    CONSTRAINT CK_park_iucn CHECK (park_iucn IS NULL OR park_iucn IN ('Ia', 'Ib', 'II', 'III', 'IV', 'V', 'VI')),
    CONSTRAINT CK_park_area CHECK (park_area_sq_km IS NULL OR park_area_sq_km >= 0)
) TABLESPACE = envmap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- lake_depth: depth contours of lakes (US and Canada), one row per contour line or depth polygon. envmap-only (not in
--   MSSQL), added 2026-12-21. Loader: load/lake_depth_load.py (first source: Minnesota DNR, MN).
--   lake_id: the FishFind water body (dbo.lake.Lake_id), NULL until matched (envmap has no lake table). LIOBATH (no lake
--   name or number) is matched by place, load/lake_depth_link.py; NULL there = no outline, or more than one water body
--   shows the contour (a bay inside a Great Lake).
--   depth_lake_ref: the source's own lake id ('MN' DNR DOW number '48000200'), so a contour is matched to a water body
--   by its state id and a reload keeps the match. depth_lake_name: the source's lake name.
--   depth_m: depth in metres, positive downwards (source feet x 0.3048, rounded to 1 cm). 0 = the shoreline.
--   depth_kind: 'line' (a contour line, depth_shape LINESTRING / MULTILINESTRING) or 'area' (the water between two
--   contours, POLYGON / MULTIPOLYGON; depth_to_m then holds the deeper bound and depth_m the shallower one; NULL when the
--   area is open-ended: all water at least depth_m deep, as in the BC slices).
--   depth_country 'US' / 'CA'; depth_state the state / province code. depth_source + depth_source_id: where the row came
--   from ('MNDNR' + a hash of lake number, depth and shape; 'LIOBATH' + the OGF_ID of Ontario LIO), unique, so a reload replaces a contour instead of adding
--   a copy. depth_year: survey / map year when the source says. depth_shape: SRID 4326, x = longitude on load.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE lake_depth
(
    lake_depth_id      INT           NOT NULL AUTO_INCREMENT,
    lake_id            CHAR(36)      NULL,
    depth_lake_ref     VARCHAR(40)   NULL,
    depth_lake_name    VARCHAR(255)  NULL,
    depth_country      CHAR(2)       NOT NULL,
    depth_state        VARCHAR(3)    NULL,
    depth_kind         VARCHAR(4)    NOT NULL,
    depth_m            DECIMAL(7,2)  NOT NULL,
    depth_to_m         DECIMAL(7,2)  NULL,
    depth_year         SMALLINT      NULL,
    depth_source       VARCHAR(10)   NOT NULL,
    depth_source_id    VARCHAR(64)   NOT NULL,
    depth_shape        GEOMETRY      NOT NULL SRID 4326,
    depth_stamp        DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_lake_depth PRIMARY KEY (lake_depth_id),
    UNIQUE KEY UK_lake_depth_source (depth_source, depth_source_id),
    KEY IX_lake_depth_lake (lake_id, depth_m),
    KEY IX_lake_depth_ref (depth_source, depth_lake_ref),
    SPATIAL INDEX SIDX_lake_depth (depth_shape),
    CONSTRAINT CK_lake_depth_country CHECK (depth_country IN ('US', 'CA')),
    CONSTRAINT CK_lake_depth_kind CHECK (depth_kind IN ('line', 'area')),
    CONSTRAINT CK_lake_depth_m CHECK (depth_m >= 0 AND (depth_to_m IS NULL OR depth_to_m >= depth_m))
) TABLESPACE = envmap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;
