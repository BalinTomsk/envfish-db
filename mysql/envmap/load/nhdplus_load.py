"""envmap/load/nhdplus_load.py: USGS NHDPlus V2 and WBD files -> MySQL scripts for the geomap modelling tables.

  python -I nhdplus_load.py vpu <VPU> [--workdir F:\\nhdplus] [--download] [--layers ...] [--simplify-catchment DEG]
                                      [--db geomap] [--apply docker:mysql-local]
  python -I nhdplus_load.py wbd <HU2> [--workdir F:\\nhdplus] [--download] [--levels 2,4,6,8,10,12]
                                      [--simplify DEG] [--db geomap] [--apply docker:mysql-local]

vpu  one NHDPlus V2.1 vector processing unit (01, 02, 03N, 03S, 03W, 04 .. 09, 10U, 10L, 11 .. 18, 20, 21, 22AS,
     22GU, 22MP). Reads, per VPU, from the EPA NHDPlus V2.1 distribution (dmap-data-commons-ow on S3):
       NHDPlusV21_<DA>_<VPU>_NHDSnapshot_<nn>.7z       NHDFlowline.shp       -> nhd_flowline
       NHDPlusV21_<DA>_<VPU>_NHDPlusCatchment_<nn>.7z  Catchment.shp         -> nhd_catchment
       NHDPlusV21_<DA>_<VPU>_NHDPlusAttributes_<nn>.7z PlusFlow.dbf          -> nhd_plusflow
                                                       PlusFlowlineVAA.dbf + elevslope.dbf -> nhd_flowline_vaa
     The current file names (<nn> is the file's own revision) come from the bucket listing.
hr   one NHDPlus HR HU4 (0101 .. 2203) from the USGS National Map staged products, GeoPackage edition
     (StagedProducts/Hydrography/NHDPlusHR/VPU/Current/GPKG/NHDPLUS_H_<HU4>_HU4_GPKG.zip), read with sqlite3 (no
     GDAL): NHDFlowline -> nhd_flowline, NHDPlusCatchment -> nhd_catchment, NHDPlusFlow -> nhd_plusflow,
     NHDPlusFlowlineVAA (elevation / slope included) -> nhd_flowline_vaa. comid / feature_id = NHDPlusID (a 14-digit
     integer stored as REAL, exact), nhd_release 'HR', vpu_id = the HU4. Alaska (region 19) is published per HU8
     (NHDPLUS_H_<HU8>_HU8_GPKG.zip, 28 units in Dec 2026, Cook Inlet and parts of 1905-1908): give the 8 digits, vpu_id
     is then the HU8. wb_area_comid: the NHDPlusID of the
     NHDWaterbody / NHDArea whose Permanent_Identifier the flowline names. HR PlusFlow has no hydro_seq / drainage-area
     columns (NULL; they are in the VAA). Work files in <workdir>\\hr_<HU4>.
chn  one Canadian Hydrospatial Network work unit (01DM000 ...) from NRCan
     (ftp.maps.canada.ca/pub/nrcan_rncan/vector/chn_rhc/workunit_unitetravail/chn_rhc_<unit>.zip, one GeoPackage),
     read with sqlite3: work_unit, flowline, flowline_vaa, catchment, waterbody, hydrolocation -> chn_* (UUID ids as
     BINARY(16)). Work files in <workdir>\\chn_<unit>.
inegi one INEGI Red Hidrográfica 1:50 000 ed. 2.0 Región Hidrológica (RH01 .. RH37, Mexico) from inegi.org.mx
     (region_hidrografica/<upc>_s.zip, upc 702825006975 + region): every sub-basin's subc / hl / dr / ha / to shapefiles
     -> inegi_subbasin, inegi_flowline, inegi_drain_point, inegi_waterbody, inegi_place_name. Work files in
     <workdir>\\inegi_<RH>.
nhd  one plain NHD High Resolution HU4 (Alaska: 1901-1903, 1905-1909) from the USGS National Map staged products
     (StagedProducts/Hydrography/NHD/HU4/GPKG/NHD_H_<HU4>_HU4_GPKG.zip), read with sqlite3: NHDFlowline, NHDFlow,
     NHDWaterbody + NHDArea, NHDPoint + NHDLine -> nhdh_flowline, nhdh_flow, nhdh_waterbody, nhdh_feature (ids are the
     NHD permanent identifiers). Alaska's NHDFlowlineVAA is empty and is not read. Work files in <workdir>\\nhd_<HU4>.
nhn  one National Hydro Network work unit (02LB000 ...) from NRCan GeoBase
     (ftp.maps.canada.ca/pub/nrcan_rncan/vector/geobase_nhn_rhn/shp_en/<2 digits>/nhn_rhn_<unit>_shp_en.zip,
     shapefiles): WORKUNIT_LIMIT_2, HN_NLFLOW_1, HN_HYDROJUNCT_0, HD_WATERBODY_2, HD_OBSTACLE_0/1/2 + HD_MANMADE_0/1/2
     -> nhn_work_unit, nhn_flow, nhn_junction, nhn_waterbody, nhn_obstacle (NID as BINARY(16)). Work files in
     <workdir>\\nhn_<unit>.
wbd  one Watershed Boundary Dataset HU2 region (01 .. 22) from the USGS National Map staged products
     (WBD_<HU2>_HU2_Shape.zip: WBDHU2 .. WBDHU16 shapefiles) -> wbd_huc, every level kept by --levels.

--download   fetch the files into <workdir>\\<VPU> (or <workdir>\\wbd_<HU2>) and extract them there (7z with
             7-Zip: SEVENZIP, on PATH or in Program Files; Windows tar.exe has no LZMA codec for these files). Without it the files must already be there (any folder depth).
--layers     flowline,catchment,plusflow,vaa (default all four).
--simplify-catchment / --simplify   simplify polygons with this tolerance in degrees (default 0 = keep as published;
             V2 catchments follow the 30 m grid, so 0.0002 (~20 m) halves them with no visible change).
--apply      run the written scripts on a Docker MySQL (password from MYSQL_PWD). Without it the scripts are only
             written; test them in a throwaway database first (the `USE <db>` line is the only database name).

Writes <dir>\\ENVMAP_WRITE_<table>_<unit>.sql, one per table, as upserts by the table key: a reload replaces rows, it
never duplicates them, and a row the new files no longer have stays (NHDPlus V2 is frozen; delete by vpu_id if ever
needed). Rows carry nhd_release 'V2' and vpu_id = the VPU. Shapes: NAD83 lon/lat with Z / M in the files, stored 2-D as
SRID 4326 (see script01_createTable.sql). NHD codes: ftype = fcode / 100; FLOWDIR 'With Digitized' = 1, else 0;
NHDPlus 'no value' numbers (-9998, -9999) are stored NULL.
The tables live in the `geomap` database on CTRL's mysql-local only (../../geomap, not replicated): every script starts
with SET SESSION sql_log_bin = 0. Size: 03S + WBD 03 took ~830 MB at full resolution; national V2 is ~2.7 M flowlines
and ~2.6 M catchments, tens of GB: check F: before loading many VPUs.
"""
import argparse
import datetime
import os
import re
import subprocess
import sys
import urllib.request
import xml.etree.ElementTree as ET
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))   # envmap_sql.py beside this file (python -I)

import shapefile  # pyshp
import shapely
from shapely.geometry import shape as to_shape

from envmap_sql import Raw, SqlWriter, apply, geom_sql

NHD_BUCKET = 'https://dmap-data-commons-ow.s3.amazonaws.com/'
WBD_URL = 'https://prd-tnm.s3.amazonaws.com/StagedProducts/Hydrography/WBD/HU2/Shape/WBD_%s_HU2_Shape.zip'

# VPU -> drainage area; a drainage area with several VPUs keeps each in its own NHDPlus<VPU>/ folder.
VPU_DA = {'01': 'NE', '02': 'MA', '03N': 'SA', '03S': 'SA', '03W': 'SA', '04': 'GL', '05': 'MS', '06': 'MS',
          '07': 'MS', '08': 'MS', '10U': 'MS', '10L': 'MS', '11': 'MS', '09': 'SR', '12': 'TX', '13': 'RG',
          '14': 'CO', '15': 'CO', '16': 'GB', '17': 'PN', '18': 'CA', '20': 'HI', '21': 'CI',
          '22AS': 'PI', '22GU': 'PI', '22MP': 'PI'}
MULTI_VPU_DA = {'SA', 'MS', 'CO', 'PI'}
COMPONENTS = {'flowline': 'NHDSnapshot', 'catchment': 'NHDPlusCatchment', 'plusflow': 'NHDPlusAttributes',
              'vaa': 'NHDPlusAttributes'}
NO_VALUE = (-9998, -9999, -9998.0, -9999.0)


# ---------------------------------------------------------------------------------------------------- files
def s3_keys(prefix, bucket=NHD_BUCKET):
    keys, token = [], None
    while True:
        url = bucket + '?list-type=2&prefix=' + prefix + ('&continuation-token=' + urllib.request.quote(token) if token else '')
        with urllib.request.urlopen(url, timeout=120) as r:
            root = ET.fromstring(r.read())
        ns = {'s': root.tag.split('}')[0].strip('{')}
        keys += [(c.find('s:Key', ns).text, int(c.find('s:Size', ns).text)) for c in root.findall('s:Contents', ns)]
        if root.findtext('s:IsTruncated', namespaces=ns) != 'true':
            return keys
        token = root.findtext('s:NextContinuationToken', namespaces=ns)


def nhd_files(vpu, components):
    da = VPU_DA[vpu]
    prefix = 'NHDPlusV21/Data/NHDPlus%s/' % da + ('NHDPlus%s/' % vpu if da in MULTI_VPU_DA else '')
    found = {}
    for key, size in s3_keys(prefix):
        m = re.search(r'/NHDPlusV21_%s_%s_([A-Za-z]+)_(\d+)\.7z$' % (da, re.escape(vpu)), key)
        if m and m.group(1) in components:
            if m.group(1) not in found or key > found[m.group(1)][0]:
                found[m.group(1)] = (key, size)
    missing = set(components) - set(found)
    if missing:
        raise SystemExit('not in the EPA bucket for VPU %s: %s' % (vpu, ', '.join(sorted(missing))))
    return found


def fetch(url, dest):
    if os.path.exists(dest):
        print('  have', os.path.basename(dest))
        return dest
    print('  download', url, flush=True)
    os.makedirs(os.path.dirname(os.path.abspath(dest)), exist_ok=True)
    tmp = dest + '.part'
    with urllib.request.urlopen(url, timeout=600) as r, open(tmp, 'wb') as f:
        while True:
            b = r.read(1 << 20)
            if not b:
                break
            f.write(b)
    os.replace(tmp, dest)
    return dest


