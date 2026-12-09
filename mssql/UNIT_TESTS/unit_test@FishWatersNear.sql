SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for dbo.fn_fish_waters_near_json(@fish_id, @lat, @lon, @radius_km, @limit): the water bodies where one
  species is recorded within a radius of a point, nearest first (docapi GET /api/v1/fish/{guid}/near, envfish-droid
  P3-04). Fixtures sit in the open Pacific (10 N, 150 W), where no real water body is, with any existing species. Inserting a lake creates its source (16)
  and mouth (32) Tributaries rows by trigger; the tests set their points.

  TEST 1 - bad fish or point                          -> NULL
  TEST 2 - radius cuts, nearest first, best probability, total
  TEST 3 - a water body without the species is left out
  TEST 4 - limit caps items, total counts every match
  TEST 5 - linked WaterStation sids listed, [] when none
  TEST 6 - nearer of source and mouth; no point -> left out
  TEST 7 - a long river with far ends counts at its nearest linked station
*/
PRINT 'Unit tests for fn_fish_waters_near_json (water bodies of a species near a point)';
GO
-- ============================================================================
-- TEST 1: bad fish or point
-- ============================================================================
BEGIN TRAN FWN_Test1
    declare @test_name sysname = N'FWN_Test1 [fn_fish_waters_near_json] : bad fish or point'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @json nvarchar(max), @json2 nvarchar(max);
DECLARE @F uniqueidentifier = NEWID();
DECLARE @A uniqueidentifier = NEWID(), @B uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

SET @F = (SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);

