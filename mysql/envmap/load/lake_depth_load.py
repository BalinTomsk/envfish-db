"""envmap/load/lake_depth_load.py: lake depth contours of the US and Canada -> MySQL script for envmap.lake_depth.

  python -I lake_depth_load.py mndnr|lio|indnr|ctdeep|ecywa|bcfish|noaagl|gblq|njdep|nhdes|twra|ndgnf|ngpc|fllw|cookil|mtfwp|akadfg|abags|midnr|ohdow|padcnr|madfw|champ|dnrec|wvdnr|saltn|utlake|twdb|gadnr|crla|kettlef|glaclog|blcmp|lkpleas|lkstev [--workdir F:\\depth] [--simplify DEG] [--db envmap] [--apply docker:mysql-local]

Sources (public ArcGIS REST layers, read as Esri JSON in the layer's own spatial reference and reprojected to WGS 84
lon/lat here with pyproj, paged; every page is kept in <workdir>\\<source>\\pages so a rerun reads the disk):
  mndnr  Minnesota DNR "Lake Bathymetric Outlines, Contours, and DEM" (about 1,900 lakes), layer 0 "Lake Bathymetric
         Contours", EPSG 26915, 46,314 lines:
         https://enterprise.gisdata.mn.gov/aghost/rest/services/us_mn_state_dnr/water_lake_bathymetry/MapServer/0
         depth / abs_depth are FEET (depth negative below the water, positive for a contour above it: islands, skipped);
         depth_m = abs_depth x 0.3048. dowlknum (the DNR DOW lake number, 8 digits) -> depth_lake_ref, lake_name ->
         depth_lake_name. depth_source_id = sha1(dowlknum | abs_depth | shape)[:20], so a reload updates the row.
         lake_id stays NULL: matching to dbo.lake by DOW number is a separate step.
  lio    Ontario MNRF (Land Information Ontario) "Bathymetry, Line", Open Government Licence, layer 30, NAD83, 251,043
         lines, depth in METRES (negative below the water, 0 = shoreline), no lake id in the layer:
         https://ws.lioservices.lrc.gov.on.ca/arcgis2/rest/services/LIO_OPEN_DATA/LIO_Open01/MapServer/30
         depth_source_id = OGF_ID (the feature's own id, unique); depth_year = SURVEY_DATE year; depth_lake_ref and
         lake_id stay NULL: the contours are matched to a water body by position (Lake_Shape) in a later step.
  indnr  Indiana DNR Fish & Wildlife "Lake Bathymetry Contours" (about 10,000 lines, EPSG 26916), layer 0:
         https://gisdata.in.gov/server/rest/services/Hosted/Lake_Bathymetry_RO/FeatureServer/0
         contour = depth in FEET below the lake level (the shoreline is 0; interval varies by lake; a few lakes, e.g. Crooked
         Lake, store it negative, so the sign is dropped); depth_m = |contour| x 0.3048. depth_lake_ref = nhdid_waterbody (the NHD id of the lake), else finfo_lakeid;
         depth_source_id = globalid; depth_year = survey_date year. lake_id stays NULL (matched later).
  ctdeep Connecticut DEEP "Lake Bathymetry Contours Set", layer 1 "Lake Bathymetry Contours Lines" (7,495 lines, EPSG 2234):
         https://services1.arcgis.com/FjPcSmEFuDYlIdKC/arcgis/rest/services/Lake_Bathymetry_Contours/FeatureServer/1
         DEPTH_FT = depth in FEET (BATHY_ARC 'Contour', and 'Shore' = 0); Island and Marsh lines are not depths and are
         skipped. depth_m = DEPTH_FT x 0.3048. depth_lake_ref = LAKE_NO (DEEP lake number), depth_lake_name = WBNAME;
         depth_year = DATADATE when it is a year (0 = unknown); depth_source_id = sha1(LAKE_NO | WB_NO | depth | shape).
         The polygon layer (depth bands) is the same survey and is not loaded.
  njdep  New Jersey DEP "Lake Bathymetry Contours in New Jersey" (1,492 lines, 80 lakes, EPSG 3424):
         https://services1.arcgis.com/QWdNfRs7lkPq4g4Q/arcgis/rest/services/Lake_Bathymetry_Contours_in_New_Jersey/FeatureServer/1
         VAL2NUM = depth in METRES; depth_lake_name = WATBODNM (else ALTNM; 94 lines have none), no lake number, so
         depth_lake_ref stays NULL; depth_year = year of the first DATESAMP date; depth_source_id = GLOBALID.
  nhdes  New Hampshire DES / Fish and Game "Bathymetry - Lakes (Lines)" (9,285 lines, 558 lakes, EPSG 3437; hosted by UNH GRANIT):
         https://nhgeodata.unh.edu/hosting/rest/services/Hosted/EDP_Bathymetry_Lakes/FeatureServer/0
         depth = FEET (0 = shoreline); descrip BATHYMETRY / SHORELINE (typos included) are kept, CLOSURE and TRIBUTARY lines
         skipped. depth_lake_ref = au_id (the DES assessment unit id), depth_lake_name = lake, no survey year (the layer's
         `updated` is a record date). depth_source_id = sha1(au_id | depth | shape).
  twra   Tennessee Wildlife Resources Agency "Lake Bathymetry Contours" (BathymetryLines, 541 lines, EPSG 4326) covers only
         four small lakes (Laurel Hill, Shellcracker, Woodhaven, New Lake), not the state:
         https://services3.arcgis.com/PWXNAH2YKmZY7lBq/arcgis/rest/services/Lake_Bathymetry_Contours/FeatureServer/0
         Name = '<n>ft' (depth in FEET) or 'Shoreline' (0); Waterbody -> depth_lake_name. No lake number, no year.
         depth_source_id = sha1(Waterbody | depth | shape).
  ndgnf  North Dakota Game and Fish "Lake Contours" (map service GNF_LakeContoursCached, layer 0: 4,765 lines on 270 lakes,
         layer 4: Lake Sakakawea, 45 lines; Web Mercator):
         https://ndgishub.nd.gov/arcgis/rest/services/Applications/GNF_LakeContoursCached/MapServer
         CONTOUR = depth in FEET, negative below the water, 0 = shoreline (abs taken); LAKE = the 3-digit Game and Fish lake
         number -> depth_lake_ref, LAKE_NAME -> depth_lake_name. No year. depth_source_id = sha1(LAKE | CONTOUR | shape).
         The depth-range polygon layers (1, 2) are the same surveys and are not loaded.
  ngpc   Nebraska Game and Parks Commission "Lake Contours", layer 0 "Depth (ft)" (6,143 lines on 155 lakes, Web Mercator):
         https://services5.arcgis.com/IOshH1zLrIieqrNk/arcgis/rest/services/LakeContours/FeatureServer/0
         Depth = FEET (0 = shoreline); Name -> depth_lake_name (2 lines have none); Source is Surveyed / Digitized / empty.
         No lake number, no year. depth_source_id = sha1(Name | Depth | shape).
  fllw   Florida LAKEWATCH (UF/IFAS) "Florida Lake Contours" subset, hosted by Florida GIO (489 lines on 35 lakes, EPSG 4326):
         https://services9.arcgis.com/Gh9awoU677aKree0/arcgis/rest/services/Florida_Lake_Contours/FeatureServer/1
         CONTOUR = depth, 0 = shoreline; the layer states no unit, FEET is assumed (US lake maps; depths 0 to 55). NAME is the
         lake name followed by its county ('Lake Brooklyn Clay') and is kept whole in depth_lake_name. No lake number, no
         year. depth_source_id = sha1(NAME | CONTOUR | shape).
  cookil Cook County (Illinois) Bureau of Technology + USGS bathymetric surveys, layer 4 "bathymetric_survey_1ft_contours"
         (60,131 lines on 180 surveys: lakes, ponds, harbours and Des Plaines River reaches; EPSG 3435):
         https://gis.cookcountyil.gov/traditional/rest/services/bathmetrySurveyData/MapServer/4
         Depth = FEET (0 = shoreline); lake_id (e.g. A18140001) -> depth_lake_ref, Name -> depth_lake_name, depth_year =
         collection_year. The 2 ft layer (0) is the same surveys at a coarser interval (all its 169 BathIDs are in layer 4) and
         is not loaded; the shoreline layer (1) is not loaded. depth_source_id = sha1(lake_id | BathID | Depth | shape).
  mtfwp  Montana Fish, Wildlife & Parks / Reclamation / DEQ "Lakes Bathymetry" (25,512 lines; EPSG 3857):
         https://fwp-gis.mt.gov/arcgis/rest/services/refrnc/hydrography/MapServer/4
         CONTOUR = depth (the layer states no unit; FEET is assumed); TYPE C/c contour, S/s/I shore or island shore (depth 0),
         LLID -> depth_lake_ref, LAKENAME -> depth_lake_name, no year, id = GLOBALID.
  akadfg Alaska Dept. of Fish and Game "Lake_Bathymetry" (998 depth polygons on 50 Anchorage-area lakes; Alaska Albers):
         https://gis.adfg.alaska.gov/ags/rest/services/sf_public/Lake_Bathymetry/MapServer/1
         Depth = the contour's depth (the layer states no unit; FEET is assumed); polygons -> depth_kind 'area', depth_m = depth,
         depth_to_m NULL (open-ended, as BCFISH); Lake -> depth_lake_name; no lake number, no year.
  abags  Alberta Geological Survey / AER "Alberta Lake Bathymetry" (3,375 contour lines on 166 lake names, 169 lakes; layer's
         own 10TM NAD83 projection, asked from the server as WGS 84): hosted feature layer behind https://ags.aer.ca/interactive-data-and-tools/lake-bathymetry-data
         https://services2.arcgis.com/jQV6VMr2Loovu7GU/arcgis/rest/services/Alberta_Lake_Bathymetry/FeatureServer/0
         CALC_DEP_M = depth in METRES (CONTOUR is the elevation m asl, not used); BATHYMETRY_DIG_NUM (e.g. 'DIG 2008-0535') ->
         depth_lake_ref, LAKE_NAME -> depth_lake_name, no year. Open Government Licence - Alberta.
  midnr  Michigan DNR Institute for Fisheries Research "Michigan Inland Lake Contours" (25,492 lines on about 25,000 lakes; EPSG 3078):
         https://services3.arcgis.com/Jdnp1TjADvSDxMAX/arcgis/rest/services/DNRHydrologyOPENDATA/FeatureServer/1
         MinDepth / MaxDepth = the depth class the line belongs to, FEET assumed (the layer states no unit). A line with
         MinDepth = MaxDepth is a contour at that depth; a line with two different values is stored as depth_m = the smaller and
         depth_to_m = the larger (the contour lies in that range); a 0 beside a larger value is a missing bound, so depth_m = the
         larger value. NewKey (e.g. '30-259') -> depth_lake_ref, Name (else GNISName) -> depth_lake_name, GlobalID -> id, no year.
  ohdow  Ohio DNR Division of Wildlife "Lake Bathymetry" (2,809 contour lines on 134 lakes; EPSG 3857):
         https://gis.ohiodnr.gov/arcgis/rest/services/DOW_Services/DOW_Lakes_Bathymetry/MapServer/0
         DEPTH = negative whole numbers (-1 .. -110), the layer states no unit: FEET is assumed; LAKE_NAME -> depth_lake_name,
         no lake number (DIV_NUM is the constant 740, the Division's code); no year (DT_ADDED is a record date); no shoreline lines.
  padcnr Pennsylvania DCNR "State Park Lakes Depth (Ft)" (980 depth-zone polygons in 49 state parks; EPSG 3857):
         https://maps.dcnr.pa.gov/agsprod/rest/services/Parks/StateParkLakesBathymetryPolygons/MapServer/0
         Depth = FEET (the layer's name says so). The polygons of one lake do NOT overlap: each is a depth zone (band), not an
         all-water-at-least-this-deep slice like BCFISH / AKADFG; the layer does not say whether Depth is the zone's top or bottom
         edge or its width (steps are 2 ft in small lakes, 5 to 10 ft in deep ones). depth_kind 'area', depth_m = Depth, depth_to_m NULL.
         PARK_NAME (the state park, not a lake name) -> depth_lake_name, ICSORG (DCNR organisation code) -> depth_lake_ref; no year.
  madfw  Massachusetts MassWildlife / MassGIS "Inland Bathymetry" (DFWBATHY_ARC, 27,989 lines; EPSG 26986):
         https://arcgisserver.digital.mass.gov/arcgisserver/rest/services/AGOL/MassWildlife_Inland_Bathymetry/FeatureServer/0
         DEPTH = the contour depth in FEET (documented by MassGIS; 0 = a shoreline or island, SHORE = 1); NAME -> depth_lake_name,
         PALIS_ID (Ponds and Lakes Information System) -> depth_lake_ref; no year. The shapefile download is 1 GB, so the feature
         service is read instead.
  dnrec  Delaware DNREC Division of Fish and Wildlife "State of Delaware Pond Maps for public fishing", layer 5 "Bathymetry"
         (769 lines, 25 ponds; EPSG 3857): https://enterprise.firstmap.delaware.gov/arcgis/rest/services/Hydrology/DE_Public_Ponds/MapServer/5
         LABEL = the contour depth (1, 2, 3 ...; the layer states no unit, FEET is assumed: the labels reach 1 above the pond's MAXDEPTH
         of 4 to 10 in layer 7 'Ponds', whose areas are in acres); POND = a short name ('Concord Depth', 'Ingram', 'Tub Mill') mapped
         to the full pond name of layer 7 where it is certain (DNREC_NAMES), else kept as given. One line has no pond or label and is
         skipped. No lake number, no year; the 51 sounding points (layer 0) are not loaded.
  wvdnr  West Virginia public fishing lake contours (ArcGIS Online, services9 account SQbkdxLkuQJuLGtx, 53,244 lines on 72 lakes
         and reservoirs, EPSG 26917): https://services9.arcgis.com/SQbkdxLkuQJuLGtx/arcgis/rest/services/West_Virginia_Public_Fishing_Lake_Contours/FeatureServer/9
         Contour = depth, 1 and up (no shoreline lines); the layer states no unit, FEET is assumed (the deepest, Summersville Lake, is
         262 and Jennings Randolph Lake 224, plausible in feet and impossible in metres). LakeName -> depth_lake_name. No lake number,
         no year. depth_source_id = sha1(LakeName | Contour | shape).
  saltn  California Department of Fish and Wildlife (Region 6, Salton Sea Program) "Bathymetric Contours (5 foot) - Salton Sea [ds386]"
         (905 lines, EPSG 3857): https://services2.arcgis.com/Uq9r85Potqm3MfRV/arcgis/rest/services/biosds386_fnu/FeatureServer/0
         Isolines from Bureau of Reclamation soundings (a reconnaissance study for the Salton Sea Science Advisory Committee), generalized
         and hand-smoothed. The layer carries ELEVATION / CONTOUR in FEET relative to sea level (-225 to -275; -9999 on the 723 shoreline
         arcs, SHORE = 'Y') and NO depth field, although its description says depth was assigned. Depth is therefore DERIVED with an
         ASSUMED survey water surface of -227 ft: depth_ft = -227 - ELEVATION (-230 -> 3 ft ... -275 -> 48 ft; the lake's known maximum
         is about 51 ft); the 19 lines at -225 lie above that surface and are skipped; shoreline arcs are depth 0. The lake has since
         fallen, so these are historical depths. name 'Salton Sea', ref 'SALTON'; no year. depth_source_id = sha1(OBJECTID | shape).
  utlake Utah Lake contours (Mountainland Association of Governments, ArcGIS Online "UtahLakeBathymetry", 239 lines, EPSG 26912):
         https://services2.arcgis.com/EiGeaCDLpVDPqdJ5/arcgis/rest/services/UtahLakeBathymetry/FeatureServer/0
         Contour = ELEVATION in feet above sea level (4,477 to 4,485, 1 ft interval) derived from a Utah County lake DEM; the layer states
         no water level. Depth is DERIVED with an ASSUMED water surface of 4,489 ft (the lake's usual compromise level): depth_ft = 4489 -
         Contour (4 to 12 ft; the lake's known maximum is about 14 ft). The 4,485 contour (150 fragmented lines) may be a shoreline cut
         of the DEM rather than a depth, so all depths are uncertain. name 'Utah Lake', ref 'UTAHLAKE'; no year.
         depth_source_id = sha1(OBJECTID | shape).
  twdb   Texas Water Development Board hydrographic surveys (volumetric surveys; one Shapefiles.zip per reservoir on
         https://www.twdb.texas.gov/surfacewater/surveys/completed/index.asp, no REST service). PILOT: Lake Aquilla (2014), Lake
         Waxahachie (2020), Inks Lake (2021). Reads the downloaded shapefile members under <workdir>\\twdb\\cont (the "1ftcont" file of
         each zip: 1 ft contour lines, field Contour = ELEVATION in feet above sea level, State Plane feet from the .prj). Depth =
         conservation pool elevation - Contour, the pool elevation being the single contour of the same zip's "<pool>ftcont" outline
         (537.5, 531.5, 888 ft), so no depth is assumed; lines above the pool (land) are skipped, the pool contour itself is depth 0.
         depth_lake_name = the reservoir, depth_lake_ref = the TWDB folder key, depth_year = survey year; depth_source_id =
         sha1(key | contour | shape). Needs only pyshp, shapely and pyproj; the members are fetched with HTTP range requests.
  crla   Crater Lake, Oregon: USGS Data Series 366 "con5m.zip" (https://pubs.usgs.gov/ds/366/data/con5m.zip, 2 MB; 12,526 lines,
         UTM zone 10 WGS84 metres). 5 m isobaths made with ESRI latticecontour from the 2000 multibeam survey (USGS DDS-72, with
         the National Park Service and UNH CCOM). CONTOUR = negative metres (-5 ... -590); depth = -CONTOUR, metres stated by the
         metadata. Read from <workdir>\\craterlake\\x\\con5m.shp (the zip is extracted there); needs pyshp, shapely, pyproj.
         name 'Crater Lake', ref 'CRATERLAKE', state OR, depth_year 2000; depth_source_id = sha1(ALLCON5M_ | shape).
  lkstev Lake Stevens, Washington: City of Lake Stevens ArcGIS Online service "Lake_Stevens" layer 2 "Stevens Bathymetry"
         (Snohomish County lake management data; 20 lines, EPSG 2285): https://services.arcgis.com/gr7sYYW0YAciUIIG/arcgis/rest/services/Lake_Stevens/FeatureServer/2
         DEPTH = 0 ... 150 in 10 steps (NEG_CONTOU is the same, negated); unit not stated, FEET ASSUMED (feet projection, matches the
         lake's known maximum of about 150 ft). name 'Lake Stevens', ref 'LAKESTEVENS', state WA, no year; id = sha1(OBJECTID | DEPTH | shape).
  lkpleas Lake Pleasant, Arizona: Maricopa County Enterprise GIS lake-surface polygons at eight water levels, one ArcGIS Online
         layer each (services.arcgis.com/ykpntM6e3tHvzKRJ: lake_pleasant_1600, Lake_Pleasant_1625, lake_pleasant_1635,
         Lake_Pleasant_1650, Lake_Pleasant_1675, Lake_Pleasant_1680, lake1690, lake1700; all EPSG 3857, no metadata). The elevation
         (feet) is only in the layer name; areas grow with it (3,625 acres at 1,600 ft to 9,743 at 1,700 ft). Each outline is the shoreline
         at that level, so its boundary is stored as a LINE at depth = 1,700 - elevation (ASSUMPTION: the 1,700 ft layer is the
         reference; full pool is about 1,702 ft): 0, 10, 20, 25, 35, 50, 75, 100 ft. Island and pond rings are kept (MultiLineString).
         name 'Lake Pleasant', ref 'LAKEPLEASANT', state AZ, no year; id = sha1(elevation | shape).
  blcmp  Bear Lake (Utah / Idaho border): Utah DNR Online Maps "BLCMP_Hydrology" layer 2 "Bathymetry (5 meters)" (Bear Lake
         Comprehensive Management Plan viewer, 55 lines, EPSG 26912): https://services.arcgis.com/ZzrwjTRez6FJiOq4/arcgis/rest/services/BLCMP_Hydrology/FeatureServer/2
         DEPTH_M_ = negative METRES (-10 ... -60 in 5 m steps; the layer's own Depth_ft field agrees: 32.8 ft = 10 m), so depth =
         -DEPTH_M_ with no assumption. The reference level is the layer's Elev_UP_L_ft (about 5,923 ft, the lake's high level).
         name 'Bear Lake', ref 'BEARLAKE', state UT (the lake straddles the Idaho line; the layer is Utah's), no year;
         id = sha1(OBJECTID | CONTOUR | shape).
  glaclog Logging Lake, Glacier National Park, Montana: ArcGIS Online "GLAC Logging Lake Bathymetry" (National Park Service, Glacier NP
         Crown of the Continent Research Learning Center citizen science, 13 polygons, EPSG 3857):
         https://services1.arcgis.com/fBc8EJBxQRMcHlei/arcgis/rest/services/Logging_BathPoly/FeatureServer/1
         Depth bands DepthFt (feet: 0, 20 ... 198, plus 96). The polygons are DISJOINT depth zones with holes (12 of 13 have a hole;
         together they cover 4.53 km2, the whole lake), like PADCNR, NOT nested like BCFISH / AKADFG: rows are 'area' zones,
         depth_to_m NULL; DepthFt is probably the zone's shallow edge (the deepest core, 198, has no hole). Two zones carry 80 ft
         and one 96 ft (separate pockets). name 'Logging Lake', state MT, no year; id = sha1(DepthFt | shape).
  kettlef Lake Roosevelt (Franklin D. Roosevelt Reservoir), Washington: ArcGIS Online "KettleFalls_Contours" (Washington RCO / WDFW,
         74 lines, EPSG 3857): https://services2.arcgis.com/TGEC20q86HQAeMS6/arcgis/rest/services/KettleFalls_Contours/FeatureServer/0
         5 ft contours from the Bureau of Reclamation 2010-11 bathymetric survey (report SRH-2012-06), CLIPPED to about 1 km around
         the Kettle Falls Marina (lon -118.130 to -118.117, lat 48.5946 to 48.6014), so this is a small part of a 134 mile reservoir.
         Contour = elevation in feet (NAVD88); depth = the layer's own Depth_1290 field (= 1,290 minus Contour, depth below the
         1,290 ft full pool; the reservoir level varies by tens of feet, and the 1,290 is project datum while the contours are NAVD88,
         2.5 ft higher: ASSUMPTION). Lines above full pool (Depth_1290 < 0, land) are skipped; the 1,290 line is depth 0. name
         'Lake Roosevelt', ref 'ROOSEVELT', state WA, year 2011; id = sha1(Id | shape).
  gadnr  Georgia DNR Wildlife Resources Division "PFA_Bathymetry" (ArcGIS Online, owner GADNRWRD; 201 lines on several state Public
         Fishing Areas in south Georgia, EPSG 3857): https://services6.arcgis.com/9QlSLDqa0P1cHLhu/arcgis/rest/services/PFA_Bathymetry/FeatureServer/0
         Depth = the contour depth; the layer states no unit, FEET is assumed (values are whole feet or whole metres converted to feet:
         1.7, 3.3, 6.6, 9.9, 13.2, 16.4 ...; deepest 28). Four lines are stored as -3 (the sign is dropped) and 8 as 0 (kept as shoreline).
         There is NO lake name or number in the layer, so depth_lake_name and depth_lake_ref stay NULL; no year. depth_source_id =
         sha1(Depth | shape).
  champ  Lake Champlain APPROXIMATE contours (ArcGIS Online, publisher dcohn_limno, 'LakeChamplain_bathymetry_approximated_contours',
         7,163 lines, EPSG 3857): https://services1.arcgis.com/JrFwzJnh4KUaWaHA/arcgis/rest/services/Bathymetry_Hydrology_WFL1/FeatureServer/8
         Interpolated by the publisher from VCGI's depth points; 'for illustration only, not for navigation'. Contour is in FEET, 1 ft
         interval, negative below the lake surface: depth = -Contour; 0 = shoreline; positive values (1,033 lines, up to +78) are read
         as land above the lake and SKIPPED (an assumption: the layer does not say). Not an agency source. Lake is shared by VT, NY and
         QC: depth_country by the nearest country polygon (as noaagl), depth_state NULL. Needs MYSQL_PWD (reads envmap.map_zone).
  ecywa  Washington Department of Ecology "LakeBathymetry_Line" (2,776 lines, EPSG 2927; mostly digitised from USGS
         Water-Supply Bulletin 43; Chelan 1987, Sammamish 2013, Crescent 2014):
         https://gis.ecology.wa.gov/serverext/rest/services/Authoritative/ECY/MapServer/3
         Depth = FEET (0 = shoreline); depth_m = Depth x 0.3048. depth_lake_ref = ReachCode (the NHD reach code of the
         lake), depth_lake_name = GNIS_Name; depth_source_id = sha1(ReachCode | depth | shape). No survey year.
  bcfish British Columbia "Bathymetric Maps of Surveyed Lakes" (WHSE_FISH.BATH_LAKE_BATHYMETRIC_SP, BC Data Catalogue,
         137 depth polygons of surveyed lakes, Access Only licence = Open Government Licence BC), WFS GeoJSON in EPSG 4326:
         https://openmaps.gov.bc.ca/geo/pub/ows (typeNames pub:WHSE_FISH.BATH_LAKE_BATHYMETRIC_SP)
         Each polygon is the horizontal slice of the lake at CONTOUR_DEPTH_M (metres): all water at least that deep
         (0 = the lake surface), so depth_kind 'area', depth_m = CONTOUR_DEPTH_M and depth_to_m NULL (open-ended). Island polygons (label
         'Island', depth 99999) are not depths and are skipped.
         depth_lake_ref = LAKE_FWA_WATERBODY_KEY (Freshwater Atlas waterbody key), depth_lake_name =
         LAKE_GAZETTED_NAME, depth_year = LAKE_SURVEY_DATE year, depth_source_id = LAKE_BATHYMETRIC_ID.
  noaagl NOAA NCEI Great Lakes bathymetry contours (1 m or finer, NGDC / NCEI + Canadian Hydrographic Service), one
         shapefile zip per lake, WGS 84 lon/lat; Erie, Huron, Michigan and Ontario (Superior has no contour zip):
         https://www.ngdc.noaa.gov/mgg/greatlakes/<lake>/data/shapefiles/Lake_<Lake>_Contours.zip
         Put the unzipped folders in <workdir>\\noaagl\\<Lake>\\Lake_<Lake>_Contours.shp. DEPTH = METRES below the lake's low water
         datum. depth_lake_ref = the lake in capitals ('ERIE'), depth_lake_name = 'Lake Erie'; no state, no year.
         depth_country: the lakes are shared, so each line gets the country (US / CA) whose land polygon (envmap
         map_zone level 'country', read from --apply's container) is nearest to the line's midpoint; the border runs
         through the water, so this puts a line on the side it is closer to.
  gblq   Quebec MELCCFP "Geobase des bathymetries de lac du Quebec" (GBLQ, Donnees Quebec, CC-BY 4.0), layer isobathes_l of
         the complete GeoPackage (42,119 contour lines, EPSG 32198, MULTICURVE of straight lines):
         https://stqc380donopppdtce01.blob.core.windows.net/donnees-ouvertes/Bathymetrie/Lacs/DQ/GBLQ_gpkg.zip
         Unzip to <workdir>\\gblq\\x\\GBLQ.gpkg (6 GB). PROFONDEUR_M = depth in METRES; depth_lake_ref = NO_LCE_L (the
         number in the Quebec lakes and streams database, LCE), depth_lake_name = HYDRONYME, depth_year = ANNEE,
         depth_source_id = sha1(NO_LCE_L | depth | shape). Survey points and deepest-point layers are not loaded.
--simplify DEG  local line simplification (Douglas-Peucker, topology kept); default 0.00002 (~2 m). Source vertices are
                about 0.3 m apart.

Writes <workdir>\\<source>\\ENVMAP_WRITE_lake_depth_<source>.sql: upserts by (depth_source, depth_source_id).
Run it on ONE envmap copy with the binlog ON (envmap replicates); test it first in a throwaway database.
"""
import argparse
import datetime
import hashlib
import json
import math
import os
import re
import struct
import subprocess
import sys
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))   # envmap_sql.py, park_load.py beside this file (python -I)

