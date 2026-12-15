"""envmap/load/park_load.py: park and protected-area boundaries of the US and Canada -> MySQL script for envmap.park.

  python -I park_load.py padus --state MT [--state ID ...] [--class fee|easement|designation|proclamation|marine|rest ...]
                               [--workdir F:\\parks] [--simplify DEG] [--db envmap]
                               [--apply docker:mysql-local]
  python -I park_load.py cpcad [--province ON ...] [--marine | --marine-only] [--workdir F:\\parks] [--simplify DEG] [--db envmap]
                               [--apply docker:mysql-local]

Sources (public ArcGIS REST layers, read as Esri JSON in the layer's own spatial reference and reprojected to WGS 84
lon/lat here with pyproj, paged; every page is kept in
<workdir>\\<source>\\pages so a rerun reads the disk; delete the folder to fetch again):
  padus  USGS PAD-US 4.1, layer PADUS4_1Fee (public and conservation land by owner parcel)
         https://edits.nationalmap.gov/arcgis/rest/services/PAD-US/PAD_US_4_1/MapServer/0
         Parcels of one park are merged into one row: same state, Unit_Nm, Des_Tp and Mang_Name. The row's
         park_source_id is <ST>:<sha1 of that key, 16 hex>, stable across reloads, so a reload updates the row.
         park_type = Des_Tp decoded ('National Park'); park_level from Mang_Type (FED federal, STAT / TERR state,
         LOC / DIST local, TRIB tribal, PVT / NGO private; UNK / JNT / DESG use Own_Type the same way, else
         other); park_manager = Mang_Name decoded; park_iucn Ia..VI (others NULL); park_year = Date_Est when it is a
         year; park_area_sq_km = sum of GIS_Acres.
         --class picks PAD-US feature classes (default fee). The other four come from USGS's combined PAD-US 4.1 layer
         (all classes, FeatClass column; the National Map service above has only Fee):
         https://services.arcgis.com/v01gqwM5QqNysAAi/arcgis/rest/services/Protection_Mechanism_Category_PADUS/FeatureServer/0
         easement (conservation easements), designation (wilderness, ACEC, ... over other land), proclamation
         (proclamation and planning boundaries) and marine; 'rest' = those four. Grouped like Fee; park_source_id is
         <ST>:<E|D|P|M>:<sha1 of class + key, 16 hex>, so they never collide with the Fee rows. With --state ALL each
         class loads the State_Nm values it has (marine: also UM, and UNKF = federal waters, stored with no park_state).
         PAD-US Marine is largely the NOAA MPA inventory again (source noaampa below): expect overlap between the two.
  noaampa NOAA Marine Protected Areas Inventory 2024 (US marine protected areas, IUCN-categorised; PAD-US's own
         Marine class is only in its geodatabase download), NOAA's public feature service
         https://services2.arcgis.com/C8EMgrsFcRFL6LrL/arcgis/rest/services/NOAA_MPA_Inventory_2023/FeatureServer/0
         One row per Site_ID; park_state from State (ASM / PRI / US-VI ... folded to AS / PR / VI); park_level from
         Gov_Level (Territorial = state, Partnership = other); park_type = Design; park_iucn = IUCNcat; park_year
         Estab_Yr; park_area_sq_km = AreaKm; park_manager = Mgmt_Agen; park_url = URL.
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

import numpy
import pyproj
import shapely

from envmap_sql import Raw, SqlWriter, apply, geom_sql

PADUS = 'https://edits.nationalmap.gov/arcgis/rest/services/PAD-US/PAD_US_4_1/MapServer/0'
CPCAD = 'https://maps-cartes.ec.gc.ca/arcgis/rest/services/CWS_SCF/CPCAD/MapServer/0'
PADUS_ALL = ('https://services.arcgis.com/v01gqwM5QqNysAAi/arcgis/rest/services/Protection_Mechanism_Category_PADUS'
             '/FeatureServer/0')
PADUS_CLASSES = OrderedDict([('fee', ('Fee', '')), ('easement', ('Easement', 'E')), ('designation', ('Designation', 'D')),
                             ('proclamation', ('Proclamation', 'P')), ('marine', ('Marine', 'M'))])
NOAAMPA = 'https://services2.arcgis.com/C8EMgrsFcRFL6LrL/arcgis/rest/services/NOAA_MPA_Inventory_2023/FeatureServer/0'
MPA_STATE = {'ASM': 'AS', 'PRI': 'PR', 'US-VI': 'VI', 'US-GU': 'GU', 'US-MP': 'MP', 'US-AS': 'AS', 'US-PR': 'PR'}
MPA_LEVEL = {'federal': 'federal', 'state': 'state', 'territorial': 'state', 'local': 'local', 'tribal': 'tribal'}
UA = 'envmap-loader/1.0 (FishFind envfish-db)'   # the PAD-US server refuses urllib's default User-Agent
PAGE = 200                       # features per request: polygons are big, smaller pages time out less
START = PAGE                     # page size each feature list starts with (--page)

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


class FetchError(Exception):
    pass


def get_json(url, params, tries=4, fatal=True):
    """The JSON answer of one GET; after `tries` failures exit, or raise FetchError when not `fatal`."""
    q = url + '?' + urllib.parse.urlencode(params)
    i = waits = 0
    while i < tries:
        i += 1
        try:
            with urllib.request.urlopen(urllib.request.Request(q, headers={'User-Agent': UA}), timeout=300) as r:
                d = json.loads(r.read().decode('utf-8'))
            if 'error' in d:
                if d['error'].get('code') == 429 and waits < 60:
                    # ArcGIS Online quota (60 large-geometry queries a minute): wait it out, the same request again;
                    # not a failure, so it neither shrinks the page nor coarsens the shape
                    waits += 1
                    i -= 1
                    time.sleep(61)
                    continue
                raise RuntimeError(d['error'])
            return d
        except Exception as e:  # network or service error: wait and retry
            if i == tries:
                if not fatal:
                    raise FetchError(str(e))
                raise SystemExit('request failed: %s\n  %s' % (e, q[:300]))
            time.sleep(5 * i)


def domains(url):
    """field -> {code: name} of the layer's coded-value domains."""
    out = {}
    for f in get_json(url, {'f': 'json'}).get('fields', []):
        dom = f.get('domain') or {}
        if dom.get('codedValues'):
            out[f['name']] = {c['code']: c['name'] for c in dom['codedValues']}
    return out


