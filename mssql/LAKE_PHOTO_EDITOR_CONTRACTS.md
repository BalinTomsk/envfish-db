# Native water-body photo editor view

2026-12-01. Callers: FishFind.Web LakePhotoEditorRepository, LakeDescriptionEditor and NativeLakePhotoEditorCommands.

The new updatable dbo.vw_lake_image projection is the single read/delete contract for native editor photo count/list, owner-checked bytes and owner-checked deletion. It preserves all table fields, many photos per owner and source ordering by lake_image_stamp. Uploads reuse the unchanged dbo.sp_add_lake_image, including global image-hash deduplication and its two-column inserted result; its caught error rows continue to count as skipped uploads in the legacy form.

Four real-table tests each use their own rolled-back transaction. They fail against the absent view and pass once it is installed, both locally and in fresh generated schema. The full localhost harness has 734 PASS with the same 15 baseline failures (after timing/temp-name normalization). The isolated notifier has no SMTP credentials and sends no mail.

No production changes. Production sp_add_lake_image was inspected read-only and retains the expected global hash lookup/inserted result. The new view does not exist there. A production rollout needs separate explicit approval to install only this view, then activate LakePhotoEditor:NativeContracts on the Core host and configure the intended connection. Description saving has its own flag/contract; both editor connections must target the same intended data store for a fully native editor workflow. Never test photo deletion/upload against the shared production preview connection.

Native resize uses Windows GDI+ to retain Framework bytes and hashes. Small/boundary/landscape/portrait outputs match compiled legacy byte-for-byte. Core has 595 passing checks, including upload cap, raw metadata, dates, duplicate messages, partial failures, owned deletion, HTTP authorization/antiforgery and localhost rollback workflows. No preview activation or administrator browser comparison was performed; those remain pending.

**Update 2026-12-29:** with the user's approval, dbo.vw_lake_image was created in production in a transaction, with the same definition as the tested copy; it returns every row of dbo.lake_image. LakePhotoEditor:NativeContracts is on for the local Core site; the code default stays off. The administrator browser comparison is done; upload, duplicate and delete gave the same rows as the original on localhost. A first real upload or delete on production data is still pending.
