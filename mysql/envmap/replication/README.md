# envmap two-way replication (droplet <-> local mysql-local)

Set up 2026-12-03. Both copies of `envmap` replicate to each other. Since 2026-12-22 `envdata` replicates too: droplet -> local first, two-way from the same day (see the section at the end).

| | droplet (debian-mysql) | local (CTRL, Docker `mysql-local`) |
|---|---|---|
| MySQL | 8.4.13 | 8.0.46 |
| server_id | 1 | 2 |
| GTID | `gtid_mode=ON`, `enforce_gtid_consistency=ON` | same |
| auto-increment | increment 2, offset 1 (odd ids) | increment 2, offset 2 (even ids) |
| replication channel | `envmap`, source = local | `envmap`, source = droplet |
| channel filter | `replicate-do-db=envmap:envmap` in `/etc/mysql/mysql.conf.d/zz-envmap-replication.cnf` | same line in `/etc/mysql/conf.d/zz-envmap-replication.cnf` |

All settings are `SET PERSIST`, so they survive restarts (stored in each datadir's `mysqld-auto.cnf`).

## The link: `envmap-tunnel`

MySQL on the droplet listens on 127.0.0.1 / the private network only, and the local MySQL is inside Docker on CTRL,
so the two never connect directly. One SSH connection carries both directions:

- container `envmap-tunnel` (image `envmap-tunnel:1`, `Dockerfile.tunnel` + `tunnel-entry.sh` here) and `mysql-local`
  share the Docker network `envmap-net` (172.31.240.0/24); nothing is published on CTRL;
- `-L 0.0.0.0:3407:127.0.0.1:3306`: local MySQL reaches the droplet's MySQL at `envmap-tunnel:3407`;
- `-R 127.0.0.1:3407:mysql-local:3306`: the droplet's MySQL reaches local MySQL at its own 127.0.0.1:3407;
- droplet user `envmaptunnel` (no shell); its key may only listen on 127.0.0.1:3407 and connect to 127.0.0.1:3306
  (`restrict,port-forwarding,permitlisten,permitopen` in `/home/envmaptunnel/.ssh/authorized_keys`);
- key, known_hosts and the replication password: `J:\envionx\fishfind\secrets\db\Mysql.DO\envmap_*` and
  `envmap-replication.txt` (never in this repo). The key and known_hosts are **copied into the container**, not
  mounted, so a moved folder or a late drive cannot stop it from starting. Recreate it after changing them.

Create it again - Git Bash:

```
export MSYS_NO_PATHCONV=1
SEC=/j/envionx/fishfind/secrets/db/Mysql.DO
docker network create --subnet 172.31.240.0/24 envmap-net      # once
docker network connect envmap-net mysql-local                  # again after recreating mysql-local
docker rm -f envmap-tunnel
docker create --name envmap-tunnel --restart unless-stopped --network envmap-net envmap-tunnel:1   -N -o BatchMode=yes -o StrictHostKeyChecking=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=3   -o ExitOnForwardFailure=yes -L 0.0.0.0:3407:127.0.0.1:3306 -R 127.0.0.1:3407:mysql-local:3306   envmaptunnel@201.79.60.49
tar -C $SEC -cf - --transform 's,^envmap_tunnel_ed25519$,envmap/key,'   --transform 's,^envmap_tunnel_known_hosts$,envmap/known_hosts,' envmap_tunnel_ed25519 envmap_tunnel_known_hosts   | docker cp - envmap-tunnel:/run
docker start envmap-tunnel
```

## Surviving restarts

- **Filter** in an option file on both servers (table above). `CHANGE REPLICATION FILTER` alone is forgotten at
  restart. Recreating `mysql-local` loses its file: write it again before `START REPLICA`.
- **Replica threads** start with mysqld (`skip_replica_start=0`); both channels retry every 60 s, 86,400 times.
- **Containers** `mysql-local` and `envmap-tunnel`: `--restart unless-stopped`. One stopped by hand stays stopped.
- **Rancher Desktop** `application.autoStart=true` (`rdctl set --application.auto-start=true`). It starts at Windows
  **logon**: after a reboot nothing runs until the user signs in.
- The droplet drops a dead tunnel session after 6 min (`ClientAliveInterval 120` x 3), freeing port 3407.
- The droplet keeps binlogs 2 days, local 30: an outage of CTRL longer than 2 days needs a reload.

## Users

`repl_envmap@127.0.0.1` on the droplet, `repl_envmap@172.31.240.%` locally: `REPLICATION SLAVE` only, `REQUIRE SSL`; the channels use `SOURCE_SSL = 1`.

## Channels

Both channels use GTID auto-positioning (`SOURCE_AUTO_POSITION = 1`) since 2026-12-16: after any restart, clean or
not, a replica asks its source for exactly the transactions it has not executed, so it cannot resume in the middle of
one (see incident 2026-12-15). Auto-positioning needs every GTID the replica lacks to still be in the source's
binlogs: the droplet keeps 2 days, local 30. GTID also stops a change from looping back: a server skips a
transaction whose GTID it has already executed (its own, coming back).

They were first started on 2026-12-03 from the sources' binlog positions (`SOURCE_AUTO_POSITION = 0`, see Setup
record): both copies were identical, loaded from the same export with the binlog off, so nothing older could be
replayed. A new setup from such a load can start the same way and switch to auto-position once both run:

