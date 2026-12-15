## Test-first for every bug fix

**Test-first for every bug fix — no exceptions:**
1. **Write a unit test that reproduces the bug FIRST** and run it — it must **FAIL** against the
   current code. That failing test is your proof the bug is real and understood.
2. **Only then apply the fix.**
3. **Write/keep unit test(s) that VERIFY the fix** — they must **PASS** after the change.

A bug fix that ships without a failing-then-passing test is incomplete. This applies to **every
service and every change** here — see [Writing unit tests](mssql-unit-tests.md#writing-unit-tests-mssqlunit_testsreadmemd)
and [Structure unit tests](mssql-unit-tests.md#structure-unit-tests) for how, and `mssql\UNIT_TESTS\autorun.bat` to run them.
