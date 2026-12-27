SET QUOTED_IDENTIFIER ON
GO
PRINT 'Unit tests for native fish habitat contracts'
GO

BEGIN TRAN Habitat_Test1
DECLARE @test_name sysname=N'Habitat_Test1: rule audit column matches the deployed display-name contract';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

IF EXISTS(SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.fish_Rule') AND name='editor' AND TYPE_NAME(user_type_id)='varchar' AND max_length=128) SET @pass=1;

END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 1 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: rule audit column matches the deployed display-name contract';
ELSE RAISERROR('TEST 1 FAIL [%dms]: rule audit column matches the deployed display-name contract',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN Habitat_Test1;
GO

BEGIN TRAN Habitat_Test2
DECLARE @test_name sysname=N'Habitat_Test2: habitat save retains fish fields masks and editor name';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);
DECLARE @admin uniqueidentifier=NEWID();
INSERT dbo.Users(id,userName,psw,firstName,lastName,email,question,answer,authType,deleted)
VALUES(@admin,'ut_habitat_editor',0x00000000000000000000000000000000,N'F',N'L',CONVERT(varchar(36),@admin)+'@test',N'q',0x00000000000000000000000000000000,N'Local',0);

DECLARE @body nvarchar(max)=N'{"name":"ut habitat","latin":"ut latin","altName":"ut synonym","waterType":3,"fishType":5,"ability":2,"homeRange":17,"distribution":"North","habitat":9,"feedsOver":3,"reactColor":5,"locked":true,"intervals":[]}';
EXEC dbo.sp_fish_habitat_save @fish,@admin,@body;
IF EXISTS(SELECT 1 FROM dbo.fish WHERE fish_id=@fish AND fish_name=N'ut habitat' AND fish_latin=N'ut latin' AND alt_name=N'ut synonym' AND water_type=3 AND fish_Type=5 AND fish_ability=2 AND fish_home_range=17 AND fish_distribution_area=N'North')
AND EXISTS(SELECT 1 FROM dbo.fish_Rule WHERE fish_id=@fish AND periodStart=-1 AND habitat=9 AND feedsOver=3 AND react_color=5 AND locked=1 AND CONVERT(varchar(128),editor)='ut_habitat_editor') SET @pass=1;

END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 2 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: habitat save retains fish fields masks and editor name';
ELSE RAISERROR('TEST 2 FAIL [%dms]: habitat save retains fish fields masks and editor name',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN Habitat_Test2;
GO

BEGIN TRAN Habitat_Test3
DECLARE @test_name sysname=N'Habitat_Test3: save preserves legacy rule scope and spawning rows';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);
DECLARE @admin uniqueidentifier=NEWID();
INSERT dbo.Users(id,userName,psw,firstName,lastName,email,question,answer,authType,deleted)
VALUES(@admin,'ut_habitat_editor',0x00000000000000000000000000000000,N'F',N'L',CONVERT(varchar(36),@admin)+'@test',N'q',0x00000000000000000000000000000000,N'Local',0);

INSERT dbo.fish_Rule(fish_id,periodStart,periodEnd,stamp,habitat) VALUES(@fish,-1,9,GETUTCDATE(),1);
DECLARE @spawn uniqueidentifier=(SELECT TOP 1 id FROM dbo.fish_Rule WHERE fish_id=@fish AND periodStart>0);
DECLARE @before int=(SELECT habitat FROM dbo.fish_Rule WHERE id=@spawn);
EXEC dbo.sp_fish_habitat_save @fish,@admin,N'{"name":"ut scoped","latin":"ut latin","habitat":17,"feedsOver":0,"reactColor":0,"intervals":[]}';
IF (SELECT COUNT(*) FROM dbo.fish_Rule WHERE fish_id=@fish AND periodStart=-1 AND habitat=17)=2
AND EXISTS(SELECT 1 FROM dbo.fish_Rule WHERE id=@spawn AND ISNULL(habitat,-999)=ISNULL(@before,-999)) SET @pass=1;

END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 3 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: save preserves legacy rule scope and spawning rows';
ELSE RAISERROR('TEST 3 FAIL [%dms]: save preserves legacy rule scope and spawning rows',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN Habitat_Test3;
GO

BEGIN TRAN Habitat_Test4
DECLARE @test_name sysname=N'Habitat_Test4: all ten interval types upsert without changing spawn intervals';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);
DECLARE @admin uniqueidentifier=NEWID();
INSERT dbo.Users(id,userName,psw,firstName,lastName,email,question,answer,authType,deleted)
VALUES(@admin,'ut_habitat_editor',0x00000000000000000000000000000000,N'F',N'L',CONVERT(varchar(36),@admin)+'@test',N'q',0x00000000000000000000000000000000,N'Local',0);

DECLARE @parent uniqueidentifier=(SELECT id FROM dbo.fish_Rule WHERE fish_id=@fish AND periodStart=-1 AND periodEnd=-1);
DECLARE @spawn uniqueidentifier=(SELECT TOP 1 id FROM dbo.fish_Rule WHERE fish_id=@fish AND periodStart>0);
EXEC dbo.sp_update_interval @spawn,8,6,8;
EXEC dbo.sp_fish_habitat_save @fish,@admin,N'{"name":"ut intervals","latin":"ut latin","intervals":[{"type":3,"min":1,"max":2},{"type":9,"min":1,"low":2,"avg":3,"high":4,"max":5},{"type":17,"min":1,"max":2},{"type":25,"min":1,"max":2},{"type":33,"min":1,"max":2},{"type":41,"min":1,"max":2},{"type":49,"min":1,"max":2},{"type":57,"min":1,"max":2},{"type":65,"min":1,"max":2},{"type":73,"min":1,"max":2}]}';
IF (SELECT COUNT(*) FROM dbo.real_interval WHERE ri_parent_id=@parent AND ri_type IN(3,9,17,25,33,41,49,57,65,73))=10
AND EXISTS(SELECT 1 FROM dbo.real_interval WHERE ri_parent_id=@parent AND ri_type=9 AND ri_low=2 AND ri_avg=3 AND ri_high=4)
AND EXISTS(SELECT 1 FROM dbo.real_interval WHERE ri_parent_id=@spawn AND ri_type=8 AND ri_min=6 AND ri_max=8) SET @pass=1;

END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 4 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: all ten interval types upsert without changing spawn intervals';
ELSE RAISERROR('TEST 4 FAIL [%dms]: all ten interval types upsert without changing spawn intervals',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN Habitat_Test4;
GO

BEGIN TRAN Habitat_Test5
DECLARE @test_name sysname=N'Habitat_Test5: missing general rule does not invent a rule or interval';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);
DECLARE @admin uniqueidentifier=NEWID();
INSERT dbo.Users(id,userName,psw,firstName,lastName,email,question,answer,authType,deleted)
VALUES(@admin,'ut_habitat_editor',0x00000000000000000000000000000000,N'F',N'L',CONVERT(varchar(36),@admin)+'@test',N'q',0x00000000000000000000000000000000,N'Local',0);

DELETE dbo.real_interval WHERE ri_parent_id IN(SELECT id FROM dbo.fish_Rule WHERE fish_id=@fish AND periodStart=-1);
DELETE dbo.fish_Rule WHERE fish_id=@fish AND periodStart=-1;
EXEC dbo.sp_fish_habitat_save @fish,@admin,N'{"name":"ut no base","latin":"ut latin","intervals":[{"type":3,"min":1,"max":2}]}';
IF EXISTS(SELECT 1 FROM dbo.fish WHERE fish_id=@fish AND fish_name=N'ut no base')
AND NOT EXISTS(SELECT 1 FROM dbo.fish_Rule WHERE fish_id=@fish AND periodStart=-1) SET @pass=1;

END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 5 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: missing general rule does not invent a rule or interval';
ELSE RAISERROR('TEST 5 FAIL [%dms]: missing general rule does not invent a rule or interval',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN Habitat_Test5;
GO

BEGIN TRAN Habitat_Test6
DECLARE @test_name sysname=N'Habitat_Test6: empty name is a no-op';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);
DECLARE @admin uniqueidentifier=NEWID();
INSERT dbo.Users(id,userName,psw,firstName,lastName,email,question,answer,authType,deleted)
VALUES(@admin,'ut_habitat_editor',0x00000000000000000000000000000000,N'F',N'L',CONVERT(varchar(36),@admin)+'@test',N'q',0x00000000000000000000000000000000,N'Local',0);

DECLARE @before nvarchar(255)=(SELECT fish_name FROM dbo.fish WHERE fish_id=@fish);
EXEC dbo.sp_fish_habitat_save @fish,@admin,N'{"name":null,"habitat":999,"intervals":[]}';
IF EXISTS(SELECT 1 FROM dbo.fish WHERE fish_id=@fish AND fish_name=@before) SET @pass=1;

END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 6 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: empty name is a no-op';
ELSE RAISERROR('TEST 6 FAIL [%dms]: empty name is a no-op',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN Habitat_Test6;
GO

BEGIN TRAN Habitat_Test7
DECLARE @test_name sysname=N'Habitat_Test7: legacy interval failures do not skip later interval saves';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;

DECLARE @fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);
DECLARE @admin uniqueidentifier=NEWID();
INSERT dbo.Users(id,userName,psw,firstName,lastName,email,question,answer,authType,deleted)
VALUES(@admin,'ut_habitat_editor',0x00000000000000000000000000000000,N'F',N'L',CONVERT(varchar(36),@admin)+'@test',N'q',0x00000000000000000000000000000000,N'Local',0);

DECLARE @parent uniqueidentifier=(SELECT id FROM dbo.fish_Rule WHERE fish_id=@fish AND periodStart=-1 AND periodEnd=-1);
DECLARE @errors TABLE(ErrorNumber int,ErrorSeverity int,ErrorState int,ErrorProcedure nvarchar(128),ErrorLine int,ErrorMessage nvarchar(4000));
INSERT @errors EXEC dbo.sp_fish_habitat_save @fish,@admin,N'{"name":"ut best effort","latin":"ut latin","intervals":[{"type":3,"min":100,"max":1},{"type":9,"min":6,"max":8}]}';
IF EXISTS(SELECT 1 FROM @errors WHERE ErrorNumber=547)
AND EXISTS(SELECT 1 FROM dbo.fish WHERE fish_id=@fish AND fish_name=N'ut best effort')
AND EXISTS(SELECT 1 FROM dbo.real_interval WHERE ri_parent_id=@parent AND ri_type=9 AND ri_min=6 AND ri_max=8) SET @pass=1;

END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 7 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: legacy interval failures do not skip later interval saves';
ELSE RAISERROR('TEST 7 FAIL [%dms]: legacy interval failures do not skip later interval saves',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN Habitat_Test7;
GO
BEGIN TRAN Habitat_Test8
DECLARE @test_name sysname=N'Habitat_Test8: normalized whitespace name still saves rule fields';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);
EXEC dbo.sp_fish_habitat_save @fish,NULL,N'{"name":"","latin":"ut blank name","habitat":5,"intervals":[]}';
IF EXISTS(SELECT 1 FROM dbo.fish WHERE fish_id=@fish AND fish_name=N'')
AND EXISTS(SELECT 1 FROM dbo.fish_Rule WHERE fish_id=@fish AND periodStart=-1 AND habitat=5) SET @pass=1;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 8 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: normalized whitespace name retains the legacy save path';
ELSE RAISERROR('TEST 8 FAIL [%dms]: normalized whitespace name must retain the legacy save path',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN Habitat_Test8;
GO
BEGIN TRAN Habitat_Test9
DECLARE @test_name sysname=N'Habitat_Test9: long invalid names retain the legacy rule save phase';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);
DECLARE @long nvarchar(max)=REPLICATE(CAST(N'x' AS nvarchar(max)),5001);
DECLARE @body nvarchar(max)=JSON_MODIFY(N'{"latin":"ut long name","habitat":7,"intervals":[]}','$.name',@long);
DECLARE @errors TABLE(ErrorNumber int,ErrorSeverity int,ErrorState int,ErrorProcedure nvarchar(128),ErrorLine int,ErrorMessage nvarchar(4000));
INSERT @errors EXEC dbo.sp_fish_habitat_save @fish,NULL,@body;
IF EXISTS(SELECT 1 FROM @errors WHERE ErrorNumber IN(8152,2628))
AND EXISTS(SELECT 1 FROM dbo.fish_Rule WHERE fish_id=@fish AND periodStart=-1 AND habitat=7) SET @pass=1;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 9 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: long invalid names retain the later rule save phase';
ELSE RAISERROR('TEST 9 FAIL [%dms]: long invalid names must retain the later rule save phase',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN Habitat_Test9;
GO
BEGIN TRAN Habitat_Test10
DECLARE @test_name sysname=N'Habitat_Test10: an editor without a user row is recorded as an empty name';
DECLARE @tStart datetime2=SYSUTCDATETIME(),@ElapsedMs int,@pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @fish uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish_Rule WHERE periodStart=-1 AND periodEnd=-1 ORDER BY fish_id);
DECLARE @unknown uniqueidentifier=NEWID();
EXEC dbo.sp_fish_habitat_save @fish,@unknown,N'{"name":"ut unknown editor","latin":"ut latin","habitat":3,"intervals":[]}';
IF EXISTS(SELECT 1 FROM dbo.fish_Rule WHERE fish_id=@fish AND periodStart=-1 AND habitat=3 AND editor='') SET @pass=1;
END TRY
BEGIN CATCH
PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 10 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: an editor without a user row is recorded as an empty name';
ELSE RAISERROR('TEST 10 FAIL [%dms]: an editor without a user row must be recorded as an empty name',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN Habitat_Test10;
GO
