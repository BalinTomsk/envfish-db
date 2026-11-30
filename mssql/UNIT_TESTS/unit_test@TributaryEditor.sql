SET QUOTED_IDENTIFIER ON
GO
PRINT 'Unit tests for native tributary editor contracts'
GO

BEGIN TRAN TribEditor_Test1
DECLARE @test_name sysname=N'TribEditor_Test1: inflow preserves forward coordinates and elevation';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @main uniqueidentifier=NEWID(),@point uniqueidentifier=NEWID(),@row int;
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@main,2,N'ut-main'),(@point,1,N'ut-point');
EXEC @row=dbo.sp_tributary_editor_add @main,@point,4,45.25,-80.5,321;
IF EXISTS(SELECT 1 FROM dbo.Tributaries WHERE id=@row AND Main_Lake_id=@main AND Lake_id=@point AND side=4 AND lat=45.25 AND lon=-80.5 AND elevation=321)
AND (SELECT COUNT(*) FROM dbo.Tributaries WHERE Main_Lake_id=@point AND Lake_id=@main AND side=4 AND lat=45.25 AND lon=-80.5)=1 SET @pass=1;

END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 1 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: inflow preserves forward coordinates and elevation';
ELSE RAISERROR('TEST 1 FAIL [%dms]: inflow preserves forward coordinates and elevation',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN TribEditor_Test1;
GO

BEGIN TRAN TribEditor_Test2
DECLARE @test_name sysname=N'TribEditor_Test2: through retains trigger updates and both reciprocal rows';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @main uniqueidentifier=NEWID(),@point uniqueidentifier=NEWID(),@row int;
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@main,2,N'ut-main'),(@point,1,N'ut-point');
DECLARE @source int=(SELECT id FROM dbo.Tributaries WHERE Main_Lake_id=@point AND side=16);
DECLARE @mouth int=(SELECT id FROM dbo.Tributaries WHERE Main_Lake_id=@point AND side=32);
EXEC @row=dbo.sp_tributary_editor_add @main,@point,2,NULL,NULL,NULL;
IF (SELECT COUNT(*) FROM dbo.Tributaries WHERE Main_Lake_id=@point AND Lake_id=@main AND side IN(4,8))=2
AND (SELECT COUNT(*) FROM dbo.Tributaries WHERE id IN(@source,@mouth) AND Lake_id=@main)=2
AND EXISTS(SELECT 1 FROM dbo.Tributaries WHERE id=@row AND side=2) SET @pass=1;

END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 2 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: through retains trigger updates and both reciprocal rows';
ELSE RAISERROR('TEST 2 FAIL [%dms]: through retains trigger updates and both reciprocal rows',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN TribEditor_Test2;
GO

BEGIN TRAN TribEditor_Test3
DECLARE @test_name sysname=N'TribEditor_Test3: link retains the original two forward rows';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @main uniqueidentifier=NEWID(),@point uniqueidentifier=NEWID(),@row int;
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@main,2,N'ut-main'),(@point,1,N'ut-point');
EXEC @row=dbo.sp_tributary_editor_add @main,@point,1,45,-80,123;
IF (SELECT COUNT(*) FROM dbo.Tributaries WHERE Main_Lake_id=@main AND Lake_id=@point AND side=1)=2
AND EXISTS(SELECT 1 FROM dbo.Tributaries WHERE id=@row AND elevation=123)
AND NOT EXISTS(SELECT 1 FROM dbo.Tributaries WHERE Main_Lake_id=@point AND Lake_id=@main AND side<=8) SET @pass=1;

END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 3 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: link retains the original two forward rows';
ELSE RAISERROR('TEST 3 FAIL [%dms]: link retains the original two forward rows',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN TribEditor_Test3;
GO

BEGIN TRAN TribEditor_Test4
DECLARE @test_name sysname=N'TribEditor_Test4: joined and flowing targets do not invent reciprocal rows';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @main uniqueidentifier=NEWID(),@point uniqueidentifier=NEWID(),@row int;
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@main,2,N'ut-main'),(@point,2,N'ut-river');
EXEC @row=dbo.sp_tributary_editor_add @main,@point,64,NULL,NULL,NULL;
EXEC @row=dbo.sp_tributary_editor_add @main,@point,4,NULL,NULL,NULL;
IF (SELECT COUNT(*) FROM dbo.Tributaries WHERE Main_Lake_id=@main AND Lake_id=@point AND side IN(4,64))=2
AND NOT EXISTS(SELECT 1 FROM dbo.Tributaries WHERE Main_Lake_id=@point AND Lake_id=@main) SET @pass=1;