_TR = {}
_OID = {}


def layer_crs(url):
    """(transformer to WGS 84 lon/lat or None, metres per unit flag) of the layer's own spatial reference; also notes
    the layer's object-id field (OBJECTID, FID, ...) for the paging order."""
    if url not in _TR:
        meta = get_json(url, {'f': 'json'})
        _OID[url] = meta.get('objectIdField') or 'OBJECTID'
        sr = meta.get('extent', {}).get('spatialReference', {})
        wkid = sr.get('latestWkid') or sr.get('wkid') or 4326
        crs = pyproj.CRS.from_user_input(wkid if wkid != 102100 else 3857)
        tr = None if crs.to_epsg() == 4326 else pyproj.Transformer.from_crs(crs, 4326, always_xy=True)
        _TR[url] = (tr, not crs.is_geographic)
    return _TR[url]


def esri_polygon(g, tr):
    """An Esri JSON polygon (rings; outer rings clockwise, holes counter-clockwise) as a shapely geometry in lon/lat."""
    rings = [shapely.LinearRing(r) for r in (g or {}).get('rings', []) if len(r) >= 4]
    if not rings:
        return None
    shells = [r for r in rings if not r.is_ccw] or rings
    holes = [r for r in rings if r.is_ccw and len(shells) < len(rings)]
    parts = [[shapely.Polygon(r), []] for r in shells]
    for h in holes:   # a hole belongs to the shell that contains its first point (smallest such shell)
        p = shapely.Point(h.coords[0])
        own = [x for x in parts if x[0].contains(p)]
        if own:
            min(own, key=lambda x: x[0].area)[1].append(h)
    geom = shapely.MultiPolygon([shapely.Polygon(x[0].exterior, x[1]) for x in parts])
    if len(geom.geoms) == 1:
        geom = geom.geoms[0]
    if tr is not None:
        geom = shapely.transform(geom, lambda xy: numpy.column_stack(tr.transform(xy[:, 0], xy[:, 1])))
    return geom


