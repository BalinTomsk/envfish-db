# CLAUDE.md — Database (all services)

Guidance for Claude Code when changing the database for **any** Fish Find service.
This folder holds the SQL Server schema (`mssql/`) and the MySQL variant (`mysql/`).
Everything below is about `mssql/` unless stated otherwise — see
[MySQL (`mysql/`)](#mysql-mysql) near the end of this file for the MySQL-specific workflow.


use local host to rundb unit tests
use server: CTRL, Db: envionx to test data before appling on production


## ⚠️ READ THIS FIRST — non-negotiable

**Read this entire `CLAUDE.md` before touching anything in this repo.**

**Test-first for every bug fix — no exceptions:**
1. **Write a unit test that reproduces the bug FIRST** and run it — it must **FAIL** against the
   current code. That failing test is your proof the bug is real and understood.
2. **Only then apply the fix.**
3. **Write/keep unit test(s) that VERIFY the fix** — they must **PASS** after the change.

A bug fix that ships without a failing-then-passing test is incomplete. This applies to **every
service and every change** here — see [Writing unit tests](#writing-unit-tests-mssqlunit_testsreadmemd)
and [Structure unit tests](#structure-unit-tests) for how, and `mssql\UNIT_TESTS\autorun.bat` to run them.

## Golden rule: never edit the generated file

- **Make all schema changes in the `scriptNN_xxxxxx.sql` source files** under `mssql/`.
- **`mssql/ffi2.sql` is GENERATED — do not hand-edit it  (will be created after running: envfish-db\mssql\UNIT_TESTS\autorun.bat ).** It is rebuilt from the
  `scriptNN` files by `mssql/generate_db_script_ffi2.cmd` and is the image consumed by
  the database unit tests. Any manual edit to `ffi2.sql` is overwritten on the next build.
 
## What a water body is — read `docs/water-bodies.md`

[`docs/water-bodies.md`](docs/water-bodies.md) describes the water-body model: one `dbo.lake` row for every type,
the `locType` bitmask, the three kinds of id (GUID / CGNDB-or-GNIS / `state_id`), source and mouth in
`dbo.Tributaries` (where country and state live), shapes, units, fish evidence rows and known data oddities. Read it
before changing any water-body object, and update it when the model changes.

## Important
- The database is distributed, meaning there are several nodes connected through peer-to-peer replication
- In most cases, the primary key is a GUID v7.
- The business logic must take the distributed database schema into account.
- When create/modify existing function always mention what service/module/class/method calling it.
- No any direct call to database table. app can use ot view or function or procedure for insert/select/execute operations
- If you see code that use direct access to database table - use the rule from above.
- do not allow to have duplicated db objects - make a single reusable db objects


## How `ffi2.sql` is generated

`generate_db_script_ffi2.cmd` concatenates these source files **in this order** into
`ffi2.sql`:

1. `script0.sql`              — DB/header preamble
2. `script01_createTable.sql` — tables, PKs, constraints, indexes
3. `script01_createView.sql`  — views
4. `script02_Funct.sql`       — scalar / table-valued functions
5. `script02_Proc.sql`        — stored procedures
6. `script08_Data.sql`        — seed/reference data
7. `script09_fish_data.sql`   — fish seed data
8. `script10_Data_limit.sql`  — rate-limit / misc data
9. `script20_Migration.sql`   — used for data syncronization between database nodes

Because concatenation is **append-only and ordered**, put each object in the right file
and respect dependencies (a proc that uses a new table must come after that table — i.e.
table goes in `script01_createTable.sql`, proc in `script02_Proc.sql`).

**Files NOT in the generated image** (editing them does not affect `ffi2.sql` or the unit
tests): `script01_createView.sql` IS included, but `script07_createLakeRiver.sql`,
`scriptA100_fillForecast.sql`, `fisheditor.sql`, `lakeeditor.sql`, and the `*_dump.sql`
files are standalone and are **not** concatenated. Don't rely on them for test coverage.

### Where each kind of change goes
- New / altered **table, index, constraint** → `script01_createTable.sql`
- New / altered **view** → `script01_createView.sql`
- New / altered **function** → `script02_Funct.sql`
- New / altered **stored procedure** → `script02_Proc.sql`
- **Seed / reference data** → `script08_Data.sql` (or `script09_fish_data.sql` for fish)
- **Moving DATA between databases / one-off backfills against a live DB** → `script20_Migration.sql`


**DDL belongs in the schema scripts, not the migration script.** `script20_Migration.sql` is for
*data* migration between databases. Do NOT put `CREATE TABLE` / `ALTER TABLE` / `CREATE PROCEDURE`
there — the table goes in `script01_createTable.sql`, the procedure in `script02_Proc.sql`, etc.
Those schema scripts already produce the final shape, so a fresh build needs nothing from the
migration script. Any one-off backfill placed in `script20` is transient: once it has been run
against the target database, remove it (it is not a permanent record of the schema).

Procs/functions use the idempotent `IF EXISTS (... ) DROP ... GO  CREATE ...` pattern —
follow it so the script is re-runnable.

### Idempotency (which scripts are safe to re-run)
- **`script01_createView.sql`, `script02_Funct.sql`, `script02_Proc.sql` are idempotent — they can
  be run any number of times against an existing database without errors and without applying or
  adding anything new on each run.** Every object drops-then-recreates itself (`IF EXISTS … DROP …
  GO CREATE …`), so re-running just refreshes the definitions. When editing these scripts, keep that
  property: each view/function/procedure must guard its `CREATE` with a matching drop.
- By contrast, `script01_createTable.sql`, `script08_Data.sql` / `script09_fish_data.sql`, and
  `script10_Data_limit.sql` are **not** re-runnable as-is (they `CREATE TABLE` / `INSERT` without
  guards) — they are meant for building a fresh database, not for re-applying to a live one.

## OAuth / external logins (`UserExternalLogin`)

OAuth identities live in their own table, **not** in `Users`. `dbo.UserExternalLogin` holds one row
per `(provider, providerUserId)` and FKs to `Users.id`; `Users.authType` is `'Local'` or `'OAuth'`.

- **Adding a provider** = widen the `CH_UEL_provider` CHECK constraint in `script01_createTable.sql`
  (`provider IN ('Google','Twitter','LinkedIn','Outlook','GitHub','Email', …)`). Wired up so far: **Google, Twitter, LinkedIn, Outlook, GitHub, Email** (magic link — one-time tokens in `EmailLoginToken`, see `script01_createTable.sql`).
- **`dbo.spOAuthLoginOrCreateUser`** (in `script02_Proc.sql`) is the single entry point the web app
  calls for **every** provider — keep its signature stable so no C# change is needed. It looks up by
  `(provider, providerUserId)`, else links to an existing `Users.email`, else creates the user, then
  inserts the `UserExternalLogin` link row.
- **Emailless providers:** every `Users` row needs a unique email, but some providers don't expose one
  (the **Twitter/X OAuth2 API has no email scope**). The web caller passes a **synthetic**
  `twitter_<id>@users.fishfind.info` address. The proc sets `userName` to the provider's
  **display name** (`@givenName` + `@familyName`, or the @handle for X) for **every** provider,
  including Google, falling back to the email only when no name is supplied. A returning login
  also **self-heals** a `userName` still stored as the email (legacy Google rows) to the display
  name. (Until 2026-06-13 Google was special-cased to keep the email as `userName`.)
- Cover any new provider in `mssql/UNIT_TESTS/unit_test@OAuthLogin.sql`.

## Account types (`Users.userType` / `UserType`) — a bitmask

`dbo.Users.userType` is a **bitmask** of `dbo.UserType.bit`, so an account can hold any combination:
`1` registered (default), `2` paid, `4` scientist, `8` editor, `16` ai_agent, `32` admin.

- **Admin always has paid + scientist + editor** (32 ⇒ 14), and **the admin bit and `access = 255` are one fact**
  (cproxy grants admin from `access = 255`). `CH_Users_userType_admin` refuses any row breaking either rule, and
  `CH_Users_userType_bits` refuses 0 and undefined bits. Change a mask only through **`dbo.sp_user_type_set`**:
  it adds 14 to an admin mask and moves `access`. Called by `Account/Profile.aspx` (admins only).
- **Adding a type** = a new power-of-two row in `script08_Data.sql` (+ the live-DB MERGE) **and** widening
  `CH_Users_userType_bits` (63 today), docapi `UserType.java` and the app's `UserTypes.kt`.
- `TR_Users_SyncOutbox` snapshots the mask, cproxy mirrors it (`users_sync.user_type`) and forwards it to docapi as
  `X-Fish-User-Type: <mask>` (docapi `GET /api/v1/me` decodes it). Read paths: `fn_user_type_list`,
  `fn_user_type_get` (mask + codes + names; MobileSession.ashx, Profile.aspx). Tests: `UNIT_TESTS/unit_test@UserType.sql`.
- Types grant nothing else yet: editor pages still follow the portal's admin list. Wiring a bit to a permission is a
  separate change.

## Per-user prime allocation (`Users.prime` / `Users_Prime`)

Every account holds one prime in `dbo.Users.prime` and 365 in `dbo.Users_Prime` (one per
`day_year`, 1..365). Both are single global gap-free sequences — each prime is issued exactly once,
which is what `UK_Users_prime` and `UK_Users_Prime` enforce.

**The database does not generate primes.** `FishTracker.PrimeGenerator`
(`fishfind-frontend/aspnet/Models/PrimeGenerator.cs`, a segmented sieve) does, and
`FishTracker.UserPrimeAllocator` passes the results in. The T-SQL generator that used to live here
(`dbo.fn_prime_next_list`) was written, measured and removed the same day: trial division inside a
multi-statement TVF cost **~500 ms per registration** once ~1000 accounts existed and grew with the
primes, capping registration at ~156/minute. The C# sieve does the same work in **0.167 ms**. Do not
reintroduce prime generation into SQL.

Three objects, all in the normal script files:
- **`dbo.UserPrimeList`** (`script01_createTable.sql`) — table type carrying the 365
  `(day_year, prime)` pairs in one round trip. **Column order matters**: a TVP binds positionally
  from the client's `DataTable`, not by name.
- **`dbo.sp_user_prime_bounds`** — where each sequence ends, seed floors applied here so that policy
  lives in one place (1000000 → first `Users.prime` is 1000003; 97 → first `Users_Prime` block is
  101..2687, which is what production actually holds). `MAX()` returns **0, not NULL**, once a row
  holds the `Users.prime` default, so an explicit floor is required — `ISNULL` alone is wrong.
- **`dbo.sp_user_prime_assign`** — stores the supplied primes. Covered by
  `UNIT_TESTS/unit_test@UsersPrime.sql` (10 tests).

Three design points that are easy to get wrong, all learned the hard way:

- **No locking, on purpose.** An earlier version took `UPDLOCK, HOLDLOCK` on the `MAX(prime)` read to
  stop two registrations picking the same prime. That serialised **every** registration in the
  system and measured **0.86x** throughput across 4 concurrent sessions — worse than running them
  one at a time. Uniqueness is enforced by the indexes instead, and a duplicate key (2601/2627) is a
  normal, retryable outcome the app handles. Don't add a lock back.
- **`SAVE TRANSACTION`, not `ROLLBACK`.** The `Users.prime` UPDATE runs before the `Users_Prime`
  INSERT, so a duplicate day prime would otherwise leave an account holding a prime it was never
  issued — and the caller's retry then *skips* re-assigning it, because of the "already has a prime"
  guard. `ROLLBACK` does not unwind a nested `BEGIN TRANSACTION` (only the outermost), so when a
  caller already has a transaction open the proc marks a savepoint and unwinds to that. Rolling back
  a caller's transaction also drops `@@TRANCOUNT` below its entry value, which SQL Server reports as
  **error 266**.
- **`UK_Users_prime` is FILTERED on `prime <> 0`.** `prime` defaults to 0, so unfiltered, the first
  row holding the default owns the only `0` the table will ever accept and **the next account
  creation fails on the index**. This was a live bug, not a hypothetical one. The row legitimately
  exists at 0 for a moment before the app allocates. Same idiom as `UK_Users_Email`'s
  `WHERE deleted = 0`. **Creating it requires `SET QUOTED_IDENTIFIER ON`** (`sqlcmd -I`) or it fails
  with Msg 1934 — the build scripts set it, a hand-run session may not.

**Known limit:** allocation contention. Measured end to end — 4,727/min at one session, 968/min at
4, 741/min at 8 with ~6% of accounts left unallocated. Retrying converts a collision into latency
but every session still reads the same bounds. The fix is server-side atomic reservation: a
precomputed `dbo.Prime` catalogue (filled in bulk by C#) plus an ordinal counter bumped in a single
atomic `UPDATE`, prototyped at **3.9 ms/registration**. Not built.

**Replication caveat, unresolved:** `Users` is peer-to-peer replicated, and "next prime after the
current max" is computed per node. Two nodes registering concurrently will pick the same prime and
collide on `UK_Users_prime` when the rows replicate. Node-striped allocation (as `UsersId`'s
`identity(1,128)` already does) would fix it.

## Cached flags on `dbo.lake` (`isFish` / `noFish`)

`dbo.lake.isFish` is a **derived cache** of "this water body has ≥ 1 `lake_fish` row", not a fact anyone
edits. It exists because the map/browse filters (`fn_map_*`, `SearchLakeList` → `RscRiverList`) filter
~196k rows on it and cannot afford an `EXISTS` per row. Two rules keep it honest:

- **Only triggers on `lake_fish` may write it** — `TR_insLakes_Fish` (INSERT → `isFish = 1`) and
  `TR_delLakes_Fish` (DELETE → `isFish = 0` when no rows remain). Never set it from a proc or from app
  code. **If you add a path that bulk-loads or bulk-deletes `lake_fish`, make sure the triggers still
  fire** (`INSERT … SELECT` does; `BULK INSERT`/`bcp` does **not** unless `FIRE_TRIGGERS` is specified,
  and `TRUNCATE TABLE` never does) — otherwise the flag silently drifts again.
- **Anything correctness-critical must read fish presence live**, not from the flag. `fn_lake_edit`
  returns `is_fish` as `EXISTS(SELECT 1 FROM lake_fish …)` because `Editor/LakeEditor.aspx` uses it to
  enable/disable a control, and a stale flag there locks an editor out of the page. Use the flag for
  *filtering*, use `EXISTS` for *deciding*.

`noFish` is a **different** thing despite the similar name: it is a human claim ("an editor verified
there are no fish here"), set from the No Fish checkbox. Invariant: **a water body with any assigned
species must have `noFish = 0`** — `TR_insLakes_Fish` clears it in the same pass that raises `isFish`.
Deleting the last species deliberately does **not** set `noFish` back to 1; removing a species is not
evidence the water is fishless. Both flags are covered by `unit_test@lake.sql` TEST 24–26.

Because `isFish` had no DELETE trigger until 2026-07-29, legacy nodes may hold drifted rows. The
realigning backfill has been applied and **removed again** from `script20_Migration.sql` (it was
transient, per the rule above that one-off backfills do not stay in the repo). A fresh build needs
nothing: the triggers keep both flags correct from the first row. If a node is ever found drifted, this
re-derives both flags from `lake_fish` and is idempotent:

```sql
UPDATE l SET isFish = 0 FROM dbo.lake l
 WHERE ISNULL(l.isFish,0) <> 0 AND NOT EXISTS (SELECT 1 FROM dbo.lake_fish f WHERE f.lake_id = l.lake_id);
UPDATE l SET isFish = 1 FROM dbo.lake l
 WHERE ISNULL(l.isFish,0)  = 0 AND     EXISTS (SELECT 1 FROM dbo.lake_fish f WHERE f.lake_id = l.lake_id);
UPDATE l SET noFish = 0 FROM dbo.lake l
 WHERE ISNULL(l.noFish,0) <> 0 AND     EXISTS (SELECT 1 FROM dbo.lake_fish f WHERE f.lake_id = l.lake_id);
```

Drift check (all three counts must be 0):

```sql
WITH q AS (SELECT ISNULL(l.isFish,0) AS isFish, ISNULL(l.noFish,0) AS noFish,
  CASE WHEN EXISTS(SELECT 1 FROM dbo.lake_fish f WHERE f.lake_id=l.lake_id) THEN 1 ELSE 0 END AS hasRows
  FROM dbo.lake l)
SELECT SUM(CASE WHEN isFish=1 AND hasRows=0 THEN 1 ELSE 0 END) AS isFish1_noRows,
       SUM(CASE WHEN isFish=0 AND hasRows=1 THEN 1 ELSE 0 END) AS isFish0_hasRows,
       SUM(CASE WHEN noFish=1 AND hasRows=1 THEN 1 ELSE 0 END) AS noFish1_hasRows FROM q;
```

## Shapes live on envmap (group D, 2026-12-07)

Map shapes, dams and waterfalls exist only in MySQL `envmap` (the droplet, replicated to mysql-local). No SQL Server
database (CTRL `envionx`, production) has `Lake_Shape`, `lake_dam`, `lake_waterfall` or `fn_lake_barrier_map`, and no
SQL Server object may reference them. Plan and evidence: `fishfind/envmap_group_d_plan.md`.

- **Loaders write envmap.** `us_import/gen_us_scripts.py`, `cgn_shapes/gen_cgn_scripts.py` and `gen_bad_points_fix.py`
  write `ENVMAP_WRITE_*.sql` (MySQL; inserts only what is missing, never overwrites a shape), run on the droplet.
- **`bar_deg`** is computed by `mysql/envmap/load/barrier_angle.py` (`--update` writes the changes), a port of the
  removed `fn_lake_barrier_map`, after all shape loads and after merges.
- **Merges** have three halves: `sp_MergeLakes` (SQL Server), `CALL sp_MergeLakes` in MySQL news, and
  `CALL sp_merge_lakes(from, to, @r)` in envmap (`us_import/gen_merge_envmap.py` writes it for a batch).
- **`Lake.line_m`** (metres of the longest type-1 centre line; `fn_river_search_json`'s `lengthM` and length
  tie-break) is the one shape fact SQL Server keeps: `us_import/gen_line_m.py` reads envmap's `Lake_Shape_index.len_m`
  and writes `ADMIN_WRITE_lake_line_m.sql` for CTRL and production, run after shape loads and merges.
- **Deletes**: no FK reaches across servers. `envmap_sync/envmap_orphans.py` (read-only) lists envmap rows whose water
  body is gone from production; nothing deletes on its own.
- **Import checks** (state work databases on CTRL) read a scratch copy: `us_import/envmap_extract.py <db>` fills
  `dbo.stg_envmap_*` (box shapes, all shapes without geometry, all barriers).

## Running the database unit tests

1. `cd mssql\UNIT_TESTS`
2. Run `autorun.bat`. It will:
   - regenerate `ffi2.sql` (via `generate_db_script_ffi2.cmd`),
   - create a fresh temp database from it (`dbcreator.cmd`),
   - run every `unit_test@*.sql` in the folder (`autorunlocal.bat` → `scriptrunlocal.bat`),
   - verify output with `averify.py`,
   - drop the temp database.
3. **Check `mssql\UNIT_TESTS\cleaned.txt` for errors.**

**Reading `cleaned.txt`:** a clean run contains only
(a) test-file name headers (`unit_test@Foo.sql`),
(b) `Unit tests for …` banner lines, and
(c) `TEST n PASS [..ms]: …` lines.
Anything else is a failure — look for `FAIL`, SQL `Msg ####, Level ## …`, RAISERROR text,
or stack/exception lines. `cleaned.txt` is filtered (PASSED/row-count/warning/dash/blank
lines are stripped), so noise is already removed; treat any unexpected line as a real error.

`averify.py` also computes `md5(cleaned.txt)` and compares it to `[mail].crcstate` in
`config.ini`; on a mismatch it emails the configured recipient. So after **intentionally**
adding or changing tests (which legitimately changes the output), the stored `crcstate`
must be updated — otherwise every run keeps reporting a diff.

### Prerequisites
- `SQLCMD.EXE` on PATH, a reachable SQL Server (`config.ini → server`, default `localhost`,
  Windows auth `-E`), and `python` (uses `configparser`, runs on Py3).
- Settings live in `mssql/UNIT_TESTS/config.ini` (`[app]` server/script/dbmaker, `[mail]`).
- **`NoDefaultCurrentDirectoryInExePath` must be unset.** These batch files `call` each other by
  bare name (`call autorun.bat` → `generate_db_script_ffi2.cmd` → `dbcreator.cmd` → `autorunlocal.bat`),
  which relies on cmd searching the current directory. Some shells (incl. the Claude Code harness)
  set `NoDefaultCurrentDirectoryInExePath=1`, which disables that and makes every call fail with
  `'xxx' is not recognized`. Clear it for the run, e.g. from PowerShell:
  `cmd /c "set NoDefaultCurrentDirectoryInExePath=&& pushd mssql\UNIT_TESTS && call autorun.bat"`.
- The FishImage test prints `[Nms]` timings, so `cleaned.txt` changes every run and `averify.py`
  emails on each run — that crc churn is expected and not an error.

## Writing unit tests (`mssql/UNIT_TESTS/readme.md`)
- Use **real tables — no stubs**; you may use a table as a value/fixture.
- A test must **not leave the database in a changed state** when it finishes (clean up).
- unit test must use real tables - no stubs,  for some results unit test can use table as  avalue. you cam use local service and ffi database for testing without asking permission.   
- unit test should not change state of database when finished - actual initialization and call the method must be inside transaction
- Normal success output is a **single line** per assertion, e.g.
  `TEST 5 PASS: fn_fish_image_handler returned correct image binary`.
- normal output for successed unmit test only one line like: TEST 5 PASS: fn_fish_image_handler returned correct image binary
- Add new tests for new schema objects, then re-run `autorun.bat` and confirm `cleaned.txt`.

## Structure unit tests
Each test is its own named transaction, isolated from every other test in the file (one
test's fixtures/failure can't affect another's) and rolled back at the end of its own
`GO` batch. See `mssql/UNIT_TESTS/unit_test@CatchMemo.sql` for a full worked example with
16 tests in this shape.
**Always write unit tests before any bug fix to confirm the bug (the test must FAIL first), then
write unit tests to verify the fix (they must PASS).** See the top-of-file "READ THIS FIRST" rule.
If length of unit test file exeed 100K then split to 2 logical parts.
If execution time if unit test file exeed 1 sec then split to 2 logical parts.

```sql
BEGIN TRAN TestSpecificCase
    declare @test_name sysname = N'TestSpecificCase [fn_SpecificCaseModule] : Specific Case'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @rst sysname;   -- declared before TRY so it still exists (as NULL) if CATCH fires
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data for unit test

insert into UsedTable (column1, column2) values (999, N'TestSpecificCase');

declare @column1 uniqueidentifier = (select column1 from UsedTable where column2 = N'SpecificCaseValue')

-- 2. execute unit test

declare @doc xml = dbo.fn_SpecificCaseModule( @column1 );
SET @rst = @doc.value('(/root/node/text())[1]','varchar(100)')

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. result verification

IF @rst IS NULL OR @rst <> N'TestSpecificCase'
   RAISERROR ('TEST 1 FAIL [%dms]: result must have name TestSpecificCase', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 1 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: result has the expected name'

ROLLBACK TRAN TestSpecificCase
GO
```

- **Success message must say `PASS`, never `PASSED`.** `averify.py` strips any line
  containing the literal word `PASSED` out of `cleaned.txt` (see below) — a test that prints
  `PASSED ...` on success is invisible in the report even when it's running and passing.
  Use the `TEST n PASS [Nms]: ...` / `TEST n FAIL [Nms]: ...` wording shown above so every
  passed test actually shows up.
- Number tests sequentially within the file and match that number in the transaction name
  (`TestNN` or a short mnemonic), the `@test_name`, and the `PASS`/`FAIL` message.



## Secrets
- `mssql/UNIT_TESTS/config.ini` contains **live SMTP credentials** under `[mail]`.
  Do **not** copy those values into other files, commits, or logs.

## Typical change checklist
1. Edit the correct `scriptNN_xxxxxx.sql` source file(s) — never `ffi2.sql`.
2. Add/extend a `unit_test@*.sql` covering the change.
3. Run `mssql\UNIT_TESTS\autorun.bat`.
4. Open `mssql\UNIT_TESTS\cleaned.txt` and confirm no error lines (only headers/banners/PASS).
5. If output legitimately changed, update `[mail].crcstate` in `config.ini`.


## MySQL (`mysql/`)

Guidance below is specific to `mysql/` and does not override the `mssql/` sections above — SQL
Server via `mssql/` remains the primary database for the app. MySQL currently backs **one table**
(`news`, migrated 2026-08-31) read by `News.aspx` (`fishfind-frontend`, via `MySqlNewsHelper`) and
by three `docapi` read endpoints (`GET /api/v1/news/{id}`, `/news/list`, `/news/default`, via
`MySqlNewsDocumentRepository`/`MySqlNewsQueryRepository` — see `efj-backend/service/docapi/CLAUDE.md`
→ "MySQL backing for news reads"); everything else still runs on `mssql/`. Unlike `mssql/`, this
MySQL database is **not** distributed / peer-to-peer replicated — it is one flat remote schema
hosted on Winhost (`<winhost-mysql-host>`).

### Golden rule: same schema-source discipline as `mssql/`

**All DDL changes go in versioned `scriptNN_xxxxxx.sql` source files under `mysql/` — never apply
DDL directly to the live database without a matching, up-to-date script in this repo.** Mirror
`mssql/`'s naming convention as new object types are needed:

- `script01_createTable.sql` — tables, PKs, indexes (exists today — currently just `news`)
- `script01_createView.sql` — views (exists today — `v_news_list_rows` + the `v_news_default_*`
  chain backing `script02_Proc.sql`'s read procedures; see "Testing MySQL procedures" below for why
  that logic lives in views rather than inline). **`v_news_default_doc` deliberately carries only
  `news`-table fields**: the home page's lake and fish *names* cannot be resolved here (no `lake`,
  no `fish` table), so it emits `lake_id`/`fish1..3_id` bare and **the caller resolves the names if
  it wants them**. docapi briefly did that resolution itself through a SQL Server function
  (`dbo.fn_news_ref_names_json`, 2026-09-02 → dropped 2026-09-03) — do not reintroduce it without a
  decision: it makes a MySQL-backed read depend on SQL Server, which is what this move avoided
- `script02_Funct.sql` — functions (create when first needed)
- `script02_Proc.sql` — stored procedures. `sp_news_list_for_grid`, `sp_news_latest_id_with_photo`,
  `sp_news_get_by_id`, `sp_news_count` are called from `MySqlNewsHelper.cs` (nothing in that helper
  hits the `news` table directly any more). `sp_news_doc_get`, `sp_news_list_json`, `sp_news_default`
  are called from `docapi`'s `MySqlNewsDocumentRepository`/`MySqlNewsQueryRepository` (same rule —
  see `efj-backend/service/docapi/CLAUDE.md` → "MySQL backing for news reads" for the JSON shapes and
  the CA-padding/home-page-assembly logic each mirrors from `mssql/`). `sp_MergeLakes(merged lake, survivor)`
  is the news half of the MSSQL lake merge, run by hand after it with the same arguments (`docs/water-bodies.md`).
- `script08_Data.sql` — seed/reference data (create when first needed)

`mysql/generate_db_script_ffi2.cmd` + `mysql/dbcreator.cmd` (wired together by `mysql/build.cmd
<host> <user> <database>`) concatenate the scriptNN files into `mysql/ffi2.sql` and apply it with
the `mysql` CLI, mirroring the mssql build. **When you add a new `scriptNN_*.sql`, add it to
`generate_db_script_ffi2.cmd`'s `copy` line too**, in dependency order — otherwise it is silently
missing from every fresh build and from the unit-test database. The scriptNN files remain the single
source of truth for what should be live; `ffi2.sql` is generated and deleted by `build.cmd`, same
golden rule as `mssql/ffi2.sql`.

### Test-first still applies — adapted for MySQL

The [test-first rule](#-read-this-first--non-negotiable) at the top of this file is not
SQL-Server-specific — apply the same discipline to MySQL. There **is** a `mysql/UNIT_TESTS` harness
now (`autorun.bat`, same shape as `mssql/`'s: generate `ffi2.sql` → build a throwaway database →
run every `unit_test@*.sql` → `averify.py` → `cleaned.txt`), so write the failing test there first,
exactly as in `mssql/`. Its `config.ini` points at a local MySQL server, has **no `[mail]` section**
and never emails — exit code + `cleaned.txt` is the whole contract.

### Structure MySQL unit tests — one procedure per test

**Every test must be its own `CREATE PROCEDURE`, with its own `EXIT HANDLER FOR SQLEXCEPTION`, its
own transaction, and a `ROLLBACK` at the end** — then a flat list of `CALL`s runs them, and a final
block of `DROP PROCEDURE`s leaves the database as `ffi2.sql` produced it. This is the MySQL
equivalent of the mssql per-test `BEGIN TRAN` + `TRY/CATCH` + `ROLLBACK TRAN` pattern (see
[Structure unit tests](#structure-unit-tests)), and it is **not optional**: the mysql CLI in batch
mode has no `TRY/CATCH`, so without a per-test handler **one unexpected SQL error aborts the entire
script and silently skips every test after it** — a whole file can go dark while still looking like
a short clean run. The per-test handler turns that into one `FAIL` line and lets the rest continue.
See `mysql/UNIT_TESTS/unit_test@NewsMySQL.sql` for a worked example with 18 tests in this shape.
The same `TEST n PASS:` / `TEST n FAIL:` wording and sequential numbering rules as `mssql/` apply.

**Output contract — one line per test, under 80 characters.** Every test prints exactly one string,
`TEST n PASS: <what held>` or `TEST n FAIL: <what broke>`, and that whole line is **shorter than 80
characters** (the example to copy: `TEST 6 PASS: news_publish = 1 filter excludes the draft row`).
- **FAIL messages are fixed text, not `CONCAT`-ed diagnostics.** Values (uuids, timestamps, counts) make a
  line unbounded and unreadable; if you need them to debug, `SELECT` them in a scratch session.
- **Result rows from `CALL`ed procedures are noise and are filtered, not suppressed.** MySQL cannot capture or
  silence a called procedure's result set inside a test, so a test that calls `sp_news_admin_publish` etc. makes
  the client print its row. `mysql/UNIT_TESTS/averify.py` drops every line that is not a `unit_test@…` header or
  a `TEST n …` line when it builds `cleaned.txt` (`result.txt` keeps the raw output).
- **The verifier enforces the contract and cannot hide a failure:** a line starting `ERROR` is kept and fails the
  run, a `TEST` line of 80+ characters fails it (by name), and so does a `TEST` line that is neither PASS nor FAIL.

### Testing MySQL procedures — put the query in a view

**MySQL cannot capture a stored procedure's result set from calling SQL** — `INSERT INTO t CALL
proc()` is a syntax error and there is no cursor-over-`CALL`, so a procedure that returns rows is
otherwise impossible to assert on from a plain `SELECT`-based test. Therefore: **put a read
procedure's query in a view (`script01_createView.sql`) and make the procedure a thin wrapper over
it**, so the test can assert against the exact same SQL the procedure runs.

Two constraints when doing this:
- **A view cannot take a parameter or read a session variable** (`ERROR 1351: View's SELECT contains
  a variable or parameter`). Genuinely parameterized logic must stay inline in the procedure — split
  it so the *unparameterized* row source is a view (e.g. `v_news_list_rows`) and only the
  caller-dependent predicates stay in the procedure (e.g. `sp_news_list_json`'s country filter and
  CA padding).
- **Views are not exempt from the BLOB-at-scale hazard** below — a view composing `UNION ALL` /
  `GROUP BY` / a window function / `LIMIT` is materialized by MySQL's TEMPTABLE algorithm, the same
  category of operation as an explicit temp table. Keep `news_photo0`/`1`/`2` out of them except in
  a final few-row join.

**JSON assertion gotchas** (verified on MySQL 8.0.46 — both silently produce a passing-but-meaningless
test if you get them wrong):
- `JSON_EXTRACT(doc,'$.x')` over an `IF(...)` yields a JSON **INTEGER** `1`/`0`, not a JSON boolean —
  compare to `1`/`0`; `= TRUE` matches nothing.
- A **JSON null is not a SQL NULL**: `JSON_EXTRACT(doc,'$.photo') IS NOT NULL` is TRUE even when the
  value is JSON `null`. Use `JSON_TYPE(...) = 'NULL'` / `<> 'NULL'`.

**Always confirm a regression test actually catches its bug**: re-introduce the old broken
definition, watch the test FAIL, then restore the fix and watch it PASS. Both 2026-08-31 news bugs
were verified this way (the lead-rank bug reproduces as `TEST 17 FAIL: expected exactly 2 leads, got
4`; dropping the `has_photo0` triggers fails tests 10/12/15).

When touching the **live** database rather than the test harness:

1. **Reproduce the bug with a query first** — confirm it fails against the current live schema.
2. **Only then apply the fix.**
3. **Re-run the same query** to confirm it now behaves correctly.
4. Prefer wrapping exploratory/verification queries in a transaction
   (`START TRANSACTION; ... ; ROLLBACK;`) so nothing is left changed on a shared database —
   `news` uses `InnoDB`, which supports this.

### Applying a script

- Real connection details (host, database, user, password) live **only** in the frontend app's
  gitignored `connectionStrings.config` / MySQL helper class — never hardcode real credentials
  into this repo's `.sql` files or into this `CLAUDE.md`.
- Apply with the `mysql` CLI: `mysql -h <host> -u <user> -p <database> < mysql\scriptNN_xxxxxx.sql`.
- **After any DDL change, update the matching `mysql/scriptNN_*.sql` to match exactly what was
  applied live.** This repo is the source of truth for the MySQL schema, so letting it drift from
  the live table is the same class of bug as `mssql/ffi2.sql` drift — just without a build step to
  catch it, so it is on you to keep them in sync by hand.
- Deploying a MySQL DDL/data change to the **production** Winhost database is still a production
  deploy — get the user's explicit permission first, same as any other prod change (see
  `fishfind-frontend/CLAUDE.md` → "Deployment policy").

### Drift reconciled 2026-08-31

`mysql/script01_createTable.sql` was verified against the live production Winhost table
(`DESCRIBE news;` / `SHOW CREATE TABLE news;`) and updated to match exactly. The
2026-08-31 SQL-Server-to-MySQL migration had left the script out of sync with what was actually
deployed:

- `news_id` / `lake_id` / `fish1_id` / `fish2_id` / `fish3_id`: script had `BINARY(16)` (via
  `UUID_TO_BIN(UUID())`) — live is `CHAR(36)` with no default (the app supplies the GUID string
  itself; see `MySqlNewsHelper.cs`'s string-based `Guid.TryParse` usage).
- `news_author`: script had `VARCHAR(128) NOT NULL` — live is `VARCHAR(500)`, nullable.
- `news_photo0` / `news_photo1` / `news_photo2`: script had `MEDIUMBLOB` (16MB cap) — live is
  `LONGBLOB` (4GB cap).
- `news_stamp` / `stamp` defaults: script had `DEFAULT (UTC_TIMESTAMP(6))` — live is
  `DEFAULT CURRENT_TIMESTAMP(6)` (server local time, not UTC — a real behavioral difference).
- `UNIQUE KEY` on `id`: script named it `uq_news_id_auto` — live has it auto-named `id`.
- Table-level charset/collation: live pins `DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`
  explicitly — the script didn't specify one before.

**Verify against the live shape again (`DESCRIBE news;` / `SHOW CREATE TABLE news;`) before
writing new MySQL DDL against `news`** — there is still no automated schema-diff check for
`mysql/`, so drift like this can reappear silently whenever the live table is changed by hand.

### ⚠️ `news_photo0`/`news_photo1`/`news_photo2` (LONGBLOB) are dangerous at scale on live Winhost

**Never reference a `news` photo BLOB column in any query whose execution plan must materialize
more than one row** — a temp table (`CREATE TEMPORARY TABLE` + `INSERT ... SELECT`), a window
function, or anything else that buffers multiple rows. Confirmed live 2026-08-31: a bare
`news_photo0 IS NOT NULL` (no `LENGTH()`, no base64) in such a query hangs indefinitely on the live
Winhost host — reproduced identically across an `INSERT INTO temp_table SELECT` rewrite, a
temp-table-free window-function rewrite, and a plain multi-row `UPDATE ... WHERE news_photo0 IS
NOT NULL` (even with a `LIMIT`, once matching rows become sparse enough that the scan has to check
many candidates). Isolated via `SHOW FULL PROCESSLIST` to the exact statement (`State: executing`,
not a lock wait), so it's a genuine execution-time pathology on this host, not contention. **A
single-row lookup by primary key is unaffected** — `sp_news_doc_get` and `sp_news_default`'s final
per-item join read `news_photo0` directly and are fast, because they only ever touch one row.

### Cached flags on `news` (`has_photo0`)

`news.has_photo0` is a **derived cache** of `news_photo0 IS NOT NULL`, added 2026-08-31 for exactly
the reason above — the list/home-page queries need to know "does this row have a photo" across
*every* row, and touching the real column at that scale hangs. Same pattern as
[`dbo.lake.isFish`](#cached-flags-on-dbolake-isfish--nofish) (MSSQL), adapted for MySQL:

- **Only two `BEFORE INSERT`/`BEFORE UPDATE` triggers on `news` itself may write it**
  (`TR_news_has_photo0_ins`/`TR_news_has_photo0_upd`, `script01_createTable.sql`) — each sets
  `NEW.has_photo0` from `NEW.news_photo0` for the one row being written, the proven-safe single-row
  case. Never set it from a proc or app code.
- Added via `ALGORITHM=INSTANT` (MySQL 8.0.12+, InnoDB) — metadata-only, no table rebuild, no
  per-row blob read during the `ALTER` itself. Deliberately **not** a
  `GENERATED ALWAYS AS (news_photo0 IS NOT NULL) STORED` column: a stored generated column forces
  `ALGORITHM=COPY` (a full table rebuild reading every row's blob) for the `ALTER`, and a `VIRTUAL`
  one is computed at read time — still touching the blob per row on every list query, defeating the
  point.
- **Backfilling or re-deriving this at scale must go row-by-row by primary key**, never via a bulk
  `UPDATE ... WHERE news_photo0 IS NOT NULL` (see the warning above — confirmed to hang once the
  match set is large/sparse). The one-time 2026-08-31 backfill used a transient cursor-based
  procedure that iterated by `id` range (not by the flag, which never changes for a genuinely
  photo-less row and would loop forever re-selecting it) and issued one single-row
  `UPDATE news SET has_photo0 = (news_photo0 IS NOT NULL) WHERE news_id = ...` per row; it was
  dropped from both databases once the backfill was confirmed complete (transient tooling doesn't
  stay in the repo, same rule as `script20_Migration.sql` one-off backfills).
- `sp_news_list_json` and `sp_news_default`'s group-selection queries (`envfish-db/mysql/script02_Proc.sql`)
  read `has_photo0`, never `news_photo0`, for anything that scans more than one row.

### News list order and `news.edit_stamp` (2026-09-18)

`sp_news_list_json(p_country, p_offset, p_limit, p_sort)` (docapi's `GET /news/list`) is ordered by the
**caller's role**, which docapi passes down as `p_sort`: `'edited'` (admin) — most recently *edited* first,
`v_news_list_rows.last_edit`; anything else, including NULL (registered user, guest) — newest article
*date* first, `news_stamp`. Both break ties on `id DESC`, and the CA padding block is ordered the same way.
The guest cap (first 100 rows) is **not** here — docapi applies it. This replaces the insertion-order
(`id DESC`) sort applied earlier the same day.

- **`news.edit_stamp DATETIME(6) NULL`** is "when an editor last changed this article". NULL means never
  edited since the column existed; readers use `COALESCE(edit_stamp, stamp)` — that is `last_edit`. **No
  backfill**, deliberately. It is written **explicitly** by the five write procedures
  (`sp_news_admin_draft_create`, `_publish`, `_photo_update`, `sp_news_doc_insert`, `sp_news_doc_update`)
  and **not** by a trigger or `ON UPDATE CURRENT_TIMESTAMP`: the `has_photo0` backfill and any other
  maintenance `UPDATE` must not count as an edit. A new write path that changes an article must stamp it.
  `stamp` is a different thing — when the row was *created*.
- The schema script only *describes* the column. Getting it onto the live table was a one-off `ALTER TABLE … ADD COLUMN … ALGORITHM=INSTANT` (metadata only, no blob read), applied from the control panel (that script has since been deleted, per the rule for applied one-off files); it is deliberately not in `script01_createTable.sql` — see "Where each kind of change goes": schema scripts describe the final shape, migrations are one-off and transient.
- **`sp_news_list_json` changed signature (3 → 4 parameters) and MySQL has no overloading.** The docapi
  that calls it must be deployed in lock-step — the one-off control-panel script (deleted once applied), then docapi 1.18.1
  straight after, then cproxy 0.17.1 (which supplies the role). Rollback is the
  mirror image — the previous definitions from git (`89ac50e`) together with docapi 1.16.0; `edit_stamp` stays in place.
- Tests: `mysql/UNIT_TESTS/unit_test@NewsListSort.sql` (8): the column, the view's `last_edit` fallback,
  the stamp on each write path, and the procedure's definition. **The ordering itself is not asserted by a
  test** — a procedure's result set cannot be captured from SQL (see "Testing MySQL procedures") — so it
  was verified by `CALL`ing the procedure against a real MySQL 8.0.46, from the mysql CLI *and* through
  Connector/J (`date` → newest article date first; `edited` → last edit first; CA padding follows each).
  Also proven: both control-panel scripts apply cleanly and idempotently, the upgraded schema is
  byte-identical to a fresh build from the sources, and the rollback restores the previous definitions exactly.

## MySQL `envdata` (`mysql/envdata/`) — water and weather data

A **second, separate** MySQL database: the transactional water/weather store on the `debian-mysql` droplet (MySQL 8.4
LTS, `mysql/Docs/install_mysql.md`), not the Winhost news database above. It replaces the MSSQL water/weather tables
(`WaterData`, `CurrentWaterState`, `ows_meteo`, `weather_Forecast`, `StationPressureDay`, ...); MSSQL keeps the fish
domain and `WaterStation` as the station master. Writers: waterservice and weather (C#, csnode). Reader and the bridge
to MSSQL: env_service. Plan: `efcs-backend/service/env_service/docs/env_service_plan.md` (gitignored).

- **Own build and harness**, same rules as `mysql/`: `script0.sql`, `script01_createTable.sql`,
  `script01_createView.sql`, `script02_Proc.sql`, concatenated by `envdata/generate_db_script_ffi2.cmd` (add new
  scriptNN files there); `envdata/build.cmd <host> <user> <database>`; tests in `envdata/UNIT_TESTS`
  (`autorun.bat`, a copy of the `mysql/UNIT_TESTS` harness; `config.ini` is local and gitignored).
- **Conventions** (headers of `script0.sql` / `script02_Proc.sql`): UTC everywhere; metric; **air pressure in mm Hg**
  (`mm = hPa x 0.750062`, `DECIMAL(5,1)`), never hPa; pH is the real value. No application touches a table: views for
  reads, procedures for writes, each naming its caller. Procedures have no parameter defaults (callers pass NULL) and
  **never start, commit or roll back a transaction**, so a test can wrap them; `sp_water_reading_rotate` (partition
  DDL) is the one exception and its tests clean up by hand. Batches arrive as one JSON array parameter (`JSON_TABLE`).
  An unknown station `mli` is `SIGNAL SQLSTATE '45000'`.
- **The fills** (`sp_fill_water_reading_day`, `sp_fill_flow_state`, `sp_fill_pressure_state`) read at READ COMMITTED
  and restore the caller's isolation: under REPEATABLE READ an `INSERT ... SELECT` share-locks every row it reads and
  would block the collectors for the whole run. Flow and pressure are the ported MSSQL rules; their parity with
  `fn_station_flow_state` / `fn_station_pressure_days` was proved 2026-11-25 on local envionx data (see CHANGELOG).
- **Window functions:** give calls that share a partition/order a **named `WINDOW`**. Written inline, MySQL 8.0 runs
  each `LEAD`/`LAG` as its own pass (12 passes = 33 s of a 47 s pressure fill; one named window: 10 s).
- **`water_reading` is partitioned by UTC day** (`p_YYYYMMDD` + `p_max`), kept 30 days by dropping partitions, never by
  row deletes. It has no foreign key (partitioned InnoDB cannot).

## MySQL `envmap` (`mysql/envmap/`) — map layers for the map service

A **third** MySQL database, on the same debian-mysql droplet as `envdata` but on its own volume (volume-envmap,
`/mnt/volume_envmap`): `Lake_Shape`, `lake_dam`, `lake_waterfall`, whose only home it is since group D (see "Shapes live on
envmap" above), and
`lake_map`, which exists only here (written by the envmap service; a rebuild of envmap must carry it over from the live
database). Table/column names as the former MSSQL tables (case-sensitive on Linux), no foreign keys (no `lake` table).
A water-body merge runs `sp_merge_lakes` here (shapes, dams, waterfalls and `lake_map` rows).

- **Tablespace first**: every table names the general tablespace `envmap`. Create it once per server with
  `tablespace_droplet.sql` (droplet; header lists the `innodb_directories` / systemd steps and the restart) or
  `tablespace_local.sql` (Docker mysql-local, file in the datadir), then `envmap/build.cmd <host> <user> envmap`.
- **Shapes**: `GEOMETRY NOT NULL SRID 4326` is geographic in MySQL with **latitude-longitude axis order**. WKB from SQL
  Server is x = longitude: load it with `ST_GeomFromWKB(wkb, 4326, 'axis-order=long-lat')`, never without the option.
- **Writes**: envmap is the master. Loaders' `ENVMAP_WRITE_*.sql` scripts, `sp_merge_lakes` and `barrier_angle.py
  --update` change it, with the binary log on (the copies replicate). The CTRL -> envmap copy tools (`export_envionx.sh`,
  `load_envmap.sh`, `bar_deg_update.sh`, `push_envmap.py`) are gone with CTRL's tables.
  A rebuild restores from a backup of envmap itself.
- **Read surface** (`script02_Funct.sql`, all return JSON / bytes so tests can assert on them): `fn_shapes_bbox_geojson`
  (map tiles), `fn_lake_shape_geojson`, `fn_barriers_bbox_geojson`, `fn_lake_barriers_json`, `fn_lake_map_list_json`,
  `fn_lake_map_pic`; helper `fn_shape_length_m`. Ported from the MSSQL readers, minus lake names (no `lake` table); those MSSQL readers are removed (2026-12-05/07). Caller:
  the envmap service (`efcs-backend/service/envmap`), which reads only through them.
- **Write surface** (`script02_Proc.sql`): `sp_lake_map_insert` / `sp_lake_map_update` / `sp_lake_map_delete`, results
  in OUT parameters (`created`/`existing`/`updated`/`duplicate`/`deleted`/`not_found`), dedup per (owner, SHA1(bytes +
  link)), every call checks the owner. Caller: the envmap service. Tests:
  `UNIT_TESTS/unit_test@EnvmapWrite.sql` (7). `sp_merge_lakes(from, to, OUT result)`: the envmap half of a water-body
  merge (TEST 8-9); it also moves `lake_doc` rows (`docsMoved`, `docsDropped`).
- **`lake_doc`** (2026-12-07, envmap-only): documents of a water body (PDF, Word, ODT, RTF, UTF-8 text), one file per
  row, unique per (lake_id, SHA1(bytes)). Reads `fn_lake_doc_list_json`, `fn_lake_doc_file_part`; writes
  `sp_lake_doc_insert` / `sp_lake_doc_delete`. Caller: envmap `LakeDocumentController`. Tests: EnvmapWrite 10-13.
  Applied live on mysql-local 2026-12-07 with `USE envmap`; replicated to the droplet (verified).
- **`bar_deg`** (`lake_dam`, `lake_waterfall`): the map symbol rotation, computed in Python by `load/barrier_angle.py`
  (MySQL lacks `ShortestLineTo` / `STBoundary`; a port of the former MSSQL `fn_lake_barrier_map`, 99.2% identical, 205 of
  26,257 off by 1 degree, 6 by 3-19). `--update` writes only the values that differ.
- **`Lake_Shape_index`** (envmap-only cache: len_m + lon/lat rectangle per shape) is what makes tiles fast (5-degree box
  20.8 s -> see CHANGELOG). Only the `TR_Lake_Shape_index_*` triggers write it (`script02_Proc.sql`; they fire for
  LOAD DATA, not for TRUNCATE); `sp_lake_shape_index_fill(NULL | lake_id)` rebuilds it.
- **Sort buffer**: the ordered feature lists sort whole GeoJSON features; one big outline exceeds the default 256 KB
  `sort_buffer_size` (ERROR 1038). The two shape readers raise the session value to 64 MB and restore it on every exit.
- **`park`** (2026-12-14, envmap-only): US / Canada park boundaries, unique per `park_source` + `park_source_id`
  (PAD-US 4.1 Fee + Easement / Designation / Proclamation / Marine, CPCAD land + marine, NOAA MPA Inventory for US marine
  areas; PAD-US Marine and NOAA MPA overlap). Loader `load/park_load.py padus --state XX|ALL [--class fee|easement|
  designation|proclamation|marine|rest]` (Fee from the National Map layer; the other classes from USGS's public combined
  PAD-US 4.1 feature service on ArcGIS Online, ids `<ST>:<E|D|P|M>:<hash>`; the ScienceBase geodatabase sits behind a
  captcha) / `park_load.py cpcad [--province XX]
  [--marine | --marine-only]` / `park_load.py noaampa`
  (ArcGIS REST layers as GeoJSON, pages cached under `--workdir`; a page that times out is asked again smaller, down to
  one feature, then with coarser server simplification; `--page N` starts small). PAD-US parcels merged per state +
  Unit_Nm + Des_Tp + Mang_Name. Writes `ENVMAP_WRITE_*.sql` upserts: run on ONE copy with the binlog on
  (`--apply docker:mysql-local`). Readers must go through functions / procedures (none written yet). Tests: EnvmapPark.
  The NHDPlus / WBD modelling tables created beside it the same day moved to `geomap` (below).
- Function parameters that compare with table text carry `CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci`: a parameter
  takes the database default collation, which differs on servers whose default is not 0900_ai_ci (mysql-local).
- Tests: `envmap/UNIT_TESTS` (harness copied from envdata; `config.ini` local and gitignored).

## MySQL `geomap` (`mysql/geomap/`) — modelling layers, CTRL only

A **fourth** MySQL database (2026-12-14): layers only CTRL needs, too big for the droplet. It exists **only on CTRL's Docker
mysql-local** (general tablespace `geomap`, file `geomap.ibd` in the datadir F:\mysql-local\data) and is **not replicated**:
the envmap channels in both directions carry `REPLICATE_DO_DB=envmap`, and every write runs with
`SET SESSION sql_log_bin = 0` (`tablespace_local.sql`, `build.cmd` and the loader scripts set it), so its rows never reach the
binary log — the droplet's IO thread would otherwise copy them into its relay log on the small waterdb volume.

- Tables (`script01_createTable.sql`): `nhd_flowline`, `nhd_catchment`, `nhd_plusflow`, `nhd_flowline_vaa` (USGS NHDPlus V2
  or HR network; `comid` BIGINT holds both, `nhd_release` + `vpu_id` say where a row came from so one unit reloads on its
  own) and `wbd_huc` (WBD HUC polygons of every level; parent = 2-digit-shorter prefix). Canada: `chn_work_unit`,
  `chn_flowline`, `chn_flowline_vaa`, `chn_catchment`, `chn_waterbody`, `chn_hydrolocation` (NRCan Canadian Hydrospatial
  Network, ids are UUIDs as BINARY(16) via UUID_TO_BIN, so separate from the BIGINT nhd_* tables; `work_unit_code` per
  row; `name_id` = CGNDB key; only region 01 (NB / NS / PE) released in Dec 2026). The rest of Canada: `nhn_work_unit`,
  `nhn_flow`, `nhn_junction`, `nhn_waterbody`, `nhn_obstacle` (NRCan GeoBase National Hydro Network, 1:50 000; NID as
  BINARY(16) via UNHEX; no catchments / VAA: walk flow.to_junction -> next flow.from_junction; units the CHN covers are
  not loaded). Alaska outside NHDPlus HR: `nhdh_flowline`, `nhdh_flow`, `nhdh_waterbody`, `nhdh_feature` (plain USGS NHD
  High Resolution per HU4, keyed by NHD permanent identifier; `hu8` generated from the reach code, so a reader can prefer
  the HR rows of the 28 HU8 units that have both; Alaska's NHD VAA is empty and not loaded; 1907 also takes in the
  Canadian Yukon headwaters, which NHN covers too). Mexico: `inegi_subbasin`, `inegi_flowline`, `inegi_drain_point`,
  `inegi_waterbody`, `inegi_place_name` (INEGI Red Hidrográfica 1:50 000 ed. 2.0, per Región Hidrológica RH01..RH37;
  lines connect end -> start, `inegi_flowline_start` is indexed for the walk; lines have no names, the toponimia points
  do; water bodies keyed (cve_subc, idbd) as one lake can be in two sub-basins). Shapes 2-D, SRID 4326,
  'axis-order=long-lat'. Readers must go through functions / procedures (none written yet).
- Build: `tablespace_local.sql` once, then `build.cmd <host> <user> geomap`. A rebuild reloads from the source files.
- Loader: `../envmap/load/nhdplus_load.py vpu <VPU> --download` (EPA NHDPlus V2.1 NHDSnapshot / NHDPlusCatchment /
  NHDPlusAttributes 7z, extracted with 7-Zip: Windows tar.exe has no LZMA; `SEVENZIP`, PATH or Program Files) and
  `nhdplus_load.py wbd <HU2> --download` (USGS `WBD_<HU2>_HU2_Shape.zip`, every level) and
  `nhdplus_load.py hr <HU4> --download` (NHDPlus HR GeoPackage per HU4 from USGS prd-tnm, read with sqlite3, no GDAL;
  `nhd_release` 'HR', `vpu_id` = the HU4, comid = NHDPlusID; Alaska is published per HU8 (28 beta units, Cook Inlet
  and parts of 1905-1908): pass the 8 digits; the rest of Alaska has no NHDPlus HR) and `nhdplus_load.py chn <work unit> --download` (NRCan
  `chn_rhc_<unit>.zip` GeoPackage -> chn_*) and `nhdplus_load.py nhn <unit> --download` (NRCan GeoBase NHN shapefiles
  `nhn_rhn_<unit>_shp_en.zip` -> nhn_*) and `nhdplus_load.py nhd <HU4> --download` (USGS NHD_H_<HU4>_HU4_GPKG ->
  nhdh_*) and `nhdplus_load.py inegi <RHnn> --download` (INEGI `region_hidrografica/<upc>_s.zip`, upc 702825006975 +
  region -> inegi_*); `--db geomap` is the default.
  03S + WBD 03 are ~830 MB at full resolution (`--simplify(-catchment) 0.0002` cuts it a lot).
- Tests: `geomap/UNIT_TESTS` (GeomapHydro, GeomapSchema, GeomapChn, GeomapNhn, GeomapNhdh, GeomapInegi; harness copied from envmap, `config.ini` local and
  gitignored). SRID 4326 stores radians: compare coordinates within a tolerance (-63.9 reads back -63.89999999999999).

## Changelog

Moved to [`CHANGELOG.md`](./CHANGELOG.md) (same directory) for readability.
Newest entries first there.
