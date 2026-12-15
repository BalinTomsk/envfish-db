---
paths:
  - "mysql/**"
---

## MySQL (`mysql/`)

Guidance below is specific to `mysql/` and does not override the `mssql/` rules — SQL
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
  chain backing `script02_Proc.sql`'s read procedures; see ["Testing MySQL procedures"](mysql-unit-tests.md#testing-mysql-procedures--put-the-query-in-a-view) for why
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

### Applying a script

- Real connection details (host, database, user, password) live **only** in the frontend app's
  gitignored `connectionStrings.config` / MySQL helper class — never hardcode real credentials
  into this repo's `.sql` files or into this repo's `CLAUDE.md` or `.claude/rules/` files.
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
