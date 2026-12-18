SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for dbo.sp_spot_set_lake(@source, @json, @updated OUT): sets dbo.Spot.lake_Id of spots of one dataset from a JSON array
  [{"id": <spot_source_id>, "lake_id": <guid>}]. Used for links worked out outside the database, e.g. by matching the LIO fishing
  access points to the NHN water-body polygons of the Ontario work database (ontario_spots/Link-LioSpotsByShape.ps1).
  Readers of the result: Resources/wfRiverViewer.aspx.cs (via dbo.fn_lake_view_info 'fishspot').

  TEST 1 - existing spot, existing lake             -> lake_Id set, one update
  TEST 2 - lake that is not in dbo.Lake             -> skipped, spot unchanged
  TEST 3 - unknown id; same id of another source    -> skipped, other source untouched
  TEST 4 - same JSON again; then another lake       -> no update; then one update (links can be corrected)
  TEST 5 - blank id, bad guid, missing lake_id      -> skipped without error
*/
PRINT 'Unit tests for sp_spot_set_lake (links from outside the database)';
GO
-- ============================================================================
-- TEST 1: set the lake
-- ============================================================================
BEGIN TRAN SS_Test1
    declare @test_name sysname = N'SS_Test1 [sp_spot_set_lake] : set'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @got uniqueidentifier, @upd int;
