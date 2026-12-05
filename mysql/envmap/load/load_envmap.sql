-- envmap/load/load_envmap.sql: loads the files written by export_envionx.sh into an EMPTY envmap database
-- (built by build.cmd). lake_map is not loaded here: envmap is its only home (export_envionx.sh).
-- Run as root, with the files in secure_file_priv:
--   mysql --local-infile=0 envmap < load_envmap.sql      (files in /var/lib/mysql-files/envmap/)
-- Lake_Shape.tsv is split first (split -l 50000 -d Lake_Shape.tsv Lake_Shape.part.) and loaded by
-- load_envmap.sh one part per statement, so no single transaction carries the whole 2 GB.
--
-- sql_log_bin = 0: a one-time copy of MSSQL data has nothing to replicate, and writing ~3 GB into the binary logs
-- on volume-tor1-waterdb (shared with envdata) would nearly fill it. Session-only; envmap writes after the load
-- are logged as usual.
SET SESSION sql_log_bin = 0;
SET NAMES utf8mb4;

LOAD DATA INFILE '/var/lib/mysql-files/envmap/lake_dam.tsv' INTO TABLE lake_dam
  CHARACTER SET ascii FIELDS TERMINATED BY '\t' LINES TERMINATED BY '\n'
  (lake_dam_id, lake_id, @name, @type, @cgndb, chn_feature_id, @cabd, lat, lon, @prov, @link, link_distance_m, lake_dam_stamp, bar_deg)
  SET lake_dam_name = CONVERT(UNHEX(SUBSTRING(@name, 2)) USING utf16le),
      lake_dam_type = CONVERT(UNHEX(SUBSTRING(@type, 2)) USING utf16le),
      CGNDB         = CONVERT(UNHEX(SUBSTRING(@cgndb, 2)) USING utf16le),
      cabd_id       = CONVERT(UNHEX(SUBSTRING(@cabd, 2)) USING utf16le),
      province      = CONVERT(UNHEX(SUBSTRING(@prov, 2)) USING utf16le),
      link_method   = CONVERT(UNHEX(SUBSTRING(@link, 2)) USING utf16le);

LOAD DATA INFILE '/var/lib/mysql-files/envmap/lake_waterfall.tsv' INTO TABLE lake_waterfall
  CHARACTER SET ascii FIELDS TERMINATED BY '\t' LINES TERMINATED BY '\n'
  (lake_waterfall_id, lake_id, @name, @type, @cgndb, chn_feature_id, @cabd, lat, lon, @prov, @link, link_distance_m,
   lake_waterfall_stamp, bar_deg)
  SET lake_waterfall_name = CONVERT(UNHEX(SUBSTRING(@name, 2)) USING utf16le),
      lake_waterfall_type = CONVERT(UNHEX(SUBSTRING(@type, 2)) USING utf16le),
      CGNDB               = CONVERT(UNHEX(SUBSTRING(@cgndb, 2)) USING utf16le),
      cabd_id             = CONVERT(UNHEX(SUBSTRING(@cabd, 2)) USING utf16le),
      province            = CONVERT(UNHEX(SUBSTRING(@prov, 2)) USING utf16le),
      link_method         = CONVERT(UNHEX(SUBSTRING(@link, 2)) USING utf16le);
