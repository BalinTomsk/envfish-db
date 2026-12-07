SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for dbo.Lake_Shape (CTRL only) and TR_Lake_Shape_line_m, which keeps Lake.line_m
  TEST 1 - Lake_Shape has no hash / box column and no TR_UPD_Lake_Shape  -> all gone
  TEST 2 - a multi-row INSERT of shapes                                   -> both rows stored
  TEST 3 - INSERT of two lines and an outline                             -> line_m = the longer line
  TEST 4 - DELETE of the longer line, then of the last                    -> the shorter one, then NULL
  TEST 5 - UPDATE moving a line to another water body                     -> both line_m follow
  TEST 6 - sp_add_lake_shape (no caller)                                  -> removed
*/
print 'Unit tests for Lake_Shape / TR_Lake_Shape_line_m'
GO
-- ============================================================================
-- TEST 1: the hash / box columns and their trigger are gone
-- ============================================================================
BEGIN TRAN LS_Test1
    declare @test_name sysname = N'LS_Test1 [Lake_Shape] : no hash, box or trigger'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @left int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

SET @left = CASE WHEN COL_LENGTH('dbo.Lake_Shape', 'Lake_Shape_hash') IS NULL THEN 0 ELSE 1 END
          + CASE WHEN COL_LENGTH('dbo.Lake_Shape', 'Lake_Shape_idx')  IS NULL THEN 0 ELSE 1 END
          + CASE WHEN OBJECT_ID('dbo.TR_UPD_Lake_Shape', 'TR')         IS NULL THEN 0 ELSE 1 END;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @left IS NULL OR @left <> 0
   RAISERROR ('TEST 1 FAIL [%dms]: hash / box column or TR_UPD_Lake_Shape still exists', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 1 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: no hash, box or trigger'

ROLLBACK TRAN LS_Test1
GO
-- ============================================================================
-- TEST 2: several shapes in one INSERT
-- ============================================================================
BEGIN TRAN LS_Test2
    declare @test_name sysname = N'LS_Test2 [Lake_Shape] : multi-row insert'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @n int;
DECLARE @L uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 2, N'Utls River');
INSERT INTO dbo.Lake_Shape (lake_id, Lake_Shape_shape, Lake_Shape_type)
VALUES (@L, geography::STGeomFromText('LINESTRING(-66.5 46.1, -66.4 46.2)', 4326), 1),
       (@L, geography::STGeomFromText('POLYGON((-66.5 46.1, -66.4 46.1, -66.4 46.2, -66.5 46.1))', 4326), 2);
SET @n = (SELECT COUNT(*) FROM dbo.Lake_Shape WHERE lake_id = @L);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @n IS NULL OR @n <> 2
   RAISERROR ('TEST 2 FAIL [%dms]: one INSERT of 2 shapes must store 2 rows', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: one INSERT stores 2 shapes'

ROLLBACK TRAN LS_Test2
GO
-- ============================================================================
-- TEST 3: an INSERT sets line_m to the longest centre line; an outline does not count
-- ============================================================================
BEGIN TRAN LS_Test3
    declare @test_name sysname = N'LS_Test3 [TR_Lake_Shape_line_m] : insert'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @m float, @short float, @long float;
DECLARE @L uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 2, N'Utls Line River');
INSERT INTO dbo.Lake_Shape (lake_id, Lake_Shape_shape, Lake_Shape_type)
VALUES (@L, geography::STGeomFromText('LINESTRING(-66.5 46.1, -66.5 46.11)', 4326), 1),
       (@L, geography::STGeomFromText('LINESTRING(-66.4 46.1, -66.4 46.13)', 4326), 1),
       (@L, geography::STGeomFromText('POLYGON((-67 46, -66 46, -66 47, -67 46))', 4326), 2);
