SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for dbo.fn_fish_species_list_json and dbo.fn_fish_species_search_json -- the Editor/FishList.aspx
  species grid as one JSON document, so the page can read it from docapi (GET /api/v1/fish/list and
  /api/v1/fish/list/search) instead of running SQL itself (2026-12-19).

  Both return {"items":[{"num","fish_name","fish_latin","fish_id","has_image"}]} -- the columns the page used to read
  from dbo.fn_get_fish_list_type / dbo.SearchFishList plus an EXISTS on dbo.fish_image -- never NULL.

  TEST 1 - the unfiltered list has one item per dbo.fish row, numbered 1..n in name order
  TEST 2 - a species with a picture has has_image true, one without has_image false
  TEST 3 - a type filter keeps species holding the type bit and drops the others (as fn_get_fish_list_type)
  TEST 4 - the search finds a species by its name, with its id, Latin name, num and has_image
  TEST 5 - a search term holding a quote is a value, not SQL: no error, and the species is found
  TEST 6 - a search that matches nothing is {"items":[]}, not NULL
*/

BEGIN TRAN Test01SpeciesListAll
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_fish_species_list_json(NULL);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
    DECLARE @n int = (SELECT COUNT(*) FROM dbo.fish);
    DECLARE @items TABLE (pos int, num int, fish_name varchar(32));
    INSERT INTO @items SELECT CAST(j.[key] AS int), x.num, x.fish_name
      FROM OPENJSON(@doc, '$.items') j
     CROSS APPLY OPENJSON(j.value) WITH (num int, fish_name varchar(32)) x;
    IF (SELECT COUNT(*) FROM @items) = @n
       AND NOT EXISTS (SELECT 1 FROM @items WHERE num <> pos + 1)
       AND NOT EXISTS (SELECT 1 FROM @items a JOIN @items b ON b.pos = a.pos + 1 WHERE b.fish_name < a.fish_name)
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 1 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 1 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: the unfiltered list has every species, numbered in name order';
ELSE
    RAISERROR ('TEST 1 FAIL [%dms]: the unfiltered list is not every species numbered in name order', 16, -1, @ElapsedMs)
ROLLBACK TRAN Test01SpeciesListAll
GO

BEGIN TRAN Test02SpeciesListImage
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @fam uniqueidentifier = NEWID(), @pic uniqueidentifier = NEWID(), @nopic uniqueidentifier = NEWID();
    INSERT INTO dbo.fish_family (Family_id, Family_name, fid, created) VALUES (@fam, N'__TEST_FAM_SPL2__', -971, GETUTCDATE());
    INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, family_Id, fish_Type, created, stamp) VALUES
      (@pic,   '__TEST_SPL2_PIC__',   'Testus pictus', @fam, 1, GETUTCDATE(), GETUTCDATE()),
      (@nopic, '__TEST_SPL2_NOPIC__', 'Testus nudus',  @fam, 1, GETUTCDATE(), GETUTCDATE());
    INSERT INTO dbo.fish_image (fish_id, fish_image_gender, fish_image_juvenile, fish_image_pic,
                                fish_image_source, fish_image_author, fish_image_link, fish_image_hash, fish_image_stamp)
    VALUES (@pic, 1, 0, 0xAA21, N's', N'a', N'l', HASHBYTES('SHA1', 0xAA21), GETUTCDATE());

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_fish_species_list_json(NULL);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
    IF (SELECT x.has_image FROM OPENJSON(@doc, '$.items') WITH (fish_id uniqueidentifier, has_image bit) x WHERE x.fish_id = @pic) = 1
       AND (SELECT x.has_image FROM OPENJSON(@doc, '$.items') WITH (fish_id uniqueidentifier, has_image bit) x WHERE x.fish_id = @nopic) = 0
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 2 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: has_image follows dbo.fish_image';
ELSE
    RAISERROR ('TEST 2 FAIL [%dms]: has_image does not follow dbo.fish_image', 16, -1, @ElapsedMs)
ROLLBACK TRAN Test02SpeciesListImage
GO

