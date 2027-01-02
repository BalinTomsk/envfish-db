# Native fish habitat editor contract

Authorized scope: versioned editor contracts and local tests only. No production deployment
or production data changes. Legacy source: TFishEditor in aspnet/Editor/FishEditor.aspx.cs and
TValue / SaveDataIntervals in aspnet/Database/.

## Contract

sp_fish_habitat_save(@fish,@editor,@body) is called by NativeFishHabitatCommands.
It ports the original three save phases:

1. Identity, alternate/common/Latin names, water/type/ability masks, integer home range,
   distribution text and fish timestamp.
2. Rule habitat/feed/color masks, Locked, timestamp and the editor's display name. The original
   rule predicate repeats periodStart=-1; the new contract retains that scope. Interval parent
   selection still requires periodStart=-1 AND periodEnd=-1.
3. Existing sp_update_interval calls for types 3,9,17,25,33,41,49,57,65,73. Missing base rules
   are not created. Spawning rules/intervals remain untouched.

The caller owns the transaction. Legacy best-effort phases are retained: errors are returned as
the original SQL error rows, and a failed interval does not skip later saves. Core consumes and
logs those rows. This contract does not introduce new all-or-nothing field validation.

Core parsing matches TValue: list masks OR the actual submitted ListItem values; empty text
becomes NULL, other text is trimmed; home range parses as Int32; intervals parse as Single before
promotion to SQL Float. The existing ordinal-bit checkbox display is retained independently of
the submitted values, including the original non-contiguous Ocean/LimeStone/Clay values.

## Audit-column source reconciliation

Production and localhost were queried read-only: dbo.fish_Rule.editor is varchar(128), nullable.
Legacy saves the editor's display name there. script01_createTable.sql incorrectly declared a GUID.
A fresh-build regression failed against that source before it was corrected to the deployed type.
No live ALTER was needed or performed. Production activation requires only the new procedure,
not a table migration.

## Verification

Nine real-table, rollback-only SQL assertions fail first and pass afterward. Fresh-schema harness:
722 PASS, the same 15 baseline failures. After integrating main 6103019, its unchanged fresh-build baseline has 713 PASS / 15 FAIL; this branch has 722 PASS / the identical 15 FAIL. The isolated harness notifier has no SMTP sender and
sends no email. Core checks cover parsing, actual localhost saves and rollback, HTTP form loading,
antiforgery and command delegation; current counts are recorded in the frontend species.md handoff.

## Activation and remaining work

HabitatEditor:NativeContracts selects the native save command. ConnectionStrings:HabitatEditor
can select a dedicated read/save connection; the default is the primary connection. Existing PDF
operations retain IFishGeneralRepository and its primary connection, so use a wholly local test
configuration for page write QA. The shared preview retains staged legacy save until activation.

The procedure was installed in production on 2026-12-26 with the user's approval. The setting is on for the local
Core site only, where one real save was confirmed on 2026-12-27 UTC.
Administrator browser comparison and full role/state parity remain pending; local tests are not
a completion claim.
