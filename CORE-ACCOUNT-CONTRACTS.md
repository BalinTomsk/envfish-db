# Core account contracts — 2026-12-03

Caller: FishFind.Web native account cohort (default off). Five functions provide profile, email lookup/validation, cooldown and gateway credentials. Seven procedures preserve one-time email tokens, confirmation, profile save/delete/ban. Existing tables and the original two admin GUIDs are retained. The user approved versioned authentication contracts and local tests only; no production deployment is included.

All ten transactional rollback tests failed before the objects existed and pass locally after installation. The full isolated harness has 35 failure signatures, identical to unchanged baseline 95c6aee, with no new signatures. The full suite is not clean. Local email notifications were suppressed during harness runs and the original notifier restored afterward.

Production deployment requires separate authorization. Install contracts before enabling the companion frontend cohort; merging source does not activate authentication.

Post-rebase full harness: 755 passing assertions; 48 failure/error lines match the baseline after normalizing timings, whitespace and disposable database names. All ten AccountPortal tests pass. Earlier 35-signature reporting used a narrower filter; this broader count includes additional error rows and FAIL text. No new failures.
