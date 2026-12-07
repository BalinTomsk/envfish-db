SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests: dbo.sp_MergeLakes @fromLake, @toLake -- merges a duplicate water body (@fromLake, deleted) into the
  survivor (@toLake). Called by hand (envfish-db/tools/lakeeditor.sql) and by one-off merge scripts.
  Rule: the survivor's own values win; the merged row only fills what the survivor lacks, and everything that
  points at the merged row (fish, shapes, states, links, regulations, records, memos) follows the survivor.

  TEST  1 - the survivor keeps its own lake fields, the merged row fills only the empty ones
  TEST  2 - the merged row's state_id, geom and alt_name fill gaps; its GUID becomes secondary_id
  TEST  3 - a shape type the survivor lacks is moved, not deleted
  TEST  4 - a shape type both rows have is united into the survivor's shape
  TEST  5 - Lake_State months move; a shared month keeps the survivor's values and fills NULLs
  TEST  6 - lake_fish: new species move, a shared one keeps the survivor's row; IsFish; bytefish
  TEST  7 - own points: the survivor keeps its lat/lon; an empty city is filled from the same side
  TEST  8 - the merged row's linked mouth replaces the survivor's unlinked one (lake -> river)
  TEST  9 - other rows' links follow the survivor; a link to the merged row is not left as a self link
  TEST 10 - regulations, fish_record, catch_memo, fish_Rule, zone_regulations follow
  TEST 11 - a missing survivor raises an error and leaves the merged row untouched
  TEST 12 - the same id twice raises an error and deletes nothing
  TEST 13 - line_m: the survivor keeps the larger (no shapes, as on production)
  TEST 14 - without Lake_Shape / lake_dam / lake_waterfall (production) the merge still runs
*/
PRINT 'Unit tests for sp_MergeLakes (lake merge keeps the survivor and moves related rows)';
GO
-- ============================================================================ TEST 1
BEGIN TRAN LMG_Test1
    declare @test_name sysname = N'LMG_Test1 [sp_MergeLakes] : survivor fields win'
DECLARE @tStart datetime2, @ElapsedMs int; DECLARE @len float, @dep float, @lnk nvarchar(200), @dsc nvarchar(200), @gone int;
BEGIN TRY  SET NOCOUNT ON; SET @tStart = SYSUTCDATETIME();
DECLARE @To uniqueidentifier = NEWID(), @From uniqueidentifier = NEWID();
INSERT INTO dbo.lake (lake_id, locType, lake_name, length, depth, link, descript)
     VALUES (@To, 1, N'ut-lmg1 Kept Lake', 10, NULL, N'https://kept.example', N''),
            (@From, 1, N'ut-lmg1 Dup Lake', 20, 5, N'https://dup.example', N'dup text');
EXEC dbo.sp_MergeLakes @From, @To;
SELECT @len = length, @dep = depth, @lnk = link, @dsc = descript FROM dbo.lake WHERE lake_id = @To;
SET @gone = (SELECT COUNT(*) FROM dbo.lake WHERE lake_id = @From);
END TRY
BEGIN CATCH SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage; END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF ISNULL(@len, 0) <> 10 OR ISNULL(@dep, 0) <> 5 OR ISNULL(@lnk, '') <> N'https://kept.example'
   OR ISNULL(@dsc, '') <> N'dup text' OR ISNULL(@gone, 1) <> 0
   RAISERROR ('TEST 1 FAIL [%dms]: survivor values must win, merged row only fills gaps', 16, -1, @ElapsedMs)
ELSE print 'TEST 1 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: survivor values kept, gaps filled'
ROLLBACK TRAN LMG_Test1
GO
-- ============================================================================ TEST 2
BEGIN TRAN LMG_Test2
    declare @test_name sysname = N'LMG_Test2 [sp_MergeLakes] : ids and geometry'
DECLARE @tStart datetime2, @ElapsedMs int; DECLARE @sid varchar(32), @sec uniqueidentifier, @geo int, @alt nvarchar(100);
DECLARE @To uniqueidentifier = NEWID(), @From uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON; SET @tStart = SYSUTCDATETIME();
INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@To, 1, N'ut-lmg2 Kept Lake');
INSERT INTO dbo.lake (lake_id, locType, lake_name, state_id, alt_name, geom)
     VALUES (@From, 1, N'ut-lmg2 Dup Lake', 'UTLMG2', N'Dup Alt', geography::Point(47.2, -94.6, 4326));