SET @short = geography::STGeomFromText('LINESTRING(-66.5 46.1, -66.5 46.11)', 4326).STLength();
SET @long  = geography::STGeomFromText('LINESTRING(-66.4 46.1, -66.4 46.13)', 4326).STLength();
SET @m = (SELECT line_m FROM dbo.Lake WHERE lake_id = @L);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @m IS NULL OR ABS(@m - @long) > 0.01
   RAISERROR ('TEST 3 FAIL [%dms]: line_m must be the longer centre line', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: line_m is the longer centre line'

ROLLBACK TRAN LS_Test3
GO
-- ============================================================================
-- TEST 4: deleting the longer line leaves the shorter; deleting the last leaves NULL
-- ============================================================================
BEGIN TRAN LS_Test4
    declare @test_name sysname = N'LS_Test4 [TR_Lake_Shape_line_m] : delete'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @m1 float, @m2 float, @short float;
DECLARE @L uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 2, N'Utls Delete River');
INSERT INTO dbo.Lake_Shape (lake_id, Lake_Shape_shape, Lake_Shape_type)
VALUES (@L, geography::STGeomFromText('LINESTRING(-66.5 46.1, -66.5 46.11)', 4326), 1),
       (@L, geography::STGeomFromText('LINESTRING(-66.4 46.1, -66.4 46.13)', 4326), 1);
SET @short = geography::STGeomFromText('LINESTRING(-66.5 46.1, -66.5 46.11)', 4326).STLength();
DELETE FROM dbo.Lake_Shape WHERE lake_id = @L AND Lake_Shape_shape.STLength() > @short + 1;
SET @m1 = (SELECT line_m FROM dbo.Lake WHERE lake_id = @L);
DELETE FROM dbo.Lake_Shape WHERE lake_id = @L;
SET @m2 = (SELECT line_m FROM dbo.Lake WHERE lake_id = @L);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @m1 IS NULL OR ABS(@m1 - @short) > 0.01 OR @m2 IS NOT NULL
   RAISERROR ('TEST 4 FAIL [%dms]: line_m must drop to the shorter line, then to NULL', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 4 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: line_m follows deletes down to NULL'

ROLLBACK TRAN LS_Test4
GO
-- ============================================================================
-- TEST 5: moving a line to another water body updates both
-- ============================================================================
BEGIN TRAN LS_Test5
    declare @test_name sysname = N'LS_Test5 [TR_Lake_Shape_line_m] : update lake_id'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @mFrom float, @mTo float, @len float;
DECLARE @F uniqueidentifier = NEWID(), @T uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@F, 2, N'Utls From River'), (@T, 2, N'Utls To River');
INSERT INTO dbo.Lake_Shape (lake_id, Lake_Shape_shape, Lake_Shape_type)
VALUES (@F, geography::STGeomFromText('LINESTRING(-66.4 46.1, -66.4 46.13)', 4326), 1);
SET @len = geography::STGeomFromText('LINESTRING(-66.4 46.1, -66.4 46.13)', 4326).STLength();
UPDATE dbo.Lake_Shape SET lake_id = @T WHERE lake_id = @F;
SELECT @mFrom = line_m FROM dbo.Lake WHERE lake_id = @F;
SELECT @mTo   = line_m FROM dbo.Lake WHERE lake_id = @T;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @mFrom IS NOT NULL OR @mTo IS NULL OR ABS(@mTo - @len) > 0.01
   RAISERROR ('TEST 5 FAIL [%dms]: the moved line must leave one water body and reach the other', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 5 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: line_m moved with the line'

ROLLBACK TRAN LS_Test5
GO
-- ============================================================================
-- TEST 6: sp_add_lake_shape is gone (no caller; group C)
-- ============================================================================
BEGIN TRAN LS_Test6
    declare @test_name sysname = N'LS_Test6 [sp_add_lake_shape] : removed'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @left int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();
SET @left = CASE WHEN OBJECT_ID('dbo.sp_add_lake_shape', 'P') IS NULL THEN 0 ELSE 1 END;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @left IS NULL OR @left <> 0
   RAISERROR ('TEST 6 FAIL [%dms]: sp_add_lake_shape must not exist', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 6 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: sp_add_lake_shape removed'

ROLLBACK TRAN LS_Test6
GO