def extract(archive, into):
    done = archive + '.extracted'
    if os.path.exists(done):
        return
    os.makedirs(into, exist_ok=True)
    if archive.lower().endswith('.zip'):
        with zipfile.ZipFile(archive) as z:
            for n in z.namelist():                       # refuse paths that would leave the folder
                if os.path.isabs(n) or '..' in n.replace('\\', '/').split('/'):
                    raise SystemExit('unsafe path in %s: %s' % (archive, n))
            z.extractall(into)
    else:
        seven = sevenzip()
        if seven:
            subprocess.run([seven, 'x', '-y', '-bso0', '-bsp0', '-o' + into, archive], check=True)
        else:   # Windows tar.exe reads 7z, but its build has no LZMA codec, which the NHDPlus files use
            tar = os.path.join(os.environ.get('SystemRoot', r'C:\Windows'), 'System32', 'tar.exe')
            if subprocess.run([tar, '-xf', archive, '-C', into]).returncode:
                raise SystemExit('cannot extract %s: install 7-Zip or set SEVENZIP to a 7z.exe' % archive)
    open(done, 'w').close()


def sevenzip():
    """7z.exe: SEVENZIP, else on PATH, else the usual install folders; None when there is none."""
    import shutil
    cands = [os.environ.get('SEVENZIP'), shutil.which('7z'), shutil.which('7za'),
             r'C:\Program Files\7-Zip\7z.exe', r'C:\Program Files (x86)\7-Zip\7z.exe']
    return next((c for c in cands if c and os.path.isfile(c)), None)


def find(root, name):
    hits = []
    for d, _, files in os.walk(root):
        hits += [os.path.join(d, f) for f in files if f.lower() == name.lower()]
    if len(hits) != 1:
        raise SystemExit('%s: expected one %s under %s, found %d' % ('find', name, root, len(hits)))
    return hits[0]


def check_lonlat(shp):
    prj = os.path.splitext(shp)[0] + '.prj'
    if os.path.exists(prj):
        text = open(prj, encoding='latin-1').read()
        if text.lstrip().upper().startswith('PROJCS'):
            raise SystemExit('%s is projected, not lon/lat: %s' % (shp, text[:80]))


# ---------------------------------------------------------------------------------------------------- records
class Rec:
    """A DBF record read by any of several field names, case-insensitive (DBF names are cut to 10 characters)."""
    def __init__(self, fields):
        self.index = {f.lower(): i for i, f in enumerate(fields)}
        self.unused = set(self.index)

    def get(self, values, *names, kind=None):
        for n in names:
            i = self.index.get(n.lower())
            if i is not None:
                self.unused.discard(n.lower())
                return clean(values[i], kind)
        return None


def clean(v, kind):
    if isinstance(v, bytes):
        v = v.decode('latin-1')
    if isinstance(v, str):
        v = v.strip()
        if v == '':
            return None
    if v is None:
        return None
    if kind == 'int':
        try:
            v = int(float(v))
        except (TypeError, ValueError):
            return None
        return None if v in NO_VALUE else v
    if kind == 'float':
        try:
            v = float(v)
        except (TypeError, ValueError):
            return None
        return None if v in NO_VALUE else v
    if kind == 'date':
        if isinstance(v, datetime.date):
            return v
        try:
            return datetime.datetime.strptime(str(v)[:10].replace('/', '-'), '%Y-%m-%d').date()
        except ValueError:
            try:
                return datetime.datetime.strptime(str(v)[:8], '%Y%m%d').date()
            except ValueError:
                return None
    if kind == 'str':
        return str(v)
    return v


def flag(v):
    """V2 text booleans ('True' / 'False', 'Y' / 'N') and numbers -> 1 / 0 / None."""
    if v is None:
        return None
    s = str(v).strip().lower()
    if s in ('true', 't', 'y', 'yes', '1'):
        return 1
    if s in ('false', 'f', 'n', 'no', '0'):
        return 0
    return None


def reader(path):
    if path.lower().endswith('.dbf'):
        return shapefile.Reader(dbf=open(path, 'rb'), encoding='latin-1', encodingErrors='replace')
    check_lonlat(path)
    return shapefile.Reader(path, encoding='latin-1', encodingErrors='replace')


def shapes(r):
    """(record values, shapely geometry or None) of every feature."""
    for sr in r.iterShapeRecords():
        g = None
        if sr.shape.shapeType != shapefile.NULL and sr.shape.points:
            g = to_shape(sr.shape.__geo_interface__)
            if not g.is_valid:
                g = shapely.make_valid(g)
        yield list(sr.record), g


def report(name, rec, rows, skipped, why='no geometry'):
    print('  %-18s %9d rows%s' % (name, rows, ('  (%d skipped: %s)' % (skipped, why)) if skipped else ''))
    if rec.unused:
        print('    fields not stored:', ', '.join(sorted(rec.unused)))


# ---------------------------------------------------------------------------------------------------- layers
def load_flowline(src, vpu, out, db):
    r = reader(find(src, 'NHDFlowline.shp'))
    rec = Rec([f[0] for f in r.fields[1:]])
    cols = ['comid', 'nhd_release', 'vpu_id', 'fdate', 'resolution', 'gnis_id', 'gnis_name', 'length_km', 'reach_code',
            'flow_dir', 'wb_area_comid', 'ftype', 'fcode', 'enabled', 'nhd_flowline_shape']
    w = SqlWriter(out, db, 'nhd_flowline', cols, keys={'comid'}, binlog=False)
    skipped = 0
    for v, g in shapes(r):
        if g is None or g.is_empty:
            skipped += 1
            continue
        fcode = rec.get(v, 'FCODE', kind='int')
        flowdir = rec.get(v, 'FLOWDIR', kind='str')
        rec.get(v, 'FTYPE', 'SHAPE_LENG', 'GNIS_NBR')                   # ftype from fcode; length in km kept
        wb = rec.get(v, 'WBAREACOMI', 'WBAREACOMID', kind='int')
        w.add({'comid': rec.get(v, 'COMID', kind='int'), 'nhd_release': 'V2', 'vpu_id': vpu,
               'fdate': rec.get(v, 'FDATE', kind='date'), 'resolution': rec.get(v, 'RESOLUTION', kind='str'),
               'gnis_id': rec.get(v, 'GNIS_ID', kind='str'), 'gnis_name': rec.get(v, 'GNIS_NAME', kind='str'),
               'length_km': rec.get(v, 'LENGTHKM', kind='float'), 'reach_code': rec.get(v, 'REACHCODE', kind='str'),
               'flow_dir': None if flowdir is None else (1 if flowdir.lower().startswith('with') else 0),
               'wb_area_comid': wb or None, 'ftype': fcode // 100 if fcode else None, 'fcode': fcode,
               'enabled': flag(rec.get(v, 'ENABLED')), 'nhd_flowline_shape': Raw(geom_sql(g))})
    report('nhd_flowline', rec, w.close(), skipped)


def load_catchment(src, vpu, out, db, simplify):
    r = reader(find(src, 'Catchment.shp'))
    rec = Rec([f[0] for f in r.fields[1:]])
    cols = ['feature_id', 'nhd_release', 'vpu_id', 'grid_code', 'source_fc', 'area_sq_km', 'nhd_catchment_shape']
    w = SqlWriter(out, db, 'nhd_catchment', cols, keys={'feature_id'}, binlog=False)
    skipped = 0
    for v, g in shapes(r):
        if g is None or g.is_empty:
            skipped += 1
            continue
        if simplify:
            g = shapely.simplify(g, simplify, preserve_topology=True)
        w.add({'feature_id': rec.get(v, 'FEATUREID', kind='int'), 'nhd_release': 'V2', 'vpu_id': vpu,
               'grid_code': rec.get(v, 'GRIDCODE', kind='int'), 'source_fc': rec.get(v, 'SOURCEFC', kind='str'),
               'area_sq_km': rec.get(v, 'AREASQKM', kind='float'), 'nhd_catchment_shape': Raw(geom_sql(g))})
    report('nhd_catchment', rec, w.close(), skipped)


def load_plusflow(src, vpu, out, db):
    r = reader(find(src, 'PlusFlow.dbf'))
    rec = Rec([f[0] for f in r.fields[1:]])
    cols = ['from_comid', 'to_comid', 'nhd_release', 'vpu_id', 'from_hydro_seq', 'from_level_path_id', 'to_hydro_seq',
            'to_level_path_id', 'node_number', 'delta_level', 'direction', 'gap_dist_km', 'has_geo', 'tot_da_sq_km',
            'div_da_sq_km']
    w = SqlWriter(out, db, 'nhd_plusflow', cols, keys={'from_comid', 'to_comid'}, binlog=False)
    bad = 0
    for v in r.iterRecords():
        v = list(v)
        f, t = rec.get(v, 'FROMCOMID', kind='int') or 0, rec.get(v, 'TOCOMID', kind='int') or 0
        if f == 0 and t == 0:
            bad += 1
            continue
        w.add({'from_comid': f, 'to_comid': t, 'nhd_release': 'V2', 'vpu_id': vpu,
               'from_hydro_seq': rec.get(v, 'FROMHYDSEQ', kind='float'),
               'from_level_path_id': rec.get(v, 'FROMLVLPAT', kind='float'),
               'to_hydro_seq': rec.get(v, 'TOHYDSEQ', kind='float'),
               'to_level_path_id': rec.get(v, 'TOLVLPAT', kind='float'),
               'node_number': rec.get(v, 'NODENUMBER', kind='int'), 'delta_level': rec.get(v, 'DELTALEVEL', kind='int'),
               'direction': rec.get(v, 'DIRECTION', kind='int'), 'gap_dist_km': rec.get(v, 'GAPDISTKM', kind='float'),
               'has_geo': {'Y': 1, 'N': 0}.get(str(rec.get(v, 'HASGEO') or '').upper()[:1]),
               'tot_da_sq_km': rec.get(v, 'TOTDASQKM', kind='float'),
               'div_da_sq_km': rec.get(v, 'DIVDASQKM', kind='float')})
    report('nhd_plusflow', rec, w.close(), bad)