EXEC dbo.sp_MergeLakes @From, @To;
SELECT @sid = state_id, @sec = secondary_id, @geo = CASE WHEN geom IS NULL THEN 0 ELSE 1 END, @alt = alt_name
  FROM dbo.lake WHERE lake_id = @To;
END TRY
BEGIN CATCH SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage; END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF ISNULL(@sid, '') <> 'UTLMG2' OR @sec IS NULL OR @sec <> @From OR ISNULL(@geo, 0) <> 1 OR ISNULL(@alt, '') <> N'Dup Alt'
   RAISERROR ('TEST 2 FAIL [%dms]: state_id, geom, alt_name and secondary_id must be filled', 16, -1, @ElapsedMs)
ELSE print 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: state_id, geom, alt_name, secondary_id filled'
ROLLBACK TRAN LMG_Test2
GO
-- ============================================================================ TEST 3
BEGIN TRAN LMG_Test3
    declare @test_name sysname = N'LMG_Test3 [sp_MergeLakes] : shape moved'
DECLARE @tStart datetime2, @ElapsedMs int; DECLARE @n int, @sh int;
BEGIN TRY  SET NOCOUNT ON; SET @tStart = SYSUTCDATETIME();
DECLARE @To uniqueidentifier = NEWID(), @From uniqueidentifier = NEWID();
INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@To, 1, N'ut-lmg3 Kept Lake'), (@From, 1, N'ut-lmg3 Dup Lake');
INSERT INTO dbo.Lake_Shape (lake_id, Lake_Shape_shape, Lake_Shape_type)
     VALUES (@From, geography::STGeomFromText('POLYGON((-94.6 47.2, -94.5 47.2, -94.5 47.3, -94.6 47.3, -94.6 47.2))', 4326), 2);
SET @sh = SCOPE_IDENTITY();
EXEC dbo.sp_MergeLakes @From, @To;
SET @n = (SELECT COUNT(*) FROM dbo.Lake_Shape WHERE lake_id = @To AND Lake_Shape_id = @sh AND Lake_Shape_type = 2);
END TRY
BEGIN CATCH SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage; END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF ISNULL(@n, 0) <> 1
   RAISERROR ('TEST 3 FAIL [%dms]: the merged row''s outline must move to the survivor', 16, -1, @ElapsedMs)
ELSE print 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: merged row''s outline moved to the survivor'
ROLLBACK TRAN LMG_Test3
GO
-- ============================================================================ TEST 4
BEGIN TRAN LMG_Test4
    declare @test_name sysname = N'LMG_Test4 [sp_MergeLakes] : shapes united'
DECLARE @tStart datetime2, @ElapsedMs int; DECLARE @n int, @len0 float, @len1 float;
BEGIN TRY  SET NOCOUNT ON; SET @tStart = SYSUTCDATETIME();
DECLARE @To uniqueidentifier = NEWID(), @From uniqueidentifier = NEWID();
INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@To, 2, N'ut-lmg4 Kept River'), (@From, 2, N'ut-lmg4 Dup River');
INSERT INTO dbo.Lake_Shape (lake_id, Lake_Shape_shape, Lake_Shape_type)
     VALUES (@To,   geography::STGeomFromText('LINESTRING(-66.0 46.0, -66.1 46.1)', 4326), 1),
            (@From, geography::STGeomFromText('LINESTRING(-66.1 46.1, -66.2 46.2)', 4326), 1);
SET @len0 = (SELECT Lake_Shape_shape.STLength() FROM dbo.Lake_Shape WHERE lake_id = @To);
EXEC dbo.sp_MergeLakes @From, @To;
SELECT @n = COUNT(*), @len1 = MAX(Lake_Shape_shape.STLength()) FROM dbo.Lake_Shape WHERE lake_id = @To;
END TRY
BEGIN CATCH SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage; END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF ISNULL(@n, 0) <> 1 OR ISNULL(@len1, 0) < 1.9 * @len0
   RAISERROR ('TEST 4 FAIL [%dms]: one centre line covering both rows expected', 16, -1, @ElapsedMs)
