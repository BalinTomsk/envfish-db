"""envmap/load/push_envmap.py: brings Lake_Shape, lake_dam and lake_waterfall of a MySQL envmap in step with MSSQL
envionx (CTRL), their master. There is no other sync: run it after every shape or barrier load and after a water-body
merge. export_envionx.sh / load_envmap.sh stay the way to fill an EMPTY envmap; lake_map is never touched.

Run on CTRL (Python 3.9+, bcp, and ssh or docker):
  python push_envmap.py --target ssh:root@HOST              compare only: report + the SQL that would be run
  python push_envmap.py --target ssh:root@HOST --apply      the same, then run the SQL and compare again
  --target docker:NAME      a local MySQL container instead (rehearsal)
  --lakes FILE              only these water bodies, one GUID per line (rehearsal; refused for an ssh target)
  --max-deletes N           stop if a table would lose more than N rows (default 500)
  --out DIR                 default F:/envmap_export/push/<time>

How rows are compared: shapes by Lake_Shape_id on water body, type, stamp and a SHA-256 of the WKB (a merge re-links
lake_id without touching the stamp); dams and waterfalls by id on every column, with bar_deg computed now by
dbo.fn_lake_barrier_map (it changes when a water body's shapes do). A changed row is deleted and inserted again, so
two rows may swap a unique key (CGNDB). Barriers change in one transaction, shapes in batches of about 4 MB. The
binary log stays on: the copies replicate. A second run finds nothing to do.
"""
import argparse, datetime, os, subprocess, sys, time

SERVER = os.environ.get('MSSQL_SERVER', 'CTRL,1433')
DATABASE = os.environ.get('MSSQL_DB', 'envionx')
BARRIERS = (('lake_dam', 'dam'), ('lake_waterfall', 'waterfall'))
# column, kind: g GUID, t text, f float, i int, d stamp. Same order on both servers; the first one is the key.
BAR_COLUMNS = (('_id', 'g'), ('lake_id', 'g'), ('_name', 't'), ('_type', 't'), ('CGNDB', 't'), ('chn_feature_id', 'g'),
               ('cabd_id', 't'), ('lat', 'f'), ('lon', 'f'), ('province', 't'), ('link_method', 't'),
               ('link_distance_m', 'i'), ('_stamp', 'd'), ('bar_deg', 'i'))
NULL = '\\N'
BATCH_BYTES = 4 * 1024 * 1024
LAKES_PER_QUERY = 300


def columns(table):
    return [(table + c if c.startswith('_') else c, k) for c, k in BAR_COLUMNS]


def chunks(items, size):
    items = list(items)
    for i in range(0, len(items), size):
        yield items[i:i + size]


def in_list(ids):
    return ','.join(f"'{x}'" for x in ids)


# ---------------------------------------------------------------------------------------------------- MSSQL (reads)

class Source:
    def __init__(self, work):
        self.work = work

    def rows(self, query, lakes=None, column='lake_id'):
        """Runs query (with a {where} slot) through bcp, once, or once per batch of water bodies."""
        wheres = [''] if lakes is None else [f'WHERE {column} IN ({in_list(b)})' for b in chunks(lakes, LAKES_PER_QUERY)]
        path = os.path.join(self.work, 'bcp.tsv')
        for where in wheres:
            q = ' '.join(query.format(where=where).split())
            r = subprocess.run(['bcp', q, 'queryout', path, '-S', SERVER, '-d', DATABASE, '-T', '-c', '-C', '65001',
                                '-t', '0x09', '-r', '0x0a', '-a', '65535'], capture_output=True, text=True, timeout=3600)
            if r.returncode or any(x.startswith('Error = ') and 'Warning:' not in x for x in r.stdout.splitlines()):
                sys.exit(f'bcp failed:\n{r.stdout[-2000:]}\n{r.stderr[-500:]}')
            with open(path, encoding='ascii') as f:
                for line in f:
                    yield line.rstrip('\n').split('\t')
        if os.path.exists(path):
            os.remove(path)

    def shape_keys(self, lakes):
        return self.rows("""SELECT Lake_Shape_id, LOWER(CAST(lake_id AS char(36))),
            ISNULL(CAST(Lake_Shape_type AS varchar(12)), '\\N'), CONVERT(varchar(27), Lake_Shape_stamp, 121),
            ISNULL(CONVERT(varchar(64), HASHBYTES('SHA2_256', Lake_Shape_shape.STAsBinary()), 2), '\\N')
            FROM dbo.Lake_Shape WITH (NOLOCK) {where}""", lakes)

    def shape_bodies(self, lakes):
        return self.rows("""SELECT Lake_Shape_id, CONVERT(varchar(max), Lake_Shape_shape.STAsBinary(), 2)
            FROM dbo.Lake_Shape WITH (NOLOCK) {where}""", lakes)

    def barriers(self, table, kind, lakes):
        fields = []
        for name, k in columns(table):
            c = 'm.bar_deg' if name == 'bar_deg' else f't.{name}'
            if k == 'g':
                fields.append(f"ISNULL(LOWER(CAST({c} AS char(36))), '\\N')")
            elif k == 't':
                fields.append(f"ISNULL('x' + CONVERT(varchar(max), CAST(CAST({c} AS nvarchar(max)) AS varbinary(max)), 2), '\\N')")
            elif k == 'f':
                fields.append(f"CONVERT(varchar(30), {c}, 3)")
            elif k == 'i':
                fields.append(f"ISNULL(CAST({c} AS varchar(12)), '\\N')")
            else:
                fields.append(f"CONVERT(varchar(27), {c}, 121)")
        query = f"""SELECT {', '.join(fields)} FROM dbo.{table} t OUTER APPLY (SELECT bar_deg
            FROM dbo.fn_lake_barrier_map(t.lake_id) WHERE id = t.{table}_id AND barrier = '{kind}') m {{where}}"""
        return self.rows(query, lakes, 't.lake_id')


