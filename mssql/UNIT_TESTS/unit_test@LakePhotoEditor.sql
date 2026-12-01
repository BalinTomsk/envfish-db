SET QUOTED_IDENTIFIER ON
GO
PRINT 'Unit tests for native lake photo editor view'
GO

BEGIN TRAN LakePhotoEditor_Test1
DECLARE @test_name sysname=N'LakePhotoEditor_Test1',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @a uniqueidentifier=NEWID(),@b uniqueidentifier=NEWID(),@image int;
INSERT dbo.lake_image(lake_image_ownerid,lake_image_pic,lake_image_source,lake_image_author,lake_image_link,lake_image_hash,lake_image_stamp)
VALUES(@a,0xFFD801,N' source ',N'author',N'link',CONVERT(varbinary(16),NEWID()),'2026-01-01');
SET @image=SCOPE_IDENTITY();
INSERT dbo.lake_image(lake_image_ownerid,lake_image_pic,lake_image_source,lake_image_author,lake_image_link,lake_image_hash,lake_image_stamp)
VALUES(@a,0xFFD802,N'',N'',N'',CONVERT(varbinary(16),NEWID()),'2026-01-02'),(@b,0xFFD803,N'',N'',N'',CONVERT(varbinary(16),NEWID()),'2026-01-03');
EXEC sys.sp_executesql N'IF (SELECT COUNT(*) FROM dbo.vw_lake_image WHERE lake_image_ownerid=@a)=2 AND EXISTS(SELECT 1 FROM dbo.vw_lake_image WHERE lake_image_id=@image AND lake_image_pic=0xFFD801 AND lake_image_source=N'' source '' AND lake_image_stamp=''2026-01-01'') SET @pass=1;',N'@a uniqueidentifier,@b uniqueidentifier,@image int,@pass bit OUTPUT',@a,@b,@image,@pass OUTPUT;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 1 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: photo gallery exposes owner bytes and metadata';
ELSE RAISERROR('TEST 1 FAIL [%dms]: photo gallery exposes owner bytes and metadata',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakePhotoEditor_Test1;
GO

BEGIN TRAN LakePhotoEditor_Test2
DECLARE @test_name sysname=N'LakePhotoEditor_Test2',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @a uniqueidentifier=NEWID(),@b uniqueidentifier=NEWID(),@image int;
INSERT dbo.lake_image(lake_image_ownerid,lake_image_pic,lake_image_source,lake_image_author,lake_image_link,lake_image_hash,lake_image_stamp)
VALUES(@a,0xFFD801,N' source ',N'author',N'link',CONVERT(varbinary(16),NEWID()),'2026-01-01');
SET @image=SCOPE_IDENTITY();
INSERT dbo.lake_image(lake_image_ownerid,lake_image_pic,lake_image_source,lake_image_author,lake_image_link,lake_image_hash,lake_image_stamp)
VALUES(@a,0xFFD802,N'',N'',N'',CONVERT(varbinary(16),NEWID()),'2026-01-02'),(@b,0xFFD803,N'',N'',N'',CONVERT(varbinary(16),NEWID()),'2026-01-03');
EXEC sys.sp_executesql N'IF NOT EXISTS(SELECT 1 FROM dbo.vw_lake_image WHERE lake_image_ownerid=@b AND lake_image_id=@image) SET @pass=1;',N'@a uniqueidentifier,@b uniqueidentifier,@image int,@pass bit OUTPUT',@a,@b,@image,@pass OUTPUT;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 2 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: owner filter excludes another water body';
ELSE RAISERROR('TEST 2 FAIL [%dms]: owner filter excludes another water body',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakePhotoEditor_Test2;
GO

BEGIN TRAN LakePhotoEditor_Test3
DECLARE @test_name sysname=N'LakePhotoEditor_Test3',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @a uniqueidentifier=NEWID(),@b uniqueidentifier=NEWID(),@image int;
INSERT dbo.lake_image(lake_image_ownerid,lake_image_pic,lake_image_source,lake_image_author,lake_image_link,lake_image_hash,lake_image_stamp)
VALUES(@a,0xFFD801,N' source ',N'author',N'link',CONVERT(varbinary(16),NEWID()),'2026-01-01');
SET @image=SCOPE_IDENTITY();
INSERT dbo.lake_image(lake_image_ownerid,lake_image_pic,lake_image_source,lake_image_author,lake_image_link,lake_image_hash,lake_image_stamp)
VALUES(@a,0xFFD802,N'',N'',N'',CONVERT(varbinary(16),NEWID()),'2026-01-02'),(@b,0xFFD803,N'',N'',N'',CONVERT(varbinary(16),NEWID()),'2026-01-03');
EXEC sys.sp_executesql N'DELETE dbo.vw_lake_image WHERE lake_image_id=@image AND lake_image_ownerid=@b; IF @@ROWCOUNT=0 AND EXISTS(SELECT 1 FROM dbo.lake_image WHERE lake_image_id=@image) SET @pass=1;',N'@a uniqueidentifier,@b uniqueidentifier,@image int,@pass bit OUTPUT',@a,@b,@image,@pass OUTPUT;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 3 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: wrong-owner deletion retains the photo';
ELSE RAISERROR('TEST 3 FAIL [%dms]: wrong-owner deletion retains the photo',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakePhotoEditor_Test3;
GO

BEGIN TRAN LakePhotoEditor_Test4
DECLARE @test_name sysname=N'LakePhotoEditor_Test4',@tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @a uniqueidentifier=NEWID(),@b uniqueidentifier=NEWID(),@image int;
INSERT dbo.lake_image(lake_image_ownerid,lake_image_pic,lake_image_source,lake_image_author,lake_image_link,lake_image_hash,lake_image_stamp)
VALUES(@a,0xFFD801,N' source ',N'author',N'link',CONVERT(varbinary(16),NEWID()),'2026-01-01');
SET @image=SCOPE_IDENTITY();
INSERT dbo.lake_image(lake_image_ownerid,lake_image_pic,lake_image_source,lake_image_author,lake_image_link,lake_image_hash,lake_image_stamp)
VALUES(@a,0xFFD802,N'',N'',N'',CONVERT(varbinary(16),NEWID()),'2026-01-02'),(@b,0xFFD803,N'',N'',N'',CONVERT(varbinary(16),NEWID()),'2026-01-03');
EXEC sys.sp_executesql N'DELETE dbo.vw_lake_image WHERE lake_image_id=@image AND lake_image_ownerid=@a; IF @@ROWCOUNT=1 AND NOT EXISTS(SELECT 1 FROM dbo.lake_image WHERE lake_image_id=@image) AND (SELECT COUNT(*) FROM dbo.lake_image WHERE lake_image_ownerid=@a)=1 SET @pass=1;',N'@a uniqueidentifier,@b uniqueidentifier,@image int,@pass bit OUTPUT',@a,@b,@image,@pass OUTPUT;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 4 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: owned deletion removes only selected image';
ELSE RAISERROR('TEST 4 FAIL [%dms]: owned deletion removes only selected image',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN LakePhotoEditor_Test4;
GO
