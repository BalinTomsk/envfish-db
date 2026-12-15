SET QUOTED_IDENTIFIER ON
GO
-- Zone numbers are per province/state (Ontario FMZ 10 is not Quebec zone 10), so a zone rule applies to a
-- water body only when both the zone number and the province/state match. Also: rules keep the water body's
-- country, and a water body with no province/state gets no province-wide rules (no 'ON' fallback).
-- Objects: fn_GetAllLakeZones, fn_GetLakeRegulations, fn_lake_regulation_editor_rules,
-- fn_lake_regulation_view_rules, fn_regulation_editor_fish, sp_regulation_clone, sp_regulation_upsert.
-- Fixtures use made-up province codes X1/X2 and zone 990001; every test rolls back.
PRINT 'Unit tests for regulation zone scope (zone + province/state) and country'
GO

BEGIN TRAN RegZone_Test1
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID();
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@lake,1,N'ut-zone-x1');
UPDATE dbo.Tributaries SET Country='CA', State='X1', zone=990001 WHERE Main_Lake_id=@lake AND side IN(16,32);
EXEC sys.sp_executesql N'IF EXISTS(SELECT 1 FROM dbo.fn_GetAllLakeZones(@lake) WHERE zone_id=990001 AND state=''X1'' AND country=''CA'') SET @pass=1;',
     N'@lake uniqueidentifier,@pass bit OUTPUT',@lake,@pass OUTPUT;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 1 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: fn_GetAllLakeZones returns the zone with its province';
ELSE RAISERROR('TEST 1 FAIL [%dms]: fn_GetAllLakeZones must return the zone with its province',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegZone_Test1;
GO

BEGIN TRAN RegZone_Test2
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID();
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@lake,1,N'ut-zone-x1');
UPDATE dbo.Tributaries SET Country='CA', State='X1', zone=990001 WHERE Main_Lake_id=@lake AND side IN(16,32);
INSERT dbo.regulations(country,state,zone_id,reg_year,regulations_part,regulations_sport) VALUES
    ('CA','X1',990001,2026,N'ut-zone',1),
    ('CA','X2',990001,2026,N'ut-zone-other',2);
IF EXISTS(SELECT 1 FROM dbo.fn_GetLakeRegulations(@lake) WHERE zone_id=990001 AND state='X1')
   AND NOT EXISTS(SELECT 1 FROM dbo.fn_GetLakeRegulations(@lake) WHERE zone_id=990001 AND state='X2')
    SET @pass=1;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 2 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: fn_GetLakeRegulations skips another province''s zone';
ELSE RAISERROR('TEST 2 FAIL [%dms]: fn_GetLakeRegulations must skip another province''s zone',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegZone_Test2;
GO

BEGIN TRAN RegZone_Test3
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID();
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@lake,1,N'ut-zone-x1');
UPDATE dbo.Tributaries SET Country='CA', State='X1', zone=990001 WHERE Main_Lake_id=@lake AND side IN(16,32);
INSERT dbo.regulations(country,state,zone_id,reg_year,regulations_part) VALUES
    ('CA','X1',990001,2026,N'ut-zone'),
    ('CA','X2',990001,2026,N'ut-zone-other'),
    ('CA','X2',990002,2026,N'ut-zone-extra-other');
-- @extra_zone 990002 is the zone just saved for THIS water body's province; X2's 990002 must not show.
EXEC sys.sp_executesql N'IF EXISTS(SELECT 1 FROM dbo.fn_lake_regulation_editor_rules(@lake,990002) WHERE zone_id=990001 AND regulations_part=N''ut-zone'')
   AND NOT EXISTS(SELECT 1 FROM dbo.fn_lake_regulation_editor_rules(@lake,990002) WHERE regulations_part IN(N''ut-zone-other'',N''ut-zone-extra-other''))
   SET @pass=1;', N'@lake uniqueidentifier,@pass bit OUTPUT',@lake,@pass OUTPUT;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 3 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: editor list skips another province''s zone';
