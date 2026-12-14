"""envmap/load/park_load.py: park and protected-area boundaries of the US and Canada -> MySQL script for envmap.park.

  python -I park_load.py padus --state MT [--state ID ...] [--workdir F:\\parks] [--simplify DEG] [--db envmap]
                               [--apply docker:mysql-local]
  python -I park_load.py cpcad [--province ON ...] [--marine] [--workdir F:\\parks] [--simplify DEG] [--db envmap]
                               [--apply docker:mysql-local]

Sources (public ArcGIS REST layers, read as GeoJSON in WGS 84 with outSR=4326, paged; every page is kept in
<workdir>\\<source>\\pages so a rerun reads the disk; delete the folder to fetch again):
  padus  USGS PAD-US 4.1, layer PADUS4_1Fee (public and conservation land by owner parcel)
         https://edits.nationalmap.gov/arcgis/rest/services/PAD-US/PAD_US_4_1/MapServer/0
         Parcels of one park are merged into one row: same state, Unit_Nm, Des_Tp and Mang_Name. The row's
         park_source_id is <ST>:<sha1 of that key, 16 hex>, stable across reloads, so a reload updates the row.
         park_type = Des_Tp decoded ('National Park'); park_level from Mang_Type (FED federal, STAT / TERR state,
         LOC / DIST local, TRIB tribal, PVT / NGO private; UNK / JNT / DESG use Own_Type the same way, else
         other); park_manager = Mang_Name decoded; park_iucn Ia..VI (others NULL); park_year = Date_Est when it is a
         year; park_area_sq_km = sum of GIS_Acres.
  cpcad  ECCC CPCAD (Canadian Protected and Conserved Areas Database), layer "Protected and conserved area"
         https://maps-cartes.ec.gc.ca/arcgis/rest/services/CWS_SCF/CPCAD/MapServer/0
         One row per ZONE_ID (park_source_id). Delisted zones (STATUS 0) are skipped; marine zones (BIOME M) only
         with --marine. park_state from LOC 1..13 (provinces / territories; marine LOC 14..20 has none);
         park_type = TYPE_E; park_level from OWNER_TYPE (3 municipal = local) else GOV_TYPE (1 federal, 2 state,
         10 tribal, 11 local, 7..9 private, others other); park_iucn from IUCN_CAT 1..7 = Ia..VI; park_year ESTYEAR,
         else QUALYEAR; park_area_sq_km = O_AREA_HA / 100; park_manager = MGMT_E.
Shapes: each part is repaired on its own (make_valid, else buffer(0)); parts sharing an edge are dissolved, because
MySQL's geographic ST_IsValid refuses a MULTIPOLYGON whose parts touch along a line.
--simplify DEG  server-side generalisation (maxAllowableOffset) and the same tolerance locally; default 0.0001 (~10 m).

Writes <workdir>\\<source>\\ENVMAP_WRITE_park_<source>_<places>.sql: upserts by (park_source, park_source_id); the
row's park_id stays. A park the source no longer has stays too (delete by park_source if ever needed).
Run it on ONE envmap copy with the binlog ON (envmap replicates); test it first in a throwaway database.
"""
import argparse
import hashlib
import json
import os
import sys
import time
import urllib.parse
import urllib.request
from collections import OrderedDict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))   # envmap_sql.py beside this file (python -I)

import shapely

from envmap_sql import Raw, SqlWriter, apply, geom_sql

PADUS = 'https://edits.nationalmap.gov/arcgis/rest/services/PAD-US/PAD_US_4_1/MapServer/0'
CPCAD = 'https://maps-cartes.ec.gc.ca/arcgis/rest/services/CWS_SCF/CPCAD/MapServer/0'
UA = 'envmap-loader/1.0 (FishFind envfish-db)'   # the PAD-US server refuses urllib's default User-Agent
PAGE = 200                       # features per request: polygons are big, smaller pages time out less

US_STATES = ('AL AK AZ AR CA CO CT DE DC FL GA HI ID IL IN IA KS KY LA ME MD MA MI MN MS MO MT NE NV NH NJ NM NY NC '
             'ND OH OK OR PA RI SC SD TN TX UT VT VA WA WV WI WY AS GU MP PR VI').split()
CA_LOC = {1: 'AB', 2: 'BC', 3: 'MB', 4: 'NB', 5: 'NL', 6: 'NT', 7: 'NS', 8: 'NU', 9: 'ON', 10: 'PE', 11: 'QC',
          12: 'SK', 13: 'YT'}
PADUS_LEVEL = {'FED': 'federal', 'STAT': 'state', 'TERR': 'state', 'LOC': 'local', 'DIST': 'local',
               'TRIB': 'tribal', 'PVT': 'private', 'NGO': 'private'}
CPCAD_GOV_LEVEL = {1: 'federal', 2: 'state', 10: 'tribal', 11: 'local', 7: 'private', 8: 'private', 9: 'private'}
IUCN = ('Ia', 'Ib', 'II', 'III', 'IV', 'V', 'VI')
COLS = ['park_country', 'park_state', 'park_states', 'park_name', 'park_type', 'park_level', 'park_manager',
        'park_iucn', 'park_year', 'park_area_sq_km', 'park_url', 'park_source', 'park_source_id', 'park_shape']