# ---------------------------------------------------------------------------------------------------- MySQL target

class Target:
    def __init__(self, spec, db):
        kind, _, name = spec.partition(':')
        if kind not in ('ssh', 'docker') or not name or name.startswith('-'):
            sys.exit('--target must be ssh:USER@HOST or docker:CONTAINER')
        if not db.replace('_', '').isalnum():
            sys.exit('--db: letters, digits and _ only')
        self.ssh, self.name, self.db = kind == 'ssh', name, db

    def command(self, options):
        mysql = f'mysql {options} --default-character-set=utf8mb4 --max-allowed-packet=1G {self.db}'
        if self.ssh:
            return ['ssh', '-C', self.name, mysql]
        return ['docker', 'exec', '-i', self.name, *mysql.replace('mysql ', 'mysql -uroot ', 1).split()]

    def rows(self, query, work):
        path = os.path.join(work, 'mysql.tsv')
        with open(path, 'wb') as out:
            r = subprocess.run(self.command('-N -B --raw --quick'), input=(query + ';\n').encode('ascii'), stdout=out,
                               stderr=subprocess.PIPE, timeout=3600)
        if r.returncode:
            sys.exit(f'target query failed: {r.stderr.decode(errors="replace")[-1500:]}')
        with open(path, encoding='ascii') as f:
            for line in f:
                yield line.rstrip('\r\n').split('\t')
        os.remove(path)

    def where(self, lakes):
        return '' if lakes is None else f'WHERE lake_id IN ({in_list(lakes)})'

    def shape_keys(self, lakes, work):
        return self.rows(f"""SELECT Lake_Shape_id, LOWER(lake_id), COALESCE(Lake_Shape_type, '\\\\N'),
            DATE_FORMAT(Lake_Shape_stamp, '%Y-%m-%d %H:%i:%s.%f'),
            SHA2(ST_AsBinary(Lake_Shape_shape, 'axis-order=long-lat'), 256) FROM Lake_Shape {self.where(lakes)}""", work)

    def barriers(self, table, lakes, work):
        fields = []
        for name, k in columns(table):
            if k == 'g':
                fields.append(f"COALESCE(LOWER({name}), '\\\\N')")
            elif k == 't':
                fields.append(f"COALESCE(CONCAT('x', HEX(CONVERT({name} USING utf16le))), '\\\\N')")
            elif k == 'd':
                fields.append(f"DATE_FORMAT({name}, '%Y-%m-%d %H:%i:%s.%f')")
            else:
                fields.append(f"COALESCE({name}, '\\\\N')")
        return self.rows(f"SELECT {', '.join(fields)} FROM {table} {self.where(lakes)}", work)


# ---------------------------------------------------------------------------------------------------- comparison

def ticks(stamp):
    """'yyyy-mm-dd hh:mm:ss.f..' in units of 100 ns (MSSQL keeps 7 digits, MySQL 6)."""
    head, _, frac = stamp.partition('.')
    t = datetime.datetime.strptime(head, '%Y-%m-%d %H:%M:%S') - datetime.datetime(1, 1, 1)
    return (t.days * 86400 + t.seconds) * 10_000_000 + int((frac + '0000000')[:7])


