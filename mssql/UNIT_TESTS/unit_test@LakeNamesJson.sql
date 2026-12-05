SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for dbo.fn_lake_names_json(@lake_ids): name and type of the water bodies in a JSON array of GUIDs.
  Caller: docapi (map layers from MySQL envmap).

  TEST 1 - two water bodies                      -> both, with upper-case GUID, name and type
  TEST 2 - repeated, unknown and junk entries    -> each known water body once, the rest left out
  TEST 3 - NULL, text that is not JSON, []       -> []
*/
PRINT 'Unit tests for fn_lake_names_json (names of a list of water bodies)';
GO
-- ============================================================================
-- TEST 1: two water bodies
-- ============================================================================
BEGIN TRAN LNJ_Test1
    declare @test_name sysname = N'LNJ_Test1 [fn_lake_names_json] : two water bodies'
DECLARE @tStart datetime2, @ElapsedMs int, @ok int = 0;
DECLARE @json nvarchar(max);
DECLARE @A uniqueidentifier = NEWID(), @B uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@A, 1, N'Utlnj Lac à l''Eau'), (@B, 2, N'Utlnj River');
SET @json = dbo.fn_lake_names_json(CONCAT(N'["', LOWER(CAST(@A AS char(36))), N'","', @B, N'"]'));
IF (SELECT COUNT(*) FROM OPENJSON(@json) WITH (lakeId varchar(36), lakeName nvarchar(64), locType int)) = 2
  AND EXISTS (SELECT 1 FROM OPENJSON(@json) WITH (lakeId varchar(36), lakeName nvarchar(64), locType int) WHERE lakeId = CAST(@A AS varchar(36)) COLLATE Latin1_General_BIN2
              AND lakeName = N'Utlnj Lac à l''Eau' AND locType = 1)
  AND EXISTS (SELECT 1 FROM OPENJSON(@json) WITH (lakeId varchar(36), lakeName nvarchar(64), locType int) WHERE lakeId = CAST(@B AS varchar(36)) AND locType = 2)
    SET @ok = 1;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @ok <> 1
   RAISERROR ('TEST 1 FAIL [%dms]: both water bodies with GUID, name and type', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 1 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: both water bodies with GUID, name and type'

ROLLBACK TRAN LNJ_Test1
GO
-- ============================================================================
-- TEST 2: repeated, unknown and junk entries
-- ============================================================================
BEGIN TRAN LNJ_Test2
    declare @test_name sysname = N'LNJ_Test2 [fn_lake_names_json] : repeated, unknown and junk entries'
DECLARE @tStart datetime2, @ElapsedMs int, @ok int = 0;
DECLARE @json nvarchar(max);
DECLARE @A uniqueidentifier = NEWID(), @B uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@A, 1, N'Utlnj Lac à l''Eau'), (@B, 2, N'Utlnj River');
SET @json = dbo.fn_lake_names_json(CONCAT(N'["', @A, N'","', @A, N'","', NEWID(), N'","x",null,7]'));
IF (SELECT COUNT(*) FROM OPENJSON(@json) WITH (lakeId varchar(36), lakeName nvarchar(64), locType int)) = 1
  AND EXISTS (SELECT 1 FROM OPENJSON(@json) WITH (lakeId varchar(36), lakeName nvarchar(64), locType int) WHERE lakeId = CAST(@A AS varchar(36)))
    SET @ok = 1;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @ok <> 1
   RAISERROR ('TEST 2 FAIL [%dms]: one row for the one known water body', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: one row for the one known water body'

ROLLBACK TRAN LNJ_Test2
GO
-- ============================================================================
-- TEST 3: no list
-- ============================================================================
BEGIN TRAN LNJ_Test3
    declare @test_name sysname = N'LNJ_Test3 [fn_lake_names_json] : no list'
DECLARE @tStart datetime2, @ElapsedMs int, @ok int = 0;
DECLARE @json nvarchar(max);
DECLARE @A uniqueidentifier = NEWID(), @B uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@A, 1, N'Utlnj Lac à l''Eau'), (@B, 2, N'Utlnj River');
SET @json = CONCAT(dbo.fn_lake_names_json(NULL), dbo.fn_lake_names_json(N'not json'), dbo.fn_lake_names_json(N'[]'));
IF @json = N'[][][]'
    SET @ok = 1;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @ok <> 1
   RAISERROR ('TEST 3 FAIL [%dms]: NULL, junk and an empty list give []', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: NULL, junk and an empty list give []'

ROLLBACK TRAN LNJ_Test3
GO