def get_json(url, params, tries=4):
    q = url + '?' + urllib.parse.urlencode(params)
    for i in range(tries):
        try:
            with urllib.request.urlopen(urllib.request.Request(q, headers={'User-Agent': UA}), timeout=300) as r:
                d = json.loads(r.read().decode('utf-8'))
            if 'error' in d:
                raise RuntimeError(d['error'])
            return d
        except Exception as e:  # network or service error: wait and retry
            if i == tries - 1:
                raise SystemExit('request failed: %s\n  %s' % (e, q[:300]))
            time.sleep(5 * (i + 1))


def domains(url):
    """field -> {code: name} of the layer's coded-value domains."""
    out = {}
    for f in get_json(url, {'f': 'json'}).get('fields', []):
        dom = f.get('domain') or {}
        if dom.get('codedValues'):
            out[f['name']] = {c['code']: c['name'] for c in dom['codedValues']}
    return out


def features(url, where, simplify, pages_dir, tag):
    """Every feature of `where`, as (properties, shapely geometry), paging in OBJECTID order."""
    os.makedirs(pages_dir, exist_ok=True)
    n = get_json(url + '/query', {'where': where, 'returnCountOnly': 'true', 'f': 'json'})['count']
    print('  %s: %d features' % (tag, n), flush=True)
    offset = 0
    while offset < n:
        cache = os.path.join(pages_dir, '%s_%06d.geojson' % (tag, offset))
        if os.path.exists(cache):
            with open(cache, encoding='utf-8') as f:
                d = json.load(f)
        else:
            params = {'where': where, 'outFields': '*', 'outSR': 4326, 'f': 'geojson', 'orderByFields': 'OBJECTID',
                      'resultOffset': offset, 'resultRecordCount': PAGE, 'returnGeometry': 'true'}
            if simplify:
                params['maxAllowableOffset'] = simplify
            d = get_json(url + '/query', params)
            with open(cache, 'w', encoding='utf-8') as f:
                json.dump(d, f)
        feats = d.get('features', [])
        if not feats:
            break
        for ft in feats:
            g = ft.get('geometry')
            yield ft.get('properties') or {}, (shapely.from_geojson(json.dumps(g)) if g else None)
        offset += len(feats)


def polygons(g):
    """The Polygon parts of any geometry (collections and multi-parts flattened, lines and points dropped)."""
    if g.geom_type == 'Polygon':
        return [g]
    if g.geom_type in ('MultiPolygon', 'GeometryCollection'):
        return [q for p in g.geoms for q in polygons(p)]
    return []


def polygonal(g, simplify):
    """Valid POLYGON / MULTIPOLYGON or None."""
    if g is None or g.is_empty:
        return None
    out = []
    for p in polygons(g):                     # repair part by part: make_valid refuses a mixed collection
        if simplify:
            p = shapely.simplify(p, simplify, preserve_topology=True)
        if not p.is_valid:
            try:
                p = shapely.make_valid(p)
            except shapely.errors.GEOSException:
                p = p.buffer(0)
        out += polygons(p)
    out = [p for p in out if not p.is_empty and p.area > 0]
    if len(out) > 1:
        # parts that share an edge or overlap are one area: dissolve them (on a 1 cm grid, so near-touching edges
        # meet); MySQL's geographic ST_IsValid refuses a MULTIPOLYGON whose parts touch along a line
        out = polygons(shapely.union_all(out, grid_size=1e-7))
    if not out:
        return None
    return out[0] if len(out) == 1 else shapely.MultiPolygon(out)


def year(v):
    try:
        y = int(str(v).strip()[:4])
    except (TypeError, ValueError):
        return None
    return y if 1800 <= y <= 2100 else None


def cut(v, n):
    return None if v in (None, '') else str(v).strip()[:n] or None


def padus_level(p):
    """Level from the manager type; an unknown or joint manager falls back to the owner type."""
    t = p.get('Mang_Type')
    if t in (None, '', 'UNK', 'DESG', 'JNT'):
        t = p.get('Own_Type') or t
    return PADUS_LEVEL.get(t, 'other')


