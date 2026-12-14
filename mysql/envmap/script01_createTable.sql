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

-- ============================================================================================================
-- NHDPlus / WBD modelling layers (2026-12-14). envmap-only (not in MSSQL): the USGS National Hydrography Dataset Plus
--   network the hydrological models walk (upstream / downstream, drainage area, travel time) and the Watershed
--   Boundary Dataset HUC polygons. Loaded from the USGS files (NHDPlus V2 per VPU, or NHDPlus HR per HU4); no service
--   writes them yet.
--   Source fields keep their NHDPlus meaning; names are the full NHDPlus names in snake case (the shapefile / DBF cuts
--   them to 10 characters: TerminalPa -> terminal_path_id, ArbolateSu -> arbolate_sum).
--   comid: NHDPlus V2 COMID (INT) or NHDPlus HR NHDPlusID (a 14-digit integer, kept exact): BIGINT holds both, and the
--   two ranges do not meet (V2 < 2^31, HR > 10^13). nhd_release says which: 'V2' or 'HR'. vpu_id: the V2 VPU ('04',
--   '10U') or the HR HU4 ('0420') the row was loaded from, so one unit can be reloaded on its own.
--   Shapes: the files are NAD83 (EPSG 4269) with Z / M values. They are stored 2-D, SRID 4326 (NAD83 and WGS 84 differ
--   by about 1 m, below the data's own accuracy), x = longitude on load ('axis-order=long-lat', see Lake_Shape).
--   lake_id (nhd_flowline): the FishFind water body (MSSQL Lake GUID) the reach belongs to, NULL until linked.
-- ============================================================================================================

-- ------------------------------------------------------------------------------------------------------------
-- nhd_flowline: NHDFlowline.shp, the river and stream network, one row per reach (COMID).
--   reach_code: the 14-digit NHD reach code (its first 8 digits are the HUC8). ftype / fcode: NHD feature type
--   (460 StreamRiver, 558 ArtificialPath, 336 CanalDitch, 566 Coastline, 420 Underground conduit, 428 Pipeline) and
--   code (46006 perennial, 46003 intermittent, ...). flow_dir: 1 = with digitized (network), 0 = uninitialized.
--   wb_area_comid: the COMID of the NHDWaterbody / NHDArea the reach runs through (artificial paths), else NULL.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE nhd_flowline
(
    comid             BIGINT        NOT NULL,
    nhd_release       CHAR(2)       NOT NULL,
    vpu_id            VARCHAR(8)    NOT NULL,
    fdate             DATE          NULL,
    resolution        VARCHAR(16)   NULL,
    gnis_id           VARCHAR(10)   NULL,
    gnis_name         VARCHAR(120)  NULL,
    length_km         DOUBLE        NULL,
    reach_code        CHAR(14)      NULL,
    flow_dir          TINYINT       NULL,
    wb_area_comid     BIGINT        NULL,
    ftype             SMALLINT      NULL,
    fcode             INT           NULL,
    enabled           TINYINT       NULL,
    lake_id           CHAR(36)      NULL,
    nhd_flowline_shape GEOMETRY     NOT NULL SRID 4326,
    nhd_flowline_stamp DATETIME(6)  NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_nhd_flowline PRIMARY KEY (comid),
    KEY IX_nhd_flowline_vpu (nhd_release, vpu_id),
    KEY IX_nhd_flowline_reach (reach_code),
    KEY IX_nhd_flowline_gnis (gnis_id),
    KEY IX_nhd_flowline_wb (wb_area_comid),
    KEY IX_nhd_flowline_lake (lake_id),
    SPATIAL INDEX SIDX_nhd_flowline (nhd_flowline_shape),
    CONSTRAINT CK_nhd_flowline_release CHECK (nhd_release IN ('V2', 'HR'))
) TABLESPACE = envmap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- nhd_catchment: Catchment.shp, the local drainage area of one flowline. feature_id = the flowline's comid
--   (catchments of sinks and coastline have no flowline; their feature_id is still unique). grid_code: the
--   catchment raster value, unique only inside one VPU. source_fc: 'NHDFlowline' / 'NHDPlusSink' / ...
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE nhd_catchment
(
    feature_id        BIGINT        NOT NULL,
    nhd_release       CHAR(2)       NOT NULL,
    vpu_id            VARCHAR(8)    NOT NULL,
    grid_code         INT           NULL,
    source_fc         VARCHAR(20)   NULL,
    area_sq_km        DOUBLE        NULL,
    nhd_catchment_shape GEOMETRY    NOT NULL SRID 4326,
    nhd_catchment_stamp DATETIME(6) NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_nhd_catchment PRIMARY KEY (feature_id),
    KEY IX_nhd_catchment_vpu (nhd_release, vpu_id, grid_code),
    SPATIAL INDEX SIDX_nhd_catchment (nhd_catchment_shape),
    CONSTRAINT CK_nhd_catchment_release CHECK (nhd_release IN ('V2', 'HR')),
    CONSTRAINT CK_nhd_catchment_area CHECK (area_sq_km IS NULL OR area_sq_km >= 0)
) TABLESPACE = envmap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- nhd_plusflow: PlusFlow, the connectivity table: one row per from -> to link between flowlines. from_comid = 0 marks
--   a headwater (nothing flows in), to_comid = 0 a terminal reach (network end: ocean, sink, border). Both directions
--   are indexed: downstream walks read by from_comid (PK), upstream walks by to_comid.
--   direction: 709 = normal flow, 712 = network start, 713 = network end, 714 = coastal connection.
--   gap_dist_km: length of a gap the link bridges (0 = touching). has_geo: 1 = both ends have geometry.
--   tot_da_sq_km / div_da_sq_km: drainage area at the to-node (total / divergence-routed).
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE nhd_plusflow
(
    from_comid        BIGINT        NOT NULL,
    to_comid          BIGINT        NOT NULL,
    nhd_release       CHAR(2)       NOT NULL,
    vpu_id            VARCHAR(8)    NOT NULL,
    from_hydro_seq    DOUBLE        NULL,
    from_level_path_id DOUBLE       NULL,
    to_hydro_seq      DOUBLE        NULL,
    to_level_path_id  DOUBLE        NULL,
    node_number       BIGINT        NULL,
    delta_level       SMALLINT      NULL,
    direction         SMALLINT      NULL,
    gap_dist_km       DOUBLE        NULL,
    has_geo           TINYINT       NULL,
    tot_da_sq_km      DOUBLE        NULL,
    div_da_sq_km      DOUBLE        NULL,
    nhd_plusflow_stamp DATETIME(6)  NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_nhd_plusflow PRIMARY KEY (from_comid, to_comid),
    KEY IX_nhd_plusflow_to (to_comid, from_comid),
    KEY IX_nhd_plusflow_vpu (nhd_release, vpu_id),
    CONSTRAINT CK_nhd_plusflow_release CHECK (nhd_release IN ('V2', 'HR')),
    CONSTRAINT CK_nhd_plusflow_ends CHECK (from_comid <> 0 OR to_comid <> 0)
) TABLESPACE = envmap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- nhd_flowline_vaa: PlusFlowlineVAA (+ the elevation / slope fields of elevslope.dbf), the value-added attributes used
--   for network navigation, one row per flowline (comid = nhd_flowline.comid).
--   Navigation: hydro_seq orders the network (downstream reaches have smaller values; walk down via dn_hydro_seq, up
--   via up_hydro_seq); level_path_id = the main stem the reach is on (its hydro_seq at the outlet);
--   terminal_path_id = the network outlet; dn_minor_hydro_seq = the minor downstream branch at a divergence.
--   stream_order / stream_calc: Strahler order (stream_calc ignores minor divergences); stream_level: 1 = a path that
--   ends at the ocean, larger = further from it. divergence: 0 none, 1 main path, 2 minor path. start_flag /
--   terminal_flag: 1 = headwater / network end. from_meas / to_meas: reach-code measure (0..100) of the ends.
--   path_length_km: distance to the terminal outlet; arbolate_sum_km: total upstream stream length.
--   area_sq_km: local catchment; tot_da_sq_km / div_da_sq_km: total / divergence-routed drainage area.
--   Elevations are centimetres as in NHDPlus (max/min, raw and smoothed); slope is m/m (-9998 = no value in NHDPlus,
--   stored NULL). tidal: 1 = tidal reach. path_time_ma: travel time to the outlet in days (mean annual flow).
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE nhd_flowline_vaa
(
    comid               BIGINT        NOT NULL,
    nhd_release         CHAR(2)       NOT NULL,
    vpu_id              VARCHAR(8)    NOT NULL,
    stream_level        SMALLINT      NULL,
    stream_order        SMALLINT      NULL,
    stream_calc         SMALLINT      NULL,
    from_node           BIGINT        NULL,
    to_node             BIGINT        NULL,
    hydro_seq           DOUBLE        NULL,
    level_path_id       DOUBLE        NULL,
    path_length_km      DOUBLE        NULL,
    terminal_path_id    DOUBLE        NULL,
    arbolate_sum_km     DOUBLE        NULL,
    divergence          TINYINT       NULL,
    start_flag          TINYINT       NULL,
    terminal_flag       TINYINT       NULL,
    dn_level            SMALLINT      NULL,
    thinner_code        SMALLINT      NULL,
    up_level_path_id    DOUBLE        NULL,
    up_hydro_seq        DOUBLE        NULL,
    dn_level_path_id    DOUBLE        NULL,
    dn_minor_hydro_seq  DOUBLE        NULL,
    dn_drain_count      SMALLINT      NULL,
    dn_hydro_seq        DOUBLE        NULL,
    from_meas           DOUBLE        NULL,
    to_meas             DOUBLE        NULL,
    reach_code          CHAR(14)      NULL,
    length_km           DOUBLE        NULL,
    fcode               INT           NULL,
    rtn_div             TINYINT       NULL,
    out_div             TINYINT       NULL,
    div_effect          TINYINT       NULL,
    vpu_in              TINYINT       NULL,
    vpu_out             TINYINT       NULL,
    area_sq_km          DOUBLE        NULL,
    tot_da_sq_km        DOUBLE        NULL,
    div_da_sq_km        DOUBLE        NULL,
    tidal               TINYINT       NULL,
    tot_ma              DOUBLE        NULL,
    wb_area_type        VARCHAR(20)   NULL,
    path_time_ma        DOUBLE        NULL,
    hw_node_sq_km       DOUBLE        NULL,
    max_elev_raw_cm     DOUBLE        NULL,
    min_elev_raw_cm     DOUBLE        NULL,
    max_elev_smo_cm     DOUBLE        NULL,
    min_elev_smo_cm     DOUBLE        NULL,
    slope               DOUBLE        NULL,
    slope_len_km        DOUBLE        NULL,
    elev_fixed          TINYINT       NULL,
    hw_type             TINYINT       NULL,
    nhd_flowline_vaa_stamp DATETIME(6) NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_nhd_flowline_vaa PRIMARY KEY (comid),
    KEY IX_nhd_flowline_vaa_vpu (nhd_release, vpu_id),
    KEY IX_nhd_flowline_vaa_hydro_seq (hydro_seq),
    KEY IX_nhd_flowline_vaa_dn (dn_hydro_seq),
    KEY IX_nhd_flowline_vaa_up (up_hydro_seq),
    KEY IX_nhd_flowline_vaa_level_path (level_path_id, hydro_seq),
    KEY IX_nhd_flowline_vaa_terminal (terminal_path_id),
    KEY IX_nhd_flowline_vaa_nodes (from_node, to_node),
    CONSTRAINT CK_nhd_flowline_vaa_release CHECK (nhd_release IN ('V2', 'HR')),
    CONSTRAINT CK_nhd_flowline_vaa_div CHECK (divergence IS NULL OR divergence IN (0, 1, 2))
) TABLESPACE = envmap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- wbd_huc: Watershed Boundary Dataset, one row per hydrologic unit of every level (WBDHU2 .. WBDHU16 layers).
--   huc: the hydrologic unit code, 2 to 16 digits; its length IS the level (huc_level, generated: 2 region, 4 subregion,
--   6 basin, 8 subbasin, 10 watershed, 12 subwatershed, 14 / 16 where published). A unit's parent is the prefix two
--   digits shorter, so a parent / child lookup is a prefix range on the PK.
--   to_huc: the HUC12 this HUC12 drains to (WBD tohuc, 'OCEAN' / 'CANADA' / 'MEXICO' / 'CLOSED BASIN' at network ends).
--   states: WBD state list ('MN,WI', 'CN' for Canada). hu_type: S standard, C closed basin, F frontal, M multiple outlet,
--   W water, I island, U unclassified. hu_mod: modification codes ('NM' none, 'GC' ground-water contribution, ...).
--   area_sq_km / non_contrib_area_sq_km: unit area and its non-contributing part (WBD fields).
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE wbd_huc
(
    huc                    VARCHAR(16)   NOT NULL,
    huc_level              TINYINT       GENERATED ALWAYS AS (CHAR_LENGTH(huc)) STORED NOT NULL,
    wbd_huc_name           VARCHAR(120)  NULL,
    states                 VARCHAR(50)   NULL,
    area_sq_km             DOUBLE        NULL,
    non_contrib_area_sq_km DOUBLE        NULL,
    to_huc                 VARCHAR(16)   NULL,
    hu_type                CHAR(1)       NULL,
    hu_mod                 VARCHAR(30)   NULL,
    load_date              DATE          NULL,
    wbd_huc_source         VARCHAR(255)  NULL,
    wbd_huc_shape          GEOMETRY      NOT NULL SRID 4326,
    wbd_huc_stamp          DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_wbd_huc PRIMARY KEY (huc),
    KEY IX_wbd_huc_level (huc_level, huc),
    KEY IX_wbd_huc_to (to_huc),
    SPATIAL INDEX SIDX_wbd_huc (wbd_huc_shape),
    CONSTRAINT CK_wbd_huc_code CHECK (REGEXP_LIKE(huc, '^([0-9]{2}){1,8}$'))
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