import numpy
import shapely

import park_load as pl
from envmap_sql import Raw, SqlWriter, apply, geom_sql

MNDNR = 'https://enterprise.gisdata.mn.gov/aghost/rest/services/us_mn_state_dnr/water_lake_bathymetry/MapServer/0'
LIO = 'https://ws.lioservices.lrc.gov.on.ca/arcgis2/rest/services/LIO_OPEN_DATA/LIO_Open01/MapServer/30'
INDNR = 'https://gisdata.in.gov/server/rest/services/Hosted/Lake_Bathymetry_RO/FeatureServer/0'
CTDEEP = 'https://services1.arcgis.com/FjPcSmEFuDYlIdKC/arcgis/rest/services/Lake_Bathymetry_Contours/FeatureServer/1'
DNREC = 'https://enterprise.firstmap.delaware.gov/arcgis/rest/services/Hydrology/DE_Public_Ponds/MapServer/5'
# layer 5 POND -> the full name in layer 7 'Ponds' (McCauley is not mapped: layer 7 only has McColley Pond)
DNREC_NAMES = {'Concord Depth': 'Concord Pond', 'Ingram': 'Ingrams Pond', 'Horseys': 'Horsey Pond', 'Tub Mill': 'Tubmill Pond',
               'Trap': 'Trap Pond', 'Raccoon': 'Raccoon Pond', 'Andrews': 'Andrews Lake', 'Moores': 'Moores Lake',
               'Blairs': 'Blairs Pond', 'Derby': 'Derby Pond', 'Mud Mill': 'Mud Mill Pond', 'Portsville': 'Portsville Pond',
               'Coursey': 'Coursey Pond', 'Griffith': 'Griffith Lake', 'Wagamons': 'Wagamons Pond', 'Becks': 'Becks Pond',
               'Waples': 'Waples Pond', 'Craigs': 'Craigs Pond', 'Haven': 'Haven Lake', 'Abbotts': 'Abbotts Mill Pond',
               'Millsboro': 'Millsboro Pond', 'McGinnis': 'McGinnis Pond', 'Garrison': 'Garrisons Lake', 'Trussum': 'Trussum Pond'}