```
CHANGE REPLICATION SOURCE TO SOURCE_HOST = '<droplet: 127.0.0.1 | local: envmap-tunnel>', SOURCE_PORT = 3407, SOURCE_USER = 'repl_envmap',
    SOURCE_PASSWORD = '<secrets>', SOURCE_SSL = 1, SOURCE_LOG_FILE = '<file>', SOURCE_LOG_POS = <pos>
    FOR CHANNEL 'envmap';
CHANGE REPLICATION FILTER REPLICATE_DO_DB = (envmap) FOR CHANNEL 'envmap';
START REPLICA FOR CHANNEL 'envmap';
-- once both channels run and @@gtid_executed is the same on both servers:
STOP REPLICA FOR CHANNEL 'envmap';
CHANGE REPLICATION SOURCE TO SOURCE_AUTO_POSITION = 1 FOR CHANNEL 'envmap';
START REPLICA FOR CHANNEL 'envmap';
```

## Check

```
SHOW REPLICA STATUS FOR CHANNEL 'envmap'\G      -- Replica_IO_Running / Replica_SQL_Running = Yes, Last_*_Error empty
SELECT COUNT(*) FROM envmap.Lake_Shape;          -- same on both
```

## Rules and limits

- **Only envmap.** The filter keeps envdata, news and everything else out in both directions. Row changes are filtered
  by the table's database; a DDL statement is filtered by its *default* database, so run envmap DDL after `USE envmap`
  (as `build.cmd` does), never as `ALTER TABLE envmap.x` from another database.
- **Do not load with `sql_log_bin = 0` any more**: a change written with the binlog off never reaches the other copy.
  the former `load/load_envmap.sh` did that for the first load of an empty database only (removed in group D); a reload with replication running
  must keep the binlog on (and the other side receives the whole load, ~2 GB of shapes).
- **No conflict resolution.** If both copies change the same row at the same time, the second apply fails (duplicate
  key / row not found) and that channel stops with the error in `Last_SQL_Error`. Fix the row on one side, then
  `START REPLICA FOR CHANNEL 'envmap'`. Odd/even auto-increment ids stop two new rows from taking the same id.
- **Lake_Shape_index** changes made by the triggers are logged as rows and replicated like any others (triggers do
  not fire again on the replica), so both caches stay in step.
- **Both servers' GTID is now ON.** A statement that breaks GTID consistency (e.g. a non-transactional table written
  inside a transaction) is refused on either server; envdata was checked under `enforce_gtid_consistency = WARN`
  through a full water cycle first.

