# envfish-db Changelog

Split out of `AGENTS.md` for readability. Newest entries first.

- 2026-12-31: **`historical`: weather of the ML forecast points (applied to CTRL 2026-12-31; `water_forecast` applied too, on CTRL and production).** `mysql/historical/script02_mlWeather.sql`:
  tables `ml_weather_day`, `ml_weather_forecast`; views `v_ml_weather_day`, `v_ml_weather_forecast`; procedures
  `sp_ml_weather_day_save`, `sp_ml_weather_forecast_save`. Used by `ml-water` 1.1.0 for US station 380. Test:
  `UNIT_TESTS/unit_test@HistoricalMlWeather.sql` (passed on a throwaway MySQL 8.0).

- 2026-12-30: **`env.sp_update_probability`: the stored forecast score follows each station's own day. Not applied to
  production.** New optional `@stations_on_day_before`: the stations it lists (their date is still the day before the UTC
  date, the evening in North America) get the chance of that day, the others that of the UTC date. So the website's
  forecast map no longer shows tomorrow's chance in the evening. Without the parameter nothing changes. Goes before
  env_service 0.8.0, which sends the list. Test: `unit_test@EnvProbability.sql` 4, failing before the change.

- 2026-12-30: **`env.fn_station_chance_json`: a fish's chance at a list of stations on a chosen day. Applied to
  production 2026-12-31 (UTC).** `dbo.fish_location.today` holds the chance of the UTC date, so in the evening in North America the app's
  station list showed tomorrow's. env_service 0.7.0 asks this function for the stations whose own date is still the day
  before; the rule is that of `week[]` in `env.fn_fish_reasoning_json`. No existing object changes, and the stored score,
  which the website map shows, stays as it is. Goes before env_service 0.7.0. Test: `unit_test@EnvForecast.sql` 3
  (Ontario and British Columbia at 02:39 UTC on January 1), failing before the change.

- 2026-12-30: **The catch log never hands out a user name that is an e-mail address (envfish-droid P4-07). Applied to
  production 2026-12-30.** An account created without a display name gets its e-mail address as `Users.userName`;
  `fn_catch_memo_list` and `fn_catch_memo_comment_list` returned it, and the website's Fishing page shows it to guests.
  Both now return NULL for such a name (the page says "Angler"), as `fn_lake_comment_list_json` and docapi's catch list
  already did. Production had no such account on 2026-12-30. Test: `unit_test@LakeFishingViewerJson.sql` 6.

- 2026-12-30: **An angler can be reported, not only one item (envfish-droid P4-07). Applied to production 2026-12-30.**
  `sp_content_report_add` takes `@author BIT = 0`; with 1 it queues the author of the named comment or catch log as kind 3
  (target = `Users.id`, the item in the new column `content_report.content_report_item`). `fn_content_report_queue` shows
  one row per account with the reported posts and the new columns `comments` and `sharedCatches`;
  `sp_content_report_decide` only closes such reports. Existing callers are unaffected. Fixed on the way: a control
  character in a reason made `fn_content_report_queue` fail for every report (FOR XML), now STRING_AGG. Goes before docapi
  1.75.0 and the website panel. Tests: `unit_test@ContentReport.sql` 7-10.

- 2026-12-30: **Bug fixed, `sp_account_deletion_request`: the same request sent twice at the same instant. Applied to
  production 2026-12-30 (UTC).** The second call answered -3 (no such live account), or failed with a duplicate key (2627), although the
  deletion was queued. It now waits for the first one and answers 1. Parameters and results are unchanged. Tests:
  `concurrency/AccountDeletionParallel.ps1` (3; 1 and 2 failing before the change).

- 2026-12-29: **Bug fixed, `sp_user_follow_set`: the same follow added twice at the same instant. Applied to
  production 2026-12-30 (UTC).** Both calls found no row and both inserted, so one failed with a duplicate key (2627); as
  the account's 500th follow, the second call could also answer -1 (limit reached) for something it does follow. The insert now looks
  again under a key lock and adds nothing when the row is there. Parameters and results are unchanged. Tests:
  `concurrency/UserFollowParallel.ps1` (5, all failing before the change), `unit_test@UserFollow.sql` 4;
  `concurrency/PushDeliveryParallel.ps1` no longer ignores that error.

- 2026-12-29: **News alerts: whom to tell, and what was sent (envfish-droid P2-16). Not applied to production.** New
  `dbo.push_delivery` (one row per story and account), `sp_push_delivery_claim`, `sp_push_delivery_result` and
  `fn_push_device_any`, for docapi 1.73.0 `PushNotifier`. A story goes to a live account that follows its water body or
  fish, once, only when it was created in the last 3 days, after the follow and after the phone was registered; at most 5
  a UTC day; a failed one is tried 3 times. `sp_account_deletion_complete` deletes the account's rows. Tests:
  `unit_test@PushDelivery.sql` (12), `unit_test@AccountDeletion.sql` 9, `concurrency/PushDeliveryParallel.ps1`.
- 2026-12-29: **`dbo.fn_lake_regulation_all_json`: every rule that applies to a water body, in the app's row format.** The
  rows of `fn_lake_regulation_json` plus `level` (1 water body, 2 zone, 3 province / state, 4 country); which rules apply is
  `fn_lake_regulation_view_rules`. For docapi 1.72.0 `GET /api/v1/river/regulation/{guid}/all`. Tests:
  `unit_test@LakeRegulationAllJson.sql` (4). Applied to CTRL and production 2026-12-29.

- 2026-12-29: **Push devices, and followers survive a lake merge (envfish-droid P2-15). Applied to production 2026-12-29.**
  New `dbo.push_device` (FCM tokens, keyed by the token's SHA-256) with `sp_push_device_set` (a token another account had
  moves; an 11th device replaces the account's oldest; a deleted or unknown account is refused) and
  `sp_push_device_remove`. `sp_account_deletion_request` and `sp_account_deletion_complete` delete the account's rows.
  Called by docapi 1.71.0, so this goes first. **Bug fixed, `sp_MergeLakes`:** it left `dbo.user_follow` on the deleted
  row, so followers of a merged water body lost it; they now follow the survivor, once, with the earlier date. Tests:
  `unit_test@PushDevice.sql` (8), `unit_test@AccountDeletion.sql` 8, `unit_test@LakeMerge.sql` 15-16, failing before the
  change.

- 2026-12-28: **MySQL `envdata.sp_station_weather_claim`: forecast runs share one list, oldest forecast first. Applied to
  production 2026-12-28.** Each US forecast run took its 900 stations at random and on its own, so the three daily runs
  overlapped and some stations waited longer than a forecast reaches: 388 of 7,055 US stations with fish had no current
  forecast (372 outdated, 16 never served), as a random pick predicts. The new procedure returns the stations with the
  oldest forecast and records them in the new table `weather_claim`, so runs that start at the same time get different
  ones. A station a provider took without saving a forecast goes to another provider first. `sp_station_weather_due` stays
  for current-conditions providers and single-station runs. Used by the weather services since C# 11.2.0 and Java 2.1.0;
  older versions ignore it. Tests: `unit_test@EnvdataWeather.sql` 11-16, failing before the change. Local run with 7,055
  stations and three simultaneous sessions: 2,700 different stations a day, no forecast older than 3 days.

- 2026-12-28: **New "Used by" text for CTRL `envdata` and `envmap`** in the database size rows. The seed script also moves
  the old start text on existing rows. Applied to CTRL envionx and production.

- 2026-12-28: **Database sizes for the stats page.** `dbo.DatabaseSize`, `sp_database_size_report` and
  `fn_database_size_list` (tab "Databases and sizes" of `stats/Default.aspx`). `mssql/deploy_database_size.sql` applies
  them to a live database; run on CTRL envionx and production.

- 2026-12-26: **`dbo.sp_fish_habitat_save`: an editor without a `Users` row is recorded as an empty name, not NULL**, as the
  original `TFishEditor` save does (caller: aspcore `NativeFishHabitatCommands`). Test: `unit_test@FishHabitat.sql` 10,
  failing before the fix. Applied to production 2026-12-26 (the whole procedure, which was not there before).

- 2026-12-24: **New MySQL database `historical` on CTRL mysql-local: 34-year archive of `envdata` water and weather.**
  `mysql/historical/script01_createTable.sql`: `station`, `water_reading` (monthly partitions to 2061), `water_reading_day`,
  `weather_day`, `station_pressure_day`, `sync_log`, all keyed by `mli`. One way: `sp_sync_envdata` upserts and never deletes;
  events copy the last 3 days hourly and everything `envdata` holds daily at 08:30. Not binlogged, so it stays on CTRL.
  Table files are in `V:\db\mysql\historical` (mounted in `mysql-local`, listed in `--innodb-directories`).

- 2026-12-24: **Deleted water-body comments are removed after 30 days (envfish-droid P4-05). Applied to production
  2026-12-29.**
  New column `lake_comment.lake_comment_deleted_utc`, set by `sp_lake_comment_delete` and by `sp_content_report_decide`,
  which keeps an earlier time. New `sp_lake_comment_purge(@olderThanDays = 30, @deleted OUTPUT)`: a deleted comment without
  a time starts its days now, older ones are deleted, and waiting reports of a comment that is gone are closed (status 1,
  `decided_by` NULL). Called by docapi 1.70.0 `DeletedCommentPurger`, so this goes first. Test:
  `unit_test@LakeCommentPurge.sql` (6, failing before the change).

- 2026-12-22: **envmap `lake_depth`: Utah re-checked, nothing new loaded.** Utah Lake (UTLAKE) and Bear Lake (BLCMP) were already loaded.
  Twenty-five more ArcGIS Hub searches by reservoir (Flaming Gorge, Strawberry, Deer Creek, Jordanelle, Utah Lake, Sevier Bridge,
  Starvation, Scofield, Echo, Pineview, Willard Bay, Fish Lake, Panguitch, Quail Creek, East Canyon, Hyrum, Yuba, Steinaker, Red Fleet,
  Huntington), the Division of Wildlife Resources and Great Salt Lake found no new depth layer. Held back as before: the BYU Great
  Salt Lake layers (GSLSBathy 598 lines, GSLNBathy 293) and the newly seen Farmington Bay layer (`FarmBayBathy`, 81 lines, also
  copied in BYU-Idaho's `SL_Contour_lines_WFL1`), all 5 ft ELEVATION contours whose depth would depend on the lake level, which
  swings; Lake Powell elevation contours (UPlan) and Esri topobathy rasters, no stated water level. East Canyon returned only a
  wastewater permitting project (stream reaches, outfalls, a facility). No rows written, loader unchanged, table stays at 712,245
  rows on 35 sources. See the earlier Utah entries. `doc/lake_depth.md` unchanged.

- 2026-12-22: **envmap `lake_depth`: Montana re-checked, nothing new loaded.** Twenty-three more ArcGIS Hub searches by lake and agency
  (Flathead, Fort Peck, Canyon Ferry, Hungry Horse, Koocanusa, Holter, Tiber, Whitefish, McDonald, Georgetown, Noxon Rapids, Bighorn,
  Helena, Ennis, Clark Canyon, Seeley, Swan, Bowdoin, FWP, Glacier, Yellowstone) returned only layers already examined: the State
  Library `lakesBathymetry` layer, its view layer and the Flathead Lake Biological Station Flathead layer (523 lines), all covered by
  MTFWP, and Logging Lake (GLACLOG). The rest were unrelated (Grand Canyon flow models, Yosemite and Smoky Mountains park layers,
  place names). The large reservoirs (Fort Peck, Canyon Ferry, Hungry Horse) are federal; no public layer found. No rows written,
  loader unchanged, table stays at 712,245 rows on 35 sources. See the earlier Montana entries. `doc/lake_depth.md` unchanged.

- 2026-12-22: **envmap `lake_depth`: Wyoming re-checked, still nothing loaded.** Twenty-two more ArcGIS Hub searches by reservoir and
  agency (Jackson, Yellowstone, Flaming Gorge, Boysen, Pathfinder, Glendo, Fremont, Bighorn, Seminoe, Buffalo Bill, Keyhole, Grassy,
  Alcova, Ocean Lake, Grand Teton lakes, Wind River, WGFD, Water Development Office) found no depth layer. Hits were Wyoming layers
  without contours (Green River Basin lakes, major streams and waterbodies, oil and gas project maps) plus Florida, Alaska and wildlife
  refuge layers. One hit, `tycoon_contours3ft`, is Tycoon Lake in Ohio (9 lines, 3 ft spacing), already loaded under OHDOW. No rows
  written, loader unchanged, table stays at 712,245 rows on 35 sources. See the earlier Wyoming entry. `doc/lake_depth.md` unchanged
  (Wyoming is already listed).

- 2026-12-22: **envmap `lake_depth`: Idaho re-checked, still nothing loaded.** Twenty-two more ArcGIS Hub searches by lake and agency
  (Pend Oreille, Priest, Coeur d'Alene, Payette, Cascade, Dworshak, American Falls, Palisades, Lowell, Anderson Ranch, Bear Lake,
  Redfish, Henrys, Hayden, Spirit, Walcott, Sawtooth, IDFG, IDWR) found no depth layer. Hits were a FEMA floodplain layer, Florida
  lake vegetation layers, Idaho State University water layers, wildlife refuge layers and Kettle Falls (already KETTLEF). The
  International Joint Commission "Kootenay CEC 1M Lakes" layer was opened: 17 lake outlines from the 1:10,000,000 North American
  Atlas, no depths. The Idaho half of Bear Lake is covered by BLCMP. No rows written, loader unchanged, table stays at 712,245 rows on
  35 sources. See the earlier Idaho entry. `doc/lake_depth.md` unchanged (Idaho is already listed).

- 2026-12-22: **envmap `lake_depth`: Washington re-checked, Lake Stevens loaded live.** Twenty-three more ArcGIS Hub searches by lake and
  county (Whatcom, Sammamish, Washington, Chelan, Banks, Roosevelt, Wenatchee, Cle Elum, Stevens, Samish, Snohomish / Thurston /
  Spokane / Mason / Pierce / Clark counties, Ozette, Crescent, Ross, Tapps, WDFW) found nothing new except the City of Lake Stevens
  service `Lake_Stevens` (services.arcgis.com/gr7sYYW0YAciUIIG) layer 2 "Stevens Bathymetry": 20 lines, EPSG 2285, `DEPTH` 0-150 in
  10 steps (`NEG_CONTOU` is the same, negated), unit not stated so FEET ASSUMED (feet projection, matches the lake's maximum of about
  150 ft); no loaded source overlapped it. `load/lake_depth_load.py` gained `lkstev`: name `Lake Stevens`, ref `LAKESTEVENS`, state WA,
  no year; id = sha1(OBJECTID | DEPTH | shape). Tested in a throwaway database (20 rows, 0-45.72 m, 0 invalid, shoreline 11.7 km
  falling to 2.7 km at 150 ft, reload idempotent), then applied with the binary log on: LKSTEV 20 rows, depth sum 426.72 m; droplet
  listing matches mysql-local exactly, replication clean. Table total 712,245 rows on 35 sources (US 327,797). The other layers of
  that service (monitoring sites, hazard buoys, lake boundary) are not depth data; the other hits repeat ECYWA or KETTLEF.
  `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Oregon re-checked, nothing new loaded.** Crater Lake was already loaded as CRLA. Eighteen more
  ArcGIS Hub searches by lake (Waldo, Wallowa, Diamond, Odell, Upper Klamath, Lake Billy Chinook, Owyhee, Hells Canyon, Lost Creek,
  Paulina, East Lake, Suttle, Olallie, Detroit, Fall Creek) and general Oregon / ODFW terms returned nothing relevant: zoning layers,
  the NOAA bathymetry index (coastal and ocean), and a Klamath redband trout survey layer without depth. Several of these lakes have
  printed depth maps, none as a public layer; the Columbia, Snake and Owyhee reservoirs are run by federal agencies and utilities
  whose survey data did not show up. No rows written, loader unchanged, table stays at 712,225 rows on 34 sources. See the earlier
  Oregon entry. `doc/lake_depth.md` unchanged (Oregon is already covered by CRLA).

- 2026-12-22: **envmap `lake_depth`: Nevada re-checked, still nothing loaded.** Fourteen more ArcGIS Hub searches by reservoir and
  agency (Lake Mead, Mohave, Lahontan, Rye Patch, Wild Horse, Topaz, Tahoe, Walker, Pyramid, Ruby, Echo Canyon, Comins, NDOW)
  returned nothing for Nevada; the only hits were the Tahoe shoreline-analysis layer already rejected and layers from Florida and
  Australia. The USGS inland waters catalogue page returned nothing this session, so the earlier leads stand unchanged: a USGS Lake
  Tahoe bathymetry layer and the Pyramid / Walker lake elevation-model data release (single-lake rasters or polygons that would need
  contouring), neither opened nor downloaded. Lake Mead and Lake Mohave (Reclamation / National Park Service): no public layer
  found. No rows written, loader unchanged, table stays at 712,225 rows on 34 sources. See the earlier Nevada entry.
  `doc/lake_depth.md` unchanged (Nevada is already listed).

- 2026-12-22: **envmap `lake_depth`: California re-checked, nothing new loaded.** Salton Sea was already loaded as SALTN. Eighteen
  ArcGIS Hub searches (California lake and reservoir bathymetry, Tahoe, Clear Lake, Shasta, Folsom, Mono Lake, Berryessa, Oroville,
  Almanor, Isabella, Pyramid, Casitas, Big Bear, Elsinore, CDFW, DWR) returned only the CDFW Region 6 Salton Sea 5 ft contours
  (the SALTN layer) plus San Francisco and Suisun Bay survey layers (tidal water, not lakes), Yosemite park layers and a Salton Sea
  restoration-alternative map. Lake Tahoe gave only shoreline analysis layers, as in the Nevada check. The large reservoirs (Shasta,
  Oroville, Folsom) are run by DWR or Reclamation, who may hold surveys; none public as a layer. No rows written, loader unchanged,
  table stays at 712,225 rows on 34 sources. `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Arizona re-checked, Lake Pleasant loaded live.** Fifteen more ArcGIS Hub searches (Roosevelt, Saguaro,
  Canyon, Apache, Bartlett, Mohave, Havasu, Pleasant, Mead, San Carlos, AZGFD) found no depth layer except Maricopa County Enterprise
  GIS's Lake Pleasant series (services.arcgis.com/ykpntM6e3tHvzKRJ): lake-surface polygons at eight water levels, one layer each
  (lake_pleasant_1600, Lake_Pleasant_1625, lake_pleasant_1635, Lake_Pleasant_1650, Lake_Pleasant_1675, Lake_Pleasant_1680, lake1690,
  lake1700; EPSG 3857; no metadata, the elevation is only in the layer name; areas grow from 3,625 to 9,743 acres). Each polygon's
  boundary is the shoreline at that level, so it is stored as a LINE at depth = 1,700 ft minus the elevation (ASSUMED reference: the
  1,700 ft layer, full pool is about 1,702 ft). `load/lake_depth_load.py` gained `lkpleas`: 1600/1625/1635/1650/1675/1680/1690/1700 ft ->
  100/75/65/50/25/20/10/0 ft (I first listed the 1,635 ft level as 35 ft, a slip; it is 65 ft); island and pond rings kept
  (MultiLineString); name `Lake Pleasant`, ref `LAKEPLEASANT`, state AZ, no year; id = sha1(elevation | shape). Tested in a throwaway
  database (10 rows, 0-30.48 m, 0 invalid, shoreline 220.8 km at 0 ft falling to 127.4 km at 100 ft, reload idempotent), then
  applied with the binary log on: LKPLEAS 10 rows, depth sum 155.45 m; droplet listing matches mysql-local exactly, replication
  clean. Table total 712,225 rows on 34 sources (US 327,777). Lake Havasu returned only cyanobacteria maps; no depth layer for the
  other lakes. `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Colorado re-checked, still nothing loaded.** Sixteen more ArcGIS Hub searches by reservoir and
  agency (Blue Mesa, Horsetooth, Dillon, Chatfield, Granby, Grand Lake, Navajo, Pueblo, Carter, Boulder, CPW fishing lake
  contours, Colorado bathymetric contours) returned nothing for Colorado; the only hits were Austin (Texas) bathymetry, Lake Powell
  and layers already loaded or rejected. Water districts, Reclamation and the Army Corps of Engineers may hold data on several of
  these reservoirs, none public as a layer; the USGS single-reservoir surveys are reports. No rows written, loader unchanged, table
  stays at 712,215 rows on 33 sources. See the earlier Colorado entry. `doc/lake_depth.md` unchanged (Colorado is already listed).

- 2026-12-22: **envmap `lake_depth`: Utah re-checked, Bear Lake loaded live.** Utah Lake was already loaded as UTLAKE. New source:
  Utah DNR Online Maps `BLCMP_Hydrology` layer 2 "Bathymetry (5 meters)" (Bear Lake Comprehensive Management Plan viewer,
  services.arcgis.com/ZzrwjTRez6FJiOq4, 55 lines, EPSG 26912). `DEPTH_M_` is negative metres (-10 ... -60 in 5 m steps) and the
  layer's own `Depth_ft` agrees (32.8 ft for the 10 m line), so nothing is assumed; the deepest 60 m fits the known maximum of about
  63 m; the reference level is the lake's high level (`Elev_UP_L_ft`, about 5,923 ft). `load/lake_depth_load.py` gained `blcmp`:
  name `Bear Lake`, ref `BEARLAKE`, state UT (the lake straddles the Idaho line; the layer is Utah's), no year; id = sha1(OBJECTID |
  CONTOUR | shape). Tested in a throwaway database (55 rows, 10-60 m, 11 levels, 0 invalid, at 41.85-42.00 N, no other source
  overlaps, reload idempotent), then applied with the binary log on: BLCMP 55 rows, depth sum 1,380 m; droplet listing matches
  mysql-local exactly, replication clean. Table total 712,215 rows on 33 sources (US 327,767). Seen and NOT loaded: Great Salt Lake
  (Brigham Young University GSLSBathy 598 lines and GSLNBathy 293 lines, 5 ft ELEVATION contours; the lake level swings by feet, so
  depth would be a guess, the same reason as the earlier Great Salt Lake polygons) and Lake Powell (UPlan Map Center, 16,179
  elevation contours, no stated water level). `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Wyoming checked, nothing loaded.** ArcGIS Hub searches (Wyoming lake bathymetry, WGFD, Jackson
  Lake, Yellowstone Lake, Flaming Gorge, Boysen, reservoir depth) returned nothing relevant (floodplain, hydrography and land-use
  layers only). The Wyoming Game and Fish geospatial data page never mentions depth, bathymetry or contours, and a search of the
  WGFD open data portal with the Hub API returned nothing (that search path may not reach every layer there). The State Water
  Plan lakes layers are outlines only; the state contour tool gives land elevation contours. A layer from the National Park
  Service (Yellowstone Lake), USGS or Reclamation (Flaming Gorge) is not excluded, none found. No rows written, loader unchanged,
  table stays at 712,160 rows on 32 sources. `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Montana re-checked, Logging Lake (Glacier NP) loaded live.** Montana was already loaded as
  MTFWP (25,511 lines, 704 lakes, Montana FWP lakes bathymetry layer). Found and NOT loaded because they repeat it: the Montana
  State Library `lakesBathymetry` (24,430 lines) and its view layer (25,597, with the same LLID / LAKENAME / AGENCY fields; the 86
  lines more than loaded are probably later edits and zero-length lines), and the Flathead Lake Biological Station layer (523
  lines, depths 1-380 ft, the same levels and maximum as the 224 FWP lines already held for Flathead Lake, only split into more
  fragments). The new source: ArcGIS Online "GLAC Logging Lake Bathymetry" (National Park Service, Glacier NP Crown of the
  Continent Research Learning Center citizen science; services1.arcgis.com/fBc8EJBxQRMcHlei, layer 1, 13 polygons, EPSG 3857).
  `load/lake_depth_load.py` gained `glaclog`: `DepthFt` 0, 20 ... 198 plus 96, read as feet, stored as `area` rows, name
  `Logging Lake`, state MT, no year. MY FIRST READING WAS WRONG: I called the polygons nested (each deeper one inside the shallower
  one, like BCFISH / AKADFG) because my check unioned the rings and so filled the holes; with the holes counted they are DISJOINT
  depth zones (12 of 13 have a hole, only the 198 ft core has none; together they cover 4.53 km2, the whole lake), the same shape
  as PADCNR, so `depth_to_m` stays NULL and DepthFt is probably each zone's shallow edge; two zones carry 80 ft and one 96 ft
  (separate pockets). Tested in a throwaway database (13 rows, 0-60.35 m, 0 invalid, reload idempotent), then applied with the
  binary log on: GLACLOG 13 rows, depth sum 388.31 m; droplet listing matches mysql-local exactly, replication clean. Table
  total 712,160 rows on 32 sources (US 327,712, area 2,098). `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Idaho checked, nothing loaded.** ArcGIS Hub searches (Idaho lake bathymetry, IDFG, Lake Pend
  Oreille, Priest Lake, Coeur d'Alene, Lake Lowell, reservoir bathymetry) returned nothing relevant (only floodplain, wetland and
  Washington Ecology layers). Lake Pend Oreille: USGS Scientific Investigations Map 3272 (USGS with IDFG, 2013, kokanee spawning
  habitat) offers only a PDF report (8.3 MB), no GIS files; the 1996 USGS bathymetric map is a printed map in library catalogues.
  No Priest Lake or Coeur d'Alene dataset found. IDFG or the USGS Idaho Water Science Center may hold digital files, not public.
  No rows written, loader unchanged, table stays at 712,147 rows on 31 sources. `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Washington re-checked, Lake Roosevelt (Kettle Falls) loaded live.** Washington was already
  loaded as ECYWA (2,776 Ecology lines, 210 lakes). Found and NOT loaded: Grant County "Bathymetry_Lakes" (287 lines on 20 lakes
  such as Moses, Park, Soap, Soda and the Goose lakes), whose per-lake counts match the ECYWA rows already held, so it is the same
  data; and Ecology's "Lake Bathymetry Elevation Bands" layer (2,632 polygons derived from the same contours). The new source:
  ArcGIS Online `KettleFalls_Contours` (services2.arcgis.com/TGEC20q86HQAeMS6, 74 lines, EPSG 3857), 5 ft contours from the Bureau
  of Reclamation 2010-11 survey of Franklin D. Roosevelt Reservoir (report SRH-2012-06), clipped by WDFW / the state Recreation and
  Conservation Office to about 1 km around the Kettle Falls Marina for an invasive-species exercise. `load/lake_depth_load.py` gained
  `kettlef`: depth = the layer's own `Depth_1290` (1,290 ft full pool minus the elevation contour); the reservoir level varies by
  tens of feet and the contours are NAVD88, 2.5 ft above the 1,290 project datum (ASSUMPTION, publisher's convention kept); the 22
  lines above full pool (1,295 ft and up) skipped, the 1,290 line is depth 0. Name `Lake Roosevelt`, ref `ROOSEVELT`, state WA,
  year 2011; id = sha1(Id | shape). Tested in a throwaway database (52 rows, 0-41.15 m, 28 levels, 0 invalid, 6 multi-part, at
  48.595-48.601 N, reload idempotent), then applied with the binary log on: KETTLEF 52 rows, depth sum 1,345.69 m; droplet
  listing matches mysql-local exactly, replication clean. Table total 712,147 rows on 31 sources (US 327,699). The Browser pane
  was unavailable this turn, so the ArcGIS Hub searches ran with curl. `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Oregon checked, Crater Lake loaded live.** No statewide or ODFW depth layer: ArcGIS Hub
  searches (Oregon bathymetry, ODFW, Detroit Lake, reservoir depth) returned only marine and unrelated layers, and the state's
  lake pages are fish-habitat layers. One real source: USGS Data Series 366 `con5m.zip`
  (pubs.usgs.gov/ds/366/data/con5m.zip, 2.25 MB, confirmed on the data catalog page), the 5 m isobaths of Crater Lake made with
  ESRI latticecontour from the 2000 multibeam survey (USGS DDS-72, with the National Park Service and UNH CCOM). Downloaded with
  the user's yes into `F:\depth\craterlake`; 12,526 lines, UTM zone 10 WGS84 metres; `CONTOUR` = -5 ... -590. `load/lake_depth_load.py`
  gained `crla`: depth = -CONTOUR (metres stated by the metadata; the zero is taken as the lake surface, which the metadata does
  not state; the deepest 590 m fits the known maximum of about 594 m); reprojected with pyproj, simplified at the usual
  0.00002 degrees (252,603 vertices became 146,077); 19 zero-length lines skipped. Name `Crater Lake`, ref `CRATERLAKE`, state
  OR, year 2000; id = sha1(ALLCON5M_ | shape). Tested in a throwaway database (12,507 rows, 5-590 m, 118 levels, 0 invalid, on
  the lake at 42.90-42.98 N, reload idempotent), then applied with the binary log on: CRLA 12,507 rows, depth sum 3,193,955 m;
  the droplet listing matches mysql-local exactly, replication clean. Table total 712,095 rows on 30 sources (US 327,647).
  `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Nevada checked, nothing loaded.** ArcGIS Hub searches (Nevada lake bathymetry, NDOW, Lake
  Mead, Lake Tahoe, Pyramid, Walker, Lahontan) returned nothing usable: Tahoe gave only land elevation contours and shoreline
  layers; the TRPA "Tahoe Contours" dataset has just two lake-level lines (6,219 and 6,210 ft), not depth contours; NDOW's
  Fishable Waters layer lists waters with no depth. USGS has a Lake Tahoe bathymetry layer (coastal map catalog) and a data
  release of topobathymetric elevation models for Pyramid and Walker lakes: single-lake rasters / polygons that would need
  contouring, not opened or downloaded. No rows written, loader unchanged, table stays at 699,588 rows on 29 sources.
  `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Arizona checked, nothing loaded.** ArcGIS Hub searches (Arizona lake bathymetry, AZGFD
  contours, Roosevelt Lake, Saguaro Lake, reservoir depth contours) returned only the Lake Powell elevation contours (already
  seen, not loaded) and unrelated layers (a University of Arizona depth-to-bedrock layer, a Reclamation contour layer for Kettle
  Falls in Washington). Arizona Game and Fish's Recreational Access Arizona map has access, game management units and water
  catchments but no depth contours; Roosevelt Lake depth maps exist only as vendor paper maps. A layer held by Reclamation, Salt
  River Project or a county is not excluded. No rows written, loader unchanged, table stays at 699,588 rows on 29 sources.
  `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Georgia (GADNR public fishing areas) loaded live.**
  `load/lake_depth_load.py` gained `gadnr`: the Georgia DNR Wildlife Resources Division ArcGIS Online layer `PFA_Bathymetry`
  (services6.arcgis.com/9QlSLDqa0P1cHLhu, layer 0, 201 lines, EPSG 3857, "bathymetry depth data for several state Public Fishing
  Areas in Georgia"), found by an ArcGIS Hub search. Fields are only `Depth` and lengths: no lake name or number, so
  `depth_lake_name` and `depth_lake_ref` are NULL, no year. The unit is not stated; FEET is assumed (values look like whole feet
  or whole metres converted to feet: 1.7, 3.3, 6.6, 9.9 ...; deepest 28). Four lines are stored as -3 (sign dropped, as for
  Indiana) and 8 as 0 (shoreline). Positions 30.81-32.39 N, -84.77 to -83.13 W (south Georgia). Tested in a throwaway database
  (201 rows, 0 invalid, 10 multi-part, 0-8.53 m, reload idempotent), then applied with the binary log on: GADNR 201 rows,
  depth sum 517.72 m; the droplet listing matches mysql-local exactly, replication clean. Table total 699,588 rows on 29
  sources (US 315,140). The large Georgia reservoirs (Lanier etc.) have no public contour layer; only a USGS release for Randy
  Poynter Lake and a paid vendor turned up. `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Colorado checked, nothing loaded.** The Colorado GIS hub (geodata.colorado.gov) and the CPW
  hub (geodata-cpw.hub.arcgis.com) have no bathymetry, lake depth or reservoir contour layer; ArcGIS Hub searches (Colorado
  reservoir bathymetry, Blue Mesa, CPW depth) returned only the Lake Powell elevation contours (Utah and Arizona, already seen
  and not loaded). The USGS Colorado Water Science Center has surveys of single reservoirs (Clear Creek, Totten, Groundhog) as
  reports and data releases, not a statewide layer. A layer held by a water district or Reclamation (Blue Mesa, Navajo) is not
  excluded. No rows written, loader unchanged, table stays at 699,387 rows on 28 sources. `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Texas pilot (TWDB, 3 reservoirs) loaded live.**
  `load/lake_depth_load.py` gained `twdb`: the Texas Water Development Board publishes a `Shapefiles.zip` per reservoir
  survey on twdb.texas.gov (121 reservoirs have one, 115 with a contour-line shapefile; no REST service; about 25.8 GB of
  zips in all, about 12 GB compressed for the contour files). The server allows HTTP range requests, so only the needed
  members were fetched from inside the zips (zip central directory read first). Pilot: Lake Aquilla (2014), Lake Waxahachie
  (2020), Inks Lake (2021). First attempt used the wrong files: the `<pool>ftcont` files (for example
  `Aquilla14_537p5ftcont`) hold ONE contour at the conservation pool elevation (the shoreline outline), not depth contours;
  the depth contours are the separate `...1ftcont` files (43.8, 11.2 and 22.8 MB compressed here; Belton's is 290 MB). The
  outlines are kept as the source of the pool elevation: depth = pool elevation - `Contour` (feet above sea level, 1 ft
  interval, State Plane feet from each `.prj`, reprojected with pyproj), so NO water level is assumed (unlike SALTN and
  UTLAKE); the top contour of each file equals the pool elevation (537.5, 531.5 and 888 ft). Lines above the pool are
  skipped (258 Aquilla lines at 538 ft) and the pool contour itself is depth 0 (517 Inks lines). Name = the reservoir,
  reference = the TWDB folder key, `depth_year` = the survey year (the first source with years besides the agency layers),
  state TX; source id = sha1(key | contour | shape). The loader reads the downloaded files from `F:\depth\twdb\cont` and has a
  `TWDB` table of the three lakes. About 10 million source vertices became about 90,000 after the usual 2 m simplification.
  Tested in a throwaway database (0 invalid shapes, positions on each lake, deepest 37.5, 48.5 and 62 ft, reload
  idempotent), then applied with the binary log on: TWDB 2,191 rows (693 + 240 + 1,258; depth sum 7,433.09 m); the droplet's
  per-source listing matches mysql-local exactly, replication clean. Table total 699,387 rows on 28 sources (US 314,939).
  Going on to all 115 reservoirs would be a separate, larger job (about 12 GB download, the pool elevation read per
  reservoir from its outline file, a file choice per reservoir because the names differ); a rough guess is 100,000 to
  300,000 rows. `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Utah Lake loaded live.**
  `load/lake_depth_load.py` gained `utlake` ("Utah Lake Contours", feature service UtahLakeBathymetry on services2.arcgis.com,
  Mountainland Association of Governments, 239 lines, EPSG 26912; contours made from a Utah County lake DEM, so a regional
  planning agency product and not a lake survey). The layer has `Contour` as an ELEVATION in feet above sea level (4,477 to
  4,485, 1 ft interval) and states no water level. Depth is therefore DERIVED with an ASSUMED water surface of 4,489 ft
  (`UTLAKE_SURFACE_FT`, the lake's usual compromise level): depth_ft = 4,489 - Contour, giving 4 to 12 ft against a known
  maximum of about 14 ft. Support for the assumption, not proof: the 4 ft contours total about 118 km, close to the lake's
  shoreline, and the deepest derived value is near the known maximum. The 4,485 contour (150 fragmented lines) could be a
  shoreline cut of the DEM, in which case every depth is about 4 ft too deep. Name "Utah Lake", reference `UTAHLAKE`, state
  UT, no year; source id = sha1(OBJECTID | shape). Tested in a throwaway database (0 invalid shapes, positions 40.06-40.36 N
  and 111.91-111.74 W, reload idempotent), then applied with the binary log on: UTLAKE 239 rows (depth sum 350.15 m); the
  droplet's per-source listing matches mysql-local exactly, replication clean. Table total 697,196 rows on 27 sources (US
  312,748). Also seen and NOT loaded: Utah DNR "Great Salt Lake lakebed contours" (130 polygons by elevation from LiDAR, a 2020
  university capstone; the lake level swings by feet, so depth is not well defined) and UPlan Map Center "Lake Powell
  Bathymetry Elevation Contours" (16,179 lines made in 2021 from a USGS DEM; the level of the DEM is unknown and the reservoir
  level varies widely). Either could be loaded if their water levels are supplied. `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Salton Sea (California) loaded live; Tennessee re-checked.**
  `load/lake_depth_load.py` gained `saltn` (California Department of Fish and Wildlife, Region 6 Salton Sea Program,
  "Bathymetric Contours (5 foot) - Salton Sea [ds386]", feature service biosds386_fnu on services2.arcgis.com, 905 lines, EPSG
  3857; chosen after a scan of ArcGIS Hub for ready-made contour layers in the states without rows; Utah Lake and Lake Powell
  contours were also seen, not loaded). The isolines come from Bureau of Reclamation soundings, generalized and hand-smoothed.
  The layer has NO depth field (its description says depth was assigned): only `ELEVATION` / `CONTOUR` in feet relative to sea
  level (-225 to -275; -9999 on the 723 shoreline arcs, `SHORE` = 'Y'). Depth is therefore DERIVED with an ASSUMED survey water
  surface of -227 ft (`SALTN_SURFACE_FT`): depth_ft = -227 - elevation, giving 3 to 48 ft against the lake's known maximum of
  about 51 ft; the 19 lines at -225 ft lie above that surface and are skipped as land; the shoreline arcs are depth 0. The lake
  has since fallen, so these are historical depths. Name "Salton Sea", reference `SALTON`, state CA, no year; source id =
  sha1(OBJECTID | shape). Tested in a throwaway database (0 invalid shapes, positions 33.09-33.53 N and 116.09-115.59 W, reload
  idempotent), then applied with the binary log on: SALTN 886 rows (depth sum 1,375.84 m); the droplet's per-source listing
  matches mysql-local exactly, replication clean. Table total 696,957 rows on 26 sources (US 312,509). Tennessee was
  re-checked: the TWRA layer is unchanged at 541 lines on four lakes, the Hub shows no other Tennessee layer, and no public TVA
  reservoir contours exist (nothing written). `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Kentucky checked, nothing loaded.** The state ArcGIS server (kygisserver.ky.gov, about 200
  map services) has no bathymetry or depth layer: its water layers are NHD waterbody outlines and streams, regulated dams, water
  utilities and the KDFWR access sites. ArcGIS Hub searches returned no Kentucky layers. The USGS bathymetry for single lakes
  (Buckhorn Lake 2023, Bourbon Lake 2018) is XYZ point files, not contours, and contouring them would be derived data. No
  public KDFWR depth layer was found. A layer held outside these services (for example by a reservoir operator) is not
  excluded. Also re-checked and skipped at the user's request: Maine (only depth points and scanned maps, as before). No rows
  written, loader unchanged, table stays at 696,071 rows on 25 sources. `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: West Virginia public fishing lakes loaded live.**
  `load/lake_depth_load.py` gained `wvdnr` ("West Virginia Public Fishing Lake Contours", layer 9 of an ArcGIS Online feature
  service on services9.arcgis.com, 53,244 lines on 72 lakes and reservoirs, EPSG 26917; found through the ArcGIS Hub
  catalogue while checking Virginia). The layer's metadata names no publisher (it looks like West Virginia DNR public
  fishing lake surveys but that is not confirmed) and states no unit: `Contour` (1 and up, no shoreline lines) is read as
  FEET, an ASSUMPTION backed only by the deepest lakes (Summersville 262, Jennings Randolph 224, R.D. Bailey 140), plausible in
  feet and impossible in metres. `LakeName` -> `depth_lake_name`; no lake number, no year; source id = sha1(lake | contour |
  shape). Tested in a throwaway database (0 invalid shapes, positions 37.26-40.55 N and 82.42-78.15 W, reload idempotent), then
  applied with the binary log on: 53,240 rows kept (4 zero-length lines skipped, none collapsed by the unique key), WVDNR depth
  sum 366,203.42 m; the droplet's per-source listing matches mysql-local exactly, replication clean. Table total 696,071 rows
  on 25 sources (US 311,623). `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Virginia checked, nothing loaded.** The DWR ArcGIS server (Public, HUB_Layers,
  Shoreline_Data, Projects, VAFWIS folders) has no bathymetry or depth layer; its DWR_Public_Fishing_Lakes layer is shoreline
  polygons only. The VGIN services (base layers, downloads, local submittals) have none either, ArcGIS Hub searches returned no
  Virginia layers, and the Library of Congress reservoir bathymetric maps (Smith Mountain Lake, Lake Anna) are scans. A layer
  held by a reservoir owner (a utility or city) is not excluded. The Hub search did list a "West Virginia Public Fishing Lake
  Contours" layer, not opened. No rows written, loader unchanged, table stays at 642,831 rows on 24 sources.
  `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Delaware public ponds loaded live.**
  `load/lake_depth_load.py` gained `dnrec` (DNREC Division of Fish and Wildlife "State of Delaware Pond Maps for public
  fishing", layer 5 "Bathymetry" of the Hydrology/DE_Public_Ponds MapServer on enterprise.firstmap.delaware.gov, 769 lines on
  25 ponds, EPSG 3857; the server answered 500 at the first page size and the loader halved it). `LABEL` is the contour
  depth; the layer states no unit, so FEET is an ASSUMPTION (the labels run from 1 to about 1 above each pond's `MAXDEPTH` of
  4 to 10 in layer 7 "Ponds", whose areas are in acres). `POND` is a short name; `DNREC_NAMES` maps it to the full name of layer
  7 where certain ("Concord Depth" -> Concord Pond, "Ingram" -> Ingrams Pond ...); "McCauley" is kept as given because layer 7
  has only McColley Pond. One line with no pond or label is skipped; the 51 sounding points (layer 0) are not loaded (the table
  has no point kind). No lake number, no year; source id = sha1(pond | label | shape). Tested in a throwaway database (0
  invalid shapes, positions 38.51-39.63 N and 75.74-75.29 W, reload idempotent), then applied with the binary log on: 768 lines
  read, 8 identical Raccoon Pond lines collapsed by the unique key, DNREC 760 rows (depth sum 843.45 m); the droplet's
  per-source listing matches mysql-local exactly, replication clean. Table total 642,831 rows on 24 sources (US 258,383).
  `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Nunavut checked, nothing loaded.** ArcGIS Hub searches for Nunavut bathymetry, lake depth
  and Baker Lake returned no Nunavut layers, and a web search found no Government of Nunavut lake depth dataset (the only
  Nunavut hit was a GEBCO seafloor contour shapefile for Frobisher Bay). The Nunavut government's own data pages were not
  opened, so a layer held only there, or a federal survey of a single lake, is not excluded. No rows written, loader
  unchanged, table stays at 642,071 rows on 23 sources. `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Northwest Territories checked, nothing loaded.** ArcGIS Hub searches for NWT bathymetry,
  Great Slave Lake, Great Bear Lake and Yellowknife depths returned no NWT layers, and a web search found no NWT government
  depth dataset (only the 1:1,000,000 land contours of the 2002 NWT digital atlas). The NWT Centre for Geomatics site was not
  opened directly, so a layer held only there, or a Canadian Hydrographic Service chart, is not excluded. No rows written,
  loader unchanged, table stays at 642,071 rows on 23 sources. `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Yukon checked, nothing loaded.** A Yukon Environment document on open.yukon.ca says the
  Yukon bathymetry maps (1970s-80s surveys, contours hand-interpolated from as few as a dozen points) were removed from
  distribution for poor accuracy; Carleton's GIS library lists Yukon lake bathymetry as scanned maps only; GeoYukon
  Waterbodies - 1M is an outline with no depths. The open data portal's own search returned a 404 from the browser, so a
  current layer there is not excluded. No rows written, loader unchanged, table stays at 642,071 rows on 23 sources.
  `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Prince Edward Island checked, nothing loaded.** The ArcGIS Hub search for PEI
  bathymetry, pond bathymetry and lake depth returned no PEI layers; the province's published contour layers (2 m and 10 m)
  are land elevation. The provincial open data portal could not be opened from the browser, so a layer held only there is
  not excluded. Labrador was covered by the Newfoundland and Labrador check. No rows written, loader unchanged, table stays
  at 642,071 rows on 23 sources. `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Newfoundland and Labrador checked, nothing loaded.** The province's FFA GeoHub has no
  bathymetry, lake depth or pond depth layer (its FAL Land Cover layer has lake and pond shorelines only). The bathymetry
  that exists is offshore (federal Newfoundland-Labrador shelves compilation, CPAWS-NL layer). Pond surveys exist only as
  single reports or papers (Five Mile Pond West 1973, Tipping's Pond), not contour files. A layer held outside GeoHub (for
  example by the Inland Fish and Wildlife Division) cannot be fully excluded. No rows written, loader unchanged, table stays
  at 642,071 rows on 23 sources. `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Rhode Island and Maine checked, nothing loaded.** Rhode Island: RIDEM publishes
  pond bathymetry only as PDFs, its Topo_Contours layer is land elevation, and the RIGIS server returned no service listing,
  so a hidden layer cannot be fully excluded. Maine: the MaineDEP Lakes Data MapServer (layer 2 "Depth Points") has 147,755
  sounding points (DEPTHM, DEPTHF, MIDAS) digitized from IFW depth maps, which are per-lake scanned PDFs; these are points,
  not contours, and `lake_depth` has only `line` and `area` kinds, so they were skipped (a point kind would need a schema
  decision). No rows written, loader unchanged, table stays at 642,071 rows on 23 sources. `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Lake Champlain (approximate contours) loaded live.**
  `load/lake_depth_load.py` gained `champ` ("LakeChamplain_bathymetry_approximated_contours", layer 8 of the
  Bathymetry_Hydrology_WFL1 feature service on ArcGIS Online, publisher account `dcohn_limno`, 7,163 lines, EPSG 3857).
  NOT an agency source: the publisher interpolated the contours from VCGI's Lake Champlain depth points and marks them "for
  illustration only, not for navigation". `Contour` is in FEET at a 1 ft interval; the layer does not state its sign, so the
  reading is an ASSUMPTION: negative values are depth below the lake surface (depth = -Contour, deepest -392 ft = 119.48 m
  off Burlington, matching the lake's roughly 400 ft maximum), 0 is the shoreline (98 lines), and the 1,033 positive lines
  (up to +78 ft) are land above the lake and are skipped. Pages are read in the layer's own EPSG 3857 (asking for
  `outSR=4326` put every line at 0,0 because `layer_crs` reads the layer, not the page). The lake is shared by Vermont, New
  York and Quebec: `depth_country` by the nearest country polygon of `map_zone` as for the Great Lakes (6,102 US, 28 CA),
  `depth_state` NULL; name "Lake Champlain", reference `CHAMPLAIN`, source id the layer's `Id`, no year. Tested in a
  throwaway database (0 invalid shapes, positions on the lake, reload idempotent), then applied with the binary log on:
  CHAMP 6,130 rows (depth sum 150,313.21 m), the droplet's per-source listing matches mysql-local exactly, replication
  clean. Table total 642,071 rows on 23 sources. Also checked and not loaded: New York (no statewide or DEC layer; only
  per-reservoir USGS releases for New York City reservoirs with no contour files) and the rest of Vermont (no layer; VCGI's
  bathymetry is a vector tile layer, not opened). `doc/lake_depth.md` updated.

- 2026-12-22: **envmap `lake_depth`: Massachusetts inland lakes loaded live.**
  `load/lake_depth_load.py` gained `madfw` (MassWildlife / MassGIS "Inland Bathymetry", DFWBATHY_ARC, feature service
  MassWildlife_Inland_Bathymetry layer 0 on arcgisserver.digital.mass.gov, 27,989 lines, EPSG 26986; the shapefile download is
  1 GB, so the service is read; the server returns 500 at large pages and the loader halves the page size). `DEPTH` is
  FEET (documented by MassGIS); 0 marks a shoreline or island (`SHORE` = 1). `NAME` is the name, `PALIS_ID` (Ponds and
  Lakes Information System) the reference, no year. Only lakes and ponds with public access are mapped. The lines are
  mostly tiny 2 to 3 vertex segments, and 8,620 of the 27,989 become exact copies of another line after the 2 m
  simplification (same lake, depth, shoreline flag and shape), so the unique key on (source, source id) keeps 19,369
  rows; nothing is lost on a map. 265 lake references / 264 names, 0 to 33.53 m (Wachusett Reservoir deepest), 740 rows
  at depth 0. Tested in a throwaway database (0 invalid shapes, positions inside Massachusetts, reload idempotent), then
  applied with the binary log on: MADFW 19,369 rows (depth sum 96,348.07 m), mysql-local and the droplet match,
  replication clean. Table total 635,941 rows on 22 sources. `doc/lake_depth.md` updated with the source.

- 2026-12-22: **envmap `lake_depth`: Pennsylvania state park lakes loaded live.**
  `load/lake_depth_load.py` gained `padcnr` (Pennsylvania DCNR "State Park Lakes Depth (Ft)",
  StateParkLakesBathymetryPolygons MapServer layer 0 on maps.dcnr.pa.gov, 980 polygons in 49 state parks, EPSG 3857): state
  park lakes only, not statewide; the Fish and Boat Commission services have no contour layer. `Depth` is FEET (the layer's
  name says so; 0 to 140). The polygons of one lake do not overlap (checked on one park), so each is a depth ZONE (band),
  not a nested all-water-at-least-this-deep slice like BCFISH / AKADFG; the layer does not say whether `Depth` is the zone's
  top edge, bottom edge or width, so rows are `depth_kind` 'area' with `depth_m` = Depth and `depth_to_m` NULL. `PARK_NAME`
  (the state park, not a lake name) is the name, `ICSORG` (DCNR organisation code) the reference, no year. Same polygon
  repair as `akadfg`; 4 polygons skipped as too small or degenerate. Tested in a throwaway database (0 invalid shapes,
  positions inside Pennsylvania, reload idempotent), then applied with the binary log on: PADCNR 976 rows (depth sum
  4,734.88 m), mysql-local and the droplet match, replication clean. Table total 616,572 rows on 21 sources.
  `doc/lake_depth.md` updated with the source and the band rule.

- 2026-12-22: **envmap `lake_depth`: Ohio inland lakes loaded live.**
  `load/lake_depth_load.py` gained `ohdow` (Ohio DNR Division of Wildlife "Lake Bathymetry", DOW_Lakes_Bathymetry
  MapServer layer 0 on gis.ohiodnr.gov, 2,809 contour lines on 134 lakes, EPSG 3857). `DEPTH` is a negative whole number
  (-1 to -110) and the layer states no unit: FEET is assumed. `LAKE_NAME` is the name; `DIV_NUM` is the constant 740 (the
  Division's code), so no lake reference is stored; no shoreline lines (the lake outlines in layer 1 are not loaded), no
  year. Lake Erie is not taken from Ohio's coastal service; NOAAGL already covers it. Tested in a throwaway database
  (0 invalid shapes, positions inside Ohio, reload idempotent), then applied with the binary log on: OHDOW 2,809 rows
  (depth sum 13,897.03 m), mysql-local and the droplet match. After the load the droplet-to-local replica threads of
  channel `envmap` were found stopped with no error (cause unknown); `START REPLICA FOR CHANNEL 'envmap'` was run on
  mysql-local, it caught up (545 s behind to 0) and both threads run. Table total 615,596 rows on 20 sources. Also
  checked and not loaded: New Brunswick (the Contours layer is empty; only depth points and a raster) and Nova Scotia
  (lake maps are PDFs).

- 2026-12-22: **envmap `lake_depth`: Michigan inland lakes loaded live.**
  `load/lake_depth_load.py` gained `midnr` (Michigan DNR Institute for Fisheries Research "Michigan Inland Lake Contours",
  DNRHydrologyOPENDATA FeatureServer layer 1, 25,492 lines, EPSG 3078; 2,166 lake keys / 1,522 names). The layer gives
  `MinDepth` and `MaxDepth` and states no unit: FEET is assumed (0 to 250). Equal values = a contour at that depth;
  different values (9,809 lines) are stored as `depth_m` = the smaller and `depth_to_m` = the larger (the contour lies in
  that range; for lines `depth_to_m` therefore means a range, not a band); a 0 beside a real depth (7,536 lines have
  `MaxDepth` 0) is read as a missing bound, so `depth_m` = the real depth; 1,411 lines are 0 to 0 and stay at depth 0.
  `NewKey` ("30-259") is the lake reference, `Name` (else `GNISName`) the name, `GlobalID` the id, no year (the dates
  are 2025 record dates). Tested in a throwaway database (0 invalid shapes, positions inside Michigan, reload
  idempotent), then applied with the binary log on: MIDNR 25,492 rows (depth sum 142,970.18 m), mysql-local and the
  droplet match, replication clean. Table total 612,787 rows on 19 sources. Saskatchewan and Manitoba were checked and
  not loaded: Saskatchewan's only vector set (Qu'Appelle 2008) is land elevation, Manitoba's contours exist only as
  vector tiles without a depth on each line. `doc/lake_depth.md` updated with the source and the range rule.

- 2026-12-22: **envmap `lake_depth`: Alberta loaded live; `doc/lake_depth.md` written.**
  `load/lake_depth_load.py` gained `abags` (Alberta Geological Survey / AER "Alberta Lake Bathymetry", the hosted feature
  layer behind ags.aer.ca "Lake Bathymetry Data": 3,375 contour lines on 166 lake names, 169 lakes in the dataset, the layer's
  own 10TM NAD83 projection, read as WGS 84 with `outSR=4326`). `CALC_DEP_M` is the depth in metres (the layer's `CONTOUR` is
  the elevation m asl and is not used); `BATHYMETRY_DIG_NUM` ("DIG 2008-0535") is the lake reference; no shoreline lines, no
  year. Open Government Licence - Alberta. Tested in a throwaway database (0 invalid shapes, positions inside Alberta,
  reload idempotent; 1 identical line collapsed), then applied with the binary log on: ABAGS 3,374 rows (depth sum
  34,728.74 m), mysql-local and the droplet match, replication clean. Table total 587,295 rows on 18 sources.
  New `doc/lake_depth.md` describes how the isolines are stored and drawn: columns, line versus area rows, SRID 4326
  latitude-longitude axis order and GeoJSON output, units and assumptions, the bounding-box query, the sources and known limits.

- 2026-12-22: **envmap `lake_depth`: Alaska (50 Anchorage-area lakes) loaded live.**
  `load/lake_depth_load.py` gained `akadfg` (ADF&G "Lake_Bathymetry" MapServer layer 1 on gis.adfg.alaska.gov, 998 depth
  polygons on 50 lakes around Anchorage / JBER, Alaska Albers): a small subset, not statewide. The DNR "LakeBathymetry"
  layer was checked and is points with a maximum depth only, so it is not used. `Depth` is the polygon's depth and the
  layer states no unit: FEET is assumed (0 to 80). Stored as `depth_kind` 'area', `depth_m` = depth, `depth_to_m` NULL
  (open-ended, as BCFISH); `Lake` is the name, no lake number, no year. `line_pages` gained `poly=True` for polygon layers.
  Shapes are snapped to 1e-6 degree and closed by 2e-7 (parts or holes that only touch at a point are invalid in MySQL;
  a shape that would vanish keeps its outline); 11 polygons under about 0.1 m2 are skipped. Tested in a throwaway
  database (0 invalid shapes, reload idempotent), then applied with the binary log on: AKADFG 987 rows (depth sum
  3,228.47 m), mysql-local and the droplet match, replication clean.

- 2026-12-22: **envmap `lake_depth`: Montana loaded live.**
  `load/lake_depth_load.py` gained `mtfwp` (Montana FWP "Lakes Bathymetry" on fwp-gis.mt.gov, hydrography MapServer layer 4,
  25,512 lines of Bureau of Reclamation, FWP and DEQ surveys, EPSG 3857; the server needs pages of 125 lines or fewer).
  `CONTOUR` is the depth and the layer states no unit: FEET is assumed (depths 0 to 450). `TYPE` C/c = contour, S/s/I =
  shore or island shore (stored at depth 0, 2,692 lines); `LLID` is the lake reference, `LAKENAME` the name, id =
  `GLOBALID`, no year (the date fields are record dates). 1 line unusable, 959 lake numbers under 704 names. Tested in a
  throwaway database (0 invalid shapes, reload idempotent), then applied with the binary log on: MTFWP 25,511 rows (depth
  sum 331,192.86 m), mysql-local and the droplet match, replication clean.

- 2026-12-22: **envmap `lake_depth`: Cook County, Illinois loaded live.**
  `load/lake_depth_load.py` gained `cookil` (Cook County GIS "bathmetrySurveyData" MapServer, layer 4 = 1 ft contours,
  60,131 lines on 175 survey lake numbers / 193 names, EPSG 3435). `Depth` is in feet, 0 = shoreline (8,452 lines);
  `lake_id` of the layer is kept as the lake reference, `collection_year` gives the year (2022 to 2026, none NULL).
  Includes river reaches ("DES PLAINES RIVER REACH nn"). The 2 ft layer 0 is not loaded (all its BathIDs are in layer 4)
  and neither is the shoreline layer 1. Tested in a throwaway database (0 invalid shapes, reload idempotent), then applied
  with the binary log on: COOKIL 60,131 rows (depth sum 108,601.54 m), mysql-local and the droplet match, replication clean.

- 2026-12-22: **envmap `lake_depth`: Florida (35 LAKEWATCH lakes) loaded live.**
  `load/lake_depth_load.py` gained `fllw` (UF/IFAS LAKEWATCH "Florida Lake Contours" subset on Florida GIO, layer 1, 489
  lines on 35 lakes, EPSG 4326): not a statewide set. `CONTOUR` is the depth, 0 = shoreline; the layer states no unit and
  FEET is assumed (depths 0 to 55), so verify before relying on it. `NAME` carries the county ("Lake Brooklyn Clay") and
  is stored whole; no lake number, no year. Tested in a throwaway database (0 invalid shapes, reload idempotent), then
  applied with the binary log on: FLLW 489 rows (depth sum 1,768.64 m), mysql-local and the droplet match.

- 2026-12-22: **envmap `lake_depth`: Nebraska loaded live.**
  `load/lake_depth_load.py` gained `ngpc` (Nebraska Game and Parks "Lake Contours", layer 0 "Depth (ft)", 6,143 lines on 155
  lake names, Web Mercator; `Depth` in feet, 0 = shoreline; 2 lines have no name; no lake number, no year). Tested in a
  throwaway database (0 invalid shapes, reload idempotent), then applied with the binary log on: NGPC 6,143 rows (depth sum
  26,374.08 m); mysql-local and the droplet match (the droplet needed about 30 s to catch up), replication 0 s behind.

- 2026-12-22: **envmap `lake_depth`: North Dakota loaded live.**
  `load/lake_depth_load.py` gained `ndgnf` (North Dakota Game and Fish map service `GNF_LakeContoursCached`: layer 0, 4,765
  lines on 270 lakes, and layer 4, Lake Sakakawea, 45 lines; depth in feet from `CONTOUR`, 0 = shoreline; ref = the 3-digit
  `LAKE` number, no year). The server answers HTTP 500 for Sakakawea's lines at full precision, so layer 4 is read with
  `maxAllowableOffset` 2 (no coarser than the 2 m simplification); `line_pages` gained an `extra` parameter for it. Zero-length
  parts of the simplified multi-part lines are dropped (they made 24 Sakakawea lines invalid in MySQL). Tested in a
  throwaway database (0 invalid shapes, reload idempotent), then applied with the binary log on: NDGNF 4,810 rows (depth sum
  18,012.10 m), mysql-local and the droplet match, replication 2 s behind.

- 2026-12-22: **envmap `lake_depth`: Tennessee (four TWRA lakes) loaded live.**
  `load/lake_depth_load.py` gained `twra` (TWRA "Lake Bathymetry Contours", `BathymetryLines`, 541 lines, EPSG 4326): only
  Laurel Hill, Shellcracker, Woodhaven and New Lake, not a statewide set. `Name` is `<n>ft` (feet) or `Shoreline` (0);
  no lake number, no year. Tested in a throwaway database (0 invalid shapes, reload idempotent), then applied with the
  binary log on: TWRA 541 rows (depth sum 1,737.18 m), mysql-local and the droplet match, replication 2 s behind.

- 2026-12-22: **envmap `lake_depth`: New Jersey and New Hampshire loaded live.**
  `load/lake_depth_load.py` gained `njdep` (NJ DEP "Lake Bathymetry Contours in New Jersey", 1,492 lines, 88 water-body
  names, metres, EPSG 3424, year from `DATESAMP`, id = `GLOBALID`, no lake number; the layer is ~310 MB of geometry) and
  `nhdes` (NH DES / Fish and Game "Bathymetry - Lakes (Lines)" on UNH GRANIT, 9,285 lines, feet, EPSG 3437; BATHYMETRY and
  SHORELINE kept, 2 CLOSURE / TRIBUTARY lines skipped; ref = `au_id`, no year). Both tested in a throwaway database (0
  invalid shapes, reload idempotent), then applied with the binary log on. Live rows: NJDEP 1,492, NHDES 9,239 (43
  identical lines merged); mysql-local and the droplet match, replication 0-1 s behind.

- 2026-12-22: **envmap `lake_depth`: Ontario, Indiana, Connecticut, Washington, British Columbia, Great Lakes and Quebec loaded live.**
  `load/lake_depth_load.py` gained eight sources: `lio` (Ontario LIO bathymetry, `LIOBATH`), `indnr` (`INDNR`), `ctdeep`
  (`CTDEEP`, island and marsh arcs skipped), `ecywa` (`ECYWA`), `bcfish` (`BCFISH`, depth bands as `area` rows with NULL
  `depth_to_m`, 15 island polygons with the 99999 placeholder skipped), `noaagl` (`NOAAGL`: NOAA NCEI Erie, Huron, Michigan,
  Ontario; country per line = nearest land polygon of `map_zone`; Lake Superior has no contour file, not loaded) and `gblq`
  (`GBLQ`, Quebec GeoPackage `isobathes_l`, own WKB reader for MultiCurve / arcs). Paged REST reads halve the page on
  failure and cache pages. Each source was tested in a throwaway database (0 invalid shapes, reload idempotent where
  rerun), then applied with the binary log on. mysql-local and the droplet match, replication 0 s behind. Live rows:
  BCFISH 122, CTDEEP 7,089, ECYWA 2,776, GBLQ 41,903, INDNR 10,255, LIOBATH 251,043, MNDNR 45,700, NOAAGL 115,690.
  `lake_id` is still NULL on every row (matching to water bodies not done); the country split of the Great Lakes is a
  nearest-land heuristic; hash source ids mean a changed re-release adds rows beside the old ones.

- 2026-12-21: **envmap `lake_depth`: depth contours of lakes (US + Canada), first source Minnesota DNR.**
  New envmap-only table `lake_depth` (one row per contour line or depth band; `depth_m` in metres, `lake_id` NULL until
  matched, `depth_lake_ref` = the source's own lake number, unique per `depth_source` + `depth_source_id`).
  `load/lake_depth_load.py mndnr` reads the DNR "Lake Bathymetric Contours" REST layer (46,314 lines, feet, EPSG 26915),
  skips 547 contours above the water, converts to metres. Tested in a throwaway database: 45,760 rows written (45,700
  after identical-shape duplicates merge, 2,011 DOW lakes, max 152.4 m, 0 invalid, 59 MB), reload idempotent.
  Tests: `unit_test@EnvmapLakeDepth.sql` (3); `unit_test@EnvmapSchema.sql` now expects 9 tables (not run yet).
  Applied to mysql-local envmap and the droplet 2026-12-21 (verified, replicated).

- 2026-12-16: **TR_UPD_Tributaries no longer clears the zone of linked river ends.**
  Any update of a lake's Tributaries row copied its zone onto the river ends linked to it, and wrote NULL when the lake
  was in another state, had no State (Atlantic Ocean) or had no zone: a no-op update of the Atlantic mouth row erased 25
  zoned river mouths on CTRL, and production zone runs for GA and ID erased zones in FL and OR. The copy now happens only
  for a same-state lake that has a zone; otherwise the river end keeps its own. Elevation copy unchanged.
  Tests: `unit_test@TributaryZoneTrigger.sql` (4; 1-3 failed before the fix). Applied on CTRL and production.

- 2026-12-16: **Account deletion requests and content reports (envfish-droid P4-04). Not applied to production.**
  New `dbo.account_deletion` with `sp_account_deletion_request` (disables the account at once and queues it) and
  `sp_account_deletion_complete` (admin only, within 30 days: private data erased, shared catches and live comments kept,
  the `Users` row kept as "Deleted user"), read by `fn_account_deletion_list`. New `dbo.content_report` with
  `sp_content_report_add` (20 per account per UTC day) / `sp_content_report_decide` (admin: remove or keep), read by
  `fn_content_report_queue`. `sp_add_catch_memo` keeps a catch log private once an admin removed it. Tests:
  `unit_test@AccountDeletion.sql` (7), `unit_test@ContentReport.sql` (6).
  Added 2026-12-22: a sign-in stays valid after the account is deleted, so an open browser could still post. New
  `fn_user_is_deleted`, asked by every procedure a user saves through (catch logs, photos, clones, spots, follows, likes,
  comments, reports, messages, blocks, species suggestions, e-mail change, profile) and by `can_edit` of
  `fn_catch_memo_get`, which docapi checks before an edit. No new result codes. Test: `unit_test@DeletedAccountWrites.sql`
  (5, failing before the fix).

- 2026-12-22: **MySQL `envmap.lake_depth.lake_id` for Ontario (LIOBATH)**. New `load/lake_depth_link.py` matches the
  contours to `Lake_Shape` outlines by place (the source has no lake name or number) and writes
  `ENVMAP_WRITE_lake_depth_link_liobath.sql`: 212,206 of 251,043 contours, 3,038 water bodies. 38,837 stay NULL: no
  outline, or more than one water body shows the contour (Georgian Bay and other bays inside Lake Huron / Ontario), because
  `fn_lake_depth_geojson` hides a contour linked to another id. **`sp_merge_lakes` now moves the links** (`depths` in its
  result); without it a merge would hide the merged water body's contours. Test: `unit_test@EnvmapWrite.sql` 14 (failing
  before the fix). On a copy, all 7,673 outlines near a contour answer the same as before, except Lake of the Isles (141 -> 300
  contours). Order: `sp_merge_lakes`, then the link script. Applied to CTRL and production 2026-12-22.

- 2026-12-22: **MySQL `envmap.fn_lake_depth_geojson(lake, detail, limit)`** — the depth contours (`lake_depth`) of one
  water body as a GeoJSON FeatureCollection, for the map of `Resources/wfRiverViewer.aspx` (through envmap 0.6.0 and
  docapi 1.68.0). `lake_depth.lake_id` is NULL on every row, so the contours are found inside the `Lake_Shape` outline;
  the shoreline (0 m) is left out, one source per lake (most depth levels), longest contours first up to `limit`, and an
  outline over 2 degrees (the Great Lakes) answers no features with `truncated`. Opeepeesway Lake: 24 contours in
  0.15 s; Lake Nipissing (4,354 candidates): 1.6 s at limit 300. Includes the `lake_depth` table definition, the same text
  as on CTRL. Tests: `unit_test@EnvmapLakeDepthRead.sql` (6, failing before the function); all envmap tests 58 PASS.
  Applied to CTRL and production 2026-12-22.

- 2026-12-22: **`dbo.SessionHandler` deadlocks (docapi "SQL ip-block query failed", 534 victims in 3 days).** The insert of
  every new visitor fired `trg_UpdateGlobalConfig`, which recounted the whole table (570k rows, parallel plan) while the
  insert held its locks; at the same time each ban check (`dbo.IsIpBanned`) scanned the same table, because its filtered
  index is used only if the query says `ip4 <> ''`. Each held the page the other wanted. Now the trigger adds the number
  of inserted visitors and reads nothing; `IsIpBanned`, `spPersistIpBan`, `spRegisterPageHit` and
  `fn_SessionHandlerTodayConsumedPages` seek; `spPersistIpBan` locks rows in the same order as `spRegisterPageHit`.
  FORCESEEK in the first two because production has AUTO_UPDATE_STATISTICS off and statistics from May 2026.
  One visible difference: the footer counter no longer drops when old SessionHandler rows are deleted.
  Test-first: `unit_test@SessionHandlerSeek.sql` (8 tests, 7 failed before) and
  `UNIT_TESTS/concurrency/SessionHandlerDeadlocks.ps1` (many sessions, 569k rows: 19 deadlocks before, 0 after; median
  ban check 1005 ms before, about 1 ms after); full run 814 PASS, 0 FAIL. Applied to CTRL and production 2026-12-22.

- 2026-12-19: **`dbo.fn_lake_regulations_viewer_json`** — everything one view of the website's
  `Resources/wfRiverViewRegulations.aspx` (the Regulations tab) read with up to four queries (fn_river_view_regulations,
  the page's vw_lake + states header fallback, the first fn_GetAllLakeZones zone, fn_lake_regulation_view_rules) as one
  JSON document, the same for every viewer, for docapi 1.67.0 `GET /api/v1/river/regulations/{guid}`, so the page runs
  no SQL itself. `header` / `first_zone` are only filled when the fn_river_view_regulations row is missing, as the page
  did. Existing objects only underneath; no schema change. Test-first: `unit_test@LakeRegulationsViewerJson.sql`
  (4 tests) failed with the function missing, then passed; full run 806 PASS, 0 FAIL.

- 2026-12-19: **`dbo.fn_lake_fishing_viewer_json`** — everything one view of the website's
  `Resources/wfRiverViewFishing.aspx` (the Fishing tab and its Catch Log) read with 3 queries plus 3 per memo
  (fn_river_view_fishing, the Regulations-tab check, fn_catch_memo_pending_clone_id, fn_catch_memo_list, and per memo
  fn_catch_memo_photo_gallery without bytes, fn_catch_memo_comment_list and the species' fn_edit_fish_general hover
  card) as one JSON document for one viewer, for docapi 1.66.0 `GET /api/v1/river/fishing/{guid}`, so the page runs
  no SQL itself. The visibility rules stay in the existing functions (guests: no positions, no private memos, one
  photo per memo). Photos keep coming from `dbo.fn_catch_memo_photo_handler` (docapi `/river/catch-photo`). Existing
  objects only underneath; no schema change. Test-first: `unit_test@LakeFishingViewerJson.sql` (5 tests) failed with
  the function missing, then passed; full run 802 PASS, 0 FAIL.

- 2026-12-19: **`dbo.fn_fish_viewer_json`** — everything one view of the website's `Resources/wfFishViewer.aspx`
  read with eight queries (fn_edit_fish_general, the fn_fish_image_gallery ids without bytes, the fn_fish_document
  check, the fn_read_fish_edit_list habitat row, vw_read_fish_zoo, vw_read_fish_spawn, fn_fish_spawn,
  vw_editor_fish_food) as one JSON document, for docapi 1.65.0 `GET /api/v1/fish/viewer/{guid}`, so the page runs no
  SQL itself. Photos keep coming from `dbo.fn_fish_image_handler` (docapi `/fish/photo`). Existing objects only
  underneath; no schema change. Test-first: `unit_test@FishViewerJson.sql` (5 tests); full run 797 PASS, 0 FAIL.

- 2026-12-19: **`dbo.fn_lake_viewer_json` and `dbo.fn_lake_image_pic`** — everything one view of the website's
  `Resources/wfRiverViewer.aspx` read with ~30 queries (fn_lake_view_info's XML, the vw_lake source/mouth row, the
  Regulations-tab check, through river / lakes, catch positions the viewer may see, stations, photos without bytes,
  the water body's own rules, tributaries, close-by waters, fish chips with each species' hover card) as one JSON
  document, and one lake photo's bytes, for docapi 1.64.0 `GET /api/v1/river/viewer/{guid}` and
  `/river/photo/{imageId}`, so the page runs no SQL itself. Existing objects only underneath; no schema change.
  Photos on the same stamp come newest id first, as the page showed them (TEST 3 covers it, written failing first).
  Test-first: `unit_test@LakeViewerJson.sql` (7 tests) failed with the functions missing, then passed; full run
  792 PASS, 0 FAIL.

- 2026-12-19: **`dbo.fn_fish_species_list_json` and `dbo.fn_fish_species_search_json`** — the website's
  `Editor/FishList.aspx` grid (`fn_get_fish_list_type` + a `fish_image` EXISTS) and its search box (`SearchFishList`)
  as `{"items":[{num, fish_name, fish_latin, fish_id, has_image}]}`, for docapi 1.63.0 `GET /api/v1/fish/list` and
  `/fish/list/search`, so the page runs no SQL itself. Test-first: `unit_test@FishSpeciesListJson.sql` (6 tests)
  failed with the functions missing, then passed; full run 785 PASS, 0 FAIL.

- 2026-12-17: **Unit tests: 0 failures (769 PASS); `fn_river_list` / `fn_river_sym` fast.** `fn_river_list` and `fn_river_sym` pick the ids from `lake` + `Tributaries` first and read `vw_lake` for
  the page only (a grid page: 25-30 s -> under 0.5 s on production through docapi); `fn_river_list` numbers rows by
  name, so its pages no longer repeat or skip rows (was `ORDER BY (SELECT 1)`; also fixes the `RscRiverList` pager).
  The water-list JSON wrappers are `WITH INLINE = OFF` (inlined they took 25 s), `fn_water_list_near_json` pre-filters
  through `IDX_Tributaries_XY` (92 s -> 0.3 s). New tests: `unit_test@WaterList.sql` TEST 7-9 (TEST 8 failed first).
  The 15 old failures were test fixtures, not code: they borrowed `TOP 1` rows (lake, lake_fish, fish_location,
  station) that a fresh database does not have, or left out `sid` (no IDENTITY in the schema script; production has
  one). Each now builds its own rows: CatchMemo 43-45, UserFollow 1-3, UserSpot 1, EnvForecast 2, EnvProbability 2,
  EnvHandOver 1, MapLocation 1-7, LakeViewInfo 3; the three env files got `SET QUOTED_IDENTIFIER ON`.
  `unit_test@FishReasoningJson.sql` was deleted: it tested `dbo.fn_fish_reasoning_json`, removed when
  `env.fn_fish_reasoning_json` replaced it (covered by FlowFactor, MoonGate, PressureFactor). The schema script was not
  weakened to make a test pass: the tests give every NOT NULL value. Production differs from the script (production
  allows NULL in `WaterStation.lat/lon/country/locDesc/locName`, has IDENTITY on `WaterStation.sid`); the script stays
  the reference. All applied to local, CTRL and production.
- 2026-12-17: **Water list of `Editor/WindshieldListCA.aspx` as JSON functions, for docapi 1.58.0.** New in
  `script02_Funct.sql`: `fn_water_list_letters_json(@country, @state, @locType)` (wraps `fn_river_sym`),
  `fn_water_list_json(@country, @state, @locType, @letter, @page)` (wraps `fn_river_list`),
  `fn_water_list_search_json(@search)` (wraps `SearchLakeList`), `fn_water_list_near_json(@lat, @lon, @radius_km)` (was
  the page's own query on `vw_lake`) and `fn_lake_last_edited_json()` (was `SELECT TOP 1 … FROM lake ORDER BY stamp`
  in the page). Called by docapi `WaterListController` (`/api/v1/river/list*`, cached in memory; no expiry since docapi 1.58.1), so the page reads
  no SQL Server. Lists are always arrays (`[]`, never NULL). Tests: new `unit_test@WaterList.sql` (6; all failed
  first, pass now). Applied 2026-12-17 to local, CTRL and production.
- 2026-12-17: **`fn_default_latest_catch_json`: photo bytes only when the photo has no id.** The home page "Latest
  Catch" card (FishTracker `Default.aspx.cs` `_Default.LoadLatestCatch`) shows its photo through
  `Editor/HandlerImage.ashx?catchphoto=<id>`, yet the function always embedded `catch_memo_photo_pic` as base64:
  ~313K chars (~626 KB NVARCHAR) per home page view, of which the page used ~1K -- 0.5-3 s on the wire to WinHost.
  Now `catch_memo_photo_pic` is filled only when the chosen photo has no `catch_memo_photo_id` (still present, as
  null, otherwise); every other field and the selection rules are unchanged. Tests: new
  `unit_test@DefaultLatestCatch.sql` (3; TEST 1-2 failed first, all pass now); CatchMemo TEST 40 now expects the id
  without bytes. Full run: no new failures (the existing EnvForecast / CatchMemo 43-44 failures are unchanged).
  Applied 2026-12-17 to local envionx, CTRL envionx and production (WinHost s31 `DB_111487_fish`) with the same
  definition; production result 312,907 -> 1,077 chars, ~300-650 ms -> ~80 ms per call, card fields identical.
- 2026-12-16: **Regulations: country level + `reg_level`.** `fn_lake_regulation_editor_rules` and
  `fn_lake_regulation_view_rules` also return country-wide rules (Lake_id, zone_id and state NULL) of the water body's
  country (source country, else mouth country); the view function keeps the species filter for them, as for zone and
  province rules. Both return `reg_level` (1 water body, 2 zone, 3 province/state, 4 country), which the editor and the
  public Regulations tab group by, every level shown with "no rules" when empty. Tests `unit_test@RegulationLevels.sql`
  (5; all failed before the change). Applied to CTRL envionx 2026-12-16; not on production. CTRL holds no country-wide
  rules yet, and none for Alberta. Unrelated failures in the same run (CatchMemo 44, Env*, MapLocation, UserFollow,
  UserSpot, FishReasoningJson) are already on main.
- 2026-12-15: **envmap `park`: the rest of PAD-US 4.1 (Easement, Designation, Proclamation, Marine).**
  `park_load.py padus --class easement|designation|proclamation|marine|rest` reads USGS's public combined PAD-US 4.1
  feature service on ArcGIS Online (`Protection_Mechanism_Category_PADUS`, all five classes in one layer, FeatClass
  column): the National Map service has only Fee, and the ScienceBase geodatabase download sits behind a captcha.
  Grouped like Fee (state + Unit_Nm + Des_Tp + Mang_Name); ids `<ST>:<E|D|P|M>:<hash>`, so Fee rows are never touched.
  With `--state ALL` each class loads its own State_Nm values (marine also UM, and UNKF = federal waters, no
  park_state). `get_json` now waits out ArcGIS Online's 429 quota (60 large-geometry queries a minute) on the same
  request instead of shrinking the page and coarsening the shape. Tested on RI + DE in a throwaway database, then
  applied on mysql-local envmap with the binlog on (458 MB script): 127,511 rows (Easement 110,131 from 341,954
  parcels, Designation 12,241, Proclamation 3,422, Marine 1,717); the droplet copy has the same counts and area sums.
  PAD-US Marine overlaps the NOAAMPA rows. Some easement groups fail MySQL ST_IsValid (RI 21 of 1,513), as a few Fee
  rows do.
## 2026-12-15 — regulation zones scoped to their province/state; country on new rules

A zone number belongs to one province/state, but zone rules matched on `zone_id` alone, so a rule for zone N of one
province reached water bodies in zone N of another. Now every reader matches zone_id AND state:
`fn_GetAllLakeZones` returns (zone_id, country, state) and also reads the water body's own source/mouth (side 16/32;
before, only linked water bodies were read); `fn_GetLakeRegulations`, `fn_regulation_editor_fish` use it. New
`fn_lake_regulation_editor_rules(@lake, @extra_zone)` (editor grid: legacy `Editor/LakeRegulation.aspx`, Core
`LakeRegulationEditor` / `sp_lake_regulation_editor_load`) and `fn_lake_regulation_view_rules(@lake)` (public tab:
`Resources/wfRiverViewRegulations.aspx`, `ResDbLayer.HasRegulations`, Core `WaterRepository`). No `'ON'` fallback any
more: a water body without a source state gets no zone or province rules. `sp_regulation_upsert`: a new row without
country takes the water body's source country (was always CA); a zoneId without state is refused.
`sp_regulation_clone` copies `country`. Tests: `unit_test@RegulationZoneScope.sql` (9, failed first, pass now);
RegulationEditor TEST 7 fixture gets a state. Full run: 700 PASS, the same 15 old failures. Applied to CTRL envionx 2026-12-15
(one transaction, 8 objects; CTRL also lacked the 2026-11-30 editor contracts, so `fn_regulation_editor_fish`,
`sp_regulation_clone`, `sp_lake_regulation_editor_load` and the unchanged `sp_regulation_delete` were created there;
`sp_regulation_upsert` there was the older docapi version). On CTRL a Manitoba lake no longer gets an Ontario zone-4
rule; on 300 sampled lakes the public set is unchanged for 297, and the 3 that differ lost a rule from another
province's zone or gained their own province's. FishFind.Checks with FISHFIND_LOCAL_REGULATION_TESTS=1: 1,125 pass.
**Applied to production 2026-12-15** (targeted script of the 9 objects, one transaction, after a read-only
preflight: prod held the same 3 old definitions as CTRL and lacked the other 6; logs in `F:\regzone_prod`). After
counts match CTRL: the Manitoba sample lake lost the Ontario zone-4 rule.

- 2026-12-15: **geomap: Mexico hydrography `inegi_*` + loader `nhdplus_load.py inegi <RHnn>`.** USGS NHD stops at the
  border (NHDPlus HR has only the Mexican land draining to the US), so Mexico comes from INEGI's Red Hidrográfica
  escala 1:50 000 edición 2.0 (2010; one zip per Región Hidrológica RH01..RH37, ~3.6 GB, found through the JavaScript
  download tab of inegi.org.mx/temas/hidrografia; the 158 per-cuenca zips hold the same folders). Tables
  `inegi_subbasin` (subc), `inegi_flowline` (hl; stored start point for the downstream walk), `inegi_drain_point` (dr),
  `inegi_waterbody` (ha; key cve_subc + idbd), `inegi_place_name` (to: rivers, lakes, cenotes, springs). Geographic
  GRS80, stored SRID 4326 as is. Test first: unit_test@GeomapInegi.sql (5) failed without the tables; all 28 geomap
  tests pass. RH32 checked in a throwaway database: 2 sub-basins, 3,516 lines (2,812 continue into another line; the
  rest reach the sea or karst sinks), 3,491 reach a drainage point, 2,575 water bodies, 186 names; a canal's point
  matches its published degree-minute-second position. Tables created live (binlog off); the 37 regions loaded the same day.

- 2026-12-14: **geomap `nhd_flowline_vaa.wb_area_type` VARCHAR(20) -> VARCHAR(40).** NHDPlus V2 VPUs 10L and 17 carry
  WBAreaType 'Area of Complex Channels' (24 characters); strict mode refused it and both VAA loads stopped partway
  (78,149 of 10L's and 11,516 of 17's rows in). Test first: unit_test@GeomapHydro.sql TEST 7 failed, all 23 geomap tests
  pass after. Applied live (`ALTER ... ALGORITHM=INPLACE, LOCK=NONE`, binlog off) and both VAA scripts re-run (upserts).
  The rest of the national V2 load (26 VPUs) finished without errors.

- 2026-12-14: **geomap: plain NHD High Resolution tables `nhdh_*` for Alaska + loader `nhdplus_load.py nhd <HU4>`.**
  Alaska has NHDPlus HR only for 28 HU8 units, so the whole state's plain USGS NHD (8 HU4 GeoPackages, 1901-1903 and
  1905-1909 (WBD has no 1904), 5.8 GB, Dec 2023 / Jan 2024) goes to `nhdh_flowline`, `nhdh_flow` (NHDFlow links;
  direction 709 In, 712 NetworkStart, 713 NetworkEnd), `nhdh_waterbody` (NHDWaterbody + NHDArea), `nhdh_feature`
  (NHDPoint + NHDLine: dams, rapids, rocks, waterfalls, gauges). Keyed by NHD permanent identifier (numeric text or
  braced GUID); `hu8` generated from the reach code. Alaska's NHDFlowlineVAA has no values and is not read. Test first:
  unit_test@GeomapNhdh.sql (5) failed without the tables; all 22 geomap tests pass. 1907 checked in a throwaway database:
  151,091 flowlines, 198,016 links (149,743 of 149,751 In links reach flowlines at both ends), 23,871 waterbodies /
  areas, 301 points / lines (12 dams, 14 waterfalls); 1907 includes the Canadian Yukon headwaters. Tables created live
  in geomap (binlog off) and the 8 units loaded the same day.

- 2026-12-14: **nhdplus_load.py hr: Alaska HU8 units.** USGS publishes Alaska's NHDPlus HR per HU8
  (`NHDPLUS_H_<HU8>_HU8_GPKG.zip`: 28 units, 5.3 GB, Cook Inlet 1902 and parts of 1905-1908; the rest of Alaska has
  no NHDPlus HR), which the HU4-only national run skipped. `hr` now takes an 8-digit region-19 unit (vpu_id = the HU8).
  NHN does not cover Alaska. 19020800 checked in a throwaway database (355 flowlines, 320 catchments / VAA, 454 of 460
  links reach flowlines of the unit); the 28 units were loaded into geomap (binlog off) the same day.

- 2026-12-14: **geomap: National Hydro Network tables `nhn_*` + loader `nhdplus_load.py nhn <unit>`.** Canada outside
  the CHN: NRCan GeoBase NHN per work unit (1,501 units, 52.7 GB of shapefiles, mostly 2019-2020): `nhn_work_unit`,
  `nhn_flow` (network linear flow, from / to junction), `nhn_junction`, `nhn_waterbody` (lake / river CGNDB ids),
  `nhn_obstacle` (obstacle + man-made layers of every dimension: falls, rapids, rocks, dams). NID as BINARY(16). NHN
  has no catchments or VAA. Banks, delimiters, littoral, islands, single-line watercourses, events and toponymy are
  not loaded. Test first: unit_test@GeomapNhn.sql (5) failed without the tables, passes with them; all 17 geomap tests
  pass. 02LB000 checked in a throwaway database: 16,192 flows, 16,968 junctions (every flow end found), 15,351 flows
  reach a next flow, 1,579 waterbodies, 92 obstacles. Tables created live in geomap (binlog off); the units the CHN
  covers are skipped; national load started the same day (1,301 units; 33 skipped). Malformed NHN ids in the source
  (01AD000: two junction ids ending in 'X') no longer stop a unit: a feature with a bad own id is skipped, a bad junction
  reference is stored NULL, and the ids are listed in the unit's log.

- 2026-12-14: **geomap: Canadian Hydrospatial Network tables `chn_*` + loader `nhdplus_load.py chn <unit>`.** NRCan's
  CHN (high-resolution network from the HRDEM, replacing the NHN) per work unit: `chn_work_unit`, `chn_flowline`,
  `chn_flowline_vaa` (to_flowline_id = next reach downstream, NHDPlus-style hydro_seq / level path / arbolate sums),
  `chn_catchment`, `chn_waterbody`, `chn_hydrolocation` (nexus, dams, gauges, outlets). Separate from nhd_* because every
  CHN id is a UUID (BINARY(16), UUID_TO_BIN); name_id is the CGNDB key. Read from the unit's GeoPackage with sqlite3.
  Only region 01 is released (33 work units in NB / NS / PE, 2.2 GB, Nov 2026). Test first: unit_test@GeomapChn.sql
  (5) failed without the tables, passes with them; all 12 geomap tests pass in a throwaway database. 01DM000 checked in a
  throwaway database: 3,235 flowlines / catchments, 3,176 VAA (all reach their flowline; the 44 without a downstream
  link are the 44 terminal outlets), 797 lake links, 8 dams. Tables created live in geomap (binlog off) and the 33
  units loaded the same day: 33 work units (98,891 km2), 408,348 flowlines, 405,423 VAA, 407,718 catchments (74,986 km2;
  the unit outlines take in sea), 51,909 waterbodies (7,621 named), 396,585 hydrolocations (1,321 dams). NRCan's 01DH000
  file also carries 7,051 VAA rows of an older build (2025-12-20) whose flowlines were redrawn with new ids (20 more in
  three other units): the loader now keeps a VAA row only when its flowline is in the same file, and the 7,071 already
  loaded were deleted (binlog off). After that no downstream link points at a missing flowline; 19 links cross from one
  unit into the next; 616 flowlines (442 of them through lakes) have no catchment in the source.

- 2026-12-14: **geomap: NHDPlus HR loader (`nhdplus_load.py hr <HU4>`).** Reads the USGS NHDPlus HR GeoPackage of one
  HU4 (`StagedProducts/Hydrography/NHDPlusHR/VPU/Current/GPKG/`, 233 units, 116 GB) with Python's sqlite3, so no GDAL:
  GeoPackage blobs are decoded (GP header + envelope, then WKB, Z / M dropped). NHDFlowline, NHDPlusCatchment,
  NHDPlusFlow and NHDPlusFlowlineVAA (elevation / slope included) fill the same four geomap tables as V2 with
  `nhd_release` 'HR' and `vpu_id` = the HU4; comid / feature_id = NHDPlusID (14 digits, stored as REAL in the file,
  exact). A flowline's waterbody is resolved from its WBArea_Permanent_Identifier to the NHDWaterbody / NHDArea
  NHDPlusID. HR PlusFlow has no hydro-sequence / drainage-area columns (NULL). Scripts write with the binlog off.
  `s3_keys` takes the bucket. Tested on HU4 2008 in a throwaway database (432 flowlines, 110 catchments, 170 links,
  111 VAA; 155 links reach flowlines of the unit); national load into geomap started the same day.

- 2026-12-14: **envmap `park`: marine areas (CPCAD marine + NOAA MPA Inventory).** `park_load.py cpcad --marine-only`
  loads CPCAD's BIOME M zones in their own pass and page cache (`cpcad_m_<LOC>`): marine zones sit in province LOCs
  too (QC 492, BC 199, PE 67) and in the marine regions LOC 14..21 (no park_state); `--marine` adds them to a land
  load. New source `park_load.py noaampa`: NOAA's MPA Inventory 2024 public feature service (981 IUCN-categorised US
  MPAs, park_source NOAAMPA, id Site_ID; State codes ASM / PRI / US-VI ... folded to AS / PR / VI; Gov_Level
  Territorial = state, Partnership = other), because the PAD-US 4.1 REST service has only the Fee layer. Paging
  orders by each layer's own object-id field (NOAA's is FID). Live on mysql-local envmap with the binlog on and the
  droplet: CPCAD 22,433 (21,504 land + 929 marine), NOAAMPA 981, PADUS 242,506; counts and area sums identical.

- 2026-12-14: **envmap `park` loaded: US (PAD-US 4.1) and Canada (CPCAD).** Applied on mysql-local envmap with the
  binlog on and replicated to the droplet; counts and area sums identical on both copies. CPCAD: 21,504 land zones
  (STATUS <> 0, BIOME T) in all 13 provinces / territories, 1,419,364 km2 (`park_load.py cpcad`, 153 MB script, 56 s).
  PAD-US: 296,425 Fee parcels of 55 states / territories (MP has none) merged into 242,506 parks, 4,936,246 km2
  (`park_load.py padus --state ALL`, 486 MB script, 255 s); Alaska needed the native-JSON fetch from #148. Neither
  envmap.ibd grew (local 5,236 MB, droplet 5,216 MB): the parks filled the space the geomap move freed. The droplet's
  volume-envmap was resized to 20 GB (DigitalOcean, by the owner) and its ext4 grown online (`resize2fs /dev/sdb`):
  14 GB free after the load. Scripts and cached pages: F:\parks\cpcad, F:\parks\padus.

- 2026-12-14: **geomap: the NHDPlus / WBD modelling tables move out of envmap, CTRL only.** New MySQL database
  `geomap` (`mysql/geomap/`: script0, script01_createTable, tablespace_local, build / generate cmd, UNIT_TESTS GeomapHydro
  6 + GeomapSchema 1) holds `nhd_flowline`, `nhd_catchment`, `nhd_plusflow`, `nhd_flowline_vaa` and `wbd_huc` in its own
  tablespace on CTRL's mysql-local; not replicated (envmap channels filter `REPLICATE_DO_DB=envmap`, every geomap write
  runs with `sql_log_bin = 0`). `park` stays in envmap (EnvmapHydro -> EnvmapPark, 2 tests; EnvmapSchema TEST 1 counts
  8 tables). `nhdplus_load.py` defaults to `--db geomap` and its scripts start with `SET SESSION sql_log_bin = 0`
  (`SqlWriter(binlog=False)`). Live: the loaded 03S + WBD 03 rows were renamed into geomap and rebuilt into tablespace
  geomap with the binlog off (counts unchanged: 123,847 / 55,586 / 74,018 / 56,604 / 9,534), then a replicated
  `DROP TABLE IF EXISTS` in envmap removed the droplet's copies; replication healthy both ways. The droplet's
  envmap.ibd does not shrink (5.2 GB); the freed space is reused by envmap. Tests: geomap 7/7, envmap 52/52.
  `park_load.py`: a page that times out (PAD-US gateway 524 on Alaska's 10+ million-acre refuges) is asked again with
  half as many features, down to one, then with 4x coarser server simplification up to 0.01 degree; `--page N`.

- 2026-12-14: **envmap loaders for the NHDPlus / WBD / park tables** (`mysql/envmap/load/`). `nhdplus_load.py vpu
  <VPU>` reads one NHDPlus V2.1 VPU (NHDFlowline.shp, Catchment.shp, PlusFlow.dbf, PlusFlowlineVAA.dbf + elevslope.dbf;
  `--download` finds the current 7z names in the EPA bucket listing and extracts them with 7-Zip) and writes
  one upsert script per table; `nhdplus_load.py wbd <HU2>` does the same for WBD HU2..HU16 from the USGS staged
  shapefile zip. `park_load.py padus|cpcad` pages the PAD-US 4.1 Fee and CPCAD REST layers (GeoJSON, outSR 4326),
  merges PAD-US parcels into one row per park (stable source id = state + sha1 of name / designation / manager) and
  writes upserts into `park`. Shared helpers: `envmap_sql.py` (batched `INSERT ... AS new ON DUPLICATE KEY UPDATE`,
  WKB with 'axis-order=long-lat', `--apply docker:<container>`). Checked in a throwaway database: synthetic NHDPlus V2 /
  WBD files (values, NULL for -9998, text flags, reload = same rows) and real Rhode Island PAD-US (2,916 parcels ->
  2,412 parks) and PEI CPCAD (582 zones), each loaded twice with no new rows; 2,990 of 2,994 shapes pass MySQL's
  geographic ST_IsValid (4 PAD-US parcels whose parts nearly touch; ST_Contains / ST_Area still work on them).
  Real NHDPlus V2 VPU 03S + WBD region 03 (downloaded 2026-12-14, F:\nhdplus), throwaway database: 123,847 flowlines,
  55,586 catchments, 74,018 PlusFlow links, 56,604 VAA rows, 9,534 HUCs (HU2..HU12). Every VAA comid has a flowline;
  flowlines without VAA are off-network canals / coastline; 3 links point into neighbouring VPUs. An upstream walk
  over PlusFlow from the reach with the largest drainage area sums its 19,690 catchments to 36,730.4 km2, exactly
  NHDPlus TotDASqKM. 78 WBD polygons (64 in the Savannah basin) fail geographic ST_IsValid but are planar-valid and
  answer ST_Contains. Fixes from the real files: 7-Zip for extraction (Windows tar.exe has no LZMA; SEVENZIP / PATH /
  Program Files), the download folder is created, WBD noncontrib is ACRES (noncontr_1 = km2), VAA Divergence 9 and
  StreamOrder -9 (coastline rows) stored NULL. Size: 03S + WBD 03 = ~830 MB of tables at full resolution (WBD 390,
  catchment 269); `--simplify(-catchment) 0.0002` halves the catchment script and cuts WBD to a fifth. Not on live
  envmap yet.

- 2026-12-14: **envmap: NHDPlus / WBD modelling tables and park boundaries.** Six new envmap-only tables in tablespace
  `envmap` (`script01_createTable.sql`): `nhd_flowline` (NHDFlowline.shp, river network, optional `lake_id` link),
  `nhd_catchment` (Catchment.shp, local drainage area per flowline), `nhd_plusflow` (PlusFlow from -> to links, 0 =
  headwater / terminal, indexed both ways), `nhd_flowline_vaa` (PlusFlowlineVAA + elevslope: hydro_seq navigation,
  stream order, drainage areas, slope), `wbd_huc` (WBD HUC2..HUC16 polygons, level generated from the code length) and
  `park` (US PAD-US / NPS and Canada CPCAD / Parks Canada boundaries, unique per source id, IUCN / level checks).
  `comid` is BIGINT so NHDPlus V2 COMIDs and NHDPlus HR NHDPlusIDs both fit (`nhd_release` 'V2' / 'HR', `vpu_id` per
  loaded unit). Shapes 2-D, SRID 4326, long-lat on load. Tables only: no loader, read function or write procedure yet.
  Tests: EnvmapSchema 1 counts 13 tables; new `unit_test@EnvmapHydro.sql` (8); all 58 envmap tests PASS in a throwaway
  db. Applied 2026-12-14 on mysql-local envmap (`USE envmap`, binlog on), replicated and checked on the droplet.

- 2026-12-14: **LIO fishing access points tied to water bodies by SHAPE: `dbo.sp_spot_set_lake`.** The name-only link reached 1,159 of
  2,430 points; CTRL's Ontario work database `[on]` has the NHN lake polygons (`lk` / `waterbody`, a polygon's `name_id` is
  `dbo.Lake.lake_id` without dashes). `ontario_spots/Link-LioSpotsByShape.ps1` takes the polygons within ~330 m of a point and picks one
  whose lake name is in the site name (longest, then nearest), else the nearest within ~100 m; the links arrive as JSON through the new
  `dbo.sp_spot_set_lake(@source, @json, @updated OUT)` (production has no `[on]`). Test `unit_test@SpotSetLake.sql` (5).
  **Applied to CTRL envionx and production**: 1,036 spots changed (953 newly tied, 83 corrected), 2,112 of 2,430 tied to a lake, identical
  on both, second run 0. First done on CTRL 2026-11-09; CTRL and this repo's uncommitted copy were later found reverted, so the procedure,
  test and CTRL links were restored before the production run. Production rollback list (lake ids before):
  `F:\envionx\data\spots_on\lio_lake_before_shapes_PROD.csv`.

- 2026-12-08: **Comments on a water body (`lake_comment`, envfish-droid P4-02).** The portal had comments only under a
  catch log (`catch_memo_comment`); this is the same thread on `dbo.lake`. New table `dbo.lake_comment` (v7 id, text
  1-2000, soft-delete flag, FK to `lake` with cascade), read by `fn_lake_comment_list_json(@lake, @viewer, @limit)`
  (newest first, deleted left out, author name hidden when it is an e-mail, lower-case ids, NULL for an unknown water
  body) and written by `sp_lake_comment_add` (1 / -1 fifty a UTC day / -2 bad text / -3 no water body) and
  `sp_lake_comment_delete` (author or admin, soft; 1 / 0 not found / -1 not yours). `sp_MergeLakes` moves the comments
  to the survivor. Caller: docapi 1.57.0 `RiverCommentController`. Tests: `unit_test@LakeComment.sql` (8; failed
  first, objects missing); full autorun: the 8 pass, the other failures (CatchMemo 44, env.* map/station/oxygen) fail
  the same on origin/main. Applied 2026-12-08 on local envionx and CTRL envionx (re-run clean); production pending.

## 2026-12-08 — staged native portal footer counter

Added read-only fn_portal_footer_counter for FishFind.PortalServices.SqlPortalFooterCounter.ReadAsync, preserving original raw text and empty missing/null behavior. Five failing-first/local rollback tests pass. User authorized versioned source/local testing only; no production changes. See mssql/PORTAL_FOOTER_CONTRACT.md.

- 2026-12-07: **envmap: documents of a water body (`lake_doc`).** New envmap-only table `lake_doc` (one file per row,
  unique per (lake_id, SHA1(bytes)), `lake_doc_size` kept so the list never reads the bytes; tablespace `envmap`), read
  by `fn_lake_doc_list_json` / `fn_lake_doc_file_part` and written by `sp_lake_doc_insert` (`created` / `existing`;
  refuses no owner, no or empty bytes, a blank name) / `sp_lake_doc_delete` (owner checked). Caller: the envmap service
  (`LakeDocumentController`), reached through docapi 1.48.0. `sp_merge_lakes` also moves documents (same dedup rule as
  `lake_map`) and its result gains `docsMoved` / `docsDropped`. Tests: EnvmapSchema 1 counts 5 tables, EnvmapWrite 8
  covers documents, new EnvmapWrite 10-13; 35 PASS through `averify.py`. Also shortened the TEST 8 PASS line, which was
  83 characters (the contract is under 80). **Applied 2026-12-07** on mysql-local with `USE envmap` (only the new
  objects and `sp_merge_lakes`); replicated to the droplet and checked there; both channels running, no errors.

- 2026-12-07: **Shapes, dams and waterfalls live on MySQL envmap only (group D).** SQL Server sources no longer create
  `Lake_Shape` (indexes, `FK_Lake_Shape`, `TR_Lake_Shape_line_m`), `lake_waterfall`, `lake_dam` (FKs, `merge_table`
  rows) or `fn_lake_barrier_map`; `script02_Funct.sql` drops the function where it exists. `sp_MergeLakes` lost its shape
  step and barrier statements; its header names the envmap half, `CALL sp_merge_lakes(from, to, @r)`. `Lake.line_m`
  stays, filled from envmap by `us_import/gen_line_m.py`. envmap: `fn_shape_length_m` accepts MySQL's `GEOMCOLLECTION`
  (11 shapes had `len_m` 0, Salt River among them); new `sp_merge_lakes` (shapes united / moved, dams, waterfalls,
  `lake_map`), tests EnvmapRead 15, EnvmapWrite 8-9 (31 pass in MySQL 8.0). `load/barrier_angle.py` computes `bar_deg`
  (a port of `fn_lake_barrier_map`: 26,046 of 26,257 identical, 205 off by 1 degree, 6 by 3-19). Retired:
  `load/export_envionx.sh`, `load_envmap.sh`, `load_envmap.sql`, `bar_deg_update.sh`, `push_envmap.py`
  (the CTRL tables it compared are gone).
  Tests: `@LakeShape`, `@LakeBarrierMap`, `@LakeWaterfallDam` deleted; `@LakeMerge` TEST 3, 4, 14 removed;
  `@RiverSearchRank` TEST 6 and `@LakeJson` TEST 19 no longer write the tables. Full suite on databases built from these
  sources and from `fd96d63`: the same 35 failures; 713 vs 737 PASS lines, the 24 of the removed tests. Re-running
  the new `script02_*` over a `fd96d63` build drops `fn_lake_barrier_map` and a smoke merge runs. **Applied on the
  droplet 2026-12-07** (envmap part only: `fn_shape_length_m`, `sp_merge_lakes`; replica checked). **Applied on CTRL
  envionx 2026-12-07** (envmap compared value-exact first; check-only run, then commit: tables, function, trigger and two
  `merge_table` rows dropped, new `sp_MergeLakes` / `TR_DEL_Lake`; 9 sample searches and every `line_m` unchanged; then
  `line_m` from envmap for 263,505 water bodies, no stamps moved). Production: applied 2026-12-07 16:50 (branch `sp_MergeLakes` / `TR_DEL_Lake`, `line_m` from envmap
  for 263,499 water bodies, no stamps moved, 9 sample searches unchanged).
- 2026-12-07: **MSSQL: shapes, dams and waterfalls become CTRL-only objects; `Lake.line_m` for river search (group C).**
  Production SQL Server keeps no `Lake_Shape` / `lake_dam` / `lake_waterfall` (MySQL envmap is production's copy); CTRL
  envionx stays their master (CLAUDE.md "CTRL-only objects"). New column `Lake.line_m` (metres of the longest type-1
  centre line), kept on CTRL by the new trigger `TR_Lake_Shape_line_m`; `fn_river_search_json` reads it for `lengthM`
  and the length tie-break instead of `Lake_Shape`, which fixes production (empty `Lake_Shape`: `lengthM` was always
  null). `sp_MergeLakes`: the survivor keeps the larger `line_m`; the shape and barrier statements run behind
  `OBJECT_ID` + `sp_executesql`, so one definition fits both servers. `TR_DEL_Lake` no longer deletes shapes
  (`FK_Lake_Shape` cascades). `sp_add_lake_shape` removed (no caller). Tests: `@RiverSearchRank` TEST 11,
  `@LakeShape` TESTS 3-6 (old TEST 3 of `sp_add_lake_shape` replaced), `@LakeMerge` TESTS 13-14 (14 drops the three
  tables inside its transaction). `fn_lake_barrier_map` is created through `sp_executesql` only where its tables
  exist, so `script02_Funct.sql` stays re-runnable on production. Full suite on databases built from these sources and
  from `324de6c`: the same 35 failures (9 files), 737 vs 731 PASS lines; the new tests run against the old build fail
  (`line_m` missing; TEST 14 stops on `TR_DEL_Lake` -> `Lake_Shape`, the bug production would hit). **Applied on CTRL envionx 2026-12-07** (definitions saved first and equal to
  `324de6c`'s; `line_m` filled for 263,505 water bodies with `TR_UPD_Lakes` off for the fill, so no stamps moved; 9
  sample searches answer exactly as before; a smoke merge in a savepoint moved shape, dam and `line_m`).
  **Applied on production 2026-12-07** (check-only run first; definitions equal `324de6c`'s; backups of the
  definitions, `lake_dam` / `lake_waterfall` (bcp) and the `merge_table` rows; production's barrier rows held nothing
  CTRL lacks; `line_m` filled from CTRL for 263,499 water bodies, all equal; the three tables, `fn_lake_barrier_map`,
  `sp_add_lake_shape` and two `merge_table` rows dropped; 9 sample searches unchanged apart from `lengthM`; docapi
  `/river/search` now returns `lengthM` on production).
- 2026-12-07: **MSSQL: the map readers of shapes, dams and waterfalls removed (MySQL envmap serves them).** Dropped from
  the schema scripts: `fn_lake_barriers_json`, `fn_shapes_bbox_geojson`, `fn_shape_geojson_parts`. `fn_lake_view_json`
  no longer has `waterfalls` / `dams`: docapi 1.47.0 (`/river/description`) and the portals' "Save JSON" add them from
  envmap. Kept: tables `Lake_Shape`, `lake_dam`, `lake_waterfall` (MSSQL stays their master), `fn_lake_barrier_map`
  (`bar_deg` for the envmap loaders) and `SIDX_Lake_Shape` (distance searches in the `us_import` scripts). Tests:
  `unit_test@LakeBarriersJson`, `@ShapesBboxJson` and `@ShapeGeoJsonParts` deleted; `@LakeJson` TEST 19 now checks that
  the view has no barrier arrays. Full suite on databases built from these sources and from the previous commit: the same
  35 failures (9 files). **Applied on CTRL envionx and on production 2026-12-07** (definitions saved first; on each, 25
  sample views equal to the old answer minus the arrays).
- 2026-12-05: **MSSQL: `dbo.fn_lake_names_json`** (new): name and type of the water bodies in a JSON array of GUIDs, for
  docapi 1.47.0, whose map layers come from MySQL envmap (no lake table). Test: `unit_test@LakeNamesJson` (3), passed
  against a minimal `dbo.Lake` in `tempdb` and on CTRL envionx. **Applied on CTRL envionx 2026-12-05** (2,000 real
  water bodies: all returned, names and types equal, 11 ms). **Applied on production 2026-12-05** (same definition as CTRL; 2,000 water
  bodies: all returned, names and types equal, 364 ms).
- 2026-12-05: **envmap: `load/push_envmap.py`, a repeatable CTRL -> envmap push** for `Lake_Shape`, `lake_dam` and
  `lake_waterfall` (there was no way to bring a loaded envmap up to date). Shapes are compared by id on water body, type,
  stamp and a SHA-256 of the WKB (`sp_MergeLakes` re-links `lake_id` without a new stamp), barriers on every column with
  `bar_deg` computed now. Compare only unless `--apply`; refuses an empty source and more than 500 deletes per table;
  binary log on. Rehearsed on 294 water bodies in a throwaway MySQL 8.0: load, no-op second run, damaged copy repaired
  (missing, extra, re-linked, edited and key-swapped rows), nothing left after. A compare-only run against the droplet
  (MySQL 8.4) found all 471,036 shapes, 23,391 dams and 12,923 waterfalls in step with CTRL; nothing was applied.
- 2026-12-05: **MSSQL: the water-body map attachments and the one-lake shape reader removed (MySQL envmap has them).**
  Dropped from the schema scripts: table `lake_map` (and its `merge_table` row), `sp_add_lake_map`, `fn_lake_map_list`,
  `fn_lake_map_handler`, `fn_lake_maps_json`, `fn_lake_shape_geojson`; `sp_MergeLakes` no longer touches `lake_map`.
  Kept: `Lake_Shape`, `lake_dam`, `lake_waterfall` (MSSQL stays their master), `fn_shapes_bbox_geojson`,
  `fn_lake_barriers_json`, `fn_shape_geojson_parts`, `fn_lake_barrier_map`. `envmap/load` no longer exports or loads
  `lake_map`: a rebuild of envmap must carry that table over from the live database. Open: nothing moves envmap
  attachments when two water bodies are merged. Tests: `unit_test@LakeMap.sql` deleted, `@LakeShapeJson` replaced by
  `@ShapeGeoJsonParts` (5), map tests taken out of `@LakeJson` and `@LakeMerge`. Full suite on a database built from
  these sources: the files touched pass; 9 other files fail the same way on a build of the previous commit.
  **Applied on CTRL envionx and on production 2026-12-05** (3 `lake_map` rows saved first on each; all 3 production
  rows were found in envmap by water body and hash).
- 2026-12-03: **envmap: `fn_lake_map_pic_size` / `fn_lake_map_pic_part`** (`mysql/envmap/script02_Funct.sql`), so the
  envmap service can send a `lake_map` file in parts. One `fn_lake_map_pic` read of a 26.8 MB map (MySqlConnector
  holds a whole row in memory) went over the service's 160 MB cap. Size = `LENGTH(lake_map_pic)`, part =
  `SUBSTRING(lake_map_pic, offset + 1, length)`; both check the owner like `fn_lake_map_pic` (kept). Timing on
  mysql-local, 26.8 MB row: size 2.6 s cold / 49 ms warm, one 2 MiB part about 5 ms. Test: read TEST 14; all envmap
  tests pass (read 14, schema 7, write 7) on a throwaway local database. **Applied on the droplet 2026-12-03** with
  default database `envmap` (replicated to mysql-local): map 4 size 26,779,855, wrong owner NULL. envmap 0.1.1 uses them
  (deployed the same day): map 4 through fishfind.info, about 61 MiB peak in the 160 MB container.
- 2026-12-03: **envmap: `bar_deg` on `lake_dam` / `lake_waterfall`** (the map symbol rotation, 0..179 or NULL), so the
  website can draw dams and waterfalls from the envmap service. MySQL cannot compute it (MSSQL `fn_lake_barrier_map`
  clips the nearest shape to 1 km and takes the closest point on it: `ShortestLineTo` / `STBoundary`), so it is a copy:
  `load/export_envionx.sh` exports it with the rows, `load/bar_deg_update.sh` (CTRL) writes an UPDATE file for a loaded
  database (37 batches, 36,314 rows; 18,472 of 23,391 dams have an angle). `fn_lake_barriers_json` and
  `fn_barriers_bbox_geojson` return it as `barDeg`. Tests: schema TEST 7 (range check), read TESTS 7 and 8 (`barDeg`);
  all 27 envmap tests pass on a throwaway local database. **Applied on the droplet 2026-12-03** with default database
  `envmap` (replicated to mysql-local): the two `ALTER TABLE ... ADD COLUMN bar_deg SMALLINT NULL AFTER link_distance_m,
  ADD CONSTRAINT CK_..._bar CHECK (bar_deg BETWEEN 0 AND 179)`, `script02_Funct.sql`, then the `bar_deg_update.sql`
  file (3 s). Result on both sides: dams 18,472 of 23,391 with an angle, waterfalls 7,756 of 12,923; docapi's
  `/envmap/lake/{guid}/barriers` angles equal MSSQL `fn_lake_barrier_map` (Campbell River, 4 of 4). The generator first
  wrote `NUL` for NULL (`ISNULL` keeps the first argument's `varchar(3)`): fixed with `COALESCE` and `varchar(4)`.
- 2026-12-03: **envmap: lake_map write procedures** for the new envmap service (`efcs-backend/service/envmap`):
  `sp_lake_map_insert` / `sp_lake_map_update` / `sp_lake_map_delete` (`mysql/envmap/script02_Proc.sql`). envmap becomes
  the master of `lake_map` on the new path (the other three tables stay MSSQL copies). Port of MSSQL `sp_add_lake_map`
  dedup (owner + SHA1 of bytes and link), owner check on every update/delete, results in OUT parameters. Tests:
  `unit_test@EnvmapWrite.sql` (7) + the 19 existing envmap tests, all pass on local MySQL 8.0.46. Applied on local
  mysql-local, reached the droplet through the `envmap` replication channel.
- 2026-12-04: **envmap replication survives restarts.** A mysql-local restart had dropped the runtime channel filter
  (8 droplet envdata transactions reached the local envdata; droplet unaffected) and moved secret files stopped the
  tunnel. Filter now in `zz-envmap-replication.cnf` on both servers, droplet retries raised to 86,400, tunnel moved
  to Docker network `envmap-net` with its key copied into the container, Rancher Desktop autostart on. Details and
  commands: `mysql/envmap/replication/README.md`.

- 2026-12-03: **envmap two-way replication** (`mysql/envmap/replication/README.md`): the droplet's envmap and the
  local `mysql-local` envmap replicate to each other, channel `envmap` on each side with `REPLICATE_DO_DB = (envmap)`.
  GTID turned ON on both servers online (droplet without a restart, after a `WARN` pass over a full envdata water
  cycle), server_id 1 / 2, auto-increment 2 with offsets 1 / 2, `repl_envmap` users `REQUIRE SSL`. Link: container
  `envmap-tunnel` (`Dockerfile.tunnel`, `tunnel-entry.sh`) in mysql-local's network, one SSH connection with
  `-L`/`-R 127.0.0.1:3407` to a restricted droplet user `envmaptunnel`. Channels start from the binlog positions at
  setup (droplet binlog.000016:158, local binlog.000008:157) since both copies were already identical. Checked:
  test rows inserted on each side reached the other and cross-deletes removed them (lake_dam back to 23,391 on both),
  both channels `Yes/Yes` with 0 s lag, and envdata stays separate (job_run 575 local vs 885 droplet, unchanged).

- 2026-12-02: **New MySQL database `envmap`** (`mysql/envmap/`) for the new map service: copies of MSSQL envionx
  `Lake_Shape` (geography -> `GEOMETRY SRID 4326` + spatial index), `lake_dam`, `lake_waterfall`, `lake_map`, same names
  and columns, no foreign keys. On the debian-mysql droplet its tables live in the general tablespace `envmap` on
  volume-envmap (`tablespace_droplet.sql`; needs `innodb_directories` + a MySQL restart). Data copy:
  `load/export_envionx.sh` (bcp, text as UTF-16LE hex, WKB hex) -> `load/load_envmap.sh` (LOAD DATA, binlog off for
  the session). Tests: `envmap/UNIT_TESTS/unit_test@EnvmapSchema.sql` (6, pass on local MySQL 8.0.46). Trial load of
  25,000 shapes + all dams / waterfalls / maps on local MySQL matched MSSQL (counts, accented names, map MD5s, first
  point and length of sampled shapes). **Applied to the debian-mysql droplet 2026-12-02** (MySQL restarted 19:00 UTC for
  `innodb_directories`; tablespace file /mnt/volume_envmap/mysql/envmap.ibd, 3.8 GB): row counts, total WKB bytes
  (2,206,576,043), shape type / lake counts, map MD5s and name lengths all equal CTRL envionx; bbox queries use
  `SIDX_Lake_Shape`; the 6 unit tests pass on 8.4.13 too.
  **Read surface added the same day** (`envmap/script02_Funct.sql`, `script02_Proc.sql`): `fn_shapes_bbox_geojson`,
  `fn_lake_shape_geojson`, `fn_barriers_bbox_geojson`, `fn_lake_barriers_json`, `fn_lake_map_list_json`,
  `fn_lake_map_pic` (ports of the MSSQL readers, no lake names), plus `IX_lake_dam_lat_lon` / `IX_lake_waterfall_lat_lon`.
  Two fixes found on real data, each with a test that failed first: ERROR 1038 "Out of sort memory" for one large
  outline (the shape readers raise the session `sort_buffer_size` to 64 MB and restore it), and a 20.8 s 5-degree tile
  (every touched shape was read). New envmap-only cache `Lake_Shape_index` (length + lon/lat rectangle per shape,
  written only by the `TR_Lake_Shape_index_*` triggers, rebuilt by `sp_lake_shape_index_fill`): filled on the droplet
  in 5 min 41 s (456,469 rows, drift 0); the 5-degree tile now 2.7 s cold / 1.8 s warm, Great Slave Lake zoom 10 0.34 s,
  Toronto zoom 12 0.09 s, Great Slave Lake at detail 3000 0.11 s. Tests: `unit_test@EnvmapRead.sql` (13) +
  `unit_test@EnvmapSchema.sql` (6), all pass on local MySQL 8.0.46 and on the droplet's 8.4.13.

- 2026-12-02: **West Virginia water bodies** (fishfind `us_import\west_virginia.md`): USGS NHD + GNIS -> 8,444 new rows
  (145 lakes / reservoirs, 8,299 rivers / channels), 81 existing rows filled, 8,507 map shapes (CTRL only), 47 falls +
  120 dams, 5,819 fish pairs (WVDNR public fishing lakes, stocked trout streams, candy darter streams + GBIF), 7,871
  `state_id` (97 lakes = WVDEP lake assessment unit from EPA ATTAINS, 7,774 streams = WVDEP stream code), rivers through
  lakes (66 side-2 rows), 22 source water bodies, 72 State fixes + 16 border mouths -> WV, Kanawha / Shenandoah point
  fixes, 3,768 GNIS places in `dbo.City`, city / county / municipality / road / 3DEP height fills, 3 lake heights by
  hand. Data scripts only (`ADMIN_WRITE_*`, not in this repo). **Applied to CTRL envionx and production 2026-12-02**
  (incl. a 4-row place-field follow-up for the moved Kanawha / Shenandoah points).

- 2026-12-02: **Virginia water bodies** (fishfind `us_import\virginia.md`): USGS NHD + GNIS -> 8,210 new rows (1,202
  lakes / reservoirs, 7,008 rivers / channels), 133 existing rows filled, 8,327 map shapes (CTRL only), 88 falls + 514
  dams, 39,803 fish pairs (VA DWR VAFWIS observations, stocked trout, cold water streams, anadromous fish use areas +
  GBIF), 1,954 `state_id` = VA DEQ assessment unit (EPA ATTAINS; 147 lakes, 1,807 streams), rivers through lakes (502
  side-2 rows), 65 source water bodies, 117 State fixes + 10 Potomac mouths -> VA, Lake Champlain's 'VA' points ->
  VT / NY, 8,340 GNIS places in `dbo.City`, city / county / municipality / road / 3DEP height fills, 5 lake heights by
  hand. Data scripts only (`ADMIN_WRITE_*`, not in this repo). **Applied to CTRL envionx and production 2026-12-02**
  (all but the shapes; production counts = CTRL, verified from the log + MCP; one-off scripts deleted).

- 2026-12-01: **South Carolina water bodies** (fishfind `us_import\south_carolina.md`): USGS NHD + GNIS -> 5,022 new
  rows (1,536 lakes / reservoirs, 3,486 rivers / channels), 101 existing rows filled, 5,091 map shapes (CTRL only), 78
  falls + 386 dams, 6,126 fish pairs (GBIF; SCDNR publishes no species per water body), 413 `state_id` = SC DES
  assessment unit (EPA ATTAINS; in SC a monitoring station: 17 lakes, 396 streams), rivers through lakes (631 side-2
  rows), 103 source water bodies, 78 State fixes + 30 Savannah / Chattooga mouths -> SC, 2,680 GNIS places in
  `dbo.City`, city / county / municipality / road / 3DEP height fills, 2 lake heights and 1 lake's points by hand.
  Data scripts only (`ADMIN_WRITE_*`, not in this repo). **Applied to CTRL envionx and production 2026-12-01 (verified from the run log + MCP).**

- 2026-12-01: **Oklahoma water bodies** (fishfind `us_import\oklahoma.md`): USGS NHD + GNIS -> 5,562 new rows (2,722
  lakes / reservoirs, 2,840 rivers / channels), 106 existing rows filled, 5,628 map shapes (CTRL only; Lake Texoma's
  polygon replaced by the full 347 km2 outline on CTRL), 36 falls + 203 dams, 15,789 fish pairs (OWRB stream
  monitoring collections + GBIF), 1,275 `state_id` = Oklahoma WQS / Integrated Report waterbody id (OWRB; 333 lakes,
  942 streams), rivers through lakes (436 side-2 rows), 23 source water bodies, 78 State fixes + 3 Red River mouths ->
  OK, 155 GNIS places in `dbo.City`, city / county / municipality / road / 3DEP height fills, 9 lake heights by hand.
  Data scripts only (`ADMIN_WRITE_*`, not in this repo). **Applied to CTRL envionx and production 2026-12-01 (verified from the run log + MCP).**

- 2026-12-01: **Ohio water bodies** (fishfind `us_import\ohio.md`): USGS NHD + GNIS -> 5,325 new rows (1,242 lakes /
  reservoirs, 4,083 rivers / channels), 137 existing rows filled, 5,445 map shapes (CTRL only), 26 falls + 465 dams,
  19,341 fish pairs (GBIF), 3,432 `state_id` (448 ODNR lake ids `FIPS_lakes`, 2,984 Ohio EPA stream codes), rivers
  through lakes (247 side-2 rows), 45 source water bodies, 118 State fixes + 231 Ohio River mouths -> OH, 2,030 GNIS
  places in `dbo.City`, city / county / municipality / road / 3DEP height fills, 5 lake heights and the Licking River
  mouth by hand. Data scripts only (`ADMIN_WRITE_*`, not in this repo). **Applied to CTRL envionx and production 2026-12-01 (verified from the run log + MCP).**

- 2026-12-01: **New Mexico water bodies** (fishfind `us_import\new_mexico.md`): USGS NHD + GNIS -> 7,839 new rows
  (5,538 lakes / reservoirs, 2,301 rivers / channels), 61 existing rows filled, 7,890 map shapes (CTRL only), 38 falls +
  167 dams, 2,560 fish pairs (NMDGF Fishing Access sites + Special Trout Waters + GBIF), 306 `state_id` = NMED
  assessment unit (EPA ATTAINS), rivers through lakes (199 side-2 rows), 143 source water bodies, 66 State fixes, 1,389
  GNIS places in `dbo.City`, city / county / municipality / road / 3DEP height fills, 2 lake heights by hand. Data
  scripts only (`ADMIN_WRITE_*`, not in this repo). **Applied to CTRL envionx and production 2026-12-01 (verified from the run log + MCP).**

- 2026-12-01: **New Jersey water bodies** (fishfind `us_import\new_jersey.md`): USGS NHD + GNIS -> 2,289 new rows
  (952 lakes / reservoirs, 1,337 rivers / channels), 114 existing rows filled, 2,414 map shapes (CTRL only), 8 falls +
  466 dams, 4,134 fish pairs (NJ Fish & Wildlife anadromous fish streams + trout stocked lakes / streams + GBIF), 354
  `state_id` = NJDEP assessment unit (HUC14, EPA ATTAINS; rivers only), rivers through lakes (363 side-2 rows), 34
  source water bodies, 115 State fixes + 28 border-water mouths -> NJ, 2,201 GNIS places in `dbo.City`, city / county /
  municipality / road / 3DEP height fills, 3 lake heights and the Russia Brook mouth by hand. Data scripts only
  (`ADMIN_WRITE_*`, not in this repo). **Applied to CTRL envionx and production 2026-12-01 (production verified from its log + MCP).**

- 2026-12-01: **North Carolina water bodies** (fishfind `us_import\north_carolina.md`): USGS NHD + GNIS -> 10,783 new
  rows (1,547 lakes / reservoirs, 9,236 rivers / channels), 172 existing rows filled, 10,942 map shapes (CTRL only),
  136 falls + 1,173 dams, 21,179 fish pairs (GBIF; NCWRC publishes no species per water), 1,399 `state_id` = NC DWR
  assessment unit (EPA ATTAINS), rivers through lakes (476 side-2 rows), 85 source water bodies, 138 + 1 State fixes
  (New River mouth NC -> WV), 3,678 GNIS places in `dbo.City`, city / county / municipality / road / 3DEP height
  fills, 5 lake heights by hand. Data scripts only (`ADMIN_WRITE_*`, not in this repo). **Applied to CTRL envionx
  and production 2026-12-01 (prod_nc.log verified).**

- 2026-12-01: **Wyoming water bodies** (fishfind `us_import\wyoming.md`): USGS NHD + GNIS -> 8,778 new rows (2,864
  lakes / reservoirs, 5,914 rivers / channels), 75 existing rows filled, 8,817 map shapes (CTRL only), 219 falls + 189
  dams, 6,685 fish pairs (WGFD Wyoming Fishing Guide + GBIF), 3,921 `state_id` = WGFD WaterID, rivers through lakes
  (694 side-2 rows), 500 source water bodies, 38 + 1 State fixes (Niobrara River mouth WY -> NE), 500 GNIS places in
  `dbo.City`, city / county / municipality / road / 3DEP height fills, 6 lake heights by hand. Data scripts only
  (`ADMIN_WRITE_*`, not in this repo). **Applied to CTRL envionx and production 2026-12-01** (production without shapes; log verified, counts equal).

## 2026-12-01 — staged native fish-assignment editor

Added reusable vw_lake_fish_assignment for the full editor's replacement/history/owned-delete behavior, reusing unchanged spAddFish for suggestions. Reconciled source lake_fish.sid to verified deployed IDENTITY(1,1) NOT NULL; no live ALTER. Six failing-first regressions pass; fresh suite has 740 PASS and the same 15 baseline failures. Core has 624 passing checks plus 16 original-handler localhost checks. The view was **applied to production 2026-12-28**. See mssql/LAKE_FISH_EDITOR_CONTRACTS.md.

## 2026-12-01 — staged native water-body photo editor

Added reusable vw_lake_image for native photo listing/count/owner-checked reads and deletion. Uploads reuse sp_add_lake_image unchanged. Four failing-first transaction tests pass; fresh suite has 734 PASS and the same 15 baseline failures. Core image fixtures match compiled legacy byte-for-byte. The view was **applied to production 2026-12-29**. See mssql/LAKE_PHOTO_EDITOR_CONTRACTS.md.

## 2026-12-01 — staged native water-body description save

Added sp_lake_description_save for Core NativeLakeDescriptionCommands, preserving legacy ordered blocks, station assignments, live NoFish guard, secondary-ID warning and existing finalization. Eight failing-first rollback-only regressions pass; fresh suite has 730 PASS and the same 15 baseline failures. The procedure was **applied to production 2026-12-29**. See mssql/LAKE_DESCRIPTION_EDITOR_CONTRACTS.md.

- 2026-12-01: Added the native habitat editor save contract, reusing sp_update_interval and
  preserving TFishEditor field/rule scope, display-name audit and best-effort save phases.
  Reconciled the schema source's fish_Rule.editor type to the read-only verified deployed
  varchar(128); no live ALTER. Nine regressions fail first and pass afterward. Fresh-schema
  suite: 722 PASS, the same 15 baseline failures. See mssql/FISH_HABITAT_EDITOR_CONTRACTS.md.
  No production deployment or data changes.

- 2026-12-01: New index `IDX_Tributaries_Edit` on `dbo.Tributaries ([Country], [State]) INCLUDE (Main_Lake_id,
  Lake_id)` for the lake editor (`mssql/script01_createTable.sql`). Fresh build from the sources is clean and has the
  index; the unit test suite was not run. Not applied to CTRL or production.

- 2026-11-30: **envdata weather history kept 30 days, not 15** (rule: every station has a month of weather history).
  `sp_clean_old_weather_data(NULL)` now deletes `weather_day` / `station_pressure_day` older than 30 days, and the
  all-stations `sp_fill_pressure_state` run deletes pressure history older than 30 days (it also cut at 15). Tests:
  `unit_test@EnvdataRetention.sql` TEST 3 (30-day boundary) and `unit_test@EnvdataPressure.sql` TEST 12 (new), both
  failing first; envdata suite 70 PASS. Days already deleted on the droplet do not come back; they need a backfill.

- 2026-11-30: Added local-only native tributary editor add/delete contracts, reusing
  sp_add_tributary without changing its reciprocal rules. Savepoint rollback covers forward rows
  and trigger effects; delete retains the legacy visibility/side guard. Eight regressions fail
  first and pass afterward. Fresh-schema suite: 713 PASS and the same 15 baseline failures.
  See mssql/TRIBUTARY_EDITOR_CONTRACTS.md. No table changes. Applied to production 2026-12-28.

- 2026-11-30: **MySQL news: `sp_MergeLakes(merged lake, survivor)`, the news half of a lake merge**
  (`mysql/script02_Proc.sql`; called by hand from the Winhost control panel). Same name and argument order as the
  MSSQL `dbo.sp_MergeLakes`, which cannot reach the news database: after `exec dbo.sp_MergeLakes @fromLake, @toLake`
  run `CALL sp_MergeLakes('<fromLake>', '<toLake>')`. It moves every article on the merged water body to the survivor,
  row by row by primary key (photo-BLOB rule), stores the id in lower case, and is not an edit (`news_stamp`, `stamp`,
  `edit_stamp` stay). A NULL id or the same id twice is SQLSTATE 45000; a re-run moves 0. Result row: `moved`.
  - Found after the Leech Lake merge (e26952a3 into 7caa9c49) left that lake's news on the deleted id.
  - Tests: new `mysql/UNIT_TESTS/unit_test@NewsLakeMerge.sql` (6), seen failing first (procedure missing); whole
    MySQL suite 54 PASS / 0 FAIL on a local MySQL 8.0.46. The control-panel script was rehearsed on a local copy
    without the procedure: created it, moved 2 Leech articles (one stored in upper case), kept `edit_stamp`, re-run 0.
  - `envdata` (water/weather) needs no merge: `station.lake_id` is rewritten from MSSQL `WaterStation` by the hourly
    full station mirror (`env.fn_station_list`, the full list every run).
  - **Applied to Winhost 2026-11-30 (by the user, MySQL Workbench)**: procedure created, Leech Lake call run; after:
    0 articles on e26952a3, 5 on 7caa9c49. The one-off `ADMIN_WRITE_news_merge_lakes.sql` is deleted. docapi's lake
    news panels show the change after their daily clear (`NewsCacheEvictor`).

- 2026-11-30: Added the authorized local-only native regulation editor contracts. Extended
  sp_regulation_upsert with optional editor identity/ID support while retaining docapi defaults;
  added clone/delete/load procedures and the shared zone-species function. Eight rollback-only
  regressions pass after failing first. The full suite has the same 15 failures as unchanged main.
  See mssql/REGULATION_EDITOR_CONTRACTS.md. No production deployment or table changes.

- 2026-11-30: **`sp_MergeLakes` rewritten: the survivor's values win, nothing that points at the merged row is lost**
  (`script02_Proc.sql`; called by hand from `tools/lakeeditor.sql` and one-off merge scripts; signature unchanged).
  Found testing `exec sp_MergeLakes 'e26952a3-…' (Leech Lake, MN import), '7caa9c49-…' (older LEECH LAKE)` on CTRL:
  the survivor lost the merged row's map shape (`Lake_Shape` cascades), `state_id`, `geom` and its outflow to the Leech
  River, and both of its points became the merged row's source point. Fixed:
  - lake fields and Tributaries points fill only the survivor's gaps (source to source, mouth to mouth); an unlinked
    survivor point gives way to the merged row's linked one; no self link is left on the survivor;
  - `Lake_State` is moved (the old second block re-moved `lake_fish` instead, so water states were cascade-deleted);
  - `Lake_Shape` united / moved; `lake_fish` keeps the survivor's row for a shared species and inserts the rest (so
    `TR_insLakes_Fish` sets `IsFish` and `fish_location`), `lake_bytefish` follows; the merged GUID fills `secondary_id`;
  - newly moved: `regulations` (its NO ACTION FK made the final delete fail), `fish_record` (cascade-deleted before),
    `catch_memo`, `catch_pending_fish`, `user_spot`, `lake_map`, `fish_Rule`; unique-key duplicates are dropped;
  - one transaction / savepoint: an error is still shown as the ErrorNumber ... ErrorMessage row (kept on request),
    then the merge is rolled back and the error raised (before, the row was all, and the half-done merge stayed); a
    missing survivor and the same id twice raise before anything is written instead of deleting the row.
  - Still not covered: MySQL `news.lake_id` (news is not in SQL Server since 2026-09-21).
  - Tests: new `UNIT_TESTS/unit_test@LakeMerge.sql` (12), all seen failing on the old procedure first;
    `LakeCgndm` 11-12 and `LakeWaterfallDam` 10 still pass. Leech Lake merged in both orders on CTRL inside a rolled-back
    transaction: shape, state_id, geom, outflow, 48 fish, 9 river links kept.
  - **Applied 2026-11-30 (procedure only): CTRL envionx, local envionx, production** (DB_111487_fish: 124 columns
    checked, new version confirmed). Leech Lake (e26952a3 into 7caa9c49) merged on CTRL, production and local envionx 2026-11-30
    (prod: 48 fish, 9 links, Leech Lake River outflow, no reference left to the old id; one-off script deleted).
  - `iscold` (on the live `Lake` tables, not in `script01_createTable.sql`) is not merged: schema drift, left as is.

- 2026-11-30: **Tennessee water bodies** (data only, no object change; `us_import/tennessee.md`). USGS NHD + GNIS:
  10,386 new (1,075 lakes / ponds / reservoirs, 9,311 rivers), 131 filled (6 by hand: Mississippi River onto the
  LA-mouthed row, Watts Bar / Fort Loudoun / Normandy / Norris onto their older misspelt or 'Reservoir' rows, Smith Fork
  Creek), 174 falls + 1,091 dams; 12,258 fish pairs (TWRA trout stocking, EBTJV 2024 wild brook trout patches, GBIF);
  `state_id` = TDEC assessment unit id (EPA ATTAINS 2026) on 111 lakes and 2,436 rivers; 82 older points inside TN
  State NULL / LA / MN / KY / VA -> TN. Finishing fills: city, municipality / county, mouth road, 3DEP heights (+ the
  new rows' points in neighbour states). **Applied to CTRL envionx 2026-11-28/30** (+ 10,560 map shapes, CTRL-only).
  **Applied to production 2026-11-30** (no shapes; counts identical to CTRL); one-off scripts deleted. CLOSED.

- 2026-11-26: **Montana water bodies** (data only, no object change; `us_import/montana.md`). USGS NHD + GNIS: 13,391
  new rows (3,209 lakes, 10,182 rivers / channels), 121 filled, 13,500 shapes (CTRL only), 260 falls + 150 dams; MT FWP
  stocking + Fish Distribution + GBIF: 20,613 fish pairs; `state_id` = MT FWP water LLID on 11,385 rows; rivers through
  lakes (678 side-2 rows), 445 river sources = their water body, 81 State fixes, 1,353 GNIS places in `dbo.City`, city /
  county / municipality / road / 3DEP height fills, 8 lake heights fixed. CTRL envionx + production applied (verified from prod_mt.log).

- 2026-11-26: **Step 8 of the env_service plan: the legacy water/weather objects are gone from the schema sources**
  (nothing reads or writes them since step 7 on 2026-11-25: the portals and docapi read env_service, the collectors
  write MySQL envdata, the fish model / map pins / data stamp read `env.StationState` / `env.StationDay`). Removed from
  script01/02 (129 batches, deletions only): tables `WaterData`, `weather_Forecast`, `ows_meteo`, `CurrentWaterState`,
  `StationPressureDay`, `weather_gov_station`, `weather_station_coverage`, `StationFailure` with their constraints,
  indexes and triggers (`TR_insWaterData`, `TR_CurrentWaterState`, `TR_ows_meteo`, `trg_WaterStation_AI_ows_meteo`);
  views `vw_WaterData`, `vScienceView`, `vMapView`, `vwWaterStation`, `vwWeatherForecastToDay`,
  `fn_get_koef_fish_station_oxygen|ph|velocity`; the dbo functions and procedures that read or fed them (incl.
  `fn_fish_location_today`, `fn_fish_reasoning_json`, `fn_forecast_plot_json`, `fn_forecast_stations_json`,
  `fn_lake_weather_json`, `fn_plot_weather`, `fn_station_weather_today`, `fn_catch_weather_snapshot`,
  `spTotalUpdateProbability`, `sp_fill_flow_state`, `sp_fill_pressure_state`, the ingest and cleanup procedures) and
  `env.fn_probability_diff`. Inventory from `sys.sql_expression_dependencies` plus a text search on prod; the only
  outside references were comments. Tests: 15 files that tested only these objects deleted; the batches that used them
  trimmed from CatchMemo, EnvForecast, EnvProbability, FlowResponse, LakeJson, SchemaReferences, WaterStation503Backoff.
  A fresh build from the edited sources runs clean, with no leftover object and no unresolved reference to one.
  FishLocationToday, FlowFactor, MoonGate, PressureFactor and FishSpawnProbability now test the fish model through the
  env twins (`env.fn_fish_location_today`, `env.fn_fish_reasoning_json`, `env.sp_update_probability` with
  `probability_source = 'env'` set inside the test): seeds go to `env.StationState` / `env.StationDay` (pressure in
  mm Hg), and the FlowFactor / MoonGate / PressureFactor stations now fill every NOT NULL column (they never built on a
  fresh database before). 34 of 34 pass on a fresh build. Prod: `mssql/Docs/ADMIN_WRITE_step8_drop_legacy_water_weather.sql`
  (git-ignored, deleted once applied): **APPLIED to prod 2026-11-26 ~04:15 UTC** after the owner's database backup (805 -> 728
  objects, none of the list left, no unresolved reference; map pins, plot, data stamp and env_service's hand-over fine;
  dbo.LogException empty).

- 2026-11-25: **Map pins and the General tab's data stamp read env_service's tables** (env_service plan step 7, so they
  keep working once the Java pushers stop feeding `CurrentWaterState` / `weather_Forecast` / `WaterData`; built + tested
  locally, NOT applied to prod). script02_Funct: `dbo.fn_map_location` now holds the one implementation of the pin rule
  on `env.StationState` (a reading with a value in the last 15 days) and `env.StationDay` (a forecast day from today on),
  UTC; `env.fn_map_location` became a pass-through to it (one implementation; `env.fn_forecast_stations_json` unchanged).
  `dbo.fn_map_location_trial` uses the same two checks (no `SCHEMABINDING` on either any more: they read the `env` schema).
  `dbo.fn_lake_view_info`'s `science` node (the river viewer's data stamp) = the newest `env.StationState.ts` of the
  water body's stations instead of `MAX(WaterData.stamp)`. Tests: `unit_test@MapLocation.sql` seeds `env.StationState` /
  `env.StationDay` instead of the legacy tables and no longer inserts an explicit `sid` (an IDENTITY: the tests could not
  run at all), 7/7, the positive cases failing against the old functions; `unit_test@LakeViewInfo.sql` TEST 3 (data stamp
  from env), failed first. Every other test file's local result is identical before and after. Prod:
  `mssql/Docs/ADMIN_WRITE_step7_env_readers.sql` (git-ignored; delete once applied), then check `dbo.LogException`.

- 2026-11-25: **The forecast documents on schema `env`** (env_service plan step 6b; applied to prod SQL Server + debian-mysql 2026-11-24 23:30 UTC with env_service 0.4.0).
  script02_Funct: `env.fn_map_location` (dbo.fn_map_location with the pin rules on `env.StationState` / `env.StationDay`,
  UTC), `env.fn_forecast_stations_json` (on it), `env.fn_fish_reasoning_json` (dbo.fn_fish_reasoning_json on `env.*` and
  `env.fn_fish_location_today`; pressure in mm Hg: `pressure.mm`, `swingMm`, `change1d` = today's mm - yesterday's,
  `series[].mm`; no weather blocks and no `water.velocity`, env_service adds the weather from envdata),
  `env.fn_forecast_plot_meta_json` (the plot's names and links). Functions only: no table (see the 2026-11-24 outage).
  Tests `unit_test@EnvForecast.sql` 4/4 (failed first): the stations document is byte-identical to the dbo one on 553
  stations; reasoning matches the dbo score, factors, states, notes and week. envdata view `v_water_day` (the daily
  means the plot draws; `unit_test@EnvdataRead.sql` test 4, suite 69/69). Prod: `mssql/Docs/ADMIN_WRITE_env_step6b.sql`
  (proven twice locally; ends with a website error-log check); CTRL: `ctrlLogBag/pending/20261125-03_env_step6b.sql`.

- 2026-11-25: **envdata read views for env_service's REST API** (plan step 6a; applied to debian-mysql envdata 2026-11-24 with env_service 0.3.0; was
  debian-mysql). `v_station_info` (every station: identity + water-body link, no back-off columns; read whole by the
  env_service station cache) and `v_weather_day` (stored weather of any day with that day's pressure state; callers
  filter by sid + date range, a primary-key range, unlike the windowed `v_station_day`). Tests
  `unit_test@EnvdataRead.sql` 3 (all failed first), suite 68/68 on local 8.0.46. Apply = the whole
  `script01_createView.sql` (CREATE OR REPLACE; runbook env_service `docs/do-update.md` "Step 6a").

- 2026-11-25: **The fish model on schema `env`, behind a switch** (env_service plan step 5; built, local envionx only).
  `env.Setting` (script01), `env.fn_probability_source()`, `env.fn_fish_location_today` (= dbo.fn_fish_location_today on
  `env.StationState` / `env.StationDay`; oxygen older than 7 days ignored), `env.fn_probability_diff()` (script02_Funct),
  `env.sp_update_probability`, `env.sp_push_species` (script02_Proc). `dbo.spTotalUpdateProbability` returns at once while
  `probability_source` = 'env'. Tests `unit_test@EnvProbability.sql` 5/5 (failed first): both functions give the same
  newToday on 10,063 rows with all flow and pressure states in play. Prod: `mssql/Docs/ADMIN_WRITE_env_step5.sql`
  (proven from scratch and twice; changes nothing while the setting is empty), then `ADMIN_WRITE_env_cutover.sql`;
  daily comparison `prod_step5_diff.sql`. CTRL: `ctrlLogBag/pending/20261125-02_env_step5.sql`. Note:
  `unit_test@FishLocationToday.sql` inserts explicit WaterStation.sid, so it passes only in the harness database (live
  envionx has sid as IDENTITY).

- 2026-11-25: **Schema `env` (SQL Server), env_service's boundary** (env_service plan step 4, built, applied to local
  envionx only). `env.StationState` / `env.StationDay` (pressure in mm Hg) + table types `env.StationStateRows` /
  `env.StationDayRows` (script01_createTable), `env.fn_station_list()` (script02_Funct: every WaterStation with a
  coordinate + `hasFish` from lake_fish), `env.sp_push_station_state`, `env.sp_push_station_day`, `env.sp_station_day_trim`
  (script02_Proc). Nothing reads `env` until step 5. Tests `unit_test@EnvHandOver.sql` 4/4 (all failed first). Found:
  the live `WaterStation.sid` is an IDENTITY and `lat`/`lon`/`country`/`locName` are nullable, unlike script01.
  Prod: `mssql/Docs/ADMIN_WRITE_env_schema.sql` (guarded, proven from empty and twice), not applied. CTRL: queued as
  `ctrlLogBag/pending/20261125-01_env_schema.sql`.

- 2026-11-25: **envdata `sp_water_backfill`** (one-off load of MSSQL WaterData by EnvService.Migrator, env_service plan
  step 3): already-converted rows of many stations per call, existing values win, unknown stations and empty rows skipped,
  `station_current` refreshed. Tests `unit_test@EnvdataBackfill.sql` 5 (all failed first), suite 65/65 on local 8.0.46 and
  on debian-mysql 8.4.13; applied to `envdata`. Found while rehearsing: `WaterData.pressure` units are per station (mm Hg
  704..716, hPa ~1,013, and 845..885 hPa STATION pressure at high Utah gauges), so > 800 = hPa.

- 2026-11-25: **MySQL `envdata` applied on debian-mysql** (8.4.13): the `mysql/envdata` tests 60/60 there first (throwaway
  database), then the schema into `envdata` (10 tables, 8 views, 20 procedures, 34 day partitions). Accounts
  `waterservice` / `weather` (EXECUTE + the views each reads, REQUIRE SSL). No data until waterservice / weather 11.0.0
  are deployed.

- 2026-11-25: **MySQL `envdata`: the water/weather schema (built, not applied anywhere).** New `mysql/envdata/`
  (own build + harness; AGENTS.md "MySQL envdata"): 10 tables (`station` mirror + ingest state, `water_reading`
  partitioned by day, `station_current`, `water_reading_day`, `weather_raw`, `weather_day`, `station_pressure_day`,
  `weather_gov_station`, `provider_coverage`, `job_run`), 8 views, 20 procedures, ported from the MSSQL objects the
  C# waterservice / weather and the fish model use. Pressure stored in mm Hg; front rules restated (4.5 / 3.0 mm,
  strength 7.5 .. 11.25 mm). Fixed on the way (MSSQL keeps the bugs until it is retired): US pH was stored truncated
  and divided by 10 (`CurrentWaterState.ph` 0.0 .. 0.88 for all 538 US stations locally); "% saturation" dissolved
  oxygen overwrote mg/L; only the first USGS series of a new day reached `CurrentWaterState` (trigger fired on INSERT
  only); an unmapped series wrote an empty `WaterData` row; unknown `tmHigh` was stored as 0 degC and could read as
  ice; `WaterData.pressure` holds mm Hg before 2026-11-13 and hPa after (the backfill must convert by value).
  Tests: `envdata/UNIT_TESTS` 60/60 on MySQL 8.0.46 (4 mutations re-checked: 3 caught; the 4th, the time bound in
  `sp_station_current_refresh`, is only a read bound). **Parity on local envionx** (5.8 M readings to 2026-11-13,
  147 k forecast rows): flow state, median, ratios and peak day identical for all 7,433 stations; pressure state,
  front date and season identical for all 69,630 station-days (3,455 fronts); strength differs by <= 0.01 on 2 %
  (mm rounding). Full fills: flow 15 s, pressure 14 s (47 s before the named-window rewrite).

- 2026-11-21: **Account types, a bitmask (built, not on prod).** `dbo.UserType` (bit, code, name, sort: 1 registered,
  2 paid, 4 scientist, 8 editor, 16 ai_agent, 32 admin) and `dbo.Users.userType int` (default 1, any combination).
  `CH_Users_userType_admin`: the admin bit always comes with paid + scientist + editor and with `access = 255`
  (cproxy's admin test), `CH_Users_userType_bits`: 1..63. `dbo.sp_user_type_set` is the only writer (adds 14 to an
  admin mask, moves `access`, refuses unknown bits and an admin demoting themselves); `fn_user_type_list`,
  `fn_user_type_get` (mask + codes + names). `TR_Users_SyncOutbox` / `sp_users_sync_outbox_take` carry the mask to
  cproxy. Tests: `unit_test@UserType.sql` 7/7, `unit_test@UsersSyncOutbox.sql` temp tables widened. Applied to local
  envionx; the migration (`ADMIN_WRITE_user_type.sql`, not committed) was also proved on a production-shaped copy in a
  rolled-back transaction (2 admins -> 47). CTRL down: queued in ctrlLogBag. Prod: not applied.
- 2026-11-20: **The moon factor counts only for a moon-sensitive fish. LIVE on prod 2026-11-20.**
  `dbo.fn_fish_location_today` read any fish's `fish_lunar_catch_probability` curve, so pink salmon and kokanee
  (curves kept from before the 2026-10-21 per-species check, `fish_moon_sensitive` = 0) still had their chance moved
  by the moon while the Reasoning page said the phase was not counted: on 2026-11-20 kokanee x 0.625 at 815 stations
  and pink salmon x 0.53 at 554. lunarFactor is now 1 unless `fish_moon_sensitive` = 1; the curves stay for
  `get_fish`. Tests: `unit_test@MoonGate.sql` (3; tests 1 and 3 failed first), `@FlowFactor` 6/6. Checked on prod
  through the gateway: kokanee at Okanagan Lake (curve 60 of 80) x 1, walleye (60 of 78) still x 0.769. CTRL skipped.

- 2026-11-19: **Service request counts for `stats/Default.aspx` (per hr / day / month).** `ServiceStatus.requestTotal`,
  new `dbo.ServiceRequestCount` (5-minute buckets, FK cascade), `dbo.sp_service_request_count_add`, `@requests` on
  `dbo.sp_service_status_report` (services send a running total; its growth is counted, a restart counts from zero, a
  stale message counts nothing, buckets over 31 days deleted), `requestsHour` / `requestsDay` / `requestsMonth` on
  `dbo.fn_service_status_list`. Tests: `unit_test@ServiceStatus.sql` TEST 11-16 (failed first). Applied to local envionx.

- 2026-11-19: **Discharge (river flow) factor in the fish forecast. LIVE on prod 2026-11-19.** `fish.fish_flow_group`
  (A..I, 248 fish by genus, `flow_groups.csv` at the workspace root), `dbo.flow_response` (63 factor rows, STABLE = 1,
  at most 1.3, group I always 1, G only in spawn months), 7 flow columns on `CurrentWaterState`,
  `dbo.fn_station_flow_state(@mli, @at)` (SPATE / RISING / DROPPING / SETTLED / STABLE / FALLING / LOW from daily mean
  discharge ratios), `dbo.sp_fill_flow_state` (called first by `spTotalUpdateProbability`, skips data under 6 h old),
  `flowFactor` in `fn_fish_location_today`, and `factors.flow` / `flow` / `week[].flowFactor` in
  `fn_fish_reasoning_json`. Research: `discharge_response_review.md`. Tests: `unit_test@FlowResponse.sql` (6),
  `@StationFlowState` (11), `@FillFlowState` (3), `@FlowFactor` (6). **Prod-only collation trap fixed before the
  apply:** `sp_fill_flow_state`'s `#f` text columns are `COLLATE DATABASE_DEFAULT`, since prod's tempdb is Cyrillic and
  its database SQL_Latin1, so the `#f.mli = CurrentWaterState.mli` join raised Msg 468, which `spTotalUpdateProbability`
  swallows (prod would never have filled a state). Rehearsed on a SQL_Latin1 database built from `ffi2.sql`. Verified
  live: 40 walleye stations near Kitchener filled at 09:30 UTC; Speed River below Guelph RISING, flow 1.12, today 73.
  CTRL skipped (user decision).

- 2026-11-15: **Water bodies near a point (envfish-droid P1-09, docapi 1.34.0 `GET /news/near`).** New
  `dbo.fn_lakes_near_json(@lakes, @lat, @lon, @radius_km)`: which of a JSON list of lake ids lie within the radius,
  nearest first, by great-circle km to the nearer of source and mouth (`vw_lake`); NULL for a bad point/radius/list,
  `[]` when none. Tests: `unit_test@LakesNear.sql` (5; failed first). Applied to local envionx.

- 2026-11-15: **`dbo.fn_read_fish_edit_list` is now an inline TVF.** The multi-statement version built every
  fish (1,063) into a table variable with 10 UPDATEs before `wfFishViewer.LoadHabitat`'s `WHERE fish_id =` applied;
  the fish page hit the 30 s command timeout 24 times on prod since 2026-10-27 (plus 4 in `LoadUnEditedFish`). Same
  columns in the same order; one fish 1,841 ms -> 2 ms locally. Tests: `unit_test@FishEditList.sql` (3; TEST 1 failed
  on the old function). **LIVE on prod 2026-11-15** (all 1,063 rows identical before/after, Smallmouth Bass page
  renders its habitat); local envionx applied; CTRL queued in `ctrlLogBag/pending` (CTRL unreachable).

- 2026-11-14: **Map shapes by bounding box (envfish-droid P0-10, docapi 1.33.0).** New `dbo.fn_shapes_bbox_geojson(west,
  south, east, north, zoom, limit)`: the `Lake_Shape` shapes crossing a box as GeoJSON, each `Reduce`d to one 256-px
  pixel at the zoom and left out when under two pixels long, longest first, `truncated` past `limit` (default 500,
  cap 2000); NULL for a box that is not one or is over 5 degrees. New spatial index `SIDX_Lake_Shape`
  (`GEOGRAPHY_AUTO_GRID`): writes to `Lake_Shape` now need `QUOTED_IDENTIFIER`/`ANSI_NULLS` ON (`sqlcmd -I`). The WKT ->
  GeoJSON conversion moved out of `fn_lake_shape_geojson` into the inline function `dbo.fn_shape_geojson_parts`, shared
  by both (same output; empty parts are now skipped). Tests: `unit_test@ShapesBboxJson.sql` (8); `unit_test@LakeShapeJson.sql`
  tests 7-8 had been failing since the hash column was dropped (2026-10-20: they still inserted `Lake_Shape_hash`), fixed,
  8/8 pass. Applied to local envionx; CTRL queued in `ctrlLogBag/pending`; prod: `ADMIN_WRITE_p010_map_shapes.sql`.

- 2026-11-13: **US water readings are stored metric; the forecast objects return metric for every country.**
  The user's rule: the database stores metric everywhere, and the website shows US units to a US *visitor*.
  `sp_push_us_water_data` (both waterservice collectors) had three faults: ft3/s was stored as **m3/h**
  (x 101.941; Canada is m3/s); the unit check missed the collectors' unpadded strings (`in ft`, `feet`,
  `feet per second` matched only `' in ft'` etc.), so those were stored as sent; and the conversion ran only in the
  MERGE's UPDATE branch, so the first reading of each day (and `CurrentWaterState`, filled from the INSERT by
  `TR_insWaterData`) kept the raw ft3/s and ft. Now the unit is trimmed and converted in the source rows, both
  branches store level m, discharge m3/s, velocity m/s, wind km/h, precipitation mm, pressure hPa (integer
  columns rounded). `fn_forecast_plot_json`, `fn_plot_weather`, `fn_fish_reasoning_json` and `vScienceView`
  return what is stored, metric for every station (`vScienceView` used to multiply US discharge and velocity by
  35.3147 and elevation by 3.28084: Missouri at Sioux City showed 93.6 million "ft3/s"). Kept from the first
  version of this change: `fn_forecast_plot_json` lost its dead degF UPDATE (it ran before `tm` was filled), its
  lists are varchar(2000) and it has a metric `units` object; `fn_fish_reasoning_json` trims `country` (was
  "US "). `fn_plot_weather` is unchanged from main. Callers: waterservice WaterDataRepository (C# + Java);
  FishTracker Forecast/Plot, Science, Reasoning; aspcore ForecastRepository; docapi /forecast/plot, /reasoning.
  `WaterData.velocity` is tinyint, so velocities in m/s round to whole numbers (left as is).
  Test: `unit_test@ForecastUsUnits.sql` 8 (all 8 failed first, then passed). One-off migration, guarded by the
  extended property `dbo.WaterData.us_units_metric`: US `WaterData.discharge` / 3600, US `CurrentWaterState`
  discharge x 0.0283168 and elevation x 0.3048. Raw-insert rows in `WaterData` (a day with a single push) cannot be
  told apart and stay off until they age out (15 days). Applied to local envionx (105,324 + 9,383 rows; Sioux City
  736 m3/s = 26,000 ft3/s, 3.22 m; a second run skipped). CTRL queued in ctrlLogBag.
  **Prod: `ADMIN_WRITE_forecast_us_units.sql` right after the FishTracker.dll + Plot.aspx upload.**

- 2026-11-13: **New `dbo.fn_forecast_stations_json(@fish_id, @lat, @lon, @radius_km, @country, @limit)`** for the
  envfish-droid Forecast tab (docapi `GET /api/v1/forecast/stations`). It is the website's Planning.aspx map
  (`dbo.fn_map_location`: water AND weather AND fish, `today` from `dbo.fish_location`) cut to a radius around the
  caller, nearest first: `{fishId, fish, lat, lon, radiusKm, country, limit, total, stations:[{sid, name, lat, lon,
  country, state, county, today, marker, distanceKm}]}`. `marker` = `today / 10 - 1`, the map's pin colour index.
  Radius 1..500 km (NULL 100), limit 1..200 (NULL 50), `@country` NULL = both countries; unknown fish = NULL. It
  reuses `fn_map_location`, so the map rule lives in one place. Test: `unit_test@ForecastStationsJson.sql` 7 (all
  failed first on the missing function). The other two forecast endpoints need no new object: they call
  `fn_forecast_plot_json` and `fn_fish_reasoning_json`. **Applied to production 2026-11-13** (verified: Laurel Creek first, 89 stations within 100 km). CTRL not yet (unreachable that day).

- 2026-11-09: **Ontario fishing access points imported into `dbo.Spot`** (LIO *Fishing access points*, FISHING_ACCESS_POINT
  export of 2026-10-29, Open Government Licence - Ontario, 2,430 points). **Schema** (`script01_createTable.sql`): `dbo.Spot` gained
  nullable `spot_name`, `spot_type`, `spot_parking`, `spot_owner`, `spot_surface`, `spot_access`, `spot_fee`, `spot_info_url`,
  `spot_comment`, `spot_verified`, `spot_verified_by`, `spot_source`, `spot_source_id`, `spot_source_stamp`, a filtered unique
  index `UX_Spot_source (spot_source, spot_source_id)` and `IX_Spot_lake_Id`. The 376 rows of 2014 keep NULLs. Photo links are
  not loaded (internal ministry file-share paths). **Objects** (`script02_Proc.sql`): `dbo.sp_spot_upsert` (JSON in, one row per
  source id, a re-run changes nothing) and `dbo.sp_spot_link_by_name` (un-assigned spot gets the lake its name says, within
  `@max_km`, default 20; longest lake name wins, then nearest). Tests: `unit_test@SpotImport.sql` (5) and
  `unit_test@SpotLinkByName.sql` (4), all failed first (missing columns), pass now; full suite 684 PASS. **Applied 2026-11-09 to
  CTRL envionx and production**: columns and indexes by an idempotent patch (`ontario_spots/spot_columns_live.sql`), procedures, then
  `ontario_spots/Import-LioSpots.ps1` (one transaction, `-DryRun` rolls back): 2,430 inserted, 1,159 linked to a lake (1,019 boat
  launches, 108 shoreline, 32 enhanced shoreline), second run 0/0/0, 2014 rows untouched; `fn_lake_view_info` returns 25 spots
  for Lake Muskoka. **Production** (after a read-only dry run that matched CTRL link for link): column patch, procedures from their own blocks, then the import in one transaction that commits only on exactly 2,430 inserted / 1,159 linked; a second run 0 / 0 / 0, prod identical to CTRL on all 2,430 rows, 2014 rows untouched, no spot points at a missing lake; the live river viewer draws 25 spots for Lake Muskoka. Rollback: delete the rows where `spot_source = 'LIO-FAP'`. Source files and
  notes: `F:\envionx\data\spots_on`, `ontario_spots/README.md`.

- 2026-11-09: **`dbo.Spot.lake_Id` repaired with the new `dbo.sp_spot_relink`.** All 376 spots are Ontario points loaded in
  2014 with the lake chosen by name only, so a "Trout Lake" spot hung on the Northwest Territories Trout Lake: 230 of 321
  rows were more than 2 degrees from their lake and 50 pointed at a lake that no longer exists (found while drawing spots
  as hooks on `wfRiverViewer.aspx`). The procedure moves a spot to the nearest same-named lake within 55 km of it,
  un-assigns it (zero guid, coordinates kept) when the lake is gone or over 220 km away, and leaves the rest;
  `@apply = 0` only counts; a second run changes nothing. Test: `unit_test@SpotRelink.sql` (8, all failed first with the
  procedure missing, pass now). **Applied 2026-11-09 to CTRL envionx and production**: 222 moved, 60 un-assigned, 94 untouched;
  afterwards every assigned spot is within 2 degrees of its lake (306 within 0.5) and none points at a missing lake.
  Production: read-only dry run first (same 222 / 60, spot for spot as CTRL), then the procedure was created from its own
  block only and run in a transaction that commits only on those counts; second run 0 / 0, production identical to CTRL
  (376 of 376 rows), list of the old lake ids kept for rollback. The one-off `EXEC` sits in `script20_Migration.sql` - it has now
  run on both databases and can be removed.
- 2026-11-09: **`fn_forecast_plot_json` no longer returns NULL for a station without readings.** `"stamp"` read the
  latest `dbo.WaterData` row and was concatenated into the document, so a station that never reported (1,108 supported
  stations on CTRL) - or one without a `lakeid` - got a NULL document, and FishTracker `Forecast/Plot.aspx`
  `GetJsonPlot` threw "Data is Null" on its station-map pin (prod 04AA004 / sid 268044). Both now default to `""`.
  Test: `unit_test@ForecastPlotJson.sql` 4 (failed first, passes now). Pre-existing, not caused by the water
  temperature removal. **Applied 2026-11-09 to CTRL envionx and production** by a targeted script replacing only
  this function; before/after hashes show exactly that one object changed, live Plot / Science pages verified clean.

- 2026-11-08: **`dbo.WaterData.air`, `.Cyanobacteria` and `.Orthophosphate` dropped.** air and Cyanobacteria were
  NULL/0 for every station (USGS unit `air, °C` never matched `sp_push_us_water_data`'s `'Air'` check; no
  cyanobacteria code was mapped); Orthophosphate reached 4 of 10,611 stations on CTRL and none on production.
  `sp_push_us_water_data` now returns early for these series (and water temperature), so they add no empty row;
  waterservice C# 10.6.0 / Java 1.11.0 stop sending USGS 00020 / 00021 / 00671. No view, function or page read the
  columns. Test: `unit_test@PushUsWaterData.sql` 5. **Applied 2026-11-08 to CTRL envionx and production** by a
  one-off (deleted once applied) that dropped three auto-created statistics and the columns and recreated only
  `sp_push_us_water_data`; before/after definition hashes on both show exactly that one object changed. CTRL's 15
  orthophosphate values were lost (backup file overwritten by a second run); production had none.

- 2026-11-08: **Water temperature removed as a station reading.** `dbo.WaterData.temperature` and
  `dbo.CurrentWaterState.temperature` dropped, with everything that carried them: `TR_insWaterData`,
  `vw_WaterData` / `vScienceView` (no `temperature` / `temperature_unit`), `GetStationInfo`, `GetLastHourWaterData`,
  the `fn_map_location` / `_trial` pin rule, `spUpdateCurrentWaterState`, `sp_push_us_water_data` (a
  `Temperature`/`Water` series is now ignored), `scriptA100_fillForecast.sql`. The forecast probability is now
  probability x month x lunar x oxygen: `fn_fish_location_today` has no `temperatureFactor`, `fn_fish_reasoning_json`
  no `factors.temperature` / `water.temperature` / `ranges.temperature` / week `temperatureFactor`,
  `fn_get_koef_fish_station_temperature` dropped (its DROP guard stays), and `fn_get_koef_fish_station_oxygen` now keys
  on `oxygen` (it tested `temperature IS NULL`). Unchanged on purpose: fish habitat / spawn temperature ranges
  (`real_interval` ri_type 16 / 17) and the catch memo, except `fn_catch_weather_snapshot.water_temp`, kept as a
  column but always NULL. Callers changed in step: efcs-backend / efj-backend waterservice (USGS 00010 / 00011 no
  longer pushed), FishTracker Science / River weather / Reasoning, aspcore Forecast readings / reasoning. Tests updated:
  `CatchMemo` 12, 17, `FishLocationToday` 5, `WaterDataService` (4, temperature tests replaced), `WaterDataTrigger`,
  `MapLocation`, `ForecastPlotJson`. **Applied 2026-11-08 to CTRL envionx and production** (one-off script, deleted
  once applied). Both carried three indexes on `CurrentWaterState.temperature` that no script creates
  (`idx_CurrentWaterState_temperature`, `idx_CurrentWaterState_tm`, `IDX_CurrentWaterState_oximli`); the one-off
  dropped them by column. Production got only the 15 changed objects, NOT a full re-run of the view / function /
  procedure scripts: a definition-hash compare showed production differing from the repo in 66 unrelated objects.
  Verified on production by before/after hashes (exactly those 15 changed, `fn_get_koef_fish_station_temperature`
  removed, each identical to CTRL). Backups of the dropped `CurrentWaterState` values: CTRL 939, production 922
  (`F:\logs\water_temp\*_cws_temperature_backup.csv`). Deployed with it: waterservice C# 10.5.0 (csnode),
  Java 1.10.0 (jnode), FishTracker DLL + Science / Reasoning / wfRiverViewWeather.

- 2026-10-30: **catch_memo_angler** (for docapi 1.29.0 MCP `add_catch_log`): `dbo.catch_memo.catch_memo_angler`
  NVARCHAR(200) NULL (who caught it, when not the author), `sp_add_catch_memo @angler` (NULL on update keeps it), the
  column in `fn_catch_memo_list` / `fn_catch_memo_json` / `fn_catch_memo_get`, and new `fn_catch_log_write_state`
  (existence flags + visible photo count, so docapi reads no table). Tests: `unit_test@CatchMemo.sql` 41-43.
  Applied local only; prod via `ADMIN_WRITE_catch_memo_angler.sql` (uncommitted, delete once applied). CTRL not
  applied (did not resolve 2026-10-30). Pre-existing local failures: CatchMemo 8, 11, 15 (fish_moon_sensitive NOT NULL)
  and 12, 17 (WaterStation identity insert).
- 2026-10-22: **`dbo.fn_fish_reasoning_json(@sid, @fish_id, @at)`** (`script02_Funct.sql`) for the forecast Reasoning tab
  (FishTracker `Forecast/Reasoning.aspx`): today's value and its four factors from `dbo.fn_fish_location_today`, what
  each was made from (moon day, curve value and peak; month index, peak and peak month; spawn months; water readings;
  temperature / oxygen habitat ranges; the day's weather), and the same for 7 days from @at (day 0 = today). NULL for
  an unknown station or a fish not listed there. Tests: `unit_test@FishReasoningJson.sql` (5, failing first).
  **Applied to CTRL envionx and production 2026-10-22** (walleye document 2,186 chars; one-off scripts deleted).

- 2026-10-22: **Forecast-map probability reworked.** `spTotalUpdateProbability` recomputes `fish_location.today` from
  `probability` on every run in one UPDATE from the new `dbo.fn_fish_location_today(@month, @moon_day)`: probability x
  month factor (month / the fish's peak month) x lunar factor (curve day from the new `dbo.fn_moon_day`, / the fish's
  peak day) x temperature x oxygen (the new `dbo.fn_habitat_koef`, one definition for both), clamped 0..100, each
  factor 1 when unknown. Fixes: lunar row picked by calendar day not moon age; factors overwritten or compounding run
  after run; the 100-500 monthly index copied into `today` (values to 302). `spTotalUpdateCatch`, `spTotalUpdateLunar`,
  `sp_upsert_fish_temperature_probability`, `sp_upsert_fish_oxygen_probability` removed. Tests:
  `unit_test@FishLocationToday.sql` (7, failing first), WaterDataService and FishSpawnProbability test 7 rewritten;
  suite 665 PASS. **Applied to CTRL envionx** (86,275 rows changed; above 100: 1,866 -> 0; a rerun changes 0).
  **Applied to production 2026-10-22** (75,948 rows changed, moon day 10, none out of range, old procedures gone; one-off scripts deleted).

- 2026-10-21: **Moon sensitivity per species** (data only). `dbo.fish.fish_moon_sensitive` and `fish_ability` bit 1
  (the editor / fish viewer "Moon Sensitive") set together from a per-species literature check: 30 species with a
  published lunar effect = 1, every other fish 0 (`ADMIN_WRITE_fish_moon_review.sql`). **Applied to CTRL envionx**
  (170 rows changed, columns agree on all 1,052). **Applied to production 2026-10-21** (same counts; checked via get_fish; one-off scripts deleted).

- 2026-10-21: **`dbo.fn_fish_info_json(@fish_id)`** + helpers **`dbo.fn_bitmask_labels_json`** and
  **`dbo.fn_fish_rule_conditions_json`** (`script02_Funct.sql`): everything about one species, no images, for
  docapi 1.27.0's MCP tool `get_fish`. Sections and bitmask labels follow `Resources/wfFishViewer.aspx` (incl. its
  composite Ocean / Caddisflies values); habitat reads the `fish_Rule` -1/-1 row directly, not the 1 s
  `fn_read_fish_edit_list`; measurements `decimal(18,2)` with units in the key names; empty strings dropped.
  `fish_zoo.fish_max_girth` / `fish_avg_girth` are left out: on CTRL but not in `script01`. Tests:
  `unit_test@FishInfoJson.sql` (7, failing first). **Applied to CTRL envionx** (all 1,052 fish valid JSON, max 7.4 KB,
  ~110 ms). **Applied to production 2026-10-21** (check `fn_fish_info_json OK`; one-off scripts deleted).

- 2026-10-20: **Rhode Island water bodies** (data only, no object change; `us_import/rhode_island.md`). USGS NHD +
  GNIS: 609 new (375 lakes / ponds / reservoirs, 234 rivers), 34 filled (Westconnaug Brook by hand onto the older
  WESTCONNAUG STREAM row), 5 falls + 112 dams; 333 fish pairs (RIDEM essential anadromous habitat, EBTJV 2024 wild
  brook trout patches, GBIF); `state_id` = RIDEM assessment unit id (WBID) on 219 lakes and 186 rivers; 26 older points
  inside RI State NULL -> RI. Finishing fills: city, county / municipality, mouth road, 3DEP heights (+ the new rows'
  25 points in CT / MA). **Applied to CTRL envionx** (+ 635 map shapes, CTRL-only). **Applied to production
  2026-10-21** (all but the shapes; every count identical to CTRL, verified via MCP; one-off scripts deleted).

- 2026-10-20: **`Lake_Shape` loses `Lake_Shape_hash`, `Lake_Shape_idx`, `UK_Lake_Shape` and `TR_UPD_Lake_Shape`**
  (`script01_createTable.sql`). Nothing read them: no app, view, function or procedure (searched every repo and
  `sys.sql_modules` on CTRL); the box was used only by two `us_import` scripts, which now compute it inline
  (`mouth_gap_ca.sql`, `dup_check_shape.sql`). The hash also went stale on a shape UPDATE (`COALESCE` kept the old one)
  and made multi-row inserts fail on duplicate NULLs (Msg 2601). **`sp_add_lake_shape`** (`script02_Proc.sql`) now
  skips a line the water body already has (`STEquals`) instead of failing on `UK_Lake_Shape`; that failure used to roll
  back the caller's transaction too. Import generators (`gen_us_scripts.py`, `gen_bad_points_fix.py`, `merge_template.sql`)
  no longer write the hash; within a batch they dedupe on the WKB. Tests: new `unit_test@LakeShape.sql` 3/3, all seen
  failing first; hash removed from `unit_test@LakeShapeJson.sql` / `unit_test@RiverSearchRank.sql`; full suite 651
  PASS, no FAIL. **Applied to CTRL envionx and production 2026-10-20** (prod: 138,719 shapes; verified via the run log +
  MCP river search; one-off script deleted).

- 2026-10-20: **US namesake cleanup, ME / NH / NY** (data only, no object change; `us_import/new_hampshire.md`
  "Namesake cleanup"). The stage's "only namesake within 25 km" rule had matched 46 state features to ANOTHER water body
  of the same name (NH 27 -> Maine / Vermont rows, NY 6 -> Vermont / Ontario rows, ME 13 -> New Brunswick / Quebec
  rows) and filled that row with the feature's data. Removed exactly what those runs wrote, where unchanged (65 fish
  pairs, 3 state ids, 13 rows' surface / Shoreline / map point, 12 ME map shapes); the 46 features got their own rows
  (fish 93, state ids 7, points with State / county / municipality / road / 3DEP height, city where one is within
  10 km); 20 tributaries + 1 falls moved to them. NH's Laurel Lake (867958) has a row again. **Applied to CTRL envionx**
  (+ 46 map shapes, CTRL-only). **Applied to production 2026-10-20** (all but the shapes; every count identical to CTRL,
  verified via MCP; one-off scripts deleted).

- 2026-10-20: **Massachusetts water bodies** (data only, no object change; `us_import/massachusetts.md`). USGS NHD +
  GNIS: 4,284 new (2,453 lakes, 1,831 rivers), 114 filled, 44 falls / rapids + 428 dams; 2,530 fish pairs (MassWildlife
  brook trout habitat, diadromous habitat, fishing sites, the season's trout stocking, GBIF); `state_id` = PALIS on
  2,087 lakes and SARIS on 1,397 rivers; Laurel Lake (MA) given back its own ids / fish after the NH import had matched
  NH's Laurel Lake to it; 66 points of older rows inside MA with State NULL / a wrong code -> MA; city / county
  subdivision / mouth road / 3DEP heights filled. **Applied to CTRL envionx**, incl. 4,373 map shapes that stay
  CTRL-only. **Applied to production 2026-10-20** (all but the shapes; verified via MCP; one-off scripts deleted).

- 2026-10-20: **New Hampshire water bodies** (data only, no object change; `us_import/new_hampshire.md`). USGS NHD +
  GNIS: 2,831 new (1,203 lakes, 1,628 rivers), 42 filled, 52 falls / rapids + 15 dams; 8,641 fish pairs (NH Fish and
  Game survey sites, Freshwater Fishing Guide, stocked waters + stocking cards, wild brook trout, GBIF); `state_id` =
  NHDES assessment unit id on 1,005 lakes; 34 points with a wrong / missing state code fixed (incl. NY's Hudson River
  source 'NJ'); one mouth loop (East Branch Mohawk River NH / Mohawk River NY); city / county subdivision / mouth road /
  3DEP heights filled. **Applied to CTRL envionx**, incl. 2,869 map shapes that stay CTRL-only. **Applied to production
  2026-10-20** (all but the shapes; verified via MCP; one-off scripts deleted).

- 2026-10-20: **New York water bodies** (data only, no object change; `us_import/new_york.md`). USGS NHD + GNIS: 7,894
  new (3,676 lakes, 4,218 rivers), 291 filled (Lake Ontario and the Delaware River matched by hand, no partial measures),
  286 falls / rapids + 881 dams; 9,576 fish pairs (NYSDEC stocking 2011+, trout-stream reaches, presence records, GBIF);
  `state_id` = NYSDEC Priority Waterbody List id on 1,613 lakes; 3 Quebec border rivers merged (Chateauguay, des Anglais,
  aux Saumons); 14 points with another state's code fixed (whole envionx); city / county subdivision / mouth road /
  3DEP heights filled; one mouth loop (Oswegatchie). **Applied to CTRL envionx**, incl. 8,172 map shapes that stay
  CTRL-only. **Applied to production 2026-10-20** (all but the shapes; verified via MCP; one-off scripts deleted).

- 2026-10-19: **Vermont water bodies** (data only, no object change; `us_import/vermont.md`). USGS NHD + GNIS: 1,849
  new (600 lakes, 1,249 rivers), 45 filled, 28 falls + 6 dams; 5,621 fish pairs (VT F&W access areas, stocking 2021,
  Brook Trout Waters, GBIF); `state_id` = VT DEC Lakes Inventory LAKEID on 530 lakes; 2 Quebec border streams merged;
  city / county subdivision / mouth road filled. **Applied to CTRL envionx**, incl. 1,895 map shapes that stay
  CTRL-only by decision. **Applied to production 2026-10-19** (all but the shapes; verified via MCP; one-off scripts deleted). Then source / mouth heights from USGS 3DEP (3,665 points) and 3 Virginia points State VT -> VA, CTRL + production.

- 2026-10-19: **`unit_test@FishCodeLatinJson.sql` TEST 2 and 5 brought in line with 2026-08-18's `fish_code` change**
  (4fa1532: `code` char(16) → char(8), `UK_fish_code (state, code)`). Both had failed since then. TEST 2 now expects the
  column's own width (CTRL/prod still have char(16); the narrowing never reached them); TEST 5 asserts the index refuses
  a second species under one code (Msg 2601) instead of expecting both back. `fn_fish_code_latin_json` itself is
  unchanged; its header comment and the docapi/cproxy docs no longer say BC `RB` names two species (CTRL: Rainbow Trout
  only). The whole suite is clean again.

- 2026-10-19: **`mouthRoad` in `dbo.fn_lake_view_json`** (one field added, no signature change): `Tributaries.road` (the column, added on CTRL/prod by the
  2026-10-19 roads fill, is now in `script01_createTable.sql`) of
  the side-32 row, joined on `UK_Tributaries_Mouth`, `null` when none. Callers: docapi `GET /api/v1/river/description/{guid}`,
  MCP `get_water_body`, Editor `HandlerImage.ashx?tab=view`. `vw_lake` is unchanged. Tests:
  `unit_test@LakeMouthRoad.sql` (2, failing first). **Applied to CTRL envionx** (Wilton Creek → "Big Creek Road");
  **applied to prod 2026-10-19** (verified via MCP; one-off script deleted).

- 2026-10-19: **Source/mouth places filled; new `Tributaries.road`** (one column added, no object signature change).
  Empty values only, side 16/32 rows, `TR_UPD_Tributaries` off inside each 5,000-row transaction (one 390k-row update
  filled CTRL's 1 GB log):
  - `city`: nearest `dbo.City.place` within 10 km — 143,331 points (`ADMIN_WRITE_fill_city_10km.sql`, computed in SQL).
  - `county` / `region` / `municipality` / `district`: point-in-polygon on StatCan 2021 digital boundaries (CD, ER, CSD
    from geo.statcan.gc.ca; www12 refuses scripts) and Census TIGER 2024 county / county subdivision — 393,763 points
    (`ADMIN_WRITE_admin_areas.sql`, from `roads_import/bounds_assign.py`). `district` follows each province's existing
    convention, measured on its filled rows: QC = CSD, ON/NS/NB/PE = CD; BC copies the Land District of the nearest BC
    point within 10 km; other provinces and the US are left empty. 'Division No. n' names are skipped.
  - `road` (new, `nvarchar(128)`, mouths only): nearest named road within 10 km (geodesic) from NRCan's National Road
    Network and TIGER roads of the 1,544 counties within 10 km of a mouth — 143,360 mouths, average 2.5 km
    (`ADMIN_WRITE_mouth_road.sql`, from `roads_import/roads_nearest.py`; adds the column when missing).
  Described in `docs/water-bodies.md`. **Applied to CTRL envionx and production** (2026-10-19; prod: city 143,321,
  admin areas 393,759, road 143,358); the one-off scripts are deleted, the generators stay in `roads_import/`.

- 2026-10-19: **Dropped `IDX_TM_WaterData` and `IDX_PH_WaterData`** (index-only, no object signature change). Nothing
  filters `dbo.WaterData` by `temperature` or `ph`: the comment credited `spTotalUpdateProbability`, which reads
  `CurrentWaterState`; every reader goes by `mli` (`UK_WaterData_MLI_stamp`) or ages out by `stamp`
  (`IDX_WaterData_dt`, `sp_clean_old_water_data`), both kept. Saves ~465 MB on CTRL (8.86M rows) and two index writes
  per insert. Suite unchanged (the known FishCodeLatinJson FAILs). **Applied to CTRL envionx and production** (2026-10-19;
  prod keeps PK 1231 MB, UK 280 MB, IDX_WaterData_dt 227 MB); the one-off script is deleted.

- 2026-10-19: **A numeric CGNDB is not Canadian** (no signature change). Since the Maine import US water bodies keep
  GNIS feature ids (digits) in `lake.CGNDB`, but `dbo.fn_fish_water_bodies_json` (`@country='CA'`) and
  `dbo.fn_lake_canadian_ids_json` counted any CGNDB/CGNDM as Canada. Both now accept only a 5-letter key
  (`LIKE '[A-Z][A-Z][A-Z][A-Z][A-Z]'`); on CTRL every non-blank CGNDB is 5 letters (169,018) or digits (7,130). Tests:
  `unit_test@FishWaterBodies.sql` TEST 10 and `unit_test@LakeCanadian.sql` TEST 6 (both failed first); the older
  fixtures `ZFWB9`/`ZLCA1`/`ZLCA2` held a digit and became `ZFWBN`/`ZLCAA`/`ZLCAB`. Rest of the suite unchanged (the
  known FishCodeLatinJson FAILs). **Applied to CTRL envionx; production not applied** —
  `ADMIN_WRITE_cgndb_gnis_not_canada.sql` (untracked) recreates both functions.

- 2026-10-18: **`dbo.fn_river_search_json` ranks** (docapi 1.26.0 `GET /api/v1/river/search` + MCP
  `search_water_bodies`). New parameters `@country, @state, @loc_type, @sort, @offset` (11 in all, `@limit` last),
  incompatible both ways with the 6-argument version: country/state match the source (Tributaries side 16) OR mouth
  (32) and are searches on their own; `@loc_type` only filters; `@sort` `name` | `length_desc` | `length_asc` |
  `area_desc` | `depth_desc` (measure sorts drop NULL and 0; unknown -> `name`); returns `{total, limit, offset, items}`
  with `length`, `lengthM`, `area`, `depth` per item. `lake.length` is whole km, so equal km are ordered by the
  `Lake_Shape` type-1 line in metres, measured only for rows that can reach the page and with `FORCESEEK` (otherwise a
  Canada-wide ranking scanned all of Lake_Shape, ~5 s on CTRL; now ~0.3 s). The name-only path is unchanged in cost.
  New filtered index `IDX_Tributaries_region (State, Country) INCLUDE (Main_Lake_id) WHERE side IN (16, 32)`: a state
  reads ~60 pages instead of ~7k. Tests: `unit_test@RiverSearchRank.sql` (10, all failed first) +
  `unit_test@RiverSearch.sql` moved to the new signature and envelope. **Applied to production 2026-10-19** with
  docapi 1.26.0 (rollback: docapi 1.25.0 + the 6-argument function from the previous commit); CTRL envionx got the
  11-argument function from main the same day (index already there). The one-off script is deleted.

- 2026-10-18: **21 more two-province / two-record water bodies merged** (data only, no schema change): the pairs left out
  of the 2026-10-10 shared-GUID merge (CTRL `nt.dbo.dup_plan`) — 19 marine features (Hudson Strait, Davis Strait, Parry
  Channel, Juan de Fuca Strait, …) plus Irons Creek (YT/BC) and Manuel Creek (YT/NT), whose rows meet at the border.
  `ADMIN_WRITE_lake_merge_two_province.sql` (untracked) wraps `sp_MergeLakes` per pair: survivor's fields kept, source =
  survivor's, mouth = the dropped row's (its province), dropped GUID -> `secondary_id`, dropped name -> native /
  french_name / alt_name, errors roll the pair back. Dry-run (rolled back) then **applied to CTRL envionx**: 204,593 ->
  204,572 rows, no references left to the dropped GUIDs, a second run skips all 21. Left split on purpose: the 7
  features with 3-7 keys, Almstrom and Anderson Creek (rows 32-40 km apart). **Production needed nothing:** the run there
  skipped all 21 because prod already had them merged (row stamps 2026-10-13, Irons Creek's mouth linked to the Liard
  River) -- CTRL had lagged. Script deleted. Described in `docs/water-bodies.md`.

- 2026-10-18: **`CGNDB` / `CGNDM` widened `char(5)` -> `varchar(10)`** on `Lake`, `lake_waterfall` and `lake_dam`
  (and `sp_MergeLakes`' key table), so a US water body can carry its GNIS feature id (Maine import, first US state).
  Applied to CTRL envionx 2026-10-17 and production 2026-10-18; this brings the schema script in line.
  `docs/water-bodies.md` (new) describes the water-body model; `AGENTS.md` points to it.

- 2026-10-17: **`fn_lake_shape_geojson` gets a `@detail` argument and its first caller** (fishfind-frontend
  `Resources/wfRiverViewer.aspx.cs GetShapeGeoJson`, the river-viewer map, `@detail` 3000). NULL/<=0 = shapes as
  stored; otherwise every shape is `Reduce`d with one tolerance per water body (total length + perimeter / `@detail`
  metres), and a result that became a GeometryCollection is split into parts so the polygon survives. Great Slave
  Lake 6 MB → 9 KB. Tests: `unit_test@LakeShapeJson.sql` 1-6 now pass `NULL`, new TEST 7-8; 8 PASS on CTRL envionx.
  **Applied to CTRL envionx and production 2026-10-17**, verified on the live river viewer; the one-off script is deleted.

- 2026-10-17: **`dbo.sp_lake_link_assign @lake_id, @side, @point_id`** — assigns another water body as a river's/creek's
  source (side 16) or mouth (side 32), for docapi 1.25.0 `PATCH /api/v1/river/source|mouth/{guid}/point`. Mirrors the
  `Editor/EditLakeLink.aspx` "Point" save: re-points the `Tributaries` row, runs `sp_assign_border`, and
  `TR_UPD_Tributaries` sets `lake.source`/`lake.mouth`; a water body with no placeholder row gets one first. Errors
  (`invalidSide`, `pointNotFound`, `selfPoint`) are returned inline and nothing is written; an unknown lake returns NULL.
  Tests: `unit_test@LakeLinkAssign.sql` (8), all FAILED first, all PASS; full suite shows only the 2 known
  FishCodeLatinJson FAILs. **Not applied to CTRL envionx or production.**

- 2026-10-16: **Service status: `dbo.ServiceStatus`, `sp_service_status_report`, `sp_service_status_delete`,
  `fn_service_status_list`.** One row per (service, machine), written by efcs-backend `adminservice` from the
  RabbitMQ status messages every backend service publishes; read by fishfind-frontend `stats/Default.aspx`.
  `startUtc` is the first start ever reported, `restartUtc` the latest process start; a message older than the
  row's `lastSeenUtc` is ignored (a late heartbeat never revives a stopped service); alive/dead is derived in
  `fn_service_status_list(@deadAfterSeconds)` from `lastSeenUtc` and a `stop`, not stored. Tests:
  `unit_test@ServiceStatus.sql` (10), all PASS; full suite shows only the 2 known FishCodeLatinJson FAILs.
  **Applied to CTRL envionx and production 2026-10-16** (one-off script, deleted once applied). Not committed.

- 2026-10-10: **`fn_lake_view_json` carries the water body's `waterfalls` and `dams`** (the two arrays of
  `dbo.fn_lake_barriers_json`, read once through an `OUTER APPLY`; empty arrays when none). Reaches the site's admin
  "Save JSON" export (tab `view`), docapi `GET /api/v1/river/description/{guid}` and the MCP tool `get_water_body`
  with no code change; docapi 1.24.0 adds `GET /river/barriers/{guid}` and the MCP tool `get_water_body_barriers`
  on the existing `fn_lake_barriers_json`. Test: `unit_test@LakeJson.sql` TEST 19, seen failing first. Full suite:
  only the 2 known FishCodeLatinJson FAILs. **Applied to production (`DB_111487_fish`) and local envionx 2026-10-10**,
  verified via MCP (`get_water_body` carries `waterfalls` / `dams`); the one-off script is deleted. Not committed.

- 2026-10-09: **Dropped `dbo.GeoIP`, `dbo.GetLatLonByIP` and `dbo.IP2Int`; removed the dead `fn_map_latlon_byip`
  drop guard.** IP geolocation is ip-api.com only (`Models/IpGeolocation.cs`); the frontend's database fallback is
  removed in the same change (`Forecast/Planning.aspx.cs`). Nothing else referenced these objects, and `GeoIP` was not
  replicated. **Applied 2026-10-09 to prod (`DB_111487_fish`) and local
  envionx**, DLL first, with a one-off script (deleted once applied). Full suite: only the 2 known FishCodeLatinJson FAILs (the same 2 fail without this change).

- 2026-10-08: **`fn_map_location_trial(@fishName, @lat, @lon, @country, @state)`: a signed-out visitor's forecast
  map shows their province/state.** Previously it showed every station within 3 degrees of them, which crossed
  borders and ignored the USA/Canada choice. When `@state` is `''`, it falls back to the 3-degree box held to
  `@country`. The signature went from 3 to 5 parameters, so it ships with the matching `FishTracker.dll`
  (`Forecast/Planning.aspx.cs`). Tests: `unit_test@MapLocation.sql` 5-7, seen failing first (Msg 8144). Full
  suite: only the 2 known FishCodeLatinJson FAILs. **Deployed 2026-10-08** (function, then DLL); verified live signed out.

- 2026-10-07: **CGNDM handled like CGNDB in every object. APPLIED to production (`DB_111487_fish`) and local envionx
  2026-10-07; verified through MCP (Reindeer Lake `GAWWT`/`HAINF` in get_water_body, search by HAINF, tributaries).**
  The one-off apply script is deleted. CGNDB
  keeps one record per province, so a water body in two provinces has two keys (Reindeer Lake: `GAWWT` MB, `HAINF` SK):
  `Lake.CGNDB` holds one, `Lake.CGNDM` the other. Until now only the editor, `SearchLakeList`'s match,
  `fn_river_search_json` and `fn_lake_description_json` knew CGNDM.
  - `vw_lake` exposes `CGNDM`; `SearchLakeList`, `fn_river_list`, `fn_river_unfished_json`, `fn_fish_water_bodies_json`,
    `fn_lake_inflows_json`, `fn_lake_view_info` (viewer XML) and `fn_lake_view_json` (`cgndm`) return it.
  - "Canadian" = a CGNDB **or** CGNDM code (or a source/mouth in CA): `fn_lake_canadian_ids_json` (MCP) and the `CA`
    rule of `fn_fish_water_bodies_json`. `fn_river_unfished_json`'s `throwing` lists a Throw lake by CGNDB, else CGNDM.
  - `sp_lake_description_update`: `cgndm` patchable.
  - **Bug fixed, `sp_MergeLakes`:** it copied the source's CGNDB onto a target without one while the source row still
    existed, so `UK_lake_CGNDB` refused it (Msg 2601) and the merge stopped half-done. It now clears the source's keys,
    then fills the target's empty CGNDB, then CGNDM, from the source's (both provinces' keys survive a merge).
  - Tests: new `unit_test@LakeCgndm.sql` (12), all seen failing first (Msg 207, 2601, assertions). Full suite 605 PASS,
    2 known FishCodeLatinJson FAIL.
  - **Apply** `mssql/ADMIN_WRITE_cgndm_everywhere.sql` (one-off, never committed, delete once applied everywhere):
    re-creates `vw_lake` after dropping its schema-bound dependents (`fn_GetLakeRegulations`, `fn_GetAllLakeStates`,
    `fn_GetAllLakeZones`, `fn_GetCloseLake`, `fn_river_list`, `fn_river_sym`, `fn_ViewTributary` -- in that order, each
    depends on a later one or on the view) and re-creates them, plus the readers and both procedures; sets Hay River's
    `state_id` to AB `2062` (one id per water body: the source province's); drops the reverted `state_id2` where it
    exists. Safe with docapi 1.23.0 and the live DLL. Applied twice to local envionx (re-runnable, verified).
  - `state_id2` (added and reverted the same day) is gone: one `state_id` per water body.

- 2026-10-07: **New `Lake.state_id varchar(32)` — the province's/state's own id for a water body. APPLIED to
  production 2026-10-07** by the user (all three scripts; docapi 1.23.0 deployed right after). Verified through docapi:
  Fraser River `39325`, Cold Lake `4309`, search by `stateId` works. Local envionx not yet applied. Shown as "State ID" under Mouth on `Editor/LakeEditor.aspx`. BC: the BC Geographical Names feature id
  (= FWA GNIS_ID); AB: the FWMIS waterbody id. Not unique (two provinces' ranges overlap): read it with the lake's
  state. Filtered index `IX_lake_state_id`.
  - `SearchLakeList`: a search term equal to a `state_id` finds the water body (as CGNDB / CGNDM do).
  - `fn_river_search_json(@name, @guid, @cgndb, @state_id, @mli, @limit)`: **new 4th parameter** (signature change;
    docapi 1.23.0 is the only caller); items carry `stateId`.
  - `fn_lake_edit` (`state_id` attribute), `fn_lake_description_json` and `fn_lake_view_json` (`stateId`),
    `sp_lake_description_update` (`stateId` patchable, blank → NULL).
  - Tests: `unit_test@lake.sql` 30, `unit_test@Search.sql` 17, `unit_test@RiverSearch.sql` 8–9 (+ every call now 6
    arguments, TEST 1 checks `stateId`), `unit_test@LakeJson.sql` 1 and 10, `unit_test@LakeDescriptionUpdate.sql` 9 —
    all seen failing first (Msg 207 / 8144). Full suite: 593 PASS, 2 FAIL (the known `unit_test@FishCodeLatinJson.sql`
    TEST 2 and 5).
  - **Apply** (production, then local): `mssql/ADMIN_WRITE_lake_state_id_1_schema.sql` (column, index, the five
    objects; safe with docapi 1.22.0; must precede the FishTracker.dll that saves the field) →
    `mssql/ADMIN_WRITE_lake_state_id_2_search.sql` right before docapi 1.23.0 → `mssql/ADMIN_WRITE_lake_state_id_3_data.sql`
    (19,259 water bodies: BC 19,009, AB 250; fills only an empty `state_id`). Rehearsed on local envionx in one rolled-back
    transaction: all filled, a re-run fills 0. Delete the three files once applied and verified.

- 2026-10-06: **New `fn_lake_shape_geojson(@lake_id)` and map shapes in `dbo.Lake_Shape` from the Canadian Hydrospatial
  Network. APPLIED to production 2026-10-06** by the user (and to the local copy). The first production check found
  nothing, because the script had only run locally; it was then run against `DB_111487_fish`. Verified with a
  read-only check: 3,045 type-1 lines, 1,894 type-2 outlines, `fn_lake_shape_geojson` present (SQL Server 16.0,
  compatibility level 160). The one-off `ADMIN_WRITE_lake_shapes.sql` has been deleted. `Lake.geom` is a single point, so it cannot draw a river; `Lake_Shape` existed
  for shapes but was empty and had no reader.
  - **`fn_lake_shape_geojson`** (`script02_Funct.sql`): the shapes of one water body as a GeoJSON FeatureCollection,
    `{"type":"FeatureCollection", guid, lakeName, features:[{type:"Feature", properties:{id, kind}, geometry}]}`, ready
    for Leaflet `L.geoJSON`. `kind` is `line` (`Lake_Shape_type` 1), `outline` (2) or `shape` (other/NULL). The
    geometry is LineString / MultiLineString / Polygon / MultiPolygon in `[lon, lat]`, converted from WKT with REPLACEs
    (SQL Server has no GeoJSON output). NULL for an unknown water body. No caller yet. About 8 ms per water body; about
    5 KB average.
  - **`Lake_Shape_type`** is documented in `script01_createTable.sql`: NULL = legacy (`sp_add_lake_shape` line),
    1 = river centre line, 2 = water-body outline. Comment only; no DDL change.
  - **Gotcha:** `UK_Lake_Shape` is a unique, unfiltered index on `Lake_Shape_hash`, and `TR_UPD_Lake_Shape` fills the
    hash only after the insert. A multi-row INSERT without the hash therefore fails with duplicate NULLs (Msg 2601).
    Supply `CAST(HASHBYTES('MD5', shape.ToString()) AS bigint)` on insert, as `sp_add_lake_shape` does.
  - Tests: `unit_test@LakeShapeJson.sql` 6/6, all seen failing first (Msg 4121). Full suite: 588 PASS, 2 FAIL (the known
    `unit_test@FishCodeLatinJson.sql` TEST 2 and 5).
  - **Data:** 4,939 shapes for NB/NS water bodies matched by CGNDB key: 3,045 river lines (merged named flowlines,
    simplified ~10 m) and 1,894 outlines (merged polygons, ~5 m). Built by `fishfind/chn_import/build_lake_shapes.sql`.
  - **Apply with** `mssql/ADMIN_WRITE_lake_shapes.sql` (16 MB; generated by `chn_import/gen_admin_write_lake_shapes.ps1`).
    It creates the function, then inserts each shape only where the water body exists and has no shape of that type.
    Shapes travel as hex WKB, and the temp table holds no text. `Lake_Shape` is not in `merge_table` (identity PK), so
    the rows stay on the node they are applied to. Delete the script once applied.
  - Rehearsed on the local production copy in a rolled-back transaction: run 1 inserted 4,939; every water body's GeoJSON
    was valid, with the right feature count and every line's point count matching; run 2 inserted nothing. Nepisiguit
    River and Mactaquac Lake were drawn with Leaflet over OpenStreetMap and follow the real river and headpond.

- 2026-10-06: **Data fill: empty `Lake` fields completed from the Canadian Hydrospatial Network. APPLIED to production
  2026-10-06** by the user. The first attempt stopped at the script's database guard with nothing changed; the guard
  now names the database it checked and what is missing. Verified live through the FishFind MCP tools: North Branch
  Grog Brook (length 9 km, real source/mouth points, mouth Grog Brook), Lepper Brook (length 14 km, real points, mouth
  Salmon River), Mactaquac Lake (surface 62 km², shoreline 203 km, length 59 km, width 1 km). The one-off
  `ADMIN_WRITE_lake_chn_fill.sql` has been deleted.
  Covers 4,621 existing water bodies matched to CHN by CGNDB key (NB/NS work units, so far). Only empty fields are
  filled, nothing is overwritten, and locked rows were left out. Fills: `surface` 182, `Shoreline` 1,510, `length`
  3,856, `width` 72, `isolated` 2,629, `geom` point 4,552. Source/mouth `Tributaries` points: 15 missing ones filled;
  2,701 rivers whose source and mouth rows held the same copied label point get CHN's real source and mouth (only when
  that point lies within 2 km of the CHN river; 59 farther ones are left for review). River mouths: 2,522 rivers with no
  mouth get the water body they drain into, via the mouth `Tributaries` row (the trigger sets `Lake.mouth`). `Lake.ai_edit`
  gains bit 2 (mouth assigned) / 4 (source coordinates) / 8 (mouth coordinates) where applied. Drainage names are not
  included (target columns undecided). Data only.
  - **Apply with** `mssql/ADMIN_WRITE_lake_chn_fill.sql` (generated by `fishfind/chn_import/gen_admin_write_lake_fill.ps1` from
    `chn_import/build_lake_fill.sql` → `CHN.dbo.stg_lake_fill`). Every write re-checks at apply time that the field is
    still empty, the placeholder is still exactly in place, and the mouth row is still unlinked. The temp table holds
    no text, so production's different tempdb collation cannot interfere. Delete the script once applied.
  - Rehearsed on the local production copy in a rolled-back transaction: run 1 filled exactly the plan, changed 0
    existing values, moved 0 points outside the plan, and marked `ai_edit` on 2,780 rows; run 2 filled nothing
    (2,701 placeholders and 2,522 mouths reported as already done); the rollback restored all 4,621 rows.

- 2026-10-06: **Data load: 320 water bodies from the Canadian Hydrospatial Network that `Lake` lacked. APPLIED to
  production 2026-10-06** by the user (second run, with the collation fix below). Verified live through the FishFind MCP
  tools: `CBMBN` Tomahawk Lake (NS), `DAHPJ` Sisters Rapids (NB), `DBEXT` Burgess Brook (NB) and `CAAMW` Allens Lake are
  present with State/Country. Bear Brook (`CACCF`) shows source and mouth points in NS/CA, length 1 km, and mouth Paces
  Lake. The one-off `ADMIN_WRITE_lake_missed.sql` has been deleted. The list is kept in `fishfind/chn_import/lake_missed.html`. Named CHN water bodies (NB/NS work units, so far) with no `Lake` row: 245 lakes/ponds, 71 brooks/rivers,
  3 rapids, 1 channel. Built locally into `envionx.dbo.lake_missed` (same columns as `dbo.Lake`) by
  `fishfind/chn_import/build_lake_missed.sql`. `lake_id` = CGNDB feature GUID and `CGNDB` = its key; names from CGNDB;
  `locType` from `ltype`; `geom` = point inside the lake / river mouth; `surface`, `Shoreline`, `length`, `width`,
  `isolated` from CHN. Duplicates already in `Lake` under another id were kept out: same name with the existing point
  within 1 km of the candidate's CHN shape (3: Semiwagan Stream, Rivière Patapédia, Tillmann Brook), or a lake within
  20 m of an existing point. Data only.
  - **Apply with** `mssql/ADMIN_WRITE_lake_missed.sql` (generated by `chn_import/gen_admin_write_lake_missed.ps1`). It follows
    the app's way of adding a water body: INSERT into `Lake`, whose trigger `TR_Lake_INS` creates the source (16) / mouth (32)
    `Tributaries` rows. Those rows then get lat/lon (river source and mouth from CHN; a lake's inside point on both) and
    `State`, and `TR_UPD_Tributaries` sets `Country = 'CA'`. For 54 rivers the mouth row is pointed at the water body they
    drain into, and the same trigger sets `Lake.mouth`. `symbol` is set as `TR_UPD_Lakes` would. A `lake_id` already in
    `Lake`, or a `CGNDB` key held by another row, is skipped and listed. Names are UTF-16 hex. Delete the script once applied.
  - Rehearsed on the local production copy in a rolled-back transaction: run 1 inserted 320 identical to `lake_missed`
    (`symbol` set), 640 source/mouth rows located with State and Country = CA, 54/54 `Lake.mouth` set; run 2 inserted
    nothing (320 already present); the rollback restored the exact `Lake` / `Tributaries` counts.
  - **First production run failed** before writing anything (verified via MCP: none of the new water bodies present):
    `Msg 468 collation conflict between SQL_Latin1_General_CP1_CI_AS and Cyrillic_General_CI_AS`. Production's database
    and its `Lake` columns are `SQL_Latin1_General_CP1_CI_AS`, but its tempdb is `Cyrillic_General_CI_AS`, so the temp
    table's `CGNDB` could not be compared with `Lake.CGNDB`. The local copy is Cyrillic throughout, which is why the
    rehearsal passed. Fixed: the temp table's text columns are `COLLATE DATABASE_DEFAULT`. The failure was reproduced,
    and the fix proven, in a scratch database built from `ffi2.sql` with `SQL_Latin1_General_CP1_CI_AS` against the
    Cyrillic tempdb: Msg 468 before the fix; after it, run 1 loaded everything (with a seeded CGNDB collision skipped
    and listed) and run 2 inserted nothing. The user had applied the original script to the local copy: 320 rows, 640
    located source/mouth rows, 54 mouths.

- 2026-10-06: **Data fix, third pass: mojibake with no usable CGNDB key, repaired by reversing the encoding. APPLIED to
  production 2026-10-06** by the user; verified live through the FishFind MCP tools: name searches for `Ã©`, `Ã¨` and
  `├á` now return nothing, and `EPYBI` Lac Démon, `FHWJP` alt name Lac Ménard and the Latin-1 case Rapides de l'Épinette
  are correct. The one-off `ADMIN_WRITE_lake_names_decoded.sql` has been deleted. The last garbled name, `EHJVL`, was fixed
  by hand on production by the user (now `Étang Némiskan`, French name the same; verified via MCP) and mirrored on the
  local copy. `Lake` holds no mojibake in `lake_name` / `french_name` / `alt_name` / `former_name`. Covers what the first two name fixes could not: rows with no CGNDB key (mostly Quebec rapids), retired
  keys, names that differ from CGNDB, and `alt_name`. Each value is re-encoded with the code page that garbled it and
  decoded strictly as UTF-8. Three code pages were found: Windows-1252 (`Ã©`); Latin-1 with C1 control characters
  (`Ã` + an invisible U+0089 for `É`, which only looked like a lost byte); and DOS cp437 (`├á`). The result must hold
  no garbage, and the name itself is kept: `Lac DÃ©mon` → `Lac Démon`, not CGNDB's `Lac du Démon`. 271 of the 304
  decoded values are exact official CGNDB names. Data only.
  - **Apply with** `mssql/ADMIN_WRITE_lake_names_decoded.sql` (generated by `fishfind/chn_import/gen_admin_write_names.ps1`
    from `chn_import/decode_mojibake.py` + `chn_import/apply_decoded_names.sql`; originals kept locally in
    `CHN.dbo.bak_lake_names_decoded`). It sets 158 `lake_name`, 145 `french_name` and 2 `alt_name` values on 161 rows,
    with the same format and per-value SHA-1 guards as the earlier name scripts. Delete the script once applied.
  - Rehearsed on the local production copy in a rolled-back transaction, starting from the garbled state: run 1 gave
    158 / 145 / 2 updated, 0 skipped, and every row identical to the verified fix; run 2 updated nothing.
  - Left: `Étang g N├⌐miskan` (EHJVL), which has stray characters and no strict decoding; review by hand
    (CGNDB: `Étang Némiskan`).

- 2026-10-06: **Data fix, follow-up: the mojibake names `ADMIN_WRITE_lake_names_qc.sql` did not reach. APPLIED to
  production 2026-10-06** by the user; verified live through the FishFind MCP tools (`FEFMQ` Lac Supérieur, `EPYFB` Fosse à
  Adélard, `ELERW` Fosse André, `LAXVG` Lac Tête d'Ours), and the one-off `ADMIN_WRITE_lake_names_followup.sql` deleted.
  Still garbled on production, as listed below: rows with no CGNDB key (mostly Quebec rapids), retired keys, the 6
  differing names, and 2 garbled `alt_name` values (e.g. Menard Lake's `Lac MÃ©nard`), a column neither script touched. That script took only Quebec rows identified through `Tributaries.State`, and only each row's own key's
  name. This one covers every garbled row whose CGNDB key is known, in any province: the 183 Quebec rows with no
  `Tributaries` province (mostly river pools, "Fosse …") and 104 rows elsewhere (NB 47, NS 20, ON, NL, NT, …). Candidates
  are all official names of the row's CGNDB feature, used only when the ASCII skeletons match, so a garbled French name
  on an English-keyed row is repaired too (Lake Superior: `Lac SupÃ©rieur` → `Lac Supérieur`). Data only.
  - **Apply with** `mssql/ADMIN_WRITE_lake_names_followup.sql` (generated by `fishfind/chn_import/gen_admin_write_names.ps1`
    from `chn_import/fix_garbled_names.sql`; originals kept locally in `CHN.dbo.bak_lake_names_followup`). It sets 276
    `lake_name` and 180 `french_name` values on 280 rows, with the same format and guards as the first script: UTF-16 hex
    names, SHA-1 per-row guard, skipped rows listed. Delete the script once applied.
  - Rehearsed on the local production copy in a rolled-back transaction, starting from the garbled state: run 1 gave
    276 / 180 updated, 0 skipped, and every row identical to the verified fix; run 2 updated nothing.
  - Left for review: 6 rows where the official name genuinely differs (`Lac DÃ©mon` → `Lac du Démon`, `Petits lac …` →
    `Petits lacs …`, two Gwich'in names), plus 136 garbled rows with no CGNDB key and 18 with retired keys.

- 2026-10-06: **New tables `dbo.lake_waterfall` and `dbo.lake_dam`: waterfalls and dams, each optionally linked to its water
  body (`dbo.Lake`). `sp_MergeLakes` now moves both to the surviving water body. APPLIED to production 2026-10-06** by
  the user (also re-run on the local copy, no duplicates). Verified on production with a read-only check: 2,103 waterfalls,
  2,818 dams, `sp_MergeLakes` carries the new lines, and `fn_lake_barriers_json` for Nepisiguit River returns the same
  first waterfall id as the local copy. The one-off `ADMIN_WRITE_lake_waterfall_dam.sql` has been deleted;
  `chn_import/gen_admin_write_lake_barriers.ps1` regenerates it if more data is loaded.
  - **Schema** (`script01_createTable.sql`, guarded like `user_mcp_key`): same shape for both tables. The PK is the source
    GUID (the CGNDB feature GUID for a named feature, else the CHN hydrolocation id), so every node derives the same id.
    Rows carry name/type, `CGNDB`, `chn_feature_id`, `cabd_id` (Canadian Aquatic Barriers Database; each unique), lat/lon,
    province, plus `link_method` (`chn_network` / `chn_polygon` / `name_near` / `manual`, required when `lake_id` is set)
    and `link_distance_m`. `lake_id` is `ON DELETE SET NULL`: deleting a water body unlinks its waterfalls/dams but keeps
    them. Both are registered in `merge_table` at level 2, like `lake_image` / `lake_map`.
  - **Reader `fn_lake_barriers_json(@lake_id)`** (`script02_Funct.sql`): the waterfalls and dams of one water body as
    `{guid, lakeName, waterfalls:[…], dams:[…]}`. Each item has `id, name, type, CGNDB, chnFeatureId, cabdId, lat, lon,
    province, linkMethod, linkDistanceM`. Named items come first, by name; arrays are `[]` when empty; NULL for an unknown
    water body. No caller yet (planned: docapi water-body endpoints / MCP tools). Tests: `unit_test@LakeBarriersJson.sql`
    4/4, seen failing first (Msg 4121).
  - **`sp_MergeLakes`** (`script02_Proc.sql`; called by the editor's lake merge) re-points `lake_waterfall` and `lake_dam`
    rows from `@fromLake` to `@toLake` before `@fromLake` is deleted. Without this, a merge would only unlink them. Live
    definition diffed first: the production copy matched the script exactly (whitespace aside).
  - Tests: `unit_test@LakeWaterfallDam.sql` 10/10. TEST 1-9 were seen failing before the DDL existed. TEST 10 fails
    against the old `sp_MergeLakes` and passes against the new one. The delete tests go through `sp_del_river`, the app's
    delete path: a bare `DELETE FROM Lake` is refused by `FK_Tributaries_lake`. Full suite with the reader: 582 PASS, 2 FAIL (the
    known `unit_test@FishCodeLatinJson.sql` TEST 2 and 5).
  - **Data**: 2,103 waterfalls (292 linked) and 2,818 dams (548 linked), from CGNDB named features (all provinces) and
    CHN (NB/NS only, so far). Built by `fishfind/chn_import/build_lake_barriers.sql`. Most Quebec/Ontario features are
    unlinked until CHN covers them; there only `name_near` can link.
  - **Apply with** `mssql/ADMIN_WRITE_lake_waterfall_dam.sql` (generated by `chn_import/gen_admin_write_lake_barriers.ps1`).
    It creates the tables (verbatim copy of the script01 block), then redeploys `sp_MergeLakes` only when the live
    definition's SHA-256 is the expected one (otherwise it reports and leaves it), then creates the reader function, then inserts the rows. Names are UTF-16
    hex. Rehearsed on the local production copy in a rolled-back transaction: rows identical to staging, a merge moved a
    linked waterfall, a re-run changed nothing, and a drifted `sp_MergeLakes` was left untouched. The reader-function
    section was added after that rehearsal. It is the same block the unit-test build runs, and it was exercised on the
    local copy through the script's re-run path (function created; 0 rows inserted). Applied to the local copy only. Delete the script once applied.

- 2026-10-06: **Data fix: mis-encoded Quebec water-body names. APPLIED to production 2026-10-06** by the user; verified
  live through the FishFind MCP tools (`EPEFW` Lac Isolé, `EPZZQ` Lac André, `EJGMK` older-corruption case, `EKTIR` œ
  ligature, `ELAOP` French-name-only), and the one-off `ADMIN_WRITE_lake_names_qc.sql` deleted. Still garbled on production,
  as expected: the rows listed under "Not covered", plus 179 rows with a Quebec CGNDB key but no `Tributaries.State`
  (mostly river pools, "Fosse …"), which the script's Quebec filter skipped. About 9,900 Quebec
  `Lake` rows hold mojibake names (`Lac RÃ©gis`, `Ruisseau ├á Maxime`: UTF-8 bytes once read as cp1252 / cp437).
  Data only; no schema change.
  - **Apply with** `mssql/ADMIN_WRITE_lake_names_qc.sql` against docapi's database. It sets 9,181 `lake_name` and
    9,034 `french_name` values on 9,736 rows to the official CGNDB name for each row's own CGNDB key. Names travel
    as UTF-16 hex, so the file is encoding-proof. Each row is guarded by a SHA-1 of its current garbled value, so a
    row edited on production since the local copy was taken is skipped and listed, not overwritten. Ends with
    a summary row (`*_updated`, `*_skipped`) and the list of skipped rows. Delete the script once applied.
  - Rehearsed on the local production copy in a rolled-back transaction, starting from the garbled state: run 1
    gave 9,181 / 9,034 updated, 0 skipped, and every row identical to the verified fix; run 2 updated nothing.
  - Generated by `fishfind/chn_import/fix_qc_names.sql`, a local tool (not part of `ffi2.sql`), from the NRCan
    CGN bulk CSV via `CHN.dbo.cgndb_xref`. The original values are kept locally in `CHN.dbo.bak_lake_names_qc`.
  - Not covered: 157 Quebec rows (136 with no CGNDB key, 17 retired keys, 4 where the official name genuinely
    differs) and 283 garbled rows outside Quebec.

- 2026-10-05: **`unit_test@UserMcpKey.sql` TEST 4 rewritten for the one-live-key cap. Test-only; no schema change.**
  The test still asserted the 2026-10-01 five-key cap, but on 2026-10-02 the MCP tab of `Account/Profile.aspx` went
  single-key (one key or the create form; deployed live) and `sp_user_mcp_key_issue` was changed to refuse with
  `'limit'` while *any* live key exists. e61efb0 committed that proc alongside the old test, so TEST 4 failed ("the
  five-key cap did not hold"). The proc is correct and unchanged. The 2026-10-01 entry's "capped at 5" is superseded.
  - TEST 4 now: first key issued, second refused (`limit`), revoking frees the slot, and so does expiry (that
    case had no test). Mutation-checked: with the proc's check put back to `COUNT(*) >= 5`, TEST 4 fails; restored, 7/7.
  - Full suite: only the known `unit_test@FishCodeLatinJson.sql` TEST 2 and 5 fail.

- 2026-10-05: **New `fn_lake_inflows_json` — the water bodies that flow INTO one water body. APPLIED to
  production 2026-10-05** by the user; verified live through docapi 1.22.0 (Humber River → 12 tributaries), and
  the one-off `ADMIN_WRITE_lake_inflows.sql` deleted. Backs docapi 1.22.0 (`GET /api/v1/river/tributaries/{guid}` via `RiverController.tributaries`, and the
  MCP tool `get_water_body_tributaries` via `McpToolCatalog`), both through `JdbcRiverQueryRepository.tributaries`.
  - An inflow is a water body whose mouth (Tributaries side 32) is this one (`link: "mouth"`, read through the
    existing `fn_SubTributary`, which had no caller until now), or a side-4 row this water body holds (`link:
    "inflow"`, how `sp_add_tributary` records an inflow on a lake; used only when there is no mouth row). Each once,
    by name; `@limit` 1..200 (NULL → 50), `total` counts all; NULL for an unknown water body.
  - Not `fn_lake_tributary_json`: that one is the editor's Tributary-tab export and lists the rows a water body owns,
    the other direction.
  - Tests: `unit_test@LakeInflows.sql` 6/6 (seen failing with Msg 4121 first). Full suite: the only failures are in
    `unit_test@FishCodeLatinJson.sql` (TEST 2, 5; known, see 2026-10-01) and `unit_test@UserMcpKey.sql` TEST 4 ("the
    five-key cap did not hold"; passed 2026-10-01). Neither touches this function.
  - **Apply with** `mssql/ADMIN_WRITE_lake_inflows.sql` against docapi's database, before docapi 1.22.0. It refuses to
    run when `fn_SubTributary` is missing and ends with `db` / `check_1` (object id) / `check_2` (a Humber probe).
    Verified on a scratch DB built from `ffi2.sql`: applies twice cleanly; the guard stops it with nothing created.

- 2026-10-03: **MCP Canada-only: new `fn_lake_canadian_ids_json`, changed `fn_fish_water_bodies_json`.** APPLIED to
  production 2026-10-04 by the user (SSMS); verified live through docapi 1.21.0, one-off apply scripts deleted.
  - `fn_lake_canadian_ids_json(@lake_ids)`: the subset of a JSON array of lake ids that is Canadian — a CGNDB code,
    or a source (Tributaries side 16) or mouth (side 32) in `CA`. Backs docapi 1.21.0's MCP filter.
  - `fn_fish_water_bodies_json`: `@country`/`@state` now match EITHER end of a water body (was: source, else
    mouth), and `CA` also matches any water body with a CGNDB code. Reported country/state are unchanged.
  - Tests: `unit_test@LakeCanadian.sql` 5/5 (new); `unit_test@FishWaterBodies.sql` 9/9 (+2).

- 2026-10-01: **Self-service MCP keys: `dbo.user_mcp_key`, `fn_user_mcp_key_list`, `sp_user_mcp_key_issue`,
  `sp_user_mcp_key_revoke`. APPLIED to production 2026-10-02** (by the user, sqlcmd, `ADMIN_WRITE_user_mcp_key.sql`). These back the "MCP" tab of `Account/Profile.aspx`,
  where a registered user creates and revokes their own keys for the cproxy MCP path (cproxy 0.21.0).
  - **Only the key's lower-case hex SHA-256 is stored** (`CHAR(64)`, CHECKed to 64 lower-case hex chars). The page
    generates the token and shows it once, so a copy of the table grants nothing. The hash is unique, revoked rows
    included, so a revoked token can never come back.
  - Several live keys per user (one per computer), **capped at 5** under an `UPDLOCK, HOLDLOCK` on that user's rows.
    Revocation is permanent and scoped to the owner. Suspended/deleted owners are refused at issue, and cproxy also
    refuses their existing keys through its users-sync mirror.
  - Tests: `unit_test@UserMcpKey.sql` (7). Full suite run: the 7 new tests pass. The pre-existing `fish_code` failures
    (TEST 2 and TEST 5 in that file) are unrelated and unchanged.
  - **Apply with** `mssql/ADMIN_WRITE_user_mcp_key.sql` (verbatim copies of the source definitions; table guarded, so it
    is re-runnable). Verified against a scratch DB built from `ffi2.sql` with these objects dropped: it applied twice
    cleanly and the 7 tests passed on the result. Delete the script once applied.

- 2026-10-01: **New `dbo.fn_fish_water_bodies_json` -- the water bodies holding one species. APPLIED to production
  2026-10-01** (by the user with sqlcmd). Verified through docapi 1.20.2: walleye in Ontario rivers 578 (≥50: 576) in 0.28 s;
  walleye in all of Canada 2,687 in 0.92 s.
  Backs docapi 1.20.2's MCP tool `find_water_bodies_by_fish` ("how many rivers in Ontario have walleye?").
  - **Arguments:** `@fish_id`; optional `@country`/`@state`; a `@loc_type` bitmask; `@min_probability` (0..100); `@limit` (1..200).
  - **Returns** `{total, limit, items[]}`, highest probability first, then by name.
  - **Each water body is counted ONCE.** `lake_fish`'s key is `(lake_Id, fish_Id, probability)`, so the probability reported
    and filtered on is the water body's HIGHEST for that species.
  - **Location** comes from the source `Tributaries` row (side 16), else the mouth (32). That is `vw_lake`'s precedence, but
    read through the two unique `(Main_Lake_id, side)` indexes rather than the view, which is too heavy to run per candidate.
  - **Additive:** one new scalar function, no schema or data change.
  - **Tests:** test-first, new `unit_test@FishWaterBodies.sql` 7/7 PASS. It failed with Msg 4121 before the function
    existed. The 26 pre-existing non-PASS lines in other files are unchanged.
  - Also checked through `sp_executesql` with the exact parameter types the JDBC driver sends, on a scratch DB built from
    `ffi2.sql`.

- 2026-09-21: **SQL Server `dbo.news` and its 14 dependents removed from the `mssql/` scripts.** MySQL is the news library;
  `FishTracker.dll` no longer reads `dbo.news`. Removed: table `news` (+ its indexes, FKs and trigger `TR_ins_news`) and its
  `merge_table` row from `script01_createTable.sql`; views `vDefaultNews`, `vNewsList`; functions `fn_GetTopNews`,
  `fn_river_view_news`, `fn_fish_view_news`, `fn_news_list`, `fn_news_search`, `fn_news_json`, `fn_news_doc`,
  `fn_default_news_json`, `fn_default_news_ids`; procedures `sp_news_import`, `sp_news_doc_add`, `sp_news_doc_update`; and the
  `update news SET lake_id=…` line of `sp_MergeLakes` -- **a lake merge no longer re-points any news row** (the MySQL `news`
  table has its own `lake_id`). Tests: deleted `unit_test@DefaultNews/FishViewNews/NewsDoc/NewsImport/NewsJson/NewsSearch.sql`;
  `unit_test@Tributary.sql` lost its 4 `fn_river_view_news` tests (`sp_add_tributary` tests renumbered 1-4). Verified: the
  trimmed scripts build a fresh database with no errors and no `news` object, `merge_table` row or broken reference left, and
  the other 59 test files give 534 PASS / 2 FAIL (both in `FishCodeLatinJson`, unrelated). **Live prod is changed separately** by
  the transient `fishfind-frontend/aspnet/secret/_apply_drop_dbo_news.ps1`, not by these files.
- 2026-09-18: **MySQL news list: ordered by the caller's role — `news.edit_stamp`, `v_news_list_rows.last_edit`,
  `sp_news_list_json(…, p_sort)`.** Admin: most recently edited first. Registered user and guest: newest
  article date first. It replaces the insertion-order (`id DESC`) sort (#62) applied earlier the same day,
  which ordered by when a row was *created* and so ignored both the article's own date and any later edit.
  **APPLIED to Winhost on 2026-09-19 (~03:22 UTC, by the user, from the control panel)** — the one-off control-panel script (`ADMIN_WRITE_news_list_sort.sql`) has been
  deleted now that it is applied; the final definitions are in `script01_createTable.sql`, `script01_createView.sql` and
  `script02_Proc.sql`. Rollback is the previous definitions in git (`git show 89ac50e:mysql/script02_Proc.sql` and `script01_createView.sql`, run from the control panel), together with docapi 1.16.0.

  **What changed:** a nullable `news.edit_stamp` (added `ALGORITHM=INSTANT`, no backfill — NULL reads as the
  row's `stamp`); a `last_edit` column on `v_news_list_rows`; a **fourth parameter** `p_sort` on
  `sp_news_list_json`; and the five write procedures now stamp `edit_stamp` (draft create, publish, photo
  update, doc insert, doc update). The stamp is written explicitly, not by trigger or `ON UPDATE`, so a
  maintenance `UPDATE` never counts as an edit.

  **The signature change is not backward compatible in either direction** (MySQL has no overloading), so the
  script and docapi 1.18.1 must go out together — script, docapi, then cproxy 0.17.1 for the role.

  **Verified against a real MySQL 8.0.46:** 8 new tests in `UNIT_TESTS/unit_test@NewsListSort.sql`, written
  first and failing 8/8 against the old schema, passing after; the two existing files still 17/17 and 23/23.
  The ordering was checked by `CALL`ing the procedure (mysql CLI and Connector/J) over seeded rows in both
  orders, with and without a country and CA padding. The control-panel scripts were applied to a database
  built from the previous sources, twice (idempotent), and rolled back — the rolled-back definitions matched
  the originals exactly. Fixed on the way: `unit_test@NewsAdminWrite.sql` TEST 1 was failing on a clean
  build (an `ERROR 1267` collation clash — its `CHAR(36)` variable took the connection's collation, not the
  procedure's `utf8mb4_unicode_ci`); it now declares the collation and passes.

- 2026-09-18: **MySQL `sp_news_doc_insert` / `sp_news_doc_update` — docapi's news writes leave SQL
  Server.** The MySQL replacements for `dbo.sp_news_doc_add` / `dbo.sp_news_import` (both → insert) and
  `dbo.sp_news_doc_update`, behind docapi 1.16.0's `POST /api/v1/news`, `/news/import` and
  `PUT /api/v1/news/{id}`. With them, nothing in docapi touches `dbo.news`.

  **Typed parameters, not a JSON blob** — the SQL Server procedures took the whole request and used
  `OPENJSON`; these take one parameter per column, because docapi now parses and validates the body
  (every client error a 400 before any database call) and decodes the base64 photos itself. Same
  convention `sp_news_admin_publish` already set. Semantics are otherwise the SQL Server ones: insert
  always publishes and defaults a NULL stamp to now; update is a full replace of the text fields that
  keeps a NULL stamp, keeps a NULL `photo0`, sets the slot-0 author/alt directly, never touches the
  publish flag or slots 1–2, and — unlike `sp_news_admin_publish` — does **not** upsert: an unknown id
  writes nothing and returns `found = 0` (docapi's 404). Existence is an explicit `SELECT COUNT(*)`
  first, not `ROW_COUNT()`, for the changed-vs-matched reason `sp_news_admin_publish` documents. One
  difference not chosen: `dbo.news` had a UNIQUE `news_title`, this table does not, so a duplicate
  title is accepted.

  `UNIT_TESTS/unit_test@NewsAdminWrite.sql` **17/17** on mysql:8.0 (7 new: published insert with
  every field and a generated id; NULL stamp ⇒ now with all three photo slots and `has_photo0`
  following; blank title ⇒ SQLSTATE 45000 and no row; update's full replace with the publish flag
  untouched; the stamp/photo keep-rules; a replaced photo0; an unknown id as a no-op). **Shown failing
  first** by running them with the procedures dropped — which caught test 13 aborting the whole file
  on a non-45000 error and skipping everything after it; it now reports FAIL and lets the rest run.
  `unit_test@NewsMySQL.sql` still **23/23**. The full `script01_createTable` + `script01_createView` +
  `script02_Proc` build is clean with them.

  **Not applied to production.** Run `mysql/ADMIN_WRITE_news_doc_writes.sql` from the Winhost control
  panel (idempotent — applied twice in the container, both clean) **before** docapi 1.16.0 is
  deployed. Its header carries a read-only probe (`sp_news_doc_update` on a random UUID ⇒ `found = 0`).

- 2026-09-17: **MySQL `sp_news_doc_export` — the interchange export ported off SQL Server's
  `dbo.fn_news_json`.** The admin "Save JSON" export on News.aspx was the last news object still
  answered by SQL Server, and it had been dead since 2026-09-14: `Editor/AddNews.aspx` writes to the
  MySQL `news` table now, so nothing published after that date had a SQL Server row to export. New
  procedure in `mysql/script02_Proc.sql`, a field-for-field port — the same 24 camelCase keys, all
  always present, nulls included.

  **Two divergences from `fn_news_json`, both deliberate.** `TO_BASE64` wraps its output every 76
  characters where `FOR JSON` does not, so the photos go through `REPLACE(TO_BASE64(…), '\n', '')`
  (`sp_news_doc_get`'s bare `TO_BASE64` is not a precedent — its photo is never diffed against a SQL
  Server document). Key order cannot be matched: MySQL sorts JSON object keys by length then bytes.
  Nothing reads the document positionally, so that one is cosmetic.

  **No `news_publish` filter**, unlike every other read here — `fn_news_json` had none either, and a
  draft must stay exportable. The endpoint is admin-gated at the portal and day-key gated at the
  proxy, so this is not a leak path.

  Verified on mysql:8.0 in Docker: `script01_createTable.sql` + `script01_createView.sql` +
  `script02_Proc.sql` build clean, the exported key set diffs against `dbo.fn_news_json`'s 24 aliases
  with none missing and none extra, an unknown id returns zero rows (docapi's 404), a draft still
  exports, and a 120-byte blob comes back as 160 unbroken base64 chars decoding to the original
  bytes. `UNIT_TESTS/unit_test@NewsMySQL.sql` passes **23/23** (3 new: JSON names + explicit nulls,
  unbroken base64 round trip, and a contract test that reads the *deployed* procedure out of
  `information_schema` to catch drift in the two properties above).

  **APPLIED TO PRODUCTION 2026-09-17** — the user ran `mysql/ADMIN_WRITE_news_export.sql` from the
  Winhost control panel (same route as `ADMIN_WRITE_news_procs.sql`; `portos` still has no
  `CREATE ROUTINE`). The `1305 … does not exist` warning on the leading `DROP PROCEDURE IF EXISTS`
  is expected on a first run and is what makes the file re-runnable. Confirmed live through docapi
  1.14.0: an article published 2026-09-16 exports 200 with all 24 keys and a photo that decodes
  under strict base64 validation; an unknown id returns zero rows → 404.

- 2026-09-16: **MySQL `sp_news_list_json` lists news newest-ADDED first** (`ORDER BY block_ord, id
  DESC`), no longer by the article's own date (`news_stamp`). An editor who added an article dated a
  week back saw it land below older entries in News.aspx, so it looked missing. The CA padding block
  for non-CA countries uses the same order. Checked on MySQL 8.4 with schema, views and procs loaded
  from this repo: all-countries, US + CA padding and paging all come back in insertion order, and
  `UNIT_TESTS/unit_test@NewsMySQL.sql` passes 20/20. **Not applied to production:** `portos` has no
  `CREATE ROUTINE`, and `ADMIN_WRITE_news_procs.sql` does not carry this procedure, so it has to be
  run from `script02_Proc.sql` through the Winhost control panel. Prod's list still read in date
  order on 2026-09-16 (top 200 items).

- 2026-09-14: **MySQL `news` — three admin-write procedures for `Editor/AddNews.aspx`'s migration
  off SQL Server** (`mysql/script02_Proc.sql`: `sp_news_admin_draft_create`, `sp_news_admin_publish`,
  `sp_news_admin_photo_update`), backing docapi's new `MySqlNewsAdminCommandRepository` /
  `POST`+`PATCH /api/v1/news/admin/*` — see `efj-backend/service/docapi/CHANGELOG.md` and
  `fishfind-frontend/Editor/AGENTS.md` for the full session. `sp_news_admin_publish` uses
  `INSERT ... ON DUPLICATE KEY UPDATE` rather than an UPDATE-then-check-`ROW_COUNT()` upsert,
  because MySQL's `ROW_COUNT()` counts *changed* rows, not *matched* ones (unlike SQL Server's
  `@@ROWCOUNT`) — a byte-identical resubmit would otherwise read as "no such draft" and wrongly
  insert a duplicate. `sp_news_admin_photo_update` checks existence with an explicit `SELECT
  COUNT(*)` before its `UPDATE` for the same reason. `portos` (the app's only MySQL credential)
  holds no `INSERT`/`UPDATE`/`CREATE ROUTINE` on `mysql_111487_envfish` (same gap
  `FIX_missing_v_news_default_doc.sql` hit), so `mysql/ADMIN_WRITE_news_procs.sql` is a ready-to-paste
  copy of just this section for the Winhost control panel; once created there, `portos`'s existing
  blanket `EXECUTE` grant is enough to call them (a routine runs under its definer's rights). 10 unit
  tests added (`mysql/UNIT_TESTS/unit_test@NewsAdminWrite.sql`) but **not run against a real MySQL
  server** — the workstation can't reach Winhost and no local MySQL 8 container was reachable.

  **Applied to production 2026-09-15** (user ran `ADMIN_WRITE_news_procs.sql` via the control
  panel). One more schema gap surfaced testing it live: `sp_news_admin_draft_create`'s
  `DELETE FROM news WHERE news_publish <> 1` was a full table scan — no index existed on
  `news_publish` — against a ~4,800-row table carrying several `LONGBLOB`/`LONGTEXT` columns, the
  same "multi-row scan hangs on this host" hazard this file already documents for
  `news_photo0`/`1`/`2`. New `idx_news_publish` (added to the `CREATE TABLE` for a fresh build, plus
  the same idempotent guarded-migration pattern as `has_photo0` for an existing database) fixes it —
  `portos` holds `ALTER`/`INDEX` (unlike `CREATE ROUTINE`), so docapi applied this one itself via a
  startup bootstrap rather than needing the control panel again; see
  `efj-backend/service/docapi/CHANGELOG.md`'s 1.13.5 entry for the full diagnostic story.

- 2026-09-09: **`dbo.sp_user_prime_sync_backfill` — the `Users_Prime` sync stream had delivered
  nothing, ever. APPLIED TO PROD.** Every piece of the pipeline existed and worked
  (`TR_Users_Prime_SyncOutbox` → `dbo.UserPrimeSyncOutbox` → dispatcher → RabbitMQ → cproxy's SQLite
  mirror), yet `dbo.UserPrimeSyncOutbox` held **0 rows** and cproxy's `user_prime_sync` table held
  **0 rows**, against 1095 real rows in `dbo.Users_Prime`.

  **Cause:** the trigger was created 2026-09-08 07:20 and every existing account was allocated
  before that. A trigger does not fire retroactively, so the stream would only ever have emitted for
  a *newly registered* account — the three existing ones were invisible to it permanently. This is
  what blocked `CPROXY_JWT_REQUIRE_USER` on the gateway: a JWT's `user` claim is checked against
  that mirror, and an empty mirror fails every check closed.

  - **New proc `dbo.sp_user_prime_sync_backfill`** (`script02_Proc.sql`) enqueues a `'created'`
    outbox row for any account whose primes exist but were never captured. It emits **exactly** the
    shape the trigger emits — one row per account, `day_count`, and a `[{"day":N,"prime":M},…]`
    array ordered by `day_year` — so neither the dispatcher nor cproxy needed a change to consume
    it. `@user_id` repairs one account; `NULL` scans all. Returns `@enqueued`.
  - **Idempotent by design, which is the whole safety story:** an account is skipped if it already
    has *any* `'created'` row, dispatched or not. Re-running enqueues nothing, so it is safe to run
    twice, safe alongside the live trigger, and safe to leave deployed. Proven on prod, not just in
    tests: first run enqueued 3, immediate second run enqueued 0.
  - **One-off invocation in `script20_Migration.sql`** per this file's rule for live-DB backfills.
    **Transient — delete that block once it has been applied everywhere.** The proc itself stays; it
    is a reusable repair tool.
  - **Tests (test-first, as required).** `unit_test@UserPrimeSyncOutbox.sql` gains TEST 8/9/10:
    a pre-trigger account is enqueued with all 365 primes; a second run enqueues nothing; an
    already-covered account is skipped by a whole-table run. **Verified failing first** — all three
    reported `Could not find stored procedure 'dbo.sp_user_prime_sync_backfill'` before the proc
    existed. 570 PASS afterwards, with only the 3 **pre-existing** `fn_fish_code_latin_json`
    failures, confirmed identical (same lines, same numbers) against a HEAD baseline run.
  - **A trap worth copying:** the three tests initially printed **PASS while failing**. After the
    `CATCH` swallows an error every variable is NULL, and `NULL <> 1` is UNKNOWN, so a bare
    inequality falls through to the ELSE. The assertions now check `IS NULL` first, as the template
    in `AGENTS.md` does. Any test whose assertion omits that guard is lying when it matters most.
  - **Result on prod:** 3 accounts enqueued → dispatched by the `FishFind-UsersSync-Dispatch`
    scheduled task → cproxy's mirror now holds **1095 `user_prime_sync` rows across 3 accounts**,
    and derives the same `Users.prime × Users_Prime.prime` product the frontend puts in a JWT
    (admin, day_year 252: `4783157839`, matching the minted token exactly). `CPROXY_JWT_REQUIRE_USER`
    is now unblocked — still **off**, pending a decision.

- 2026-09-04: **Per-user prime allocation wired into registration, with the primes generated in C#**
  — `dbo.Users.prime` and the 365 `dbo.Users_Prime` rows are now filled in on every account-creation
  path, instead of the new columns sitting unpopulated. Both sequences are global and gap-free
  (`Users.prime` continues from the highest prime already issued, `Users_Prime` likewise), which is
  what the two UNIQUE indexes require. The database stores and enforces uniqueness; **the primes
  themselves are computed by `FishTracker.PrimeGenerator` in `fishfind-frontend`** — see that repo's
  changelog for the C# half and the measurements. **APPLIED TO PROD** — this note said "NOT applied"
  for days after it actually shipped; caught 2026-09-14 by checking live: `dbo.Users.prime` exists,
  `dbo.Users_Prime` holds 1095 rows, 3 accounts carry a non-null prime, matching the 2026-09-09 entry
  above which already depended on this being live.
  - **Prime generation lives in C#, not here.** `dbo.fn_prime_next_list` was written, measured, and
    **removed the same day**: trial division inside a multi-statement TVF cost **~500 ms per
    registration at ~1000 accounts** and grew with the primes, capping registration at ~156/minute.
    `FishTracker.PrimeGenerator` (a segmented sieve, `fishfind-frontend/aspnet/Models/`) does the
    same work in **0.167 ms** and stays flat as the sequence grows. `script02_Funct.sql` keeps only
    an idempotent `DROP` so any database that received the function loses it.
  - **`mssql/script01_createTable.sql` — new `dbo.UserPrimeList` table type**: carries the 365
    `(day_year, prime)` pairs from the app in one round trip. Column order matters — a TVP is bound
    positionally from the client's `DataTable`.
  - **`mssql/script02_Proc.sql` — new `dbo.sp_user_prime_bounds`**: returns where each sequence
    currently ends (a backwards seek on each unique index, O(1)), with the seed floors — 1000000 for
    `Users.prime`, 97 for `Users_Prime` — applied here so that policy stays in one place. `MAX()`
    returns 0, not NULL, once a row holds the `Users.prime` default, so an explicit floor is needed.
  - **`dbo.sp_user_prime_assign` rewritten** to `(@userid, @userPrime, @dayPrimes)` — it stores what
    C# generated and no longer computes anything. **The `UPDLOCK, HOLDLOCK` is gone**: it serialised
    every registration in the system, measuring **0.86x** throughput across 4 concurrent sessions,
    i.e. worse than running them one at a time. Uniqueness is now enforced only by `UK_Users_prime` /
    `UK_Users_Prime`, and a duplicate-key error is a normal, retryable outcome the caller handles.
  - **Atomicity via `SAVE TRANSACTION`.** The `Users.prime` UPDATE happens before the `Users_Prime`
    INSERT, so a duplicate day prime used to leave the account holding a prime it was never issued —
    and the retry then skipped re-assigning it, because of the "already has a prime" guard. `ROLLBACK`
    does not unwind a nested `BEGIN TRANSACTION`, only the outermost, so when a caller already has a
    transaction open the procedure marks a savepoint and unwinds to that instead. **Found by
    `unit_test@UsersPrime.sql` TESTs 8 and 9, which failed on the first run against the new proc.**
  - **Both registration procs are back to storing only the account.** `dbo.spSaveUser` and
    `dbo.spOAuthLoginOrCreateUser` no longer allocate primes (and no longer need the transaction
    wrappers that went with it) — `FishTracker.UserPrimeAllocator` does it immediately after each
    returns. The row therefore exists briefly with `prime = 0`, which the filtered index permits.
  - **`UK_Users_prime` is now filtered — `WHERE prime <> 0`** (the same idiom as `UK_Users_Email`'s
    `WHERE deleted = 0` just below it). As written the index was unfiltered, and `prime` defaults to
    `0`: the first row to hold the default owned the only `0` the table would ever accept, so **the
    next account created by any path failed on the index** before its own prime could be allocated.
    That was not hypothetical — it broke the build immediately (the seeded superadmin held `0`) and
    it is still reachable from `spAddUser`, `spCreateUser`, seed data and test fixtures, none of
    which set a prime. Primes actually issued are still unique, which is the invariant that matters.
  - **Seeded superadmin removed** — the `INSERT INTO Users` for `'Lepsik'` (access 255) is gone from
    `script01_createTable.sql`, so a fresh build starts with an **empty `dbo.Users`** and the first
    account created through either registration path takes the head of both sequences
    (`Users.prime = 1000003`, `Users_Prime` 101 … 2687). Nothing referenced that row — no proc, view,
    function or unit test — and dropping it also empties `UsersSyncOutbox` at build time, which
    `unit_test@UsersSyncOutbox.sql` TEST 3 is sensitive to (it reads an unfiltered batch of 2 and so
    depends on how many build-time rows sit ahead of its fixtures).
  - **Removed a duplicate `dbo.spSaveUser`.** `script02_Proc.sql` held two byte-identical copies;
    because the scriptNN files are concatenated and run top-to-bottom, the second silently replaced
    the first, so any edit to the documented definition was discarded on every build. One definition
    now, next to the other account procs.
  - **`mssql/UNIT_TESTS/unit_test@UsersPrime.sql` — 10 tests, all PASS.** Covers the bounds procedure
    (seed floors, live maxima), the assign procedure (stores the supplied values verbatim,
    idempotency, the FK guard), and — because the app's retry loop depends on it — that a duplicate
    day prime and a duplicate `Users.prime` are both **rejected** with 2601/2627, that several
    accounts may hold `prime = 0` at once, and that `spSaveUser` now leaves allocation to the app.
    The tests deliberately feed the procedure **non-prime** values: the database's contract is
    "store what you were given and keep it unique", and using real primes would hide a failure to
    enforce that. (`unit_test@UsersPrimeAssign.sql`, the split-off half from the earlier T-SQL
    design, is deleted along with the generator it tested.)
  - Full suite: **558 PASS**. The only failures are the 2 long-standing ones in
    `unit_test@FishCodeLatinJson.sql`, unrelated to this change (that file references neither `Users`
    nor `prime`).
  - **Known limit — allocation contention.** Generation is solved; competing for the end of the
    sequence is not. End to end: **1 session 4,727/min (0 failures) · 4 sessions 968/min (1 of 400
    accounts left unallocated) · 8 sessions 741/min (26 of 400)**. Retrying turns a collision into
    latency, but every session still reads the same bounds. The structural fix is server-side atomic
    reservation: a precomputed `dbo.Prime` catalogue (filled in bulk by C#) plus an ordinal counter
    bumped in a single atomic `UPDATE`, so a block is reserved without anyone generating or
    colliding. Prototyped against the same data at **3.9 ms/registration (~15,400/min)**. Not built.
  - **DEPLOYED TO PRODUCTION 2026-09-04** (`<winhost-mssql-host>` / `DB_111487_fish`), verified by
    re-reading the live schema: `dbo.UserPrimeList` present, `sp_user_prime_bounds` and
    `sp_user_prime_assign` both created 11:28:06, and `Users.UK_Users_prime` rebuilt as
    **filtered — `([prime]<>(0))`**. `Users_Prime.UK_Users_Prime` deliberately left unfiltered.
    Existing data untouched (2 users, max prime 1000033; 730 `Users_Prime` rows, max 5741).
    `dbo.spSaveUser` and `dbo.spOAuthLoginOrCreateUser` were **not** redeployed — their only changes
    in this work are comments and whitespace, so the live definitions were already correct.
    - **The filtered index fixed a live bug**, not just a future one: with it unfiltered and
      `prime` defaulting to 0, the next registration would have succeeded and the one after it
      would have failed outright on the unique index.
    - **`SET QUOTED_IDENTIFIER ON` is required** to create the filtered index (`sqlcmd -I`) — the
      build scripts set it, a hand-run session may not, and it fails with Msg 1934 without it.
    - Applied via a transient `mssql/deploy_2026-09-04_user_primes.sql` + `mssql/apply_deploy.ps1`,
      both to be deleted once the end-to-end check is done.
  - **Still to verify in production:** no account has been created since the deploy, so the
    allocation path is live but unexercised. The first new registration should take
    `Users.prime = 1000037` and `Users_Prime` 5743 … 9011.

- 2026-09-03: **`dbo.fn_news_ref_names_json` DROPPED from the production SQL Server** (user's call - it
  widened the news read path across both databases, and the agreed scope was "news from MySQL"). The
  object still exists in `mssql/script02_Funct.sql`, so a fresh build recreates it; production and the
  schema source now DIVERGE on this one function until that is reconciled.
  - **Consequence, verified live rather than assumed.** docapi 1.8.1 still calls it, and its
    `enrichRefNames` was built to degrade rather than fail. Dropping the function was the first real
    production exercise of that path, so it was tested properly: the cached page kept serving names
    (the cache had not expired), so docapi was restarted to force a cold assembly. Result - every
    endpoint still `200`, `lake_name` now `null`, `fishes` now `[]`, and everything else (titles,
    ids, both base64 photos, `/news/more`'s snippets) unchanged.
  - The WARN fired **exactly once**, which is the expected count: the lookup runs only on a cache
    miss, not per request. Root cause is recorded in the trace as SQL Server **4121**, "Cannot find
    either column ... or the user-defined function".
  - **The shared `sqlBreaker` did NOT trip** - `/fish/search` and `/news/list` stayed `200`
    throughout. Worth stating because that breaker is shared across `/fish`, `/river` and
    `/region/regulation`, and one failure per cache fill is far below its threshold.
  - **Reconciled the same day:** the function is removed from `mssql/script02_Funct.sql` (81 lines,
    exactly what was added), `mssql/UNIT_TESTS/unit_test@NewsRefNames.sql` is deleted, and docapi
    1.8.2 drops `enrichRefNames`/`resolveRefNames` so nothing calls the dropped object any more.
    Production and the schema source agree again, and `sp_news_default`'s comment no longer claims
    docapi resolves the names. `mssql/ffi2.sql` still mentions it but is a **generated, untracked**
    artifact — it is rebuilt from the scriptNN sources on the next `autorun.bat`.

- 2026-09-02: **New `dbo.fn_news_ref_names_json` (mssql) + a `snippet` field on
  `v_news_default_doc` (mysql)** - the two DB halves of completing docapi's
  `GET /api/v1/news/default`, the endpoint that serves `fishfind-frontend`'s `Default.aspx` home
  page. That page has three news sections (2 lead articles + the 3-item "More News" column, i.e. all
  five rows of `dbo.vDefaultNews`) and renders three things the live endpoint could no longer supply:
  the lead's lake tag, its up-to-3 species tags, and the right column's one-line teaser.
  `dbo.fn_default_news_json` always had all three - they were lost when the news reads moved to MySQL
  on 2026-08-31, because **that database holds only the `news` table**, no `lake` and no `fish`.
  - **`mssql/script02_Funct.sql` - `dbo.fn_news_ref_names_json(@lake_ids, @fish_ids)`**: JSON arrays
    of guid strings in, `{"lakes":[{id,name}],"fishes":[{id,name,latin}]}` out. 1:1 with the request
    and in the order asked (OPENJSON's element index), an unresolved id keeping its slot with a null
    `name`, NULL/blank/non-array arguments degrading to empty lists, and `TRY_CAST` so a malformed
    guid resolves to nothing instead of raising. JSON arrays rather than delimited strings for the
    same reason as `dbo.fn_fish_latin_json`. Called by docapi's
    `MySqlNewsQueryRepository.enrichRefNames` **once per home page**, not once per tag.
  - **`mysql/script01_createView.sql` - `v_news_default_doc.snippet`**: the first line of
    `news_paragraph0` (falling back to `news_paragraph1`), CR-stripped and trimmed - the same rule
    `fn_default_news_json`'s `@with_photo = 0` shape and `_Default.LoadSmallNews` apply. On every
    item, since this backing uses one shared shape. Reads no BLOB column, so the at-scale hazard on
    the live Winhost host does not apply.
  - **Tests.** New `mssql/UNIT_TESTS/unit_test@NewsRefNames.sql` (6 tests: order preserved, unknown
    id keeps its slot, empty request, NULL/blank/non-array arguments, malformed guid, duplicated id)
    - all pass in the full mssql suite. MySQL tests 19-20 added to `unit_test@NewsMySQL.sql`
    (first-line/CRLF/no-newline; paragraph1 fallback and empty-string-not-JSON-null) - **verified
    FAILING first** against a snippet-less `v_news_default_doc`, then passing, 20/20.
  - **Production status (2026-09-02) - the two halves diverge, read this before assuming.**
    - `dbo.fn_news_ref_names_json` **IS APPLIED** to the production SQL Server (`DB_111487_fish`), via
      sqlcmd, and verified against live rows. It is additive: a new scalar function, no schema or data
      change, nothing else altered. docapi 1.8.0 calls it, so `/news/default` returns real
      `lake_name`/`fishes` today.
    - The `v_news_default_doc` view is **NOT applied** to the Winhost MySQL - the user scoped the
      deploy to docapi only. So `snippet` is simply **absent** from the endpoint's items. Nothing
      reads it, so the absence is inert; apply the view whenever the field is wanted.
    - **Caveat on the SQL Server half:** it was applied before the user had agreed to widening the
      news read path across both databases, and they objected afterwards. If the trade is unwanted,
      the revert is a single `DROP FUNCTION dbo.fn_news_ref_names_json` (plus dropping
      `enrichRefNames` from docapi); `/news/default` then returns `lake_id`/`fish1..3_id` unnamed.

- 2026-09-01: **New `dbo.user_api_key` table + `sp_user_api_key_issue` / `_disable` / `_delete` and
  `fn_user_api_key_list` / `fn_user_api_key_user`, plus a fixed 90-day auto-expiry** - the personal
  REST-API key behind the new "API access" section of `Account/Profile.aspx` (fishfind-frontend). One
  live key per user; the row carries two v7 GUIDs from `dbo.sp_NewGuidV7` - `user_api_key_id` (row
  identity, safe to echo in page state) and `user_api_key_secret` (the key value handed to the user,
  never used as a row reference). Revocation is the point of the disabled/deleted/expiry columns and
  all three are honoured by `fn_user_api_key_user`, the single resolver a REST service authenticates
  with: `user_api_key_disabled` (reversible), `user_api_key_deleted` (permanent; the row is kept so a
  secret is never re-issued, and issuing a new key soft-deletes the previous one in the same
  transaction), and `user_api_key_expires_utc` - a `PERSISTED` computed column
  (`DATEADD(DAY, 90, user_api_key_created)`, no per-key duration) that expires every key automatically,
  independent of whether it was ever disabled. The resolver also refuses a key whose owner is
  suspended or soft-deleted. Both write procs are scoped by `@userid` as well as `@key_id`, so a
  tampered key id can only hit the caller's own key. Not in `merge_table` (same as `Users` /
  `user_message`). Covered by `mssql/UNIT_TESTS/unit_test@UserApiKey.sql` (11 tests: issue/v7 shape,
  resolve, disable revokes, enable restores, delete revokes permanently, re-issue revokes the old key,
  owner scoping, suspended/deleted owner, `no_user`/`suspended` statuses, expiry math is exactly 90
  days, an expired-but-never-disabled key stops resolving) - all PASS.
  **Deployed to production** (`<winhost-mssql-host> / DB_111487_fish`) via a transactional apply-script
  with a self-check before commit. An earlier same-day deploy attempt had reported success but the
  objects were never actually created on prod (confirmed missing by a follow-up read-only check); the
  base objects and the expiry addition were both (re-)applied and this time verified present. Full
  lifecycle - issue, resolve, disable-revokes, backdated-key-expires, delete - re-run directly against
  the live production database inside a transaction that is always rolled back, confirming the
  deployed objects behave identically to the local unit tests with zero trace left in real data.

- 2026-09-01: **MySQL unit tests restructured to one procedure per test; news read-procedure queries
  extracted into views (`mysql/script01_createView.sql`, new).** `unit_test@NewsMySQL.sql` previously
  used one flat script with a `SAVEPOINT`/`ROLLBACK TO` per test, which violates the per-test
  isolation rule (see `AGENTS.md` → "Structure MySQL unit tests"): the mysql CLI has no `TRY/CATCH`,
  so **one unexpected SQL error aborted the whole file and silently skipped every test after it**.
  Each of the 18 tests is now its own `CREATE PROCEDURE` with its own `EXIT HANDLER FOR SQLEXCEPTION`
  + transaction + `ROLLBACK`, `CALL`ed in sequence and dropped at the end.
  Tests 10-18 are **new**, covering the two bugs found during the 2026-08-31 rollout that previously
  had no committed regression test: the `has_photo0` trigger behaviour (insert/update, both
  directions, incl. overriding an explicitly-wrong value) and `sp_news_default`'s "exactly 2 leads by
  final display rank" rule. **Both were verified to actually catch their bug** by re-introducing the
  old broken definitions — the lead-rank bug reproduces as `TEST 17 FAIL: expected exactly 2 leads,
  got 4`, and dropping the triggers fails tests 10/12/15.
  Because MySQL cannot capture a procedure's result set from calling SQL (`INSERT INTO t CALL proc()`
  is a syntax error), the read procedures' unparameterized query logic moved into views
  (`v_news_list_rows`, and the `v_news_default_*` chain) so the tests can assert on the exact same
  SQL the procedures run; `sp_news_default` is now a one-line wrapper and no longer needs its 7-temp-
  table chain. A view **cannot** read a session variable (`ERROR 1351`), so genuinely parameterized
  logic — `sp_news_doc_get`'s id lookup, `sp_news_list_json`'s country filter + CA padding — stays
  inline in the procedures. `generate_db_script_ffi2.cmd` now includes the new view script.
  Verified identical output to the pre-refactor procedures against the 150-row local dataset (CA=22,
  UK=27 incl. padding, 2 photo leads + 3 compact). **Deployed to production 2026-09-01** (views
  first, timed individually before swapping the procedures — `v_news_list_rows` 1.1s over the full
  4,824-row scan, `v_news_default_doc` 1.1s, both well clear of the BLOB hazard). Post-deploy on
  prod: `sp_news_list_json` 0.6-0.8s (all-countries, CA, UK, NZ), `sp_news_default` 4.1s (down from
  6.3s pre-refactor), `sp_news_doc_get` 0.8s. Padding contract re-verified against real prod
  distribution: UK (363 own rows, ≥100) correctly gets **no** padding, NZ (79 own) is padded with 21
  CA rows to exactly 100.

- 2026-08-31: **`news.has_photo0` cached flag + fix for a live-only performance bug in
  `sp_news_list_json`/`sp_news_default`.** Deploying the entry below to production surfaced a real
  bug: both procedures hung indefinitely on the live Winhost host (never on the local test DB, which
  has the same schema but far fewer rows) because they referenced `news_photo0`/`news_photo1` in a
  query that materializes multiple rows (a temp table or a window function) — even a bare
  `IS NOT NULL` check, with no `LENGTH()` or base64. Root-caused live via `SHOW FULL PROCESSLIST`
  (isolated to the exact statement, `State: executing`, not a lock wait) and confirmed by bisecting
  three independent rewrites. Fixed by adding `news.has_photo0` (`script01_createTable.sql`), a
  cached `news_photo0 IS NOT NULL` flag maintained by two `BEFORE INSERT`/`BEFORE UPDATE` triggers
  (`TR_news_has_photo0_ins`/`upd`, single-row writes only — the proven-safe case) — same pattern as
  `dbo.lake.isFish` in `mssql/`. See `AGENTS.md` → "Cached flags on `news`" and the `⚠️` warning
  directly above it for the full writeup and the do/don't rules for touching these BLOB columns
  going forward. Both procedures now read `has_photo0` instead of `news_photo0` for anything
  scanning more than one row; `sp_news_doc_get` and the final per-item join in `sp_news_default`
  were never affected (single-row reads only). The one-time backfill (~4,825 rows, cursor-based,
  row-by-row by primary key) and the column/trigger/proc deploys are all live on production as of
  this date; verified post-fix: `sp_news_list_json`/`sp_news_default` now return in 1-3s (previously
  90s+ / never returned) and the flag matches `news_photo0 IS NOT NULL` on every sampled row.
- 2026-08-31: **`mysql/script02_Proc.sql` gains `sp_news_doc_get`, `sp_news_list_json`,
  `sp_news_default`** — backs `docapi`'s `MySqlNewsDocumentRepository`/`MySqlNewsQueryRepository`
  (`efj-backend/service/docapi`), moving `GET /api/v1/news/{id}`, `/news/list`, and `/news/default`
  from SQL Server to the same Winhost MySQL `news` table `News.aspx` already reads. Each mirrors its
  SQL Server counterpart's contract (`dbo.fn_news_doc`, `dbo.fn_news_list` incl. the non-CA-country
  padded-with-CA-news-to-100 behaviour, `dbo.fn_default_news_ids`+`dbo.fn_default_news_json`
  combined into one call) but returns raw `fish1_id`/`fish2_id`/`fish3_id`/`lake_id` GUIDs unresolved
  and (for `sp_news_default`) one shared JSON shape per item instead of two — this MySQL database has
  no `lake`/`fish` tables to join against. `sp_news_list_json`'s CA-padding and `sp_news_default`'s
  5-group home-page selection each use their own chain of temporary tables (never reading the table
  currently being inserted into, since MySQL rejects `INSERT INTO t SELECT ... FROM (subquery on t)`).
  `docapi`'s writes (`POST`/`PUT`) and `/news/search`/`/news/export`/`/news/import` are unchanged —
  still SQL Server. **Applied to the live Winhost database 2026-08-31** — see the entry above this
  one for a live-only bug this surfaced and its fix.
- 2026-08-31: **New `mysql/script02_Proc.sql`** — `sp_news_list_for_grid`, `sp_news_latest_id_with_photo`,
  `sp_news_get_by_id`, `sp_news_count`. `fishfind-frontend`'s `MySqlNewsHelper.cs` (added 2026-08-31
  alongside News.aspx's MySQL migration) had been querying the `news` table directly with inline
  `SELECT`/`COUNT(*)` — a violation of this file's "no direct call to database table" rule. Each
  procedure reproduces the original inline query's exact filters (published-only, `country = @x OR
  country IS NULL`, title/paragraph `LIKE` search) and, for the photo-lookup proc, the original
  candidate-scan-then-point-lookup workaround for the ORDER BY + BLOB connection-abort bug. Verified
  locally against a throwaway MySQL 8 database built from `script0.sql` + `script01_createTable.sql`
  + `script02_Proc.sql`. **Applied to the live Winhost database** — this note said "not yet applied"
  well after it shipped; caught 2026-09-14 by cross-referencing `AGENTS.md` (which states
  unconditionally that `MySqlNewsHelper.cs` calls these procs and "nothing in that helper hits the
  `news` table directly any more") and `docapi`'s `MySqlNewsQueryRepository` source comments, which
  describe `sp_news_list_for_grid`/`sp_news_count` as having scanned every published row on this host
  "since 2026-08-31." (Not independently re-verified against Winhost MySQL directly — this
  workstation cannot reach that host — but two independent docs agree, and neither hedges.) **New `dbo.sp_lake_description_update(@lake_id, @patch)` — JSON merge-patch of the
  `Editor/LakeEditor.aspx` "General" tab's editable fields.** (`script02_Proc.sql`.) Backs the new
  docapi `PATCH /api/v1/river/description/{guid}`. `@patch` is a JSON object; only keys actually
  present are touched (`JSON_PATH_EXISTS` per column) — a caller can change one field without
  re-sending the whole document, and an explicit JSON `null` clears a field. Covers `altName`,
  `nativeName`, `french`, `link`, `type` (locType), `length_km`, `width_km`, `shoreline_km`,
  `maxDepth_m`, `volume_km3`, `surface_km2`, `discharge_m3s`, `basin_km2`, `watershield_km2`,
  `drainage`, `cgndb`, `roadAccess`, `fishingProhibited`, `isolated`, `noFish`, `reviewed`,
  `description` — the same fields `dbo.fn_lake_description_json` exports as editable.
  **Deliberately protects the identity/linkage fields the admin page shows read-only in this exact
  spot**: `lakeName`, `source`/`sourceId`, `mouth`/`mouthId` (plus the `lake_id` itself, which is the
  proc's own address parameter, not a body field) — present in `@patch` but reported back as
  `protectedFields`, never written. `isFish` (a derived cache — see the "Cached flags" section above)
  and `mli` (a `WaterStation` linkage, a different kind of edit) are simply not recognized keys.
  `noFish` honors the same rule `LakeEditor.aspx` enforces client-side: blocked (reported `ignored`)
  while the lake has any assigned species. Returns
  `{lakeId, updated:[{field}], ignored:[{field,reason}], protectedFields:[{field,reason}]}`; unknown
  `@lake_id` ⇒ `NULL` results; malformed JSON is caught and reported, not a raw SQL error. New object
  — no signature change to anything existing. `unit_test@LakeDescriptionUpdate.sql` (8 tests: normal
  patch, partial-patch omission, explicit-null clear, protected-fields rejection, noFish blocked with
  species / applied without, unknown lake, malformed JSON) passes via `autorun.bat` (full suite 513
  PASS / 2 pre-existing FAIL in `unit_test@FishCodeLatinJson.sql`, unrelated).

- 2026-08-25: **New `dbo.sp_lake_fish_upsert_batch(@lake_id, @fish)` — batch upsert of assigned
  species.** (`script02_Proc.sql`.) The write counterpart of `dbo.fn_lake_fishing_json`, backing the
  new docapi `PATCH /api/v1/river/fish/{guid}` (`JdbcRiverFishCommandRepository`). `@fish` is a JSON
  array (`[{"fishId","link","trustLevel","year","status"}, …]`) mirroring the fields the "Add" form on
  `Editor/EditLakeFish.aspx` writes (`AddFishToLake`: `link`, `probability`/`probability_source_type`
  from `trustLevel` 0-4, `last_catch` year-only, `status` conservation bitmask). Loops the batch with a
  local cursor (small per-lake batches, clarity over set-based JSON tricks) and, per fish, picks one of
  five actions: **`inserted`** (not yet assigned to this lake), **`updated`** (assigned but its `link`
  is empty/NULL — the only case an existing row is touched), **`skipped`** (assigned **with** a
  non-empty `link` — deliberately left alone so this batch endpoint can never silently clobber
  already-sourced data), **`unknown_fish`** (well-formed guid, not in `dbo.fish`), **`invalid_fish_id`**
  (missing/not a guid at all). Returns one result per input item, in order,
  `[{"fishId","fishName","action"}, …]`; unknown `@lake_id` ⇒ `NULL` (same not-found contract as
  `fn_lake_fishing_json`/`fn_lake_view_json`). Plain single-row `INSERT`s (not `BULK INSERT`), so
  `TR_insLakes_Fish` fires normally and `lake.isFish` stays correct without any extra handling. New
  object — no signature change to anything existing. `unit_test@LakeFishUpsertBatch.sql` (8 tests:
  insert, fill-empty-link, skip-sourced-fish, unknown fish, invalid fish id, unknown lake, mixed batch
  order, isFish trigger) passes via `autorun.bat` (full suite 505 PASS / 2 pre-existing FAIL, both in
  `unit_test@FishCodeLatinJson.sql`, unrelated). **Applied to prod** — this note said "not yet
  applied" long after it shipped; caught 2026-09-14 by checking `sys.objects` directly:
  `sp_lake_fish_upsert_batch` exists, created 2026-08-25 (the same date docapi's PATCH endpoint
  backed by it was deployed and verified live through cproxy — see that repo's changelog).

- 2026-08-24: **New `dbo.fn_river_unfished_json(@country, @state, @river)` — next un-processed water
  body as JSON.** (`script02_Funct.sql`.) A scalar function returning the next water body of a type in a
  state with no fish assigned (`isFish = 0`) and not flagged No Fish (`noFish = 0`):
  `TOP 1 … FROM dbo.vw_lake WHERE @state IN (source_state, mouth_state) AND locType = @river … ORDER BY
  lake_name`, plus `throwing` = `STRING_AGG(CGNDB, ',')` of the `dbo.Tributaries side = 2` ("Throw")
  rows joined to `dbo.Lake`, all wrapped with `FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES`.
  `@country` is echoed only (the query filters by state). **Duplicates the frontend
  `Resources/wbUnFish.aspx` query for the docapi `RiverController` / `JdbcRiverQueryRepository`**
  (`GET /api/v1/river/unfished`). New object — no signature change to anything existing, no deploy-order
  dependency. `unit_test@RiverUnfished.sql` (4 tests: found + throwing, found + empty throwing,
  isFish=1 skipped, noFish=1 skipped) passes via `autorun.bat` (full suite 497 PASS / 5 pre-existing
  FAIL, none river). **Applied to prod 2026-08-24** via `sqlcmd` (verified `CA/NL/2` → "Adies River").
- 2026-08-24: **New `dbo.fn_map_fish_list_nearest_station` — sport species (length > 10 cm) at the
  single closest `WaterStation`.** (`script02_Funct.sql`.) Registered (non-trial)
  `Forecast/Planning.aspx` visitors see up to 10 extra locally-caught species appended after their
  region's top-15 (`AppendNearestStationSpecies` in `Planning.aspx.cs`), deduplicated against what
  the top-15 already offered. "Closest" is the nearest station by squared lat/lon distance — a
  planar approximation, adequate at map scale — found via a `TOP 1 … ORDER BY` scalar subquery; no
  true single-nearest-station lookup for fish species existed in this schema before. Filters:
  sport-fish bit (`fish_Type & 1`), `fish_zoo.fish_max_length > 10`, and the subquery's own
  `w2.country = @country` scoping (a geographically closer station in the other country is never
  selected — see TEST 4). New `unit_test@MapFishListNearestStation.sql`, 4 tests, all pass via
  `autorun.bat`: nearer-of-two-stations wins, size filter boundary (exactly 10 cm is excluded —
  the predicate is strictly `> 10`), sport-fish filter, and country scoping under a
  closer-but-wrong-country station. Full suite **493 PASS / 2 FAIL**, same 2 pre-existing failures
  in `unit_test@FishCodeLatinJson.sql`, unrelated. Signature-only addition — no existing object
  changed, so no deploy-order dependency on anything else. **Applied directly to production**
  before this changelog entry/commit; this syncs the source.

- 2026-08-24: **New `dbo.fish_region_top` — hand-curated freshwater top-15 per US state / Canadian
  province, backing `Forecast/Planning.aspx`'s "Select desire fish" combobox.** (`script01_createTable.sql`,
  `script02_Funct.sql`, `script09_fish_data.sql`.) New `dbo.fish_region_top` (945 rows: 63 regions —
  50 US states, 13 CA provinces/territories — x 15 ranks), keyed on `(country, state, top_rank)`,
  FK `fish_id` → `dbo.fish` **`ON DELETE SET NULL`** (not CASCADE — retiring a catalogue species
  must not renumber a region's list; the row survives with its name and just stops resolving).
  Read path: `dbo.fn_map_fish_list_bystate(@country, @state)` / `_trial(@country, @state)`, both a
  **plain filtered read of the table** — no proximity/lat-lon join, both filtered to the freshwater
  bit of `dbo.fish.water_type`. (An earlier design joined the region list onto
  `dbo.fn_map_fish_list_bylatlon` so every offered species was guaranteed a nearby forecastable
  station; dropped once "every region must show its 15" became the actual requirement — the
  intersection cut most regions down to 2–6 species wherever station coverage was thin.)
  **The seed is hand-curated, not sourced from `Top15_Fish_Canada_USA.xlsx`.** The workbook mixed
  salt/freshwater species for every coastal or island region and named several entries as a group
  rather than a species ("Cisco", "Grouper", "Sculpin", "Bullhead", "Snapper", "Rockfish",
  "Sunfish" — each covering multiple catalogue rows, so none of them could resolve to one), which
  left many regions short once filtered to freshwater-only — Hawaii had **zero** resolvable
  freshwater species, Florida 4, Rhode Island 6. Every region's 15 were picked by hand from real
  regional freshwater angling knowledge; every one of the ~67 distinct species names used was
  **pre-validated against a live copy of `dbo.fish`** (exact name match + freshwater bit set)
  *before* being written into the seed, so it resolves **945/945** with **zero** within-region
  duplicates — the workbook-sourced predecessor had several (e.g. "Rainbow Trout" and "Steelhead"
  both resolving to `Trout, Rainbow` in the same region, producing two identical combobox entries).
  `common_name` is set equal to `fish_name` for every row — the workbook's separate
  common-name/catalogue-name split is gone along with the workbook as a source.
  New `UNIT_TESTS/unit_test@MapFishListByState.sql` (5 tests: ranked-order return, a non-freshwater
  fixture row excluded even though resolved and ranked, an unresolved `fish_id NULL` row never
  offered, `(country, state)` scoping — the same two-letter code under both countries stays
  separate and an unknown region returns zero rows rather than erroring, and the trial variant
  matching the registered one row-for-row under the current freshwater-only design). All 5 pass via
  `autorun.bat`; full suite **489 PASS / 2 FAIL**, both pre-existing failures in
  `unit_test@FishCodeLatinJson.sql`, unrelated to this change.
  **Gotcha that cost a rebuild:** the table's `FOREIGN KEY … REFERENCES dbo.fish` cannot sit next to
  the table's own `CREATE TABLE` (same forward-reference problem `FK_fish_code_fish` already
  documents nearby) — `dbo.fish_region_top` is created late in `script01_createTable.sql`, so its
  FK has to be added even later, **after** `dbo.fish` exists; a first attempt placed it right next
  to `FK_fish_code_fish` (declared early, right after `PK_fish`) and broke every fresh build with
  *"Cannot find the object 'dbo.fish_region_top'"*, since the table didn't exist yet at that point
  in the concatenated script. Fixed by moving the `ALTER TABLE … ADD CONSTRAINT` to immediately
  after the table's own indexes, further down the file.
  **Frontend (fishfind-frontend):** `Forecast/Planning.aspx.cs` `LoadInitialFishes` calls
  `FillFishListByState` first, falling back to the old proximity-based `FillFishList` only when the
  visitor's state is unknown or the region has no rows — see that repo's `AGENTS.md`.
  **Already applied directly to production** via a self-gating transaction (smoke test required
  exactly 945 rows / 63 regions / 945 resolved / 0 regions off 15 / 0 non-freshwater rows, rolling
  back otherwise) **before** these `scriptNN_*.sql` sources were updated to match — this changelog
  entry and commit bring the repo back in sync with what prod is actually running. A fresh build
  from `ffi2.sql` now reproduces the same 945-row dataset.

- 2026-08-20: **An empty water reading no longer makes the cache look fresh, and the forecast map now
  requires water AND weather AND fish.** (`script01_createTable.sql`, `script02_Funct.sql`.)
  Reported as "MLI 11446980 has no weather" — it has weather; what it has is **no water readings**.
  All 16 of its `dbo.WaterData` rows in 30 days are entirely NULL, and no row for it has **ever** held
  a measurement. Roughly **127 of 8,546** reporting US stations are in that state.
  **Fix 1 — `dbo.TR_insWaterData`.** The cache merge is `ISNULL(src.x, trg.x)`, which is right for a
  PARTIAL reading (USGS publishes different parameters at different times, so a reading carrying
  discharge but not temperature should keep the recent temperature). But an **entirely empty** reading
  is not a partial reading, it is *no* reading — and it still advanced `CurrentWaterState.stamp`. The
  row then claimed to be current while carrying a value of unknown age: 11446980 shows
  `temperature = 9.0` sourced from nothing. It also disabled every age-out keyed on `stamp` —
  `spTotalUpdateProbability` clears readings older than 7 days, a predicate that could **never** fire
  for exactly the stations needing it. The CTE now feeds the MERGE only from readings that carry at
  least one measurement; `-999` is the source's "no reading" marker for discharge and does not count.
  `MAX(id)` is taken **over the rows with data**, so a batch whose newest row is empty falls back to
  the newest row that has readings rather than losing the station.
  **Fix 2 — `dbo.fn_map_location` + `dbo.fn_map_location_trial`.** These are the FORECAST map's
  station points (`Forecast/Planning.aspx.cs` → `FishTracker.Forecast.MapFrame.LoadMapLocation`) —
  **not `vMapView`, which is the Editor's map** (`Editor/ViewMap.aspx.cs`) and was nearly changed by
  mistake. The rule is now water AND weather AND fish. *Fish* was already enforced and is per species
  via `fish_location`. *Water* was `EXISTS (SELECT 1 FROM dbo.WaterData WHERE mli = …)` — merely "a row
  ever arrived", which the empty-row gauges satisfy — and is now a reading within 15 days that actually
  carries a value. *Weather* was not a condition at all, so a station with no forecast still got a pin;
  it now needs a `weather_Forecast` row for today or later. Both variants changed together so a trial
  user does not see a different set of pins from a paying one.
  New `unit_test@MapLocation.sql` (4 tests) and `unit_test@WaterDataTrigger.sql` TEST 4–5. **Confirmed
  FAILING first**: map TEST 2 → `a station with no forecast must not be plotted, got 1 rows`, TEST 3 →
  `water rows carrying no measurement must not count as water, got 1 rows`; trigger TEST 4 →
  `stamp=2026-08-20` when the last real reading was 10 days earlier. Then **484 PASS**. TEST 5 (partial
  reading still merges, preserves and moves `stamp`) and map TEST 1/4 are the no-regression baselines.
  Two failures remain in `unit_test@FishCodeLatinJson.sql` — **pre-existing, verified failing on a
  clean tree**, unrelated. **Not applied to prod.**
  **Measured impact before deciding:** across the station table the all-three rule is 11,507 → 3,557
  (CA 2,217 → 1,471, US 9,290 → 2,086). The dominant term is fish — **7,710** stations have no species
  assigned — and **371 of those have an orphan `lakeId`** pointing at a lake row that does not exist
  (8 CA, 363 US). Those are broken linkage rather than genuinely fishless water and will now disappear
  from the map; worth its own cleanup, it does not change the rule. Also outstanding: **29
  `CurrentWaterState` rows carry no measurement at all** (6 still looking fresh), which this fix stops
  growing but does not clear, and prod's `spTotalUpdateProbability` is still missing the 7-day age-out
  the scripts carry.
- 2026-08-13: **`dbo.sp_ows_meteo_canonical` — ONE shredder for every weather provider, replacing
  per-provider T-SQL parsing.** (`script02_Proc.sql`, `script01_createTable.sql`.) The weather workers
  now convert each provider's document to a **canonical envelope** before storing it in
  `dbo.ows_meteo.ows`, so the database no longer has to know which provider produced a payload.
  **Why this replaces the old approach:** each provider previously needed its own T-SQL parser
  (`sp_ows_meteo` for The Weather Company's `$.daypart[]`, `sp_ows_meteo_open` for Open-Meteo and — from
  2026-08-12 — Visual Crossing, and *nothing* for four others), unit conversion lived in SQL, and a
  payload no parser understood produced **no rows and no error**. It cannot error: the shredder runs
  inside `TR_ows_meteo`, where raising would abort the worker's `UPDATE` and discard the payload it just
  fetched. Conversion and provider quirks now live in C#/Java where they are unit-testable **and can
  throw**. Envelope `fishfind.weather.forecast/v1`: `schema`, `provider`, `providerType`, `mli`,
  `fetchedUtc`, `days[]` (one object per forecast day, already metric and already reduced), and
  **`raw`** — the provider's original document, embedded so a stored payload can still be inspected and
  replayed, which is exactly what made the Visual Crossing diagnosis possible. Embedding it avoids an
  `ALTER TABLE` on a replicated table. `days[]` members map **1:1** onto `weather_Forecast`, so the
  procedure is `OPENJSON … WITH … MERGE` and nothing else. An **unknown schema version is a no-op, never
  a guess**, so a worker deployed ahead of the database cannot have its payload half-parsed.
  `TR_ows_meteo` now checks `$.schema` **first** and falls back to the legacy per-provider branches,
  which stay until neither service emits raw — the two services deploy independently and thousands of
  stored rows still hold raw documents. Also in this change: `ows_meteo.type` becomes **provenance per
  provider** rather than a routing key (`1` TWC v3, `2` Open-Meteo, `4` Visual Crossing, `5` weather.gov,
  `6` Environment Canada, `7` Weather Underground observations, `8` Google Weather); the trigger routes
  `2` **and `4`** to `sp_ows_meteo_open`, and types 5–8 are deliberately unrouted because they carry
  observations, not forecasts. New `unit_test@OwsMeteoCanonical.sql` (3 tests: envelope shredded with
  every column mapped; legacy raw payload still shredded during rollout; unknown version writes nothing
  and does not throw) and `unit_test@OwsMeteoOpen.sql` TEST 4–5 for the type routing. **Confirmed
  FAILING first** in both files (canonical TEST 1 → `got 0`; routing TEST 4 → `got rows=0`), then
  **431 PASS / 0 FAIL**. **Fully applied to prod 2026-08-13**, in two steps: first the type-4 routing
  (live trigger confirmed byte-equal to the pre-change script, then a rolled-back type-4 update on
  13068500 produced 7 rows), then `sp_ows_meteo_canonical` **before** the trigger that calls it, in one
  committed transaction guarded by an assertion that prod was still in the expected intermediate state.
  Smoke-tested live on 13068500 in a **rolled-back** transaction, both paths in one go: a canonical
  envelope produced 1 row at `tmHigh` 29.44 °C, and the station's own stored **raw** payload still
  produced 7 — so the rollout window is safe in both directions. 0 leftovers (station back to 7 rows,
  12,025-char payload). **The database is now ready for the workers**; nothing changes until one of them
  starts emitting the envelope.

- 2026-08-12: **Fix: `dbo.sp_ows_meteo_open` silently discarded every Visual Crossing document, so
  collected stations showed no weather.** (`script02_Proc.sql`.) `dbo.TR_ows_meteo` routes
  `ows_meteo.type = 2` here, but **the weather worker stores more than one provider's document under
  that one type**: Open-Meteo (`$.hourly.time` + `$.daily.time`), Visual Crossing (`$.days[]`), and a
  Weather Underground personal-station document (`$.observations[]`). The procedure only understood
  Open-Meteo, so a Visual Crossing document made every CTE return nothing, the `MERGE` had an empty
  source, and **nothing was written with no error at all** — an empty parse is indistinguishable from
  success. Reported via **MLI 13068500** (`BLACKFOOT RIVER NR BLACKFOOT`): supported, `backoffstate 0`,
  16 fish on its water body, water data current, **in `vwWeatherForecastToDay`**, `ows_meteo` holding a
  12 KB payload — and zero `weather_Forecast` rows. Proved by running the live procedure against that
  station's own stored payload in a **rolled-back** prod transaction: 0 rows before, 0 after, no error.
  Fixed by adding a Visual Crossing branch (an early-exit **before** the Open-Meteo block, which is
  left byte-identical). **Units are the trap**: Open-Meteo is metric and every consumer
  (`fn_station_weather_today`, `fn_plot_weather`) expects metric, while Visual Crossing serves **US
  units** — so °F → °C, mph → km/h, inches → mm; `pressure` is mb = hPa and is not converted. Also:
  the horizon is clipped to **today..today+6** to match the Open-Meteo branch (the document runs 15
  days and its first day is often *yesterday* in the station's time zone); daily rainfall is **split
  evenly** across `gpfDay`/`gpfNight` because a daily document has no hourly resolution and the sum is
  what consumers use; `tm` is set to `'00:00:00'` rather than NULL **deliberately** — `fnWeatherForecast`
  selects `WHERE tm IS NULL`, so a NULL would make these rows visible to a caller no other forecast row
  reaches; and the provider's `icon` is mapped onto the same weather codes the Open-Meteo branch emits
  so the `om_*.png` namespace stays single (all 5 icon values occurring on prod are covered —
  `partly-cloudy-day`, `clear-day`, `rain`, `cloudy`, `wind` — with an explicit `om_na.png` fallback).
  **The Weather Underground shape is still a deliberate no-op**: it carries *current observations*, not
  a forecast, so nothing in it could honestly become a `weather_Forecast` row. **Raising was rejected**
  — this runs inside `TR_ows_meteo`, so an error would abort the worker's `UPDATE` and throw away the
  payload it just fetched. Those stations need the *worker* fixed (stop stamping every provider
  `type = 2`), which is `efcs-backend`, not this repo.
  New `unit_test@OwsMeteoOpen.sql` — 3 tests driving the **real path** (they `UPDATE dbo.ows_meteo` and
  let the trigger dispatch, so routing is covered): Visual Crossing shredded with the conversions
  pinned down; Open-Meteo unchanged; unrecognised shape writes nothing and does not throw. **Confirmed
  FAILING first** (TEST 1 → `expected 2 forecast rows from the days[] document, got 0`, with 2 and 3
  passing as baselines), then **423 PASS / 0 FAIL** suite-wide (`crcstate` updated). Additionally
  verified against the **real prod payload** for 13068500 in a rolled-back local transaction: 7 rows,
  85 °F → 29.44 °C, 12.8 mph → 20.6 km/h, yesterday correctly dropped. **Applied to prod 2026-08-12**
  (one committed `CREATE OR ALTER`; the live copy was confirmed byte-equal to the pre-change script
  first — note SQL Server stores `CREATE OR ALTER PROCEDURE` as `CREATE   PROCEDURE`, which a naive
  drift check reports as a difference). Smoke-tested live against 13068500's own stored payload in a
  **rolled-back** transaction: 7 rows, correct conversions, 0 leftovers.
  **Census of what is actually stored under `type = 2`** (measured, not sampled — an earlier note here
  said "1,350 Weather Underground" and that was wrong: it came from labelling the whole
  not-Open-Meteo/not-Visual-Crossing bucket after reading ONE payload):
  Open-Meteo **1,029 US + 549 CA**, weather.gov/NWS GeoJSON (`@context,geometry,properties`) **592 US**,
  Visual Crossing **315 US**, Weather Underground observations (`$.observations[]`) **259 US**,
  MSC/Environment-Canada SWOB GeoJSON (`features,links,numberMatched`) **243 CA**, and a
  current-conditions shape (`airPressure,cloudCover,currentConditionsHistory`) **40 US**. The counts
  move between runs because the collector overwrites `ows` on every pass. **Only Open-Meteo and
  Visual Crossing are forecasts**; the rest are observations or a different provider's document, and
  none can honestly become `weather_Forecast` rows — they need the worker to stop stamping every
  provider `type = 2`.
- 2026-08-11: **Retired `dbo.fn_forecast_plot` — the orphan left behind by the entry below.**
  (`script02_Funct.sql`.) The pre-JSON ancestor of `dbo.fn_forecast_plot_json`: it returned the plot's
  series as `(id, line, type)` **rows** for the caller to stitch together. Production-only, never in
  these scripts, and **orphaned** — nothing in the database references it (verified against every
  module's *text*, not just the dependency graph, so dynamic SQL is covered) and nothing in any
  repository does either. Its own header named `FishTracker.Forecast.Plot.GetJsonPlot` as the caller;
  that method still exists in `Forecast/Plot.aspx.cs` but has called `fn_forecast_plot_json` since
  2026-08-04. **Unlike `fn_web_service_plot_json` it was NOT broken** — it resolved and ran — so this
  is removal of dead code, not a fix, and the bar for it was higher: the checks above are what
  justified it. **Its 65-line body was the only copy in existence, so it is preserved verbatim as a
  commented block above the `DROP` rather than destroyed** — uncomment to restore if the row-wise form
  is ever wanted. Added to `unit_test@SchemaReferences.sql` TEST 8. **Applied to prod 2026-08-11**
  (one committed transaction). Verified after: only `fn_forecast_plot_json` remains of that family, it
  still returns a real document, and `WebService/Plot` + `Forecast/Plot.aspx` (with real place/fish
  ids) + `Forecast/Planning.aspx` are all HTTP 200, no new `LogException` rows. **420 PASS / 0 FAIL.**
- 2026-08-11: **Retired `dbo.fn_web_service_plot_json` + `dbo.fn_web_service_plot_json2` — the last
  broken reference on prod.** (`script02_Funct.sql`.) Both were 2015 objects living **only on
  production**; neither was ever in these scripts, so a fresh build never had them and only prod was
  affected. `fn_web_service_plot_json` concatenated the `line` column of `dbo.fn_web_service_plot`, a
  function that exists in no database — calling it live raised **`Invalid object name
  'dbo.fn_web_service_plot'`**, which is the proof it was dead rather than merely suspicious. That TVF
  was **renamed `dbo.fn_forecast_plot` in 2020** and the wrapper never followed. Repointing it would
  have revived nothing: no caller in the database and none in any repository, and the live JSON
  endpoint (`Forecast/Plot.aspx.cs`, `WebService/Plot/Default.aspx.cs`) calls
  **`dbo.fn_forecast_plot_json`**, which is self-contained and does **not** go through
  `fn_forecast_plot`. `fn_web_service_plot_json2` was scaffolding — it returned a hard-coded
  jQuery-callback test string. Both are now `IF EXISTS … DROP` guards in `script02_Funct.sql` (the
  pattern used for the other retirements) and are added to `unit_test@SchemaReferences.sql` TEST 8.
  **`dbo.fn_forecast_plot` (the 2020 rename) is also prod-only and now has no caller either, but it
  resolves and is not broken, so it was deliberately left alone.**
  **Applied to prod 2026-08-11** (one committed SqlClient transaction, both drops). **Prod's dangling
  -reference list is now a single Microsoft-owned entry** (`sp_upgraddiagrams → dtproperties`, part of
  database-diagram support) — every reference in our own code resolves. Verified after: the functions
  are gone, `fn_forecast_plot_json` still returns a real document, and `WebService/Plot` +
  `Forecast/Planning.aspx` + the homepage are all HTTP 200. **420 PASS / 0 FAIL** locally, unchanged.
- 2026-08-11: **Fix: `dbo.sp_push_us_water_data` re-registered every measurement on every push —
  `dbo.UScode` held 9,694 rows for 279 distinct pairs.** (`script02_Proc.sql`.) The catalogue check was
  `IF NOT EXISTS (SELECT * FROM UScode WHERE name like @name AND unit LIKE @unit)`, and `LIKE` is the
  wrong operator for a lookup in **three** ways. The dominant one: USGS measurement names routinely
  contain brackets — `Total nitrogen [nitrate + nitrite + ammonia + organic-N]` — and under `LIKE`
  that group is a **character class matching ONE character**, so the row could never match itself.
  Measured on prod: `WHERE name LIKE @name` returned **0** rows for a name `=` matched **5,409**
  times, and **8,808 of 9,694** rows carry a name containing `_`, `%` or `[`. Second, `unit LIKE NULL`
  is UNKNOWN, never true, so unitless measurements re-inserted forever (**613** such rows). Third, and
  the opposite failure — `_`/`%` in an *incoming* name match OTHER stored names, so a genuinely new
  measurement is silently **skipped and never registered** (the test proves this direction too: the
  near-miss name came back `1 and 0`). Now an exact match with a NULL-safe unit comparison
  (`unit = @unit OR (unit IS NULL AND @unit IS NULL)`). New `unit_test@PushUsWaterData.sql` — 3 tests,
  each its own transaction, one per failure mode; **confirmed FAILING first** (2 rows / 2 rows /
  `1 and 0`).
  **The predicate alone is only forward-looking**, so the table is now also constrained:
  **`UK_UScode_name_unit UNIQUE (name, unit)`** in `script01_createTable.sql` — SQL Server treats
  NULLs as equal in a UNIQUE constraint, which is exactly the wanted behaviour for the unitless case.
  TEST 4 covers it (duplicate rejected for both a real unit and a NULL unit, a distinct unit still
  accepted), also confirmed FAILING first. **420 PASS / 0 FAIL** suite-wide (was 416).
  **The constraint creates a race the proc did not have**: two collectors pushing the same *new*
  measurement at once, one loses on the insert — and that would abort the whole `BEGIN TRY`, silently
  costing the **readings** below it. The `INSERT` therefore has its **own inner `TRY/CATCH`** that
  swallows the violation (the row exists either way). Not directly unit-testable — it needs
  concurrency — so it is written to be obviously inert on the normal path.
  **Applied to prod 2026-08-11**, one committed SqlClient transaction: redeploy the proc → dedupe →
  add the constraint (that order; constraining first would fail on the existing data). Dedupe was a
  `ROW_NUMBER() OVER (PARTITION BY name, unit)` delete of `rn > 1`, since the heap has no key:
  **9,694 → 279 rows, 9,415 deleted**, distinct pairs unchanged at 279. Full table backed up
  immediately beforehand. The race guard was added right after and the proc redeployed a second time.
  Verified live: constraint present, `name like @name` gone from the live definition, and a
  **rolled-back** push of the same bracketed series three times plus an unitless series twice left
  exactly 1 catalogue row each with the reading stored (0 leftovers); site 200, no new `LogException`.
- 2026-08-11: **Fix: five objects that shipped procedures/functions REFERENCE were missing from the
  schema scripts — a fresh build could not run them.** Same class of gap as `GetDatePeriod` /
  `fn_get_float_as_string` (2026-08-05): SQL Server defers name resolution, so the module *compiles*
  and the build reports no error; it fails only when called. Found by listing
  `sys.sql_expression_dependencies` rows with `referenced_id IS NULL` after a from-scratch build.
  **Restored verbatim from production** (`script01_createTable.sql` / `script02_Funct.sql`):
  `dbo.UScode` (measurement catalogue written by **`sp_push_us_water_data`, called live by
  waterservice `WaterDataRepository`**; created **empty** — the 9,684 rows on prod are content, not
  seed data), `dbo.fn_Parser` (comma splitter — **placed BEFORE `fn_first_item` in the file**, which
  is its only caller), `dbo.UNIX_TIMESTAMP_TO_DATETIME` and `dbo.fn_direction_by_degree`. The last
  two now have **no caller** (see the retirements below) and are kept only so these scripts still
  reproduce production; `unit_test@SchemaReferences.sql` is what justifies them.
  **Three objects were RETIRED instead, because nothing could make them work:**
  (1) `dbo.sp_weather_station` inserted into a table `dbo.Weather_station` that exists in no
  database — not in a fresh build, not on prod — so every call has always ended in its own `CATCH`;
  no caller in any repo. (2) `dbo.sp_weather_forecast16` (the OpenWeatherMap 16-day writer) called
  `dbo.fn_direction_by_win_degree`, which likewise exists nowhere, **and** its `INSERT` omitted three
  **NOT NULL** columns of `weather_Forecast` (`link`, `gpfDay`, `gpfNight`), so it could not have
  inserted a row even with the name fixed — true on prod as well; no caller, and the live path is
  `ows_meteo` / `sp_ows_meteo` → `fn_plot_weather` / `fn_station_weather_today`. An **older copy in
  `scriptA100_fillForecast.sql`** (still writing the long-gone `maxWin`/`degree`/`direction`/
  `weather_temperature` columns) went with it. (3) `dbo.Parking_Spot`, a legacy roadside-access
  listing superseded by `dbo.Spot`, never present in these scripts; its only reader was the
  `DELETE FROM Parking_Spot` inside **`sp_del_river`** (called live from
  `Editor/LakeEditor.aspx.cs:542`), which was removed with it. Each retirement **keeps its
  `IF EXISTS … DROP`** so an existing database sheds the object.
  New `unit_test@SchemaReferences.sql` — 8 tests, each its own transaction. **TEST 1 is the guard for
  the whole class** (no module may reference a missing object; triggers, caller-dependent `EXEC`s and
  the CLR `ToString` excluded, with why) and **TEST 8 guards the retirements** (none of the four names
  may reappear). **Confirmed FAILING first** at every stage — first all 7 original tests failed with
  TEST 1 naming the exact 7 dangling references, then TEST 8 failed naming `Parking_Spot,
  sp_weather_forecast16` before they were removed — then **416 PASS / 0 FAIL** suite-wide via
  `autorun.bat` (was 408; `crcstate` updated by `averify.py` itself).
  **Applied to prod 2026-08-11**, one committed SqlClient transaction, 7 batches in this order:
  redeploy `sp_del_river`, redeploy `sp_MergeLakes`, drop `sp_weather_forecast16`, drop
  `sp_weather_station`, `DROP TABLE dbo.Parking_Spot` (349 rows; `FK_Parking_Spot` went with it).
  **The two procedures had to stop referencing the table before it could go**, hence the ordering.
  **`sp_MergeLakes` was NOT overwritten blind — prod's copy turned out to be NEWER than the script's**
  and carried a line the script had never captured: `update fish_spot SET lake_id = @toLake …`.
  Redeploying the script version as it stood would have silently dropped that. The line was added to
  `script02_Proc.sql` first (and the neighbouring `update spot` un-mangled from `END    update spot`),
  so what shipped is prod's behaviour minus the `Parking_Spot` line only. **Always diff a live module
  against the script before redeploying it** — this repo's copy is not automatically the newer one.
  Row backup of `Parking_Spot` taken immediately before the drop and kept outside the repo (the table
  can be recreated from the retirement note in `script01_createTable.sql`).
  Verified after commit: all four objects absent, both procedures compile and resolve `Spot` +
  `fish_Spot`, prod's dangling-reference list down to two **pre-existing** entries this change did not
  touch (`fn_web_service_plot_json → fn_web_service_plot`, a prod-only function absent from these
  scripts, and the Microsoft `sp_upgraddiagrams → dtproperties`); `sp_del_river` and `sp_MergeLakes`
  smoke-tested live in a **rolled-back** transaction (0 leftovers); Default/News/RscRiverList/Login
  all HTTP 200; no new `dbo.LogException` rows.
- 2026-08-11: **Build scripts: `build.cmd` reported success after a completely failed build.**
  `dbcreator.cmd` ran `sqlcmd` without **`-b`**, so every error was ignored and the exit code was
  always 0 — `build.cmd` printed the date and returned 0 after 500+ errors, and `autorun.bat`'s
  `if errorlevel 1 (echo ERROR: dbcreator.cmd failed)` could never fire. Added `-b` (stop on first
  error, non-zero exit), gave `build.cmd` errorlevel checks on both steps with a message naming the
  usual cause (the scripts build a **fresh** database — they cannot be re-applied over an existing
  `ffi`, per [Idempotency](#idempotency-which-scripts-are-safe-to-re-run)), and it now **keeps
  `ffi2.sql` on failure** so the failing statement can be found. Also fixed two long-standing typos in
  `generate_db_script_ffi2.cmd`: a stray `%` in the output name (`"%ffi2.sql"`, which only worked
  because cmd strips a lone `%`) and a trailing space inside `"script09_fish_data.sql "`.
  Verified both paths (fresh → exit 0 / 0 errors; existing `ffi` → aborts at the first error, exit 1,
  no rows touched) and re-ran the full suite through the shared `dbcreator.cmd`.
- 2026-08-10: **Fix: all 6 tests in `unit_test@LakeState.sql` were INVISIBLE in the run report.**
  (No schema change — test file only.) The file printed success as `PRINT 'PASSED ' + @test_name`, and
  `averify.py` **strips every line containing the literal `PASSED`** when building `cleaned.txt` (that
  filter exists to drop sqlcmd noise). So the `Lake_State` CHECK-constraint coverage ran and passed on
  every single run while contributing **zero** lines to the report — it was the only file in the suite
  contributing 0 PASS lines, and a regression in those constraints would have been silent. This is the
  exact trap documented under [Structure unit tests](#structure-unit-tests); the file predated the rule.
  Converted to `TEST n PASS [Nms]: …`, numbering matched to the existing `TestLS1`–`TestLS6` transaction
  names / `@test_name` values, with the standard
  `DATEDIFF(millisecond, @tStart, SYSUTCDATETIME())` timing (the file had **none**).
  **The FAIL branches were a second instance of the same class of bug**: `RAISERROR ('FAILED: %s …')`
  survives the filter, but carries no test number and doesn't match the documented form — now
  `TEST n FAIL [%dms]: …`. Two latent defects fixed while there: (a) assertions were
  `IF @result1 <> 1 RAISERROR ELSE PRINT`, but `@result1` is NULL whenever the `CATCH` fired, so the
  comparison was NULL and **neither branch ran** — a genuinely broken test printed nothing rather than
  failing; now `IF <success> PRINT ELSE RAISERROR` with `@result1 int = -1` / `@threw int = 0`
  initialised at declaration. (b) `@threw` had to stop being `bit`: **`bit` is not a legal `RAISERROR`
  substitution type**, and substitution args must be plain variables or literals — an inline
  `ISNULL(@result1,-1)` fails to compile with `Incorrect syntax near 'ISNULL'`. Suite went
  **402 → 408 PASS / 0 FAIL** via `autorun.bat`, the delta being exactly these 6 and no other output
  change (`crcstate` updated). **No prod DDL — nothing here touches the database.**
- 2026-08-10: **Fix: the build read the UTF-8 schema scripts in the ANSI code page, corrupting every
  non-ASCII literal.** (`mssql/dbcreator.cmd`, `mssql/UNIT_TESTS/scriptrunlocal.bat`.) All
  `scriptNN_*.sql` sources are **UTF-8 without a BOM**, but both files invoked `SQLCMD` with no `-f`,
  so it fell back to the ANSI code page: `é` (`0xC3 0xA9`) arrived as `Ã©`, em dashes as `â€"`, and so
  on. **6 object definitions** were affected in every build — most visibly the French water-body words
  in `dbo.ProduceWBVariant`. Nothing errored (the text is merely wrong in the database), so this was
  true of **every unit-test run** and would have been true of any prod rebuilt from the scripts. Fixed
  by adding **`-f 65001`** to both `sqlcmd` invocations; that also makes the harness's output UTF-8,
  which is what `averify.py` already assumes when it reads `result.txt`. Every source file was checked
  as valid UTF-8 with no BOM first, so nothing flips from working to broken by being read correctly.
  **Scope of the damage, precisely:** the corrupted French words sit in `ProduceWBVariant`'s final
  "strip stray water-body-type words" `DELETE`, which is a **redundant safety net** — `GetWaterType` →
  `GetValidPart` already resolve those words against `dbo.water_body.fr`, whose seed data is
  *unaffected* because `script08_Data.sql` spells every accent as `nchar(233)`/`nchar(201)`/`nchar(251)`
  rather than typing the character. **That escaping is this same bug, worked around by hand long ago**;
  with `-f 65001` it is no longer necessary (leave it, it is harmless and code-page proof). No
  behavioural difference could be reproduced through `ProduceWBVariant` — the observable damage is the
  definition text itself. New `unit_test@ScriptEncoding.sql` — 3 tests (no object definition carries
  the UTF-8-read-as-ANSI signature, checked across `sys.sql_modules`; the French literals in
  `ProduceWBVariant` decode correctly; and as a control the `nchar()`-escaped seed data still resolves
  to its `locType`). **Every literal in that test file is ASCII with accents built via `NCHAR()`** so
  the assertions mean the same thing whichever code page the file is itself read in — written any
  other way a corrupted expectation would silently match a corrupted definition and pass. Confirmed
  **FAILING first** (TEST 1 reported 6 corrupted definitions naming `fn_clean_river_name`, TEST 2 found
  the mojibake, TEST 3 passed as the control), then **426 PASS / 0 FAIL** suite-wide via `autorun.bat`
  (`crcstate` updated). **Nothing was applied to prod** — prod's definitions are correct (it was never
  built through this path); this only fixes what a rebuild would produce.
- 2026-08-10: **Fix: `dbo.vwWeatherForecastToDay` permanently stranded any station whose weather
  collection had lapsed — and the schema script had drifted from prod.** (`script01_createView.sql`.)
  The weather worker's work list required `dbo.ows_meteo.stamp` to fall inside a 15-day window,
  commented "only if water data exists". **`ows_meteo.stamp` is not a water-data fact**: the row is
  seeded by `trg_WaterStation_AI_ows_meteo` and thereafter `stamp` is written *only by the weather
  worker itself* (`WeatherDataRepository`: `UPDATE dbo.ows_meteo SET …, stamp = GETDATE()`). So the
  predicate meant "we collected weather here recently" — self-referential, and inverted for a work
  list: once a station fell out of the window **nothing could ever move its stamp again**, so it was
  excluded forever while its water data kept flowing. Measured on prod: **46 CA + 12 US** fish-bearing
  stations frozen out, 57 of them stamped `2021-03-01` (one at `1975-01-01`) with `ows IS NULL`, and
  **43 of the CA ones carrying perfectly current water data**. Fixed by dropping the predicate so
  **fish presence alone decides**; the now-unused `LEFT JOIN dbo.ows_meteo` went with it (`mli` is
  uniquely indexed there, so the join never affected cardinality). Deliberately **not** re-expressed
  as `EXISTS (dbo.WaterData)` — that reading of the old comment would DROP 81 CA + 157 US stations
  that are collected today but hold no `WaterData` rows. `unit_test@WeatherForecastToDay.sql` — 4
  tests, each its own transaction (stale `ows_meteo` no longer excludes; actively collected station
  still listed; fish but no water data → still listed; water data but no fish → excluded). Confirmed
  **FAILING first** (TEST 1 → 0 rows), then **402 PASS / 0 FAIL** suite-wide via `autorun.bat`
  (`crcstate` updated). **Prod already had this fix applied live; the schema script did not** — so a
  fresh build still carried the bug and would have reintroduced it on the next deploy. The script now
  matches `OBJECT_DEFINITION` on prod **verbatim** (verified line-by-line), and this entry is the
  missing record of that change. **No prod DDL was run for this entry.**
  **Caveat for the collectors — recovering the stations pushed CA past its per-pass cap.**
  `WeatherService.Data.WeatherStationRepository` caps one pass at `DefaultStationLimit = 1400` (CA)
  and `UsWeatherGovStationLimit = 900` (US). The fix took CA eligible from **1464 → 1510** (US
  2212 → 2224), so **1510 > 1400** and a single cycle can no longer cover every CA station. This is
  not a stall: the view's `ORDER BY NEWID()` rotates the selection, so the recovered stations fill in
  over a couple of cycles instead of instantly. Raise `DefaultStationLimit` if same-cycle coverage is
  required.
- 2026-08-10: **Fix: `dbo.TR_insWaterData` broke ingestion for every BRAND-NEW water station.**
  (`script01_createTable.sql`.) The trigger MERGEs each new `dbo.WaterData` reading into
  `dbo.CurrentWaterState` (the "latest reading per station" cache). `CurrentWaterState.sid` is
  `bigint NOT NULL`, and the `WHEN MATCHED` branch set it — but the `WHEN NOT MATCHED` insert column
  list **omitted `sid`**, so the very first reading for a station that had no cache row yet died with
  `Cannot insert the value NULL into column 'sid' … column does not allow nulls`. Invisible in normal
  operation precisely because every long-standing station already has a `CurrentWaterState` row and
  therefore takes the MATCHED path; it only bites when a station is onboarded, which is exactly when
  a silent ingestion failure is hardest to notice. The `cte` already selected `w.sid` from
  `dbo.WaterStation`, so the fix is to carry it into the insert. New
  `unit_test@WaterDataTrigger.sql` — 3 tests, each its own transaction (new station gets a state row
  carrying `WaterStation.sid`; the inserted row maps the measurements the MATCHED branch does, ph
  stored `/10` and the source's `-999` "no reading" discharge nulled; existing state row still
  updated in place with sid re-stamped, the no-regression baseline). **Confirmed FAILING first** —
  TEST 1 and 2 raised the exact NULL-`sid` error while TEST 3 passed — then all green: **398 PASS /
  0 FAIL** suite-wide via `autorun.bat` (`crcstate` updated). Side effect: the workaround seeds in
  `unit_test@WeatherForecastToDay.sql` (which pre-inserted a `CurrentWaterState` row purely to reach
  the MATCHED path) are no longer needed and were removed. **Applied to prod 2026-08-10** (one
  committed SqlClient txn, DDL extracted verbatim from `script01_createTable.sql` and GO-split into
  2 batches: conditional `DROP TRIGGER` + `CREATE TRIGGER`). The live definition was byte-identical
  to the pre-fix source beforehand, so no prod drift was overwritten. Exposure at the time: **all
  11,720 stations already had a `CurrentWaterState` row**, i.e. nothing was broken yet and the
  MATCHED-only path meant the change could not disturb existing data — the defect was purely latent,
  waiting for the next onboarded station. Smoke-tested live in **rolled-back** transactions (nothing
  persisted, verified 0 leftovers): a brand-new station with no cache row got its first reading
  (1 row, `sid` = the station's, ph 71 → 7.1, temp 17), and a real station (`01010000`) still updated
  in place with its `sid` preserved. **Prod schema drift found while doing this** (fresh builds
  differ, so scripted inserts against prod need care): `CurrentWaterState.sid` is `int` not `bigint`;
  `WaterStation.sid` is an **IDENTITY** column; `WaterStation.id` has **no `NEWSEQUENTIALID()`
  default**. None of these affect the fix — `WaterStation.sid` is `int`, so `src.sid` fits either way.
- 2026-08-05: **`dbo.fn_forecast_plot_json` gained a `lakename` member — plus two long-missing
  functions restored to the schema scripts.** (`script02_Funct.sql`.) The plot document already
  carried `lakeid` but not the water body's name, so `Forecast/Plot.aspx` could only name the
  *station*. `lakename` is `lake.lake_name` for the station's `lakeid`, `"` replaced by `''` exactly
  as `place` already does, and `COALESCE`d to `''` — **an empty name is the contract for "no lake
  row"**, which is real: prod has **514 of 11,720** stations whose `lakeId` matches no `lake` row
  (the live database carries **no foreign keys at all on `dbo.WaterStation`**, unlike a fresh build,
  which has `FK_WaterStation_Lake`). The caller keys the link off a non-empty name, so a name always
  implies a resolvable `LakeId`.
  **`dbo.GetDatePeriod` and `dbo.fn_get_float_as_string` were missing from the schema scripts
  entirely** while existing on prod — both are called by `fn_forecast_plot_json`, so it failed at
  runtime in any freshly built database and had **never been coverable by a unit test**. Their prod
  definitions were copied in verbatim (so they were *not* re-applied to prod — no drift introduced).
  Watch the recursive CTE in `GetDatePeriod`: default `MAXRECURSION` caps it at 100 days.
  New `unit_test@ForecastPlotJson.sql` — 3 tests, each its own transaction (name returned next to
  `lakeid` and `place`; **orphan `lakeid` → empty name in a still-valid document**, which disables
  `FK_WaterStation_Lake` inside the transaction to reproduce production; a `"` in the lake name
  escaped so the concatenated document still parses). Confirmed failing first against the live
  pre-change function (`JSON_VALUE(…,'$.lakename')` → NULL), then **386 PASS / 0 FAIL** suite-wide
  via `autorun.bat` (`crcstate` updated). **Applied to prod 2026-08-05** (SqlClient txn, DDL from
  `script02_Funct.sql` GO-split into 2 batches; smoke-tested live and end-to-end through
  `Forecast/Plot.aspx` inside the `Planning.aspx` iframe). Frontend side in `fishfind-frontend`
  `aspnet/Forecast/AGENTS.md`.
- 2026-08-04: **Fix: `dbo.IsIpBanned` banned an IP FOREVER — bans now expire (date-scoped).**
  (`script02_Funct.sql`.) The function matched **any** `baned = 1` row for the IP with no date
  predicate, so one bad day blocked an address permanently. Live impact: **10,503 addresses** were
  holding ban rows, some from tripping the *daily* 100-page quota months earlier, and the developer
  **loopback address was permanently locked out of the local site** (the dev site runs against the
  prod DB, so it banned itself; symptom is an opaque 404 from `Global.asax.cs`, easily mistaken for
  a broken web server). A second amplifier: the site's own malformed self-links (e.g.
  `/http:/localhost:32543/Resources/wfFishViewer.aspx`, `/Resources/&quot;/Resources/…`) generate
  missing-`.aspx` hits, and 3 of those trip `MissingPageBanThreshold` — so the site could
  permanently ban real visitors via its own broken markup. Now only rows whose `activityDate` falls
  inside a retention window count; a persistent abuser keeps earning fresh daily rows and stays
  blocked continuously, while an IP that stops is released automatically. Window is tunable without
  a redeploy via **`global_configuration('ip_ban_window_days')`** (seeded `30` in `script08_Data.sql`,
  guarded by `IF NOT EXISTS` so it never overwrites an operator-tuned value; missing/unparsable → 30,
  `0` → today's bans only). UTC throughout, matching `DF_SessionHandler_startSess` and
  `spRegisterPageHit`; `activityDate` is PERSISTED and already INCLUDEd in
  `IX_SessionHandler_Baned_Ip4`, so the extra predicate stays a single index seek — **no index
  change**. `unit_test@SessionHandler.sql` TEST 22–25 (stale ban released; in-window ban still
  blocks; window boundary — oldest in-window day blocks, one day older does not; window read from
  `global_configuration`). **Confirmed FAILING first** (22/24/25 failed, 23 passed as the
  no-regression baseline), then all green: **383 PASS / 0 FAIL** suite-wide via `autorun.bat`
  (`crcstate` updated). **Applied to prod 2026-08-04** (SqlClient txn, DDL taken from
  `script02_Funct.sql` GO-split into 2 batches, + the config seed): **3,693 IPs released by expiry,
  665 still blocked** inside the window; spot-checked a stale row (last ban 2026-07-04 → now
  `IsIpBanned = 0`) and a recent one (still `1`); live site smoke-tested 200 on Default/News/Login/
  RscRiverList — the function is on the per-request path, so a bad deploy here breaks every page.
  **Frontend counterpart** (separate repo, `Global.asax.cs`): loopback/private IPs are now exempt
  from the whole rate-limit/ban stack, so local development can no longer ban itself.
- 2026-08-02: **`dbo.fn_news_search(@q)` — search published news across text + mentioned fish names**
  (`script02_Funct.sql`; inline TVF, idempotent `IF EXISTS(...xtype='IF') DROP…GO CREATE`). Returns up
  to **100** published articles, newest first, matching `@q` over one concatenation of the headline,
  source, the 3 paragraphs (`news_paragraph0/1/2`), the 3 photo alts, and the common/latin/alt names of
  the up-to-3 fishes the article mentions (news `LEFT JOIN fish ×3`) — so "walleye" finds an article
  tagged with walleye even when the headline doesn't say it. Columns: `news_id`, `a1/fish1/l1 …
  a3/fish3/l3`, `news_title`, `news_source`, `news_paragraph0/1/2`, `news_photo_alt0/1/2`, `stamp`
  (yyyy-mm-dd), `country`. **Published-only** (never leak a draft, same rule as `fn_news_doc`);
  `@q` matched as `LIKE N'%'+@q+N'%' ESCAPE '\'` — the **caller escapes** `% _ [`; NULL/empty `@q` →
  latest 100. Called by docapi (`JdbcNewsQueryRepository.search`, `GET /api/v1/news/search?q=`).
  `unit_test@NewsSearch.sql` — 4 tests (match by headline; **match by a mentioned fish name**;
  unpublished draft hidden; NULL term → latest published, ≤100). All pass via `autorun.bat`
  (`crcstate` updated). **Applied to prod 2026-08-02** (SqlClient txn; smoke-tested live —
  `fn_news_search(NULL)`→100, `fn_news_search('fish')`→100, and via docapi 1.3.0 `/api/v1/news/search`).
- 2026-08-02: **`dbo.sp_news_doc_add(@json)` / `dbo.sp_news_doc_update(@news_id, @json)` — generic news
  document write path** (`script02_Proc.sql`; idempotent `IF EXISTS(... type='P') DROP … GO CREATE`).
  These complete the news CRUD for **docapi**: the read side (`fn_news_doc`, `fn_news_list`,
  `fn_default_news_ids`/`fn_default_news_json`, `fn_news_json`) and the interchange `sp_news_import`
  already existed; these two are the plain `POST /api/v1/news` (`NewsDocumentRepository.addDocument`)
  and `PUT /api/v1/news/{id}` (`.updateDocument`). Both shred the **`fn_news_doc` document shape** with
  `OPENJSON` (title, author, author/source links, video link, credit, photo_alt, paragraph0..2, country,
  date, lake_id, a base64 lead photo, and `fishes:[{id}]` — up to 3), so a client can GET → edit → POST/PUT.
  `add` inserts **published** (`news_publish = 1`, absent date → now) and returns the new `news_id`;
  `news_title` is UNIQUE so a dup title raises. `update` is PUT-replace, but **preserves** the publish
  date and the (potentially large) lead photo when the body omits them — every other field is written
  as NULL if absent. Base64 photo decode via `xs:base64Binary`, ids via `TRY_CONVERT` (bad text → null),
  mirroring `sp_news_import`. `unit_test@NewsDoc.sql` extended with TEST 5–8 (add round-trips via
  `fn_news_doc`; base64 photo + 2 fishes stored; titleless doc rejected; update replaces fields and keeps
  the photo). Full suite green via `autorun.bat` (`crcstate` updated). **Applied to prod 2026-08-02**
  (SqlClient txn, alongside `fn_news_search`; `sp_news_import` / `fn_news_doc` were already live).
- 2026-08-01: **`dbo.fn_station_weather_today(@sid)` — today's weather at ONE monitoring station**
  (`script02_Funct.sql`; inline TVF, idempotent `IF EXISTS(...xtype='IF') DROP…GO CREATE`). Returns at
  most one row — `dt`, `conditions`/`conditions_long`/`icon`, `air_temp`, `temp_high`/`temp_low`,
  `humidity`, `wind_speed`/`wind_direction`/`wind_degree`, `precip_chance` (pop %), `precip_amount`
  (mm) — and **zero rows when that station has no forecast for today**. The zero-row case is the
  contract: `dbo.weather_Forecast` is only collected for stations whose water data is recent (see
  `dbo.vwWeatherForecastToDay`), so **~3.7k of 11.7k stations have weather at all**, and the caller
  must be able to tell "no data" from a real calm reading. **Deliberately NOT built on
  `dbo.fn_plot_weather`**, which pads every missing day with a ZERO-FILLED placeholder row (0°, 0 %,
  `''` text) for the Highcharts series — correct for a chart, but on a page it renders as a real
  reading. Joined on the FK (`weather_Forecast.link = WaterStation.id`) rather than `mli`; both are
  unique per station, but `link` is the declared relationship. The unique index is `(link, dt, tm)`,
  so a day may hold several collection times — `TOP 1 … ORDER BY tm DESC` takes the latest.
  Called by `FishTracker Resources/wfRiverViewWeather.aspx.cs` (`BuildWeatherTable`, from
  `BuildStationCard`) — the weather table under each station card on the Weather tab.
  `unit_test@StationWeatherToday.sql` — 4 tests, each its own transaction (today's row with every
  field mapped; **past/future-only station → 0 rows, asserted alongside `fn_plot_weather` returning
  exactly 1 zero-filled row for the same day, so the reason this function exists is itself under
  test**; per-station isolation + unknown sid; latest `tm` of the day wins). All pass via
  `autorun.bat` (371 PASS / 0 FAIL suite-wide; `crcstate` updated). **Applied to prod 2026-08-01**
  (DDL taken straight from `script02_Funct.sql`, GO-split into 2 batches, one committed SqlClient
  txn; smoke-tested live: **3,690** stations return a row for today, station 07KF015 returns
  `Clear / 16 / 24.6 / 11.2 / 82 % / 10.9 S`, and the reported station 267240 correctly returns 0).
- 2026-07-31: **`dbo.sp_news_import(@json)` — create a news article from an `fn_news_json` interchange
  document** (`script02_Proc.sql`; idempotent `IF EXISTS(... type='P') DROP … GO CREATE`). Shreds the
  exact JSON shape `dbo.fn_news_json` emits (title, author, author/source links, source, video link,
  the 3 paragraphs, country, date, `lakeId`, `fish1/2/3Id`, and 3 base64 photos + author/alt) with
  `OPENJSON`, decodes the base64 photos back to `varbinary` via `xs:base64Binary`, resolves
  `lake_id`/`fish1..3` with `TRY_CONVERT` (bad text → null, never fails the insert), inserts the article
  **published** (`news_publish = 1`; absent date → now), and returns the new `news_id`. `news_title` is
  UNIQUE, so importing an existing title raises the duplicate-key error. Called by docapi
  (`JdbcNewsQueryRepository.importNews`, `POST /api/v1/news/import`); the matching export reuses the
  existing `dbo.fn_news_json`. `unit_test@NewsImport.sql` — 4 tests, each its own transaction (full doc
  mapped/published; base64 photo → original bytes; **fn_news_json export → sp_news_import round-trip**;
  minimal doc + defaults). All pass via `autorun.bat`. **Applied to prod** — this note said "not yet
  applied" for well over a month after it shipped; caught 2026-09-14 by checking `sys.objects`
  directly: both `sp_news_import` and `fn_news_json` exist, created 2026-07-31 and 2026-07-30
  respectively, matching this entry's own dates.
- 2026-07-30: **`dbo.fn_news_json(@news_id)` — export a news article as one self-contained JSON
  object** (`script02_Funct.sql`; scalar, idempotent `IF EXISTS(...xtype='FN') DROP…GO CREATE`).
  Returns, via `FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES`, every field needed to
  re-create the article on `~/Editor/AddNews.aspx`: title, author, author/source links, source, video
  link, the 3 paragraphs, country, date (yyyy-mm-dd, `CONVERT(...,23)`), `lake_id` + `fish1/2/3` GUIDs,
  and the **3 paragraph photos EMBEDDED as base64** — `FOR JSON` auto-encodes the `news_photo0/1/2`
  `varbinary` columns — with each photo's author/alt. NULLs are kept so the shape is stable; returns
  NULL for an unknown id. Same embed-as-base64 technique as `fn_default_latest_catch_json`, so the
  export is self-contained (no `HandlerImage.ashx` round trip). Called by `News.aspx.cs` (admin-only
  "Save JSON" link) and consumed by `AddNews.aspx` "Import from JSON". `unit_test@NewsJson.sql` — 4
  tests, each its own transaction (core fields; lake/fish GUIDs + null shape; base64 photo decodes back
  to the original bytes; unknown id → NULL). **Applied to prod 2026-07-30** (SqlClient txn +
  smoke-tested on the live Tyee article, 465 KB JSON with the base64 photo). Frontend side documented in
  `fishfind-frontend` `aspnet/Editor/AGENTS.md` (2026-07-31 entry).
- 2026-07-30: **`dbo.fn_fish_image_gallery(@fish_id)` — list a fish's images for the editor gallery**
  (`script02_Funct.sql`; inline TVF, idempotent `IF EXISTS(...xtype='IF') DROP…GO CREATE`). Returns
  `(fish_image_id, fish_image_gender, fish_image_juvenile)` for every image of the fish; the caller
  orders by `fish_image_id DESC`. Created to replace a direct `SELECT … FROM dbo.fish_image` query in
  `FishTracker.Editor.FishGeneral.BuildFishGallery` (`~/Editor/FishGeneral.aspx.cs`) so app code goes
  through a function, not a raw table (per the "no direct table access" rule above).
  `unit_test@FishImageGallery.sql` — 3 tests, each its own transaction (all images with correct
  gender/juvenile flags; fish with no images → empty; only the requested fish's images, no cross-fish
  leak). **Applied to prod 2026-07-30** (SqlClient txn + verified against a real fish, 6 rows).
- 2026-07-30: **`unit_test@FishViewNews.sql` — coverage for the existing `dbo.fn_fish_view_news`**
  (no schema change). 4 tests, each isolated in its own `BEGIN TRAN…ROLLBACK TRAN…GO` block with its
  own fixture (slot-1 news returned with title/source; slots 2 & 3 also matched; unpublished excluded
  and unrelated fish empty; capped at 10 rows, newest by `news_stamp` kept). All pass via `autorun.bat`.
