SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for dbo.fn_lake_fishing_viewer_json (2026-12-19): everything one view of
  Resources/wfRiverViewFishing.aspx (the public Fishing tab and its Catch Log) reads, as one JSON document for one
  viewer, so the page can take it from docapi (GET /api/v1/river/fishing/{guid}) instead of running
  3 + 3 per memo queries itself.

  The document carries the page's old reads under the SQL column names: river (the fn_river_view_fishing row),
  has_regulations, pending_clone_id, memos (fn_catch_memo_list newest catch first, each with photos =
  fn_catch_memo_photo_gallery, comments = fn_catch_memo_comment_list and the species hover card preview_* =
  fn_edit_fish_general).

  TEST 1 - an unknown water body is NULL
  TEST 2 - river is the fn_river_view_fishing row; has_regulations follows fn_lake_regulation_view_rules
  TEST 3 - a guest gets no position, no private memo, only the best photo, every comment and no pending clone
  TEST 4 - the author gets the position, the private memo, every photo with viewer_liked, can_edit and the pending clone
  TEST 5 - memos are newest catch first (created date when there is no catch date); the species carries its hover card
  TEST 6 - a user name that is an e-mail address is never handed out, on a memo or a comment, to a guest or a member
*/

BEGIN TRAN TestFishingViewer1
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    SET @tStart = SYSUTCDATETIME();
    IF dbo.fn_lake_fishing_viewer_json(NEWID(), NULL, 0) IS NULL
        SET @ok = 1;
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 1 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 1 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: an unknown water body is NULL';
ELSE
    RAISERROR ('TEST 1 FAIL [%dms]: an unknown water body is not NULL', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestFishingViewer1
GO

BEGIN TRAN TestFishingViewer2
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @River uniqueidentifier = NEWID();
    INSERT INTO dbo.lake (lake_id, locType, lake_name, regulations) VALUES (@River, 2, N'UT Fishing River 2', N'UT no bait');
    -- TR_Lake_INS gives the new water body its own source (16) row: give it a place
    UPDATE dbo.Tributaries SET Country = 'CA', State = 'ON', city = N'UT City', county = N'UT County', zone = 16,
                               location = N'UT location'
     WHERE Main_Lake_id = @River AND side = 16;

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_lake_fishing_viewer_json(@River, NULL, 0);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    DECLARE @want TABLE (stateCountry nvarchar(200), [description] nvarchar(max), lake_name nvarchar(max), location nvarchar(max),
                         stateName nvarchar(200), stateRules nvarchar(max), regulations nvarchar(max), zone nvarchar(200));
    INSERT INTO @want SELECT TOP 1 stateCountry, [description], lake_name, location, stateName, stateRules, regulations, zone
                        FROM dbo.fn_river_view_fishing(@River);

    IF (SELECT COUNT(*) FROM @want) = 1
       AND JSON_VALUE(@doc, '$.river.stateCountry') = (SELECT stateCountry FROM @want)
       AND JSON_VALUE(@doc, '$.river.description')  = (SELECT [description] FROM @want)
       AND JSON_VALUE(@doc, '$.river.lake_name')    = N'UT Fishing River 2'
       AND JSON_VALUE(@doc, '$.river.location')     = (SELECT location FROM @want)
       AND ISNULL(JSON_VALUE(@doc, '$.river.stateName'), N'') = ISNULL((SELECT stateName FROM @want), N'')
       AND JSON_VALUE(@doc, '$.river.regulations')  = (SELECT regulations FROM @want)
       AND JSON_VALUE(@doc, '$.river.zone')         = (SELECT zone FROM @want)
       AND JSON_PATH_EXISTS(@doc, '$.river.stateParkRules') = 1          -- NULLs are written, not left out
       AND JSON_VALUE(@doc, '$.has_regulations') =
           CASE WHEN EXISTS (SELECT 1 FROM dbo.fn_lake_regulation_view_rules(@River)) THEN 'true' ELSE 'false' END
       AND (SELECT COUNT(*) FROM OPENJSON(@doc, '$.memos')) = 0
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 2 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: river is the fn_river_view_fishing row, has_regulations follows the rules';
ELSE
    RAISERROR ('TEST 2 FAIL [%dms]: river or has_regulations do not match fn_river_view_fishing / fn_lake_regulation_view_rules', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestFishingViewer2
GO

BEGIN TRAN TestFishingViewer3
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @Lake uniqueidentifier = NEWID(), @Author uniqueidentifier = NEWID(), @Fan uniqueidentifier = NEWID();
    DECLARE @Pub uniqueidentifier = NEWID(), @Priv uniqueidentifier = NEWID();
    DECLARE @P1 uniqueidentifier = NEWID(), @P2 uniqueidentifier = NEWID(), @C1 uniqueidentifier = NEWID(), @C2 uniqueidentifier = NEWID();
    INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@Lake, 1, N'UT Fishing Lake 3');
    INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
    VALUES (@Author, 'ut_fv_author', 0x00000000000000000000000000000000, N'F', N'L', 'fv3@test', N'q',
            0x00000000000000000000000000000000, N'Local', 0);
    EXEC dbo.sp_add_catch_memo @id=@Pub, @lake_id=@Lake, @userid=@Author, @title=N'UT public', @species=N'UT perch',
        @lat=45.25, @lon=-78.5, @catch_date='2026-06-01', @private=0;
    EXEC dbo.sp_add_catch_memo @id=@Priv, @lake_id=@Lake, @userid=@Author, @title=N'UT private', @species=N'UT pike',
        @catch_date='2026-06-02', @private=1;
    INSERT INTO dbo.catch_memo_photo (catch_memo_photo_id, catch_memo_photo_memoid, catch_memo_photo_pic, catch_memo_photo_hidden,
                                      catch_memo_photo_ord, catch_memo_photo_description, catch_memo_photo_author)
    VALUES (@P1, @Pub, 0x01, 0, 0, N'UT first', N'UT A'), (@P2, @Pub, 0x02, 0, 1, N'UT liked', N'UT B');
    INSERT INTO dbo.catch_memo_photo_like (catch_memo_photo_like_photoid, catch_memo_photo_like_userid) VALUES (@P2, @Fan);
    INSERT INTO dbo.catch_memo_comment (catch_memo_comment_id, catch_memo_comment_memoid, catch_memo_comment_userid,
                                        catch_memo_comment_text, catch_memo_comment_created, catch_memo_comment_deleted)
    VALUES (@C1, @Pub, @Author, N'UT first word', '2026-06-03', 0), (@C2, @Pub, @Fan, N'UT removed', '2026-06-04', 1);

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_lake_fishing_viewer_json(@Lake, NULL, 0);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    IF (SELECT COUNT(*) FROM OPENJSON(@doc, '$.memos')) = 1
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@doc, '$.memos[0].catch_memo_id')) = @Pub
       AND JSON_VALUE(@doc, '$.memos[0].catch_memo_lat') IS NULL
       AND JSON_PATH_EXISTS(@doc, '$.memos[0].catch_memo_lat') = 1
       AND JSON_VALUE(@doc, '$.memos[0].catch_memo_user_name') = 'ut_fv_author'
       AND JSON_VALUE(@doc, '$.memos[0].can_edit') = 'false'
       AND (SELECT COUNT(*) FROM OPENJSON(@doc, '$.memos[0].photos')) = 1
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@doc, '$.memos[0].photos[0].catch_memo_photo_id')) = @P2
       AND JSON_VALUE(@doc, '$.memos[0].photos[0].catch_memo_photo_description') = N'UT liked'
       AND JSON_VALUE(@doc, '$.memos[0].photos[0].like_count') = '1'
       AND JSON_PATH_EXISTS(@doc, '$.memos[0].photos[0].catch_memo_photo_pic') = 0
       AND (SELECT COUNT(*) FROM OPENJSON(@doc, '$.memos[0].comments')) = 2
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@doc, '$.memos[0].comments[0].catch_memo_comment_id')) = @C1
       AND JSON_VALUE(@doc, '$.memos[0].comments[0].catch_memo_comment_user_name') = 'ut_fv_author'
       AND JSON_VALUE(@doc, '$.memos[0].comments[1].catch_memo_comment_deleted') = 'true'
       AND JSON_VALUE(@doc, '$.pending_clone_id') IS NULL
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 3 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: a guest gets no position or private memo, only the best photo, every comment';
ELSE
    RAISERROR ('TEST 3 FAIL [%dms]: the guest view does not follow fn_catch_memo_list / gallery / comments', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestFishingViewer3
GO

BEGIN TRAN TestFishingViewer4
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @Lake uniqueidentifier = NEWID(), @Author uniqueidentifier = NEWID();
    DECLARE @Pub uniqueidentifier = NEWID(), @Priv uniqueidentifier = NEWID(), @Clone uniqueidentifier = NEWID();
    DECLARE @P1 uniqueidentifier = NEWID(), @P2 uniqueidentifier = NEWID();
    INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@Lake, 1, N'UT Fishing Lake 4');
    EXEC dbo.sp_add_catch_memo @id=@Pub, @lake_id=@Lake, @userid=@Author, @title=N'UT public', @species=N'UT perch',
        @lat=45.25, @lon=-78.5, @catch_date='2026-06-01', @private=0;
    EXEC dbo.sp_add_catch_memo @id=@Priv, @lake_id=@Lake, @userid=@Author, @title=N'UT private', @species=N'UT pike',
        @catch_date='2026-06-02', @private=1;
    INSERT INTO dbo.catch_memo_photo (catch_memo_photo_id, catch_memo_photo_memoid, catch_memo_photo_pic, catch_memo_photo_hidden,
                                      catch_memo_photo_ord)
    VALUES (@P1, @Pub, 0x01, 0, 0), (@P2, @Pub, 0x02, 0, 1);
    INSERT INTO dbo.catch_memo_photo_like (catch_memo_photo_like_photoid, catch_memo_photo_like_userid) VALUES (@P2, @Author);
    -- an unfinished clone (no species, no photo) on another water body: the pending clone of the author
    INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (NEWID(), 1, N'UT Fishing Lake 4b');
    INSERT INTO dbo.catch_memo (catch_memo_id, catch_memo_lake_id, catch_memo_userid, catch_memo_private, catch_memo_created,
                                catch_memo_cloned_from)
    VALUES (@Clone, (SELECT TOP 1 lake_id FROM dbo.lake WHERE lake_name = N'UT Fishing Lake 4b'), @Author, 0, SYSUTCDATETIME(), @Pub);

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_lake_fishing_viewer_json(@Lake, @Author, 0);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    IF (SELECT COUNT(*) FROM OPENJSON(@doc, '$.memos')) = 2
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@doc, '$.memos[0].catch_memo_id')) = @Priv
       AND JSON_VALUE(@doc, '$.memos[0].catch_memo_private') = 'true'
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@doc, '$.memos[1].catch_memo_id')) = @Pub
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@doc, '$.memos[1].catch_memo_userid')) = @Author
       AND CAST(JSON_VALUE(@doc, '$.memos[1].catch_memo_lat') AS float) = 45.25
       AND CAST(JSON_VALUE(@doc, '$.memos[1].catch_memo_lon') AS float) = -78.5
       AND JSON_VALUE(@doc, '$.memos[1].can_edit') = 'true'
       AND (SELECT COUNT(*) FROM OPENJSON(@doc, '$.memos[1].photos')) = 2
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@doc, '$.memos[1].photos[0].catch_memo_photo_id')) = @P1  -- ord order
       AND JSON_VALUE(@doc, '$.memos[1].photos[0].viewer_liked') = 'false'
       AND JSON_VALUE(@doc, '$.memos[1].photos[1].viewer_liked') = 'true'
       AND (SELECT COUNT(*) FROM OPENJSON(@doc, '$.memos[0].comments')) = 0
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@doc, '$.pending_clone_id')) = @Clone
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 4 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 4 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: the author gets positions, the private memo, every photo, can_edit and the pending clone';
ELSE
    RAISERROR ('TEST 4 FAIL [%dms]: the author view does not follow fn_catch_memo_list / gallery / pending clone', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestFishingViewer4
GO

BEGIN TRAN TestFishingViewer5
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @Lake uniqueidentifier = NEWID(), @Author uniqueidentifier = NEWID(), @Fish uniqueidentifier = NEWID();
    DECLARE @Old uniqueidentifier = NEWID(), @New uniqueidentifier = NEWID(), @Undated uniqueidentifier = NEWID();
    INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@Lake, 1, N'UT Fishing Lake 5');
    INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, descrip, created, stamp)
    VALUES (@Fish, N'UT Fishingfish', N'Utus fishingus', N'UT fish text', SYSUTCDATETIME(), SYSUTCDATETIME());
    EXEC dbo.sp_add_catch_memo @id=@Old, @lake_id=@Lake, @userid=@Author, @title=N'UT old', @fish_id=@Fish,
        @catch_date='2025-05-01', @private=0;
    EXEC dbo.sp_add_catch_memo @id=@New, @lake_id=@Lake, @userid=@Author, @title=N'UT new', @species=N'UT free text',
        @catch_date='2026-05-01', @private=0;
    -- no catch date: placed by its created date (2025-12-01), between the two
    INSERT INTO dbo.catch_memo (catch_memo_id, catch_memo_lake_id, catch_memo_userid, catch_memo_private, catch_memo_created)
    VALUES (@Undated, @Lake, @Author, 0, '2025-12-01');

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_lake_fishing_viewer_json(@Lake, @Author, 0);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    IF (SELECT COUNT(*) FROM OPENJSON(@doc, '$.memos')) = 3
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@doc, '$.memos[0].catch_memo_id')) = @New
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@doc, '$.memos[1].catch_memo_id')) = @Undated
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@doc, '$.memos[2].catch_memo_id')) = @Old
       AND JSON_VALUE(@doc, '$.memos[0].preview_fish_name') IS NULL
       AND JSON_VALUE(@doc, '$.memos[2].catch_memo_species') = N'UT Fishingfish'
       AND JSON_VALUE(@doc, '$.memos[2].catch_memo_fish_latin') = N'Utus fishingus'
       AND JSON_VALUE(@doc, '$.memos[2].preview_fish_name') = N'UT Fishingfish'
       AND JSON_VALUE(@doc, '$.memos[2].preview_fish_latin') = N'Utus fishingus'
       AND JSON_VALUE(@doc, '$.memos[2].preview_fish_description') = N'UT fish text'
       AND JSON_PATH_EXISTS(@doc, '$.memos[2].preview_fish_image_id') = 1
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 5 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 5 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: memos are newest catch first and a catalog species carries its hover card';
ELSE
    RAISERROR ('TEST 5 FAIL [%dms]: memo order or the species hover card are wrong', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestFishingViewer5
GO

BEGIN TRAN TestFishingViewer6
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @Lake uniqueidentifier = NEWID(), @Mail uniqueidentifier = NEWID(), @Named uniqueidentifier = NEWID();
    DECLARE @M1 uniqueidentifier = NEWID(), @M2 uniqueidentifier = NEWID();
    DECLARE @zero binary(16) = 0x00000000000000000000000000000000;
    INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
    VALUES (@Mail,  'ut6@example.test', @zero, N'F', N'L', 'ut6@example.test',  N'q', @zero, N'Local', 0),
           (@Named, 'ut6_angler',       @zero, N'F', N'L', 'ut6b@example.test', N'q', @zero, N'Local', 0);
    INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@Lake, 1, N'UT Fishing Lake 6');
    EXEC dbo.sp_add_catch_memo @id=@M1, @lake_id=@Lake, @userid=@Mail,  @species=N'UT a', @catch_date='2026-06-02', @private=0;
    EXEC dbo.sp_add_catch_memo @id=@M2, @lake_id=@Lake, @userid=@Named, @species=N'UT b', @catch_date='2026-06-01', @private=0;
    INSERT INTO dbo.catch_memo_comment (catch_memo_comment_id, catch_memo_comment_memoid, catch_memo_comment_userid,
                                        catch_memo_comment_text, catch_memo_comment_created, catch_memo_comment_deleted)
    VALUES (NEWID(), @M2, @Mail, N'UT one', '2026-06-03', 0), (NEWID(), @M2, @Named, N'UT two', '2026-06-04', 0);

    SET @tStart = SYSUTCDATETIME();
    DECLARE @guest nvarchar(max) = dbo.fn_lake_fishing_viewer_json(@Lake, NULL, 0);
    DECLARE @member nvarchar(max) = dbo.fn_lake_fishing_viewer_json(@Lake, @Named, 0);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    IF CHARINDEX(N'ut6@example.test', @guest) = 0 AND CHARINDEX(N'ut6@example.test', @member) = 0
       AND (SELECT COUNT(*) FROM OPENJSON(@guest, '$.memos')) = 2
       AND JSON_VALUE(@guest, '$.memos[0].catch_memo_user_name') IS NULL
       AND JSON_VALUE(@guest, '$.memos[1].catch_memo_user_name') = N'ut6_angler'
       AND JSON_VALUE(@guest, '$.memos[1].comments[0].catch_memo_comment_text') = N'UT one'
       AND JSON_VALUE(@guest, '$.memos[1].comments[0].catch_memo_comment_user_name') IS NULL
       AND JSON_VALUE(@guest, '$.memos[1].comments[1].catch_memo_comment_user_name') = N'ut6_angler'
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 6 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 6 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: an e-mail user name is never handed out';
ELSE
    RAISERROR ('TEST 6 FAIL [%dms]: an e-mail user name is handed out', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestFishingViewer6
GO