ELSE print 'TEST 4 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: centre lines united into one'
ROLLBACK TRAN LMG_Test4
GO
-- ============================================================================ TEST 5
BEGIN TRAN LMG_Test5
    declare @test_name sysname = N'LMG_Test5 [sp_MergeLakes] : Lake_State'
DECLARE @tStart datetime2, @ElapsedMs int; DECLARE @n int, @ph float, @tds float;
BEGIN TRY  SET NOCOUNT ON; SET @tStart = SYSUTCDATETIME();
DECLARE @To uniqueidentifier = NEWID(), @From uniqueidentifier = NEWID();
INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@To, 1, N'ut-lmg5 Kept Lake'), (@From, 1, N'ut-lmg5 Dup Lake');
INSERT INTO dbo.Lake_State (Lake_id, month, PH, TDS, stamp) VALUES (@To, 6, 7.0, NULL, SYSUTCDATETIME());
INSERT INTO dbo.Lake_State (Lake_id, month, PH, TDS, stamp) VALUES (@From, 6, 8.0, 120, SYSUTCDATETIME()), (@From, 7, 7.5, 100, SYSUTCDATETIME());
EXEC dbo.sp_MergeLakes @From, @To;
SET @n = (SELECT COUNT(*) FROM dbo.Lake_State WHERE Lake_id = @To);
SELECT @ph = PH, @tds = TDS FROM dbo.Lake_State WHERE Lake_id = @To AND month = 6;
END TRY
BEGIN CATCH SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage; END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF ISNULL(@n, 0) <> 2 OR ISNULL(@ph, 0) <> 7.0 OR ISNULL(@tds, 0) <> 120
   RAISERROR ('TEST 5 FAIL [%dms]: months 6 + 7 on the survivor, month 6 pH 7 and TDS 120', 16, -1, @ElapsedMs)
ELSE print 'TEST 5 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: water states moved, shared month filled'
ROLLBACK TRAN LMG_Test5
GO
-- ============================================================================ TEST 6
BEGIN TRAN LMG_Test6
    declare @test_name sysname = N'LMG_Test6 [sp_MergeLakes] : lake_fish'
DECLARE @tStart datetime2, @ElapsedMs int; DECLARE @n int, @note nvarchar(100), @isFish int, @bf int;
BEGIN TRY  SET NOCOUNT ON; SET @tStart = SYSUTCDATETIME();
DECLARE @To uniqueidentifier = NEWID(), @From uniqueidentifier = NEWID(), @F1 uniqueidentifier, @F2 uniqueidentifier, @LF uniqueidentifier = NEWID();
SELECT @F1 = MIN(fish_id) FROM dbo.fish;
SELECT @F2 = MIN(fish_id) FROM dbo.fish WHERE fish_id > @F1;
INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@To, 1, N'ut-lmg6 Kept Lake'), (@From, 1, N'ut-lmg6 Dup Lake');
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability, note) VALUES (@To, @F1, SYSUTCDATETIME(), 0, N'kept note');
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability, note) VALUES (@From, @F1, SYSUTCDATETIME(), 0, N'dup note');
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability, note, lake_fish_id) VALUES (@From, @F2, SYSUTCDATETIME(), 8, N'dup only', @LF);
INSERT INTO dbo.lake_bytefish (lake_fish_id, month, bytefish1_id, bytefish2_id, bytefish3_id) VALUES (@LF, 5, @F1, @F1, @F1);
UPDATE dbo.lake SET IsFish = 0 WHERE lake_id = @To;   -- the flag follows the rows, whatever it held before
EXEC dbo.sp_MergeLakes @From, @To;
SET @n = (SELECT COUNT(*) FROM dbo.lake_fish WHERE lake_Id = @To);
SET @note = (SELECT note FROM dbo.lake_fish WHERE lake_Id = @To AND fish_Id = @F1);
SET @isFish = (SELECT CAST(IsFish AS int) FROM dbo.lake WHERE lake_id = @To);
SET @bf = (SELECT COUNT(*) FROM dbo.lake_bytefish b JOIN dbo.lake_fish f ON f.lake_fish_id = b.lake_fish_id
            WHERE f.lake_Id = @To AND f.fish_Id = @F2 AND b.month = 5);
