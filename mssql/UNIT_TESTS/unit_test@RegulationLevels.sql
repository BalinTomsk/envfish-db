SET QUOTED_IDENTIFIER ON
GO
-- Every water body lists the rules of every level that covers it: country, province/state, zone, water body.
-- Country rules (Lake_id, zone_id and state all NULL) apply to every water body of that country.
-- reg_level: 1 water body, 2 zone, 3 province/state, 4 country (the pages group by it).
-- Objects: fn_lake_regulation_editor_rules, fn_lake_regulation_view_rules.
-- Fixtures use the made-up province code X1, zone 990001 and country 'CA' / 'US'; every test rolls back.
PRINT 'Unit tests for regulation levels (country, province/state, zone, water body)'
GO

BEGIN TRAN RegLevel_Test1
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID();
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@lake,1,N'ut-level-ca');
UPDATE dbo.Tributaries SET Country='CA', State='X1', zone=990001 WHERE Main_Lake_id=@lake AND side IN(16,32);
INSERT dbo.regulations(country,state,zone_id,reg_year,regulations_part,regulations_sport) VALUES
    ('CA',NULL,NULL,2026,N'ut-country-ca',1),
    ('US',NULL,NULL,2026,N'ut-country-us',2);
EXEC sys.sp_executesql N'IF EXISTS(SELECT 1 FROM dbo.fn_lake_regulation_editor_rules(@lake,NULL) WHERE regulations_part=N''ut-country-ca'')
   AND NOT EXISTS(SELECT 1 FROM dbo.fn_lake_regulation_editor_rules(@lake,NULL) WHERE regulations_part=N''ut-country-us'')
   SET @pass=1;', N'@lake uniqueidentifier,@pass bit OUTPUT',@lake,@pass OUTPUT;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 1 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: editor list has its own country''s rules, not another country''s';
ELSE RAISERROR('TEST 1 FAIL [%dms]: editor list must have its own country''s rules and not another country''s',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegLevel_Test1;
GO

BEGIN TRAN RegLevel_Test2
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID();
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@lake,1,N'ut-level-ca');
UPDATE dbo.Tributaries SET Country='CA', State='X1', zone=990001 WHERE Main_Lake_id=@lake AND side IN(16,32);
INSERT dbo.regulations(country,state,zone_id,reg_year,regulations_part,regulations_sport) VALUES
    ('CA',NULL,NULL,2026,N'ut-country-ca',1),
    ('US',NULL,NULL,2026,N'ut-country-us',2);
EXEC sys.sp_executesql N'IF EXISTS(SELECT 1 FROM dbo.fn_lake_regulation_view_rules(@lake) WHERE regulations_part=N''ut-country-ca'')
   AND NOT EXISTS(SELECT 1 FROM dbo.fn_lake_regulation_view_rules(@lake) WHERE regulations_part=N''ut-country-us'')
   SET @pass=1;', N'@lake uniqueidentifier,@pass bit OUTPUT',@lake,@pass OUTPUT;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 2 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: Regulations tab has its own country''s rules, not another country''s';
ELSE RAISERROR('TEST 2 FAIL [%dms]: Regulations tab must have its own country''s rules and not another country''s',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegLevel_Test2;
GO

BEGIN TRAN RegLevel_Test3
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID(), @fishOn uniqueidentifier, @fishOff uniqueidentifier;
SELECT TOP 1 @fishOn=fish_id FROM dbo.fish ORDER BY fish_id;
SELECT TOP 1 @fishOff=fish_id FROM dbo.fish WHERE fish_id<>@fishOn ORDER BY fish_id DESC;
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@lake,1,N'ut-level-ca');
UPDATE dbo.Tributaries SET Country='CA', State='X1', zone=990001 WHERE Main_Lake_id=@lake AND side IN(16,32);
INSERT dbo.lake_fish(lake_id,fish_id,created,probability,probability_source_type) VALUES(@lake,@fishOn,GETDATE(),0,0);
INSERT dbo.regulations(country,state,zone_id,fish_id,reg_year,regulations_part,regulations_sport) VALUES
    ('CA',NULL,NULL,@fishOn,2026,N'ut-country-on',1),
    ('CA',NULL,NULL,@fishOff,2026,N'ut-country-off',2);