SET @json  = dbo.fn_fish_waters_near_json(NULL, 10.0, -150.0, 50, 10);
SET @json2 = CONCAT(dbo.fn_fish_waters_near_json(@F, 91, -150.0, 50, 10), dbo.fn_fish_waters_near_json(@F, 10.0, -181, 50, 10));

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @json IS NOT NULL OR @json2 <> N''
   RAISERROR ('TEST 1 FAIL [%dms]: bad fish or point -> NULL', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 1 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: bad fish or point -> NULL'

ROLLBACK TRAN FWN_Test1
GO
-- ============================================================================
-- TEST 2: radius and order
-- ============================================================================
BEGIN TRAN FWN_Test2
    declare @test_name sysname = N'FWN_Test2 [fn_fish_waters_near_json] : radius and order'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @json nvarchar(max), @json2 nvarchar(max);
DECLARE @F uniqueidentifier = NEWID();
DECLARE @A uniqueidentifier = NEWID(), @B uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

SET @F = (SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);

INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@A, 1, N'Utfwn Near'), (@B, 2, N'Utfwn Middle'), (@C, 1, N'Utfwn Far');
UPDATE dbo.Tributaries SET lat = 10.027, lon = -150.0 WHERE Main_Lake_id = @A;
UPDATE dbo.Tributaries SET lat = 10.36, lon = -150.0 WHERE Main_Lake_id = @B;
UPDATE dbo.Tributaries SET lat = 12.7, lon = -150.0 WHERE Main_Lake_id = @C;
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability, lake_fish_id) VALUES (@A, @F, SYSUTCDATETIME(), 0, NEWID());
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability, lake_fish_id) VALUES (@A, @F, SYSUTCDATETIME(), 100, NEWID());
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability, lake_fish_id) VALUES (@B, @F, SYSUTCDATETIME(), 60, NEWID());
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability, lake_fish_id) VALUES (@C, @F, SYSUTCDATETIME(), 100, NEWID());
SET @json  = dbo.fn_fish_waters_near_json(@F, 10.0, -150.0, 100, 10);
SET @json2 = dbo.fn_fish_waters_near_json(@F, 10.0, -150.0, 10, 10);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF ISNULL(JSON_VALUE(@json, '$.total'), '') <> '2'
  OR TRY_CONVERT(uniqueidentifier, JSON_VALUE(@json, '$.items[0].lakeId')) <> @A
  OR TRY_CONVERT(uniqueidentifier, JSON_VALUE(@json, '$.items[1].lakeId')) <> @B
  OR JSON_VALUE(@json, '$.items[0].probability') <> '100'
  OR JSON_VALUE(@json, '$.items[1].probability') <> '60'
  OR TRY_CONVERT(float, JSON_VALUE(@json, '$.items[0].distanceKm')) NOT BETWEEN 2.9 AND 3.1
  OR TRY_CONVERT(float, JSON_VALUE(@json, '$.items[1].distanceKm')) NOT BETWEEN 39 AND 41
  OR ISNULL(JSON_VALUE(@json2, '$.total'), '') <> '1'
   RAISERROR ('TEST 2 FAIL [%dms]: radius cuts, nearest first, best probability', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: radius cuts, nearest first, best probability'

ROLLBACK TRAN FWN_Test2
GO
-- ============================================================================
-- TEST 3: species filter
-- ============================================================================
BEGIN TRAN FWN_Test3
    declare @test_name sysname = N'FWN_Test3 [fn_fish_waters_near_json] : species filter'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @json nvarchar(max), @json2 nvarchar(max);
DECLARE @F uniqueidentifier = NEWID();
DECLARE @A uniqueidentifier = NEWID(), @B uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

SET @F = (SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);

INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@A, 1, N'Utfwn With'), (@B, 1, N'Utfwn Without');
UPDATE dbo.Tributaries SET lat = 10.02, lon = -150.0 WHERE Main_Lake_id = @A;
UPDATE dbo.Tributaries SET lat = 10.01, lon = -150.0 WHERE Main_Lake_id = @B;
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability, lake_fish_id) VALUES (@A, @F, SYSUTCDATETIME(), 100, NEWID());
SET @json = dbo.fn_fish_waters_near_json(@F, 10.0, -150.0, 50, 10);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF ISNULL(JSON_VALUE(@json, '$.total'), '') <> '1'
  OR TRY_CONVERT(uniqueidentifier, JSON_VALUE(@json, '$.items[0].lakeId')) <> @A
   RAISERROR ('TEST 3 FAIL [%dms]: a water body without the species is left out', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: a water body without the species is left out'

ROLLBACK TRAN FWN_Test3
GO
-- ============================================================================
-- TEST 4: limit
-- ============================================================================
BEGIN TRAN FWN_Test4
    declare @test_name sysname = N'FWN_Test4 [fn_fish_waters_near_json] : limit'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @json nvarchar(max), @json2 nvarchar(max);
DECLARE @F uniqueidentifier = NEWID();
DECLARE @A uniqueidentifier = NEWID(), @B uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

SET @F = (SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);

INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@A, 1, N'Utfwn L1'), (@B, 1, N'Utfwn L2'), (@C, 1, N'Utfwn L3');
UPDATE dbo.Tributaries SET lat = 10.01, lon = -150.0 WHERE Main_Lake_id = @A;
UPDATE dbo.Tributaries SET lat = 10.02, lon = -150.0 WHERE Main_Lake_id = @B;
UPDATE dbo.Tributaries SET lat = 10.03, lon = -150.0 WHERE Main_Lake_id = @C;
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability, lake_fish_id) VALUES (@A, @F, SYSUTCDATETIME(), 100, NEWID());
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability, lake_fish_id) VALUES (@B, @F, SYSUTCDATETIME(), 100, NEWID());
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability, lake_fish_id) VALUES (@C, @F, SYSUTCDATETIME(), 100, NEWID());
SET @json = dbo.fn_fish_waters_near_json(@F, 10.0, -150.0, 50, 2);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF ISNULL(JSON_VALUE(@json, '$.total'), '') <> '3' OR JSON_VALUE(@json, '$.limit') <> '2'
  OR (SELECT COUNT(*) FROM OPENJSON(@json, '$.items')) <> 2
  OR TRY_CONVERT(uniqueidentifier, JSON_VALUE(@json, '$.items[1].lakeId')) <> @B
   RAISERROR ('TEST 4 FAIL [%dms]: limit caps items, total counts all', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 4 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: limit caps items, total counts all'

ROLLBACK TRAN FWN_Test4
GO
-- ============================================================================
-- TEST 5: station sids
-- ============================================================================
BEGIN TRAN FWN_Test5
    declare @test_name sysname = N'FWN_Test5 [fn_fish_waters_near_json] : station sids'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @json nvarchar(max), @json2 nvarchar(max);
DECLARE @F uniqueidentifier = NEWID();
DECLARE @A uniqueidentifier = NEWID(), @B uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

SET @F = (SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);

INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@A, 2, N'Utfwn Gauged'), (@B, 1, N'Utfwn Plain');
UPDATE dbo.Tributaries SET lat = 10.01, lon = -150.0 WHERE Main_Lake_id = @A;
UPDATE dbo.Tributaries SET lat = 10.02, lon = -150.0 WHERE Main_Lake_id = @B;
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability, lake_fish_id) VALUES (@A, @F, SYSUTCDATETIME(), 100, NEWID());
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability, lake_fish_id) VALUES (@B, @F, SYSUTCDATETIME(), 100, NEWID());
-- local nodes made sid an IDENTITY; the schema script does not: let it assign one, or give one
IF COLUMNPROPERTY(OBJECT_ID('dbo.WaterStation'), 'sid', 'IsIdentity') = 1
    EXEC sp_executesql N'INSERT INTO dbo.WaterStation (id, MLI, lat, lon, country, county, locDesc, locName, lakeId, lakeName)
        VALUES (NEWID(), ''UTFWN5A'', 10.01, -150.0, ''CA'', N'''', N''ut'', N''Utfwn A'', @L, N''Utfwn Gauged''), (NEWID(), ''UTFWN5B'', 10.01, -150.0, ''CA'', N'''', N''ut'', N''Utfwn B'', @L, N''Utfwn Gauged'')', N'@L uniqueidentifier', @A;
ELSE
    EXEC sp_executesql N'INSERT INTO dbo.WaterStation (id, MLI, lat, lon, country, county, locDesc, locName, sid, lakeId, lakeName)
        VALUES (NEWID(), ''UTFWN5A'', 10.01, -150.0, ''CA'', N'''', N''ut'', N''Utfwn A'', 999051, @L, N''Utfwn Gauged''), (NEWID(), ''UTFWN5B'', 10.01, -150.0, ''CA'', N'''', N''ut'', N''Utfwn B'', 999052, @L, N''Utfwn Gauged'')', N'@L uniqueidentifier', @A;
SET @json2 = (SELECT N'[' + STRING_AGG(CONVERT(nvarchar(12), sid), N',') WITHIN GROUP (ORDER BY sid) + N']' FROM dbo.WaterStation WHERE MLI IN ('UTFWN5A', 'UTFWN5B'));
SET @json = dbo.fn_fish_waters_near_json(@F, 10.0, -150.0, 50, 10);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF JSON_QUERY(@json, '$.items[0].sids') IS NULL
  OR REPLACE(JSON_QUERY(@json, '$.items[0].sids'), ' ', '') <> @json2
  OR REPLACE(JSON_QUERY(@json, '$.items[1].sids'), ' ', '') <> N'[]'
   RAISERROR ('TEST 5 FAIL [%dms]: linked station sids listed, [] when none', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 5 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: linked station sids listed, [] when none'

ROLLBACK TRAN FWN_Test5
GO
-- ============================================================================
-- TEST 6: nearer end
-- ============================================================================
BEGIN TRAN FWN_Test6
    declare @test_name sysname = N'FWN_Test6 [fn_fish_waters_near_json] : nearer end'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @json nvarchar(max), @json2 nvarchar(max);
DECLARE @F uniqueidentifier = NEWID();
DECLARE @A uniqueidentifier = NEWID(), @B uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

SET @F = (SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);

INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@A, 2, N'Utfwn Long River'), (@B, 1, N'Utfwn No Point');
UPDATE dbo.Tributaries SET lat = 10.72, lon = -150.0 WHERE Main_Lake_id = @A AND side = 16;
UPDATE dbo.Tributaries SET lat = 10.018, lon = -150.0 WHERE Main_Lake_id = @A AND side = 32;
UPDATE dbo.Tributaries SET lat = NULL, lon = NULL WHERE Main_Lake_id = @B;
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability, lake_fish_id) VALUES (@A, @F, SYSUTCDATETIME(), 100, NEWID());
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability, lake_fish_id) VALUES (@B, @F, SYSUTCDATETIME(), 100, NEWID());
SET @json = dbo.fn_fish_waters_near_json(@F, 10.0, -150.0, 50, 10);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF ISNULL(JSON_VALUE(@json, '$.total'), '') <> '1'
  OR TRY_CONVERT(float, JSON_VALUE(@json, '$.items[0].distanceKm')) NOT BETWEEN 1.9 AND 2.1
   RAISERROR ('TEST 6 FAIL [%dms]: nearer of source and mouth; no point left out', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 6 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: nearer of source and mouth; no point left out'

ROLLBACK TRAN FWN_Test6
GO
-- ============================================================================
-- TEST 7: a long river with far ends counts at its nearest linked station
-- ============================================================================
BEGIN TRAN FWN_Test7
    declare @test_name sysname = N'FWN_Test7 [fn_fish_waters_near_json] : station point'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @json nvarchar(max);
DECLARE @F uniqueidentifier = NEWID();
DECLARE @A uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

SET @F = (SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);
INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@A, 2, N'Utfwn Through River');
UPDATE dbo.Tributaries SET lat = 10.9, lon = -150.0 WHERE Main_Lake_id = @A AND side = 16;   -- source ~100 km north
UPDATE dbo.Tributaries SET lat = 9.2,  lon = -150.0 WHERE Main_Lake_id = @A AND side = 32;   -- mouth ~89 km south
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability, lake_fish_id) VALUES (@A, @F, SYSUTCDATETIME(), 100, NEWID());
IF COLUMNPROPERTY(OBJECT_ID('dbo.WaterStation'), 'sid', 'IsIdentity') = 1
    EXEC sp_executesql N'INSERT INTO dbo.WaterStation (id, MLI, lat, lon, country, county, locDesc, locName, lakeId, lakeName)
        VALUES (NEWID(), ''UTFWN7A'', 10.027, -150.0, ''CA'', N'''', N''ut'', N''Utfwn 7'', @L, N''Utfwn Through River'')', N'@L uniqueidentifier', @A;
ELSE
    EXEC sp_executesql N'INSERT INTO dbo.WaterStation (id, MLI, lat, lon, country, county, locDesc, locName, sid, lakeId, lakeName)
        VALUES (NEWID(), ''UTFWN7A'', 10.027, -150.0, ''CA'', N'''', N''ut'', N''Utfwn 7'', 999071, @L, N''Utfwn Through River'')', N'@L uniqueidentifier', @A;
SET @json = dbo.fn_fish_waters_near_json(@F, 10.0, -150.0, 50, 10);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF ISNULL(JSON_VALUE(@json, '$.total'), '') <> '1'
  OR TRY_CONVERT(float, JSON_VALUE(@json, '$.items[0].distanceKm')) NOT BETWEEN 2.9 AND 3.1
   RAISERROR ('TEST 7 FAIL [%dms]: a river with far ends counts at its linked station', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 7 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: a river with far ends counts at its linked station'

ROLLBACK TRAN FWN_Test7
GO
