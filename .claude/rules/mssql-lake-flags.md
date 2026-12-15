---
paths:
  - "mssql/**"
---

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
transient, per the [schema-scripts rule](mssql-schema-scripts.md) that one-off backfills do not stay in the repo). A fresh build needs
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
