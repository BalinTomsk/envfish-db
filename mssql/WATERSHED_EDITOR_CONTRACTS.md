# Watershed editor identity view

Caller: FishFind.Web WatershedEditorRepository, the native port of aspnet/Editor/WindshieldListCA.aspx.cs.

`dbo.vw_lake_identity` is an updatable projection of lake_id, lake_name, locType and the base lake stamp. New Item inserts the same three supplied values as the original TPureDb call, allowing normal defaults and TR_Lake_INS to create source/mouth placeholders. Last Lake sorts this view by stamp DESC exactly as the source table query did. The existing joined vw_lake is unsuitable for that operation: its stamp includes endpoint edits and its row requires both endpoints. No duplicate function/procedure or model change was introduced.

Definition: script01_createView.sql. Tests: UNIT_TESTS/unit_test@WatershedEditor.sql. Both tests failed before the view existed, then passed after its source definition was installed only on localhost/envionx. Each owns a named rolled-back transaction. The full fresh-schema harness has 742 PASS and the same 15 baseline failures; the local harness has no SMTP credentials.

Core additionally tests actual creation/search, coordinate fixture retrieval, rejected insertion and rollback against localhost only. No live application row was created or changed for QA. There is no production deployment in this change.

Activation order, only after separate explicit deployment authorization: install this view on the intended database, configure the existing private WatershedEditor connection if needed, then opt in with WatershedEditor:NativeContracts. Default Core configuration keeps the original alias on Web Forms. Native authenticated browser visual/interaction parity remains unfinished. Authorization remains in the application and retains the existing administrator allowlist; account types do not grant write access.