END TRY
BEGIN CATCH SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage; END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF ISNULL(@n, 0) <> 2 OR ISNULL(@note, '') <> N'kept note' OR ISNULL(@isFish, 0) <> 1 OR ISNULL(@bf, 0) <> 1
   RAISERROR ('TEST 6 FAIL [%dms]: 2 species, survivor row kept, IsFish 1, bytefish moved', 16, -1, @ElapsedMs)
ELSE print 'TEST 6 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: species moved, survivor row kept, IsFish set'
ROLLBACK TRAN LMG_Test6
GO
-- ============================================================================ TEST 7
BEGIN TRAN LMG_Test7
    declare @test_name sysname = N'LMG_Test7 [sp_MergeLakes] : own points'
DECLARE @tStart datetime2, @ElapsedMs int; DECLARE @sLat float, @mLat float, @sCity nvarchar(50), @mCity nvarchar(50), @n int;
BEGIN TRY  SET NOCOUNT ON; SET @tStart = SYSUTCDATETIME();
DECLARE @To uniqueidentifier = NEWID(), @From uniqueidentifier = NEWID();
INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@To, 2, N'ut-lmg7 Kept River'), (@From, 2, N'ut-lmg7 Dup River');
UPDATE dbo.Tributaries SET lat = 46.0, lon = -66.0, city = NULL     WHERE Main_Lake_id = @To AND side = 16;
UPDATE dbo.Tributaries SET lat = 46.5, lon = -66.5, city = N'Kept'  WHERE Main_Lake_id = @To AND side = 32;
UPDATE dbo.Tributaries SET lat = 45.0, lon = -65.0, city = N'Src'   WHERE Main_Lake_id = @From AND side = 16;
UPDATE dbo.Tributaries SET lat = 45.5, lon = -65.5, city = N'Mouth' WHERE Main_Lake_id = @From AND side = 32;
EXEC dbo.sp_MergeLakes @From, @To;
SELECT @sLat = lat, @sCity = city FROM dbo.Tributaries WHERE Main_Lake_id = @To AND side = 16;
SELECT @mLat = lat, @mCity = city FROM dbo.Tributaries WHERE Main_Lake_id = @To AND side = 32;
SET @n = (SELECT COUNT(*) FROM dbo.Tributaries WHERE Main_Lake_id = @From OR Lake_id = @From);
END TRY
BEGIN CATCH SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage; END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF ISNULL(@sLat, 0) <> 46.0 OR ISNULL(@mLat, 0) <> 46.5 OR ISNULL(@sCity, '') <> N'Src' OR ISNULL(@mCity, '') <> N'Kept'
   OR ISNULL(@n, 1) <> 0
   RAISERROR ('TEST 7 FAIL [%dms]: survivor points kept, source city filled from the source', 16, -1, @ElapsedMs)
ELSE print 'TEST 7 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: own points kept, gaps filled side by side'
ROLLBACK TRAN LMG_Test7
GO
-- ============================================================================ TEST 8
BEGIN TRAN LMG_Test8
    declare @test_name sysname = N'LMG_Test8 [sp_MergeLakes] : outflow link'
DECLARE @tStart datetime2, @ElapsedMs int; DECLARE @mouth uniqueidentifier, @link uniqueidentifier, @lat float, @rSrc uniqueidentifier, @rLink uniqueidentifier;
BEGIN TRY  SET NOCOUNT ON; SET @tStart = SYSUTCDATETIME();
DECLARE @To uniqueidentifier = NEWID(), @From uniqueidentifier = NEWID(), @R uniqueidentifier = NEWID();
INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@To, 1, N'ut-lmg8 Kept Lake'), (@From, 1, N'ut-lmg8 Dup Lake'), (@R, 2, N'ut-lmg8 Outflow River');
UPDATE dbo.Tributaries SET lat = 47.0, lon = -94.5 WHERE Main_Lake_id = @To AND side = 32;           -- unlinked mouth
UPDATE dbo.Tributaries SET lat = 47.2, lon = -94.2, Lake_id = @R WHERE Main_Lake_id = @From AND side = 32; -- lake -> river
UPDATE dbo.Tributaries SET lat = 47.2, lon = -94.2, Lake_id = @From WHERE Main_Lake_id = @R AND side = 16; -- river <- lake
EXEC dbo.sp_MergeLakes @From, @To;
SELECT @mouth = mouth FROM dbo.lake WHERE lake_id = @To;
SELECT @link = Lake_id, @lat = lat FROM dbo.Tributaries WHERE Main_Lake_id = @To AND side = 32;
SELECT @rSrc = source FROM dbo.lake WHERE lake_id = @R;
SELECT @rLink = Lake_id FROM dbo.Tributaries WHERE Main_Lake_id = @R AND side = 16;
END TRY
BEGIN CATCH SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage; END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @mouth IS NULL OR @mouth <> @R OR @link IS NULL OR @link <> @R OR ISNULL(@lat, 0) <> 47.2
   OR @rSrc IS NULL OR @rSrc <> @To OR @rLink IS NULL OR @rLink <> @To
   RAISERROR ('TEST 8 FAIL [%dms]: survivor must flow into the river, river must start at it', 16, -1, @ElapsedMs)
