"""envmap/load/barrier_angle.py: bar_deg (map symbol rotation) of dams and waterfalls, computed from envmap's shapes.

Group D (2026-12-07): shapes live only in envmap, so the MSSQL function dbo.fn_lake_barrier_map that used to compute
bar_deg (MySQL has no ShortestLineTo) is ported here, step by step:
  1. candidate shapes: the barrier's water body, Lake_Shape_type 1 or 2, LineString / MultiLineString / Polygon /
     MultiPolygon (a collection is not a candidate, as in MSSQL). Type 1 (river centre line) wins over type 2 (outline);
     within a type the nearest shape wins.
  2. that shape is clipped to 1 km around the point (geodesic in MSSQL; here a local equirectangular metre grid with the
     WGS 84 radii of curvature, exact to ~1e-4 within 1 km). Nothing within 1 km: bar_deg NULL.
  3. the clip goes back to lon/lat (planar from here on, like MSSQL's geometry), a polygon becomes its boundary, the
     nearest point q on it is found (the barrier point itself when it lies on the line), the line is cut to 0.0005 deg
     around q, and the piece nearest q (of the first 8) gives the direction (end - start), dx scaled by cos(lat).
  4. bar_deg = round(-(atan2(dy, dx) in degrees + 90 for a line, + 0 for an outline)) folded into 0..179: across a
     river, along a shore. Round half away from zero, as T-SQL ROUND.

Library: angle(lat, lon, shapes) -> (kind, bar_deg); shapes = [(Lake_Shape_type, shapely geometry in lon/lat)].
CLI (reads envmap; writes files only):
  python -I barrier_angle.py --compare [--province ST | --lakes FILE] [--out DIR]
      compares the computed values with envmap's stored bar_deg; writes summary.txt and diffs.tsv.
  python -I barrier_angle.py --update ENVMAP_WRITE_bar_deg_<x>.sql [--province ST | --lakes FILE]
      writes the MySQL script that sets the values that differ. Run it after every shape / barrier load
      (--province) and after merges (--lakes, the survivors). --target docker:<name>[/<db>] reads a local container.
"""
import argparse, math, os, sys
from collections import defaultdict

import shapely
from shapely.geometry import Point
from shapely.ops import nearest_points

A = 6378137.0
E2 = 6.69437999014e-3
CANDIDATE_TYPES = {'LineString', 'MultiLineString', 'Polygon', 'MultiPolygon'}


def _grid(lat):
  """Metres per degree of longitude and latitude at lat (WGS 84)."""
  s = math.sin(math.radians(lat))
  w = math.sqrt(1 - E2 * s * s)
  n = A / w                       # prime vertical radius
  m = A * (1 - E2) / w ** 3       # meridional radius
  return n * math.cos(math.radians(lat)) * math.pi / 180, m * math.pi / 180


def _round_away(x):
  return int(math.floor(abs(x) + 0.5)) * (1 if x >= 0 else -1)


def angle(lat, lon, shapes):
  """(kind, bar_deg) for a barrier at lat/lon; kind 'line' / 'outline' / None, bar_deg 0..179 or None."""
  cands = [(t, g) for t, g in shapes if t in (1, 2) and g is not None and not g.is_empty and g.geom_type in CANDIDATE_TYPES]
  if not cands:
    return None, None
  kx, ky = _grid(lat)
  to_m = lambda xy: (xy - (lon, lat)) * (kx, ky)
  to_deg = lambda xy: xy / (kx, ky) + (lon, lat)
  near = shapely.box(lon - 0.05 * 111320 / kx, lat - 0.05, lon + 0.05 * 111320 / kx, lat + 0.05)

  def dist(g):
    c = shapely.clip_by_rect(g, *near.bounds)
    if c.is_empty:            # beyond ~5 km: coarse distance is enough for the order
      return 5000 + Point(lon, lat).distance(g) * ky
    return shapely.transform(c, to_m).distance(Point(0, 0))

  best = min(cands, key=lambda c: (c[0], dist(c[1])))
  kind = 'line' if best[0] == 1 else 'outline'

  local = shapely.transform(shapely.clip_by_rect(best[1], *near.bounds), to_m)
  clip = local.intersection(Point(0, 0).buffer(1000, quad_segs=32))
  if clip.is_empty:
    return kind, None
  geo = shapely.make_valid(shapely.transform(clip, to_deg))
  polys = [p for p in getattr(geo, 'geoms', [geo]) if p.geom_type in ('Polygon', 'MultiPolygon')]
  if polys:                   # STDimension() = 2 -> boundary
    ln = shapely.union_all([p.boundary for p in polys])
  else:
    ln = geo
  if ln.is_empty:
    return kind, None
  p = Point(lon, lat)
  q = p if ln.distance(p) == 0 else nearest_points(ln, p)[0]
  pc = ln.intersection(q.buffer(0.0005))
  # GEOS cuts a closed ring at its start point; SQL Server keeps the piece through it whole. Join pieces that touch.
  if pc.geom_type == 'MultiLineString':
    pc = shapely.line_merge(pc)
  pieces = [g for g in getattr(pc, 'geoms', [pc]) if not g.is_empty][:8]
  if not pieces:
    return kind, None
  seg = min(pieces, key=lambda g: g.distance(q))
  coords = list(seg.coords) if seg.geom_type == 'LineString' else (
    list(seg.geoms[0].coords) if seg.geom_type == 'MultiLineString' else [])
  if len(coords) < 2:
    return kind, None
  dx = (coords[-1][0] - coords[0][0]) * math.cos(math.radians(lat))
  dy = coords[-1][1] - coords[0][1]
  if abs(dx) < 1e-12 and abs(dy) < 1e-12:
    return kind, None
  r = _round_away(-(math.degrees(math.atan2(dy, dx)) + (90 if kind == 'line' else 0)))
  return kind, ((r % 180) + 180) % 180


