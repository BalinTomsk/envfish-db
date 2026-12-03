-- envmap/load/load_envmap.sql: loads the files written by export_envionx.sh into an EMPTY envmap database
-- (built by build.cmd). Run as root, with the files in secure_file_priv:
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

LOAD DATA INFILE '/var/lib/mysql-files/envmap/lake_map.tsv' INTO TABLE lake_map
  CHARACTER SET ascii FIELDS TERMINATED BY '\t' LINES TERMINATED BY '\n'
  (lake_map_id, lake_map_ownerid, @pic, @src, @author, @link, @label, @loc, lake_map_lat, lake_map_lon,
   lake_map_type, lake_map_kind, @tag, @hash, lake_map_stamp)
  SET lake_map_pic      = UNHEX(@pic),
      lake_map_source   = CONVERT(UNHEX(SUBSTRING(@src, 2)) USING utf16le),
      lake_map_author   = CONVERT(UNHEX(SUBSTRING(@author, 2)) USING utf16le),
      lake_map_link     = CONVERT(UNHEX(SUBSTRING(@link, 2)) USING utf16le),
      lake_map_label    = CONVERT(UNHEX(SUBSTRING(@label, 2)) USING utf16le),
      lake_map_location = CONVERT(UNHEX(SUBSTRING(@loc, 2)) USING utf16le),
      lake_map_tag      = CONVERT(UNHEX(SUBSTRING(@tag, 2)) USING utf16le),
      lake_map_hash     = UNHEX(@hash);