VAA = [  # column, kind, DBF names (V2.1 cuts names to 10 characters; full names are tried first)
    ('stream_level', 'int', 'StreamLevel', 'StreamLeve'), ('stream_order', 'int', 'StreamOrder', 'StreamOrde'),
    ('stream_calc', 'int', 'StreamCalc'), ('from_node', 'int', 'FromNode'), ('to_node', 'int', 'ToNode'),
    ('hydro_seq', 'float', 'HydroSeq'), ('level_path_id', 'float', 'LevelPathID', 'LevelPathI'),
    ('path_length_km', 'float', 'PathLength'), ('terminal_path_id', 'float', 'TerminalPathID', 'TerminalPa'),
    ('arbolate_sum_km', 'float', 'ArbolateSum', 'ArbolateSu'), ('divergence', 'int', 'Divergence'),
    ('start_flag', 'int', 'StartFlag'), ('terminal_flag', 'int', 'TerminalFlag', 'TerminalFl'),
    ('dn_level', 'int', 'DnLevel'), ('thinner_code', 'int', 'ThinnerCode', 'ThinnerCod'),
    ('up_level_path_id', 'float', 'UpLevelPathID', 'UpLevelPat'), ('up_hydro_seq', 'float', 'UpHydroSeq'),
    ('dn_level_path_id', 'float', 'DnLevelPathID', 'DnLevelPat'),
    ('dn_minor_hydro_seq', 'float', 'DnMinorHydSeq', 'DnMinorHyd'), ('dn_drain_count', 'int', 'DnDrainCount', 'DnDrainCou'),
    ('dn_hydro_seq', 'float', 'DnHydroSeq'), ('from_meas', 'float', 'FromMeas'), ('to_meas', 'float', 'ToMeas'),
    ('reach_code', 'str', 'ReachCode'), ('length_km', 'float', 'LengthKM'), ('fcode', 'int', 'FCode'),
    ('rtn_div', 'int', 'RtnDiv'), ('out_div', 'int', 'OutDiv'), ('div_effect', 'int', 'DivEffect'),
    ('vpu_in', 'int', 'VPUIn'), ('vpu_out', 'int', 'VPUOut'), ('area_sq_km', 'float', 'AreaSqKM'),
    ('tot_da_sq_km', 'float', 'TotDASqKM'), ('div_da_sq_km', 'float', 'DivDASqKM'), ('tidal', 'int', 'Tidal'),
    ('tot_ma', 'float', 'TOTMA'), ('wb_area_type', 'str', 'WBAreaType'), ('path_time_ma', 'float', 'PathTimeMA'),
    ('hw_node_sq_km', 'float', 'HWNodeSqKM'),
]
ELEV = [('max_elev_raw_cm', 'float', 'MaxElevRaw'), ('min_elev_raw_cm', 'float', 'MinElevRaw'),
        ('max_elev_smo_cm', 'float', 'MaxElevSmo'), ('min_elev_smo_cm', 'float', 'MinElevSmo'),
        ('slope', 'float', 'Slope'), ('slope_len_km', 'float', 'SlopeLenKM'), ('elev_fixed', 'int', 'ElevFixed'),
        ('hw_type', 'int', 'HWType')]


def load_vaa(src, vpu, out, db):
    # elevslope.dbf carries the elevation / slope fields; a VAA file that has them too wins
    elev = {}
    try:
        er = reader(find(src, 'elevslope.dbf'))
        erec = Rec([f[0] for f in er.fields[1:]])
        for v in er.iterRecords():
            v = list(v)
            elev[erec.get(v, 'COMID', kind='int')] = {c: erec.get(v, *n, kind=k) for c, k, *n in ELEV}
    except SystemExit as e:
        print('  ', e, '- elevation / slope left NULL')
    r = reader(find(src, 'PlusFlowlineVAA.dbf'))
    rec = Rec([f[0] for f in r.fields[1:]])
    cols = ['comid', 'nhd_release', 'vpu_id'] + [c for c, *_ in VAA] + [c for c, *_ in ELEV]
    w = SqlWriter(out, db, 'nhd_flowline_vaa', cols, keys={'comid'}, binlog=False)
    for v in r.iterRecords():
        v = list(v)
        comid = rec.get(v, 'ComID', kind='int')
        rec.get(v, 'Fdate', 'StatusFlag', 'Resolution')                 # in nhd_flowline / not modelled
        row = {'comid': comid, 'nhd_release': 'V2', 'vpu_id': vpu}
        row.update({c: rec.get(v, *n, kind=k) for c, k, *n in VAA})
        # coastline and other non-network rows carry Divergence 9 and StreamOrder / StreamCalc -9: no value
        if row['divergence'] not in (None, 0, 1, 2):
            row['divergence'] = None
        for c in ('stream_order', 'stream_calc', 'stream_level', 'dn_level'):
            if row[c] is not None and row[c] < 0:
                row[c] = None
        e = elev.get(comid, {})
        row.update({c: (rec.get(v, *n, kind=k) if rec.index.get(n[0].lower()) is not None else e.get(c))
                    for c, k, *n in ELEV})
        w.add(row)
    report('nhd_flowline_vaa', rec, w.close(), 0)


def non_contrib_km2(rec, v):
    """WBD non-contributing area in km2. The shapefile cuts both field names to 10 characters: noncontrib is the
    ACRES field (noncontributingareaacres), noncontr_1 the km2 one; a file with acres only is converted."""
    km2 = rec.get(v, 'noncontr_1', 'noncontributingareasqkm', kind='float')
    if km2 is not None or rec.index.get('noncontr_1') is not None:
        rec.get(v, 'noncontrib')
        return km2
    acres = rec.get(v, 'noncontrib', 'noncontributingareaacres', kind='float')
    return None if acres is None else round(acres * 0.00404685642, 6)


def load_wbd(src, hu2, out, db, levels, simplify):
    cols = ['huc', 'wbd_huc_name', 'states', 'area_sq_km', 'non_contrib_area_sq_km', 'to_huc', 'hu_type', 'hu_mod',
            'load_date', 'wbd_huc_source', 'wbd_huc_shape']
    w = SqlWriter(out, db, 'wbd_huc', cols, keys={'huc'}, binlog=False)
    source = 'USGS WBD ' + os.path.basename(WBD_URL % hu2)
    for level in levels:
        try:
            path = find(src, 'WBDHU%d.shp' % level)
        except SystemExit:
            print('  WBDHU%d: not in this region' % level)
            continue
        r = reader(path)
        rec = Rec([f[0] for f in r.fields[1:]])
        before, skipped = w.rows, 0
        for v, g in shapes(r):
            huc = rec.get(v, 'huc%d' % level, kind='str')
            if g is None or g.is_empty or not huc or len(huc) != level:
                skipped += 1
                continue
            if simplify:
                g = shapely.simplify(g, simplify, preserve_topology=True)
            for n in ('tnmid', 'metasource', 'sourcedata', 'sourceorig', 'sourcefeat', 'globalid', 'shape_Leng',
                      'shape_Area', 'areaacres', 'referenceg', 'objectid'):
                rec.get(v, n)                                          # known, not stored
            w.add({'huc': huc, 'wbd_huc_name': rec.get(v, 'name', kind='str'),
                   'states': rec.get(v, 'states', kind='str'), 'area_sq_km': rec.get(v, 'areasqkm', kind='float'),
                   'non_contrib_area_sq_km': non_contrib_km2(rec, v),
                   'to_huc': rec.get(v, 'tohuc', kind='str'), 'hu_type': (rec.get(v, 'hutype', kind='str') or '')[:1] or None,
                   'hu_mod': rec.get(v, 'humod', kind='str'), 'load_date': rec.get(v, 'loaddate', kind='date'),
                   'wbd_huc_source': source, 'wbd_huc_shape': Raw(geom_sql(g))})
        report('wbd_huc HU%d' % level, rec, w.rows - before, skipped)
    w.close()


# ---------------------------------------------------------------------------------------------------- main
# ---------------------------------------------------------------------------------------------------- NHDPlus HR
HR_PREFIX = 'StagedProducts/Hydrography/NHDPlusHR/VPU/Current/GPKG/'
HR_BUCKET = 'https://prd-tnm.s3.amazonaws.com/'
GPKG_ENVELOPE = {0: 0, 1: 32, 2: 48, 3: 48, 4: 64}


def hr_key(hu4):
    """(S3 key, size) of the current NHDPlus HR GeoPackage zip of one HU4, or of one HU8 (Alaska is published per HU8)."""
    found = [(k, s) for k, s in s3_keys(HR_PREFIX, HR_BUCKET)
             if re.search(r'/NHDPLUS_H_%s_HU%d(_\d+)?_GPKG\.zip$' % (hu4, len(hu4)), k)]
    if not found:
        raise SystemExit('no NHDPlus HR GeoPackage for HU%d %s under %s' % (len(hu4), hu4, HR_PREFIX))
    return max(found)


def gpkg_geom(b):
    """A GeoPackage geometry blob (GP header + WKB, Z / M allowed) as a 2-D shapely geometry, or None."""
    if b is None or len(b) < 8 or b[:2] != b'GP' or b[3] & 0x10:
        return None
    g = shapely.force_2d(shapely.from_wkb(bytes(b[8 + GPKG_ENVELOPE[(b[3] >> 1) & 7]:])))
    if g.is_empty:
        return None
    return g if g.is_valid else shapely.make_valid(g)


def gpkg_table(con, table):
    """(Rec over the table's columns, iterator of (values, geometry or None)) for one GeoPackage table."""
    cols = [r[1] for r in con.execute('PRAGMA table_info("%s")' % table)]
    if not cols:
        raise SystemExit('table %s not in the GeoPackage' % table)
    gcol = con.execute('SELECT column_name FROM gpkg_geometry_columns WHERE table_name = ?', (table,)).fetchone()
    gi = cols.index(gcol[0]) if gcol else None
    rec = Rec([c for i, c in enumerate(cols) if i != gi])
    for c in ('OBJECTID', 'VPUID') + tuple(c for c in cols if c.endswith('_description')):
        rec.unused.discard(c.lower())                                   # known, not stored

    def rows():
        for row in con.execute('SELECT * FROM "%s"' % table):
            row = list(row)
            g = gpkg_geom(row.pop(gi)) if gi is not None else None
            yield row, g
    return rec, rows()


def hr_id(v):
    """NHDPlusID as stored in the GeoPackage (a REAL holding a 14-digit integer, exact below 2^53) -> int."""
    return None if v in (None, '') else int(round(float(v)))