def load_padus(states, simplify, pages_dir, w):
    dom = domains(PADUS)
    des, mang = dom.get('Des_Tp', {}), dom.get('Mang_Name', {})
    for st in states:
        groups = OrderedDict()
        for p, g in features(PADUS, "State_Nm = '%s'" % st, simplify, pages_dir, 'padus_' + st):
            name = cut(p.get('Unit_Nm'), 255)
            g = polygonal(g, simplify)
            if not name or g is None:
                continue
            key = (st, name, p.get('Des_Tp') or '', p.get('Mang_Name') or '')
            grp = groups.setdefault(key, {'parts': [], 'acres': 0.0, 'p': p, 'year': None})
            grp['parts'].append(g)
            grp['acres'] += float(p.get('GIS_Acres') or 0)
            grp['year'] = grp['year'] or year(p.get('Date_Est'))
        for (st_, name, dtp, mname), grp in groups.items():
            p = grp['p']
            g = grp['parts'][0] if len(grp['parts']) == 1 else polygonal(shapely.MultiPolygon(
                [q for part in grp['parts'] for q in polygons(part)]), 0)
            if g is None:
                continue
            sid = st_ + ':' + hashlib.sha1('|'.join((st_, name, dtp, mname)).encode('utf-8')).hexdigest()[:16]
            iucn = p.get('IUCN_Cat')
            w.add({'park_country': 'US', 'park_state': st_, 'park_states': None, 'park_name': name,
                   'park_type': cut(des.get(dtp, dtp), 100), 'park_level': padus_level(p),
                   'park_manager': cut(mang.get(mname, mname), 255), 'park_iucn': iucn if iucn in IUCN else None,
                   'park_year': grp['year'], 'park_area_sq_km': round(grp['acres'] * 0.00404685642, 4) or None,
                   'park_url': None, 'park_source': 'PADUS', 'park_source_id': sid, 'park_shape': Raw(geom_sql(g))})
        print('  %s: %d parks' % (st, len(groups)), flush=True)


def load_cpcad(provinces, marine, simplify, pages_dir, w):
    locs = [k for k, v in CA_LOC.items() if v in provinces] if provinces else list(CA_LOC)
    if marine and not provinces:
        locs += list(range(14, 21))
    for loc in locs:
        where = 'LOC = %d AND STATUS <> 0' % loc + ('' if marine else " AND BIOME = 'T'")
        n = 0
        for p, g in features(CPCAD, where, simplify, pages_dir, 'cpcad_%02d' % loc):
            g = polygonal(g, simplify)
            name = cut(p.get('NAME_E') or p.get('NAME_F'), 255)
            if g is None or not name or p.get('ZONE_ID') is None:
                continue
            level = 'local' if p.get('OWNER_TYPE') == 3 else CPCAD_GOV_LEVEL.get(p.get('GOV_TYPE'), 'other')
            iucn = p.get('IUCN_CAT')
            area = p.get('O_AREA_HA')
            w.add({'park_country': 'CA', 'park_state': CA_LOC.get(loc), 'park_states': None, 'park_name': name,
                   'park_type': cut(p.get('TYPE_E'), 100), 'park_level': level,
                   'park_manager': cut(p.get('MGMT_E'), 255),
                   'park_iucn': IUCN[iucn - 1] if isinstance(iucn, int) and 1 <= iucn <= 7 else None,
                   'park_year': year(p.get('ESTYEAR')) or year(p.get('QUALYEAR')),
                   'park_area_sq_km': round(float(area) / 100, 4) if area not in (None, '') else None,
                   'park_url': None, 'park_source': 'CPCAD', 'park_source_id': str(int(p['ZONE_ID'])),
                   'park_shape': Raw(geom_sql(g))})
            n += 1
        print('  LOC %d (%s): %d zones' % (loc, CA_LOC.get(loc, 'marine'), n), flush=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('source', choices=('padus', 'cpcad'))
    ap.add_argument('--state', action='append', default=[], help='padus: state code, repeatable; ALL = every state')
    ap.add_argument('--province', action='append', default=[], help='cpcad: province code, repeatable (default all)')
    ap.add_argument('--marine', action='store_true', help='cpcad: also marine zones')
    ap.add_argument('--simplify', type=float, default=0.0001)
    ap.add_argument('--workdir', default=r'F:\parks')
    ap.add_argument('--db', default='envmap')
    ap.add_argument('--apply', metavar='docker:<container>')
    a = ap.parse_args()

    d = os.path.join(a.workdir, a.source)
    if a.source == 'padus':
        states = US_STATES if [s.upper() for s in a.state] == ['ALL'] else [s.upper() for s in a.state]
        if not states or set(states) - set(US_STATES):
            raise SystemExit('--state: one or more of %s, or ALL' % ' '.join(US_STATES))
        tag = 'all' if len(states) > 3 else '_'.join(states)
    else:
        provs = [p.upper() for p in a.province]
        if set(provs) - set(CA_LOC.values()):
            raise SystemExit('--province: one or more of %s' % ' '.join(CA_LOC.values()))
        tag = '_'.join(provs) if provs else 'all'
    out = os.path.join(d, 'ENVMAP_WRITE_park_%s_%s.sql' % (a.source, tag))
    w = SqlWriter(out, a.db, 'park', COLS, keys={'park_source', 'park_source_id'})
    if a.source == 'padus':
        load_padus(states, a.simplify, os.path.join(d, 'pages'), w)
    else:
        load_cpcad(provs, a.marine, a.simplify, os.path.join(d, 'pages'), w)
    print('park rows: %d\nwritten: %s' % (w.close(), out))
    if a.apply:
        apply([out], a.apply)


if __name__ == '__main__':
    main()