DECLARE @L uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'Utsets Lake');
EXEC dbo.sp_spot_upsert @source = 'UTSS', @json = N'[{"id":"910000001","name":"Utsets site","lat":45.5,"lon":-79.5}]';
DECLARE @json nvarchar(max) = N'[{"id":"910000001","lake_id":"' + CAST(@L AS nvarchar(40)) + N'"}]';
EXEC dbo.sp_spot_set_lake @source = 'UTSS', @json = @json, @updated = @upd OUTPUT;
SET @got = (SELECT lake_Id FROM dbo.Spot WHERE spot_source = 'UTSS' AND spot_source_id = '910000001');
IF @got <> @L OR @upd <> 1 SET @got = NULL;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE() AS ErrorState
         , @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @got IS NULL
   RAISERROR ('TEST 1 FAIL [%dms]: the spot must get the lake from the JSON', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 1 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: spot got its lake'

ROLLBACK TRAN SS_Test1
GO
-- ============================================================================
-- TEST 2: lake not in dbo.Lake
-- ============================================================================
BEGIN TRAN SS_Test2
    declare @test_name sysname = N'SS_Test2 [sp_spot_set_lake] : missing lake'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @got uniqueidentifier, @upd int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

EXEC dbo.sp_spot_upsert @source = 'UTSS', @json = N'[{"id":"910000002","name":"Utsets site","lat":45.5,"lon":-79.5}]';
DECLARE @json nvarchar(max) = N'[{"id":"910000002","lake_id":"' + CAST(NEWID() AS nvarchar(40)) + N'"}]';
EXEC dbo.sp_spot_set_lake @source = 'UTSS', @json = @json, @updated = @upd OUTPUT;
SET @got = (SELECT lake_Id FROM dbo.Spot WHERE spot_source = 'UTSS' AND spot_source_id = '910000002');
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE() AS ErrorState
         , @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @got IS NULL OR @got <> '00000000-0000-0000-0000-000000000000' OR ISNULL(@upd, -1) <> 0
   RAISERROR ('TEST 2 FAIL [%dms]: a lake that does not exist must be skipped', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: unknown lake skipped'

ROLLBACK TRAN SS_Test2
GO
-- ============================================================================
-- TEST 3: unknown id / other source
-- ============================================================================
BEGIN TRAN SS_Test3
    declare @test_name sysname = N'SS_Test3 [sp_spot_set_lake] : source scope'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @ok bit = 0, @upd int;
DECLARE @L uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'Utsets Lake');
EXEC dbo.sp_spot_upsert @source = 'UTSS', @json = N'[{"id":"910000003","name":"mine","lat":45.5,"lon":-79.5}]';
EXEC dbo.sp_spot_upsert @source = 'UTST', @json = N'[{"id":"910000003","name":"theirs","lat":45.6,"lon":-79.6}]';
DECLARE @json nvarchar(max) = N'[{"id":"910000003","lake_id":"' + CAST(@L AS nvarchar(40)) + N'"},{"id":"no-such-id","lake_id":"' + CAST(@L AS nvarchar(40)) + N'"}]';
EXEC dbo.sp_spot_set_lake @source = 'UTSS', @json = @json, @updated = @upd OUTPUT;
SET @ok = CASE WHEN @upd = 1
               AND (SELECT lake_Id FROM dbo.Spot WHERE spot_source = 'UTSS' AND spot_source_id = '910000003') = @L
               AND (SELECT lake_Id FROM dbo.Spot WHERE spot_source = 'UTST' AND spot_source_id = '910000003') = '00000000-0000-0000-0000-000000000000'
               THEN 1 ELSE 0 END;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE() AS ErrorState
         , @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @ok <> 1
   RAISERROR ('TEST 3 FAIL [%dms]: only spots of the given source and known ids may change', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: unknown id skipped, other source untouched'

ROLLBACK TRAN SS_Test3
GO
-- ============================================================================
-- TEST 4: rerun, then a corrected lake
-- ============================================================================
BEGIN TRAN SS_Test4
    declare @test_name sysname = N'SS_Test4 [sp_spot_set_lake] : rerun and correction'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @ok bit = 0, @u1 int, @u2 int, @u3 int;
DECLARE @A uniqueidentifier = NEWID(), @B uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@A, 1, N'Utsets Lake'), (@B, 1, N'Utsets Pond');
EXEC dbo.sp_spot_upsert @source = 'UTSS', @json = N'[{"id":"910000004","name":"site","lat":45.5,"lon":-79.5}]';
DECLARE @ja nvarchar(max) = N'[{"id":"910000004","lake_id":"' + CAST(@A AS nvarchar(40)) + N'"}]';
DECLARE @jb nvarchar(max) = N'[{"id":"910000004","lake_id":"' + CAST(@B AS nvarchar(40)) + N'"}]';
EXEC dbo.sp_spot_set_lake @source = 'UTSS', @json = @ja, @updated = @u1 OUTPUT;
EXEC dbo.sp_spot_set_lake @source = 'UTSS', @json = @ja, @updated = @u2 OUTPUT;
EXEC dbo.sp_spot_set_lake @source = 'UTSS', @json = @jb, @updated = @u3 OUTPUT;
SET @ok = CASE WHEN @u1 = 1 AND @u2 = 0 AND @u3 = 1
               AND (SELECT lake_Id FROM dbo.Spot WHERE spot_source = 'UTSS' AND spot_source_id = '910000004') = @B THEN 1 ELSE 0 END;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE() AS ErrorState
         , @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @ok <> 1
   RAISERROR ('TEST 4 FAIL [%dms]: a rerun changes nothing, a different lake updates the spot', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 4 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: rerun idempotent, correction applied'

ROLLBACK TRAN SS_Test4
GO
-- ============================================================================
-- TEST 5: malformed items
-- ============================================================================
BEGIN TRAN SS_Test5
    declare @test_name sysname = N'SS_Test5 [sp_spot_set_lake] : malformed items'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @ok bit = 0, @upd int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

EXEC dbo.sp_spot_upsert @source = 'UTSS', @json = N'[{"id":"910000005","name":"site","lat":45.5,"lon":-79.5}]';
EXEC dbo.sp_spot_set_lake @source = 'UTSS'
   , @json = N'[{"id":"","lake_id":"00000000-0000-0000-0000-000000000001"},{"id":"910000005","lake_id":"not-a-guid"},{"id":"910000005"}]'
   , @updated = @upd OUTPUT;
SET @ok = CASE WHEN @upd = 0 AND (SELECT lake_Id FROM dbo.Spot WHERE spot_source = 'UTSS' AND spot_source_id = '910000005') = '00000000-0000-0000-0000-000000000000' THEN 1 ELSE 0 END;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE() AS ErrorState
         , @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @ok <> 1
   RAISERROR ('TEST 5 FAIL [%dms]: malformed items must be skipped without error', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 5 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: malformed items skipped'

ROLLBACK TRAN SS_Test5
GO