def load_hr(gpkg, hu4, d, db, layers, simplify):
    import sqlite3
    con = sqlite3.connect('file:%s?mode=ro' % gpkg.replace('\\', '/'), uri=True)
    written = []
    if 'flowline' in layers:
        # a flowline names the waterbody / area it runs through by Permanent_Identifier; NHDPlusID is the comid here
        wb = {}
        for t in ('NHDWaterbody', 'NHDArea'):
            cols = [r[1].lower() for r in con.execute('PRAGMA table_info("%s")' % t)]
            if 'nhdplusid' in cols and 'permanent_identifier' in cols:
                wb.update({str(k): hr_id(v) for k, v in con.execute(
                    'SELECT Permanent_Identifier, NHDPlusID FROM "%s"' % t)})
        rec, rows = gpkg_table(con, 'NHDFlowline')
        out = os.path.join(d, 'ENVMAP_WRITE_nhd_flowline_%s.sql' % hu4)
        cols = ['comid', 'nhd_release', 'vpu_id', 'fdate', 'resolution', 'gnis_id', 'gnis_name', 'length_km', 'reach_code',
                'flow_dir', 'wb_area_comid', 'ftype', 'fcode', 'enabled', 'nhd_flowline_shape']
        w = SqlWriter(out, db, 'nhd_flowline', cols, keys={'comid'}, binlog=False)
        skipped = 0
        for v, g in rows:
            comid = hr_id(rec.get(v, 'NHDPlusID'))
            if g is None or not comid:
                skipped += 1
                continue
            fcode = rec.get(v, 'FCode', kind='int')
            for n in ('FType', 'Shape_Length', 'Permanent_Identifier', 'MainPath', 'InNetwork', 'VisibilityFilter',
                      'Resolution'):
                rec.get(v, n)                                          # ftype from fcode; resolution as text below
            res = rec.get(v, 'Resolution_description', kind='str')
            wbid = rec.get(v, 'WBArea_Permanent_Identifier', kind='str')
            w.add({'comid': comid, 'nhd_release': 'HR', 'vpu_id': hu4,
                   'fdate': rec.get(v, 'FDate', kind='date'), 'resolution': res,
                   'gnis_id': rec.get(v, 'GNIS_ID', kind='str'), 'gnis_name': rec.get(v, 'GNIS_Name', kind='str'),
                   'length_km': rec.get(v, 'LengthKM', kind='float'), 'reach_code': rec.get(v, 'ReachCode', kind='str'),
                   'flow_dir': {1: 1, 0: 0}.get(rec.get(v, 'FlowDir', kind='int')),
                   'wb_area_comid': wb.get(wbid) if wbid else None, 'ftype': fcode // 100 if fcode else None,
                   'fcode': fcode, 'enabled': flag(rec.get(v, 'Enabled')), 'nhd_flowline_shape': Raw(geom_sql(g))})
        report('nhd_flowline', rec, w.close(), skipped)
        written.append(out)
    if 'catchment' in layers:
        rec, rows = gpkg_table(con, 'NHDPlusCatchment')
        out = os.path.join(d, 'ENVMAP_WRITE_nhd_catchment_%s.sql' % hu4)
        cols = ['feature_id', 'nhd_release', 'vpu_id', 'grid_code', 'source_fc', 'area_sq_km', 'nhd_catchment_shape']
        w = SqlWriter(out, db, 'nhd_catchment', cols, keys={'feature_id'}, binlog=False)
        skipped = 0
        for v, g in rows:
            fid = hr_id(rec.get(v, 'NHDPlusID'))
            rec.get(v, 'SHAPE_Length'), rec.get(v, 'SHAPE_Area')
            if g is None or not fid:
                skipped += 1
                continue
            if simplify:
                g = shapely.simplify(g, simplify, preserve_topology=True)
            w.add({'feature_id': fid, 'nhd_release': 'HR', 'vpu_id': hu4, 'grid_code': rec.get(v, 'GridCode', kind='int'),
                   'source_fc': rec.get(v, 'SourceFC', kind='str'), 'area_sq_km': rec.get(v, 'AreaSqKm', kind='float'),
                   'nhd_catchment_shape': Raw(geom_sql(g))})
        report('nhd_catchment', rec, w.close(), skipped)
        written.append(out)
    if 'plusflow' in layers:
        rec, rows = gpkg_table(con, 'NHDPlusFlow')
        out = os.path.join(d, 'ENVMAP_WRITE_nhd_plusflow_%s.sql' % hu4)
        cols = ['from_comid', 'to_comid', 'nhd_release', 'vpu_id', 'node_number', 'delta_level', 'direction',
                'gap_dist_km', 'has_geo']
        w = SqlWriter(out, db, 'nhd_plusflow', cols, keys={'from_comid', 'to_comid'}, binlog=False)
        bad = 0
        for v, _ in rows:
            f, t = hr_id(rec.get(v, 'FromNHDPID')) or 0, hr_id(rec.get(v, 'ToNHDPID')) or 0
            for n in ('FromVPUID', 'ToVPUID', 'FromPermID', 'ToPermID'):
                rec.get(v, n)
            if f == 0 and t == 0:
                bad += 1
                continue
            w.add({'from_comid': f, 'to_comid': t, 'nhd_release': 'HR', 'vpu_id': hu4,
                   'node_number': hr_id(rec.get(v, 'NodeNumber')), 'delta_level': rec.get(v, 'DeltaLevel', kind='int'),
                   'direction': rec.get(v, 'Direction', kind='int'), 'gap_dist_km': rec.get(v, 'GapDistKm', kind='float'),
                   'has_geo': flag(rec.get(v, 'HasGeo'))})
        report('nhd_plusflow', rec, w.close(), bad)
        written.append(out)
    if 'vaa' in layers:
        rec, rows = gpkg_table(con, 'NHDPlusFlowlineVAA')
        out = os.path.join(d, 'ENVMAP_WRITE_nhd_vaa_%s.sql' % hu4)
        vaa = [(c, k, *n) + (('Thinner',) if c == 'thinner_code' else ()) for c, k, *n in VAA]
        cols = ['comid', 'nhd_release', 'vpu_id'] + [c for c, *_ in vaa] + [c for c, *_ in ELEV]
        w = SqlWriter(out, db, 'nhd_flowline_vaa', cols, keys={'comid'}, binlog=False)
        for v, _ in rows:
            rec.get(v, 'StatusFlag')
            row = {'comid': hr_id(rec.get(v, 'NHDPlusID')), 'nhd_release': 'HR', 'vpu_id': hu4}
            row.update({c: rec.get(v, *n, kind=k) for c, k, *n in vaa})
            for c in ('hydro_seq', 'level_path_id', 'terminal_path_id', 'up_level_path_id', 'up_hydro_seq',
                      'dn_level_path_id', 'dn_minor_hydro_seq', 'dn_hydro_seq'):
                if row[c] is not None:
                    row[c] = float(hr_id(row[c]))
            if row['divergence'] not in (None, 0, 1, 2):
                row['divergence'] = None
            for c in ('stream_order', 'stream_calc', 'stream_level', 'dn_level'):
                if row[c] is not None and row[c] < 0:
                    row[c] = None
            row.update({c: rec.get(v, *n, kind=k) for c, k, *n in ELEV})
            if row['comid']:
                w.add(row)
        report('nhd_flowline_vaa', rec, w.close(), 0)
        written.append(out)
    con.close()
    return written


# ---------------------------------------------------------------------------------------------------- CHN (Canada)
CHN_URL = 'https://ftp.maps.canada.ca/pub/nrcan_rncan/vector/chn_rhc/workunit_unitetravail/chn_rhc_%s.zip'
UUID_RE = re.compile(r'^[0-9a-fA-F]{8}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{12}$')


def uuid_sql(v):
    """A CHN UUID text -> Raw UUID_TO_BIN('...') (BINARY(16), no swap), or None."""
    if v in (None, ''):
        return None
    v = str(v).strip()
    if not UUID_RE.match(v):
        raise SystemExit('not a UUID: %r' % v[:60])
    return Raw("UUID_TO_BIN('%s')" % v.lower())


def chn_flag(v):
    """CHN booleans: 'True' / 'False' text or 0 / 1 -> 1 / 0 / None."""
    return flag(v)


