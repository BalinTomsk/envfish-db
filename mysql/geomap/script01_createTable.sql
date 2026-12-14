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