# ------------------------------------------------------------------------------------------------------------ CLI

def _runner(target):
  """A function (sql, path) that writes the tab-separated rows of a read query to path."""
  if target.startswith('docker:'):
    import subprocess
    name, _, db = target.split(':', 1)[1].partition('/')

    def run(sql, path):
      r = subprocess.run(['docker', 'exec', '-i', name, 'mysql', '-uroot', '-N', '-B', '--raw', db or 'envmap'],
                         input=sql, capture_output=True, text=True)
      if r.returncode:
        sys.exit(r.stderr)
      open(path, 'w', encoding='utf-8').write(r.stdout)
    return run
  sys.path.insert(0, r'J:\envionx\fishfind\envmap_sync')
  import compare_export as ce
  return ce.ssh_mysql


def _where(province, lakes):
  w = ['lake_id IS NOT NULL']
  if province:
    w.append(f"province = '{province.upper()}'")
  if lakes:
    w.append('lake_id IN (' + ','.join(f"'{x}'" for x in lakes) + ')')
  return ' AND '.join(w)


def _fetch(run, cache, province=None, lakes=None):
  os.makedirs(cache, exist_ok=True)
  bar = os.path.join(cache, 'barriers.tsv')
  shp = os.path.join(cache, 'shapes.tsv')
  w = _where(province, lakes)
  if not os.path.exists(bar):
    run(f"SELECT 'dam', lake_dam_id, lake_id, lat, lon, COALESCE(bar_deg, -1) FROM lake_dam WHERE {w} "
        f"UNION ALL SELECT 'waterfall', lake_waterfall_id, lake_id, lat, lon, COALESCE(bar_deg, -1) FROM lake_waterfall WHERE {w}",
        bar)
  if not os.path.exists(shp):
    run("SELECT s.lake_id, s.Lake_Shape_type, HEX(ST_AsBinary(s.Lake_Shape_shape, 'axis-order=long-lat')) "
        f"FROM Lake_Shape s JOIN (SELECT lake_id FROM lake_dam WHERE {w} UNION "
        f"SELECT lake_id FROM lake_waterfall WHERE {w}) b ON b.lake_id = s.lake_id "
        "WHERE s.Lake_Shape_type IN (1, 2)", shp)
  return bar, shp


def _work(args):
  shapes_hex, rows = args
  shapes = [(t, shapely.from_wkb(bytes.fromhex(h))) for t, h in shapes_hex]
  return [(r, angle(r[3], r[4], shapes)) for r in rows]


def _compute(bar, shp, workers):
  from multiprocessing import Pool
  by_lake = defaultdict(list)
  for line in open(bar, encoding='utf-8'):
    if line.strip():
      k, i, lake, la, lo, d = line.rstrip('\n').split('\t')
      by_lake[lake.lower()].append((k, i.lower(), lake.lower(), float(la), float(lo), int(d)))
  shapes = defaultdict(list)
  for line in open(shp, encoding='utf-8'):
    if line.strip():
      lake, t, h = line.rstrip('\n').split('\t')
      shapes[lake.lower()].append((int(t), h))
  jobs = [(shapes.get(l, []), rows) for l, rows in by_lake.items()]
  jobs.sort(key=lambda j: -sum(len(h) for _, h in j[0]))
  res = []
  with Pool(workers) as pool:
    for part in pool.imap_unordered(_work, jobs, chunksize=4):
      res.extend(part)
  return res


