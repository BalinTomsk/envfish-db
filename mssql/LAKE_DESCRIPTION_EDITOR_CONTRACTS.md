# Native water-body description save

2026-12-01. Caller: `FishFind.Web.Features.Water.NativeLakeDescriptionCommands.SaveAsync`.
Source: `aspnet/Editor/LakeEditor.aspx.cs` (`RunCoreCommand`, `SaveLakeGeneral`) and compiled `Database/TValue.cs`.

`dbo.sp_lake_description_save` ports the ordered name/link, station, measurement/flag, description and secondary-GUID updates. Its caller owns a Serializable transaction and completes only on `@ok=1`; failed blocks report the original message and roll back all edits. A secondary-GUID collision retains earlier edits and reports the original warning. `sp_save_lake` is reused unchanged for finalization, including its swallowed error-row behavior. The application supplies its local timestamp, as the source does. Locked and editor are not saved by this legacy form.

The existing docapi `sp_lake_description_update` remains unchanged: it is a partial patch with protected name/source/mouth fields, different empty-state/NoFish rules and JSON_VALUE length limits, so it cannot implement this full-form workflow without changing API behavior. This editor contract preserves full-field replacement and block-specific failure semantics. It never writes the derived isFish cache; NoFish is guarded by live lake_fish presence.

Eight real-table transaction tests failed on the absent procedure and passed after implementation, both on localhost/envionx and fresh generated schema. Full suite: 730 PASS, the same 15 baseline failures after normalizing timing/temp database names. The isolated notifier has no SMTP credentials and sends no mail. Local WaterStation.sid is an identity but source declares it non-identity; the fixture supports both without schema changes.

Only localhost was modified. Read-only production inspection confirmed the existing sp_save_lake definition and relevant column sizes. Production deployment requires separate explicit approval. Install only this new procedure, then opt into `LakeDescriptionEditor:NativeContracts=true` on the intended connection. `ConnectionStrings:LakeDescriptionEditor` selects native save/read/export data. Photos still use the legacy bridge and its own data connection; do not invoke shared production-backed upload/delete controls for QA. Administrator browser comparison remains pending.
