-- geomap/script01_createTable.sql: tables of the MySQL `geomap` database (see script0.sql).
-- Every table names the general tablespace `geomap` (tablespace_local.sql).

-- ============================================================================================================
-- NHDPlus / WBD modelling layers (2026-12-14, moved from envmap the same day). geomap only (not in MSSQL): the USGS National Hydrography Dataset Plus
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
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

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
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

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
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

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
    wb_area_type        VARCHAR(40)   NULL,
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
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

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
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ============================================================================================================
-- Canadian Hydrospatial Network (CHN / RHC, Natural Resources Canada, 2026-12-14). geomap only: NRCan's
--   high-resolution network built from the HRDEM, published per work unit (01DM000: WSC sub-sub-drainage area + 3
--   digits). It replaces the National Hydro Network; in Dec 2026 only 61 units of region 01 (NB / NS / PE) are out.
--   Separate tables from nhd_*: every CHN id is a UUID (BINARY(16), UUID_TO_BIN / BIN_TO_UUID without swap), which
--   the BIGINT comid of nhd_* cannot hold. Field names follow the English GeoPackage layers (flowline, catchment,
--   flowline_vaa, waterbody, hydrolocation, work_unit). work_unit_code says which unit a row came from, so one unit
--   reloads on its own. Shapes: EPSG 4617 (NAD83(CSRS)) in the files, stored 2-D SRID 4326 like the NHD tables.
--   name_id: the CGNDB unique key (32 hex), the id FishFind keeps for Canadian water bodies.
-- ============================================================================================================

