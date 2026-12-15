SET QUOTED_IDENTIFIER ON
-- Includes cross-end zone membership, as in legacy LoadZoneFishIds.
GO
-- Callers: FishFind.Web LakeRegulationEditorCommands; each fixture rolls back locally.
PRINT 'Unit tests for native regulation editor contracts'
GO

BEGIN TRAN RegEditor_Test1
DECLARE @test_name sysname=N'RegEditor_Test1: explicit edits retain ID while changing identity';
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @lake uniqueidentifier=NEWID();
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@lake,1,N'ut-reg-edit');
INSERT dbo.regulations(country,state,Lake_id,reg_year,regulations_part,regulations_text)
VALUES('US','ZZ',@lake,2025,N'old',N'old');
DECLARE @id int=SCOPE_IDENTITY();
DECLARE @body nvarchar(max)=N'{"state":"ZZ","year":2026,"part":"new","sport":3,"text":"edited"}';
DECLARE @r TABLE(results nvarchar(max));
INSERT @r EXEC dbo.sp_regulation_upsert @body,@edit_id=@id,@editor=1;
IF EXISTS(SELECT 1 FROM dbo.regulations WHERE id=@id AND country='US' AND Lake_id IS NULL AND reg_year=2026 AND regulations_part=N'new' AND regulations_sport=3 AND regulations_text=N'edited') AND (SELECT COUNT(*) FROM dbo.regulations WHERE state='ZZ' AND regulations_part=N'new' AND reg_year=2026)=1 SET @pass=1;

END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 1 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: explicit edits retain ID while changing identity';
ELSE RAISERROR('TEST 1 FAIL [%dms]: explicit edits retain ID while changing identity',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegEditor_Test1;
GO

BEGIN TRAN RegEditor_Test2
DECLARE @test_name sysname=N'RegEditor_Test2: editor add reuses the legacy identity';
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @lake uniqueidentifier=NEWID();
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@lake,1,N'ut-reg-upsert');
INSERT dbo.regulations(country,state,Lake_id,reg_year) VALUES('US','ZZ',@lake,2026);
DECLARE @id int=SCOPE_IDENTITY();
DECLARE @body nvarchar(max)=N'{"state":"ZZ","year":2026,"lakeId":"'+CONVERT(nvarchar(36),@lake)+N'","sport":7}';
DECLARE @r TABLE(results nvarchar(max));
INSERT @r EXEC dbo.sp_regulation_upsert @body,@editor=1;
IF (SELECT COUNT(*) FROM dbo.regulations WHERE Lake_id=@lake)=1 AND EXISTS(SELECT 1 FROM dbo.regulations WHERE id=@id AND country='US' AND regulations_sport=7) AND EXISTS(SELECT 1 FROM @r WHERE JSON_VALUE(results,'$.action')='updated') SET @pass=1;

END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 2 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: editor add reuses the legacy identity';
ELSE RAISERROR('TEST 2 FAIL [%dms]: editor add reuses the legacy identity',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegEditor_Test2;
GO

BEGIN TRAN RegEditor_Test3
DECLARE @test_name sysname=N'RegEditor_Test3: editor saves notes longer than JSON_VALUE limits';
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @notes nvarchar(max)=REPLICATE(CAST(N'x' AS nvarchar(max)),5000);
DECLARE @body nvarchar(max)=N'{"state":"ZZ","year":2998,"part":"ut-long","text":"'+@notes+N'"}';
DECLARE @r TABLE(results nvarchar(max));
INSERT @r EXEC dbo.sp_regulation_upsert @body,@editor=1;
IF EXISTS(SELECT 1 FROM dbo.regulations WHERE id=(SELECT TRY_CONVERT(int,JSON_VALUE(results,'$.id')) FROM @r) AND regulations_text=@notes) SET @pass=1;

END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 3 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: editor saves notes longer than JSON_VALUE limits';
ELSE RAISERROR('TEST 3 FAIL [%dms]: editor saves notes longer than JSON_VALUE limits',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegEditor_Test3;
GO

BEGIN TRAN RegEditor_Test4
DECLARE @test_name sysname=N'RegEditor_Test4: clone copies eligible rules and skips missing fish';
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @source uniqueidentifier=NEWID(),@target uniqueidentifier=NEWID(),@chain uniqueidentifier=NEWID();
DECLARE @f1 uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);
DECLARE @f2 uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish WHERE fish_id<>@f1 ORDER BY fish_id);
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@source,1,N'ut-reg-source'),(@target,1,N'ut-reg-target');
INSERT dbo.lake_fish(lake_id,fish_id,created,probability) VALUES(@target,@f1,GETUTCDATE(),0);
INSERT dbo.regulations(state,Lake_id,fish_id,reg_year,chain,regulations_part,regulations_sport,method_flags,day_flags,regulations_date_start)
VALUES('ZZ',@source,NULL,2998,NULL,N'all',2,8,6,NULL),('ZZ',@source,@f1,2998,@chain,N'fish',4,3,4,'2998-04-01'),('ZZ',@source,@f2,2998,NULL,N'skip',6,1,2,NULL);
DECLARE @copied int,@skipped int;
EXEC dbo.sp_regulation_clone @source,@target,@copied OUTPUT,@skipped OUTPUT;
IF @copied=2 AND @skipped=1 AND (SELECT COUNT(*) FROM dbo.regulations WHERE Lake_id=@target)=2 AND EXISTS(SELECT 1 FROM dbo.regulations WHERE Lake_id=@target AND fish_id=@f1 AND chain=@chain AND regulations_sport=4 AND method_flags=3 AND day_flags=4 AND regulations_date_start='2998-04-01') SET @pass=1;