def same(kind, a, b):
    if a == NULL or b == NULL:
        return a == b
    if kind == 'f':
        return float(a) == float(b)
    if kind == 'i':
        return int(a) == int(b)
    if kind == 'd':
        return abs(ticks(a) - ticks(b)) <= 10
    return a.upper() == b.upper()


def diff(source, target, kinds):
    """-> (keys to insert, keys to delete, {key: [indexes of differing fields]})"""
    insert = [k for k in source if k not in target]
    delete = [k for k in target if k not in source]
    update = {}
    for k, row in source.items():
        if k in target:
            bad = [i for i, kind in enumerate(kinds) if not same(kind, row[i], target[k][i])]
            if bad:
                update[k] = bad
    return insert, delete, update


def compare(source, target, lakes, say):
    result, work = {}, source.work
    t0 = time.time()
    src, null_shapes = {}, 0
    for r in source.shape_keys(lakes):
        if r[4] == NULL:
            null_shapes += 1                       # envmap's column is NOT NULL: such a row cannot be copied
        else:
            src[int(r[0])] = r[1:]
    dst = {int(r[0]): r[1:] for r in target.shape_keys(lakes, work)}
    if null_shapes:
        say(f'WARNING: {null_shapes} MSSQL Lake_Shape rows without a shape are ignored')
    names = ['lake_id', 'type', 'stamp', 'shape']
    result['Lake_Shape'] = (src, dst, diff(src, dst, ['g', 'i', 'd', 'g']), names)
    for table, kind in BARRIERS:
        cols = columns(table)
        src = {r[0]: r for r in source.barriers(table, kind, lakes)}
        dst = {r[0]: r for r in target.barriers(table, lakes, work)}
        result[table] = (src, dst, diff(src, dst, [k for _, k in cols]), [n for n, _ in cols])
    for table, (src, dst, (ins, dele, upd), names) in result.items():
        by = {}
        for bad in upd.values():
            for i in bad:
                by[names[i]] = by.get(names[i], 0) + 1
        say(f'{table:15} source {len(src):7}  target {len(dst):7}  insert {len(ins):6}  delete {len(dele):6}  '
            f'update {len(upd):6} {by if by else ""}')
    say(f'compared in {time.time() - t0:.0f} s')
    return result


def changes(result):
    return sum(len(a) + len(b) + len(c) for _, _, (a, b, c), _ in result.values())


# ---------------------------------------------------------------------------------------------------- the SQL

def literal(kind, v):
    if v == NULL:
        return 'NULL'
    if kind == 't':
        return f"CONVERT(x'{v[1:]}' USING utf16le)"
    if kind == 'g':
        return f"'{v}'"
    if kind == 'd':
        return f"'{v}'"
    if kind == 'f':
        return repr(float(v)) if 'e' in repr(float(v)) else repr(float(v)) + 'e0'
    return str(int(v))


def write_sql(path, source, result):
    with open(path, 'w', encoding='ascii', newline='\n') as f:
        f.write(f'-- generated by push_envmap.py {datetime.datetime.now():%Y-%m-%d %H:%M:%S}; keep the binary log on\n'
                'SET NAMES utf8mb4;\n')
        # dams and waterfalls: every delete before any insert, so rows can exchange a unique key
        if any(any(result[t][2]) for t, _ in BARRIERS):
            f.write('START TRANSACTION;\n')
            for table, _ in BARRIERS:
                src, _, (ins, dele, upd), _ = result[table]
                for batch in chunks(dele + list(upd), 500):
                    f.write(f'DELETE FROM {table} WHERE {table}_id IN ({in_list(batch)});\n')
                cols = columns(table)
                for batch in chunks(ins + list(upd), 500):
                    rows = ['(' + ','.join(literal(k, v) for (_, k), v in zip(cols, src[key])) + ')' for key in batch]
                    f.write(f"INSERT INTO {table} ({', '.join(n for n, _ in cols)}) VALUES\n" + ',\n'.join(rows) + ';\n')
            f.write('COMMIT;\n')
        src, _, (ins, dele, upd), _ = result['Lake_Shape']
        for batch in chunks(dele, 500):
            f.write('START TRANSACTION;\n'
                    f"DELETE FROM Lake_Shape WHERE Lake_Shape_id IN ({','.join(map(str, batch))});\nCOMMIT;\n")
        wanted = set(ins) | set(upd)
        if not wanted:
            return
        pending, size, written = [], 0, set()

        def flush():
            old = [str(i) for i, _ in pending if i in upd]
            f.write('START TRANSACTION;\n')
            if old:
                f.write(f"DELETE FROM Lake_Shape WHERE Lake_Shape_id IN ({','.join(old)});\n")
            f.write('INSERT INTO Lake_Shape (lake_id, Lake_Shape_id, Lake_Shape_shape, Lake_Shape_type, Lake_Shape_stamp) VALUES\n'
                    + ',\n'.join(v for _, v in pending) + ';\nCOMMIT;\n')

        for r in source.shape_bodies(sorted({src[i][0] for i in wanted})):
            key = int(r[0])
            if key not in wanted or key in written:
                continue
            lake, kind, stamp, _ = src[key]
            value = (f"('{lake}',{key},ST_GeomFromWKB(x'{r[1]}',4326,'axis-order=long-lat'),"
                     f"{literal('i', kind)},'{stamp}')")
            written.add(key)
            pending.append((key, value))
            size += len(value)
            if size >= BATCH_BYTES:
                flush()
                pending, size = [], 0
        if pending:
            flush()
        if wanted - written:
            sys.exit(f'{len(wanted - written)} shapes disappeared from MSSQL during the run; run again')


