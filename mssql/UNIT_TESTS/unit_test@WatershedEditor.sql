SET QUOTED_IDENTIFIER ON
GO
PRINT 'Unit tests for watershed editor identity view'
GO

BEGIN TRAN Watershed_Test1
DECLARE @test_name sysname=N'Watershed_Test1',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
EXEC sys.sp_executesql N'DECLARE @lake uniqueidentifier=NEWID(); INSERT dbo.vw_lake_identity(lake_id,lake_name,locType) VALUES(@lake,N''ut-watershed & raw'',32); IF EXISTS(SELECT 1 FROM dbo.lake WHERE lake_id=@lake AND lake_name=N''ut-watershed & raw'' AND locType=32) AND (SELECT COUNT(*) FROM dbo.Tributaries WHERE Main_Lake_id=@lake AND side IN(16,32))=2 SET @pass=1;',N'@pass bit OUTPUT',@pass OUTPUT;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 1 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: identity view creates raw name/type and both endpoint rows';
ELSE RAISERROR('TEST 1 FAIL [%dms]: identity view creates raw name/type and both endpoint rows',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN Watershed_Test1;
GO

BEGIN TRAN Watershed_Test2
DECLARE @test_name sysname=N'Watershed_Test2',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
EXEC sys.sp_executesql N'DECLARE @lake uniqueidentifier=NEWID(); INSERT dbo.lake(lake_id,lake_name,locType,stamp) VALUES(@lake,N''ut-watershed-latest'',1,''20990101''); IF (SELECT TOP 1 lake_id FROM dbo.vw_lake_identity ORDER BY stamp DESC)=@lake SET @pass=1;',N'@pass bit OUTPUT',@pass OUTPUT;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 2 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: last editor link uses lake stamp without joined-view stamp';
ELSE RAISERROR('TEST 2 FAIL [%dms]: last editor link uses lake stamp without joined-view stamp',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN Watershed_Test2;
GO