ELSE print 'TEST 8 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: outflow link and its point kept'
ROLLBACK TRAN LMG_Test8
GO
-- ============================================================================ TEST 9
BEGIN TRAN LMG_Test9
    declare @test_name sysname = N'LMG_Test9 [sp_MergeLakes] : links follow'
DECLARE @tStart datetime2, @ElapsedMs int; DECLARE @xMouth uniqueidentifier, @xLink uniqueidentifier, @tMouth uniqueidentifier, @tLink uniqueidentifier;
BEGIN TRY  SET NOCOUNT ON; SET @tStart = SYSUTCDATETIME();
DECLARE @To uniqueidentifier = NEWID(), @From uniqueidentifier = NEWID(), @X uniqueidentifier = NEWID();
INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@To, 2, N'ut-lmg9 Kept River'), (@From, 2, N'ut-lmg9 Dup River'), (@X, 2, N'ut-lmg9 Inflow Creek');
UPDATE dbo.Tributaries SET Lake_id = @From WHERE Main_Lake_id = @X AND side = 32;    -- the creek ends in the merged row
UPDATE dbo.Tributaries SET Lake_id = @From WHERE Main_Lake_id = @To AND side = 32;   -- the survivor "ends" in the merged row
EXEC dbo.sp_MergeLakes @From, @To;
SELECT @xMouth = mouth FROM dbo.lake WHERE lake_id = @X;
SELECT @xLink = Lake_id FROM dbo.Tributaries WHERE Main_Lake_id = @X AND side = 32;
SELECT @tMouth = mouth FROM dbo.lake WHERE lake_id = @To;
SELECT @tLink = Lake_id FROM dbo.Tributaries WHERE Main_Lake_id = @To AND side = 32;
END TRY
BEGIN CATCH SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage; END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @xMouth IS NULL OR @xMouth <> @To OR @xLink IS NULL OR @xLink <> @To OR @tMouth IS NOT NULL OR @tLink IS NULL OR @tLink <> @To
   RAISERROR ('TEST 9 FAIL [%dms]: creek must end in the survivor, survivor not in itself', 16, -1, @ElapsedMs)
ELSE print 'TEST 9 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: links re-pointed, no self link'
ROLLBACK TRAN LMG_Test9
GO
-- ============================================================================ TEST 10
BEGIN TRAN LMG_Test10
    declare @test_name sysname = N'LMG_Test10 [sp_MergeLakes] : related tables'
DECLARE @tStart datetime2, @ElapsedMs int; DECLARE @reg int, @rec int, @memo int, @rule int, @zreg int, @gone int;
BEGIN TRY  SET NOCOUNT ON; SET @tStart = SYSUTCDATETIME();
DECLARE @To uniqueidentifier = NEWID(), @From uniqueidentifier = NEWID(), @F1 uniqueidentifier, @U uniqueidentifier = NEWID();
SELECT @F1 = MIN(f.fish_id) FROM dbo.fish f        -- UK_fish_Rule: (fish, periodStart, periodEnd)
 WHERE NOT EXISTS (SELECT 1 FROM dbo.fish_Rule r WHERE r.fish_Id = f.fish_id AND r.periodStart = 9 AND r.periodEnd = 9);
INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@To, 1, N'ut-lmg10 Kept Lake'), (@From, 1, N'ut-lmg10 Dup Lake');
INSERT INTO dbo.regulations (regulations_id, Lake_id, zone_id, reg_year, state, country, regulations_part)
     VALUES (NEWID(), @From, 0, 2026, 'ON', 'CA', N'ut-lmg10');
