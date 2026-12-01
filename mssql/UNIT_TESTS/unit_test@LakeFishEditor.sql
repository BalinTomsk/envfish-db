SET QUOTED_IDENTIFIER ON
GO
PRINT 'Unit tests for native lake fish assignment editor'
GO

BEGIN TRAN LakeFishEditor_Test1
DECLARE @test_name sysname=N'LakeFishEditor_Test1',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
EXEC sys.sp_executesql N'IF COLUMNPROPERTY(OBJECT_ID(''dbo.lake_fish''),''sid'',''IsIdentity'')=1 AND IDENT_SEED(''dbo.lake_fish'')=1 AND IDENT_INCR(''dbo.lake_fish'')=1 SET @pass=1;',N'@pass bit OUTPUT',@pass OUTPUT;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 1 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: assignment SID matches deployed identity schema';
ELSE RAISERROR('TEST 1 FAIL [%dms]: assignment SID matches deployed identity schema',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakeFishEditor_Test1;
GO

BEGIN TRAN LakeFishEditor_Test2
DECLARE @test_name sysname=N'LakeFishEditor_Test2',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
EXEC sys.sp_executesql N'DECLARE @lake uniqueidentifier=NEWID(),@fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish WHERE sid IS NOT NULL),@row int;
INSERT dbo.lake(lake_id,locType,lake_name,noFish) VALUES(@lake,1,N''ut-assignment'',1);
IF NOT EXISTS(SELECT 1 FROM dbo.fish_zoo WHERE fish_id=@fish)INSERT dbo.fish_zoo(fish_id) VALUES(@fish);
INSERT dbo.vw_lake_fish_assignment(lake_id,fish_id,link,probability,probability_source_type,status) VALUES(@lake,@fish,N'' proof '',100,0,2); SET @row=CONVERT(int,SCOPE_IDENTITY()); DECLARE @doc xml=dbo.fn_lake_fish(@lake); IF @row>0 AND @doc.exist(''//fish[@sid=sql:variable("@row")]'')=1 AND EXISTS(SELECT 1 FROM dbo.lake WHERE lake_id=@lake AND isFish=1 AND noFish=0) SET @pass=1;',N'@pass bit OUTPUT',@pass OUTPUT;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 2 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: view inserts generate a visible row and trigger fish flags';
ELSE RAISERROR('TEST 2 FAIL [%dms]: view inserts generate a visible row and trigger fish flags',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakeFishEditor_Test2;
GO

BEGIN TRAN LakeFishEditor_Test3
DECLARE @test_name sysname=N'LakeFishEditor_Test3',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
EXEC sys.sp_executesql N'DECLARE @lake uniqueidentifier=NEWID(),@fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish WHERE sid IS NOT NULL),@row int;
INSERT dbo.lake(lake_id,locType,lake_name,noFish) VALUES(@lake,1,N''ut-assignment'',1);
IF NOT EXISTS(SELECT 1 FROM dbo.fish_zoo WHERE fish_id=@fish)INSERT dbo.fish_zoo(fish_id) VALUES(@fish);
INSERT dbo.vw_lake_fish_assignment(lake_id,fish_id,created,link,probability) VALUES(@lake,@fish,''2020-01-01'',N''older'',80),(@lake,@fish,''2021-01-01'',N''newer'',65); SELECT TOP 1 @row=sid FROM dbo.vw_lake_fish_assignment WHERE lake_id=@lake AND fish_id=@fish ORDER BY created DESC; UPDATE dbo.vw_lake_fish_assignment SET link=N''replaced'',probability=100,probability_source_type=0,last_catch=NULL,status=16 WHERE sid=@row; IF (SELECT COUNT(*) FROM dbo.lake_fish WHERE lake_id=@lake AND fish_id=@fish)=2 AND EXISTS(SELECT 1 FROM dbo.lake_fish WHERE lake_id=@lake AND link=N''older'' AND probability=80) AND EXISTS(SELECT 1 FROM dbo.lake_fish WHERE sid=@row AND link=N''replaced'' AND status=16) SET @pass=1;',N'@pass bit OUTPUT',@pass OUTPUT;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 3 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: view preserves newest-row replacement without changing older evidence';
ELSE RAISERROR('TEST 3 FAIL [%dms]: view preserves newest-row replacement without changing older evidence',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakeFishEditor_Test3;
GO

BEGIN TRAN LakeFishEditor_Test4
DECLARE @test_name sysname=N'LakeFishEditor_Test4',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
EXEC sys.sp_executesql N'DECLARE @lake uniqueidentifier=NEWID(),@fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish WHERE sid IS NOT NULL),@row int;
INSERT dbo.lake(lake_id,locType,lake_name,noFish) VALUES(@lake,1,N''ut-assignment'',1);
IF NOT EXISTS(SELECT 1 FROM dbo.fish_zoo WHERE fish_id=@fish)INSERT dbo.fish_zoo(fish_id) VALUES(@fish);
INSERT dbo.vw_lake_fish_assignment(lake_id,fish_id,probability) VALUES(@lake,@fish,100); SET @row=CONVERT(int,SCOPE_IDENTITY()); DELETE dbo.vw_lake_fish_assignment WHERE lake_id=NEWID() AND sid=@row; IF @@ROWCOUNT<>0 THROW 50001,''wrong owner deleted'',1; DELETE dbo.vw_lake_fish_assignment WHERE lake_id=@lake AND sid=@row; IF @@ROWCOUNT=1 AND EXISTS(SELECT 1 FROM dbo.lake WHERE lake_id=@lake AND isFish=0 AND noFish=0) SET @pass=1;',N'@pass bit OUTPUT',@pass OUTPUT;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 4 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: owned view deletion retains other resources and trigger semantics';
ELSE RAISERROR('TEST 4 FAIL [%dms]: owned view deletion retains other resources and trigger semantics',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakeFishEditor_Test4;
GO

BEGIN TRAN LakeFishEditor_Test5
DECLARE @test_name sysname=N'LakeFishEditor_Test5',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
EXEC sys.sp_executesql N'DECLARE @lake uniqueidentifier=NEWID(),@fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish WHERE sid IS NOT NULL),@row int;
INSERT dbo.lake(lake_id,locType,lake_name,noFish) VALUES(@lake,1,N''ut-assignment'',1);
IF NOT EXISTS(SELECT 1 FROM dbo.fish_zoo WHERE fish_id=@fish)INSERT dbo.fish_zoo(fish_id) VALUES(@fish);
INSERT dbo.vw_lake_fish_assignment(lake_id,fish_id,created,link,probability) VALUES(@lake,@fish,''9998-01-01'',N'' raw link '',100); IF (SELECT TOP 1 link FROM dbo.vw_lake_fish_assignment ORDER BY created DESC)=N'' raw link '' SET @pass=1;',N'@pass bit OUTPUT',@pass OUTPUT;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 5 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: history query preserves global latest raw link';
ELSE RAISERROR('TEST 5 FAIL [%dms]: history query preserves global latest raw link',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakeFishEditor_Test5;
GO

BEGIN TRAN LakeFishEditor_Test6
DECLARE @test_name sysname=N'LakeFishEditor_Test6',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
EXEC sys.sp_executesql N'DECLARE @lake uniqueidentifier=NEWID(),@fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish WHERE sid IS NOT NULL),@row int;
INSERT dbo.lake(lake_id,locType,lake_name,noFish) VALUES(@lake,1,N''ut-assignment'',1);
IF NOT EXISTS(SELECT 1 FROM dbo.fish_zoo WHERE fish_id=@fish)INSERT dbo.fish_zoo(fish_id) VALUES(@fish);
DECLARE @fishSid int=(SELECT sid FROM dbo.fish WHERE fish_id=@fish); EXEC dbo.spAddFish @lake,@fishSid,N''proof'',2,2,N''method''; EXEC dbo.spAddFish @lake,@fishSid,N''overwrite'',0,16,N''replace''; IF (SELECT COUNT(*) FROM dbo.vw_lake_fish_assignment WHERE lake_id=@lake AND fish_id=@fish)=1 AND EXISTS(SELECT 1 FROM dbo.vw_lake_fish_assignment WHERE lake_id=@lake AND fish_id=@fish AND link=N''proof'' AND method=N''method'' AND probability=65 AND status=2 AND last_catch IS NULL AND sid>0) SET @pass=1;',N'@pass bit OUTPUT',@pass OUTPUT;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 6 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: suggestion procedure keeps method and existing assignment unchanged';
ELSE RAISERROR('TEST 6 FAIL [%dms]: suggestion procedure keeps method and existing assignment unchanged',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakeFishEditor_Test6;
GO
