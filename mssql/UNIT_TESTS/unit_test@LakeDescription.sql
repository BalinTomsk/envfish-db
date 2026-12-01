SET QUOTED_IDENTIFIER ON
GO
PRINT 'Unit tests for native lake description save'
GO

BEGIN TRAN LakeDescription_Test1
DECLARE @test_name sysname=N'LakeDescription_Test1',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID(),@ok bit,@message nvarchar(255);
INSERT dbo.lake(lake_id,locType,lake_name,locked) VALUES(@lake,2,N'Before',1);
DECLARE @body nvarchar(max)=N'{"LakeName":"New name","Type":2,"Length":12,"NoFish":true,"Reviewed":true,"Description":"line1<br><br>line2","StateId":"state-x"}';

EXEC dbo.sp_lake_description_save @lake,@body,@ok OUTPUT,@message OUTPUT;
IF @ok=1 AND @message IS NULL AND EXISTS(SELECT 1 FROM dbo.lake WHERE lake_id=@lake AND lake_name=N'New name' AND length=12 AND reviewed=1 AND noFish=1 AND descript=N'line1<br><br>line2' AND state_id='state-x' AND locked=1) SET @pass=1;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 1 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: all description blocks retain typed fields';
ELSE RAISERROR('TEST 1 FAIL [%dms]: all description blocks retain typed fields',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakeDescription_Test1;
GO

BEGIN TRAN LakeDescription_Test2
DECLARE @test_name sysname=N'LakeDescription_Test2',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID(),@ok bit,@message nvarchar(255);
INSERT dbo.lake(lake_id,locType,lake_name,locked) VALUES(@lake,2,N'Before',1);
DECLARE @body nvarchar(max)=N'{"LakeName":"New name","Type":2,"Length":12,"NoFish":true,"Reviewed":true,"Description":"line1<br><br>line2","StateId":"state-x"}';
DECLARE @fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish); INSERT dbo.lake_fish(lake_id,fish_id,probability) VALUES(@lake,@fish,4); UPDATE dbo.lake SET isFish=0 WHERE lake_id=@lake;
EXEC dbo.sp_lake_description_save @lake,@body,@ok OUTPUT,@message OUTPUT;
IF @ok=1 AND EXISTS(SELECT 1 FROM dbo.lake WHERE lake_id=@lake AND noFish=0 AND isFish=0) SET @pass=1;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 2 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: assigned fish prevents No Fish regardless of cached flag';
ELSE RAISERROR('TEST 2 FAIL [%dms]: assigned fish prevents No Fish regardless of cached flag',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakeDescription_Test2;
GO

BEGIN TRAN LakeDescription_Test3
DECLARE @test_name sysname=N'LakeDescription_Test3',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID(),@ok bit,@message nvarchar(255);
INSERT dbo.lake(lake_id,locType,lake_name,locked) VALUES(@lake,2,N'Before',1);
DECLARE @body nvarchar(max)=N'{"LakeName":"New name","Type":2,"Length":12,"NoFish":true,"Reviewed":true,"Description":"line1<br><br>line2","StateId":"state-x"}';
SET @body=JSON_MODIFY(@body,'$.MLI','missing-station');
EXEC dbo.sp_lake_description_save @lake,@body,@ok OUTPUT,@message OUTPUT;
IF @ok=0 AND @message=N'Failed to save Block1a ' SET @pass=1;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 3 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: missing station reports Block1a for caller rollback';
ELSE RAISERROR('TEST 3 FAIL [%dms]: missing station reports Block1a for caller rollback',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakeDescription_Test3;
GO

BEGIN TRAN LakeDescription_Test4
DECLARE @test_name sysname=N'LakeDescription_Test4',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID(),@ok bit,@message nvarchar(255);
INSERT dbo.lake(lake_id,locType,lake_name,locked) VALUES(@lake,2,N'Before',1);
DECLARE @body nvarchar(max)=N'{"LakeName":"New name","Type":2,"Length":12,"NoFish":true,"Reviewed":true,"Description":"line1<br><br>line2","StateId":"state-x"}';
DECLARE @other uniqueidentifier=NEWID(),@secondary uniqueidentifier=NEWID(); INSERT dbo.lake(lake_id,locType,lake_name,secondary_id) VALUES(@other,1,N'Other',@secondary); SET @body=JSON_MODIFY(@body,'$.SecondaryGuid',CONVERT(varchar(36),@secondary));
EXEC dbo.sp_lake_description_save @lake,@body,@ok OUTPUT,@message OUTPUT;
IF @ok=1 AND @message=N'Sec. GUID was not saved: it is already used by another water body.' AND EXISTS(SELECT 1 FROM dbo.lake WHERE lake_id=@lake AND lake_name=N'New name' AND secondary_id IS NULL) SET @pass=1;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 4 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: duplicate secondary id retains other blocks and original id';
ELSE RAISERROR('TEST 4 FAIL [%dms]: duplicate secondary id retains other blocks and original id',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakeDescription_Test4;
GO

BEGIN TRAN LakeDescription_Test5
DECLARE @test_name sysname=N'LakeDescription_Test5',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID(),@ok bit,@message nvarchar(255);
INSERT dbo.lake(lake_id,locType,lake_name,locked) VALUES(@lake,2,N'Before',1);
DECLARE @body nvarchar(max)=N'{"LakeName":"New name","Type":2,"Length":12,"NoFish":true,"Reviewed":true,"Description":"line1<br><br>line2","StateId":"state-x"}';
IF COLUMNPROPERTY(OBJECT_ID('dbo.WaterStation'),'sid','IsIdentity')=1 EXEC(N'INSERT dbo.WaterStation(county,id,MLI,lat,lon,country,locDesc,locName,lakeName) VALUES('''',NEWID(),''ut-desc-a'',45,-80,''CA'',''test'',''test'',''test''),('''',NEWID(),''ut-desc-b'',45,-80,''CA'',''test'',''test'',''test'')'); ELSE EXEC(N'INSERT dbo.WaterStation(county,id,MLI,lat,lon,country,locDesc,locName,sid,lakeName) VALUES('''',NEWID(),''ut-desc-a'',45,-80,''CA'',''test'',''test'',-991,''test''),('''',NEWID(),''ut-desc-b'',45,-80,''CA'',''test'',''test'',-992,''test'')'); SET @body=JSON_MODIFY(@body,'$.MLI','ut-desc-a,,ut-desc-b');
EXEC dbo.sp_lake_description_save @lake,@body,@ok OUTPUT,@message OUTPUT;
IF @ok=1 AND (SELECT COUNT(*) FROM dbo.WaterStation WHERE MLI IN('ut-desc-a','ut-desc-b') AND lakeId=@lake)=2 SET @pass=1;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 5 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: station list assigns each entry without unlinking omitted stations';
ELSE RAISERROR('TEST 5 FAIL [%dms]: station list assigns each entry without unlinking omitted stations',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakeDescription_Test5;
GO

BEGIN TRAN LakeDescription_Test6
DECLARE @test_name sysname=N'LakeDescription_Test6',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID(),@ok bit,@message nvarchar(255);
INSERT dbo.lake(lake_id,locType,lake_name,locked) VALUES(@lake,2,N'Before',1);
DECLARE @body nvarchar(max)=N'{"LakeName":"New name","Type":2,"Length":12,"NoFish":true,"Reviewed":true,"Description":"line1<br><br>line2","StateId":"state-x"}';
UPDATE dbo.lake SET secondary_id=NEWID() WHERE lake_id=@lake; SET @body=JSON_MODIFY(@body,'$.AltName',NULL); SET @body=JSON_MODIFY(@body,'$.French','');
EXEC dbo.sp_lake_description_save @lake,@body,@ok OUTPUT,@message OUTPUT;
IF @ok=1 AND EXISTS(SELECT 1 FROM dbo.lake WHERE lake_id=@lake AND Alt_Name IS NULL AND french_name=N'' AND secondary_id IS NULL) SET @pass=1;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 6 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: null and empty strings remain distinct and secondary clears';
ELSE RAISERROR('TEST 6 FAIL [%dms]: null and empty strings remain distinct and secondary clears',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakeDescription_Test6;
GO

BEGIN TRAN LakeDescription_Test7
DECLARE @test_name sysname=N'LakeDescription_Test7',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID(),@ok bit,@message nvarchar(255);
INSERT dbo.lake(lake_id,locType,lake_name,locked) VALUES(@lake,2,N'Before',1);
DECLARE @body nvarchar(max)=N'{"LakeName":"New name","Type":2,"Length":12,"NoFish":true,"Reviewed":true,"Description":"line1<br><br>line2","StateId":"state-x"}';
SET @body=JSON_MODIFY(@body,'$.LakeName',REPLICATE(N'x',65));
EXEC dbo.sp_lake_description_save @lake,@body,@ok OUTPUT,@message OUTPUT;
IF @ok=0 AND @message=N'Failed to save Block1 ' AND EXISTS(SELECT 1 FROM dbo.lake WHERE lake_id=@lake AND lake_name=N'Before' AND length IS NULL) SET @pass=1;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 7 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: invalid name fails Block1 before remaining fields change';
ELSE RAISERROR('TEST 7 FAIL [%dms]: invalid name fails Block1 before remaining fields change',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakeDescription_Test7;
GO

BEGIN TRAN LakeDescription_Test8
DECLARE @test_name sysname=N'LakeDescription_Test8',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID(),@point uniqueidentifier=NEWID(),@secondary uniqueidentifier=NEWID(),@ok bit,@message nvarchar(255);
INSERT dbo.lake(lake_id,locType,lake_name,locked) VALUES(@lake,2,N'Before',1),(@point,1,N'Point',0);
DECLARE @body nvarchar(max)=(SELECT N'Linked' AS LakeName,2 AS Type,@point AS Source,@point AS Mouth,@secondary AS SecondaryGuid,
    CAST(0 AS bit) AS NoFish,CAST(0 AS bit) AS Isolated,CAST(0 AS bit) AS Prohibited,CAST(0 AS bit) AS Reviewed
    FOR JSON PATH,WITHOUT_ARRAY_WRAPPER);
-- sp_save_lake can return its legacy diagnostic row during linked-endpoint finalization.
DECLARE @errors TABLE(ErrorNumber int,ErrorSeverity int,ErrorState int,ErrorProcedure nvarchar(128),ErrorLine int,ErrorMessage nvarchar(4000));
INSERT @errors EXEC dbo.sp_lake_description_save @lake,@body,@ok OUTPUT,@message OUTPUT;
IF @ok=1 AND @message IS NULL AND EXISTS(SELECT 1 FROM dbo.lake WHERE lake_id=@lake AND source=@point AND mouth=@point AND secondary_id=@secondary AND locked=1) SET @pass=1;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 8 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: source mouth and secondary GUIDs retain original save semantics';
ELSE RAISERROR('TEST 8 FAIL [%dms]: source mouth and secondary GUIDs retain original save semantics',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakeDescription_Test8;
GO
