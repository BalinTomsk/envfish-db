SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for dbo.fn_fish_viewer_json (2026-12-19): everything one view of Resources/wfFishViewer.aspx reads, as
  one JSON document, so the page can take it from docapi (GET /api/v1/fish/viewer/{guid}) instead of running eight
  queries itself. The photos themselves keep coming from dbo.fn_fish_image_handler (docapi GET /fish/photo/...).

  The document carries the page's old reads under their SQL column names: general (fn_edit_fish_general), images
  (fn_fish_image_gallery, newest id first, no bytes), has_document (fn_fish_document), habitat (the
  fn_read_fish_edit_list row), zoo (vw_read_fish_zoo), spawn (vw_read_fish_spawn), spawn_detail (fn_fish_spawn) and
  food (vw_editor_fish_food).

  TEST 1 - an unknown fish is NULL
  TEST 2 - general is the fn_edit_fish_general row (name, Latin, texts, default picture and its state)
  TEST 3 - images are listed newest id first without bytes; has_document follows fn_fish_document
  TEST 4 - habitat, zoo and food carry the bitmasks and ranges the page decodes
  TEST 5 - spawn is the seasonal rule with its depth and temperature; spawn_detail is the fish_spawn row
*/

BEGIN TRAN TestFishViewer1
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    SET @tStart = SYSUTCDATETIME();
    IF dbo.fn_fish_viewer_json(NEWID()) IS NULL
        SET @ok = 1;
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 1 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 1 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: an unknown fish is NULL';
ELSE
    RAISERROR ('TEST 1 FAIL [%dms]: an unknown fish is not NULL', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestFishViewer1
GO

BEGIN TRAN TestFishViewer2
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @Fam uniqueidentifier = NEWID(), @Fish uniqueidentifier = NEWID();
    INSERT INTO dbo.fish_family (Family_id, Family_name, fid, created) VALUES (@Fam, N'__TEST_FAM_FV2__', -971, GETUTCDATE());
    INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, family_Id, descrip, uses, fish_distribution_area, created, stamp)
    VALUES (@Fish, N'__TEST_FISH_FV2__', N'Testus viewer', @Fam, N'line one' + NCHAR(10) + N'line two', N'food',
            N'North Atlantic', GETUTCDATE(), GETUTCDATE());
    INSERT INTO dbo.fish_image (fish_id, fish_image_gender, fish_image_juvenile, fish_image_pic, fish_image_source,
                                fish_image_author, fish_image_link, fish_image_hash, fish_image_stamp)
    VALUES (@Fish, 1, 1, 0xBB01, N's', N'a', N'l', HASHBYTES('SHA1', 0xBB01), GETUTCDATE());
    DECLARE @Img int = SCOPE_IDENTITY();

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_fish_viewer_json(@Fish);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    IF JSON_VALUE(@doc, '$.general.fish_name') = N'__TEST_FISH_FV2__'
       AND JSON_VALUE(@doc, '$.general.fish_latin') = N'Testus viewer'
       AND JSON_VALUE(@doc, '$.general.fish_description') = N'line one' + NCHAR(10) + N'line two'
       AND JSON_VALUE(@doc, '$.general.fish_uses') = N'food'
       AND JSON_VALUE(@doc, '$.general.fish_distribution_area') = N'North Atlantic'
       AND CAST(JSON_VALUE(@doc, '$.general.fish_image_id') AS int) = @Img
       AND JSON_VALUE(@doc, '$.general.fish_image_gender') = 'true'
       AND JSON_VALUE(@doc, '$.general.fish_image_juvenile') = 'true'
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 2 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: general is the fn_edit_fish_general row';
ELSE
    RAISERROR ('TEST 2 FAIL [%dms]: general is not the fn_edit_fish_general row', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestFishViewer2
GO

BEGIN TRAN TestFishViewer3
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @Fam uniqueidentifier = NEWID(), @Fish uniqueidentifier = NEWID();
    INSERT INTO dbo.fish_family (Family_id, Family_name, fid, created) VALUES (@Fam, N'__TEST_FAM_FV3__', -972, GETUTCDATE());
    INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, family_Id, created, stamp)
    VALUES (@Fish, N'__TEST_FISH_FV3__', N'Testus galleria', @Fam, GETUTCDATE(), GETUTCDATE());
    INSERT INTO dbo.fish_image (fish_id, fish_image_gender, fish_image_juvenile, fish_image_pic, fish_image_source,
                                fish_image_author, fish_image_link, fish_image_hash, fish_image_stamp)
    VALUES (@Fish, 1, 0, 0xBC01, N's', N'a', N'l', HASHBYTES('SHA1', 0xBC01), GETUTCDATE());
    DECLARE @Img1 int = SCOPE_IDENTITY();
    INSERT INTO dbo.fish_image (fish_id, fish_image_gender, fish_image_juvenile, fish_image_pic, fish_image_source,
                                fish_image_author, fish_image_link, fish_image_hash, fish_image_stamp)
    VALUES (@Fish, 0, 1, 0xBC02, N's', N'a', N'l', HASHBYTES('SHA1', 0xBC02), GETUTCDATE());
    DECLARE @Img2 int = SCOPE_IDENTITY();

    SET @tStart = SYSUTCDATETIME();
    DECLARE @before nvarchar(max) = dbo.fn_fish_viewer_json(@Fish);
    EXEC dbo.sp_add_fish_document @fish_id = @Fish, @image = 0x255044462D312E34, @label = N'guide.pdf';
    DECLARE @after nvarchar(max) = dbo.fn_fish_viewer_json(@Fish);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    IF (SELECT COUNT(*) FROM OPENJSON(@before, '$.images')) = 2
       AND CAST(JSON_VALUE(@before, '$.images[0].fish_image_id') AS int) = @Img2
       AND JSON_VALUE(@before, '$.images[0].fish_image_juvenile') = 'true'
       AND CAST(JSON_VALUE(@before, '$.images[1].fish_image_id') AS int) = @Img1
       AND JSON_VALUE(@before, '$.images[1].fish_image_gender') = 'true'
       AND @before NOT LIKE '%fish_image_pic%'
       AND JSON_VALUE(@before, '$.has_document') = 'false'
       AND JSON_VALUE(@after, '$.has_document') = 'true'
       AND @after NOT LIKE '%fish_document_pic%'
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 3 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: images newest first without bytes; has_document follows fn_fish_document';
ELSE
    RAISERROR ('TEST 3 FAIL [%dms]: images or has_document are wrong', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestFishViewer3
GO

BEGIN TRAN TestFishViewer4
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @Fam uniqueidentifier = NEWID(), @Fish uniqueidentifier = NEWID();
    INSERT INTO dbo.fish_family (Family_id, Family_name, fid, created) VALUES (@Fam, N'__TEST_FAM_FV4__', -973, GETUTCDATE());
    INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, family_Id, water_type, fish_Type, fish_ability,
                          food_habitat, terrestrial_insects, crustaceans, terrestrial_animals, node_food_habitat,
                          created, stamp)
    VALUES (@Fish, N'__TEST_FISH_FV4__', N'Testus habitatus', @Fam, 5, 1, 2, 3, 4096, 4, 32, N'eats bugs',
            GETUTCDATE(), GETUTCDATE());
    -- TR_ins_Fish created the base (-1/-1) rule
    DECLARE @base uniqueidentifier = (SELECT TOP 1 id FROM dbo.fish_Rule WHERE fish_Id = @Fish AND periodStart = -1 AND periodEnd = -1);
    UPDATE dbo.fish_Rule SET habitat = 3, feedsOver = 6 WHERE id = @base;
    INSERT INTO dbo.real_interval (ri_parent_id, ri_type, ri_min, ri_low, ri_avg, ri_high, ri_max, ri_stamp) VALUES
      (@base, 17, 1, 10.5, 15, 20, 30, SYSUTCDATETIME()),   -- temperature
      (@base,  9, 5, 6.5, 7, 8.5, 9, SYSUTCDATETIME()),     -- pH
      (@base,  3, 2, NULL, NULL, NULL, 40, SYSUTCDATETIME());-- depth
    INSERT INTO dbo.fish_zoo (fish_id, fish_max_length, fish_avg_length, fish_max_weight, fish_avg_weight, Longevity,
                              natural_color, body, fin, shape, Counts, external_morphology, internal_morphology, stamp)
    VALUES (@Fish, 120.5, 60, 25, 4.25, 18, 65, N'long', N'two', N'torpedo', N'D XIII', N'ext', N'int', GETUTCDATE());

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_fish_viewer_json(@Fish);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    IF JSON_VALUE(@doc, '$.habitat.water_type') = '5' AND JSON_VALUE(@doc, '$.habitat.habitat') = '3'
       AND JSON_VALUE(@doc, '$.habitat.feedsOver') = '6' AND JSON_VALUE(@doc, '$.habitat.fish_Type') = '1'
       AND JSON_VALUE(@doc, '$.habitat.fish_ability') = '2'
       AND CAST(JSON_VALUE(@doc, '$.habitat.tmL') AS float) = 10.5 AND CAST(JSON_VALUE(@doc, '$.habitat.tmH') AS float) = 20
       AND CAST(JSON_VALUE(@doc, '$.habitat.phL') AS float) = 6.5  AND CAST(JSON_VALUE(@doc, '$.habitat.phH') AS float) = 8.5
       AND CAST(JSON_VALUE(@doc, '$.habitat.depthMin') AS float) = 2 AND CAST(JSON_VALUE(@doc, '$.habitat.depthMax') AS float) = 40
       AND JSON_PATH_EXISTS(@doc, '$.habitat.HardnessL') = 1
       AND CAST(JSON_VALUE(@doc, '$.zoo.fish_max_length') AS float) = 120.5
       AND CAST(JSON_VALUE(@doc, '$.zoo.fish_avg_weight') AS float) = 4.25
       AND JSON_VALUE(@doc, '$.zoo.Longevity') = '18' AND JSON_VALUE(@doc, '$.zoo.natural_color') = '65'
       AND JSON_VALUE(@doc, '$.zoo.Counts') = N'D XIII' AND JSON_VALUE(@doc, '$.zoo.internal_morphology') = N'int'
       AND JSON_VALUE(@doc, '$.food.food_habitat') = '3' AND JSON_VALUE(@doc, '$.food.terrestrial_insects') = '4096'
       AND JSON_VALUE(@doc, '$.food.crustaceans') = '4' AND JSON_VALUE(@doc, '$.food.terrestrial_animals') = '32'
       AND JSON_VALUE(@doc, '$.food.node_food_habitat') = N'eats bugs'
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 4 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 4 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: habitat, zoo and food carry the bitmasks and ranges';
ELSE
    RAISERROR ('TEST 4 FAIL [%dms]: habitat, zoo or food are wrong', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestFishViewer4
GO

BEGIN TRAN TestFishViewer5
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @Fam uniqueidentifier = NEWID(), @Fish uniqueidentifier = NEWID();
    INSERT INTO dbo.fish_family (Family_id, Family_name, fid, created) VALUES (@Fam, N'__TEST_FAM_FV5__', -974, GETUTCDATE());
    INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, family_Id, created, stamp)
    VALUES (@Fish, N'__TEST_FISH_FV5__', N'Testus spawnus', @Fam, GETUTCDATE(), GETUTCDATE());
    -- keep exactly one seasonal rule (TR_ins_Fish may have made one): 4..6
    DELETE FROM dbo.fish_Rule WHERE fish_Id = @Fish AND periodStart <> -1;
    DECLARE @season uniqueidentifier = NEWID();
    INSERT INTO dbo.fish_Rule (fish_Id, id, periodStart, periodEnd, habitat, spawnsOver, stamp)
    VALUES (@Fish, @season, 4, 6, 2, 3, SYSUTCDATETIME());
    INSERT INTO dbo.real_interval (ri_parent_id, ri_type, ri_min, ri_low, ri_avg, ri_high, ri_max, ri_stamp) VALUES
      (@season, 16, 4, 8, 10, 12, 18, SYSUTCDATETIME()),     -- spawning temperature
      (@season,  2, 0.5, NULL, NULL, NULL, 3, SYSUTCDATETIME()); -- spawning depth
    INSERT INTO dbo.fish_spawn (fish_id, fish_spawn_eggs_min, fish_spawn_eggs_max, fish_spawn_location,
                                fish_spawn_description, fish_spawn_age_male, fish_spawn_age_female)
    VALUES (@Fish, 1000, 5000, N'gravel bars', N'at night', 3, 4);

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_fish_viewer_json(@Fish);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    IF JSON_VALUE(@doc, '$.spawn.periodStart') = '4' AND JSON_VALUE(@doc, '$.spawn.periodEnd') = '6'
       AND JSON_VALUE(@doc, '$.spawn.habitat') = '2' AND JSON_VALUE(@doc, '$.spawn.spawnsOver') = '3'
       AND CAST(JSON_VALUE(@doc, '$.spawn.tmL') AS float) = 8 AND CAST(JSON_VALUE(@doc, '$.spawn.tmH') AS float) = 12
       AND CAST(JSON_VALUE(@doc, '$.spawn.fish_spawnDepth_min') AS float) = 0.5
       AND CAST(JSON_VALUE(@doc, '$.spawn.fish_spawnDepth_max') AS float) = 3
       AND JSON_VALUE(@doc, '$.spawn_detail.fish_spawn_age_male') = '3'
       AND JSON_VALUE(@doc, '$.spawn_detail.fish_spawn_age_female') = '4'
       AND JSON_VALUE(@doc, '$.spawn_detail.fish_spawn_eggs_min') = '1000'
       AND JSON_VALUE(@doc, '$.spawn_detail.fish_spawn_eggs_max') = '5000'
       AND JSON_VALUE(@doc, '$.spawn_detail.fish_spawn_description') = N'at night'
       AND JSON_VALUE(@doc, '$.spawn_detail.fish_spawn_location') = N'gravel bars'
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 5 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 5 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: spawn is the seasonal rule; spawn_detail is the fish_spawn row';
ELSE
    RAISERROR ('TEST 5 FAIL [%dms]: spawn or spawn_detail are wrong', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestFishViewer5
GO
