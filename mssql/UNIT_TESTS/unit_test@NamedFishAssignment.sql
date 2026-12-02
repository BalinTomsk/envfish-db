SET QUOTED_IDENTIFIER ON
GO
PRINT 'Unit tests for named fish assignment endpoint'
GO

BEGIN TRAN NamedFish_Test1
DECLARE @test_name sysname=N'NamedFish_Test1',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
EXEC sys.sp_executesql N'DECLARE @lake uniqueidentifier=NEWID(),@fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish WHERE sid IS NOT NULL); DECLARE @name nvarchar(256)=(SELECT fish_latin FROM dbo.fish WHERE fish_id=@fish); INSERT dbo.lake(lake_id,locType,lake_name,noFish) VALUES(@lake,1,N''ut-named-assign'',1); DECLARE @r TABLE(fish_id varchar(36),fish_name nvarchar(64),status varchar(10)); INSERT @r EXEC dbo.sp_lake_fish_assign_name @lake,@name,N'' source ''; IF EXISTS(SELECT 1 FROM @r WHERE fish_id=CONVERT(varchar(36),@fish) AND status=''added'') AND EXISTS(SELECT 1 FROM dbo.lake_fish WHERE lake_id=@lake AND fish_id=@fish AND link=N'' source '' AND probability=100 AND probability_source_type=0 AND status=0 AND method=N''wbAddFish'') AND EXISTS(SELECT 1 FROM dbo.lake WHERE lake_id=@lake AND isFish=1 AND noFish=0) SET @pass=1;',N'@pass bit OUTPUT',@pass OUTPUT;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 1 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: named assignment preserves evidence and trigger flags';
ELSE RAISERROR('TEST 1 FAIL [%dms]: named assignment preserves evidence and trigger flags',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN NamedFish_Test1;
GO

BEGIN TRAN NamedFish_Test2
DECLARE @test_name sysname=N'NamedFish_Test2',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
EXEC sys.sp_executesql N'DECLARE @lake uniqueidentifier=NEWID(),@fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish WHERE sid IS NOT NULL); DECLARE @name nvarchar(256)=(SELECT fish_latin FROM dbo.fish WHERE fish_id=@fish); INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@lake,1,N''ut-named-existing''); INSERT dbo.lake_fish(lake_id,fish_id,probability,link) VALUES(@lake,@fish,10,N''old''); DECLARE @r TABLE(fish_id varchar(36),fish_name nvarchar(64),status varchar(10)); INSERT @r EXEC dbo.sp_lake_fish_assign_name @lake,@name,N''new''; IF EXISTS(SELECT 1 FROM @r WHERE status=''exists'') AND (SELECT COUNT(*) FROM dbo.lake_fish WHERE lake_id=@lake AND fish_id=@fish)=1 AND EXISTS(SELECT 1 FROM dbo.lake_fish WHERE lake_id=@lake AND link=N''old'' AND probability=10) SET @pass=1;',N'@pass bit OUTPUT',@pass OUTPUT;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 2 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: all existing evidence blocks replacement';
ELSE RAISERROR('TEST 2 FAIL [%dms]: all existing evidence blocks replacement',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN NamedFish_Test2;
GO

BEGIN TRAN NamedFish_Test3
DECLARE @test_name sysname=N'NamedFish_Test3',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
EXEC sys.sp_executesql N'DECLARE @lake uniqueidentifier=NEWID(); INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@lake,1,N''ut-named-unknown''); DECLARE @r TABLE(fish_id varchar(36),fish_name nvarchar(64),status varchar(10)); INSERT @r EXEC dbo.sp_lake_fish_assign_name @lake,N''zzzx-unknown-unique-test-5522'',N''''; IF EXISTS(SELECT 1 FROM @r WHERE status=''notfound'' AND fish_id IS NULL) AND NOT EXISTS(SELECT 1 FROM dbo.lake_fish WHERE lake_id=@lake) SET @pass=1;',N'@pass bit OUTPUT',@pass OUTPUT;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 3 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: unknown species returns notfound without evidence';
ELSE RAISERROR('TEST 3 FAIL [%dms]: unknown species returns notfound without evidence',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN NamedFish_Test3;
GO