ELSE RAISERROR('TEST 3 FAIL [%dms]: editor list must skip another province''s zone',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegZone_Test3;
GO

BEGIN TRAN RegZone_Test4
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID();
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@lake,1,N'ut-zone-x1');
-- source in X1 zone 990001, mouth in X2 zone 990003: X1's 990003 and X2's 990001 apply to neither end
UPDATE dbo.Tributaries SET Country='CA', State=CASE WHEN side=16 THEN 'X1' ELSE 'X2' END,
       zone=CASE WHEN side=16 THEN 990001 ELSE 990003 END WHERE Main_Lake_id=@lake AND side IN(16,32);
INSERT dbo.regulations(country,state,zone_id,reg_year,regulations_part) VALUES
    ('CA','X1',990001,2026,N'ut-src'),
    ('CA','X2',990003,2026,N'ut-mouth'),
    ('CA','X1',990003,2026,N'ut-wrong-1'),
    ('CA','X2',990001,2026,N'ut-wrong-2');
EXEC sys.sp_executesql N'IF (SELECT COUNT(*) FROM dbo.fn_lake_regulation_view_rules(@lake) WHERE regulations_part IN(N''ut-src'',N''ut-mouth''))=2
   AND NOT EXISTS(SELECT 1 FROM dbo.fn_lake_regulation_view_rules(@lake) WHERE regulations_part LIKE N''ut-wrong%'')
   SET @pass=1;', N'@lake uniqueidentifier,@pass bit OUTPUT',@lake,@pass OUTPUT;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 4 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: public view pairs each end''s zone with its province';
ELSE RAISERROR('TEST 4 FAIL [%dms]: public view must pair each end''s zone with its province',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegZone_Test4;
GO

BEGIN TRAN RegZone_Test5
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID();
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@lake,1,N'ut-zone-nostate');
UPDATE dbo.Tributaries SET Country=NULL, State=NULL, zone=NULL WHERE Main_Lake_id=@lake AND side IN(16,32);
INSERT dbo.regulations(country,state,reg_year,regulations_part) VALUES('CA','ON',2026,N'ut-on-region');
EXEC sys.sp_executesql N'IF NOT EXISTS(SELECT 1 FROM dbo.fn_lake_regulation_editor_rules(@lake,NULL) WHERE regulations_part=N''ut-on-region'')
   AND NOT EXISTS(SELECT 1 FROM dbo.fn_lake_regulation_view_rules(@lake) WHERE regulations_part=N''ut-on-region'')
   SET @pass=1;', N'@lake uniqueidentifier,@pass bit OUTPUT',@lake,@pass OUTPUT;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 5 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: no province means no Ontario rules';
ELSE RAISERROR('TEST 5 FAIL [%dms]: a water body with no province must not get Ontario rules',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegZone_Test5;
GO

BEGIN TRAN RegZone_Test6
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID(), @same uniqueidentifier=NEWID(), @other uniqueidentifier=NEWID();
DECLARE @fishSame uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish ORDER BY fish_id);
DECLARE @fishOther uniqueidentifier=(SELECT TOP 1 fish_id FROM dbo.fish WHERE fish_id<>@fishSame ORDER BY fish_id);
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@lake,1,N'ut-zone-x1'),(@same,1,N'ut-zone-x1-b'),(@other,1,N'ut-zone-x2');
UPDATE dbo.Tributaries SET Country='CA', State='X1', zone=990001 WHERE Main_Lake_id IN(@lake,@same) AND side IN(16,32);
UPDATE dbo.Tributaries SET Country='CA', State='X2', zone=990001 WHERE Main_Lake_id=@other AND side IN(16,32);
INSERT dbo.lake_fish(lake_id,fish_id,created,probability) VALUES(@same,@fishSame,GETUTCDATE(),0),(@other,@fishOther,GETUTCDATE(),0);
EXEC sys.sp_executesql N'IF EXISTS(SELECT 1 FROM dbo.fn_regulation_editor_fish(@lake,1) WHERE fish_id=@fishSame)
   AND NOT EXISTS(SELECT 1 FROM dbo.fn_regulation_editor_fish(@lake,1) WHERE fish_id=@fishOther)
   SET @pass=1;', N'@lake uniqueidentifier,@fishSame uniqueidentifier,@fishOther uniqueidentifier,@pass bit OUTPUT',
   @lake,@fishSame,@fishOther,@pass OUTPUT;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 6 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: zone species stay inside the province';