WVDNR = 'https://services9.arcgis.com/SQbkdxLkuQJuLGtx/arcgis/rest/services/West_Virginia_Public_Fishing_Lake_Contours/FeatureServer/9'
SALTN = 'https://services2.arcgis.com/Uq9r85Potqm3MfRV/arcgis/rest/services/biosds386_fnu/FeatureServer/0'
SALTN_SURFACE_FT = -227        # assumed water surface (feet above sea level) of the survey; the layer does not state it
UTLAKE = 'https://services2.arcgis.com/EiGeaCDLpVDPqdJ5/arcgis/rest/services/UtahLakeBathymetry/FeatureServer/0'
UTLAKE_SURFACE_FT = 4489       # assumed water surface (feet above sea level); the layer does not state it
# TWDB pilot: (TWDB folder key, reservoir name, 1 ft contour file stem, conservation pool elevation in feet, survey year)
TWDB = [('Aquilla', 'Lake Aquilla', 'Aquilla_Aquilla14_1ftcont', 537.5, 2014),
        ('Waxahachie', 'Lake Waxahachie', 'Waxahachie_Waxahachie20_1ftcont', 531.5, 2020),
        ('Inks', 'Inks Lake', 'Inks_Inks21_vol1ftcont', 888.0, 2021)]
LKSTEV = 'https://services.arcgis.com/gr7sYYW0YAciUIIG/arcgis/rest/services/Lake_Stevens/FeatureServer/2'
LKPLEAS_BASE ='https://services.arcgis.com/ykpntM6e3tHvzKRJ/arcgis/rest/services/%s/FeatureServer/0'
LKPLEAS = [('lake_pleasant_1600', 1600), ('Lake_Pleasant_1625', 1625), ('lake_pleasant_1635', 1635), ('Lake_Pleasant_1650', 1650),
           ('Lake_Pleasant_1675', 1675), ('Lake_Pleasant_1680', 1680), ('lake1690', 1690), ('lake1700', 1700)]