## Setup record (2026-12-03)

- Start positions: local channel from droplet `binlog.000016:158`; droplet channel from local `binlog.000008:157`.
- Test: a `lake_dam` row inserted on each side appeared on the other; each was deleted on the opposite side and both
  copies went back to 23,391 dams. Both channels `Yes/Yes`, 0 s behind. envdata did not follow (job_run max id
  575 local, 885 droplet, unchanged a minute later).

## Incident 2026-12-03/04

mysql-local restarted at 22:05 UTC: the runtime-only filter was gone, and the tunnel could not start because its two
mounted secret files had moved to `secrets\db\Mysql.DO`. When the tunnel came back on 12-04 15:19 UTC the local
channel applied 8 droplet transactions (GTIDs bff3...:215426-215433: `envdata.station`, `station_current`,
`water_reading`) to the **local** envdata, then stopped on error 1032. The droplet was not affected (its filter was
still loaded). Fixed as described above; stop/start of both containers, tunnel first, resumed both channels unaided.
A Windows reboot has not been tested since.

## Incident 2026-12-15 (both channels switched to auto-position)

Both containers restarted at 22:08:55 (unclean: InnoDB crash recovery). The local channel, still position-based,
resumed at droplet `binlog.000030:326911301`, between the Gtid event of `bff3...:13118281` and its `BEGIN`, so the
`BEGIN` arrived without a GTID and the applier stopped on error 1782 (`GTID_NEXT cannot be set to ANONYMOUS`).
That transaction (envdata, filtered) was already applied locally (`bff3...:1-13120002`); nothing was lost.
Fixed on 12-16 by `CHANGE REPLICATION SOURCE TO SOURCE_AUTO_POSITION = 1 FOR CHANNEL 'envmap'` on the **local**
server, which resumes by GTID and avoids this after any restart. The droplet channel was switched the same way on
12-16, once both servers showed the same `@@gtid_executed` (`6644...:1-49499, bff3...:1-14018891`) and local had
purged no binlogs; both channels `Yes/Yes`, 0 s behind afterwards. The droplet's
`performance_schema.replication_applier_filters` shows its filter as `CHANGE_REPLICATION_FILTER_FOR_CHANNEL` (set
2026-12-03, no restart since); its option file (table above) loads it at the next start.

## envdata, droplet -> local (2026-12-22)

Same channel `envmap`: the local filter is `replicate-do-db=envmap:envmap` and `envmap:envdata` in
`zz-envmap-replication.cnf` (live: `CHANGE REPLICATION FILTER REPLICATE_DO_DB = (envmap, envdata)`). The droplet
filter stays `envmap` only, so envdata never goes back. A second channel would not work: GTIDs the first channel
skipped count as executed.

Seed: stop the channel, `mysqldump --single-transaction --set-gtid-purged=OFF` of envdata on the droplet (after the
stop, so the dump is not older than local `@@gtid_executed`), `DROP DATABASE envdata` and load with `sql_log_bin=0`,
add the filter, `SET GLOBAL replica_exec_mode='IDEMPOTENT'`, start, then back to `STRICT`. Row counts and gtid_executed
matched the droplet afterwards. Dump kept in `F:\envdata_sync`. Local must never write envdata itself.

**Two-way since 2026-12-22 (user request).** The droplet filter is now `replicate-do-db=envmap:envmap` and
`envmap:envdata` in `/etc/mysql/mysql.conf.d/zz-envmap-replication.cnf` (live: `STOP REPLICA SQL_THREAD`,
`CHANGE REPLICATION FILTER REPLICATE_DO_DB = (envmap, envdata)`, `START REPLICA SQL_THREAD`). Test: a temporary table
created and a row inserted on each side appeared on the other (ids 2 local / 3 droplet, odd/even offsets), then dropped
on both. The collectors still write only on the droplet; a write to the same envdata row on both sides stops the
channel with a duplicate-key error (see Rules and limits). Run envdata DDL after `USE envdata`.
