SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for the Editor/WindshieldListCA.aspx water list, served by docapi (GET /api/v1/river/list*,
  WaterListController -> JdbcWaterListQueryRepository, cached there) instead of the page reading SQL Server:
    dbo.fn_water_list_letters_json(@country, @state, @locType)            -- A-Z bar (wraps dbo.fn_river_sym)
    dbo.fn_water_list_json(@country, @state, @locType, @letter, @page)    -- grid page (wraps dbo.fn_river_list)
    dbo.fn_water_list_search_json(@search)                                -- search box (wraps dbo.SearchLakeList)
    dbo.fn_water_list_near_json(@lat, @lon, @radius_km)                   -- "near" box (was the page's own vw_lake query)
    dbo.fn_lake_last_edited_json()                                        -- admin "last lake" link

  Fixture notes (same as unit_test@RiverUnfished.sql): inserting a lake auto-creates its self-referential
  source (side=16) and mouth (side=32) Tributaries rows; vw_lake reads source_state/lat/lon from side=16, so
  each test moves that row to the fake state 'ZZ'. The lake UPDATE trigger sets symbol and stamp.
*/
PRINT 'Unit tests for the WindshieldListCA water list functions';
GO
-- ============================================================================
-- TEST 1: letters = distinct first letters of the unfished, unmonitored water bodies of a type in a state
-- ============================================================================
BEGIN TRAN WL_Test1
    declare @test_name sysname = N'WL_Test1 [fn_water_list_letters_json] : distinct letters, sorted'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @json nvarchar(max);
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data: two K rivers and one B river in ZZ; one river WITH fish (must not add its letter)
DECLARE @A uniqueidentifier = NEWID(), @B uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID(), @D uniqueidentifier = NEWID();
INSERT INTO dbo.lake (lake_id, locType, lake_name, isFish, isWell) VALUES
    (@A, 2, N'Kwl1 River', 0, 0), (@B, 2, N'Kwl2 River', 0, 0), (@C, 2, N'Bwl3 River', 0, 0), (@D, 2, N'Xwl4 River', 1, 0);
UPDATE dbo.lake SET lake_name = lake_name WHERE lake_id IN (@A, @B, @C, @D);
UPDATE dbo.Tributaries SET state = 'ZZ', country = 'CA' WHERE main_lake_id IN (@A, @B, @C, @D) AND side = 16;

-- 2. execute
SET @json = dbo.fn_water_list_letters_json('CA', 'ZZ', 2);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. verify
IF ISJSON(@json) = 0 OR (SELECT COUNT(*) FROM OPENJSON(@json, '$.letters')) <> 2
   OR JSON_VALUE(@json, '$.letters[0]') <> N'B' OR JSON_VALUE(@json, '$.letters[1]') <> N'K'
   RAISERROR ('TEST 1 FAIL [%dms]: expected letters ["B","K"]', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 1 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: letters ["B","K"], fished river left out'

ROLLBACK TRAN WL_Test1
GO
-- ============================================================================
-- TEST 2: grid page 0 for a letter returns the rows of dbo.fn_river_list with the page's columns
-- ============================================================================
BEGIN TRAN WL_Test2
    declare @test_name sysname = N'WL_Test2 [fn_water_list_json] : rows and columns of fn_river_list'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @json nvarchar(max), @cnt int, @name nvarchar(64), @lat float, @cgndb varchar(32), @state char(2), @num int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data
DECLARE @A uniqueidentifier = NEWID(), @B uniqueidentifier = NEWID();
INSERT INTO dbo.lake (lake_id, locType, lake_name, CGNDB, isFish, isWell) VALUES
    (@A, 2, N'Qwl1 River', 'QWLAA', 0, 0), (@B, 2, N'Rwl2 River', 'QWLBB', 0, 0);
UPDATE dbo.lake SET lake_name = lake_name WHERE lake_id IN (@A, @B);
UPDATE dbo.Tributaries SET state = 'ZZ', country = 'CA', lat = 45.5, lon = -75.25 WHERE main_lake_id IN (@A, @B) AND side = 16;

-- 2. execute (letter Q only)
SET @json = dbo.fn_water_list_json('CA', 'ZZ', 2, N'Q', 0);
SELECT @cnt = COUNT(*) FROM OPENJSON(@json, '$.items');
SET @name  = JSON_VALUE(@json, '$.items[0].lake_name');
SET @lat   = TRY_CAST(JSON_VALUE(@json, '$.items[0].source_lat') AS float);
SET @cgndb = JSON_VALUE(@json, '$.items[0].CGNDB');
SET @state = JSON_VALUE(@json, '$.items[0].state');
SET @num   = TRY_CAST(JSON_VALUE(@json, '$.items[0].num') AS int);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. verify
IF ISNULL(@cnt, 0) <> 1 OR @name <> N'Qwl1 River' OR @lat <> 45.5 OR @cgndb <> 'QWLAA' OR @state <> 'ZZ' OR @num <> 1
   RAISERROR ('TEST 2 FAIL [%dms]: expected one Q row with name, source_lat, CGNDB, state and num', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: one Q row with the grid columns'

ROLLBACK TRAN WL_Test2
GO
-- ============================================================================
-- TEST 3: a page past the rows is an empty items array, never NULL
-- ============================================================================
BEGIN TRAN WL_Test3
    declare @test_name sysname = N'WL_Test3 [fn_water_list_json] : page past the rows -> items []'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @json nvarchar(max), @type int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data
DECLARE @A uniqueidentifier = NEWID();
INSERT INTO dbo.lake (lake_id, locType, lake_name, isFish, isWell) VALUES (@A, 2, N'Qwl3 River', 0, 0);
UPDATE dbo.lake SET lake_name = lake_name WHERE lake_id = @A;
UPDATE dbo.Tributaries SET state = 'ZZ', country = 'CA' WHERE main_lake_id = @A AND side = 16;

-- 2. execute: page 1 = rows 26..50, there is only one row
SET @json = dbo.fn_water_list_json('CA', 'ZZ', 2, N'Q', 1);
SELECT @type = [type] FROM OPENJSON(@json) WHERE [key] = N'items';

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. verify (OPENJSON type 4 = array)
IF @type IS NULL OR @type <> 4 OR (SELECT COUNT(*) FROM OPENJSON(@json, '$.items')) <> 0
   RAISERROR ('TEST 3 FAIL [%dms]: expected items to be an empty array', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: page past the rows answers items []'

ROLLBACK TRAN WL_Test3
GO
-- ============================================================================
-- TEST 4: search finds a water body by name through dbo.SearchLakeList, numbered from 1
-- ============================================================================
BEGIN TRAN WL_Test4
    declare @test_name sysname = N'WL_Test4 [fn_water_list_search_json] : finds by name'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @json nvarchar(max), @id uniqueidentifier, @num int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data
DECLARE @A uniqueidentifier = NEWID();
INSERT INTO dbo.lake (lake_id, locType, lake_name, isFish, isWell) VALUES (@A, 1, N'Zqxwl Uniquename Lake', 0, 0);
UPDATE dbo.lake SET lake_name = lake_name WHERE lake_id = @A;

-- 2. execute
SET @json = dbo.fn_water_list_search_json(N'Zqxwl Uniquename Lake');
SET @id   = TRY_CAST(JSON_VALUE(@json, '$.items[0].lake_id') AS uniqueidentifier);
SET @num  = TRY_CAST(JSON_VALUE(@json, '$.items[0].num') AS int);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. verify
IF @id IS NULL OR @id <> @A OR @num <> 1
   RAISERROR ('TEST 4 FAIL [%dms]: expected the lake as item 1', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 4 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: search returns the lake as item 1'

ROLLBACK TRAN WL_Test4
GO
-- ============================================================================
-- TEST 5: near returns water bodies inside the radius, nearest first, with dist_km; not those outside
-- ============================================================================
BEGIN TRAN WL_Test5
    declare @test_name sysname = N'WL_Test5 [fn_water_list_near_json] : inside radius only, nearest first'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @json nvarchar(max), @far nvarchar(max), @first uniqueidentifier, @dist float, @hasFar int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data: near at the point, mid ~5.6 km north, far ~111 km north (points in the south Atlantic, no seed data there)
DECLARE @N uniqueidentifier = NEWID(), @M uniqueidentifier = NEWID(), @F uniqueidentifier = NEWID();
INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@N, 1, N'wl5 near'), (@M, 1, N'wl5 mid'), (@F, 1, N'wl5 far');
UPDATE dbo.Tributaries SET lat = -40.00, lon = -20.0 WHERE main_lake_id = @N AND side = 16;
UPDATE dbo.Tributaries SET lat = -39.95, lon = -20.0 WHERE main_lake_id = @M AND side = 16;
UPDATE dbo.Tributaries SET lat = -39.00, lon = -20.0 WHERE main_lake_id = @F AND side = 16;

-- 2. execute
SET @json   = dbo.fn_water_list_near_json(-40.0, -20.0, 20);
SET @first  = TRY_CAST(JSON_VALUE(@json, '$.items[0].lake_id') AS uniqueidentifier);
SET @dist   = TRY_CAST(JSON_VALUE(@json, '$.items[1].dist_km') AS float);
SELECT @hasFar = COUNT(*) FROM OPENJSON(@json, '$.items') WITH (lake_id uniqueidentifier '$.lake_id') WHERE lake_id = @F;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. verify
IF @first IS NULL OR @first <> @N OR @dist IS NULL OR @dist < 5 OR @dist > 6.2 OR ISNULL(@hasFar, 1) <> 0
   OR (SELECT COUNT(*) FROM OPENJSON(@json, '$.items')) <> 2
   RAISERROR ('TEST 5 FAIL [%dms]: expected near then mid (~5.6 km), far left out', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 5 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: near first, mid at ~5.6 km, far outside the radius'

ROLLBACK TRAN WL_Test5
GO
-- ============================================================================
-- TEST 6: the last edited water body is the one with the newest stamp
-- ============================================================================
BEGIN TRAN WL_Test6
    declare @test_name sysname = N'WL_Test6 [fn_lake_last_edited_json] : newest stamp'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @json nvarchar(max), @id uniqueidentifier;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data: edit a lake now (the UPDATE trigger stamps it)
DECLARE @A uniqueidentifier = NEWID();
INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@A, 1, N'wl6 last edited');
UPDATE dbo.lake SET lake_name = N'wl6 last edited!' WHERE lake_id = @A;

-- 2. execute
SET @json = dbo.fn_lake_last_edited_json();
SET @id   = TRY_CAST(JSON_VALUE(@json, '$.lake_id') AS uniqueidentifier);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. verify
IF @id IS NULL OR @id <> @A
   RAISERROR ('TEST 6 FAIL [%dms]: expected the just-edited lake', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 6 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: newest stamp returned'

ROLLBACK TRAN WL_Test6
GO
-- ============================================================================
-- TEST 7: a water body with no source point is found by its mouth point (the near pre-filter reads both sides)
-- ============================================================================
BEGIN TRAN WL_Test7
    declare @test_name sysname = N'WL_Test7 [fn_water_list_near_json] : mouth point used when there is no source point'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @json nvarchar(max), @first uniqueidentifier, @dist float;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data: source point empty, mouth point ~3.3 km east of the query point (south Atlantic, no seed data)
DECLARE @M uniqueidentifier = NEWID();
INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@M, 2, N'wl7 mouth only');
UPDATE dbo.Tributaries SET lat = NULL, lon = NULL WHERE main_lake_id = @M AND side = 16;
UPDATE dbo.Tributaries SET lat = -41.0, lon = -29.96 WHERE main_lake_id = @M AND side = 32;

-- 2. execute
SET @json  = dbo.fn_water_list_near_json(-41.0, -30.0, 10);
SET @first = TRY_CAST(JSON_VALUE(@json, '$.items[0].lake_id') AS uniqueidentifier);
SET @dist  = TRY_CAST(JSON_VALUE(@json, '$.items[0].dist_km') AS float);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. verify
IF @first IS NULL OR @first <> @M OR @dist IS NULL OR @dist < 3.0 OR @dist > 3.7
   OR (SELECT COUNT(*) FROM OPENJSON(@json, '$.items')) <> 1
   RAISERROR ('TEST 7 FAIL [%dms]: expected the mouth-only water body at ~3.4 km', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 7 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: mouth point used, ~3.4 km'

ROLLBACK TRAN WL_Test7
GO
-- ============================================================================
-- TEST 8: fn_river_list numbers rows by name, so pages are stable: 27 rows -> page 0 = first 25 by name,
--         page 1 = rows 26..27, itg = 27 (it used ROW_NUMBER() OVER (ORDER BY (SELECT 1)): any order)
-- ============================================================================
BEGIN TRAN WL_Test8
    declare @test_name sysname = N'WL_Test8 [fn_river_list] : numbered by name, stable pages'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @first nvarchar(64), @p0last nvarchar(64), @p1first nvarchar(64), @p1cnt int, @p1num int, @itg int, @p0cnt int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data: 27 rivers in ZZ named Qwl8-01 .. Qwl8-27, inserted in reverse name order with random ids
DECLARE @i int = 27, @id uniqueidentifier;
WHILE @i >= 1
BEGIN
    SET @id = NEWID();
    INSERT INTO dbo.lake (lake_id, locType, lake_name, isFish, isWell) VALUES (@id, 2, N'Qwl8-' + RIGHT('0' + CAST(@i AS varchar), 2), 0, 0);
    UPDATE dbo.lake SET lake_name = lake_name WHERE lake_id = @id;
    UPDATE dbo.Tributaries SET state = 'ZZ', country = 'CA' WHERE main_lake_id = @id AND side = 16;
    SET @i -= 1;
END

-- 2. execute
SELECT @p0cnt = COUNT(*) FROM dbo.fn_river_list('ZZ', 'CA', 2, N'Q', 0, 0, 0);
SELECT @first  = lake_name FROM dbo.fn_river_list('ZZ', 'CA', 2, N'Q', 0, 0, 0) WHERE num = 1;
SELECT @p0last = lake_name FROM dbo.fn_river_list('ZZ', 'CA', 2, N'Q', 0, 0, 0) WHERE num = 25;
SELECT @p1cnt = COUNT(*), @p1num = MIN(num), @itg = MAX(itg) FROM dbo.fn_river_list('ZZ', 'CA', 2, N'Q', 0, 0, 1);
SELECT @p1first = lake_name FROM dbo.fn_river_list('ZZ', 'CA', 2, N'Q', 0, 0, 1) WHERE num = 26;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. verify
IF @p0cnt <> 25 OR @first <> N'Qwl8-01' OR @p0last <> N'Qwl8-25' OR @p1cnt <> 2 OR @p1num <> 26 OR @p1first <> N'Qwl8-26' OR @itg <> 27
   RAISERROR ('TEST 8 FAIL [%dms]: expected rows numbered by name across pages (first=%s, 25th=%s, 26th=%s)', 16, -1, @ElapsedMs, @first, @p0last, @p1first)
ELSE
    print 'TEST 8 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: rows numbered by name, page 1 = rows 26..27, itg = 27'

ROLLBACK TRAN WL_Test8
GO
-- ============================================================================
-- TEST 9: the state may be the mouth's (side 32): a river rising in YY that ends in ZZ is listed for ZZ, and
--         its letter is on the ZZ bar
-- ============================================================================
BEGIN TRAN WL_Test9
    declare @test_name sysname = N'WL_Test9 [fn_river_list, fn_river_sym] : state of the mouth counts'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @cnt int, @sym int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data
DECLARE @A uniqueidentifier = NEWID();
INSERT INTO dbo.lake (lake_id, locType, lake_name, isFish, isWell) VALUES (@A, 2, N'Jwl9 River', 0, 0);
UPDATE dbo.lake SET lake_name = lake_name WHERE lake_id = @A;
UPDATE dbo.Tributaries SET state = 'YY', country = 'CA' WHERE main_lake_id = @A AND side = 16;
UPDATE dbo.Tributaries SET state = 'ZZ', country = 'CA' WHERE main_lake_id = @A AND side = 32;

-- 2. execute
SELECT @cnt = COUNT(*) FROM dbo.fn_river_list('ZZ', 'CA', 2, N'J', 0, 0, 0) WHERE lake_id = @A;
SELECT @sym = COUNT(*) FROM dbo.fn_river_sym('ZZ', 'CA', 2, N'$', 0, 0) WHERE symbol = N'J';

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. verify
IF ISNULL(@cnt, 0) <> 1 OR ISNULL(@sym, 0) < 1
   RAISERROR ('TEST 9 FAIL [%dms]: expected the river listed for its mouth state, with its letter', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 9 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: mouth state counts for the list and the letter bar'

ROLLBACK TRAN WL_Test9
GO