-- ------------------------------------------------------------------------------------------------------------
-- chn_work_unit: one row per work unit (its outline). to_work_unit_code: the unit it drains to. grade: NRCan's
--   four / five-letter quality grade. wsc_*: Water Survey of Canada drainage area codes (major / sub / sub-sub).
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE chn_work_unit
(
    work_unit_code       VARCHAR(10)   NOT NULL,
    to_work_unit_code    VARCHAR(10)   NULL,
    grade                VARCHAR(8)    NULL,
    area_sq_km           DOUBLE        NULL,
    wsc_mda              VARCHAR(4)    NULL,
    wsc_sda              VARCHAR(4)    NULL,
    wsc_ssda             VARCHAR(5)    NULL,
    fda                  VARCHAR(5)    NULL,
    ocean_en             VARCHAR(60)   NULL,
    wsc_mda_name_en      VARCHAR(120)  NULL,
    wsc_sda_name_en      VARCHAR(120)  NULL,
    wsc_ssda_name_en     VARCHAR(120)  NULL,
    last_validation_date DATE          NULL,
    chn_work_unit_shape  GEOMETRY      NOT NULL SRID 4326,
    chn_work_unit_stamp  DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_chn_work_unit PRIMARY KEY (work_unit_code),
    SPATIAL INDEX SIDX_chn_work_unit (chn_work_unit_shape)
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- chn_flowline: flowline layer, one row per reach. feature_type: 1 potential flowline, 2 inferred waterbody flowline
--   (through a lake), 7 coastline, ... (feature_type_en keeps NRCan's text). waterbody_id: the chn_waterbody the reach
--   runs through. from_node / to_node: hydrolocation-style node UUIDs. flow_direction 1 = with digitized.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE chn_flowline
(
    feature_id               BINARY(16)    NOT NULL,
    work_unit_code           VARCHAR(10)   NOT NULL,
    catchment_id             BINARY(16)    NULL,
    flowpath_id              BINARY(16)    NULL,
    mainstem_id              BINARY(16)    NULL,
    waterbody_id             BINARY(16)    NULL,
    catchment_aggregate_code VARCHAR(16)   NULL,
    feature_type             SMALLINT      NULL,
    feature_type_en          VARCHAR(60)   NULL,
    permanency               TINYINT       NULL,
    isolated                 TINYINT       NULL,
    name_id                  VARCHAR(40)   NULL,
    name_en                  VARCHAR(255)  NULL,
    name_fr                  VARCHAR(255)  NULL,
    flow_priority            TINYINT       NULL,
    flow_direction           TINYINT       NULL,
    from_node                BINARY(16)    NULL,
    to_node                  BINARY(16)    NULL,
    length_km                DOUBLE        NULL,
    slope                    DOUBLE        NULL,
    last_validation_date     DATE          NULL,
    md_id                    VARCHAR(60)   NULL,
    chn_flowline_shape       GEOMETRY      NOT NULL SRID 4326,
    chn_flowline_stamp       DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_chn_flowline PRIMARY KEY (feature_id),
    KEY IX_chn_flowline_unit (work_unit_code),
    KEY IX_chn_flowline_nodes (from_node, to_node),
    KEY IX_chn_flowline_to_node (to_node),
    KEY IX_chn_flowline_waterbody (waterbody_id),
    KEY IX_chn_flowline_catchment (catchment_id),
    KEY IX_chn_flowline_name (name_id),
    SPATIAL INDEX SIDX_chn_flowline (chn_flowline_shape)
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- chn_flowline_vaa: flowline_vaa layer, one row per networked flowline (flowline_id). to_flowline_id: the next reach
--   downstream (NULL at an outlet or at a unit edge whose neighbour is not loaded): the CHN stand-in for PlusFlow.
--   hydro_seq / dn_hydro_seq / level_path_id / terminal_path_id: NHDPlus-style network ids (integers, unique per
--   release). arbolate_sum_km / arbolate_sum_area_sq_km: upstream length and area; path_length_km to the outlet.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE chn_flowline_vaa
(
    flowline_id              BINARY(16)    NOT NULL,
    to_flowline_id           BINARY(16)    NULL,
    work_unit_code           VARCHAR(10)   NOT NULL,
    strahler_order           SMALLINT      NULL,
    stream_level             SMALLINT      NULL,
    terminal_path_id         BIGINT        NULL,
    hydro_seq                BIGINT        NULL,
    level_path_id            BIGINT        NULL,
    dn_level_path_id         BIGINT        NULL,
    dn_hydro_seq             BIGINT        NULL,
    dn_minor_hydro_seq       BIGINT        NULL,
    start_flag               TINYINT       NULL,
    terminal_flag            TINYINT       NULL,
    divergence               TINYINT       NULL,
    return_divergence        TINYINT       NULL,
    arbolate_sum_km          DOUBLE        NULL,
    arbolate_sum_area_sq_km  DOUBLE        NULL,
    path_length_km           DOUBLE        NULL,
    last_validation_date     DATE          NULL,
    chn_flowline_vaa_stamp   DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_chn_flowline_vaa PRIMARY KEY (flowline_id),
    KEY IX_chn_flowline_vaa_unit (work_unit_code),
    KEY IX_chn_flowline_vaa_to (to_flowline_id),
    KEY IX_chn_flowline_vaa_hydro_seq (hydro_seq),
    KEY IX_chn_flowline_vaa_dn (dn_hydro_seq),
    KEY IX_chn_flowline_vaa_level_path (level_path_id, hydro_seq),
    KEY IX_chn_flowline_vaa_terminal (terminal_path_id),
    CONSTRAINT CK_chn_flowline_vaa_div CHECK (divergence IS NULL OR divergence IN (0, 1, 2))
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- chn_catchment: catchment layer, the local drainage of one flowline (chn_flowline.catchment_id = feature_id).
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE chn_catchment
(
    feature_id               BINARY(16)    NOT NULL,
    work_unit_code           VARCHAR(10)   NOT NULL,
    mainstem_id              BINARY(16)    NULL,
    catchment_aggregate_code VARCHAR(16)   NULL,
    area_sq_km               DOUBLE        NULL,
    last_validation_date     DATE          NULL,
    chn_catchment_shape      GEOMETRY      NOT NULL SRID 4326,
    chn_catchment_stamp      DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_chn_catchment PRIMARY KEY (feature_id),
    KEY IX_chn_catchment_unit (work_unit_code, catchment_aggregate_code),
    SPATIAL INDEX SIDX_chn_catchment (chn_catchment_shape),
    CONSTRAINT CK_chn_catchment_area CHECK (area_sq_km IS NULL OR area_sq_km >= 0)
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- chn_waterbody: waterbody layer (lakes, reservoirs, ocean / Great Lake parts). feature_type: 0 not identified, 4
--   ocean or great lake, ... (feature_type_en). visibility_filter: NRCan's display scale class.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE chn_waterbody
(
    feature_id               BINARY(16)    NOT NULL,
    work_unit_code           VARCHAR(10)   NOT NULL,
    mainstem_id              BINARY(16)    NULL,
    feature_type             SMALLINT      NULL,
    feature_type_en          VARCHAR(60)   NULL,
    permanency               TINYINT       NULL,
    isolated                 TINYINT       NULL,
    name_id                  VARCHAR(40)   NULL,
    name_en                  VARCHAR(255)  NULL,
    name_fr                  VARCHAR(255)  NULL,
    visibility_filter        INT           NULL,
    area_sq_km               DOUBLE        NULL,
    last_validation_date     DATE          NULL,
    chn_waterbody_shape      GEOMETRY      NOT NULL SRID 4326,
    chn_waterbody_stamp      DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_chn_waterbody PRIMARY KEY (feature_id),
    KEY IX_chn_waterbody_unit (work_unit_code),
    KEY IX_chn_waterbody_name (name_id),
    SPATIAL INDEX SIDX_chn_waterbody (chn_waterbody_shape)
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- chn_hydrolocation: hydrolocation layer, network points: nexus (catchment outlets), dams (feature_type 2) and other
--   obstacles (obstacle_id), gauges (station_id = WSC station), unit connectors and watershed / waterbody outlets.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE chn_hydrolocation
(
    feature_id                  BINARY(16)    NOT NULL,
    work_unit_code              VARCHAR(10)   NOT NULL,
    mainstem_id                 BINARY(16)    NULL,
    catchment_aggregate_code    VARCHAR(16)   NULL,
    feature_type                SMALLINT      NULL,
    feature_type_en             VARCHAR(60)   NULL,
    station_id                  VARCHAR(20)   NULL,
    obstacle_id                 BINARY(16)    NULL,
    name_id                     VARCHAR(40)   NULL,
    name_en                     VARCHAR(255)  NULL,
    name_fr                     VARCHAR(255)  NULL,
    is_nexus                    TINYINT       NULL,
    is_work_unit_connector      TINYINT       NULL,
    is_watershed_outlet         TINYINT       NULL,
    is_waterbody_outlet         TINYINT       NULL,
    start_flag                  TINYINT       NULL,
    terminal_flag               TINYINT       NULL,
    last_validation_date        DATE          NULL,
    chn_hydrolocation_shape     POINT         NOT NULL SRID 4326,
    chn_hydrolocation_stamp     DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_chn_hydrolocation PRIMARY KEY (feature_id),
    KEY IX_chn_hydrolocation_unit (work_unit_code, feature_type),
    KEY IX_chn_hydrolocation_station (station_id),
    SPATIAL INDEX SIDX_chn_hydrolocation (chn_hydrolocation_shape)
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ============================================================================================================
-- National Hydro Network (NHN / RHN, GeoBase, Natural Resources Canada, 2026-12-14). geomap only: Canada's 1:50 000
--   hydrography per work unit (02LB000), the coverage outside the units the CHN has released (chn_*). Unlike NHDPlus
--   and the CHN it has no catchments and no VAA: the network is nhn_flow lines joined at nhn_junction points
--   (from_junction / to_junction), so a walk downstream follows to_junction -> the next flow's from_junction.
--   nid: NHN's 32-hex feature id as BINARY(16) (UNHEX / LOWER(HEX())). work_unit_code: the unit a row came from (upper
--   case), so one unit reloads on its own. Names: the CGNDB key (name_id_1 / lake_id_1 / river_id_1, 32 hex) and the
--   name as published. Shapes: NAD83(CSRS) lon/lat with Z in the files, stored 2-D SRID 4326.
--   valdate: NHN's validation date text (YYYY, YYYYMM or YYYYMMDD) kept as published.
-- ============================================================================================================

-- ------------------------------------------------------------------------------------------------------------
-- nhn_work_unit: the work unit outline (WORKUNIT_LIMIT_2). provinces: PROVCD_1..4 joined with ','.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE nhn_work_unit
(
    work_unit_code       VARCHAR(10)   NOT NULL,
    provinces            VARCHAR(20)   NULL,
    edition              VARCHAR(10)   NULL,
    version              VARCHAR(10)   NULL,
    valdate              VARCHAR(8)    NULL,
    nhn_work_unit_shape  GEOMETRY      NOT NULL SRID 4326,
    nhn_work_unit_stamp  DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_nhn_work_unit PRIMARY KEY (work_unit_code),
    SPATIAL INDEX SIDX_nhn_work_unit (nhn_work_unit_shape)
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- nhn_flow: network linear flow (HN_NLFLOW_1). flow_type: 1 observed, 2 inferred (through a waterbody), 3 constructed
--   connector, ... direction: 1 = flows in digitizing order, -1 = unknown. priority: 1 primary, 2 secondary path.
--   isolated: 1 = not connected to the network.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE nhn_flow
(
    nid                  BINARY(16)    NOT NULL,
    work_unit_code       VARCHAR(10)   NOT NULL,
    flow_type            SMALLINT      NULL,
    direction            SMALLINT      NULL,
    isolated             TINYINT       NULL,
    priority             SMALLINT      NULL,
    from_junction        BINARY(16)    NULL,
    to_junction          BINARY(16)    NULL,
    name_id_1            VARCHAR(40)   NULL,
    name_1               VARCHAR(255)  NULL,
    name_id_2            VARCHAR(40)   NULL,
    name_2               VARCHAR(255)  NULL,
    valdate              VARCHAR(8)    NULL,
    accuracy             SMALLINT      NULL,
    nhn_flow_shape       GEOMETRY      NOT NULL SRID 4326,
    nhn_flow_stamp       DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_nhn_flow PRIMARY KEY (nid),
    KEY IX_nhn_flow_unit (work_unit_code),
    KEY IX_nhn_flow_from (from_junction),
    KEY IX_nhn_flow_to (to_junction),
    KEY IX_nhn_flow_name (name_id_1),
    SPATIAL INDEX SIDX_nhn_flow (nhn_flow_shape)
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- nhn_junction: hydro junctions (HN_HYDROJUNCT_0) where flows meet. junction_type: 1 network, 2 source, 3 sink,
--   4 confluence, 5 delimiter, 6 interprovince / work-unit edge, 7 interoperability point (NHN specification).
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE nhn_junction
(
    nid                  BINARY(16)    NOT NULL,
    work_unit_code       VARCHAR(10)   NOT NULL,
    junction_type        SMALLINT      NULL,
    nhn_junction_shape   POINT         NOT NULL SRID 4326,
    nhn_junction_stamp   DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_nhn_junction PRIMARY KEY (nid),
    KEY IX_nhn_junction_unit (work_unit_code, junction_type),
    SPATIAL INDEX SIDX_nhn_junction (nhn_junction_shape)
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- nhn_waterbody: HD_WATERBODY_2. definition / type_text: 4 Lake, 5 Reservoir, 6 Watercourse (double-line river), ...
--   lake_id_1/2, river_id_1/2: CGNDB keys of the lake / river names the polygon carries.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE nhn_waterbody
(
    nid                  BINARY(16)    NOT NULL,
    work_unit_code       VARCHAR(10)   NOT NULL,
    definition           SMALLINT      NULL,
    type_text            VARCHAR(40)   NULL,
    permanency           SMALLINT      NULL,
    isolated             TINYINT       NULL,
    lake_id_1            VARCHAR(40)   NULL,
    lake_name_1          VARCHAR(255)  NULL,
    lake_id_2            VARCHAR(40)   NULL,
    lake_name_2          VARCHAR(255)  NULL,
    river_id_1           VARCHAR(40)   NULL,
    river_name_1         VARCHAR(255)  NULL,
    river_id_2           VARCHAR(40)   NULL,
    river_name_2         VARCHAR(255)  NULL,
    valdate              VARCHAR(8)    NULL,
    nhn_waterbody_shape  GEOMETRY      NOT NULL SRID 4326,
    nhn_waterbody_stamp  DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_nhn_waterbody PRIMARY KEY (nid),
    KEY IX_nhn_waterbody_unit (work_unit_code, definition),
    KEY IX_nhn_waterbody_lake (lake_id_1),
    KEY IX_nhn_waterbody_river (river_id_1),
    SPATIAL INDEX SIDX_nhn_waterbody (nhn_waterbody_shape)
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- nhn_obstacle: obstacles (HD_OBSTACLE_0/1/2: falls, rapids, rocks, ...) and man-made features (HD_MANMADE_0/1/2:
--   dams, locks, wharves, ...) in one table. source_layer: 'obstacle' / 'manmade'; geom_dim: the layer's 0 point,
--   1 line, 2 polygon. obstacle_type / type_text: NHN's code and text (obstacle 1 Falls, 2 Rapids, 4 Rocks; manmade
--   1 Dam, ...). status: manmade operational status (-1 unknown).
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE nhn_obstacle
(
    nid                  BINARY(16)    NOT NULL,
    work_unit_code       VARCHAR(10)   NOT NULL,
    source_layer         VARCHAR(10)   NOT NULL,
    geom_dim             TINYINT       NOT NULL,
    obstacle_type        SMALLINT      NULL,
    type_text            VARCHAR(40)   NULL,
    status               SMALLINT      NULL,
    name_id_1            VARCHAR(40)   NULL,
    name_1               VARCHAR(255)  NULL,
    valdate              VARCHAR(8)    NULL,
    nhn_obstacle_shape   GEOMETRY      NOT NULL SRID 4326,
    nhn_obstacle_stamp   DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_nhn_obstacle PRIMARY KEY (nid),
    KEY IX_nhn_obstacle_unit (work_unit_code, source_layer, obstacle_type),
    SPATIAL INDEX SIDX_nhn_obstacle (nhn_obstacle_shape),
    CONSTRAINT CK_nhn_obstacle_source CHECK (source_layer IN ('obstacle', 'manmade')),
    CONSTRAINT CK_nhn_obstacle_dim CHECK (geom_dim IN (0, 1, 2))
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ============================================================================================================
-- Plain NHD High Resolution (USGS National Hydrography Dataset, not NHDPlus; 2026-12-14). geomap only: used for Alaska,
--   where NHDPlus HR exists only for 28 HU8 units (nhd_* rows with vpu_id = the HU8) and the NHD files carry no VAA
--   values. Loaded per HU4 (NHD_H_<HU4>_HU4_GPKG.zip; Alaska = 1901-1903, 1905-1909). Ids are NHD permanent
--   identifiers as published (numeric text or a braced GUID, up to 38 characters). hu4: the file a row came from, so
--   one HU4 reloads on its own. hu8 (generated from reach_code): lets a reader prefer the NHDPlus HR rows where both
--   exist. Codes as in nhd_flowline (ftype / fcode, flow_dir 1 = with digitized). Shapes 2-D SRID 4326.
-- ============================================================================================================

-- ------------------------------------------------------------------------------------------------------------
-- nhdh_flowline: NHDFlowline. wb_area_permanent_identifier: the NHDWaterbody / NHDArea (nhdh_waterbody) the reach runs
--   through. main_path / in_network: NHD flags.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE nhdh_flowline
(
    permanent_identifier          VARCHAR(40)   NOT NULL,
    hu4                           CHAR(4)       NOT NULL,
    reach_code                    CHAR(14)      NULL,
    hu8                           CHAR(8)       GENERATED ALWAYS AS (LEFT(reach_code, 8)) STORED,
    fdate                         DATE          NULL,
    resolution                    TINYINT       NULL,
    gnis_id                       VARCHAR(10)   NULL,
    gnis_name                     VARCHAR(120)  NULL,
    length_km                     DOUBLE        NULL,
    flow_dir                      TINYINT       NULL,
    wb_area_permanent_identifier  VARCHAR(40)   NULL,
    ftype                         SMALLINT      NULL,
    fcode                         INT           NULL,
    main_path                     TINYINT       NULL,
    in_network                    TINYINT       NULL,
    enabled                       TINYINT       NULL,
    nhdh_flowline_shape           GEOMETRY      NOT NULL SRID 4326,
    nhdh_flowline_stamp           DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_nhdh_flowline PRIMARY KEY (permanent_identifier),
    KEY IX_nhdh_flowline_hu (hu4, hu8),
    KEY IX_nhdh_flowline_reach (reach_code),
    KEY IX_nhdh_flowline_wb (wb_area_permanent_identifier),
    KEY IX_nhdh_flowline_gnis (gnis_id),
    SPATIAL INDEX SIDX_nhdh_flowline (nhdh_flowline_shape)
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- nhdh_flow: NHDFlow, one row per link from a flowline to the next. direction: 709 In (a real link), 712
--   NetworkStart, 713 NetworkEnd (the far end is then a network-edge id, not a flowline). delta_level: NHD level step.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE nhdh_flow
(
    from_permanent_identifier     VARCHAR(40)   NOT NULL,
    to_permanent_identifier       VARCHAR(40)   NOT NULL,
    hu4                           CHAR(4)       NOT NULL,
    direction                     SMALLINT      NULL,
    delta_level                   SMALLINT      NULL,
    nhdh_flow_stamp               DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_nhdh_flow PRIMARY KEY (from_permanent_identifier, to_permanent_identifier),
    KEY IX_nhdh_flow_to (to_permanent_identifier),
    KEY IX_nhdh_flow_hu4 (hu4)
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- nhdh_waterbody: NHDWaterbody (source_layer 'waterbody': lakes, reservoirs, swamps, ...) and NHDArea ('area': wide
--   rivers, complex channels, rapids areas, ...). elevation in metres where published.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE nhdh_waterbody
(
    permanent_identifier          VARCHAR(40)   NOT NULL,
    source_layer                  VARCHAR(10)   NOT NULL,
    hu4                           CHAR(4)       NOT NULL,
    reach_code                    CHAR(14)      NULL,
    fdate                         DATE          NULL,
    gnis_id                       VARCHAR(10)   NULL,
    gnis_name                     VARCHAR(120)  NULL,
    area_sq_km                    DOUBLE        NULL,
    elevation                     DOUBLE        NULL,
    ftype                         SMALLINT      NULL,
    fcode                         INT           NULL,
    nhdh_waterbody_shape          GEOMETRY      NOT NULL SRID 4326,
    nhdh_waterbody_stamp          DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_nhdh_waterbody PRIMARY KEY (permanent_identifier),
    KEY IX_nhdh_waterbody_hu4 (hu4, source_layer, ftype),
    KEY IX_nhdh_waterbody_gnis (gnis_id),
    SPATIAL INDEX SIDX_nhdh_waterbody (nhdh_waterbody_shape),
    CONSTRAINT CK_nhdh_waterbody_source CHECK (source_layer IN ('waterbody', 'area'))
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- nhdh_feature: NHDPoint ('point') and NHDLine ('line'): dams / weirs (343), rapids (431), rocks (441), waterfalls
--   (487), gauges (367), levees (568), ...
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE nhdh_feature
(
    permanent_identifier          VARCHAR(40)   NOT NULL,
    source_layer                  VARCHAR(10)   NOT NULL,
    hu4                           CHAR(4)       NOT NULL,
    reach_code                    CHAR(14)      NULL,
    fdate                         DATE          NULL,
    gnis_id                       VARCHAR(10)   NULL,
    gnis_name                     VARCHAR(120)  NULL,
    ftype                         SMALLINT      NULL,
    fcode                         INT           NULL,
    nhdh_feature_shape            GEOMETRY      NOT NULL SRID 4326,
    nhdh_feature_stamp            DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_nhdh_feature PRIMARY KEY (permanent_identifier),
    KEY IX_nhdh_feature_hu4 (hu4, source_layer, ftype),
    SPATIAL INDEX SIDX_nhdh_feature (nhdh_feature_shape),
    CONSTRAINT CK_nhdh_feature_source CHECK (source_layer IN ('point', 'line'))
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ============================================================================================================
-- Mexico: INEGI Red Hidrográfica escala 1:50 000 edición 2.0 (2010, 2011 build; 2026-12-15). One zip per Región Hidrológica
--   RH01..RH37 (region_hidrografica/<upc>_s.zip, upc 702825006976 + region - 1); inside, one folder per sub-basin (cve_subc,
--   e.g. RH32Ba) with layers hl (flow lines), ha (water bodies), dr (drainage points), to (place names), subc (outline).
--   Geographic GRS80 / ITRF92, stored as SRID 4326 ('axis-order=long-lat'). Codes (fc, tipo, condicion) as published, in
--   Spanish. Lines carry no names: names are in inegi_place_name. USGS NHDPlus HR already covers the Mexican land that
--   drains into the US (Rio Grande / Colorado); this covers all of Mexico once more at 1:50 000.
-- ============================================================================================================

-- ------------------------------------------------------------------------------------------------------------
-- inegi_subbasin: subc layer, one row per sub-basin. drain_to_n / outlets_n: where its water goes (MAR, another
--   cve_subc, ...) and how many drainage points go there; basin_type ABIERTA / CERRADA.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE inegi_subbasin
(
    cve_subc               VARCHAR(7)    NOT NULL,
    cve_rh                 VARCHAR(4)    NULL,
    rh_name                VARCHAR(80)   NULL,
    cve_cue                CHAR(1)       NULL,
    basin_name             VARCHAR(80)   NULL,
    subbasin_name          VARCHAR(80)   NULL,
    area_km2               DOUBLE        NULL,
    perimeter_km           DOUBLE        NULL,
    basin_type             VARCHAR(10)   NULL,
    drain_to_1             VARCHAR(10)   NULL,
    outlets_1              INT           NULL,
    drain_to_2             VARCHAR(10)   NULL,
    outlets_2              INT           NULL,
    drain_to_3             VARCHAR(10)   NULL,
    outlets_3              INT           NULL,
    drain_to_4             VARCHAR(10)   NULL,
    outlets_4              INT           NULL,
    total_outlets          INT           NULL,
    inegi_subbasin_shape   GEOMETRY      NOT NULL SRID 4326,
    inegi_subbasin_stamp   DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_inegi_subbasin PRIMARY KEY (cve_subc),
    KEY IX_inegi_subbasin_rh (cve_rh),
    SPATIAL INDEX SIDX_inegi_subbasin (inegi_subbasin_shape)
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- inegi_flowline: hl layer. id unique nationally. tipo 101 corriente de agua / 102 canal / 103 linea central (virtual
--   flow through a water body); condicion PERENNE / INTERMITENTE / FLUJO VIRTUAL / EN OPERACION. Lines are digitised
--   downstream: a line's end point is the start point of the next one (inegi_flowline_start, indexed). id_drena: the
--   drainage point (inegi_drain_point) the line drains to. stream_order (Strahler), stream_level, arb_sum_m and
--   path_len_m are INEGI's network attributes (ORDER_1, LEVEL_1, ARBSUM_1, PATHL_1; -1 = not in the network).
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE inegi_flowline
(
    id                     BIGINT        NOT NULL,
    cve_subc               VARCHAR(7)    NOT NULL,
    clave50k               VARCHAR(10)   NULL,
    tipo                   SMALLINT      NULL,
    entidad                VARCHAR(30)   NULL,
    fc                     INT           NULL,
    condicion              VARCHAR(20)   NULL,
    edicion                CHAR(1)       NULL,
    fdate                  DATE          NULL,
    length_m               DOUBLE        NULL,
    id_drena               INT           NULL,
    flow_dir               TINYINT       NULL,
    enabled                TINYINT       NULL,
    desc_enabl             VARCHAR(4)    NULL,
    cali_repr              TINYINT       NULL,
    sequence_id            BIGINT        NULL,
    stream_order           SMALLINT      NULL,
    stream_level           SMALLINT      NULL,
    arb_sum_m              DOUBLE        NULL,
    path_len_m             DOUBLE        NULL,
    inegi_flowline_shape   LINESTRING    NOT NULL SRID 4326,
    inegi_flowline_start   POINT         GENERATED ALWAYS AS (ST_StartPoint(inegi_flowline_shape)) STORED NOT NULL SRID 4326,
    inegi_flowline_stamp   DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_inegi_flowline PRIMARY KEY (id),
    KEY IX_inegi_flowline_drena (cve_subc, id_drena),
    SPATIAL INDEX SIDX_inegi_flowline (inegi_flowline_shape),
    SPATIAL INDEX SIDX_inegi_flowline_start (inegi_flowline_start)
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- inegi_drain_point: dr layer, one point per drainage group of a sub-basin (outlet to the sea, a sink, the next
--   sub-basin, ...). condicion says which; arb_sum: metres of lines above it; num_lines: lines that drain to it.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE inegi_drain_point
(
    cve_subc                  VARCHAR(7)    NOT NULL,
    id_drena                  INT           NOT NULL,
    id                        BIGINT        NULL,
    tipo                      SMALLINT      NULL,
    condicion                 VARCHAR(40)   NULL,
    arb_sum                   DOUBLE        NULL,
    num_lines                 INT           NULL,
    inegi_drain_point_shape   POINT         NOT NULL SRID 4326,
    inegi_drain_point_stamp   DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_inegi_drain_point PRIMARY KEY (cve_subc, id_drena),
    SPATIAL INDEX SIDX_inegi_drain_point (inegi_drain_point_shape)
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- inegi_waterbody: ha layer. idbd is not unique across sub-basins (a lake cut by a sub-basin line is in both files),
--   so the key is (cve_subc, idbd). condicion CUERPO DE AGUA PERENNE / INTERMITENTE, ...
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE inegi_waterbody
(
    cve_subc                VARCHAR(7)    NOT NULL,
    idbd                    BIGINT        NOT NULL,
    fc                      INT           NULL,
    condicion               VARCHAR(40)   NULL,
    inegi_waterbody_shape   GEOMETRY      NOT NULL SRID 4326,
    inegi_waterbody_stamp   DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_inegi_waterbody PRIMARY KEY (cve_subc, idbd),
    KEY IX_inegi_waterbody_idbd (idbd),
    SPATIAL INDEX SIDX_inegi_waterbody (inegi_waterbody_shape)
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;

-- ------------------------------------------------------------------------------------------------------------
-- inegi_place_name: to layer (toponimia): named rivers, lakes, cenotes, springs, canals, ... as points. termino:
--   TERMINO_GE (RÍO, LAGUNA, CENOTE, ...); nombre / nombre_completo as published, accents kept.
-- ------------------------------------------------------------------------------------------------------------
CREATE TABLE inegi_place_name
(
    identifica               VARCHAR(40)   NOT NULL,
    cve_subc                 VARCHAR(7)    NOT NULL,
    fc                       VARCHAR(40)   NULL,
    clase                    VARCHAR(60)   NULL,
    termino                  VARCHAR(60)   NULL,
    nombre                   VARCHAR(120)  NULL,
    nombre_completo          VARCHAR(254)  NULL,
    nombre_regional          VARCHAR(60)   NULL,
    cali_repr                VARCHAR(20)   NULL,
    carta                    VARCHAR(15)   NULL,
    cve_edo                  CHAR(2)       NULL,
    nom_edo                  VARCHAR(60)   NULL,
    cve_mun                  VARCHAR(5)    NULL,
    nom_mun                  VARCHAR(60)   NULL,
    inegi_place_name_shape   POINT         NOT NULL SRID 4326,
    inegi_place_name_stamp   DATETIME(6)   NOT NULL DEFAULT (UTC_TIMESTAMP(6)),
    CONSTRAINT PK_inegi_place_name PRIMARY KEY (identifica),
    KEY IX_inegi_place_name_name (nombre),
    KEY IX_inegi_place_name_subc (cve_subc, termino),
    SPATIAL INDEX SIDX_inegi_place_name (inegi_place_name_shape)
) TABLESPACE = geomap ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci;