LKPLEAS_REF_FT = 1700          # assumed reference level (feet): the largest layer; full pool is about 1,702 ft
BLCMP = 'https://services.arcgis.com/ZzrwjTRez6FJiOq4/arcgis/rest/services/BLCMP_Hydrology/FeatureServer/2'
GLACLOG = 'https://services1.arcgis.com/fBc8EJBxQRMcHlei/arcgis/rest/services/Logging_BathPoly/FeatureServer/1'
KETTLEF = 'https://services2.arcgis.com/TGEC20q86HQAeMS6/arcgis/rest/services/KettleFalls_Contours/FeatureServer/0'
GADNR = 'https://services6.arcgis.com/9QlSLDqa0P1cHLhu/arcgis/rest/services/PFA_Bathymetry/FeatureServer/0'
CHAMP = 'https://services1.arcgis.com/JrFwzJnh4KUaWaHA/arcgis/rest/services/Bathymetry_Hydrology_WFL1/FeatureServer/8'
MADFW = 'https://arcgisserver.digital.mass.gov/arcgisserver/rest/services/AGOL/MassWildlife_Inland_Bathymetry/FeatureServer/0'
PADCNR = 'https://maps.dcnr.pa.gov/agsprod/rest/services/Parks/StateParkLakesBathymetryPolygons/MapServer/0'
OHDOW = 'https://gis.ohiodnr.gov/arcgis/rest/services/DOW_Services/DOW_Lakes_Bathymetry/MapServer/0'
MIDNR = 'https://services3.arcgis.com/Jdnp1TjADvSDxMAX/arcgis/rest/services/DNRHydrologyOPENDATA/FeatureServer/1'
ABAGS = 'https://services2.arcgis.com/jQV6VMr2Loovu7GU/arcgis/rest/services/Alberta_Lake_Bathymetry/FeatureServer/0'
AKADFG = 'https://gis.adfg.alaska.gov/ags/rest/services/sf_public/Lake_Bathymetry/MapServer/1'
MTFWP = 'https://fwp-gis.mt.gov/arcgis/rest/services/refrnc/hydrography/MapServer/4'
COOKIL = 'https://gis.cookcountyil.gov/traditional/rest/services/bathmetrySurveyData/MapServer/4'
FLLW ='https://services9.arcgis.com/Gh9awoU677aKree0/arcgis/rest/services/Florida_Lake_Contours/FeatureServer/1'
NGPC ='https://services5.arcgis.com/IOshH1zLrIieqrNk/arcgis/rest/services/LakeContours/FeatureServer/0'
NDGNF ='https://ndgishub.nd.gov/arcgis/rest/services/Applications/GNF_LakeContoursCached/MapServer'
TWRA ='https://services3.arcgis.com/PWXNAH2YKmZY7lBq/arcgis/rest/services/Lake_Bathymetry_Contours/FeatureServer/0'
NHDES ='https://nhgeodata.unh.edu/hosting/rest/services/Hosted/EDP_Bathymetry_Lakes/FeatureServer/0'
NJDEP ='https://services1.arcgis.com/QWdNfRs7lkPq4g4Q/arcgis/rest/services/Lake_Bathymetry_Contours_in_New_Jersey/FeatureServer/1'
ECYWA = 'https://gis.ecology.wa.gov/serverext/rest/services/Authoritative/ECY/MapServer/3'
BCFISH = ('https://openmaps.gov.bc.ca/geo/pub/ows?service=WFS&version=2.0.0&request=GetFeature'
          '&typeNames=pub:WHSE_FISH.BATH_LAKE_BATHYMETRIC_SP&outputFormat=application/json&srsName=EPSG:4326')
GREAT_LAKES = ('Erie', 'Huron', 'Michigan', 'Ontario')
GBLQ_NAME = 'GBLQ.gpkg'
FT = 0.3048
PAGE = 1000
COLS = ['lake_id', 'depth_lake_ref', 'depth_lake_name', 'depth_country', 'depth_state', 'depth_kind', 'depth_m',
        'depth_to_m', 'depth_year', 'depth_source', 'depth_source_id', 'depth_shape']


def esri_line(g, tr):
    """An Esri JSON polyline (paths) as a shapely LineString / MultiLineString in lon/lat, or None."""
    paths = [p for p in (g or {}).get('paths', []) if len(p) >= 2]
    if not paths:
        return None
    parts = []
    for p in paths:
        a = numpy.array([c[:2] for c in p], dtype=float)
        if tr is not None:
            x, y = tr.transform(a[:, 0], a[:, 1])
            a = numpy.column_stack((x, y))
        parts.append(shapely.LineString(a))
    return parts[0] if len(parts) == 1 else shapely.MultiLineString(parts)


