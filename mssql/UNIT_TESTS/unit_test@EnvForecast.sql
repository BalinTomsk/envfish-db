SET QUOTED_IDENTIFIER ON
GO


BEGIN TRAN Test02
    declare @test_name sysname = N'Test02 [env.fn_map_location] : a pin needs a reading of the last 15 days and a forecast day'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @both int, @stale int, @noDay int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

DECLARE @fish uniqueidentifier, @fishName varchar(64), @sid int, @mli varchar(64), @country char(2);
-- own lake, station and fish_location (a fresh database has none to borrow)
SELECT TOP 1 @fish = fish_id, @fishName = fish_name FROM dbo.fish ORDER BY fish_id;
SET @sid = 998301; SET @mli = 'UT_EF_2'; SET @country = 'CA';
DECLARE @efLake uniqueidentifier = NEWID(), @efSt uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@efLake, 2, N'UT EF Lake');
INSERT INTO dbo.lake_fish (lake_fish_id, lake_id, fish_id) VALUES (NEWID(), @efLake, @fish);
INSERT INTO dbo.WaterStation (id, MLI, lat, lon, country, locDesc, locType, locName, county, lakeId, lakeName, supported, sid)
VALUES (@efSt, @mli, 44.6, -79.6, 'CA', N'unit-test station', 2, N'UT EF Station', N'UT County', @efLake, N'UT EF Lake', 1, @sid);
INSERT INTO dbo.fish_location (station_Id, fish_Id, today, stamp) VALUES (@efSt, @fish, 55, GETUTCDATE());
DELETE FROM env.StationState WHERE sid = @sid;
DELETE FROM env.StationDay WHERE sid = @sid;
INSERT INTO env.StationState (sid, mli, ts, discharge) VALUES (@sid, @mli, SYSUTCDATETIME(), 3.5);
INSERT INTO env.StationDay (sid, dt) VALUES (@sid, CAST(SYSUTCDATETIME() AS date));
SELECT @both = COUNT(*) FROM env.fn_map_location(@fishName, 0, 0, @country, 0) WHERE sid = @sid;
UPDATE env.StationState SET ts = DATEADD(DAY, -16, SYSUTCDATETIME()) WHERE sid = @sid;
SELECT @stale = COUNT(*) FROM env.fn_map_location(@fishName, 0, 0, @country, 0) WHERE sid = @sid;
UPDATE env.StationState SET ts = SYSUTCDATETIME() WHERE sid = @sid;
UPDATE env.StationDay SET dt = DATEADD(DAY, -1, dt) WHERE sid = @sid;
SELECT @noDay = COUNT(*) FROM env.fn_map_location(@fishName, 0, 0, @country, 0) WHERE sid = @sid;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE() AS ErrorState
         , @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @both = 1 AND @stale = 0 AND @noDay = 0
    print 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: pin needs a fresh reading and a forecast day'
ELSE
    RAISERROR ('TEST 2 FAIL [%dms]: env.fn_map_location pin rules wrong', 16, -1, @ElapsedMs)

ROLLBACK TRAN Test02
GO


BEGIN TRAN Test03
    declare @test_name sysname = N'Test03 [env.fn_station_chance_json] : the chance of the asked day, as the reasoning gives it'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @dec nvarchar(max), @jan nvarchar(max), @none nvarchar(max), @unlike int, @stored int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 02:39 UTC on January 1 is still December 31 in Ontario and British Columbia: env_service asks for a day earlier
DECLARE @utc datetime2 = '2027-01-01T02:39:00';
DECLARE @local datetime2 = DATEADD(DAY, -1, @utc);
DECLARE @fish uniqueidentifier = NEWID(), @on uniqueidentifier = NEWID(), @bc uniqueidentifier = NEWID();
INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, created, stamp, fish_moon_sensitive, fish_migrate_pattern)
     VALUES (@fish, N'UT-EF-fish3', N'UT EF three', SYSUTCDATETIME(), SYSUTCDATETIME(), 0, 0);
INSERT INTO dbo.fish_catch_probability (fish_id, [month], probability) VALUES (@fish, 12, 100), (@fish, 1, 50);
INSERT INTO dbo.WaterStation (id, MLI, lat, lon, country, state, locDesc, locType, locName, county, lakeName, supported, sid)
VALUES (@on, 'UT_EF_3_ON', 43.47, -80.52, 'CA', 'ON', N'unit-test station', 2, N'UT EF ON', N'UT County', N'UT EF Lake', 1, 998302)
     , (@bc, 'UT_EF_3_BC', 49.25, -122.90, 'CA', 'BC', N'unit-test station', 2, N'UT EF BC', N'UT County', N'UT EF Lake', 1, 998303);
-- today = the stored score of the UTC day: it must not come back, and must not change
INSERT INTO dbo.fish_location (station_Id, fish_Id, probability, today, stamp)
VALUES (@on, @fish, 80, 11, GETUTCDATE()), (@bc, @fish, 60, 11, GETUTCDATE());

SET @dec  = env.fn_station_chance_json(@fish, @local, N'[998302,998303,-5]');
SET @jan  = env.fn_station_chance_json(@fish, @utc, N'[998302]');
SET @none = env.fn_station_chance_json(@fish, @utc, N'[-5]');
SELECT @unlike = COUNT(*) FROM OPENJSON(@dec) WITH (sid int, today int) c
 WHERE c.today <> CAST(JSON_VALUE(env.fn_fish_reasoning_json(c.sid, @fish, @local), '$.week[0].probability') AS int);
SELECT @stored = COUNT(*) FROM dbo.fish_location WHERE fish_Id = @fish AND today = 11;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE() AS ErrorState
         , @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @dec = N'[{"sid":998302,"today":80},{"sid":998303,"today":60}]' AND @jan = N'[{"sid":998302,"today":40}]'
   AND @none = N'[]' AND @unlike = 0 AND @stored = 2
    print 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: chance of the asked day, ON and BC'
ELSE
    RAISERROR ('TEST 3 FAIL [%dms]: env.fn_station_chance_json is not the asked day''s chance', 16, -1, @ElapsedMs)

ROLLBACK TRAN Test03
GO
