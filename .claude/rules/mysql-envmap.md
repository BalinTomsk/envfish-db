---
paths:
  - "mysql/envmap/**"
  - "mssql/**"
---

## Shapes live on envmap (group D, 2026-12-07)

Map shapes, dams and waterfalls exist only in MySQL `envmap` (the droplet, replicated to mysql-local). No SQL Server
database (CTRL `envionx`, production) has `Lake_Shape`, `lake_dam`, `lake_waterfall` or `fn_lake_barrier_map`, and no
SQL Server object may reference them. Plan and evidence: `fishfind/envmap_group_d_plan.md`.

- **Loaders write envmap.** `us_import/gen_us_scripts.py`, `cgn_shapes/gen_cgn_scripts.py` and `gen_bad_points_fix.py`
  write `ENVMAP_WRITE_*.sql` (MySQL; inserts only what is missing, never overwrites a shape), run on the droplet.
- **`bar_deg`** is computed by `mysql/envmap/load/barrier_angle.py` (`--update` writes the changes), a port of the
  removed `fn_lake_barrier_map`, after all shape loads and after merges.
- **Merges** have three halves: `sp_MergeLakes` (SQL Server), `CALL sp_MergeLakes` in MySQL news, and
  `CALL sp_merge_lakes(from, to, @r)` in envmap (`us_import/gen_merge_envmap.py` writes it for a batch).
- **`Lake.line_m`** (metres of the longest type-1 centre line; `fn_river_search_json`'s `lengthM` and length
  tie-break) is the one shape fact SQL Server keeps: `us_import/gen_line_m.py` reads envmap's `Lake_Shape_index.len_m`
  and writes `ADMIN_WRITE_lake_line_m.sql` for CTRL and production, run after shape loads and merges.
- **Deletes**: no FK reaches across servers. `envmap_sync/envmap_orphans.py` (read-only) lists envmap rows whose water
  body is gone from production; nothing deletes on its own.
- **Import checks** (state work databases on CTRL) read a scratch copy: `us_import/envmap_extract.py <db>` fills
  `dbo.stg_envmap_*` (box shapes, all shapes without geometry, all barriers).

## MySQL `envmap` (`mysql/envmap/`) — map layers for the map service

