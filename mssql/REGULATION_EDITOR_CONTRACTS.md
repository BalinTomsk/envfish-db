# Native regulation editor contracts

User authorization (2026-11-30): add missing editor contracts to versioned SQL source and test locally.
This does not authorize production deployment. No table, index, seed or production data changes.

Caller: FishFind.Web's NativeLakeRegulationEditorCommands / NativeLakeRegulationEditorRepository,
ported from aspnet/Editor/LakeRegulation.aspx.cs.

- sp_regulation_upsert retains its existing one-JSON-argument docapi contract. Optional
  @editor=1 and @edit_id enable the legacy editor's ID-based identity changes and its
  country-independent duplicate lookup. Existing row country is preserved. New editor rows retain
  the legacy CA default; this is intentional source parity, not a new country policy.
- sp_regulation_clone copies source-owned water-body rules only, retains the legacy column set,
  skips species absent from the target, and skips existing target identities. It returns copied
  and missing-species counts through output parameters. Inherited zone/region rules are not copied.
- sp_regulation_delete deletes by the selected integer ID, including an inherited rule.
- sp_lake_regulation_editor_load returns header, catalogue, water-body species, zone species and
  editable regulations as five result sets. @extra_zone retains the newly saved zone in the grid.
- fn_regulation_editor_fish includes cross-end source/mouth zone matches, as legacy does.
- Notes use OPENJSON's nvarchar(max) projection to preserve the editor's long-text field.

The portal enforces the existing administrator allowlist and antiforgery. These SQL objects do
not grant administrator permissions. Transactions belong to the caller; no transaction is committed
by the clone/delete/read procedures.

## Local verification

All eight unit_test@RegulationEditor.sql assertions failed before the missing contracts were
implemented and passed afterward on localhost/envionx. Fixtures and trigger effects roll back.
The complete fresh-schema autorun.bat build also passed these eight tests and the existing
RegulationUpsert / RegulationRead tests.

Full-suite result: 693 assertions passed, 15 failed. The unchanged committed baseline (7fdad1e)
has the same 15 failures after normalizing elapsed times and temporary database names; no new
full-suite failures were introduced. Existing failures include stale WaterStation fixtures after the
env_service schema change, catch-memo fixtures, user follows and user spots. The suite is not green.
The isolated worktree's credentials-free config did not configure email during the run; its notifier reported a
missing mail section after tests. No SMTP credentials were copied and no notification was sent.

Core verification and browser comparison status are recorded in the frontend's water.md and
LEGACY-RUNTIME-DEPENDENCIES.md. A local database test does not establish complete browser parity.

## Activation order

1. Review/apply the function and procedure definitions from script02_Funct.sql and script02_Proc.sql
   to the intended database. Production application requires separate explicit permission.
2. Publish the corresponding Core build.
3. Set RegulationEditor:NativeContracts=true in private Core settings. An optional
   ConnectionStrings:RegulationEditor routes only this editor to a separate database.
4. Verify all three scopes as administrator against legacy and production at matching viewport/state.

Without the activation flag, the existing bridge remains available while deployment is pending.


