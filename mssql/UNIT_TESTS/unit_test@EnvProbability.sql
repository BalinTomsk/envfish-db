SET QUOTED_IDENTIFIER ON
GO


BEGIN TRAN Test02
    declare @test_name sysname = N'Test02 [env.fn_fish_location_today] : oxygen older than 7 days does not count'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @fresh decimal(5,2), @old decimal(5,2);
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- a fish with an oxygen habitat rule (ri_type 33), at one of its stations; the rule gets a 5..14 mg/L range here
-- (local data carries no oxygen ranges, so the factor would always be 1)
DECLARE @fl int, @sid int, @mli varchar(64), @rp uniqueidentifier;
-- own fish, station and fish_location (a fresh database has none to borrow); inserting a fish creates its habitat
-- rule (periodStart = periodEnd = -1) by trigger; the oxygen interval is added when the trigger made none
DECLARE @epFish uniqueidentifier = NEWID(), @epLake uniqueidentifier = NEWID(), @epSt uniqueidentifier = NEWID();
INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, family_Id, stamp, numRuls, locked, fish_moon_sensitive, fish_migrate_pattern, fish_ability)
VALUES (@epFish, 'Test Fish Oxygen EP2', 'Testus oxygenis', (SELECT TOP 1 Family_id FROM dbo.fish_family), GETUTCDATE(), 0, 0, 0, 0, 0);
SET @rp = (SELECT TOP 1 id FROM dbo.fish_Rule WHERE fish_Id = @epFish AND periodStart = -1 AND periodEnd = -1);
IF NOT EXISTS (SELECT 1 FROM dbo.real_interval WHERE ri_parent_id = @rp AND ri_type = 33)
    INSERT INTO dbo.real_interval (ri_parent_id, ri_type) VALUES (@rp, 33);
SET @sid = 998401; SET @mli = 'UT_EP_2';
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@epLake, 2, N'UT EP Lake');
INSERT INTO dbo.lake_fish (lake_fish_id, lake_id, fish_id) VALUES (NEWID(), @epLake, @epFish);
INSERT INTO dbo.WaterStation (id, MLI, lat, lon, country, locDesc, locType, locName, county, lakeId, lakeName, supported, sid)
VALUES (@epSt, @mli, 44.7, -79.7, 'CA', N'unit-test station', 2, N'UT EP Station', N'UT County', @epLake, N'UT EP Lake', 1, @sid);
-- fish_location.id has no IDENTITY in the schema script: give it
SET @fl = 998501;
INSERT INTO dbo.fish_location (station_Id, fish_Id, today, stamp, id) VALUES (@epSt, @epFish, 50, GETUTCDATE(), @fl);
UPDATE dbo.real_interval SET ri_min = 5, ri_low = 6, ri_avg = 8, ri_high = 10, ri_max = 14 WHERE ri_parent_id = @rp AND ri_type = 33;
DELETE FROM env.StationState WHERE sid = @sid;
-- oxygen 0.5 mg/L, under the habitat minimum = factor 0 while fresh
INSERT INTO env.StationState (sid, mli, ts, oxygen) VALUES (@sid, @mli, SYSUTCDATETIME(), 0.5);
SELECT @fresh = oxygenFactor FROM env.fn_fish_location_today(1, 1, CAST(SYSUTCDATETIME() AS date)) WHERE id = @fl;
UPDATE env.StationState SET ts = DATEADD(DAY, -8, SYSUTCDATETIME()) WHERE sid = @sid;
SELECT @old = oxygenFactor FROM env.fn_fish_location_today(1, 1, CAST(SYSUTCDATETIME() AS date)) WHERE id = @fl;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE() AS ErrorState
         , @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @fresh = 0.00 AND @old = 1.00
    print 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: oxygen counts when fresh, not after 7 days'
ELSE
BEGIN
    DECLARE @dbg nvarchar(200) = N'fresh=' + ISNULL(CAST(@fresh AS nvarchar(20)), N'NULL') + N' old=' + ISNULL(CAST(@old AS nvarchar(20)), N'NULL') + N' fl=' + ISNULL(CAST(@fl AS nvarchar(20)), N'NULL') + N' rp=' + ISNULL(CAST(@rp AS nvarchar(40)), N'NULL');
    RAISERROR ('TEST 2 FAIL [%dms]: oxygen age-out wrong on the env path (%s)', 16, -1, @ElapsedMs, @dbg)
END

ROLLBACK TRAN Test02
GO

BEGIN TRAN Test03
    declare @test_name sysname = N'Test03 [env.Setting] : legacy by default; env.sp_update_probability does nothing then'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @rc int, @changed int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

DELETE FROM env.Setting WHERE name = 'probability_source';
DECLARE @fl int = (SELECT MIN(id) FROM dbo.fish_location);
UPDATE dbo.fish_location SET today = -1 WHERE id = @fl;
EXEC @rc = env.sp_update_probability;
SELECT @changed = COUNT(*) FROM dbo.fish_location WHERE id = @fl AND today <> -1;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE() AS ErrorState
         , @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @rc = -1 AND @changed = 0 AND env.fn_probability_source() = 'legacy'
    print 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: no setting = legacy; the env update returns -1, writes nothing'