END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 4 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: joined and flowing targets do not invent reciprocal rows';
ELSE RAISERROR('TEST 4 FAIL [%dms]: joined and flowing targets do not invent reciprocal rows',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN TribEditor_Test4;
GO

BEGIN TRAN TribEditor_Test5
DECLARE @test_name sysname=N'TribEditor_Test5: delete removes only the selected visible row';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @main uniqueidentifier=NEWID(),@point uniqueidentifier=NEWID(),@row int,@deleted int;
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@main,2,N'ut-main'),(@point,1,N'ut-point');
INSERT dbo.Tributaries(Main_Lake_id,Lake_id,side) VALUES(@main,@point,4);
SET @row=SCOPE_IDENTITY();
INSERT dbo.Tributaries(Main_Lake_id,Lake_id,side) VALUES(@point,@main,8);
EXEC @deleted=dbo.sp_tributary_editor_delete @point,@row;
IF @deleted=1 AND NOT EXISTS(SELECT 1 FROM dbo.Tributaries WHERE id=@row)
AND EXISTS(SELECT 1 FROM dbo.Tributaries WHERE Main_Lake_id=@point AND Lake_id=@main AND side=8) SET @pass=1;

END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 5 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: delete removes only the selected visible row';
ELSE RAISERROR('TEST 5 FAIL [%dms]: delete removes only the selected visible row',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN TribEditor_Test5;
GO

BEGIN TRAN TribEditor_Test6
DECLARE @test_name sysname=N'TribEditor_Test6: delete guards endpoints joined and unrelated rows';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @main uniqueidentifier=NEWID(),@point uniqueidentifier=NEWID(),@other uniqueidentifier=NEWID();
DECLARE @row int,@source int,@joined int,@a int,@b int,@c int;
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@main,2,N'ut-main'),(@point,1,N'ut-point'),(@other,1,N'ut-other');
SET @source=(SELECT id FROM dbo.Tributaries WHERE Main_Lake_id=@main AND side=16);
INSERT dbo.Tributaries(Main_Lake_id,Lake_id,side) VALUES(@main,@point,64);
SET @joined=SCOPE_IDENTITY();
INSERT dbo.Tributaries(Main_Lake_id,Lake_id,side) VALUES(@point,@other,4);
SET @row=SCOPE_IDENTITY();
EXEC @a=dbo.sp_tributary_editor_delete @main,@source;
EXEC @b=dbo.sp_tributary_editor_delete @main,@joined;
EXEC @c=dbo.sp_tributary_editor_delete @main,@row;
IF @a=0 AND @b=0 AND @c=0 AND (SELECT COUNT(*) FROM dbo.Tributaries WHERE id IN(@source,@joined,@row))=3 SET @pass=1;

END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 6 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: delete guards endpoints joined and unrelated rows';
ELSE RAISERROR('TEST 6 FAIL [%dms]: delete guards endpoints joined and unrelated rows',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN TribEditor_Test6;
GO

BEGIN TRAN TribEditor_Test7
DECLARE @test_name sysname=N'TribEditor_Test7: reciprocal failure rolls back the forward row and trigger effects';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @main uniqueidentifier=NEWID(),@point uniqueidentifier=NEWID(),@row int,@failed bit=0;
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@main,2,N'ut-main'),(@point,1,N'ut-point');
ALTER TABLE dbo.Tributaries WITH NOCHECK ADD CONSTRAINT CH_ut_tributary_reciprocal CHECK(side<>4);
BEGIN TRY
    EXEC @row=dbo.sp_tributary_editor_add @main,@point,2,NULL,NULL,NULL;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER()=51001 SET @failed=1;
END CATCH;
IF @failed=1 AND XACT_STATE()=1 AND @@TRANCOUNT=1
AND NOT EXISTS(SELECT 1 FROM dbo.Tributaries WHERE Main_Lake_id=@main AND Lake_id=@point)
AND NOT EXISTS(SELECT 1 FROM dbo.Tributaries WHERE Main_Lake_id=@point AND Lake_id=@main)
AND (SELECT COUNT(*) FROM dbo.Tributaries WHERE Main_Lake_id=@point AND Lake_id=@point AND side IN(16,32))=2 SET @pass=1;

END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 7 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: reciprocal failure rolls back the forward row and trigger effects';
ELSE RAISERROR('TEST 7 FAIL [%dms]: reciprocal failure rolls back the forward row and trigger effects',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN TribEditor_Test7;
GO

BEGIN TRAN TribEditor_Test8
DECLARE @test_name sysname=N'TribEditor_Test8: missing target fails without aborting the caller transaction';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @main uniqueidentifier=NEWID(),@point uniqueidentifier=NEWID(),@row int,@failed bit=0;
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@main,2,N'ut-main');
BEGIN TRY
    EXEC @row=dbo.sp_tributary_editor_add @main,@point,4,NULL,NULL,NULL;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER()=547 SET @failed=1;
END CATCH;
IF @failed=1 AND XACT_STATE()=1 AND @@TRANCOUNT=1
AND (SELECT COUNT(*) FROM dbo.Tributaries WHERE Main_Lake_id=@main)=2 SET @pass=1;

END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 8 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: missing target fails without aborting the caller transaction';
ELSE RAISERROR('TEST 8 FAIL [%dms]: missing target fails without aborting the caller transaction',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN TribEditor_Test8;
GO
