---
paths:
  - "mssql/**"
---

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
write unit tests to verify the fix (they must PASS).** See the [test-first rule](test-first.md).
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