INSERT INTO dbo.zone_regulations (regulations_id, zone_id, Lake_id, reg_year) VALUES (NEWID(), 0, @From, 2026);
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability) VALUES (@From, @F1, SYSUTCDATETIME(), 0);  -- (a live TR_fish_record adds it otherwise)
INSERT INTO dbo.fish_record (fish_id, lake_id, stamp, angler) VALUES (@F1, @From, '2026-06-01', N'ut-lmg10');
INSERT INTO dbo.catch_memo (catch_memo_lake_id, catch_memo_userid) VALUES (@From, @U);
INSERT INTO dbo.fish_Rule (fish_Id, lake_id, periodStart, periodEnd, stamp) VALUES (@F1, @From, 9, 9, SYSUTCDATETIME());
EXEC dbo.sp_MergeLakes @From, @To;
SET @reg  = (SELECT COUNT(*) FROM dbo.regulations      WHERE Lake_id = @To);
SET @zreg = (SELECT COUNT(*) FROM dbo.zone_regulations WHERE Lake_id = @To);
SET @rec  = (SELECT COUNT(*) FROM dbo.fish_record      WHERE lake_id = @To);
SET @memo = (SELECT COUNT(*) FROM dbo.catch_memo       WHERE catch_memo_lake_id = @To);
SET @rule = (SELECT COUNT(*) FROM dbo.fish_Rule        WHERE lake_id = @To);
SET @gone = (SELECT COUNT(*) FROM dbo.lake WHERE lake_id = @From);
END TRY
BEGIN CATCH SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage; END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF ISNULL(@reg, 0) <> 1 OR ISNULL(@zreg, 0) <> 1 OR ISNULL(@rec, 0) <> 1 OR ISNULL(@memo, 0) <> 1
   OR ISNULL(@rule, 0) <> 1 OR ISNULL(@gone, 1) <> 0
   RAISERROR ('TEST 10 FAIL [%dms]: every related row must follow, merged row deleted', 16, -1, @ElapsedMs)
ELSE print 'TEST 10 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: regulations, records, memos follow'
ROLLBACK TRAN LMG_Test10
GO
-- ============================================================================ TEST 11
BEGIN TRAN LMG_Test11
    declare @test_name sysname = N'LMG_Test11 [sp_MergeLakes] : missing survivor'
DECLARE @tStart datetime2, @ElapsedMs int; DECLARE @err int = 0, @left int;
DECLARE @To uniqueidentifier = NEWID(), @From uniqueidentifier = NEWID();
SET NOCOUNT ON; SET @tStart = SYSUTCDATETIME();
INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@From, 1, N'ut-lmg11 Dup Lake');
BEGIN TRY
    EXEC dbo.sp_MergeLakes @From, @To;
END TRY
BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH
SET @left = (SELECT COUNT(*) FROM dbo.lake WHERE lake_id = @From)
          + (SELECT COUNT(*) FROM dbo.Tributaries WHERE Main_Lake_id = @From);
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @err = 0 OR ISNULL(@left, 0) <> 3
   RAISERROR ('TEST 11 FAIL [%dms]: an absent survivor must raise and change nothing', 16, -1, @ElapsedMs)
ELSE print 'TEST 11 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: absent survivor raised, nothing changed'
IF @@TRANCOUNT > 0 ROLLBACK TRAN LMG_Test11
GO
-- ============================================================================ TEST 12
BEGIN TRAN LMG_Test12
    declare @test_name sysname = N'LMG_Test12 [sp_MergeLakes] : same id twice'
DECLARE @tStart datetime2, @ElapsedMs int; DECLARE @err int = 0, @left int, @fishLeft int;
DECLARE @L uniqueidentifier = NEWID(), @F1 uniqueidentifier;
SET NOCOUNT ON; SET @tStart = SYSUTCDATETIME();
SELECT @F1 = MIN(fish_id) FROM dbo.fish;
INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@L, 1, N'ut-lmg12 Lake');
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability) VALUES (@L, @F1, SYSUTCDATETIME(), 0);
BEGIN TRY
    EXEC dbo.sp_MergeLakes @L, @L;
