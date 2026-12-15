# CLAUDE.md — Database (all services)

Guidance for Claude Code when changing the database for **any** Fish Find service.
This folder holds the SQL Server schema (`mssql/`) and the MySQL variant (`mysql/`).
Rules are about `mssql/` unless stated otherwise — see
[`.claude/rules/mysql-schema.md`](.claude/rules/mysql-schema.md) for the MySQL-specific workflow.

## ⚠️ READ THIS FIRST — non-negotiable

**Read this entire `CLAUDE.md` before touching anything in this repo.**
That includes the rule files in [`.claude/rules/`](#rules--clauderules): every **always** file, plus every
file whose scope covers what you are about to touch.

## Rules — `.claude/rules/`

The rules for this repo are split into topic files. Files marked **always** load with this file. The others
carry `paths:` frontmatter, so Claude Code loads them only once it works on a matching file. **Nothing loads
them for you when you plan a change without opening such a file, work from another repo, or use another
agent: open them yourself.** Add or change a rule in these files, not here.

| File | Applies to | Sections |
|---|---|---|
| [`test-first.md`](.claude/rules/test-first.md) | **always** | Test-first for every bug fix |
| [`database-design.md`](.claude/rules/database-design.md) | **always** | "Important": distributed schema, GUID v7, no direct table access, no duplicate objects |
| [`environments-and-secrets.md`](.claude/rules/environments-and-secrets.md) | **always** | Environments (local, CTRL), Secrets |
| [`mssql-schema-scripts.md`](.claude/rules/mssql-schema-scripts.md) | `mssql/**` | Golden rule: never edit the generated file; How `ffi2.sql` is generated; Where each kind of change goes; Idempotency; Typical change checklist |
| [`mssql-unit-tests.md`](.claude/rules/mssql-unit-tests.md) | `mssql/**` | Running the database unit tests; Writing unit tests; Structure unit tests |
| [`mssql-users.md`](.claude/rules/mssql-users.md) | `mssql/**` | OAuth / external logins; Account types (`Users.userType`); Per-user prime allocation |
| [`mssql-lake-flags.md`](.claude/rules/mssql-lake-flags.md) | `mssql/**` | Cached flags on `dbo.lake` (`isFish` / `noFish`) |
| [`mysql-schema.md`](.claude/rules/mysql-schema.md) | `mysql/**` | MySQL (`mysql/`); Golden rule; Applying a script; Drift reconciled 2026-08-31 |
| [`mysql-unit-tests.md`](.claude/rules/mysql-unit-tests.md) | `mysql/**` | Test-first adapted for MySQL; Structure MySQL unit tests; Testing MySQL procedures |
| [`mysql-news.md`](.claude/rules/mysql-news.md) | `mysql/**` | `news_photo0`/`1`/`2` are dangerous at scale; Cached flags on `news` (`has_photo0`); News list order and `news.edit_stamp` |
| [`mysql-envdata.md`](.claude/rules/mysql-envdata.md) | `mysql/envdata/**` | MySQL `envdata`: water and weather data |
| [`mysql-envmap.md`](.claude/rules/mysql-envmap.md) | `mysql/envmap/**`, `mssql/**` | Shapes live on envmap (group D); MySQL `envmap`: map layers for the map service |
| [`mysql-geomap.md`](.claude/rules/mysql-geomap.md) | `mysql/geomap/**` | MySQL `geomap`: modelling layers, CTRL only |

## What a water body is — read `docs/water-bodies.md`

[`docs/water-bodies.md`](docs/water-bodies.md) describes the water-body model: one `dbo.lake` row for every type,
the `locType` bitmask, the three kinds of id (GUID / CGNDB-or-GNIS / `state_id`), source and mouth in
`dbo.Tributaries` (where country and state live), shapes, units, fish evidence rows and known data oddities. Read it
before changing any water-body object, and update it when the model changes.

## Changelog

Moved to [`CHANGELOG.md`](./CHANGELOG.md) (same directory) for readability.
Newest entries first there.