def line_pages(url, where, pages_dir, tag, extra=None, poly=False):
    """Every feature of `where` as (attributes, lon/lat line geometry), OBJECTID order, pages cached as <tag>_<offset>.json."""
    os.makedirs(pages_dir, exist_ok=True)
    tr, _ = pl.layer_crs(url)
    n = pl.get_json(url + '/query', {'where': where, 'returnCountOnly': 'true', 'f': 'json'})['count']
    print('  %s: %d features' % (tag, n), flush=True)
    offset, size, good = 0, PAGE, 0
    while offset < n:
        cache = os.path.join(pages_dir, '%s_%06d.json' % (tag, offset))
        if os.path.exists(cache):
            with open(cache, encoding='utf-8') as f:
                d = json.load(f)
        else:
            try:    # a page the server cannot answer is asked again with half as many features, down to one
                d = pl.get_json(url + '/query', {'where': where, 'outFields': '*', 'f': 'json',
                                                 'orderByFields': pl._OID[url], 'resultOffset': offset,
                                                 'resultRecordCount': size, 'returnGeometry': 'true', **(extra or {})},
                                tries=1 if size > 1 else 3, fatal=size == 1)
            except pl.FetchError as e:
                size, good = max(1, size // 2), 0
                print('    %s offset %d: %s; page size now %d' % (tag, offset, str(e)[:80], size), flush=True)
                continue
            good += 1
            if good >= 5:
                size, good = min(PAGE, size * 2), 0
            with open(cache, 'w', encoding='utf-8') as f:
                json.dump(d, f)
        feats = d.get('features', [])
        if not feats:
            break
        for ft in feats:
            yield ft.get('attributes') or {}, (pl.esri_polygon(ft.get('geometry'), tr) if poly else esri_line(ft.get('geometry'), tr))
        offset += len(feats)


def load_mndnr(simplify, pages_dir, w):
    kept = above = bad = 0
    for p, g in line_pages(MNDNR, '1=1', pages_dir, 'mndnr'):
        ref = pl.cut(p.get('dowlknum'), 40)
        d = p.get('abs_depth')
        if g is None or g.is_empty or d is None or ref is None:
            bad += 1
            continue
        if (p.get('depth') or 0) > 0:           # a contour above the water (island height), not a depth
            above += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        if g.is_empty or g.length == 0:
            bad += 1
            continue
        sid = hashlib.sha1(('%s|%s|%s' % (ref, d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': ref, 'depth_lake_name': pl.cut(p.get('lake_name'), 255),
               'depth_country': 'US', 'depth_state': 'MN', 'depth_kind': 'line', 'depth_m': round(abs(d) * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'MNDNR', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  MN DNR contours: %d kept, %d above water skipped, %d unusable skipped' % (kept, above, bad), flush=True)


def load_indnr(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(INDNR, '1=1', pages_dir, 'indnr'):
        d = p.get('contour')
        ref = pl.cut(p.get('nhdid_waterbody'), 40) or pl.cut(p.get('finfo_lakeid'), 40)
        gid = pl.cut(p.get('globalid'), 40)
        if g is None or g.is_empty or d is None or not gid:
            bad += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        if g.is_empty or g.length == 0:
            bad += 1
            continue
        sd = p.get('survey_date')
        try:
            yr = pl.year((datetime.datetime(1970, 1, 1) + datetime.timedelta(milliseconds=sd)).year) if isinstance(sd, (int, float)) else None
        except (OverflowError, ValueError):
            yr = None
        w.add({'lake_id': None, 'depth_lake_ref': ref, 'depth_lake_name': pl.cut(p.get('lake_name'), 255),
               'depth_country': 'US', 'depth_state': 'IN', 'depth_kind': 'line', 'depth_m': round(abs(d) * FT, 2),
               'depth_to_m': None, 'depth_year': yr, 'depth_source': 'INDNR', 'depth_source_id': gid.strip('{}').lower(),
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Indiana DNR contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_ctdeep(simplify, pages_dir, w):
    kept = skipped = bad = 0
    for p, g in line_pages(CTDEEP, '1=1', pages_dir, 'ctdeep'):
        d, arc = p.get('DEPTH_FT'), p.get('BATHY_ARC')
        ref = pl.cut(p.get('LAKE_NO'), 40)
        if g is None or g.is_empty or d is None:
            bad += 1
            continue
        if arc not in ('Contour', 'Shore'):
            skipped += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        if g.is_empty or g.length == 0:
            bad += 1
            continue
        sid = hashlib.sha1(('%s|%s|%s|%s' % (ref, p.get('WB_NO'), d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': ref, 'depth_lake_name': pl.cut(p.get('WBNAME'), 255),
               'depth_country': 'US', 'depth_state': 'CT', 'depth_kind': 'line', 'depth_m': round(abs(d) * FT, 2),
               'depth_to_m': None, 'depth_year': pl.year(p.get('DATADATE')), 'depth_source': 'CTDEEP',
               'depth_source_id': sid, 'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Connecticut DEEP contours: %d kept, %d island/marsh skipped, %d unusable skipped' % (kept, skipped, bad), flush=True)


def _nj_year(s):
    """DATESAMP is text: '1/13/21', '1/14/21 to 4/8/21'; the year of the first date (2-digit years are 20xx)."""
    try:
        y = int((s or '').split(' to ')[0].strip().split('/')[-1])
    except ValueError:
        return None
    y = y + 2000 if y < 100 else y
    return y if 1900 <= y <= 2100 else None


def load_njdep(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(NJDEP, '1=1', pages_dir, 'njdep'):
        d = p.get('VAL2NUM')
        gid = p.get('GLOBALID')
        if g is None or g.is_empty or d is None or not gid:
            bad += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        if g.is_empty or g.length == 0:
            bad += 1
            continue
        w.add({'lake_id': None, 'depth_lake_ref': None, 'depth_lake_name': pl.cut(p.get('WATBODNM') or p.get('ALTNM'), 255),
               'depth_country': 'US', 'depth_state': 'NJ', 'depth_kind': 'line', 'depth_m': round(abs(d), 2),
               'depth_to_m': None, 'depth_year': _nj_year(p.get('DATESAMP')), 'depth_source': 'NJDEP',
               'depth_source_id': gid.strip('{}').lower(), 'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  New Jersey DEP contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_nhdes(simplify, pages_dir, w):
    kept = skipped = bad = 0
    for p, g in line_pages(NHDES, '1=1', pages_dir, 'nhdes'):
        d = p.get('depth')
        kind = (p.get('descrip') or '').strip().upper()
        ref = pl.cut(p.get('au_id'), 40)
        if g is None or g.is_empty or d is None or ref is None:
            bad += 1
            continue
        if kind not in ('BATHYMETRY', 'BATHMETRY', 'SHORELINE', 'SHORLINE'):   # CLOSURE / TRIBUTARY lines are not depths
            skipped += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        if g.is_empty or g.length == 0:
            bad += 1
            continue
        sid = hashlib.sha1(('%s|%s|%s' % (ref, d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': ref, 'depth_lake_name': pl.cut(p.get('lake'), 255),
               'depth_country': 'US', 'depth_state': 'NH', 'depth_kind': 'line', 'depth_m': round(abs(d) * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'NHDES', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  New Hampshire contours: %d kept, %d closure/tributary skipped, %d unusable skipped' % (kept, skipped, bad), flush=True)


def load_twra(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(TWRA, '1=1', pages_dir, 'twra'):
        nm = (p.get('Name') or '').strip()
        if nm.lower() == 'shoreline':
            d = 0.0
        else:
            m = re.fullmatch(r'(\d+(?:\.\d+)?)\s*ft', nm, re.I)
            d = float(m.group(1)) if m else None
        if g is None or g.is_empty or d is None:
            bad += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        if g.is_empty or g.length == 0:
            bad += 1
            continue
        lake = pl.cut(p.get('Waterbody'), 255)
        sid = hashlib.sha1(('%s|%s|%s' % (lake, d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': None, 'depth_lake_name': lake,
               'depth_country': 'US', 'depth_state': 'TN', 'depth_kind': 'line', 'depth_m': round(d * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'TWRA', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Tennessee TWRA contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def _drop_empty_parts(g):
    """A multi-part line without its zero-length parts (two equal points), which MySQL calls invalid; None if nothing is left."""
    if g.geom_type != 'MultiLineString':
        return g
    parts = [p for p in g.geoms if p.length > 0]
    return None if not parts else parts[0] if len(parts) == 1 else shapely.MultiLineString(parts)


def load_ndgnf(simplify, pages_dir, w):
    kept = bad = 0
    for layer in (NDGNF + '/0', NDGNF + '/4'):          # layer 4 is Lake Sakakawea alone
        # Sakakawea's lines are too heavy for the server at full precision (HTTP 500 on single features): ask for 2 m
        # generalisation, which is no coarser than the 2 m Douglas-Peucker applied below anyway.
        for p, g in line_pages(layer, '1=1', pages_dir, 'ndgnf' + layer[-1],
                               {'maxAllowableOffset': 2} if layer.endswith('/4') else None):
            c = p.get('CONTOUR')
            ref = pl.cut(p.get('LAKE'), 40)
            if g is None or g.is_empty or c is None or ref is None:
                bad += 1
                continue
            if simplify:
                g = shapely.simplify(g, simplify, preserve_topology=True)
            if g.is_empty or g.length == 0:
                bad += 1
                continue
            g = _drop_empty_parts(g)
            if g is None or g.is_empty:
                bad += 1
                continue
            sid = hashlib.sha1(('%s|%s|%s' % (ref, c, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
            w.add({'lake_id': None, 'depth_lake_ref': ref, 'depth_lake_name': pl.cut(p.get('LAKE_NAME'), 255),
                   'depth_country': 'US', 'depth_state': 'ND', 'depth_kind': 'line', 'depth_m': round(abs(c) * FT, 2),
                   'depth_to_m': None, 'depth_year': None, 'depth_source': 'NDGNF', 'depth_source_id': sid,
                   'depth_shape': Raw(geom_sql(g))})
            kept += 1
    print('  North Dakota Game and Fish contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_ngpc(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(NGPC, '1=1', pages_dir, 'ngpc'):
        d = p.get('Depth')
        if g is None or g.is_empty or d is None:
            bad += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        name = pl.cut((p.get('Name') or '').strip() or None, 255)
        sid = hashlib.sha1(('%s|%s|%s' % (name, d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': None, 'depth_lake_name': name,
               'depth_country': 'US', 'depth_state': 'NE', 'depth_kind': 'line', 'depth_m': round(abs(d) * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'NGPC', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Nebraska Game and Parks contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_fllw(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(FLLW, '1=1', pages_dir, 'fllw'):
        d = p.get('CONTOUR')
        if g is None or g.is_empty or d is None:
            bad += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        name = pl.cut((p.get('NAME') or '').strip() or None, 255)
        sid = hashlib.sha1(('%s|%s|%s' % (name, d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': None, 'depth_lake_name': name,
               'depth_country': 'US', 'depth_state': 'FL', 'depth_kind': 'line', 'depth_m': round(abs(d) * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'FLLW', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Florida LAKEWATCH contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_mtfwp(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(MTFWP, '1=1', pages_dir, 'mtfwp'):
        typ = (p.get('TYPE') or '').strip().upper()
        d = p.get('CONTOUR')
        if typ in ('S', 'I'):
            d = 0
        if g is None or g.is_empty or d is None or typ not in ('C', 'S', 'I'):
            bad += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        gid = (p.get('GLOBALID') or '').strip('{} ')
        sid = gid or hashlib.sha1(('%s|%s' % (d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': pl.cut((p.get('LLID') or '').strip() or None, 40),
               'depth_lake_name': pl.cut((p.get('LAKENAME') or '').strip() or None, 255),
               'depth_country': 'US', 'depth_state': 'MT', 'depth_kind': 'line', 'depth_m': round(abs(d) * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'MTFWP', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Montana lake contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_akadfg(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(AKADFG, '1=1', pages_dir, 'akadfg', poly=True):
        d = p.get('Depth')
        g = pl.polygonal(g, simplify)
        if g is not None:       # snap to 1e-6 degree (about 10 cm): ponds' sub-metre deep spots otherwise reach MySQL as invalid rings
            g = pl.polygonal(shapely.set_precision(g, 1e-6), None)
        if g is not None:       # close by 2e-7 degree (about 2 cm), square corners: parts and holes that only touch at a point become one shape
            c = pl.polygonal(shapely.set_precision(g.buffer(2e-7, join_style=2, mitre_limit=2).buffer(-2e-7, join_style=2, mitre_limit=2), 1e-6), None)
            if c is not None and abs(c.area - g.area) <= 0.05 * g.area:      # tiny shapes that vanish keep their own outline
                g = c
        if g is not None and g.area < 1e-11:     # under about 0.1 m2: no area for MySQL
            g = None
        if g is None or d is None:
            bad += 1
            continue
        name = pl.cut((p.get('Lake') or '').strip() or None, 255)
        sid = hashlib.sha1(('%s|%s|%s' % (name, d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': None, 'depth_lake_name': name,
               'depth_country': 'US', 'depth_state': 'AK', 'depth_kind': 'area', 'depth_m': round(abs(d) * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'AKADFG', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Alaska ADF&G lake bathymetry polygons: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_abags(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(ABAGS, '1=1', pages_dir, 'abags', extra={'outSR': 4326}):
        d = p.get('CALC_DEP_M')
        if g is None or g.is_empty or d is None:
            bad += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        ref = pl.cut((p.get('BATHYMETRY_DIG_NUM') or '').strip() or None, 40)
        name = pl.cut((p.get('LAKE_NAME') or '').strip() or None, 255)
        sid = hashlib.sha1(('%s|%s|%s|%s' % (ref, name, d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': ref, 'depth_lake_name': name,
               'depth_country': 'CA', 'depth_state': 'AB', 'depth_kind': 'line', 'depth_m': round(abs(d), 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'ABAGS', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Alberta Geological Survey lake contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_midnr(simplify, pages_dir, w):
    kept = bad = bands = 0
    for p, g in line_pages(MIDNR, '1=1', pages_dir, 'midnr'):
        a, b = p.get('MinDepth'), p.get('MaxDepth')
        if g is None or g.is_empty or a is None or b is None:
            bad += 1
            continue
        lo, hi = min(a, b), max(a, b)
        if lo == 0 and hi > 0:          # a 0 beside a real depth is a missing bound, not a band from the surface
            lo = hi
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        band = lo != hi
        bands += band
        ref = pl.cut((p.get('NewKey') or '').strip() or None, 40)
        name = pl.cut(((p.get('Name') or '').strip() or (p.get('GNISName') or '').strip()) or None, 255)
        sid = (p.get('GlobalID') or '').strip('{} ') or hashlib.sha1(('%s|%s|%s|%s' % (ref, a, b, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': ref, 'depth_lake_name': name,
               'depth_country': 'US', 'depth_state': 'MI', 'depth_kind': 'line', 'depth_m': round(lo * FT, 2),
               'depth_to_m': round(hi * FT, 2) if band else None, 'depth_year': None, 'depth_source': 'MIDNR',
               'depth_source_id': sid, 'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Michigan DNR inland lake contours: %d kept (%d with a depth range), %d unusable skipped' % (kept, bands, bad), flush=True)


def load_ohdow(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(OHDOW, '1=1', pages_dir, 'ohdow'):
        d = p.get('DEPTH')
        if g is None or g.is_empty or d is None:
            bad += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        name = pl.cut((p.get('LAKE_NAME') or '').strip() or None, 255)
        sid = hashlib.sha1(('%s|%s|%s' % (name, d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': None, 'depth_lake_name': name,
               'depth_country': 'US', 'depth_state': 'OH', 'depth_kind': 'line', 'depth_m': round(abs(d) * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'OHDOW', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Ohio Division of Wildlife lake contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_padcnr(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(PADCNR, '1=1', pages_dir, 'padcnr', poly=True):
        d = p.get('Depth')
        g = pl.polygonal(g, simplify)
        if g is not None:       # same repair as akadfg: snap to 1e-6 degree, close touching parts by 2e-7
            g = pl.polygonal(shapely.set_precision(g, 1e-6), None)
        if g is not None:
            c = pl.polygonal(shapely.set_precision(g.buffer(2e-7, join_style=2, mitre_limit=2).buffer(-2e-7, join_style=2, mitre_limit=2), 1e-6), None)
            if c is not None and abs(c.area - g.area) <= 0.05 * g.area:
                g = c
        if g is not None and g.area < 1e-11:
            g = None
        if g is None or d is None:
            bad += 1
            continue
        org = p.get('ICSORG')
        ref = pl.cut(str(org) if org is not None else None, 40)
        name = pl.cut((p.get('PARK_NAME') or '').strip() or None, 255)
        sid = hashlib.sha1(('%s|%s|%s' % (name, d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': ref, 'depth_lake_name': name,
               'depth_country': 'US', 'depth_state': 'PA', 'depth_kind': 'area', 'depth_m': round(abs(d) * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'PADCNR', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Pennsylvania DCNR state park lake depth zones: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_madfw(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(MADFW, '1=1', pages_dir, 'madfw'):
        d = p.get('DEPTH')
        if g is None or g.is_empty or d is None:
            bad += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        pid = p.get('PALIS_ID')
        ref = pl.cut(str(int(pid)) if pid is not None else None, 40)
        name = pl.cut((p.get('NAME') or '').strip() or None, 255)
        sid = hashlib.sha1(('%s|%s|%s|%s|%s' % (ref, name, d, p.get('SHORE'), shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': ref, 'depth_lake_name': name,
               'depth_country': 'US', 'depth_state': 'MA', 'depth_kind': 'line', 'depth_m': round(abs(d) * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'MADFW', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Massachusetts MassWildlife lake contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_dnrec(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(DNREC, '1=1', pages_dir, 'dnrec'):
        pond, label = (p.get('POND') or '').strip(), (p.get('LABEL') or '').strip()
        try:
            d = float(label)
        except ValueError:
            d = None
        if g is None or g.is_empty or not pond or d is None:
            bad += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        name = DNREC_NAMES.get(pond, pond)
        sid = hashlib.sha1(('%s|%s|%s' % (pond, d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': None, 'depth_lake_name': pl.cut(name, 255),
               'depth_country': 'US', 'depth_state': 'DE', 'depth_kind': 'line', 'depth_m': round(abs(d) * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'DNREC', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Delaware DNREC pond contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_wvdnr(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(WVDNR, '1=1', pages_dir, 'wvdnr'):
        d = p.get('Contour')
        name = pl.cut((p.get('LakeName') or '').strip() or None, 255)
        if g is None or g.is_empty or d is None:
            bad += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        sid = hashlib.sha1(('%s|%s|%s' % (name, d, shapely.to_wkb(g, hex=True))).encode('utf-8')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': None, 'depth_lake_name': name,
               'depth_country': 'US', 'depth_state': 'WV', 'depth_kind': 'line', 'depth_m': round(abs(d) * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'WVDNR', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  West Virginia public fishing lake contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_saltn(simplify, pages_dir, w):
    kept = above = bad = 0
    for p, g in line_pages(SALTN, '1=1', pages_dir, 'saltn'):
        elev = p.get('ELEVATION')
        if g is None or g.is_empty or elev is None:
            bad += 1
            continue
        if p.get('SHORE') == 'Y' or elev == -9999:      # a shoreline arc at the survey water level
            d_ft = 0.0
        else:
            d_ft = SALTN_SURFACE_FT - elev
            if d_ft <= 0:                               # at or above the assumed water surface: land
                above += 1
                continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        sid = hashlib.sha1(('%s|%s' % (p.get('OBJECTID'), shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': 'SALTON', 'depth_lake_name': 'Salton Sea',
               'depth_country': 'US', 'depth_state': 'CA', 'depth_kind': 'line', 'depth_m': round(d_ft * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'SALTN', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Salton Sea CDFW contours: %d kept, %d above the assumed surface skipped, %d unusable skipped' % (kept, above, bad), flush=True)


def load_utlake(simplify, pages_dir, w):
    kept = above = bad = 0
    for p, g in line_pages(UTLAKE, '1=1', pages_dir, 'utlake'):
        elev = p.get('Contour')
        if g is None or g.is_empty or elev is None:
            bad += 1
            continue
        d_ft = UTLAKE_SURFACE_FT - elev
        if d_ft < 0:                                    # above the assumed surface: land
            above += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        sid = hashlib.sha1(('%s|%s' % (p.get('OBJECTID'), shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': 'UTAHLAKE', 'depth_lake_name': 'Utah Lake',
               'depth_country': 'US', 'depth_state': 'UT', 'depth_kind': 'line', 'depth_m': round(d_ft * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'UTLAKE', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Utah Lake contours: %d kept, %d above the assumed surface skipped, %d unusable skipped' % (kept, above, bad), flush=True)


def load_twdb(simplify, pages_dir, w, workdir):
    import shapefile
    import pyproj
    src = os.path.join(workdir, 'twdb', 'cont')
    for key, name, stem, pool, year in TWDB:
        base = os.path.join(src, stem)
        with open(base + '.prj', encoding='ascii') as f:
            tr = pyproj.Transformer.from_crs(pyproj.CRS.from_wkt(f.read()), 4326, always_xy=True)
        kept = above = bad = 0
        rdr = shapefile.Reader(base)
        for sr in rdr.iterShapeRecords():
            elev = sr.record[0]
            sh = sr.shape
            if elev is None or not sh.points:
                bad += 1
                continue
            d_ft = pool - float(elev)
            if d_ft < 0:                                # above the conservation pool: land
                above += 1
                continue
            parts = list(sh.parts) + [len(sh.points)]
            lines = []
            for a, b in zip(parts[:-1], parts[1:]):
                pts = sh.points[a:b]
                if len(pts) >= 2:
                    xs, ys = tr.transform([p[0] for p in pts], [p[1] for p in pts])
                    lines.append(shapely.LineString(list(zip(xs, ys))))
            if not lines:
                bad += 1
                continue
            g = lines[0] if len(lines) == 1 else shapely.MultiLineString(lines)
            if simplify:
                g = shapely.simplify(g, simplify, preserve_topology=True)
            g = _drop_empty_parts(g)
            if g is None or g.is_empty or g.length == 0:
                bad += 1
                continue
            sid = hashlib.sha1(('%s|%s|%s' % (key, elev, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
            w.add({'lake_id': None, 'depth_lake_ref': key, 'depth_lake_name': name,
                   'depth_country': 'US', 'depth_state': 'TX', 'depth_kind': 'line', 'depth_m': round(d_ft * FT, 2),
                   'depth_to_m': None, 'depth_year': year, 'depth_source': 'TWDB', 'depth_source_id': sid,
                   'depth_shape': Raw(geom_sql(g))})
            kept += 1
        print('  TWDB %s: %d kept, %d above the pool skipped, %d unusable skipped' % (name, kept, above, bad), flush=True)


def load_crla(simplify, pages_dir, w, workdir):
    import shapefile
    import pyproj
    base = os.path.join(workdir, 'craterlake', 'x', 'con5m')
    with open(base + '.prj', encoding='ascii') as f:
        tr = pyproj.Transformer.from_crs(pyproj.CRS.from_wkt(f.read()), 4326, always_xy=True)
    kept = bad = 0
    for sr in shapefile.Reader(base).iterShapeRecords():
        rec = sr.record.as_dict()
        c = rec.get('CONTOUR')
        sh = sr.shape
        if c is None or c >= 0 or not sh.points:
            bad += 1
            continue
        parts = list(sh.parts) + [len(sh.points)]
        lines = []
        for a, b in zip(parts[:-1], parts[1:]):
            pts = sh.points[a:b]
            if len(pts) >= 2:
                xs, ys = tr.transform([p[0] for p in pts], [p[1] for p in pts])
                lines.append(shapely.LineString(list(zip(xs, ys))))
        if not lines:
            bad += 1
            continue
        g = lines[0] if len(lines) == 1 else shapely.MultiLineString(lines)
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        sid = hashlib.sha1(('%s|%s' % (rec.get('ALLCON5M_'), shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': 'CRATERLAKE', 'depth_lake_name': 'Crater Lake',
               'depth_country': 'US', 'depth_state': 'OR', 'depth_kind': 'line', 'depth_m': round(-float(c), 2),
               'depth_to_m': None, 'depth_year': 2000, 'depth_source': 'CRLA', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Crater Lake contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_lkstev(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(LKSTEV, '1=1', pages_dir, 'lkstev'):
        d = p.get('DEPTH')
        if g is None or g.is_empty or d is None:
            bad += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        sid = hashlib.sha1(('%s|%s|%s' % (p.get('OBJECTID'), d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': 'LAKESTEVENS', 'depth_lake_name': 'Lake Stevens',
               'depth_country': 'US', 'depth_state': 'WA', 'depth_kind': 'line',
               'depth_m': round(abs(float(d)) * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'LKSTEV', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Lake Stevens contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_lkpleas(simplify, pages_dir, w):
    for svc, elev in LKPLEAS:
        kept = bad = 0
        for p, g in line_pages(LKPLEAS_BASE % svc, '1=1', pages_dir, 'lkpleas_%d' % elev, poly=True):
            g = pl.polygonal(g, simplify)
            if g is None:
                bad += 1
                continue
            b = _drop_empty_parts(g.boundary)
            if b is None or b.is_empty or b.length == 0:
                bad += 1
                continue
            sid = hashlib.sha1(('%s|%s' % (elev, shapely.to_wkb(b, hex=True))).encode('ascii')).hexdigest()[:20]
            w.add({'lake_id': None, 'depth_lake_ref': 'LAKEPLEASANT', 'depth_lake_name': 'Lake Pleasant',
                   'depth_country': 'US', 'depth_state': 'AZ', 'depth_kind': 'line',
                   'depth_m': round((LKPLEAS_REF_FT - elev) * FT, 2),
                   'depth_to_m': None, 'depth_year': None, 'depth_source': 'LKPLEAS', 'depth_source_id': sid,
                   'depth_shape': Raw(geom_sql(b))})
            kept += 1
        print('  Lake Pleasant %d ft: %d kept, %d unusable skipped' % (elev, kept, bad), flush=True)


def load_blcmp(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(BLCMP, '1=1', pages_dir, 'blcmp'):
        d = p.get('DEPTH_M_')
        if g is None or g.is_empty or d is None:
            bad += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        sid = hashlib.sha1(('%s|%s|%s' % (p.get('OBJECTID'), p.get('CONTOUR'), shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': 'BEARLAKE', 'depth_lake_name': 'Bear Lake',
               'depth_country': 'US', 'depth_state': 'UT', 'depth_kind': 'line', 'depth_m': round(abs(float(d)), 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'BLCMP', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Bear Lake contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_glaclog(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(GLACLOG, '1=1', pages_dir, 'glaclog', poly=True):
        d = p.get('DepthFt')
        g = pl.polygonal(g, simplify)
        if g is not None:       # same snapping as AKADFG: keeps MySQL from receiving invalid rings
            g = pl.polygonal(shapely.set_precision(g, 1e-6), None)
        if g is not None and g.area < 1e-11:
            g = None
        if g is None or d is None:
            bad += 1
            continue
        sid = hashlib.sha1(('%s|%s' % (d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': None, 'depth_lake_name': 'Logging Lake',
               'depth_country': 'US', 'depth_state': 'MT', 'depth_kind': 'area', 'depth_m': round(abs(d) * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'GLACLOG', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Logging Lake depth bands: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_kettlef(simplify, pages_dir, w):
    kept = above = bad = 0
    for p, g in line_pages(KETTLEF, '1=1', pages_dir, 'kettlef'):
        d = p.get('Depth_1290')
        if g is None or g.is_empty or d is None:
            bad += 1
            continue
        if d < 0:                                       # above the 1,290 ft full pool: land
            above += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        sid = hashlib.sha1(('%s|%s' % (p.get('Id'), shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': 'ROOSEVELT', 'depth_lake_name': 'Lake Roosevelt',
               'depth_country': 'US', 'depth_state': 'WA', 'depth_kind': 'line', 'depth_m': round(d * FT, 2),
               'depth_to_m': None, 'depth_year': 2011, 'depth_source': 'KETTLEF', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Lake Roosevelt (Kettle Falls) contours: %d kept, %d above full pool skipped, %d unusable skipped' % (kept, above, bad), flush=True)


def load_gadnr(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(GADNR, '1=1', pages_dir, 'gadnr'):
        d = p.get('Depth')
        if g is None or g.is_empty or d is None:
            bad += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        sid = hashlib.sha1(('%s|%s' % (d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': None, 'depth_lake_name': None,
               'depth_country': 'US', 'depth_state': 'GA', 'depth_kind': 'line', 'depth_m': round(abs(d) * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'GADNR', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Georgia DNR public fishing area contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_champ(simplify, pages_dir, w, container, db):
    countries = country_polygons(pages_dir, container, 'envmap')
    kept = land = bad = 0
    n_us = 0
    for p, g in line_pages(CHAMP, '1=1', pages_dir, 'champ'):
        c = p.get('Contour')
        if c is None or g is None or g.is_empty:
            bad += 1
            continue
        if c > 0:
            land += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        mid = (g if g.geom_type == 'LineString' else max(g.geoms, key=lambda x: x.length)).interpolate(0.5, normalized=True)
        cc = min(countries, key=lambda k: shapely.distance(mid, countries[k]))
        n_us += cc == 'US'
        w.add({'lake_id': None, 'depth_lake_ref': 'CHAMPLAIN', 'depth_lake_name': 'Lake Champlain',
               'depth_country': cc, 'depth_state': None, 'depth_kind': 'line', 'depth_m': round(abs(c) * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'CHAMP', 'depth_source_id': str(p.get('Id')),
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Lake Champlain approximate contours: %d kept (%d US, %d CA), %d land elevations skipped, %d unusable'
          % (kept, n_us, kept - n_us, land, bad), flush=True)


def load_cookil(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(COOKIL, '1=1', pages_dir, 'cookil'):
        d = p.get('Depth')
        ref = pl.cut((p.get('lake_id') or '').strip() or None, 40)
        if g is None or g.is_empty or d is None:
            bad += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        g = _drop_empty_parts(g)
        if g is None or g.is_empty or g.length == 0:
            bad += 1
            continue
        try:
            yr = (datetime.datetime(1970, 1, 1) + datetime.timedelta(milliseconds=p['collection_year'])).year
        except (KeyError, TypeError, OverflowError, ValueError):
            yr = None
        sid = hashlib.sha1(('%s|%s|%s|%s' % (ref, (p.get('BathID') or '').strip(), d,
                                              shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': ref, 'depth_lake_name': pl.cut((p.get('Name') or '').strip() or None, 255),
               'depth_country': 'US', 'depth_state': 'IL', 'depth_kind': 'line', 'depth_m': round(abs(d) * FT, 2),
               'depth_to_m': None, 'depth_year': yr, 'depth_source': 'COOKIL', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Cook County IL contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_ecywa(simplify, pages_dir, w):
    kept = bad = 0
    for p, g in line_pages(ECYWA, '1=1', pages_dir, 'ecywa'):
        d = p.get('Depth')
        ref = pl.cut(p.get('ReachCode'), 40)
        if g is None or g.is_empty or d is None:
            bad += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        if g.is_empty or g.length == 0:
            bad += 1
            continue
        sid = hashlib.sha1(('%s|%s|%s' % (ref, d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': ref, 'depth_lake_name': pl.cut(p.get('GNIS_Name'), 255),
               'depth_country': 'US', 'depth_state': 'WA', 'depth_kind': 'line', 'depth_m': round(abs(d) * FT, 2),
               'depth_to_m': None, 'depth_year': None, 'depth_source': 'ECYWA', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Washington Ecology contours: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_bcfish(simplify, pages_dir, w):
    os.makedirs(pages_dir, exist_ok=True)
    cache = os.path.join(pages_dir, 'bcfish.json')
    if not os.path.exists(cache):
        req = urllib.request.Request(BCFISH, headers={'User-Agent': pl.UA})
        with urllib.request.urlopen(req, timeout=300) as r, open(cache, 'wb') as f:
            f.write(r.read())
    with open(cache, encoding='utf-8') as f:
        feats = json.load(f)['features']
    print('  bcfish: %d features' % len(feats), flush=True)
    kept = bad = islands = 0
    for ft in feats:
        p = ft.get('properties') or {}
        d, bid = p.get('CONTOUR_DEPTH_M'), p.get('LAKE_BATHYMETRIC_ID')
        g = pl.polygonal(shapely.from_geojson(json.dumps(ft['geometry'])) if ft.get('geometry') else None, simplify)
        if d is not None and (d >= 9999 or p.get('CONTOUR_DEPTH_LABEL') == 'Island'):
            islands += 1                   # island polygons carry the placeholder depth 99999: not a depth
            continue
        if g is None or d is None or bid is None:
            bad += 1
            continue
        sd = pl.cut(p.get('LAKE_SURVEY_DATE'), 4)
        w.add({'lake_id': None, 'depth_lake_ref': pl.cut(p.get('LAKE_FWA_WATERBODY_KEY'), 40),
               'depth_lake_name': pl.cut(p.get('LAKE_GAZETTED_NAME'), 255), 'depth_country': 'CA',
               'depth_state': 'BC', 'depth_kind': 'area', 'depth_m': round(abs(float(d)), 2), 'depth_to_m': None,
               'depth_year': pl.year(sd), 'depth_source': 'BCFISH', 'depth_source_id': str(int(bid)),
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  BC lake bathymetry polygons: %d kept, %d island polygons (depth 99999) skipped, %d unusable skipped'
          % (kept, islands, bad), flush=True)


def country_polygons(pages_dir, container, db):
    """{'US': geometry, 'CA': geometry}: the country polygons of envmap.map_zone, simplified to 0.002 degree, cached."""
    cache = os.path.join(pages_dir, 'countries.json')
    if not os.path.exists(cache):
        if not os.environ.get('MYSQL_PWD'):
            raise SystemExit('set MYSQL_PWD: the country polygons are read from envmap.map_zone')
        sql = ("SELECT map_zone_country, ST_AsText(map_zone_shape, 'axis-order=long-lat') FROM %s.map_zone "
               "WHERE map_zone_level = 'country'" % db)
        r = subprocess.run(['docker', 'exec', '-i', '-e', 'MYSQL_PWD', container, 'mysql', '-uroot', '-N', '-B',
                            '--raw', '-e', sql], capture_output=True)
        if r.returncode:
            raise SystemExit('country polygons: ' + r.stderr.decode('utf-8', 'replace')[:300])
        out = {}
        for line in r.stdout.decode('utf-8').splitlines():
            cc, wkt = line.split('\t', 1)
            out[cc] = shapely.simplify(shapely.from_wkt(wkt), 0.002).wkt
        os.makedirs(pages_dir, exist_ok=True)
        with open(cache, 'w', encoding='utf-8') as f:
            json.dump(out, f)
    with open(cache, encoding='utf-8') as f:
        return {k: shapely.from_wkt(v) for k, v in json.load(f).items()}


def load_noaagl(simplify, pages_dir, w, workdir, container, db):
    import shapefile                     # pyshp, in the loader venv
    countries = country_polygons(pages_dir, container, 'envmap')
    kept = skipped = 0
    for lake in GREAT_LAKES:
        shp = os.path.join(workdir, 'noaagl', lake, 'Lake_%s_Contours' % lake)
        if not os.path.exists(shp + '.shp'):
            print('  %s: no shapefile at %s.shp, skipped' % (lake, shp), flush=True)
            continue
        rd = shapefile.Reader(shp)
        n = us = 0
        for rec, sh in zip(rd.iterRecords(), rd.iterShapes()):
            p = rec.as_dict()
            d = p.get('DEPTH')
            if d is None or not sh.points:
                skipped += 1
                continue
            bounds = list(sh.parts) + [len(sh.points)]
            parts = [shapely.LineString(sh.points[bounds[i]:bounds[i + 1]]) for i in range(len(sh.parts))
                     if bounds[i + 1] - bounds[i] >= 2]
            if not parts:
                skipped += 1
                continue
            g = parts[0] if len(parts) == 1 else shapely.MultiLineString(parts)
            if simplify:
                g = shapely.simplify(g, simplify, preserve_topology=True)
            if g.is_empty or g.length == 0:
                skipped += 1
                continue
            mid = (parts[0] if len(parts) == 1 else max(parts, key=lambda x: x.length)).interpolate(0.5, normalized=True)
            cc = min(countries, key=lambda k: shapely.distance(mid, countries[k]))
            sid = hashlib.sha1(('%s|%s|%s' % (lake, d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
            w.add({'lake_id': None, 'depth_lake_ref': lake.upper(), 'depth_lake_name': 'Lake ' + lake,
                   'depth_country': cc, 'depth_state': None, 'depth_kind': 'line', 'depth_m': round(abs(float(d)), 2),
                   'depth_to_m': None, 'depth_year': None, 'depth_source': 'NOAAGL', 'depth_source_id': sid,
                   'depth_shape': Raw(geom_sql(g))})
            n += 1
            us += cc == 'US'
        kept += n
        print('  Lake %s: %d lines (%d US, %d CA)' % (lake, n, us, n - us), flush=True)
    print('  NOAA Great Lakes contours: %d kept, %d skipped' % (kept, skipped), flush=True)


GPKG_ENVELOPE = {0: 0, 1: 32, 2: 48, 3: 48, 4: 64}


def _arc(p0, p1, p2, step=0.05):
    """Points of the circular arc p0 -> p2 through p1 (radians step), p0 excluded; a straight line when collinear."""
    ax, ay = p0
    bx, by = p1
    cx, cy = p2
    dd = 2 * (ax * (by - cy) + bx * (cy - ay) + cx * (ay - by))
    if abs(dd) < 1e-12:
        return [p1, p2]
    ux = ((ax * ax + ay * ay) * (by - cy) + (bx * bx + by * by) * (cy - ay) + (cx * cx + cy * cy) * (ay - by)) / dd
    uy = ((ax * ax + ay * ay) * (cx - bx) + (bx * bx + by * by) * (ax - cx) + (cx * cx + cy * cy) * (bx - ax)) / dd
    a0, a1, a2 = (math.atan2(y - uy, x - ux) for x, y in (p0, p1, p2))
    r = math.hypot(ax - ux, ay - uy)
    sweep = (a2 - a0) % (2 * math.pi)
    if not ((a1 - a0) % (2 * math.pi)) < sweep:      # p1 is on the other way round: go clockwise
        sweep -= 2 * math.pi
    n = max(2, int(abs(sweep) / step))
    return [(ux + r * math.cos(a0 + sweep * i / n), uy + r * math.sin(a0 + sweep * i / n)) for i in range(1, n + 1)]


def _wkb_lines(w, o, out):
    """Appends the coordinate lists of the (multi / compound / circular) curve at offset o of 2-D WKB `w` to `out`;
    returns the offset after it. Circular arcs are densified."""
    bo = '<' if w[o] == 1 else '>'
    t = struct.unpack(bo + 'I', w[o + 1:o + 5])[0] % 1000
    o += 5
    n = struct.unpack(bo + 'I', w[o:o + 4])[0]
    o += 4
    if t in (2, 8):
        pts = [struct.unpack(bo + 'dd', w[o + 16 * i:o + 16 * i + 16]) for i in range(n)]
        o += 16 * n
        if t == 8:
            dense = [pts[0]]
            for i in range(0, len(pts) - 2, 2):
                dense += _arc(pts[i], pts[i + 1], pts[i + 2])
            pts = dense
        out.append(pts)
        return o
    if t in (5, 9, 11):
        sub = []
        for _ in range(n):
            o = _wkb_lines(w, o, sub)
        if t == 9:                                   # a compound curve is ONE line: its segments joined
            out.append([pt for seg in sub for pt in seg])
        else:
            out.extend(sub)
        return o
    raise ValueError('WKB curve type %d' % t)


def gpkg_line(b, tr):
    """A GeoPackage geometry blob holding a MULTICURVE / MULTILINESTRING (lines, compound curves, arcs) as a 2-D
    lon/lat shapely geometry, or None."""
    if b is None or len(b) < 8 or b[:2] != b'GP' or b[3] & 0x10:
        return None
    w = bytes(b[8 + GPKG_ENVELOPE[(b[3] >> 1) & 7]:])
    lines = []
    _wkb_lines(w, 0, lines)
    parts = []
    for pts in lines:
        if len(pts) < 2:
            continue
        a = numpy.array(pts, dtype=float)
        if tr is not None:
            x, y = tr.transform(a[:, 0], a[:, 1])
            a = numpy.column_stack((x, y))
        parts.append(shapely.LineString(a))
    if not parts:
        return None
    return parts[0] if len(parts) == 1 else shapely.MultiLineString(parts)


def load_gblq(simplify, pages_dir, w, workdir):
    import sqlite3
    import pyproj
    path = os.path.join(workdir, 'gblq', 'x', GBLQ_NAME)
    con = sqlite3.connect('file:%s?mode=ro' % path.replace('\\', '/'), uri=True)
    tr = pyproj.Transformer.from_crs(32198, 4326, always_xy=True)
    kept = bad = 0
    for ref, name, d, yr, blob in con.execute('SELECT NO_LCE_L, HYDRONYME, PROFONDEUR_M, ANNEE, geom FROM isobathes_l'):
        g = gpkg_line(blob, tr)
        if g is None or d is None or ref is None:
            bad += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        if g.is_empty or g.length == 0:
            bad += 1
            continue
        sid = hashlib.sha1(('%s|%s|%s' % (ref, d, shapely.to_wkb(g, hex=True))).encode('ascii')).hexdigest()[:20]
        w.add({'lake_id': None, 'depth_lake_ref': pl.cut(ref, 40), 'depth_lake_name': pl.cut(name, 255),
               'depth_country': 'CA', 'depth_state': 'QC', 'depth_kind': 'line', 'depth_m': round(abs(float(d)), 2),
               'depth_to_m': None, 'depth_year': pl.year(yr), 'depth_source': 'GBLQ', 'depth_source_id': sid,
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Quebec GBLQ isobaths: %d kept, %d unusable skipped' % (kept, bad), flush=True)


def load_lio(simplify, pages_dir, w):
    kept = above = bad = 0
    for p, g in line_pages(LIO, '1=1', pages_dir, 'lio'):
        d, oid = p.get('DEPTH'), p.get('OGF_ID')
        if g is None or g.is_empty or d is None or oid is None:
            bad += 1
            continue
        if d > 0:
            above += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        if g.is_empty or g.length == 0:
            bad += 1
            continue
        sd = p.get('SURVEY_DATE')
        try:     # epoch ms; dates before 1970 or absurd values give no year
            yr = pl.year((datetime.datetime(1970, 1, 1) + datetime.timedelta(milliseconds=sd)).year) if isinstance(sd, (int, float)) else None
        except (OverflowError, ValueError):
            yr = None
        w.add({'lake_id': None, 'depth_lake_ref': None, 'depth_lake_name': None, 'depth_country': 'CA',
               'depth_state': 'ON', 'depth_kind': 'line', 'depth_m': round(abs(d), 2), 'depth_to_m': None,
               'depth_year': yr, 'depth_source': 'LIOBATH', 'depth_source_id': str(int(oid)),
               'depth_shape': Raw(geom_sql(g))})
        kept += 1
    print('  Ontario LIO contours: %d kept, %d above water skipped, %d unusable skipped' % (kept, above, bad), flush=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('source', choices=('mndnr', 'lio', 'indnr', 'ctdeep', 'ecywa', 'bcfish', 'noaagl', 'gblq', 'njdep', 'nhdes', 'twra', 'ndgnf', 'ngpc', 'fllw', 'cookil', 'mtfwp', 'akadfg', 'abags', 'midnr', 'ohdow', 'padcnr', 'madfw', 'champ', 'dnrec', 'wvdnr', 'saltn', 'utlake', 'twdb', 'gadnr', 'crla', 'kettlef', 'glaclog', 'blcmp', 'lkpleas', 'lkstev'))
    ap.add_argument('--simplify', type=float, default=0.00002)
    ap.add_argument('--workdir', default=r'F:\depth')
    ap.add_argument('--db', default='envmap')
    ap.add_argument('--apply', metavar='docker:<container>')
    a = ap.parse_args()
    d = os.path.join(a.workdir, a.source)
    out = os.path.join(d, 'ENVMAP_WRITE_lake_depth_%s.sql' % a.source)
    w = SqlWriter(out, a.db, 'lake_depth', COLS, keys={'depth_source', 'depth_source_id'})
    pages = os.path.join(d, 'pages')
    if a.source == 'noaagl':
        container = a.apply.split(':', 1)[1] if a.apply and a.apply.startswith('docker:') else 'mysql-local'
        load_noaagl(a.simplify, pages, w, a.workdir, container, a.db)
    elif a.source == 'champ':
        container = a.apply.split(':', 1)[1] if a.apply and a.apply.startswith('docker:') else 'mysql-local'
        load_champ(a.simplify, pages, w, container, a.db)
    elif a.source == 'gblq':
        load_gblq(a.simplify, pages, w, a.workdir)
    elif a.source == 'twdb':
        load_twdb(a.simplify, pages, w, a.workdir)
    elif a.source == 'crla':
        load_crla(a.simplify, pages, w, a.workdir)
    else:
        {'mndnr': load_mndnr, 'lio': load_lio, 'indnr': load_indnr, 'ctdeep': load_ctdeep, 'ecywa': load_ecywa,
         'bcfish': load_bcfish, 'njdep': load_njdep, 'nhdes': load_nhdes, 'twra': load_twra,
         'ndgnf': load_ndgnf, 'ngpc': load_ngpc,
         'fllw': load_fllw, 'cookil': load_cookil, 'mtfwp': load_mtfwp, 'akadfg': load_akadfg, 'abags': load_abags, 'midnr': load_midnr, 'ohdow': load_ohdow, 'padcnr': load_padcnr, 'madfw': load_madfw, 'dnrec': load_dnrec, 'wvdnr': load_wvdnr, 'saltn': load_saltn, 'utlake': load_utlake, 'gadnr': load_gadnr, 'kettlef': load_kettlef, 'glaclog': load_glaclog, 'blcmp': load_blcmp, 'lkpleas': load_lkpleas, 'lkstev': load_lkstev}[a.source](a.simplify, pages, w)
    print('lake_depth rows: %d\nwritten: %s' % (w.close(), out))
    if a.apply:
        apply([out], a.apply)


if __name__ == '__main__':
    main()
