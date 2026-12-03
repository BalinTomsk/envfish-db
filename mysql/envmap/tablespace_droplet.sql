-- envmap/tablespace_droplet.sql: run ONCE as root on the debian-mysql droplet, before build.cmd.
-- Puts the envmap tables on volume-envmap (/mnt/volume_envmap) instead of the datadir volume.
--
-- Before it (one time, as root on the droplet):
--   mkdir -p /mnt/volume_envmap/mysql && chown mysql:mysql /mnt/volume_envmap/mysql && chmod 750 /mnt/volume_envmap/mysql
--   /etc/mysql/mysql.conf.d/zz-fishfind.cnf, [mysqld]:  innodb_directories = /mnt/volume_envmap/mysql
--     (read-only variable: InnoDB only opens tablespace files in directories it knows, so it needs a restart)
--   /etc/systemd/system/mysql.service.d/volume.conf, [Unit]:  RequiresMountsFor=/mnt/volume_envmap
--     (so MySQL never starts before the volume is mounted)
--   systemctl daemon-reload && systemctl restart mysql
CREATE DATABASE IF NOT EXISTS envmap CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE TABLESPACE envmap ADD DATAFILE '/mnt/volume_envmap/mysql/envmap.ibd' ENGINE = InnoDB;