A **third** MySQL database, on the same debian-mysql droplet as `envdata` but on its own volume (volume-envmap,
`/mnt/volume_envmap`): `Lake_Shape`, `lake_dam`, `lake_waterfall`, whose only home it is since group D (see "Shapes live on
envmap" above), and
`lake_map`, which exists only here (written by the envmap service; a rebuild of envmap must carry it over from the live
database). Table/column names as the former MSSQL tables (case-sensitive on Linux), no foreign keys (no `lake` table).
A water-body merge runs `sp_merge_lakes` here (shapes, dams, waterfalls and `lake_map` rows).

- **Tablespace first**: every table names the general tablespace `envmap`. Create it once per server with
  `tablespace_droplet.sql` (droplet; header lists the `innodb_directories` / systemd steps and the restart) or
  `tablespace_local.sql` (Docker mysql-local, file in the datadir), then `envmap/build.cmd <host> <user> envmap`.
- **Shapes**: `GEOMETRY NOT NULL SRID 4326` is geographic in MySQL with **latitude-longitude axis order**. WKB from SQL
  Server is x = longitude: load it with `ST_GeomFromWKB(wkb, 4326, 'axis-order=long-lat')`, never without the option.
- **Writes**: envmap is the master. Loaders' `ENVMAP_WRITE_*.sql` scripts, `sp_merge_lakes` and `barrier_angle.py
  --update` change it, with the binary log on (the copies replicate). The CTRL -> envmap copy tools (`export_envionx.sh`,
  `load_envmap.sh`, `bar_deg_update.sh`, `push_envmap.py`) are gone with CTRL's tables.
  A rebuild restores from a backup of envmap itself.
- **Read surface** (`script02_Funct.sql`, all return JSON / bytes so tests can assert on them): `fn_shapes_bbox_geojson`
  (map tiles), `fn_lake_shape_geojson`, `fn_barriers_bbox_geojson`, `fn_lake_barriers_json`, `fn_lake_map_list_json`,
  `fn_lake_map_pic`; helper `fn_shape_length_m`. Ported from the MSSQL readers, minus lake names (no `lake` table); those MSSQL readers are removed (2026-12-05/07). Caller:
  the envmap service (`efcs-backend/service/envmap`), which reads only through them.
- **Write surface** (`script02_Proc.sql`): `sp_lake_map_insert` / `sp_lake_map_update` / `sp_lake_map_delete`, results
  in OUT parameters (`created`/`existing`/`updated`/`duplicate`/`deleted`/`not_found`), dedup per (owner, SHA1(bytes +
  link)), every call checks the owner. Caller: the envmap service. Tests:
  `UNIT_TESTS/unit_test@EnvmapWrite.sql` (7). `sp_merge_lakes(from, to, OUT result)`: the envmap half of a water-body
  merge (TEST 8-9); it also moves `lake_doc` rows (`docsMoved`, `docsDropped`).
- **`lake_doc`** (2026-12-07, envmap-only): documents of a water body (PDF, Word, ODT, RTF, UTF-8 text), one file per
  row, unique per (lake_id, SHA1(bytes)). Reads `fn_lake_doc_list_json`, `fn_lake_doc_file_part`; writes
  `sp_lake_doc_insert` / `sp_lake_doc_delete`. Caller: envmap `LakeDocumentController`. Tests: EnvmapWrite 10-13.
  Applied live on mysql-local 2026-12-07 with `USE envmap`; replicated to the droplet (verified).
- **`bar_deg`** (`lake_dam`, `lake_waterfall`): the map symbol rotation, computed in Python by `load/barrier_angle.py`
  (MySQL lacks `ShortestLineTo` / `STBoundary`; a port of the former MSSQL `fn_lake_barrier_map`, 99.2% identical, 205 of
  26,257 off by 1 degree, 6 by 3-19). `--update` writes only the values that differ.
- **`Lake_Shape_index`** (envmap-only cache: len_m + lon/lat rectangle per shape) is what makes tiles fast (5-degree box
  20.8 s -> see CHANGELOG). Only the `TR_Lake_Shape_index_*` triggers write it (`script02_Proc.sql`; they fire for
  LOAD DATA, not for TRUNCATE); `sp_lake_shape_index_fill(NULL | lake_id)` rebuilds it.
- **Sort buffer**: the ordered feature lists sort whole GeoJSON features; one big outline exceeds the default 256 KB
  `sort_buffer_size` (ERROR 1038). The two shape readers raise the session value to 64 MB and restore it on every exit.
- **`park`** (2026-12-14, envmap-only): US / Canada park boundaries, unique per `park_source` + `park_source_id`
  (PAD-US 4.1 Fee + Easement / Designation / Proclamation / Marine, CPCAD land + marine, NOAA MPA Inventory for US marine
  areas; PAD-US Marine and NOAA MPA overlap). Loader `load/park_load.py padus --state XX|ALL [--class fee|easement|
  designation|proclamation|marine|rest]` (Fee from the National Map layer; the other classes from USGS's public combined
  PAD-US 4.1 feature service on ArcGIS Online, ids `<ST>:<E|D|P|M>:<hash>`; the ScienceBase geodatabase sits behind a
  captcha) / `park_load.py cpcad [--province XX]
  [--marine | --marine-only]` / `park_load.py noaampa`
  (ArcGIS REST layers as GeoJSON, pages cached under `--workdir`; a page that times out is asked again smaller, down to
  one feature, then with coarser server simplification; `--page N` starts small). PAD-US parcels merged per state +
  Unit_Nm + Des_Tp + Mang_Name. Writes `ENVMAP_WRITE_*.sql` upserts: run on ONE copy with the binlog on
  (`--apply docker:mysql-local`). Readers must go through functions / procedures (none written yet). Tests: EnvmapPark.
  The NHDPlus / WBD modelling tables created beside it the same day moved to `geomap` (below).
- **`lake_depth`** (envmap-only): depth contours of US / Canada lakes. Read only through `fn_lake_depth_geojson(lake,
  detail, limit)` (2026-12-22; caller: the envmap service, `GET /lake/{id}/depth`): it finds the
  contours inside the `Lake_Shape` outline and leaves out one linked to ANOTHER water body. `load/lake_depth_link.py`
  fills `lake_id` by place, only where no other water body shows the contour; `sp_merge_lakes` moves the links; a
  reload by `lake_depth_load.py` sets them back to NULL, so run the link step after it. Probe the spatial index with the outline's ENVELOPE, never
  the outline: MySQL parses a geometry argument again for every row (41 s -> 0.7 s on 3,500 contours). Tests:
  `EnvmapLakeDepthRead`.
- Function parameters that compare with table text carry `CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci`: a parameter
  takes the database default collation, which differs on servers whose default is not 0900_ai_ci (mysql-local).
- Tests: `envmap/UNIT_TESTS` (harness copied from envdata; `config.ini` local and gitignored).
