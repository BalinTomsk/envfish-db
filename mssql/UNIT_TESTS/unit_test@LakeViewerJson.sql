SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for dbo.fn_lake_viewer_json and dbo.fn_lake_image_pic (2026-12-19): everything one view of
  Resources/wfRiverViewer.aspx reads, as one JSON document, so the page can take it from docapi
  (GET /api/v1/river/viewer/{guid}, GET /api/v1/river/photo/{imageId}) instead of running ~30 queries itself.

  The document carries the page's old reads under the SQL column names: info (fn_lake_view_info's XML text), lake
  (the dbo.vw_lake source/mouth row), has_regulations, through_river, through_lakes, catches (fn_catch_memo_list,
  positioned ones only), stations, images (no bytes), own_regulations (the water body's own rules), tributaries,
  close_by, fish (fn_EditLakeFish with the hover-card preview of each species).

  TEST 1 - an unknown water body is NULL
  TEST 2 - info is fn_lake_view_info's document; lake is the vw_lake source/mouth row
  TEST 3 - images are listed in stamp order (the newer photo first on the same stamp) without their bytes; fn_lake_image_pic returns one photo's bytes
  TEST 4 - own_regulations lists only the water body's own rules (decimals as text); has_regulations follows the rules
  TEST 5 - a catch position is hidden from a guest and shown to its author
  TEST 6 - fish is fn_EditLakeFish with the preview of each species (SearchFishList + fn_edit_fish_general)
  TEST 7 - stations, tributaries, close_by, through_lakes and through_river follow their functions
*/

BEGIN TRAN TestLakeViewer1
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    SET @tStart = SYSUTCDATETIME();
    IF dbo.fn_lake_viewer_json(NEWID(), 1, NULL, 0) IS NULL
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
ROLLBACK TRAN TestLakeViewer1
GO

BEGIN TRAN TestLakeViewer2
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @River uniqueidentifier = NEWID(), @Src uniqueidentifier = NEWID(), @Mth uniqueidentifier = NEWID();
    INSERT INTO dbo.lake (lake_id, locType, lake_name, descript) VALUES
        (@River, 2, N'UT Viewer River 2', N'UT viewer description'),
        (@Src,   1, N'UT Viewer Source 2', NULL),
        (@Mth,   1, N'UT Viewer Mouth 2', NULL);
    -- TR_Lake_INS gives every new water body its own source (16) and mouth (32) rows: point them at the two lakes
    UPDATE dbo.Tributaries SET Lake_id = @Src, lat = 44.5, lon = -79.5, elevation = 300, Country = 'CA', State = 'ON',
                               city = N'UT City', zone = 7
     WHERE Main_Lake_id = @River AND side = 16;
    UPDATE dbo.Tributaries SET Lake_id = @Mth, lat = 44.0, lon = -79.0, elevation = 200, Country = 'CA', State = 'ON',
                               city = N'UT Town', zone = NULL
     WHERE Main_Lake_id = @River AND side = 32;

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_lake_viewer_json(@River, 1, NULL, 0);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    -- info is a long string (JSON_VALUE stops at 4000 characters), so read it with OPENJSON
    DECLARE @info nvarchar(max) = (SELECT x.info FROM OPENJSON(@doc) WITH (info nvarchar(max) '$.info') x);
    IF @info = (SELECT doc FROM dbo.fn_lake_view_info(@River))
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@doc, '$.lake.source_id')) = @Src
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@doc, '$.lake.mouth_id'))  = @Mth
       AND JSON_VALUE(@doc, '$.lake.source_name') = (SELECT source_name FROM dbo.vw_lake WHERE lake_id = @River)
       AND JSON_VALUE(@doc, '$.lake.mouth_name')  = (SELECT mouth_name  FROM dbo.vw_lake WHERE lake_id = @River)
       AND CAST(JSON_VALUE(@doc, '$.lake.source_lat') AS float) = 44.5
       AND CAST(JSON_VALUE(@doc, '$.lake.mouth_lon')  AS float) = -79.0
       AND JSON_VALUE(@doc, '$.lake.source_elevation') = '300'
       AND JSON_VALUE(@doc, '$.lake.source_zone') = '7'
       AND JSON_VALUE(@doc, '$.lake.source_city') = N'UT City'
       AND JSON_VALUE(@doc, '$.lake.descript') = N'UT viewer description'
       AND JSON_PATH_EXISTS(@doc, '$.lake.mouth_zone') = 1          -- NULLs are written, not left out
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 2 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: info is fn_lake_view_info''s document, lake is the vw_lake row';
ELSE
    RAISERROR ('TEST 2 FAIL [%dms]: info or the lake row does not match fn_lake_view_info / vw_lake', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestLakeViewer2
GO

BEGIN TRAN TestLakeViewer3
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @Lake uniqueidentifier = NEWID();
    INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@Lake, 1, N'UT Viewer Lake 3');
    DECLARE @ret TABLE (inserted int, lake_image_id int);
    INSERT INTO @ret EXEC dbo.sp_add_lake_image @lake_id=@Lake, @image=0xA1B2C3, @source=N'UT later', @author=N'UT B',
        @link=N'https://example.org/b', @hash=0x0B0B0B0B, @stamp='2026-03-01';
    INSERT INTO @ret EXEC dbo.sp_add_lake_image @lake_id=@Lake, @image=0xD4E5, @source=N'UT earlier', @author=N'UT A',
        @link=N'', @hash=0x0A0A0A0A, @stamp='2026-01-01';
    INSERT INTO @ret EXEC dbo.sp_add_lake_image @lake_id=@Lake, @image=0xF6F7, @source=N'UT later twin', @author=N'UT C',
        @link=N'', @hash=0x0C0C0C0C, @stamp='2026-03-01';
    DECLARE @Later int = (SELECT lake_image_id FROM dbo.lake_image WHERE lake_image_ownerid = @Lake AND lake_image_source = N'UT later');
    DECLARE @Earlier int = (SELECT lake_image_id FROM dbo.lake_image WHERE lake_image_ownerid = @Lake AND lake_image_source = N'UT earlier');
    DECLARE @Twin int = (SELECT lake_image_id FROM dbo.lake_image WHERE lake_image_ownerid = @Lake AND lake_image_source = N'UT later twin');

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_lake_viewer_json(@Lake, 1, NULL, 0);
    DECLARE @pic varbinary(max) = dbo.fn_lake_image_pic(@Later);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    IF (SELECT COUNT(*) FROM OPENJSON(@doc, '$.images')) = 3
       AND JSON_VALUE(@doc, '$.images[0].lake_image_id') = CAST(@Earlier AS varchar(12))
       AND JSON_VALUE(@doc, '$.images[1].lake_image_id') = CAST(@Twin AS varchar(12))   -- same stamp: the newer photo first
       AND JSON_VALUE(@doc, '$.images[2].lake_image_id') = CAST(@Later AS varchar(12))
       AND JSON_VALUE(@doc, '$.images[2].lake_image_source') = N'UT later'
       AND JSON_VALUE(@doc, '$.images[2].lake_image_author') = N'UT B'
       AND JSON_VALUE(@doc, '$.images[2].lake_image_link') = N'https://example.org/b'
       AND JSON_PATH_EXISTS(@doc, '$.images[0].lake_image_pic') = 0
       AND @pic = 0xA1B2C3
       AND dbo.fn_lake_image_pic(-1) IS NULL
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 3 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: images in stamp order without bytes; fn_lake_image_pic returns the bytes';
ELSE
    RAISERROR ('TEST 3 FAIL [%dms]: images or fn_lake_image_pic are wrong', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestLakeViewer3
GO

BEGIN TRAN TestLakeViewer4
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @Lake uniqueidentifier = NEWID(), @Bare uniqueidentifier = NEWID(), @Src uniqueidentifier = NEWID();
    INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@Lake, 1, N'UT Viewer Lake 4'), (@Bare, 1, N'UT Viewer Bare 4'),
        (@Src, 1, N'UT Viewer Src 4');
    -- the bare lake sits in a state no rule names, so it has no rules at any level
    UPDATE dbo.Tributaries SET Lake_id = @Src, Country = 'US', State = 'ZZ' WHERE Main_Lake_id = @Bare AND side = 16;
    UPDATE dbo.Tributaries SET Country = 'US', State = 'ZZ' WHERE Main_Lake_id = @Bare AND side = 32;
    INSERT INTO dbo.regulations (regulations_part, resident_type, state, country, Lake_id, reg_year, regulations_sport,
                                 min_length_cm, regulations_date_start, regulations_text)
    VALUES (N'ut-lv4-own', 0, 'ON', 'CA', @Lake, 2026, 4, 35.0, '2026-05-16', N'UT own rule'),
           (N'ut-lv4-state', 0, 'ON', 'CA', NULL, 2026, 2, NULL, NULL, N'UT state rule');

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_lake_viewer_json(@Lake, 1, NULL, 0);
    DECLARE @bareDoc nvarchar(max) = dbo.fn_lake_viewer_json(@Bare, 1, NULL, 0);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    IF (SELECT COUNT(*) FROM OPENJSON(@doc, '$.own_regulations')) = 1
       AND JSON_VALUE(@doc, '$.own_regulations[0].regulations_part') = N'ut-lv4-own'
       AND JSON_VALUE(@doc, '$.own_regulations[0].regulations_text') = N'UT own rule'
       AND JSON_VALUE(@doc, '$.own_regulations[0].min_length_cm') = '35.0'
       AND JSON_VALUE(@doc, '$.own_regulations[0].regulations_date_start') = '2026-05-16'
       AND JSON_VALUE(@doc, '$.own_regulations[0].regulations_sport') = '4'
       AND JSON_VALUE(@doc, '$.has_regulations') = 'true'
       AND JSON_VALUE(@bareDoc, '$.has_regulations') = 'false'
       AND (SELECT COUNT(*) FROM OPENJSON(@bareDoc, '$.own_regulations')) = 0
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 4 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 4 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: own_regulations has only the water body''s rules; has_regulations follows the rules';
ELSE
    RAISERROR ('TEST 4 FAIL [%dms]: own_regulations or has_regulations are wrong', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestLakeViewer4
GO

BEGIN TRAN TestLakeViewer5
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @Lake uniqueidentifier = NEWID(), @Author uniqueidentifier = NEWID(), @Memo uniqueidentifier = NEWID();
    INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@Lake, 1, N'UT Viewer Lake 5');
    EXEC dbo.sp_add_catch_memo @id=@Memo, @lake_id=@Lake, @userid=@Author, @title=N'UT catch 5', @species=N'UT perch',
        @lat=45.25, @lon=-78.5, @catch_date='2026-06-01', @private=0;

    SET @tStart = SYSUTCDATETIME();
    DECLARE @guest nvarchar(max) = dbo.fn_lake_viewer_json(@Lake, 1, NULL, 0);
    DECLARE @mine nvarchar(max) = dbo.fn_lake_viewer_json(@Lake, 0, @Author, 0);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    IF (SELECT COUNT(*) FROM OPENJSON(@guest, '$.catches')) = 0
       AND (SELECT COUNT(*) FROM OPENJSON(@mine, '$.catches')) = 1
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@mine, '$.catches[0].catch_memo_id')) = @Memo
       AND CAST(JSON_VALUE(@mine, '$.catches[0].catch_memo_lat') AS float) = 45.25
       AND CAST(JSON_VALUE(@mine, '$.catches[0].catch_memo_lon') AS float) = -78.5
       AND JSON_VALUE(@mine, '$.catches[0].catch_memo_title') = N'UT catch 5'
       AND JSON_VALUE(@mine, '$.catches[0].catch_memo_species') = N'UT perch'
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 5 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 5 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: a catch position is hidden from a guest and shown to its author';
ELSE
    RAISERROR ('TEST 5 FAIL [%dms]: catch positions do not follow fn_catch_memo_list', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestLakeViewer5
GO

BEGIN TRAN TestLakeViewer6
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @Lake uniqueidentifier = NEWID(), @Fam uniqueidentifier = NEWID(), @Fish uniqueidentifier = NEWID();
    INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@Lake, 1, N'UT Viewer Lake 6');
    INSERT INTO dbo.fish_family (Family_id, Family_name, fid, created) VALUES (@Fam, N'ut-family-lv6', 900611, SYSUTCDATETIME());
    INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, family_Id, created, stamp, descrip, fish_moon_sensitive)
    VALUES (@Fish, N'Zzutviewerfish', N'Testus viewerii', @Fam, SYSUTCDATETIME(), SYSUTCDATETIME(), N'UT viewer fish description', 0);
    -- fn_EditLakeFish joins dbo.fish_zoo, which a new species does not get on its own
    IF NOT EXISTS (SELECT 1 FROM dbo.fish_zoo WHERE fish_id = @Fish)
        INSERT INTO dbo.fish_zoo (fish_id) VALUES (@Fish);
    INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, link, status, lake_fish_id)
    VALUES (@Lake, @Fish, SYSUTCDATETIME(), N'http://ut/lv6', 2, NEWID());

    DECLARE @PreviewId uniqueidentifier = (SELECT TOP 1 fish_id FROM dbo.SearchFishList(N'Zzutviewerfish') ORDER BY irank ASC);

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_lake_viewer_json(@Lake, 1, NULL, 0);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    IF (SELECT COUNT(*) FROM OPENJSON(@doc, '$.fish')) = (SELECT COUNT(*) FROM dbo.fn_EditLakeFish(@Lake))
       AND (SELECT COUNT(*) FROM OPENJSON(@doc, '$.fish')) = 1
       AND JSON_VALUE(@doc, '$.fish[0].fish_name') = N'Zzutviewerfish'
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@doc, '$.fish[0].fish_id')) = @Fish
       AND JSON_VALUE(@doc, '$.fish[0].link') = N'http://ut/lv6'
       AND JSON_VALUE(@doc, '$.fish[0].status') = '2'
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@doc, '$.fish[0].preview_fish_id')) = @PreviewId
       AND JSON_VALUE(@doc, '$.fish[0].preview_fish_latin') = (SELECT fish_latin FROM dbo.fn_edit_fish_general(CAST(@PreviewId AS varchar(36))))
       AND JSON_VALUE(@doc, '$.fish[0].preview_fish_description') = (SELECT fish_description FROM dbo.fn_edit_fish_general(CAST(@PreviewId AS varchar(36))))
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 6 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 6 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: fish is fn_EditLakeFish with each species'' preview';
ELSE
    RAISERROR ('TEST 6 FAIL [%dms]: fish rows or their preview do not follow fn_EditLakeFish / fn_edit_fish_general', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestLakeViewer6
GO

BEGIN TRAN TestLakeViewer7
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @River uniqueidentifier = NEWID(), @LakeA uniqueidentifier = NEWID(), @LakeB uniqueidentifier = NEWID(),
            @Creek uniqueidentifier = NEWID();
    INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES
        (@River, 2, N'UT Viewer River 7'), (@LakeA, 1, N'UT Viewer B Lake 7'), (@LakeB, 8, N'UT Viewer A Pond 7'),
        (@Creek, 64, N'UT Viewer Creek 7');
    INSERT INTO dbo.Tributaries (Main_Lake_id, Lake_id, side) VALUES (@River, @LakeA, 2), (@River, @LakeB, 2);
    INSERT INTO dbo.Tributaries (Main_Lake_id, Lake_id, side, lat, lon) VALUES (@River, @Creek, 4, 45.0, -80.0);
    -- sid is an IDENTITY in a copy of the live database, a plain column in the generated test database
    IF COLUMNPROPERTY(OBJECT_ID('dbo.WaterStation'), 'sid', 'IsIdentity') = 1
        INSERT INTO dbo.WaterStation (MLI, lat, lon, country, locDesc, locType, locName, county, lakeId, lakeName, supported)
        VALUES (N'UT_MLI_LV7', 45.10, -75.10, 'CA', N'unit-test station', 2, N'UT Station LV7', N'', @River, N'UT Viewer River 7', 1);
    ELSE
        INSERT INTO dbo.WaterStation (MLI, lat, lon, country, locDesc, locType, locName, county, sid, lakeId, lakeName, supported)
        VALUES (N'UT_MLI_LV7', 45.10, -75.10, 'CA', N'unit-test station', 2, N'UT Station LV7', N'', 990771, @River, N'UT Viewer River 7', 1);

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_lake_viewer_json(@River, 1, NULL, 0);
    DECLARE @lakeDoc nvarchar(max) = dbo.fn_lake_viewer_json(@LakeA, 1, NULL, 0);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    IF (SELECT COUNT(*) FROM OPENJSON(@doc, '$.stations')) = (SELECT COUNT(*) FROM dbo.fn_lake_water_stations(@River))
       AND JSON_VALUE(@doc, '$.stations[0].mli') = N'UT_MLI_LV7'
       AND (SELECT COUNT(*) FROM OPENJSON(@doc, '$.tributaries')) = (SELECT COUNT(*) FROM dbo.fn_ViewTributary(@River, 1, 13))
       AND (SELECT COUNT(*) FROM OPENJSON(@doc, '$.tributaries')) > 0
       AND (SELECT COUNT(*) FROM OPENJSON(@doc, '$.close_by')) = (SELECT COUNT(*) FROM dbo.fn_GetCloseLake(@River, 1, 13))
       AND (SELECT COUNT(*) FROM OPENJSON(@doc, '$.through_lakes')) = 2
       AND JSON_VALUE(@doc, '$.through_lakes[0].lake_name') = N'UT Viewer A Pond 7'      -- by name
       AND JSON_QUERY(@doc, '$.through_river') IS NULL
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@lakeDoc, '$.through_river.lake_id')) = @River
       AND JSON_VALUE(@lakeDoc, '$.through_river.lake_name') = N'UT Viewer River 7'
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 7 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 7 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: stations, tributaries, close_by, through_lakes and through_river follow their functions';
ELSE
    RAISERROR ('TEST 7 FAIL [%dms]: stations / tributaries / close_by / through lists do not follow their functions', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestLakeViewer7
GO