def load_chn(gpkg, unit, d, db, simplify):
    import sqlite3
    con = sqlite3.connect('file:%s?mode=ro' % gpkg.replace('\\', '/'), uri=True)
    written = []

    def table(name, tbl, cols, row_of, shape_col=None, simp=False):
        rec, rows = gpkg_table(con, name)
        for c in ('fid', 'md_id', 'code_spec', 'feature_type_fr', 'name_source', 'last_validation_date'):
            rec.unused.discard(c)
        out = os.path.join(d, 'ENVMAP_WRITE_%s_%s.sql' % (tbl, unit))
        w = SqlWriter(out, db, tbl, cols, keys={cols[0]}, binlog=False)
        skipped = 0
        for v, g in rows:
            if shape_col:
                if g is None:
                    skipped += 1
                    continue
                if simp and simplify:
                    g = shapely.simplify(g, simplify, preserve_topology=True)
            row = row_of(rec, v)
            if row is None:
                skipped += 1
                continue
            row['last_validation_date'] = rec.get(v, 'last_validation_date', kind='date')
            if shape_col:
                row[shape_col] = Raw(geom_sql(g))
            w.add(row)
        report(tbl, rec, w.close(), skipped, 'no geometry' if shape_col else 'flowline not in this file (stale build)')
        written.append(out)

    def names(rec, v):
        return {'name_id': rec.get(v, 'name_id', kind='str'), 'name_en': rec.get(v, 'name_en', kind='str'),
                'name_fr': rec.get(v, 'name_fr', kind='str')}

    def work_unit(rec, v):
        for n in ('feature_id', 'ocean_fr', 'wscmdaname_fr', 'wscsdaname_fr', 'wscssdaname_fr'):
            rec.get(v, n)                                              # known, not stored
        return {'work_unit_code': rec.get(v, 'work_unit_code', kind='str'),
                'to_work_unit_code': rec.get(v, 'to_work_unit_code', kind='str'), 'grade': rec.get(v, 'grade', kind='str'),
                'area_sq_km': rec.get(v, 'area_sq_km', kind='float'), 'wsc_mda': rec.get(v, 'wscmda', kind='str'),
                'wsc_sda': rec.get(v, 'wscsda', kind='str'), 'wsc_ssda': rec.get(v, 'wscssda', kind='str'),
                'fda': rec.get(v, 'fda', kind='str'), 'ocean_en': rec.get(v, 'ocean_en', kind='str'),
                'wsc_mda_name_en': rec.get(v, 'wscmdaname_en', kind='str'),
                'wsc_sda_name_en': rec.get(v, 'wscsdaname_en', kind='str'),
                'wsc_ssda_name_en': rec.get(v, 'wscssdaname_en', kind='str')}
    table('work_unit', 'chn_work_unit',
          ['work_unit_code', 'to_work_unit_code', 'grade', 'area_sq_km', 'wsc_mda', 'wsc_sda', 'wsc_ssda', 'fda',
           'ocean_en', 'wsc_mda_name_en', 'wsc_sda_name_en', 'wsc_ssda_name_en', 'last_validation_date',
           'chn_work_unit_shape'], work_unit, 'chn_work_unit_shape')

    def flowline(rec, v):
        fid = uuid_sql(rec.get(v, 'feature_id'))
        if fid is None:
            return None
        r = {'feature_id': fid, 'work_unit_code': rec.get(v, 'work_unit_code', kind='str') or unit,
             'catchment_id': uuid_sql(rec.get(v, 'catchment_id')), 'flowpath_id': uuid_sql(rec.get(v, 'flowpath_id')),
             'mainstem_id': uuid_sql(rec.get(v, 'mainstem_id')), 'waterbody_id': uuid_sql(rec.get(v, 'waterbody_id')),
             'catchment_aggregate_code': rec.get(v, 'catchment_aggregate_code', kind='str'),
             'feature_type': rec.get(v, 'feature_type', kind='int'),
             'feature_type_en': rec.get(v, 'feature_type_en', kind='str'),
             'permanency': rec.get(v, 'permanency', kind='int'), 'isolated': chn_flag(rec.get(v, 'isolated')),
             'flow_priority': rec.get(v, 'flow_priority', kind='int'),
             'flow_direction': rec.get(v, 'flow_direction', kind='int'),
             'from_node': uuid_sql(rec.get(v, 'from_node')), 'to_node': uuid_sql(rec.get(v, 'to_node')),
             'length_km': rec.get(v, 'length_km', kind='float'), 'slope': rec.get(v, 'slope', kind='float'),
             'md_id': rec.get(v, 'md_id', kind='str')}
        r.update(names(rec, v))
        return r
    table('flowline', 'chn_flowline',
          ['feature_id', 'work_unit_code', 'catchment_id', 'flowpath_id', 'mainstem_id', 'waterbody_id',
           'catchment_aggregate_code', 'feature_type', 'feature_type_en', 'permanency', 'isolated', 'name_id', 'name_en',
           'name_fr', 'flow_priority', 'flow_direction', 'from_node', 'to_node', 'length_km', 'slope',
           'last_validation_date', 'md_id', 'chn_flowline_shape'], flowline, 'chn_flowline_shape')

    # some files carry VAA rows of an older build whose flowlines were redrawn with new ids (01DH000, Nov 2026: 7,051
    # rows dated 2025-12-20): a VAA row is kept only when its flowline is in the same file
    flowline_ids = {str(r[0]).lower() for r in con.execute('SELECT feature_id FROM flowline') if r[0]}

    def vaa(rec, v):
        fid = rec.get(v, 'flowline_id', kind='str')
        rec.get(v, 'feature_id')
        if fid is None or fid.lower() not in flowline_ids:
            return None
        fl = uuid_sql(fid)
        div = rec.get(v, 'divergence', kind='int')
        return {'flowline_id': fl, 'to_flowline_id': uuid_sql(rec.get(v, 'to_flowline_id')),
                'work_unit_code': rec.get(v, 'work_unit_code', kind='str') or unit,
                'strahler_order': rec.get(v, 'strahler_order', kind='int'),
                'stream_level': rec.get(v, 'stream_level', kind='int'),
                'terminal_path_id': rec.get(v, 'terminal_path_id', kind='int'),
                'hydro_seq': rec.get(v, 'hydrosequence_id', kind='int'),
                'level_path_id': rec.get(v, 'level_path_id', kind='int'),
                'dn_level_path_id': rec.get(v, 'downstream_level_path_id', kind='int'),
                'dn_hydro_seq': rec.get(v, 'downstream_main_path_hydro_seq', kind='int'),
                'dn_minor_hydro_seq': rec.get(v, 'downstream_minor_path_hydro_seq', kind='int'),
                'start_flag': rec.get(v, 'start_flag', kind='int'), 'terminal_flag': rec.get(v, 'terminal_flag', kind='int'),
                'divergence': div if div in (0, 1, 2) else None,
                'return_divergence': rec.get(v, 'return_divergence', kind='int'),
                'arbolate_sum_km': rec.get(v, 'arbolate_sum_length_km', kind='float'),
                'arbolate_sum_area_sq_km': rec.get(v, 'arbolate_sum_area_sq_km', kind='float'),
                'path_length_km': rec.get(v, 'path_length', kind='float')}
    table('flowline_vaa', 'chn_flowline_vaa',
          ['flowline_id', 'to_flowline_id', 'work_unit_code', 'strahler_order', 'stream_level', 'terminal_path_id',
           'hydro_seq', 'level_path_id', 'dn_level_path_id', 'dn_hydro_seq', 'dn_minor_hydro_seq', 'start_flag',
           'terminal_flag', 'divergence', 'return_divergence', 'arbolate_sum_km', 'arbolate_sum_area_sq_km',
           'path_length_km', 'last_validation_date'], vaa)

    def catchment(rec, v):
        fid = uuid_sql(rec.get(v, 'feature_id'))
        return None if fid is None else {
            'feature_id': fid, 'work_unit_code': rec.get(v, 'work_unit_code', kind='str') or unit,
            'mainstem_id': uuid_sql(rec.get(v, 'mainstem_id')),
            'catchment_aggregate_code': rec.get(v, 'catchment_aggregate_code', kind='str'),
            'area_sq_km': rec.get(v, 'area_sq_km', kind='float')}
    table('catchment', 'chn_catchment',
          ['feature_id', 'work_unit_code', 'mainstem_id', 'catchment_aggregate_code', 'area_sq_km',
           'last_validation_date', 'chn_catchment_shape'], catchment, 'chn_catchment_shape', simp=True)

    def waterbody(rec, v):
        fid = uuid_sql(rec.get(v, 'feature_id'))
        if fid is None:
            return None
        r = {'feature_id': fid, 'work_unit_code': rec.get(v, 'work_unit_code', kind='str') or unit,
             'mainstem_id': uuid_sql(rec.get(v, 'mainstem_id')), 'feature_type': rec.get(v, 'feature_type', kind='int'),
             'feature_type_en': rec.get(v, 'feature_type_en', kind='str'),
             'permanency': rec.get(v, 'permanency', kind='int'), 'isolated': chn_flag(rec.get(v, 'isolated')),
             'visibility_filter': rec.get(v, 'visibility_filter', kind='int'),
             'area_sq_km': rec.get(v, 'area_sq_km', kind='float')}
        r.update(names(rec, v))
        return r
    table('waterbody', 'chn_waterbody',
          ['feature_id', 'work_unit_code', 'mainstem_id', 'feature_type', 'feature_type_en', 'permanency', 'isolated',
           'name_id', 'name_en', 'name_fr', 'visibility_filter', 'area_sq_km', 'last_validation_date',
           'chn_waterbody_shape'], waterbody, 'chn_waterbody_shape')

    def hydroloc(rec, v):
        fid = uuid_sql(rec.get(v, 'feature_id'))
        if fid is None:
            return None
        r = {'feature_id': fid, 'work_unit_code': rec.get(v, 'work_unit_code', kind='str') or unit,
             'mainstem_id': uuid_sql(rec.get(v, 'mainstem_id')),
             'catchment_aggregate_code': rec.get(v, 'catchment_aggregate_code', kind='str'),
             'feature_type': rec.get(v, 'feature_type', kind='int'),
             'feature_type_en': rec.get(v, 'feature_type_en', kind='str'),
             'station_id': rec.get(v, 'station_id', kind='str'), 'obstacle_id': uuid_sql(rec.get(v, 'obstacle_id')),
             'is_nexus': chn_flag(rec.get(v, 'is_nexus')),
             'is_work_unit_connector': chn_flag(rec.get(v, 'is_work_unit_connector')),
             'is_watershed_outlet': chn_flag(rec.get(v, 'is_watershed_outlet')),
             'is_waterbody_outlet': chn_flag(rec.get(v, 'is_waterbody_outlet')),
             'start_flag': rec.get(v, 'start_flag', kind='int'), 'terminal_flag': rec.get(v, 'terminal_flag', kind='int')}
        r.update(names(rec, v))
        return r
    table('hydrolocation', 'chn_hydrolocation',
          ['feature_id', 'work_unit_code', 'mainstem_id', 'catchment_aggregate_code', 'feature_type', 'feature_type_en',
           'station_id', 'obstacle_id', 'name_id', 'name_en', 'name_fr', 'is_nexus', 'is_work_unit_connector',
           'is_watershed_outlet', 'is_waterbody_outlet', 'start_flag', 'terminal_flag', 'last_validation_date',
           'chn_hydrolocation_shape'], hydroloc, 'chn_hydrolocation_shape')
    con.close()
    return written


# ---------------------------------------------------------------------------------------------------- NHN (Canada)
NHN_URL = 'https://ftp.maps.canada.ca/pub/nrcan_rncan/vector/geobase_nhn_rhn/shp_en/%s/nhn_rhn_%s_shp_en.zip'
HEX32 = re.compile(r'^[0-9a-fA-F]{32}$')
BAD_NIDS = []                                   # malformed ids seen (01AD000 has '...40cX'): reported, stored NULL


def nid_sql(v):
    """An NHN 32-hex feature id -> Raw UNHEX('...') (BINARY(16)), or None (empty or malformed; malformed ones are
    collected in BAD_NIDS: a feature whose own id is bad is skipped, a bad junction reference is stored NULL)."""
    if v in (None, ''):
        return None
    v = str(v).strip()
    if not v:
        return None
    if not HEX32.match(v):
        BAD_NIDS.append(v[:60])
        return None
    return Raw("UNHEX('%s')" % v.lower())


def nhn_layer(src, suffix):
    """The one shapefile of the unit whose name ends with _<suffix>.shp, or None when the unit has no such layer."""
    hits = []
    for d, _, files in os.walk(src):
        hits += [os.path.join(d, f) for f in files if f.lower().endswith('_' + suffix.lower() + '.shp')]
    if len(hits) > 1:
        raise SystemExit('expected one *_%s.shp under %s, found %d' % (suffix, src, len(hits)))
    return hits[0] if hits else None