END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 4 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: clone copies eligible rules and skips missing fish';
ELSE RAISERROR('TEST 4 FAIL [%dms]: clone copies eligible rules and skips missing fish',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegEditor_Test4;
GO

BEGIN TRAN RegEditor_Test5
DECLARE @test_name sysname=N'RegEditor_Test5: clone is idempotent and excludes inherited rules';
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @source uniqueidentifier=NEWID(),@target uniqueidentifier=NEWID();
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@source,1,N'ut-reg-source'),(@target,1,N'ut-reg-target');
INSERT dbo.regulations(state,Lake_id,reg_year,regulations_part) VALUES('ZZ',@source,2998,N'own'),('ZZ',NULL,2998,N'inherited');
DECLARE @copied int,@skipped int;
EXEC dbo.sp_regulation_clone @source,@target,@copied OUTPUT,@skipped OUTPUT;
EXEC dbo.sp_regulation_clone @source,@target,@copied OUTPUT,@skipped OUTPUT;
IF @copied=0 AND @skipped=0 AND (SELECT COUNT(*) FROM dbo.regulations WHERE Lake_id=@target)=1 AND NOT EXISTS(SELECT 1 FROM dbo.regulations WHERE Lake_id=@target AND regulations_part=N'inherited') SET @pass=1;

END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 5 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: clone is idempotent and excludes inherited rules';
ELSE RAISERROR('TEST 5 FAIL [%dms]: clone is idempotent and excludes inherited rules',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegEditor_Test5;
GO

BEGIN TRAN RegEditor_Test6
DECLARE @test_name sysname=N'RegEditor_Test6: delete removes only the selected inherited rule';
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

INSERT dbo.regulations(state,reg_year,regulations_part) VALUES('ZZ',2998,N'delete'),('ZZ',2998,N'keep');
DECLARE @id int=(SELECT id FROM dbo.regulations WHERE state='ZZ' AND reg_year=2998 AND regulations_part=N'delete');
EXEC dbo.sp_regulation_delete @id;
EXEC dbo.sp_regulation_delete @id;
IF NOT EXISTS(SELECT 1 FROM dbo.regulations WHERE id=@id) AND EXISTS(SELECT 1 FROM dbo.regulations WHERE state='ZZ' AND reg_year=2998 AND regulations_part=N'keep') SET @pass=1;

END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 6 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: delete removes only the selected inherited rule';
ELSE RAISERROR('TEST 6 FAIL [%dms]: delete removes only the selected inherited rule',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegEditor_Test6;
GO
BEGIN TRAN RegEditor_Test7
DECLARE @test_name sysname=N'RegEditor_Test7: both source and mouth zones supply fish';
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID(),@other uniqueidentifier=NEWID();
DECLARE @fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@lake,1,N'ut-reg-zones'),(@other,1,N'ut-reg-cross-zone');
-- zones are per province/state, so both water bodies sit in the same province X1
UPDATE dbo.Tributaries SET State='X1', zone=CASE WHEN side=16 THEN 990001 ELSE 990002 END WHERE Main_Lake_id=@lake AND side IN(16,32);
UPDATE dbo.Tributaries SET State='X1', zone=990002 WHERE Main_Lake_id=@other AND side=16;
INSERT dbo.lake_fish(lake_id,fish_id,created,probability) VALUES(@other,@fish,GETUTCDATE(),0);
EXEC sys.sp_executesql N'IF EXISTS(SELECT 1 FROM dbo.fn_regulation_editor_fish(@lake,1) WHERE fish_id=@fish) AND NOT EXISTS(SELECT 1 FROM dbo.fn_regulation_editor_fish(@lake,0) WHERE fish_id=@fish) SET @pass=1;',
N'@lake uniqueidentifier,@fish uniqueidentifier,@pass bit OUTPUT',@lake,@fish,@pass OUTPUT;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 7 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: source and mouth zones share their species';
ELSE RAISERROR('TEST 7 FAIL [%dms]: source and mouth zones must share their species',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegEditor_Test7;
GO
BEGIN TRAN RegEditor_Test8
DECLARE @test_name sysname=N'RegEditor_Test8: overflowing editor size fails without a write';
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @body nvarchar(max)=N'{"state":"ZZ","year":2998,"part":"ut-overflow","minLengthCm":99999}';
DECLARE @r TABLE(results nvarchar(max));
BEGIN TRY
    INSERT @r EXEC dbo.sp_regulation_upsert @body,@editor=1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER()=8115 AND NOT EXISTS
       (SELECT 1 FROM dbo.regulations WHERE state='ZZ' AND reg_year=2998 AND regulations_part=N'ut-overflow')
        SET @pass=1;
END CATCH;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 8 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: overflowing editor size cannot silently become NULL';
ELSE RAISERROR('TEST 8 FAIL [%dms]: overflowing editor size must fail without a write',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegEditor_Test8;
GO