ELSE
    RAISERROR ('TEST 3 FAIL [%dms]: env path wrote while the source is legacy', 16, -1, @ElapsedMs)

ROLLBACK TRAN Test03
GO

BEGIN TRAN Test04
    declare @test_name sysname = N'Test04 [env.sp_update_probability] : the listed stations get the chance of the day before, the others of the UTC date'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @before int, @utc int, @on int, @bc int, @other int, @all int, @again int, @none int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

DELETE FROM env.Setting WHERE name = 'probability_source';
INSERT INTO env.Setting (name, value) VALUES ('probability_source', 'env');
-- a weather front only on the day before makes the two days' chances differ
DECLARE @group char(2), @state varchar(8);
SELECT TOP 1 @group = pressure_group, @state = pressure_state FROM dbo.pressure_response WHERE factor < 0.95 ORDER BY factor, pressure_group, pressure_state;
DECLARE @now datetime2 = SYSUTCDATETIME();
DECLARE @fish uniqueidentifier = NEWID(), @sOn uniqueidentifier = NEWID(), @sBc uniqueidentifier = NEWID(), @sOther uniqueidentifier = NEWID();
INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, created, stamp, fish_moon_sensitive, fish_migrate_pattern, fish_pressure_group)
     VALUES (@fish, N'UT-EP-fish4', N'UT EP four', @now, @now, 0, 0, @group);
INSERT INTO dbo.WaterStation (id, MLI, lat, lon, country, state, locDesc, locType, locName, county, lakeName, supported, sid)
VALUES (@sOn, 'UT_EP_4_ON', 43.47, -80.52, 'CA', 'ON', N'unit-test station', 2, N'UT EP ON', N'UT County', N'UT EP Lake', 1, 998402)
     , (@sBc, 'UT_EP_4_BC', 49.25, -122.90, 'CA', 'BC', N'unit-test station', 2, N'UT EP BC', N'UT County', N'UT EP Lake', 1, 998403)
     , (@sOther, 'UT_EP_4_X', 50.00, -100.00, 'CA', NULL, N'unit-test station', 2, N'UT EP X', N'UT County', N'UT EP Lake', 1, 998404);
INSERT INTO env.StationDay (sid, dt, pressure_state, pressure_weight)
SELECT sid, CAST(DATEADD(DAY, -1, @now) AS date), @state, 1 FROM (VALUES (998402), (998403), (998404)) s(sid);
INSERT INTO dbo.fish_location (station_Id, fish_Id, probability, today, stamp, id)
VALUES (@sOn, @fish, 80, 1, GETUTCDATE(), 998502), (@sBc, @fish, 80, 1, GETUTCDATE(), 998503), (@sOther, @fish, 80, 1, GETUTCDATE(), 998504);
SELECT @before = newToday FROM env.fn_fish_location_today(MONTH(DATEADD(DAY, -1, @now)), dbo.fn_moon_day(DATEADD(DAY, -1, @now)), DATEADD(DAY, -1, @now)) WHERE id = 998502;
SELECT @utc = newToday FROM env.fn_fish_location_today(MONTH(@now), dbo.fn_moon_day(@now), @now) WHERE id = 998502;

DECLARE @r TABLE (n int);
INSERT INTO @r EXEC env.sp_update_probability @stations_on_day_before = N'[998402,998403,-5]';
SELECT @on = MAX(CASE id WHEN 998502 THEN today END), @bc = MAX(CASE id WHEN 998503 THEN today END)
     , @other = MAX(CASE id WHEN 998504 THEN today END) FROM dbo.fish_location WHERE fish_Id = @fish;
-- the same call again changes nothing: the two halves do not undo each other
DELETE FROM @r;
INSERT INTO @r EXEC env.sp_update_probability @stations_on_day_before = N'[998402,998403,-5]';
SELECT @again = n FROM @r;
-- without a list (env_service 0.7.0): every station gets the UTC date's chance
DELETE FROM @r;
INSERT INTO @r EXEC env.sp_update_probability;
SELECT @all = COUNT(*) FROM dbo.fish_location WHERE fish_Id = @fish AND today = @utc;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE() AS ErrorState
         , @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @before <> @utc AND @on = @before AND @bc = @before AND @other = @utc AND @again = 0 AND @all = 3
    print 'TEST 4 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: listed stations on the day before, others on UTC'
ELSE
    RAISERROR ('TEST 4 FAIL [%dms]: day before %d, UTC %d; ON %d, BC %d, other %d, again %d, all %d', 16, -1, @ElapsedMs, @before, @utc, @on, @bc, @other, @again, @all)

IF @@TRANCOUNT > 0 ROLLBACK TRAN Test04
GO
