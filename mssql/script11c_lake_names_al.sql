-- ADMIN_WRITE_lake_names_al.sql -- alternative names for four Alabama lakes named in the 2026 regulations under a
-- name FishFind did not have (matched by location to the NHD/GNIS lake, 2026-12-09). Sets alt_name only where it
-- is still empty; never touches lake_name. Run: sqlcmd ... -v COMMIT=0 (dry run) | COMMIT=1
SET NOCOUNT ON; SET XACT_ABORT ON;
GO
BEGIN TRAN;
DECLARE @n TABLE (lake_id uniqueidentifier PRIMARY KEY, expect nvarchar(128) COLLATE DATABASE_DEFAULT,
                  alt nvarchar(128) COLLATE DATABASE_DEFAULT);
INSERT @n VALUES
 ('8AA2E492-0481-50D5-813C-9BAB5B0CB738', N'Choccolocco Creek Lake Number 7', N'Sweetwater Lake'),
 ('2252F466-33A7-5E2A-9ABB-4933A59AA453', N'Shady Grove Lakes', N'Bibb County Public Lake;Bibb County Lake'),
 ('099AA897-7742-5023-8DAC-3CC603A8329A', N'Natchez State Lake', N'Monroe County Public Lake'),
 ('A8D74C94-0026-5E2B-912B-59EB9A0E4900', N'Emmit Wood Lake', N'Washington County Public Lake;J. Emmett Wood Lake');
IF (SELECT COUNT(*) FROM @n n JOIN dbo.Lake l ON l.lake_id = n.lake_id AND l.lake_name = n.expect) <> 4
    THROW 50001, 'a lake is missing or renamed - stop', 1;
UPDATE l SET alt_name = n.alt, stamp = GETUTCDATE()
FROM dbo.Lake l JOIN @n n ON n.lake_id = l.lake_id
WHERE l.alt_name IS NULL OR l.alt_name = N'';
PRINT 'updated ' + CAST(@@ROWCOUNT AS varchar(10));
SELECT l.lake_name, l.alt_name FROM dbo.Lake l JOIN @n n ON n.lake_id = l.lake_id ORDER BY l.lake_name;
IF '$(COMMIT)' = '1' BEGIN COMMIT; PRINT 'COMMITTED'; END ELSE BEGIN ROLLBACK; PRINT 'ROLLED BACK (dry run)'; END
GO
