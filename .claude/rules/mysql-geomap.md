---
paths:
  - "mysql/geomap/**"
---

## MySQL `geomap` (`mysql/geomap/`) — modelling layers, CTRL only

A **fourth** MySQL database (2026-12-14): layers only CTRL needs, too big for the droplet. It exists **only on CTRL's Docker
mysql-local** (general tablespace `geomap`, file `geomap.ibd` in the datadir F:\mysql-local\data) and is **not replicated**:
the envmap channels in both directions carry `REPLICATE_DO_DB=envmap`, and every write runs with
`SET SESSION sql_log_bin = 0` (`tablespace_local.sql`, `build.cmd` and the loader scripts set it), so its rows never reach the
binary log — the droplet's IO thread would otherwise copy them into its relay log on the small waterdb volume.

- Tables (`script01_createTable.sql`): `nhd_flowline`, `nhd_catchment`, `nhd_plusflow`, `nhd_flowline_vaa` (USGS NHDPlus V2
  or HR network; `comid` BIGINT holds both, `nhd_release` + `vpu_id` say where a row came from so one unit reloads on its
  own) and `wbd_huc` (WBD HUC polygons of every level; parent = 2-digit-shorter prefix). Canada: `chn_work_unit`,
  `chn_flowline`, `chn_flowline_vaa`, `chn_catchment`, `chn_waterbody`, `chn_hydrolocation` (NRCan Canadian Hydrospatial
  Network, ids are UUIDs as BINARY(16) via UUID_TO_BIN, so separate from the BIGINT nhd_* tables; `work_unit_code` per
  row; `name_id` = CGNDB key; only region 01 (NB / NS / PE) released in Dec 2026). The rest of Canada: `nhn_work_unit`,
  `nhn_flow`, `nhn_junction`, `nhn_waterbody`, `nhn_obstacle` (NRCan GeoBase National Hydro Network, 1:50 000; NID as
  BINARY(16) via UNHEX; no catchments / VAA: walk flow.to_junction -> next flow.from_junction; units the CHN covers are
  not loaded). Alaska outside NHDPlus HR: `nhdh_flowline`, `nhdh_flow`, `nhdh_waterbody`, `nhdh_feature` (plain USGS NHD
  High Resolution per HU4, keyed by NHD permanent identifier; `hu8` generated from the reach code, so a reader can prefer
  the HR rows of the 28 HU8 units that have both; Alaska's NHD VAA is empty and not loaded; 1907 also takes in the
  Canadian Yukon headwaters, which NHN covers too). Mexico: `inegi_subbasin`, `inegi_flowline`, `inegi_drain_point`,
  `inegi_waterbody`, `inegi_place_name` (INEGI Red Hidrográfica 1:50 000 ed. 2.0, per Región Hidrológica RH01..RH37;
  lines connect end -> start, `inegi_flowline_start` is indexed for the walk; lines have no names, the toponimia points
  do; water bodies keyed (cve_subc, idbd) as one lake can be in two sub-basins). Shapes 2-D, SRID 4326,
  'axis-order=long-lat'. Readers must go through functions / procedures (none written yet).
- Build: `tablespace_local.sql` once, then `build.cmd <host> <user> geomap`. A rebuild reloads from the source files.
- Loader: `../envmap/load/nhdplus_load.py vpu <VPU> --download` (EPA NHDPlus V2.1 NHDSnapshot / NHDPlusCatchment /
  NHDPlusAttributes 7z, extracted with 7-Zip: Windows tar.exe has no LZMA; `SEVENZIP`, PATH or Program Files) and
  `nhdplus_load.py wbd <HU2> --download` (USGS `WBD_<HU2>_HU2_Shape.zip`, every level) and
  `nhdplus_load.py hr <HU4> --download` (NHDPlus HR GeoPackage per HU4 from USGS prd-tnm, read with sqlite3, no GDAL;
  `nhd_release` 'HR', `vpu_id` = the HU4, comid = NHDPlusID; Alaska is published per HU8 (28 beta units, Cook Inlet
  and parts of 1905-1908): pass the 8 digits; the rest of Alaska has no NHDPlus HR) and `nhdplus_load.py chn <work unit> --download` (NRCan
  `chn_rhc_<unit>.zip` GeoPackage -> chn_*) and `nhdplus_load.py nhn <unit> --download` (NRCan GeoBase NHN shapefiles
  `nhn_rhn_<unit>_shp_en.zip` -> nhn_*) and `nhdplus_load.py nhd <HU4> --download` (USGS NHD_H_<HU4>_HU4_GPKG ->
  nhdh_*) and `nhdplus_load.py inegi <RHnn> --download` (INEGI `region_hidrografica/<upc>_s.zip`, upc 702825006975 +
  region -> inegi_*); `--db geomap` is the default.
  03S + WBD 03 are ~830 MB at full resolution (`--simplify(-catchment) 0.0002` cuts it a lot).
- Tests: `geomap/UNIT_TESTS` (GeomapHydro, GeomapSchema, GeomapChn, GeomapNhn, GeomapNhdh, GeomapInegi; harness copied from envmap, `config.ini` local and
  gitignored). SRID 4326 stores radians: compare coordinates within a tolerance (-63.9 reads back -63.89999999999999).
