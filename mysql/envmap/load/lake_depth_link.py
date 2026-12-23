"""envmap/load/lake_depth_link.py: fills lake_depth.lake_id of a source without lake names (LIOBATH, Ontario) by place.

    set MYSQL_PWD=<mysql-local root password>
    python -I lake_depth_link.py --workdir F:\\depth\\link [--source LIOBATH] [--mysql "docker exec -i -e MYSQL_PWD mysql-local mysql -uroot"]

Reads envmap (read-only) and writes <workdir>\\ENVMAP_WRITE_lake_depth_link_<source>.sql; it changes nothing itself. Try the
script in a throwaway database, then run it on ONE envmap copy with the binary log on.

A contour is linked to a water body when
  * at least half of its length is inside exactly one outline (Lake_Shape type 2), and
  * fn_lake_depth_geojson shows it on no other water body: its first or middle vertex is in no other outline, nor
    within that function's simplification tolerance of one (it tests a simplified outline).
The second rule matters because that function hides a contour linked to another id: linking the contours of Georgian Bay to
Lake Huron would empty the bay's map. Such contours, and those without an outline, stay NULL.
Only rows with lake_id NULL are updated: re-running is safe, a link made by hand is kept. New outlines: run it again.
Needs shapely 2 and numpy.
"""
import argparse
import os
import shlex
import subprocess

import numpy as np
import shapely

BATCH = 2000


def rows(cmd, sql):
    """Runs a read-only query, yields the tab-separated rows. No ORDER BY beside a shape: ERROR 1038."""
    p = subprocess.Popen(cmd + ['-N', '-B', '--quick', 'envmap'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write('SET SESSION TRANSACTION READ ONLY;\n' + sql + '\n')
    p.stdin.close()
    for line in p.stdout:
        yield line.rstrip('\r\n').split('\t')
    if p.wait():
        raise SystemExit('mysql failed (exit %d)' % p.returncode)


def geoms(hexes):
    return shapely.from_wkb(np.array([bytes.fromhex(h) for h in hexes], dtype=object))


def link(lines, outlines):
    """Index of the owning outline per line, -1 = not linked."""
    bad = ~shapely.is_valid(outlines)
    outlines = np.where(bad, shapely.make_valid(outlines), outlines)
    shapely.prepare(outlines)
    li, oi = shapely.STRtree(outlines).query(lines)
    first = shapely.get_geometry(lines, 0)
    middle = shapely.get_point(first, shapely.get_num_points(first) // 2)
    x0, y0, x1, y1 = shapely.bounds(outlines).T
    tol = np.maximum(.0001, np.maximum(x1 - x0, y1 - y0) / 1000)       # as fn_lake_depth_geojson
    shown = (shapely.dwithin(outlines[oi], shapely.get_point(first, 0)[li], tol[oi])
             | shapely.dwithin(outlines[oi], middle[li], tol[oi]))
    inside = shapely.covers(outlines[oi], lines[li]).astype(float)
    part = np.where((inside == 0) & shapely.intersects(outlines[oi], lines[li]))[0]
    inside[part] = (shapely.length(shapely.intersection(outlines[oi[part]], lines[li[part]]))
                    / np.maximum(shapely.length(lines[li[part]]), 1e-12))
    good = inside >= .5
    single = np.bincount(li[good], minlength=len(lines)) == 1
    owner = np.full(len(lines), -1)
    m = good & single[li]
    owner[li[m]] = oi[m]
    owner[li[shown & (owner[li] != oi)]] = -1
    return owner


def main():
    a = argparse.ArgumentParser()
    a.add_argument('--workdir', required=True)
    a.add_argument('--source', default='LIOBATH')
    a.add_argument('--mysql', default='docker exec -i -e MYSQL_PWD mysql-local mysql -uroot')
    a = a.parse_args()
    if not a.source.isalnum():
        raise SystemExit('--source: letters and digits only')
    cmd = shlex.split(a.mysql)
    ids, hexes = zip(*rows(cmd, "SELECT lake_depth_id, HEX(ST_AsWKB(depth_shape, 'axis-order=long-lat')) FROM lake_depth "
                                "WHERE depth_source = '%s' AND depth_kind = 'line';" % a.source))
    ids, lines = np.array(ids, dtype=int), geoms(hexes)
    # the small index first: only the outlines whose rectangle meets a contour are read
    x0, y0, x1, y1 = shapely.total_bounds(lines)
    box = 'POLYGON((%(a)f %(b)f, %(c)f %(b)f, %(c)f %(d)f, %(a)f %(d)f, %(a)f %(b)f))' % {'a': x0, 'b': y0, 'c': x1, 'd': y1}
    sid, env = zip(*rows(cmd, "SELECT Lake_Shape_id, HEX(ST_AsWKB(env)) FROM Lake_Shape_index WHERE Lake_Shape_type = 2 "
                              "AND MBRIntersects(env, ST_GeomFromText('%s', 0));" % box))
    near = np.unique(shapely.STRtree(lines).query(geoms(env))[0])
    lake, hexes = zip(*rows(cmd, "SELECT LOWER(lake_id), HEX(ST_AsWKB(Lake_Shape_shape, 'axis-order=long-lat')) FROM Lake_Shape "
                                 "WHERE Lake_Shape_id IN (%s);" % ','.join(sid[i] for i in near)))
    owner = link(lines, geoms(hexes))
    path = os.path.join(a.workdir, 'ENVMAP_WRITE_lake_depth_link_%s.sql' % a.source.lower())
    write(path, a.source, ids, owner, lake)
    print('%s: %d contours, %d linked to %d water bodies, %d left NULL'
          % (path, len(ids), (owner >= 0).sum(), len(np.unique(owner[owner >= 0])), (owner < 0).sum()))


def write(path, source, ids, owner, lake):
    by = {}
    for i in np.where(owner >= 0)[0]:
        by.setdefault(lake[owner[i]], []).append(int(ids[i]))
    with open(path, 'w', encoding='ascii', newline='\n') as f:
        f.write('-- lake_depth.lake_id of %s: generated by envmap/load/lake_depth_link.py. Only NULL rows are changed.\n'
                '-- MINIMAL: the row image leaves the shapes out of the binary log.\n'
                'SET SESSION binlog_row_image = MINIMAL;\n' % source)
        for lake_id in sorted(by):
            for k in range(0, len(by[lake_id]), BATCH):
                f.write("UPDATE lake_depth SET lake_id = '%s' WHERE lake_id IS NULL AND depth_source = '%s' AND lake_depth_id IN (%s);\n"
                        % (lake_id, source, ','.join(map(str, sorted(by[lake_id])[k:k + BATCH]))))
        f.write("SELECT COUNT(*) AS contours, COUNT(lake_id) AS linked, COUNT(DISTINCT lake_id) AS lakes FROM lake_depth "
                "WHERE depth_source = '%s';\n" % source)


if __name__ == '__main__':
    main()
