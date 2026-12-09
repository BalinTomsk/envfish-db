-- envmap/tablespace_local.sql: the local (Docker mysql-local) counterpart of tablespace_droplet.sql.
-- The tablespace file goes into the server's own datadir, so no innodb_directories setting is needed.
CREATE DATABASE IF NOT EXISTS envmap CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE TABLESPACE envmap ADD DATAFILE 'envmap.ibd' ENGINE = InnoDB;
