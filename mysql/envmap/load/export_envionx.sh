#!/usr/bin/env bash
# envmap/load/export_envionx.sh: exports the 4 map tables from MSSQL envionx (CTRL) to tab-separated files
# that load_envmap.sql reads with LOAD DATA INFILE. Run in Git Bash on CTRL:
#   export_envionx.sh [OUT_DIR]        (default F:/envmap_export; data stays on drive F)
# Reads only. Encoding, chosen so no value can break a tab/newline-separated line:
#   * GUID          -> lower-case 36-char text (as envdata)
#   * any text      -> 'x' + hex of its UTF-16LE bytes, decoded in MySQL with CONVERT(UNHEX(..) USING utf16le);
#                      the 'x' keeps an empty string from becoming an empty bcp field
#   * binary / WKB  -> hex (geography.STAsBinary(): x = longitude, loaded with axis-order=long-lat)
#   * float         -> style 3 (17 digits, round-trips); datetime2 -> style 121
#   * NULL          -> \N (LOAD DATA's NULL)
set -euo pipefail
OUT="${1:-F:/envmap_export}"
SRV="${MSSQL_SERVER:-.}"
DB="${MSSQL_DB:-envionx}"
mkdir -p "$OUT"

G() { echo "ISNULL(LOWER(CAST($1 AS char(36))), '\\N')"; }
T() { echo "ISNULL('x' + CONVERT(varchar(max), CAST(CAST($1 AS nvarchar(max)) AS varbinary(max)), 2), '\\N')"; }
B() { echo "ISNULL(CONVERT(varchar(max), $1, 2), '\\N')"; }
F() { echo "ISNULL(CONVERT(varchar(30), $1, 3), '\\N')"; }
I() { echo "ISNULL(CAST($1 AS varchar(12)), '\\N')"; }
D() { echo "CONVERT(varchar(27), $1, 121)"; }

point_query() {   # $1 = lake_dam | lake_waterfall, $2 = dam | waterfall (fn_lake_barrier_map.barrier)
    local t=$1
    echo "SELECT $(G ${t}_id), $(G lake_id), $(T ${t}_name), $(T ${t}_type), $(T CGNDB), $(G chn_feature_id),
                 $(T cabd_id), $(F lat), $(F lon), $(T province), $(T link_method), $(I link_distance_m), $(D ${t}_stamp),
                 $(I m.bar_deg)
          FROM dbo.$t t OUTER APPLY (SELECT bar_deg FROM dbo.fn_lake_barrier_map(t.lake_id)
                                     WHERE id = t.${t}_id AND barrier = '$2') m ORDER BY ${t}_id"
}

export_q() {      # $1 = file, $2 = query
    local q
    q=$(echo "$2" | tr '\n' ' ')
    bcp "$q" queryout "$OUT/$1" -S "$SRV" -d "$DB" -T -c -t 0x09 -r 0x0a -a 65535 > "$OUT/$1.bcp.log"
    tail -n 3 "$OUT/$1.bcp.log"
}

export_q lake_dam.tsv       "$(point_query lake_dam dam)"
export_q lake_waterfall.tsv "$(point_query lake_waterfall waterfall)"
export_q lake_map.tsv "SELECT $(I lake_map_id), $(G lake_map_ownerid), $(B lake_map_pic), $(T lake_map_source),
       $(T lake_map_author), $(T lake_map_link), $(T lake_map_label), $(T lake_map_location), $(F lake_map_lat),
       $(F lake_map_lon), $(I lake_map_type), $(I lake_map_kind), $(T lake_map_tag), $(B lake_map_hash),
       $(D lake_map_stamp) FROM dbo.lake_map ORDER BY lake_map_id"
export_q Lake_Shape.tsv "SELECT $(G lake_id), $(I Lake_Shape_id), CONVERT(varchar(max), Lake_Shape_shape.STAsBinary(), 2),
       $(I Lake_Shape_type), $(D Lake_Shape_stamp) FROM dbo.Lake_Shape ORDER BY lake_id, Lake_Shape_id"

# Row counts for the verification step (compare with SELECT COUNT(*) in envmap after the load).
sqlcmd -S "$SRV" -E -d "$DB" -h -1 -W -Q "SET NOCOUNT ON;
  SELECT 'Lake_Shape', COUNT(*) FROM dbo.Lake_Shape UNION ALL SELECT 'lake_dam', COUNT(*) FROM dbo.lake_dam
  UNION ALL SELECT 'lake_waterfall', COUNT(*) FROM dbo.lake_waterfall UNION ALL SELECT 'lake_map', COUNT(*) FROM dbo.lake_map" \
  | tr -s ' ' '\t' > "$OUT/source_counts.tsv"
cat "$OUT/source_counts.tsv"
wc -l "$OUT"/*.tsv