def load_nhn(src, unit, d, db):
    written = []
    common = ('VALDATE', 'ACQTECH', 'DATASETNAM', 'ACCURACY', 'PROVIDER', 'METACOVER', 'GEONAMEDB', 'IDDATE', 'NAMEDATE')

    def layer(suffix, tbl, cols, row_of, shape_col, w=None):
        path = nhn_layer(src, suffix)
        if path is None:
            print('  %-18s not in this unit' % suffix)
            return w
        r = reader(path)
        rec = Rec([f[0] for f in r.fields[1:]])
        own = w is None
        if own:
            out = os.path.join(d, 'ENVMAP_WRITE_%s_%s.sql' % (tbl, unit))
            w = SqlWriter(out, db, tbl, cols, keys={cols[0]}, binlog=False)
            written.append(out)
        before, skipped = w.rows, 0
        for v, g in shapes(r):
            if g is None or g.is_empty:
                skipped += 1
                continue
            for n in common:
                rec.get(v, n)
            row = row_of(rec, v)
            if row is None:
                skipped += 1
                continue
            row[shape_col] = Raw(geom_sql(g))
            w.add(row)
        report('%s (%s)' % (tbl, suffix), rec, w.rows - before, skipped, 'no geometry or malformed id')
        if own:
            w.close()
        return w

    def base(rec, v, key='NID'):
        nid = nid_sql(rec.get(v, key, kind='str'))
        return None if nid is None else {'nid': nid, 'work_unit_code': unit}

    def wu(rec, v):
        prov = [rec.get(v, 'PROVCD_%d' % i, kind='str') for i in range(1, 5)]
        return {'work_unit_code': unit, 'provinces': ','.join(x for x in prov if x) or None,
                'edition': rec.get(v, 'EDITION', kind='str'), 'version': rec.get(v, 'VERSION', kind='str'),
                'valdate': rec.get(v, 'VALDATE', kind='str')}
    layer('WORKUNIT_LIMIT_2', 'nhn_work_unit',
          ['work_unit_code', 'provinces', 'edition', 'version', 'valdate', 'nhn_work_unit_shape'], wu,
          'nhn_work_unit_shape')

    def flow(rec, v):
        r = base(rec, v)
        if r:
            r.update({'flow_type': rec.get(v, 'TYPE', kind='int'), 'direction': rec.get(v, 'DIRECTION', kind='int'),
                      'isolated': rec.get(v, 'ISOLATED', kind='int'), 'priority': rec.get(v, 'PRIORITY', kind='int'),
                      'from_junction': nid_sql(rec.get(v, 'FROM_JUNCT', kind='str')),
                      'to_junction': nid_sql(rec.get(v, 'TO_JUNCT', kind='str')),
                      'name_id_1': rec.get(v, 'NAMEID_1', kind='str'), 'name_1': rec.get(v, 'NAME_1', kind='str'),
                      'name_id_2': rec.get(v, 'NAMEID_2', kind='str'), 'name_2': rec.get(v, 'NAME_2', kind='str'),
                      'valdate': rec.get(v, 'VALDATE', kind='str'), 'accuracy': rec.get(v, 'ACCURACY', kind='int')})
        return r
    layer('HN_NLFLOW_1', 'nhn_flow',
          ['nid', 'work_unit_code', 'flow_type', 'direction', 'isolated', 'priority', 'from_junction', 'to_junction',
           'name_id_1', 'name_1', 'name_id_2', 'name_2', 'valdate', 'accuracy', 'nhn_flow_shape'], flow, 'nhn_flow_shape')

    def junction(rec, v):
        r = base(rec, v)
        if r:
            r['junction_type'] = rec.get(v, 'TYPE', kind='int')
        return r
    layer('HN_HYDROJUNCT_0', 'nhn_junction', ['nid', 'work_unit_code', 'junction_type', 'nhn_junction_shape'],
          junction, 'nhn_junction_shape')

    def waterbody(rec, v):
        r = base(rec, v)
        if r:
            r.update({'definition': rec.get(v, 'DEFINITION', kind='int'), 'type_text': rec.get(v, 'TYPE_TEXT', kind='str'),
                      'permanency': rec.get(v, 'PERMANENCY', kind='int'), 'isolated': rec.get(v, 'ISOLATED', kind='int'),
                      'lake_id_1': rec.get(v, 'LAKEID_1', kind='str'), 'lake_name_1': rec.get(v, 'LAKENAME_1', kind='str'),
                      'lake_id_2': rec.get(v, 'LAKEID_2', kind='str'), 'lake_name_2': rec.get(v, 'LAKENAME_2', kind='str'),
                      'river_id_1': rec.get(v, 'RIVID_1', kind='str'), 'river_name_1': rec.get(v, 'RIVNAME_1', kind='str'),
                      'river_id_2': rec.get(v, 'RIVID_2', kind='str'), 'river_name_2': rec.get(v, 'RIVNAME_2', kind='str'),
                      'valdate': rec.get(v, 'VALDATE', kind='str')})
        return r
    layer('HD_WATERBODY_2', 'nhn_waterbody',
          ['nid', 'work_unit_code', 'definition', 'type_text', 'permanency', 'isolated', 'lake_id_1', 'lake_name_1',
           'lake_id_2', 'lake_name_2', 'river_id_1', 'river_name_1', 'river_id_2', 'river_name_2', 'valdate',
           'nhn_waterbody_shape'], waterbody, 'nhn_waterbody_shape')

    ocols = ['nid', 'work_unit_code', 'source_layer', 'geom_dim', 'obstacle_type', 'type_text', 'status', 'name_id_1',
             'name_1', 'valdate', 'nhn_obstacle_shape']
    out = os.path.join(d, 'ENVMAP_WRITE_nhn_obstacle_%s.sql' % unit)
    w = SqlWriter(out, db, 'nhn_obstacle', ocols, keys={'nid'}, binlog=False)
    written.append(out)
    for src_layer, prefix in (('obstacle', 'HD_OBSTACLE'), ('manmade', 'HD_MANMADE')):
        for dim in (0, 1, 2):
            def obstacle(rec, v, src_layer=src_layer, dim=dim):
                r = base(rec, v)
                if r:
                    rec.get(v, 'NAMEID_2'), rec.get(v, 'NAME_2')
                    r.update({'source_layer': src_layer, 'geom_dim': dim, 'obstacle_type': rec.get(v, 'TYPE', kind='int'),
                              'type_text': rec.get(v, 'TYPE_TEXT', kind='str'), 'status': rec.get(v, 'STATUS', kind='int'),
                              'name_id_1': rec.get(v, 'NAMEID_1', kind='str'), 'name_1': rec.get(v, 'NAME_1', kind='str'),
                              'valdate': rec.get(v, 'VALDATE', kind='str')})
                return r
            layer('%s_%d' % (prefix, dim), 'nhn_obstacle', ocols, obstacle, 'nhn_obstacle_shape', w)
    w.close()
    if BAD_NIDS:
        print('  %d malformed NHN ids stored NULL / rows skipped: %s' % (len(BAD_NIDS), ', '.join(BAD_NIDS[:5])))
    return written


# ---------------------------------------------------------------------------------------------------- plain NHD HR
NHD_URL = HR_BUCKET + 'StagedProducts/Hydrography/NHD/HU4/GPKG/NHD_H_%s_HU4_GPKG.zip'


def load_nhdh(gpkg, hu4, d, db):
    """Plain NHD High Resolution of one HU4 (Alaska): flowlines, NHDFlow links, waterbodies + areas, points + lines."""
    import sqlite3
    con = sqlite3.connect('file:%s?mode=ro' % gpkg.replace('\\', '/'), uri=True)
    written = []
    known = ('SHAPE_Length', 'SHAPE_Area', 'resolution_description', 'flowdir_description', 'mainpath_description',
             'innetwork_description', 'visibilityfilter_description', 'fcode_description', 'visibilityfilter')

    def table(layers, tbl, cols, row_of, shape_col):
        out = os.path.join(d, 'ENVMAP_WRITE_%s_%s.sql' % (tbl, hu4))
        w = SqlWriter(out, db, tbl, cols, keys={cols[0]} if shape_col else {cols[0], cols[1]}, binlog=False)
        for layer, src in layers:
            rec, rows = gpkg_table(con, layer)
            before, skipped = w.rows, 0
            for v, g in rows:
                for n in known:
                    rec.get(v, n)
                if shape_col and g is None:
                    skipped += 1
                    continue
                row = row_of(rec, v, src)
                if row is None:
                    skipped += 1
                    continue
                if shape_col:
                    row[shape_col] = Raw(geom_sql(g))
                w.add(row)
            report('%s (%s)' % (tbl, layer), rec, w.rows - before, skipped, 'no geometry or id')
        w.close()
        written.append(out)

    def common(rec, v):
        pid = rec.get(v, 'permanent_identifier', kind='str')
        return None if not pid else {'permanent_identifier': pid[:40], 'hu4': hu4,
                                     'fdate': rec.get(v, 'fdate', kind='date'),
                                     'gnis_id': rec.get(v, 'gnis_id', kind='str'),
                                     'gnis_name': rec.get(v, 'gnis_name', kind='str'),
                                     'ftype': rec.get(v, 'ftype', kind='int'), 'fcode': rec.get(v, 'fcode', kind='int')}

    def flowline(rec, v, _):
        r = common(rec, v)
        if r:
            r.update({'reach_code': rec.get(v, 'reachcode', kind='str'), 'resolution': rec.get(v, 'resolution', kind='int'),
                      'length_km': rec.get(v, 'lengthkm', kind='float'), 'flow_dir': rec.get(v, 'flowdir', kind='int'),
                      'wb_area_permanent_identifier': rec.get(v, 'wbarea_permanent_identifier', kind='str'),
                      'main_path': rec.get(v, 'mainpath', kind='int'), 'in_network': rec.get(v, 'innetwork', kind='int'),
                      'enabled': flag(rec.get(v, 'Enabled'))})
        return r
    table([('NHDFlowline', None)], 'nhdh_flowline',
          ['permanent_identifier', 'hu4', 'reach_code', 'fdate', 'resolution', 'gnis_id', 'gnis_name', 'length_km',
           'flow_dir', 'wb_area_permanent_identifier', 'ftype', 'fcode', 'main_path', 'in_network', 'enabled',
           'nhdh_flowline_shape'], flowline, 'nhdh_flowline_shape')

    def flow(rec, v, _):
        f, t = rec.get(v, 'from_permanent_identifier', kind='str'), rec.get(v, 'to_permanent_identifier', kind='str')
        rec.get(v, 'direction_description')
        if not f or not t:
            return None
        return {'from_permanent_identifier': f[:40], 'to_permanent_identifier': t[:40], 'hu4': hu4,
                'direction': rec.get(v, 'direction', kind='int'), 'delta_level': rec.get(v, 'deltalevel', kind='int')}
    table([('NHDFlow', None)], 'nhdh_flow',
          ['from_permanent_identifier', 'to_permanent_identifier', 'hu4', 'direction', 'delta_level'], flow, None)

    def waterbody(rec, v, src):
        r = common(rec, v)
        if r:
            rec.get(v, 'resolution')
            r.update({'source_layer': src, 'reach_code': rec.get(v, 'reachcode', kind='str'),
                      'area_sq_km': rec.get(v, 'areasqkm', kind='float'), 'elevation': rec.get(v, 'elevation', kind='float')})
        return r
    table([('NHDWaterbody', 'waterbody'), ('NHDArea', 'area')], 'nhdh_waterbody',
          ['permanent_identifier', 'source_layer', 'hu4', 'reach_code', 'fdate', 'gnis_id', 'gnis_name', 'area_sq_km',
           'elevation', 'ftype', 'fcode', 'nhdh_waterbody_shape'], waterbody, 'nhdh_waterbody_shape')

    def feature(rec, v, src):
        r = common(rec, v)
        if r:
            rec.get(v, 'resolution'), rec.get(v, 'lengthkm')
            r.update({'source_layer': src, 'reach_code': rec.get(v, 'reachcode', kind='str')})
        return r
    table([('NHDPoint', 'point'), ('NHDLine', 'line')], 'nhdh_feature',
          ['permanent_identifier', 'source_layer', 'hu4', 'reach_code', 'fdate', 'gnis_id', 'gnis_name', 'ftype', 'fcode',
           'nhdh_feature_shape'], feature, 'nhdh_feature_shape')
    con.close()
    return written