ELSE RAISERROR('TEST 6 FAIL [%dms]: zone species must stay inside the province',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegZone_Test6;
GO

BEGIN TRAN RegZone_Test7
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @src uniqueidentifier=NEWID(), @dst uniqueidentifier=NEWID(), @copied int, @skipped int;
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@src,1,N'ut-clone-src'),(@dst,1,N'ut-clone-dst');
INSERT dbo.regulations(country,state,Lake_id,reg_year,regulations_part) VALUES('US','X1',@src,2026,N'ut-clone');
EXEC dbo.sp_regulation_clone @src,@dst,@copied OUTPUT,@skipped OUTPUT;
IF @copied=1 AND EXISTS(SELECT 1 FROM dbo.regulations WHERE Lake_id=@dst AND regulations_part=N'ut-clone' AND country='US')
    SET @pass=1;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 7 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: clone keeps the rule''s country';
ELSE RAISERROR('TEST 7 FAIL [%dms]: clone must keep the rule''s country',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegZone_Test7;
GO

BEGIN TRAN RegZone_Test8
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @lake uniqueidentifier=NEWID();
INSERT dbo.lake(lake_id,locType,lake_name) VALUES(@lake,1,N'ut-us-lake');
UPDATE dbo.Tributaries SET Country='US', State='X1' WHERE Main_Lake_id=@lake AND side IN(16,32);
DECLARE @body nvarchar(max)=N'{"state":"X1","year":2026,"lakeId":"'+CONVERT(nvarchar(36),@lake)+N'","part":"ut-us"}';
DECLARE @r TABLE(results nvarchar(max));
INSERT @r EXEC dbo.sp_regulation_upsert @body,@editor=1;
IF EXISTS(SELECT 1 FROM dbo.regulations WHERE Lake_id=@lake AND regulations_part=N'ut-us' AND country='US')
    SET @pass=1;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 8 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: a rule without country takes the lake''s country';
ELSE RAISERROR('TEST 8 FAIL [%dms]: a rule without country must take the lake''s country',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegZone_Test8;
GO

BEGIN TRAN RegZone_Test9
DECLARE @tStart datetime2=SYSUTCDATETIME(), @ElapsedMs int, @pass bit=0;
BEGIN TRY
SET NOCOUNT ON;
DECLARE @body nvarchar(max)=N'{"country":"CA","year":2998,"zoneId":990001,"part":"ut-zone-nostate"}';
DECLARE @r TABLE(results nvarchar(max));
INSERT @r EXEC dbo.sp_regulation_upsert @body;
IF EXISTS(SELECT 1 FROM @r WHERE JSON_VALUE(results,'$.error') IS NOT NULL)
   AND NOT EXISTS(SELECT 1 FROM dbo.regulations WHERE reg_year=2998 AND regulations_part=N'ut-zone-nostate')
    SET @pass=1;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH;
SET @ElapsedMs=DATEDIFF(millisecond,@tStart,SYSUTCDATETIME());
IF @pass=1 PRINT 'TEST 9 PASS ['+CAST(@ElapsedMs AS varchar)+'ms]: a zone rule without province is refused';
ELSE RAISERROR('TEST 9 FAIL [%dms]: a zone rule without province must be refused',16,1,@ElapsedMs);
IF @@TRANCOUNT>0 ROLLBACK TRAN RegZone_Test9;
GO
