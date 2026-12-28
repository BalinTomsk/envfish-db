# Native tributary editor contracts

Authorized scope: missing versioned editor contracts and localhost tests (user instruction,
2026-11-30). No table/index change or production data change. Installed in production 2026-12-28 (see Activation).

Legacy specification: aspnet/Editor/EditTributary.aspx.cs, AddTributary / DeleteTributary /
RunCoreCommand. Core caller: NativeTributaryEditorCommands.SendAsync.

## Contracts

sp_tributary_editor_add inserts the original forward row with independently parsed coordinates
and elevation, then reuses sp_add_tributary for its original reciprocal behavior. It returns the
forward identity as the procedure return value. The shared procedure remains unchanged.

- The target's exact locType of 1, 8 or 8192 enables reciprocal inflow/outflow rows.
- Through (2) retains the forward-insert trigger's source/mouth updates and creates both
  reciprocal directions. Existing point IDs and metadata are retained.
- Link (1) retains the legacy helper's two forward side-1 rows. This migration does not deduplicate
  or redesign that behavior.
- Joined (64) and flowing targets do not gain invented reciprocal rows.
- A failure row from sp_add_tributary becomes error 51001. Forward insertion and trigger effects
  are rolled back with it. A caller's committable transaction uses a savepoint; a doomed outer
  transaction remains the caller's responsibility. Calls without a transaction are atomic too.

sp_tributary_editor_delete returns the deleted row count. It uses fn_EditTributary plus side<=8
exactly as the legacy helper does, including rows visible from the opposite endpoint. It deletes
only the chosen row. It does not cascade-delete counterparts, restore endpoints, or expose joined
rows that the original editor hides.

Authorization and antiforgery remain the portal's responsibility. Neither procedure grants roles.
The existing functions/views continue to supply the editor's read side.

## Verification

All eight unit_test@TributaryEditor.sql regressions fail without the contracts and pass afterward.
Each test uses real tables and an isolated transaction, rolled back at the end. The reciprocal-error
test adds a real table constraint inside its rollback-only fixture; it asserts error 51001 specifically,
so a missing procedure cannot produce a false pass.

localhost/envionx held an older sp_add_tributary definition. It was refreshed from the existing
versioned source for the fresh-contract tests. A read-only production definition check confirmed that
production still uses the older placeholder branch. A separate localhost transaction temporarily used
that real production definition and compared native versus legacy Through operations: normalized rows,
coordinates, elevations and trigger effects matched. Rollback restored the original local canonical
procedure; its SHA-256 hash was verified unchanged. No remote database was changed.

Fresh-schema autorun.bat: 713 PASS, 15 FAIL. The same 15 failures occur on the previously verified
unchanged baseline; no new failures. The credentials-free worktree configuration has no SMTP sender
and sends no mail. Administrator browser parity remains a separate, pending check.

## Activation

Both procedures were installed in production on 2026-12-28 with the user's approval; sp_add_tributary was left as it
was. The setting is on for the local Core site only. No Add or delete has been run through them on production yet.
With production's older sp_add_tributary, unit tests 2 and 7 fail by design.

Apply only sp_tributary_editor_add and sp_tributary_editor_delete from script02_Proc.sql to the
intended database before enabling TributaryEditor:NativeContracts. Keep the deployed sp_add_tributary
unchanged for migration parity: the wrapper inherits its existing behavior. Do not automatically
refresh production's older reciprocal procedure from the canonical source as part of this migration;
that behavior change needs separate review and permission. Production application requires explicit
permission. ConnectionStrings:TributaryEditor
can select a dedicated local database for the native editor.

The default remains the staged legacy command implementation until activation. Source parity and
local tests do not establish complete visual/role/state parity.