def compare(res, out):
  n = len(res)
  same = near1 = near2 = worse = null_both = only_old = only_new = 0
  diffs = []
  for r, (kind, new) in res:
    old = None if r[5] < 0 else r[5]
    if old is None and new is None:
      null_both += 1
    elif old is None or new is None:
      only_old += old is not None
      only_new += new is not None
      diffs.append((r, kind, new, None))
    else:
      d = abs(old - new) % 180
      d = min(d, 180 - d)
      if d == 0:
        same += 1
      elif d <= 1:
        near1 += 1
      elif d <= 2:
        near2 += 1
      else:
        worse += 1
      if d:
        diffs.append((r, kind, new, d))
  both = same + near1 + near2 + worse
  os.makedirs(out, exist_ok=True)
  lines = [f'barriers compared: {n:,} (envmap bar_deg present on {n - null_both - only_new:,})',
           f'both NULL: {null_both:,}   NULL only in envmap: {only_new:,}   NULL only in the port: {only_old:,}',
           f'both set: {both:,}   identical {same:,} ({same / max(both, 1):.2%})   1 deg {near1:,}   2 deg {near2:,}   '
           f'more than 2 deg {worse:,} ({worse / max(both, 1):.2%})']
  open(os.path.join(out, 'summary.txt'), 'w', encoding='utf-8').write('\n'.join(lines) + '\n')
  with open(os.path.join(out, 'diffs.tsv'), 'w', encoding='utf-8') as f:
    f.write('barrier\tid\tlake_id\tlat\tlon\tenvmap\tport\tkind\tdiff\n')
    for r, kind, new, d in sorted(diffs, key=lambda x: -(x[3] if x[3] is not None else 999)):
      f.write('\t'.join(map(str, (r[0], r[1], r[2], r[3], r[4], '' if r[5] < 0 else r[5], '' if new is None else new,
                                  kind or '', '' if d is None else d))) + '\n')
  print('\n'.join(lines))


def update_script(res, path, label):
  """ENVMAP_WRITE_bar_deg_<label>.sql: sets bar_deg where the computed value differs (NULL-safe). Stamps are not moved:
  bar_deg is derived from the shapes, like Lake_Shape_index."""
  import datetime
  ch = defaultdict(list)
  for r, (kind, new) in res:
    old = None if r[5] < 0 else r[5]
    if old != new:
      ch[r[0]].append((r[1], new))
  parts = []
  for barrier, table in (('dam', 'lake_dam'), ('waterfall', 'lake_waterfall')):
    rows = ch.get(barrier, [])
    for k in range(0, len(rows), 1000):
      vals = ',\n'.join(f"ROW('{i}', {'NULL' if d is None else d})" for i, d in rows[k:k + 1000])
      parts.append(f"UPDATE {table} t JOIN (VALUES\n{vals}) AS v (id, deg) ON v.id = t.{table}_id\n"
                   f"   SET t.bar_deg = v.deg WHERE NOT (t.bar_deg <=> v.deg);\n")
  n = sum(len(v) for v in ch.values())
  t = f"""-- {os.path.basename(path)} -- generated {datetime.date.today().isoformat()} by envfish-db/mysql/envmap/load/barrier_angle.py
-- --update ({label}): {len(res):,} linked barriers computed from envmap's shapes, {n:,} bar_deg values change
-- (dams {len(ch.get('dam', [])):,}, waterfalls {len(ch.get('waterfall', [])):,}). Re-running changes nothing.
-- Run:  ssh <droplet> mysql --default-character-set=utf8mb4 envmap < {os.path.basename(path)}
SET NAMES utf8mb4;
START TRANSACTION;
{''.join(parts)}COMMIT;
SELECT '{label}' AS scope, {n} AS planned_changes;
"""
  with open(path, 'w', encoding='utf-8', newline='\n') as f:
    f.write(t)
  print(f'{path}: {n:,} changes of {len(res):,} barriers')


if __name__ == '__main__':
  import shutil, tempfile
  ap = argparse.ArgumentParser()
  ap.add_argument('--compare', action='store_true', help='compare with stored bar_deg, write summary.txt / diffs.tsv')
  ap.add_argument('--update', metavar='FILE', help='write the MySQL script that sets the changed bar_deg values')
  ap.add_argument('--province', help='only barriers of this province / state')
  ap.add_argument('--lakes', metavar='FILE', help='only barriers of these water bodies (one id per line)')
  ap.add_argument('--target', default='ssh', help='ssh (droplet, default) or docker:<container>[/<db>]')
  ap.add_argument('--cache', help='keep the fetched rows here (default: a temporary folder, removed)')
  ap.add_argument('--out', default=r'F:\envionx\data\mssql_groupD\bar_compare')
  ap.add_argument('--workers', type=int, default=max(1, (os.cpu_count() or 2) - 2))
  a = ap.parse_args()
  if not a.compare and not a.update:
    ap.error('give --compare and/or --update FILE')
  lakes = [l.strip().lower() for l in open(a.lakes, encoding='utf-8') if l.strip()] if a.lakes else None
  cache = a.cache or tempfile.mkdtemp(prefix='bar_')
  try:
    res = _compute(*_fetch(_runner(a.target), cache, a.province, lakes), a.workers)
    if a.compare:
      compare(res, a.out)
    if a.update:
      update_script(res, a.update, a.province or (f'{len(lakes)} water bodies' if lakes else 'all'))
  finally:
    if not a.cache:
      shutil.rmtree(cache, ignore_errors=True)