-- species filter kept: a country rule about a species shows only when that species is on the water body
EXEC sys.sp_executesql N'IF EXISTS(SELECT 1 FROM dbo.fn_lake_regulation_view_rules(@lake) WHERE regulations_part=N''ut-country-on'')
   AND NOT EXISTS(SELECT 1 FROM dbo.fn_lake_regulation_view_rules(@lake) WHERE regulations_part=N''ut-country-off'')
   SET @pass=1;', N'@lake uniqueidentifier,@pass bit OUTPUT',@lake,@pass OUTPUT;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 3 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: Regulations tab country rules keep the species filter';
ELSE RAISERROR('TEST 3 FAIL [%dms]: Regulations tab country rules must keep the species filter',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegLevel_Test3;
GO

BEGIN TRAN RegLevel_Test4
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID();
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@lake,1,N'ut-level-ca');
UPDATE dbo.Tributaries SET Country='CA', State='X1', zone=990001 WHERE Main_Lake_id=@lake AND side IN(16,32);
INSERT dbo.regulations(country,state,zone_id,Lake_id,reg_year,regulations_part,regulations_sport) VALUES
    ('CA','X1',NULL,@lake,2026,N'ut-l1',1),
    ('CA','X1',990001,NULL,2026,N'ut-l2',2),
    ('CA','X1',NULL,NULL,2026,N'ut-l3',3),
    ('CA',NULL,NULL,NULL,2026,N'ut-l4',4);
-- each row carries its level, in both functions
EXEC sys.sp_executesql N'IF (SELECT COUNT(*) FROM dbo.fn_lake_regulation_editor_rules(@lake,NULL)
        WHERE regulations_part=N''ut-l''+CAST(reg_level AS nvarchar(1)))=4
   AND (SELECT COUNT(*) FROM dbo.fn_lake_regulation_view_rules(@lake)
        WHERE regulations_part=N''ut-l''+CAST(reg_level AS nvarchar(1)))=4
   SET @pass=1;', N'@lake uniqueidentifier,@pass bit OUTPUT',@lake,@pass OUTPUT;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 4 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: reg_level is 1 water body, 2 zone, 3 province, 4 country';
ELSE RAISERROR('TEST 4 FAIL [%dms]: reg_level must be 1 water body, 2 zone, 3 province, 4 country',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegLevel_Test4;
GO

BEGIN TRAN RegLevel_Test5
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID();
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@lake,1,N'ut-level-mouth');
-- source has no country; the mouth is in CA: the country comes from the mouth
UPDATE dbo.Tributaries SET Country=NULL, State=NULL WHERE Main_Lake_id=@lake AND side=16;
UPDATE dbo.Tributaries SET Country='CA', State='X1' WHERE Main_Lake_id=@lake AND side=32;
INSERT dbo.regulations(country,state,zone_id,reg_year,regulations_part,regulations_sport) VALUES
    ('CA',NULL,NULL,2026,N'ut-country-ca',1);
EXEC sys.sp_executesql N'IF EXISTS(SELECT 1 FROM dbo.fn_lake_regulation_editor_rules(@lake,NULL) WHERE regulations_part=N''ut-country-ca'')
   AND EXISTS(SELECT 1 FROM dbo.fn_lake_regulation_view_rules(@lake) WHERE regulations_part=N''ut-country-ca'')
   SET @pass=1;', N'@lake uniqueidentifier,@pass bit OUTPUT',@lake,@pass OUTPUT;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 5 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: a water body with no source country takes its mouth''s country';
ELSE RAISERROR('TEST 5 FAIL [%dms]: a water body with no source country must take its mouth''s country',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegLevel_Test5;
GO
