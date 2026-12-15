# Native portal footer counter (staged)

User authorization: 2026-12-08, add the read-only contract and test locally; no production deployment or data change.

`dbo.fn_portal_footer_counter()` returns `nvarchar(max)` for the original counter key. Missing row and SQL NULL return the original empty string. Stored text is not parsed, trimmed, formatted or incremented. The existing client owns numeric formatting, two-minute caching and snapshot fallback.

Caller: `FishFind.PortalServices.SqlPortalFooterCounter.ReadAsync`, via the private `footer-counter` API. Core's `FooterVisitCounter` remains HTTP-only, including home/news. Application code never reads the table directly. Source: `Site.Master.VisitCounterQuery`, `ReadSingleString` and `CoreIdentity.HandleFooterCounter`.

Function source: `script02_Funct.sql`; tests: `UNIT_TESTS/unit_test@PortalFooterCounter.sql`. Five transaction-isolated tests cover raw, absent, null, formatted and invalid values. The missing-contract test failed before implementation; all five pass afterward on localhost. Local fixtures are rolled back. No counter/table schema or seed changes.

Deployment order, only after separate authorization: apply the function on the intended portal database; grant EXECUTE to the service identity; run native service `--check-contracts`; deploy/start the service; then configure the website's optional `Diagnostics:FooterOrigin`. Unset retains the legacy origin. Browser parity and production readiness remain pending.

Full local SQL harness: changed image 750 PASS versus unchanged baseline 745 PASS. Both have the same 42 normalized failure/error lines; no new signatures. This is not a clean full SQL suite. Harness runs used separate disposable localhost databases, credential-free config and mail disabled; each original autorun.bat regenerated its ffi2.sql inside the temporary snapshot. Source generated image was not hand-edited.

Permission clarification (2026-12-09): scalar functions require EXECUTE; table-valued functions require SELECT. Restricted-user frontend readiness tests cover this distinction. No SQL definition or production grant was changed.