# ---------------------------------------------------------------------------------------------------- INEGI (Mexico)
INEGI_URL = ('https://www.inegi.org.mx/contenidos/productos/prod_serv/contenidos/espanol/bvinegi/productos/geografia/'
             'hidrogeolo/region_hidrografica/%d_s.zip')
INEGI_UPC0 = 702825006975   # RH01 = 702825006976 ... RH37 = 702825007012 (INEGI catalogue, Dec 2026)
INEGI_LAYERS = ('subc', 'hl', 'dr', 'ha', 'to')


def inegi_files(src):
    """{cve_subc: {layer: path}} of every sub-basin folder under an extracted region zip (files <CVE>_<layer>.shp)."""
    found = {}
    for d, _, files in os.walk(src):
        for f in files:
            m = re.fullmatch(r'(RH\d\d[A-Za-z]{2})_(subc|hl|dr|ha|to)\.shp', f, re.I)
            if m:
                cve = m.group(1)[:4].upper() + m.group(1)[4].upper() + m.group(1)[5].lower()
                found.setdefault(cve, {})[m.group(2).lower()] = os.path.join(d, f)
    return found


def single_line(g):
    """LINESTRING of a line geometry: parts merged; if they do not join, the longest part (counted by the caller)."""
    if g.geom_type == 'LineString':
        return g, False
    merged = shapely.line_merge(g) if g.geom_type == 'MultiLineString' else g
    if merged.geom_type == 'LineString':
        return merged, False
    parts = [x for x in getattr(merged, 'geoms', []) if x.geom_type == 'LineString']
    return (max(parts, key=lambda x: x.length), True) if parts else (None, True)


def first_point(g):
    if g.geom_type == 'Point':
        return g
    pts = [x for x in getattr(g, 'geoms', []) if x.geom_type == 'Point']
    return pts[0] if pts else None