BEGIN TRAN Test03SpeciesListType
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @fam uniqueidentifier = NEWID(), @sport uniqueidentifier = NEWID(), @comm uniqueidentifier = NEWID();
    INSERT INTO dbo.fish_family (Family_id, Family_name, fid, created) VALUES (@fam, N'__TEST_FAM_SPL3__', -972, GETUTCDATE());
    INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, family_Id, fish_Type, created, stamp) VALUES
      (@sport, '__TEST_SPL3_SPORT__', 'Testus sportivus', @fam, 3, GETUTCDATE(), GETUTCDATE()),
      (@comm,  '__TEST_SPL3_COMM__',  'Testus mercator',  @fam, 2, GETUTCDATE(), GETUTCDATE());

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_fish_species_list_json(1);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
    DECLARE @n int = (SELECT COUNT(*) FROM dbo.fn_get_fish_list_type(1));
    IF EXISTS (SELECT 1 FROM OPENJSON(@doc, '$.items') WITH (fish_id uniqueidentifier) x WHERE x.fish_id = @sport)
       AND NOT EXISTS (SELECT 1 FROM OPENJSON(@doc, '$.items') WITH (fish_id uniqueidentifier) x WHERE x.fish_id = @comm)
       AND (SELECT COUNT(*) FROM OPENJSON(@doc, '$.items')) = @n
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 3 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: the type filter keeps only species with the type bit';
ELSE
    RAISERROR ('TEST 3 FAIL [%dms]: the type filter is wrong', 16, -1, @ElapsedMs)
ROLLBACK TRAN Test03SpeciesListType
GO

BEGIN TRAN Test04SpeciesSearch
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @fam uniqueidentifier = NEWID(), @fish uniqueidentifier = NEWID();
    INSERT INTO dbo.fish_family (Family_id, Family_name, fid, created) VALUES (@fam, N'__TEST_FAM_SPL4__', -973, GETUTCDATE());
    INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, family_Id, created, stamp)
    VALUES (@fish, 'Zqxtestfish', 'Testus quaesitus', @fam, GETUTCDATE(), GETUTCDATE());
    INSERT INTO dbo.fish_image (fish_id, fish_image_gender, fish_image_juvenile, fish_image_pic,
                                fish_image_source, fish_image_author, fish_image_link, fish_image_hash, fish_image_stamp)
    VALUES (@fish, 1, 0, 0xAA41, N's', N'a', N'l', HASHBYTES('SHA1', 0xAA41), GETUTCDATE());

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_fish_species_search_json('Zqxtestfish');
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
    IF EXISTS (SELECT 1 FROM OPENJSON(@doc, '$.items')
                 WITH (num int, fish_name varchar(32), fish_latin varchar(64), fish_id uniqueidentifier, has_image bit) x
                WHERE x.fish_id = @fish AND x.fish_name = 'Zqxtestfish' AND x.fish_latin = 'Testus quaesitus'
                  AND x.num >= 1 AND x.has_image = 1)
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 4 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 4 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: the search finds a species by name with its columns';
ELSE
    RAISERROR ('TEST 4 FAIL [%dms]: the search did not return the species with its columns', 16, -1, @ElapsedMs)
ROLLBACK TRAN Test04SpeciesSearch
GO

BEGIN TRAN Test05SpeciesSearchQuote
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @fam uniqueidentifier = NEWID(), @fish uniqueidentifier = NEWID();
    INSERT INTO dbo.fish_family (Family_id, Family_name, fid, created) VALUES (@fam, N'__TEST_FAM_SPL5__', -974, GETUTCDATE());
    INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, family_Id, created, stamp)
    VALUES (@fish, 'Zqx''s Testfish', 'Testus citatus', @fam, GETUTCDATE(), GETUTCDATE());

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_fish_species_search_json('Zqx''s Testfish');
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
    IF ISJSON(@doc) = 1
       AND EXISTS (SELECT 1 FROM OPENJSON(@doc, '$.items') WITH (fish_id uniqueidentifier) x WHERE x.fish_id = @fish)
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 5 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 5 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: a quote in the search term is a value';
ELSE
    RAISERROR ('TEST 5 FAIL [%dms]: a quote in the search term broke the search', 16, -1, @ElapsedMs)
ROLLBACK TRAN Test05SpeciesSearchQuote
GO

BEGIN TRAN Test06SpeciesSearchNone
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_fish_species_search_json('qqzzxxnosuchfishvv');
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
    -- SearchFishList echoes no row for an unknown term; the document must still be a well-formed empty array.
    IF @doc IS NOT NULL AND ISJSON(@doc) = 1
       AND NOT EXISTS (SELECT 1 FROM OPENJSON(@doc, '$.items') WITH (fish_id uniqueidentifier) x WHERE x.fish_id IS NOT NULL)
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 6 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 6 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: a search with no match is an empty list';
ELSE
    RAISERROR ('TEST 6 FAIL [%dms]: a search with no match is not an empty list', 16, -1, @ElapsedMs)
ROLLBACK TRAN Test06SpeciesSearchNone
GO