# ---------------------------------------------------------------------------------------------------- main

def apply(target, path, say):
    if target.ssh:
        need = max(2 * 1024 * 1024, os.path.getsize(path) * 3 // 1024)
        check = ('d=$(dirname $(mysql -N -e "SELECT @@log_bin_basename")) && df --output=avail -k $d | tail -1')
        r = subprocess.run(['ssh', target.name, check], capture_output=True, text=True, timeout=120)
        if r.returncode or not r.stdout.strip().isdigit():
            sys.exit(f'cannot read the free space of the binary log volume: {r.stderr[-500:]}')
        free = int(r.stdout)
        say(f'binary log volume: {free // 1024} MB free, {need // 1024} MB needed')
        if free < need:
            sys.exit('not enough room for the binary log; nothing written')
    with open(path, 'rb') as f:
        r = subprocess.run(target.command('--binary-mode'), stdin=f, capture_output=True, timeout=6 * 3600)
    if r.returncode:
        sys.exit(f'apply failed (committed batches stay; run again): {r.stderr.decode(errors="replace")[-1500:]}')
    say('applied')


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument('--target', required=True)
    p.add_argument('--db', default='envmap')
    p.add_argument('--apply', action='store_true')
    p.add_argument('--lakes')
    p.add_argument('--max-deletes', type=int, default=500)
    p.add_argument('--out', default=f'F:/envmap_export/push/{datetime.datetime.now():%Y%m%d-%H%M%S}')
    a = p.parse_args()
    target = Target(a.target, a.db)
    lakes = None
    if a.lakes:
        if target.ssh:
            sys.exit('--lakes is for rehearsal: a partial comparison would delete rows that moved to another water body')
        with open(a.lakes, encoding='utf-8-sig') as f:
            lakes = [str(__import__('uuid').UUID(x.strip())) for x in f if x.strip()]
        if not lakes:
            sys.exit('--lakes file is empty')
    os.makedirs(a.out, exist_ok=True)
    log = open(os.path.join(a.out, 'push.log'), 'a', encoding='utf-8')

    def say(text):
        print(text, flush=True)
        log.write(text + '\n')
        log.flush()

    say(f'{datetime.datetime.now():%Y-%m-%d %H:%M:%S}  {SERVER} {DATABASE} -> {a.target} {a.db}'
        + (f'  ({len(lakes)} water bodies only)' if lakes else '') + ('  APPLY' if a.apply else '  compare only'))
    source = Source(a.out)
    result = compare(source, target, lakes, say)
    if not changes(result):
        say('in step: nothing to do')
        return
    for table, (src, dst, (_, dele, _), _) in result.items():
        if not src and dst:
            sys.exit(f'{table}: MSSQL returned no rows; refusing to empty the target')
        if len(dele) > a.max_deletes:
            sys.exit(f'{table}: {len(dele)} deletes exceed --max-deletes {a.max_deletes}; check why before raising it')
    path = os.path.join(a.out, 'changes.sql')
    write_sql(path, source, result)
    say(f'{path}: {os.path.getsize(path):,} bytes')
    if not a.apply:
        say('not applied (add --apply)')
        return
    apply(target, path, say)
    left = changes(compare(source, target, lakes, say))
    say('in step' if not left else f'{left} differences remain')
    if left:
        sys.exit(1)


if __name__ == '__main__':
    main()