END TRY
BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH
SET @left = (SELECT COUNT(*) FROM dbo.lake WHERE lake_id = @L);
SET @fishLeft = (SELECT COUNT(*) FROM dbo.lake_fish WHERE lake_Id = @L);
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @err = 0 OR ISNULL(@left, 0) <> 1 OR ISNULL(@fishLeft, 0) <> 1
   RAISERROR ('TEST 12 FAIL [%dms]: merging a row into itself must raise and keep it', 16, -1, @ElapsedMs)
ELSE print 'TEST 12 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: self merge raised, row and fish kept'
IF @@TRANCOUNT > 0 ROLLBACK TRAN LMG_Test12
GO
-- ============================================================================ TEST 13
BEGIN TRAN LMG_Test13
    declare @test_name sysname = N'LMG_Test13 [sp_MergeLakes] : line_m'
DECLARE @tStart datetime2, @ElapsedMs int; DECLARE @m1 float, @m2 float;
BEGIN TRY  SET NOCOUNT ON; SET @tStart = SYSUTCDATETIME();
DECLARE @To uniqueidentifier = NEWID(), @From uniqueidentifier = NEWID(), @To2 uniqueidentifier = NEWID(), @From2 uniqueidentifier = NEWID();
INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@To, 2, N'ut-lmg13 Kept River'), (@From, 2, N'ut-lmg13 Dup River'),
                                                          (@To2, 2, N'ut-lmg13 Kept2 River'), (@From2, 2, N'ut-lmg13 Dup2 River');
UPDATE dbo.lake SET line_m = 1000 WHERE lake_id = @To;
UPDATE dbo.lake SET line_m = 2500 WHERE lake_id = @From;
UPDATE dbo.lake SET line_m = 900  WHERE lake_id = @To2;
EXEC dbo.sp_MergeLakes @From, @To;
EXEC dbo.sp_MergeLakes @From2, @To2;
SET @m1 = (SELECT line_m FROM dbo.lake WHERE lake_id = @To);
SET @m2 = (SELECT line_m FROM dbo.lake WHERE lake_id = @To2);
END TRY
BEGIN CATCH SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage; END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF ISNULL(@m1, 0) <> 2500 OR ISNULL(@m2, 0) <> 900
   RAISERROR ('TEST 13 FAIL [%dms]: the survivor must keep the larger line_m', 16, -1, @ElapsedMs)
ELSE print 'TEST 13 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: survivor kept the larger line_m'
ROLLBACK TRAN LMG_Test13
GO
-- ============================================================================ TEST 14
-- Production has no Lake_Shape, lake_dam or lake_waterfall: drop them inside the test's transaction (rolled back).
BEGIN TRAN LMG_Test14
    declare @test_name sysname = N'LMG_Test14 [sp_MergeLakes] : no shape / barrier tables'
DECLARE @tStart datetime2, @ElapsedMs int; DECLARE @gone int, @kept int, @fish int, @err nvarchar(400);
BEGIN TRY  SET NOCOUNT ON; SET @tStart = SYSUTCDATETIME();
DECLARE @To uniqueidentifier = NEWID(), @From uniqueidentifier = NEWID();
DROP TABLE dbo.Lake_Shape;
DROP TABLE dbo.lake_dam;
DROP TABLE dbo.lake_waterfall;
INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@To, 2, N'ut-lmg14 Kept River'), (@From, 2, N'ut-lmg14 Dup River');
INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, probability) SELECT TOP 1 @From, fish_id, SYSUTCDATETIME(), 0 FROM dbo.fish ORDER BY fish_id;
EXEC dbo.sp_MergeLakes @From, @To;
SET @gone = (SELECT COUNT(*) FROM dbo.lake WHERE lake_id = @From);
SET @kept = (SELECT COUNT(*) FROM dbo.lake WHERE lake_id = @To);
SET @fish = (SELECT COUNT(*) FROM dbo.lake_fish WHERE lake_Id = @To);
END TRY
BEGIN CATCH SET @err = ERROR_MESSAGE(); SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, @err AS ErrorMessage; END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @err IS NOT NULL OR ISNULL(@gone, 1) <> 0 OR ISNULL(@kept, 0) <> 1 OR ISNULL(@fish, 0) <> 1
   RAISERROR ('TEST 14 FAIL [%dms]: merge must run without the shape and barrier tables', 16, -1, @ElapsedMs)
ELSE print 'TEST 14 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: merge ran without shape / barrier tables'
IF @@TRANCOUNT > 0 ROLLBACK TRAN LMG_Test14
GO
