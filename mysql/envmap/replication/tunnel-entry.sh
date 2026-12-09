#!/bin/sh
# envmap-tunnel entrypoint: copies the mounted key / known_hosts into place with the modes ssh demands (a key mounted
# from Windows shows 0777, which ssh refuses), then runs ssh with the arguments given to the container.
set -e
mkdir -p /root/.ssh && chmod 700 /root/.ssh
cp /run/envmap/key /root/.ssh/id_ed25519 && chmod 600 /root/.ssh/id_ed25519
cp /run/envmap/known_hosts /root/.ssh/known_hosts && chmod 644 /root/.ssh/known_hosts
exec ssh "$@"
