-- geomap/tablespace_local.sql: run once on CTRL's Docker mysql-local, before build.cmd, with the binary log OFF
-- (geomap is not replicated: see script0.sql). The tablespace file goes into the server's datadir.
SET SESSION sql_log_bin = 0;
CREATE DATABASE IF NOT EXISTS geomap CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE TABLESPACE geomap ADD DATAFILE 'geomap.ibd' ENGINE = InnoDB;