def features(url, where, simplify, pages_dir, tag, start=None):
    """Every feature of `where`, as (properties, shapely geometry in lon/lat), paging in OBJECTID order.

    Pages are asked as Esri JSON in the layer's OWN spatial reference and reprojected here (pyproj): the PAD-US server
    needs 3.7 s for Yukon Flats NWR (9 million acres, 366,000 points) in Web Mercator, and times out (gateway 524 after
    100 s) when asked to reproject it to WGS 84 itself. A page that still fails is asked again with half as many
    features, down to one; after 5 good pages in a row the size doubles back to PAGE. One feature that still fails is
    asked with 4x coarser server simplification each time, up to 0.01 degree; that value is used for it only.
    Pages are cached by offset (<tag>_<offset>.json; older <tag>_<offset>.geojson pages, already lon/lat, are read too).
    """
    os.makedirs(pages_dir, exist_ok=True)
    tr, metric = layer_crs(url)
    n = get_json(url + '/query', {'where': where, 'returnCountOnly': 'true', 'f': 'json'})['count']
    print('  %s: %d features' % (tag, n), flush=True)
    offset, size, good, coarse = 0, start or START, 0, simplify
    while offset < n:
        old = os.path.join(pages_dir, '%s_%06d.geojson' % (tag, offset))
        cache = os.path.join(pages_dir, '%s_%06d.json' % (tag, offset))
        if os.path.exists(old):
            with open(old, encoding='utf-8') as f:
                feats = [(ft.get('properties') or {}, shapely.from_geojson(json.dumps(ft['geometry']))
                          if ft.get('geometry') else None) for ft in json.load(f).get('features', [])]
        else:
            if os.path.exists(cache):
                with open(cache, encoding='utf-8') as f:
                    d = json.load(f)
            else:
                params = {'where': where, 'outFields': '*', 'f': 'json', 'orderByFields': _OID[url],
                          'resultOffset': offset, 'resultRecordCount': size, 'returnGeometry': 'true'}
                if coarse:
                    params['maxAllowableOffset'] = coarse * 111320 if metric else coarse
                try:
                    d = get_json(url + '/query', params, tries=1 if size > 1 else 2,
                                 fatal=size == 1 and (coarse or 0) >= 0.01)
                except FetchError as e:
                    if size > 1:
                        size, good = max(1, size // 2), 0
                        print('    %s offset %d: %s; page size now %d' % (tag, offset, e, size), flush=True)
                    else:
                        coarse = min(0.01, (coarse or 0.0001) * 4)
                        print('    %s offset %d: %s; simplify now %g' % (tag, offset, e, coarse), flush=True)
                    continue
                coarse = simplify
                good += 1
                if good >= 5:
                    size, good = min(PAGE, size * 2), 0
                with open(cache, 'w', encoding='utf-8') as f:
                    json.dump(d, f)
            feats = [(ft.get('attributes') or {}, esri_polygon(ft.get('geometry'), tr)) for ft in d.get('features', [])]
        if not feats:
            break
        yield from feats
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


def padus_states(cls):
    """The State_Nm values the combined layer has for one feature class (sorted)."""
    d = get_json(PADUS_ALL + '/query', {'where': "FeatClass = '%s'" % cls, 'outFields': 'State_Nm', 'f': 'json',
                                        'returnDistinctValues': 'true', 'returnGeometry': 'false'})
    return sorted({(f['attributes'].get('State_Nm') or '').strip() for f in d.get('features', [])} - {''})


def load_padus(states, simplify, pages_dir, w, klass='fee'):
    """One PAD-US feature class of the given states. Fee reads the National Map layer (page cache padus_<ST>, row ids
    <ST>:<hash>, as loaded first); the other classes read the combined layer (padus_<letter>_<ST>, <ST>:<letter>:<hash>)."""
    cls, letter = PADUS_CLASSES[klass]
    url = PADUS if klass == 'fee' else PADUS_ALL
    dom = domains(url)
    des, mang = dom.get('Des_Tp', {}), dom.get('Mang_Name', {})
    if states is None:
        states = US_STATES if klass == 'fee' else padus_states(cls)
    for st in states:
        groups = OrderedDict()
        if klass == 'fee':
            where, tag = "State_Nm = '%s'" % st, 'padus_' + st
        else:
            where, tag = "State_Nm = '%s' AND FeatClass = '%s'" % (st, cls), 'padus_%s_%s' % (letter.lower(), st)
        for p, g in features(url, where, simplify, pages_dir, tag):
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
            if klass == 'fee':
                sid = st_ + ':' + hashlib.sha1('|'.join((st_, name, dtp, mname)).encode('utf-8')).hexdigest()[:16]
            else:
                sid = '%s:%s:%s' % (st_, letter, hashlib.sha1('|'.join((cls, st_, name, dtp, mname)).encode('utf-8'))
                                    .hexdigest()[:16])
            iucn = p.get('IUCN_Cat')
            w.add({'park_country': 'US', 'park_state': st_ if st_ in US_STATES or st_ == 'UM' else None,
                   'park_states': None, 'park_name': name,
                   'park_type': cut(des.get(dtp, dtp), 100), 'park_level': padus_level(p),
                   'park_manager': cut(mang.get(mname, mname), 255), 'park_iucn': iucn if iucn in IUCN else None,
                   'park_year': grp['year'], 'park_area_sq_km': round(grp['acres'] * 0.00404685642, 4) or None,
                   'park_url': None, 'park_source': 'PADUS', 'park_source_id': sid, 'park_shape': Raw(geom_sql(g))})
        print('  %s %s: %d parks' % (cls, st, len(groups)), flush=True)


def load_cpcad(provinces, marine, simplify, pages_dir, w, marine_only=False):
    """Land zones (BIOME T) per province, and with `marine` the marine zones (BIOME M) in their own pass and page cache
    (cpcad_m_<LOC>): marine zones sit in province LOCs too (QC 492, BC 199, PE 67 in Dec 2025) and in the marine
    bioregions LOC 14..21, which have no park_state."""
    locs = [k for k, v in CA_LOC.items() if v in provinces] if provinces else list(CA_LOC)
    passes = ([] if marine_only else [('T', locs, 'cpcad_%02d')])
    if marine or marine_only:
        passes.append(('M', locs + ([] if provinces else list(range(14, 22))), 'cpcad_m_%02d'))
    for biome, loc_list, tag in passes:
        for loc in loc_list:
            load_cpcad_loc(loc, biome, simplify, pages_dir, tag % loc, w)


def load_cpcad_loc(loc, biome, simplify, pages_dir, tag, w):
    where = "LOC = %d AND STATUS <> 0 AND BIOME = '%s'" % (loc, biome)
    n = 0
    for p, g in features(CPCAD, where, simplify, pages_dir, tag):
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
    print('  LOC %d (%s) %s: %d zones' % (loc, CA_LOC.get(loc, 'marine region'), 'marine' if biome == 'M' else 'land', n),
          flush=True)


def load_noaampa(simplify, pages_dir, w):
    """NOAA Marine Protected Areas Inventory (IUCN-categorised MPAs), one row per Site_ID."""
    n = 0
    for p, g in features(NOAAMPA, '1=1', simplify, pages_dir, 'noaampa'):
        g = polygonal(g, simplify)
        name = cut(p.get('Site_Name'), 255)
        if g is None or not name or not p.get('Site_ID'):
            continue
        st = [MPA_STATE.get(x.strip().upper(), x.strip().upper()) for x in str(p.get('State') or '').replace('/', ',').split(',') if x.strip()]
        st = [x for x in st if x in US_STATES]
        iucn = cut(p.get('IUCNcat'), 3)
        area = p.get('AreaKm')
        w.add({'park_country': 'US', 'park_state': st[0] if len(st) == 1 else None,
               'park_states': ','.join(st) if len(st) > 1 else None, 'park_name': name,
               'park_type': cut(p.get('Design'), 100),
               'park_level': MPA_LEVEL.get(str(p.get('Gov_Level') or '').strip().lower(), 'other'),
               'park_manager': cut(p.get('Mgmt_Agen'), 255),
               'park_iucn': iucn if iucn in IUCN else None, 'park_year': year(p.get('Estab_Yr')),
               'park_area_sq_km': round(float(area), 4) if isinstance(area, (int, float)) and area >= 0 else None,
               'park_url': cut(p.get('URL'), 512), 'park_source': 'NOAAMPA', 'park_source_id': cut(p['Site_ID'], 64),
               'park_shape': Raw(geom_sql(g))})
        n += 1
    print('  NOAA MPA: %d sites' % n, flush=True)


def main():
    global START
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('source', choices=('padus', 'cpcad', 'noaampa'))
    ap.add_argument('--state', action='append', default=[], help='padus: state code, repeatable; ALL = every state')
    ap.add_argument('--class', dest='klass', action='append', default=[],
                    help='padus: %s or rest (the four after fee), repeatable; default fee' % ' | '.join(PADUS_CLASSES))
    ap.add_argument('--province', action='append', default=[], help='cpcad: province code, repeatable (default all)')
    ap.add_argument('--marine', action='store_true', help='cpcad: also marine zones')
    ap.add_argument('--marine-only', action='store_true', help='cpcad: only marine zones')
    ap.add_argument('--simplify', type=float, default=0.0001)
    ap.add_argument('--page', type=int, default=PAGE, help='features per request at the start (it grows back to %d)' % PAGE)
    ap.add_argument('--workdir', default=r'F:\parks')
    ap.add_argument('--db', default='envmap')
    ap.add_argument('--apply', metavar='docker:<container>')
    a = ap.parse_args()
    START = max(1, min(PAGE, a.page))

    d = os.path.join(a.workdir, a.source)
    if a.source == 'padus':
        classes = []
        for k in [k.lower() for k in a.klass] or ['fee']:
            for c in (list(PADUS_CLASSES)[1:] if k == 'rest' else [k]):
                if c not in PADUS_CLASSES:
                    raise SystemExit('--class: %s or rest' % ' | '.join(PADUS_CLASSES))
                if c not in classes:
                    classes.append(c)
        every = [s.upper() for s in a.state] == ['ALL']
        states = None if every else [s.upper() for s in a.state]
        extra = {'UM', 'UNKF'} if 'marine' in classes else set()
        if not every and (not states or set(states) - set(US_STATES) - extra):
            raise SystemExit('--state: one or more of %s, or ALL' % ' '.join(US_STATES))
        tag = 'all' if every or len(states) > 3 else '_'.join(states)
        if classes != ['fee']:
            tag = ('rest' if classes == list(PADUS_CLASSES)[1:] else '_'.join(classes)) + '_' + tag
    elif a.source == 'cpcad':
        provs = [p.upper() for p in a.province]
        if set(provs) - set(CA_LOC.values()):
            raise SystemExit('--province: one or more of %s' % ' '.join(CA_LOC.values()))
        tag = ('_'.join(provs) if provs else 'all') + ('_marine' if a.marine_only else '_with_marine' if a.marine else '')
    else:
        tag = 'all'
    out = os.path.join(d, 'ENVMAP_WRITE_park_%s_%s.sql' % (a.source, tag))
    w = SqlWriter(out, a.db, 'park', COLS, keys={'park_source', 'park_source_id'})
    if a.source == 'padus':
        for c in classes:
            load_padus(states, a.simplify, os.path.join(d, 'pages'), w, c)
    elif a.source == 'cpcad':
        load_cpcad(provs, a.marine, a.simplify, os.path.join(d, 'pages'), w, a.marine_only)
    else:
        load_noaampa(a.simplify, os.path.join(d, 'pages'), w)
    print('park rows: %d\nwritten: %s' % (w.close(), out))
    if a.apply:
        apply([out], a.apply)


if __name__ == '__main__':
    main()