def load_inegi(src, rh, d, db):
    """INEGI Red Hidrográfica 1:50 000 ed. 2.0 of one Región Hidrológica: every sub-basin folder -> inegi_*."""
    subs = inegi_files(src)
    if not subs:
        raise SystemExit('no INEGI sub-basin shapefiles under %s' % src)
    tables = {
        'subc': ('inegi_subbasin', ['cve_subc', 'cve_rh', 'rh_name', 'cve_cue', 'basin_name', 'subbasin_name', 'area_km2',
                                    'perimeter_km', 'basin_type', 'drain_to_1', 'outlets_1', 'drain_to_2', 'outlets_2',
                                    'drain_to_3', 'outlets_3', 'drain_to_4', 'outlets_4', 'total_outlets',
                                    'inegi_subbasin_shape'], {'cve_subc'}),
        'hl': ('inegi_flowline', ['id', 'cve_subc', 'clave50k', 'tipo', 'entidad', 'fc', 'condicion', 'edicion', 'fdate',
                                  'length_m', 'id_drena', 'flow_dir', 'enabled', 'desc_enabl', 'cali_repr', 'sequence_id',
                                  'stream_order', 'stream_level', 'arb_sum_m', 'path_len_m', 'inegi_flowline_shape'], {'id'}),
        'dr': ('inegi_drain_point', ['cve_subc', 'id_drena', 'id', 'tipo', 'condicion', 'arb_sum', 'num_lines',
                                     'inegi_drain_point_shape'], {'cve_subc', 'id_drena'}),
        'ha': ('inegi_waterbody', ['cve_subc', 'idbd', 'fc', 'condicion', 'inegi_waterbody_shape'], {'cve_subc', 'idbd'}),
        'to': ('inegi_place_name', ['identifica', 'cve_subc', 'fc', 'clase', 'termino', 'nombre', 'nombre_completo',
                                    'nombre_regional', 'cali_repr', 'carta', 'cve_edo', 'nom_edo', 'cve_mun', 'nom_mun',
                                    'inegi_place_name_shape'], {'identifica'}),
    }
    writers, written, counts = {}, [], {}
    for lay, (tbl, cols, keys) in tables.items():
        out = os.path.join(d, 'ENVMAP_WRITE_%s_%s.sql' % (tbl, rh))
        writers[lay] = SqlWriter(out, db, tbl, cols, keys=keys, binlog=False)
        written.append(out)
        counts[lay] = [0, 0]
    not_stored, broken = {}, 0

    def subc(rec, v, g, cve):
        r = {'cve_subc': rec.get(v, 'CVE_SUBCUE', kind='str') or cve, 'cve_rh': rec.get(v, 'CVE_RH', kind='str'),
             'rh_name': rec.get(v, 'RH', kind='str'), 'cve_cue': rec.get(v, 'CVE_CUE', kind='str'),
             'basin_name': rec.get(v, 'CUENCA', kind='str'), 'subbasin_name': rec.get(v, 'SUBCUENCA', kind='str'),
             'area_km2': rec.get(v, 'AREA_KM2', kind='float'), 'perimeter_km': rec.get(v, 'PERIMETRO', kind='float'),
             'basin_type': rec.get(v, 'TIPO', kind='str'), 'total_outlets': rec.get(v, 'TOT_DESC', kind='int'),
             'inegi_subbasin_shape': Raw(geom_sql(g))}
        rec.get(v, 'ID'), rec.get(v, 'CVE_SUBC')
        for i in range(1, 5):
            to = rec.get(v, 'DRENAJE%d' % i, kind='str')
            r['drain_to_%d' % i] = None if to in (None, '-') else to
            n = rec.get(v, 'DESCARGA%d' % i, kind='int')
            r['outlets_%d' % i] = n if r['drain_to_%d' % i] else None
        return r

    def hl(rec, v, g, cve):
        nonlocal broken
        line, cut = single_line(g)
        broken += cut
        if line is None or rec.get(v, 'ID', kind='int') is None:
            return None
        return {'id': rec.get(v, 'ID', kind='int'), 'cve_subc': rec.get(v, 'CVE_SUBC', kind='str') or cve,
                'clave50k': rec.get(v, 'CLAVE50K', kind='str'), 'tipo': rec.get(v, 'TIPO', kind='int'),
                'entidad': rec.get(v, 'ENTIDAD', kind='str'), 'fc': rec.get(v, 'FC', kind='int'),
                'condicion': rec.get(v, 'CONDICION', kind='str'), 'edicion': rec.get(v, 'EDICION', kind='str'),
                'fdate': rec.get(v, 'FECHA', kind='date'), 'length_m': rec.get(v, 'LENGTHM', kind='float'),
                'id_drena': rec.get(v, 'ID_DRENA', kind='int'), 'flow_dir': rec.get(v, 'FLOWDIR', kind='int'),
                'enabled': rec.get(v, 'ENABLED', kind='int'), 'desc_enabl': rec.get(v, 'DESC_ENABL', kind='str'),
                'cali_repr': rec.get(v, 'CALI_REPR', kind='int'), 'sequence_id': rec.get(v, 'SEQUENCEID', kind='int'),
                'stream_order': rec.get(v, 'ORDER_1', kind='int'), 'stream_level': rec.get(v, 'LEVEL_1', kind='int'),
                'arb_sum_m': rec.get(v, 'ARBSUM_1', kind='float'), 'path_len_m': rec.get(v, 'PATHL_1', kind='float'),
                'inegi_flowline_shape': Raw(geom_sql(line))}

    def dr(rec, v, g, cve):
        pt, drena = first_point(g), rec.get(v, 'ID_DRENA', kind='int')
        if pt is None or drena is None:
            return None
        return {'cve_subc': rec.get(v, 'CVE_SUBC', kind='str') or cve, 'id_drena': drena, 'id': rec.get(v, 'ID', kind='int'),
                'tipo': rec.get(v, 'TIPO', kind='int'), 'condicion': rec.get(v, 'CONDICION', kind='str'),
                'arb_sum': rec.get(v, 'ARBSUM', kind='float'), 'num_lines': rec.get(v, 'NUM_LIN', kind='int'),
                'inegi_drain_point_shape': Raw(geom_sql(pt))}

    def ha(rec, v, g, cve):
        idbd = rec.get(v, 'IDBD', kind='int')
        if idbd is None:
            return None
        return {'cve_subc': cve, 'idbd': idbd, 'fc': rec.get(v, 'FC', kind='int'),
                'condicion': rec.get(v, 'CONDICION', kind='str'), 'inegi_waterbody_shape': Raw(geom_sql(g))}

    def to(rec, v, g, cve):
        pt, ident = first_point(g), rec.get(v, 'IDENTIFICA', kind='str')
        for n in ('JOIN_COUNT', 'LATITUD', 'LONGITUD', 'X_CCL', 'X_UTM', 'Y_CCL', 'Y_UTM', 'GEOMETRIA_', 'COMOD'):
            rec.get(v, n)
        if pt is None or ident is None:
            return None
        return {'identifica': ident, 'cve_subc': cve, 'fc': rec.get(v, 'FC', kind='str'),
                'clase': rec.get(v, 'CLASE', kind='str'), 'termino': rec.get(v, 'TERMINO_GE', kind='str'),
                'nombre': rec.get(v, 'NOMBRE', kind='str'), 'nombre_completo': rec.get(v, 'NOMBRE_COM', kind='str'),
                'nombre_regional': rec.get(v, 'NOMBRE_REG', kind='str'), 'cali_repr': rec.get(v, 'CALI_REPR', kind='str'),
                'carta': rec.get(v, 'CARTA', kind='str'), 'cve_edo': rec.get(v, 'CVE_EDO', kind='str'),
                'nom_edo': rec.get(v, 'NOM_EDOM', kind='str'), 'cve_mun': rec.get(v, 'CVE_MUN', kind='str'),
                'nom_mun': rec.get(v, 'NOM_MUNM', kind='str'), 'inegi_place_name_shape': Raw(geom_sql(pt))}

    row_of = {'subc': subc, 'hl': hl, 'dr': dr, 'ha': ha, 'to': to}
    for cve in sorted(subs):
        for lay in INEGI_LAYERS:
            path = subs[cve].get(lay)
            if path is None:
                continue
            r = reader(path)
            rec = Rec([f[0] for f in r.fields[1:]])
            for v, g in shapes(r):
                row = None if g is None or g.is_empty else row_of[lay](rec, v, g, cve)
                if row is None:
                    counts[lay][1] += 1
                    continue
                writers[lay].add(row)
                counts[lay][0] += 1
            if rec.unused:
                not_stored.setdefault(lay, set()).update(rec.unused)
    for w in writers.values():
        w.close()
    print('  %d sub-basins: %s' % (len(subs), ', '.join(sorted(subs))))
    for lay, (tbl, _, _) in tables.items():
        n, skipped = counts[lay]
        print('  %-18s %9d rows%s' % (tbl, n, ('  (%d skipped: no geometry or id)' % skipped) if skipped else ''))
        if lay in not_stored:
            print('    fields not stored:', ', '.join(sorted(not_stored[lay])))
    if broken:
        print('  %d flow lines in parts that do not join: longest part kept' % broken)
    return written


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('kind', choices=('vpu', 'wbd', 'hr', 'chn', 'nhn', 'nhd', 'inegi'))
    ap.add_argument('unit', help='VPU (03S), HU2 region (03), HU4 / Alaska HU8 for hr (0420, 19020101), CHN / NHN work unit')
    ap.add_argument('--workdir', default=r'F:\nhdplus')
    ap.add_argument('--download', action='store_true')
    ap.add_argument('--layers', default='flowline,catchment,plusflow,vaa')
    ap.add_argument('--levels', default='2,4,6,8,10,12')
    ap.add_argument('--simplify-catchment', type=float, default=0.0)
    ap.add_argument('--simplify', type=float, default=0.0)
    ap.add_argument('--db', default='geomap')
    ap.add_argument('--apply', metavar='docker:<container>')
    a = ap.parse_args()

    written = []
    if a.kind == 'vpu':
        vpu = a.unit.upper()
        if vpu not in VPU_DA:
            raise SystemExit('unknown VPU %s; one of %s' % (vpu, ' '.join(VPU_DA)))
        layers = [l.strip() for l in a.layers.split(',') if l.strip()]
        if set(layers) - set(COMPONENTS):
            raise SystemExit('--layers: one of ' + ','.join(COMPONENTS))
        d = os.path.join(a.workdir, vpu)
        src = os.path.join(d, 'files')
        if a.download:
            for comp, (key, size) in sorted(nhd_files(vpu, {COMPONENTS[l] for l in layers}).items()):
                print('%s: %s (%.0f MB)' % (comp, key.rsplit('/', 1)[1], size / 1048576))
                arc = fetch(NHD_BUCKET + key, os.path.join(d, key.rsplit('/', 1)[1]))
                extract(arc, src)
        print('VPU %s from %s' % (vpu, src))
        for l in layers:
            out = os.path.join(d, 'ENVMAP_WRITE_nhd_%s_%s.sql' % (l, vpu))
            if l == 'flowline':
                load_flowline(src, vpu, out, a.db)
            elif l == 'catchment':
                load_catchment(src, vpu, out, a.db, a.simplify_catchment)
            elif l == 'plusflow':
                load_plusflow(src, vpu, out, a.db)
            else:
                load_vaa(src, vpu, out, a.db)
            written.append(out)
    elif a.kind == 'hr':
        hu4 = a.unit
        if not re.fullmatch(r'\d{4}|19\d{6}', hu4):
            raise SystemExit('hr unit is an HU4 (0101 .. 2203) or, for Alaska, an HU8 (19020101)')
        layers = [l.strip() for l in a.layers.split(',') if l.strip()]
        if set(layers) - set(COMPONENTS):
            raise SystemExit('--layers: one of ' + ','.join(COMPONENTS))
        d = os.path.join(a.workdir, 'hr_' + hu4)
        gpkg = os.path.join(d, 'files', 'NHDPLUS_H_%s_HU%d_GPKG.gpkg' % (hu4, len(hu4)))
        if a.download and not os.path.exists(gpkg):
            key, size = hr_key(hu4)
            print('%s (%.0f MB)' % (key.rsplit('/', 1)[1], size / 1048576))
            arc = fetch(HR_BUCKET + key, os.path.join(d, key.rsplit('/', 1)[1]))
            with zipfile.ZipFile(arc) as z:
                name = [n for n in z.namelist() if n.lower().endswith('.gpkg') and '/' not in n and '\\' not in n]
                if len(name) != 1:
                    raise SystemExit('%s: expected one .gpkg at the top, found %s' % (arc, name))
                os.makedirs(os.path.dirname(gpkg), exist_ok=True)
                with z.open(name[0]) as src_f, open(gpkg + '.part', 'wb') as dst_f:
                    while True:
                        b = src_f.read(1 << 22)
                        if not b:
                            break
                        dst_f.write(b)
                os.replace(gpkg + '.part', gpkg)
        if not os.path.exists(gpkg):
            raise SystemExit('missing %s (use --download)' % gpkg)
        print('HR HU%d %s from %s' % (len(hu4), hu4, gpkg))
        written += load_hr(gpkg, hu4, d, a.db, layers, a.simplify_catchment)
    elif a.kind == 'chn':
        unit = a.unit.upper()
        if not re.fullmatch(r'\d{2}[A-Z]{2}\d{3}', unit):
            raise SystemExit('CHN work unit is like 01DM000')
        d = os.path.join(a.workdir, 'chn_' + unit)
        gpkg = os.path.join(d, 'files', 'chn_rhc_%s.gpkg' % unit)
        if a.download and not os.path.exists(gpkg):
            arc = fetch(CHN_URL % unit, os.path.join(d, 'chn_rhc_%s.zip' % unit))
            with zipfile.ZipFile(arc) as z:
                name = [n for n in z.namelist() if n.lower() == 'chn_rhc_%s.gpkg' % unit.lower()]
                if len(name) != 1:
                    raise SystemExit('%s: expected chn_rhc_%s.gpkg, found %s' % (arc, unit, z.namelist()))
                os.makedirs(os.path.dirname(gpkg), exist_ok=True)
                with z.open(name[0]) as src_f, open(gpkg + '.part', 'wb') as dst_f:
                    while True:
                        b = src_f.read(1 << 22)
                        if not b:
                            break
                        dst_f.write(b)
                os.replace(gpkg + '.part', gpkg)
        if not os.path.exists(gpkg):
            raise SystemExit('missing %s (use --download)' % gpkg)
        print('CHN work unit %s from %s' % (unit, gpkg))
        written += load_chn(gpkg, unit, d, a.db, a.simplify_catchment)
    elif a.kind == 'nhd':
        hu4 = a.unit
        if not re.fullmatch(r'\d{4}', hu4):
            raise SystemExit('nhd unit is an HU4 (1907)')
        d = os.path.join(a.workdir, 'nhd_' + hu4)
        gpkg = os.path.join(d, 'files', 'NHD_H_%s_HU4_GPKG.gpkg' % hu4)
        if a.download and not os.path.exists(gpkg):
            arc = fetch(NHD_URL % hu4, os.path.join(d, 'NHD_H_%s_HU4_GPKG.zip' % hu4))
            with zipfile.ZipFile(arc) as z:
                name = [n for n in z.namelist() if n.lower() == ('nhd_h_%s_hu4_gpkg.gpkg' % hu4)]
                if len(name) != 1:
                    raise SystemExit('%s: expected NHD_H_%s_HU4_GPKG.gpkg, found %s' % (arc, hu4, z.namelist()))
                os.makedirs(os.path.dirname(gpkg), exist_ok=True)
                with z.open(name[0]) as src_f, open(gpkg + '.part', 'wb') as dst_f:
                    while True:
                        b = src_f.read(1 << 22)
                        if not b:
                            break
                        dst_f.write(b)
                os.replace(gpkg + '.part', gpkg)
        if not os.path.exists(gpkg):
            raise SystemExit('missing %s (use --download)' % gpkg)
        print('NHD HU4 %s from %s' % (hu4, gpkg))
        written += load_nhdh(gpkg, hu4, d, a.db)
    elif a.kind == 'inegi':
        m = re.fullmatch(r'(?:RH)?(\d{1,2})', a.unit, re.I)
        if not m or not 1 <= int(m.group(1)) <= 37:
            raise SystemExit('inegi unit is a Región Hidrológica, RH01 .. RH37')
        rh = 'RH%02d' % int(m.group(1))
        d = os.path.join(a.workdir, 'inegi_' + rh)
        src = os.path.join(d, 'files')
        if a.download and not os.path.isdir(src):
            arc = fetch(INEGI_URL % (INEGI_UPC0 + int(m.group(1))), os.path.join(d, rh + '.zip'))
            with zipfile.ZipFile(arc) as z:
                names = [n for n in z.namelist() if n.upper().startswith(rh + '/')]
                if not names:
                    raise SystemExit('%s: no %s/ folder inside' % (arc, rh))
                for n in names:
                    z.extract(n, src + '.part')
            os.replace(src + '.part', src)
        if not os.path.isdir(src):
            raise SystemExit('missing %s (use --download)' % src)
        print('INEGI %s from %s' % (rh, src))
        written += load_inegi(src, rh, d, a.db)
    elif a.kind == 'nhn':
        unit = a.unit.upper()
        if not re.fullmatch(r'\d{2}[A-Z]{2}\d{3}', unit):
            raise SystemExit('NHN work unit is like 02LB000')
        d = os.path.join(a.workdir, 'nhn_' + unit)
        src = os.path.join(d, 'files')
        if a.download:
            arc = fetch(NHN_URL % (unit[:2], unit.lower()), os.path.join(d, 'nhn_rhn_%s_shp_en.zip' % unit.lower()))
            extract(arc, src)
        print('NHN work unit %s from %s' % (unit, src))
        written += load_nhn(src, unit, d, a.db)
    else:
        hu2 = a.unit.zfill(2)
        if not re.fullmatch(r'\d{2}', hu2):
            raise SystemExit('HU2 is two digits (01 .. 22)')
        d = os.path.join(a.workdir, 'wbd_' + hu2)
        src = os.path.join(d, 'files')
        if a.download:
            arc = fetch(WBD_URL % hu2, os.path.join(d, os.path.basename(WBD_URL % hu2)))
            extract(arc, src)
        levels = [int(x) for x in a.levels.split(',')]
        if any(l not in (2, 4, 6, 8, 10, 12, 14, 16) for l in levels):
            raise SystemExit('--levels: even numbers 2 .. 16')
        out = os.path.join(d, 'ENVMAP_WRITE_wbd_huc_%s.sql' % hu2)
        print('WBD HU2 %s from %s' % (hu2, src))
        load_wbd(src, hu2, out, a.db, levels, a.simplify)
        written.append(out)

    print('written:\n  ' + '\n  '.join(written))
    if a.apply:
        apply(written, a.apply)


if __name__ == '__main__':
    main()
