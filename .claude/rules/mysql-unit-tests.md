---
paths:
  - "mysql/**"
---

### Test-first still applies — adapted for MySQL

The [test-first rule](test-first.md) is not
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
[Structure unit tests](mssql-unit-tests.md#structure-unit-tests)), and it is **not optional**: the mysql CLI in batch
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
- **Views are not exempt from the BLOB-at-scale hazard** in [mysql-news.md](mysql-news.md) — a view composing `UNION ALL` /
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
