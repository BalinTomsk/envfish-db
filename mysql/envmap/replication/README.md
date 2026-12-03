# envmap two-way replication (droplet <-> local mysql-local)

Set up 2026-12-03. Both copies of `envmap` replicate to each other; nothing else does.

| | droplet (debian-mysql) | local (CTRL, Docker `mysql-local`) |
|---|---|---|
| MySQL | 8.4.13 | 8.0.46 |
| server_id | 1 | 2 |
| GTID | `gtid_mode=ON`, `enforce_gtid_consistency=ON` | same |
| auto-increment | increment 2, offset 1 (odd ids) | increment 2, offset 2 (even ids) |
| replication channel | `envmap`, source = local | `envmap`, source = droplet |
| channel filter | `REPLICATE_DO_DB = (envmap)` | same |

All settings are `SET PERSIST`, so they survive restarts (stored in each datadir's `mysqld-auto.cnf`).

## The link: `envmap-tunnel`

MySQL on the droplet listens on 127.0.0.1 / the private network only, and the local MySQL is inside Docker on CTRL,
so the two never connect directly. One SSH connection carries both directions:

- container `envmap-tunnel` (image `envmap-tunnel:1`, `Dockerfile.tunnel` + `tunnel-entry.sh` here), run with
  `--network container:mysql-local`: its forwards live in mysql-local's own 127.0.0.1, nothing is opened on CTRL;
- `-L 127.0.0.1:3407:127.0.0.1:3306`: local MySQL reaches the droplet's MySQL at 127.0.0.1:3407;
- `-R 127.0.0.1:3407:127.0.0.1:3306`: the droplet's MySQL reaches local MySQL at its own 127.0.0.1:3407;
- droplet user `envmaptunnel` (no shell); its key may only listen on 127.0.0.1:3407 and connect to 127.0.0.1:3306
  (`restrict,port-forwarding,permitlisten,permitopen` in `/home/envmaptunnel/.ssh/authorized_keys`);
- key, known_hosts and the replication password: `J:\envionx\fishfind\secrets\envmap_tunnel_ed25519`,
  `envmap_tunnel_known_hosts`, `envmap-replication.txt` (never in this repo).

Start it again (e.g. after recreating mysql-local, whose network it shares) - Git Bash, `MSYS_NO_PATHCONV=1`:

```
docker rm -f envmap-tunnel
docker run -d --name envmap-tunnel --restart unless-stopped --network container:mysql-local \
  -v /mnt/j/envionx/fishfind/secrets/envmap_tunnel_ed25519:/run/envmap/key:ro \
  -v /mnt/j/envionx/fishfind/secrets/envmap_tunnel_known_hosts:/run/envmap/known_hosts:ro \
  envmap-tunnel:1 -N -o BatchMode=yes -o StrictHostKeyChecking=yes -o ServerAliveInterval=30 \
  -o ServerAliveCountMax=3 -o ExitOnForwardFailure=yes \
  -L 127.0.0.1:3407:127.0.0.1:3306 -R 127.0.0.1:3407:127.0.0.1:3306 envmaptunnel@201.79.60.49
```

When the tunnel is down both channels show `Replica_IO_Running: Connecting` and catch up by themselves once it is back
(the sources keep their binlogs: droplet 2 days, local 30 days).

## Users

`repl_envmap@127.0.0.1` on both servers: `REPLICATION SLAVE` only, `REQUIRE SSL`; the channels use `SOURCE_SSL = 1`.

## Channels

Started from the sources' binlog positions at setup time (`SOURCE_AUTO_POSITION = 0`): both copies were already
identical, loaded from the same export with the binlog off, so nothing older may be replayed. GTID still stops a
change from looping back: a server skips a transaction whose GTID it has already executed (its own, coming back).

```
CHANGE REPLICATION SOURCE TO SOURCE_HOST = '127.0.0.1', SOURCE_PORT = 3407, SOURCE_USER = 'repl_envmap',
    SOURCE_PASSWORD = '<secrets>', SOURCE_SSL = 1, SOURCE_LOG_FILE = '<file>', SOURCE_LOG_POS = <pos>
    FOR CHANNEL 'envmap';
CHANGE REPLICATION FILTER REPLICATE_DO_DB = (envmap) FOR CHANNEL 'envmap';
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
  `load/load_envmap.sh` does that for the first load of an empty database only; a reload with replication running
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
