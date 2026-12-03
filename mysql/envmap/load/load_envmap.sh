#!/usr/bin/env bash
# envmap/load/load_envmap.sh: run as root on the MySQL host, after export_envionx.sh and build.cmd.
#   load_envmap.sh [DIR] [DB]      (default /var/lib/mysql-files/envmap, envmap)
# DIR must be inside secure_file_priv. Loads the three small tables (load_envmap.sql), then Lake_Shape in
# 50,000-row parts (one autocommitted LOAD DATA each), then prints row counts next to source_counts.tsv.
# The Lake_Shape triggers (script02_Proc.sql) fill the Lake_Shape_index cache row by row during the load; the last
# lines compare its count with Lake_Shape (if they differ: CALL sp_lake_shape_index_fill(NULL)).
# MYSQL can name another client, e.g. MYSQL="docker exec -i mysql-local mysql -uroot" for a local trial.
set -euo pipefail
DIR="${1:-/var/lib/mysql-files/envmap}"
DB="${2:-envmap}"
MYSQL="${MYSQL:-mysql}"
HERE="$(cd "$(dirname "$0")" && pwd)"

$MYSQL "$DB" < "$HERE/load_envmap.sql"

cd "$DIR"
rm -f Lake_Shape.part.*
split -l 50000 -d -a 3 Lake_Shape.tsv Lake_Shape.part.
for p in Lake_Shape.part.*; do
    echo "$(date -u +%H:%M:%S) $p"
    $MYSQL "$DB" -e "SET SESSION sql_log_bin = 0;
      LOAD DATA INFILE '$DIR/$p' INTO TABLE Lake_Shape
        CHARACTER SET ascii FIELDS TERMINATED BY '\t' LINES TERMINATED BY '\n'
        (lake_id, Lake_Shape_id, @shape, Lake_Shape_type, Lake_Shape_stamp)
        SET Lake_Shape_shape = ST_GeomFromWKB(UNHEX(@shape), 4326, 'axis-order=long-lat');"
done
rm -f Lake_Shape.part.*

echo "source:"; cat source_counts.tsv
echo "envmap:"
$MYSQL -N "$DB" -e "SELECT 'Lake_Shape', COUNT(*) FROM Lake_Shape UNION ALL SELECT 'lake_dam', COUNT(*) FROM lake_dam
  UNION ALL SELECT 'lake_waterfall', COUNT(*) FROM lake_waterfall UNION ALL SELECT 'lake_map', COUNT(*) FROM lake_map
  UNION ALL SELECT 'Lake_Shape_index', COUNT(*) FROM Lake_Shape_index"
