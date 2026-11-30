SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for dbo.fn_fish_reasoning_json(@sid, @fish_id, @at): why one fish has today's probability at one water
  station, and the same calculation for the next 7 days. Called by FishTracker Forecast/Reasoning.aspx.cs (LoadReasoning).

  Fixture notes: fish, family and station are created per test; names carry the token 'utfrj'. Inserting a fish
  creates its habitat rule (periodStart = periodEnd = -1) and a default spawn rule by trigger.

  TEST 1 - unknown station, or a fish not listed at the station -> NULL
  TEST 2 - today's factors and value equal dbo.fn_fish_location_today for the same month and moon day
  TEST 3 - moon block: the moon day, the curve value and the fish's peak
  TEST 4 - week: 7 consecutive days from @at, each with its own moon day and value; day 0 = today
  TEST 5 - water readings, habitat ranges, spawn months and today's weather
*/
PRINT 'Unit tests for fn_fish_reasoning_json (forecast reasoning)';
GO
-- ============================================================================
-- TEST 1: unknown station or unlisted fish -> NULL
-- ============================================================================
BEGIN TRAN FRJ_Test1
DECLARE @tStart datetime2 = SYSUTCDATETIME(), @ElapsedMs int;
DECLARE @F uniqueidentifier = NEWID(), @S uniqueidentifier = NEWID(), @Fam uniqueidentifier = NEWID();
DECLARE @j1 nvarchar(max) = N'x', @j2 nvarchar(max) = N'x';
BEGIN TRY  SET NOCOUNT ON;
INSERT INTO dbo.fish_family (Family_id, Family_name, fid, created) VALUES (@Fam, N'Utfrj family1', 900601, SYSUTCDATETIME());
INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, family_Id, created, stamp, fish_moon_sensitive, fish_migrate_pattern)
VALUES (@F, N'Utfrj-fish1', N'Utfrj one', @Fam, SYSUTCDATETIME(), SYSUTCDATETIME(), 0, 0);
INSERT INTO dbo.WaterStation (id, mli, lakeName, locType, locName, locDesc, county, lat, lon, country, state, agency, stamp, supported, sid)
VALUES (@S, 'UTFRJ_001', 'Utfrj Lake', 1, 'Utfrj Station 1', 'Utfrj station', 'Utfrj', 45.0, -75.0, 'CA', 'ON', 'TEST', GETUTCDATE(), 1, 990601);
SET @j1 = dbo.fn_fish_reasoning_json(-12345, @F, '2026-06-10T12:00:00');
SET @j2 = dbo.fn_fish_reasoning_json(990601, @F, '2026-06-10T12:00:00');   -- station exists, fish not listed there
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @j1 IS NOT NULL OR @j2 IS NOT NULL
   RAISERROR ('TEST 1 FAIL [%dms]: unknown station / unlisted fish must give NULL', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 1 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: unknown station or unlisted fish -> NULL'
IF @@TRANCOUNT > 0 ROLLBACK TRAN FRJ_Test1
GO
-- ============================================================================
-- TEST 2: today = fn_fish_location_today for the same month and moon day
-- ============================================================================
BEGIN TRAN FRJ_Test2
DECLARE @tStart datetime2 = SYSUTCDATETIME(), @ElapsedMs int;
DECLARE @F uniqueidentifier = NEWID(), @S uniqueidentifier = NEWID(), @Fam uniqueidentifier = NEWID(), @R uniqueidentifier;
DECLARE @at datetime2 = '2026-06-10T12:00:00', @json nvarchar(max), @expect int, @md tinyint;
BEGIN TRY  SET NOCOUNT ON;
SET @md = dbo.fn_moon_day(@at);
INSERT INTO dbo.fish_family (Family_id, Family_name, fid, created) VALUES (@Fam, N'Utfrj family2', 900602, SYSUTCDATETIME());
INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, family_Id, created, stamp, fish_moon_sensitive, fish_migrate_pattern)
VALUES (@F, N'Utfrj-fish2', N'Utfrj two', @Fam, SYSUTCDATETIME(), SYSUTCDATETIME(), 1, 0);
SELECT @R = id FROM dbo.fish_Rule WHERE fish_Id = @F AND periodStart = -1 AND periodEnd = -1;
INSERT INTO dbo.real_interval (ri_parent_id, ri_type, ri_min, ri_low, ri_avg, ri_high, ri_max, ri_stamp)
VALUES (@R, 17, 10.0, 12.0, 15.0, 18.0, 20.0, GETUTCDATE());
INSERT INTO dbo.WaterStation (id, mli, lakeName, locType, locName, locDesc, county, lat, lon, country, state, agency, stamp, supported, sid)
VALUES (@S, 'UTFRJ_002', 'Utfrj Lake', 1, 'Utfrj Station 2', 'Utfrj station', 'Utfrj', 45.0, -75.0, 'CA', 'ON', 'TEST', GETUTCDATE(), 1, 990602);
INSERT INTO dbo.CurrentWaterState (mli, temperature, stamp, iterstamp, sid) VALUES ('UTFRJ_002', 10.0, GETUTCDATE(), GETUTCDATE(), 990602);
INSERT INTO dbo.fish_catch_probability (fish_id, [month], probability) VALUES (@F, 6, 100), (@F, 7, 200);
INSERT INTO dbo.fish_lunar_catch_probability (fish_id, [day], probability) VALUES (@F, @md, 45), (@F, CASE WHEN @md = 28 THEN 1 ELSE @md + 1 END, 90);
INSERT INTO dbo.fish_location (station_Id, fish_Id, probability, today, stamp) VALUES (@S, @F, 100, 100, GETUTCDATE());
SELECT @expect = newToday FROM dbo.fn_fish_location_today(6, @md, NULL) WHERE station_Id = @S AND fish_Id = @F;
SET @json = dbo.fn_fish_reasoning_json(990602, @F, @at);
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF   ISNULL(JSON_VALUE(@json, '$.today'), '') <> CAST(@expect AS varchar)
  OR @expect <> 20
  OR JSON_VALUE(@json, '$.base') <> '100'
  OR TRY_CONVERT(float, JSON_VALUE(@json, '$.factors.month')) <> 0.5
  OR TRY_CONVERT(float, JSON_VALUE(@json, '$.factors.lunar')) <> 0.5
  OR TRY_CONVERT(float, JSON_VALUE(@json, '$.factors.temperature')) <> 0.8
  OR TRY_CONVERT(float, JSON_VALUE(@json, '$.factors.oxygen')) <> 1
  OR JSON_VALUE(@json, '$.fish') <> N'Utfrj-fish2'
  OR JSON_VALUE(@json, '$.moonSensitive') <> 'true'
   RAISERROR ('TEST 2 FAIL [%dms]: today must be 100 x 0.5 x 0.5 x 0.8 = 20 with its factors', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: today 20 = 100 x 0.5 x 0.5 x 0.8'
IF @@TRANCOUNT > 0 ROLLBACK TRAN FRJ_Test2
GO
-- ============================================================================
-- TEST 3: moon block
-- ============================================================================
BEGIN TRAN FRJ_Test3
DECLARE @tStart datetime2 = SYSUTCDATETIME(), @ElapsedMs int;
DECLARE @F uniqueidentifier = NEWID(), @S uniqueidentifier = NEWID(), @Fam uniqueidentifier = NEWID();
DECLARE @at datetime2 = '2026-06-10T12:00:00', @json nvarchar(max), @md tinyint;
BEGIN TRY  SET NOCOUNT ON;
SET @md = dbo.fn_moon_day(@at);
INSERT INTO dbo.fish_family (Family_id, Family_name, fid, created) VALUES (@Fam, N'Utfrj family3', 900603, SYSUTCDATETIME());
INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, family_Id, created, stamp, fish_moon_sensitive, fish_migrate_pattern)
VALUES (@F, N'Utfrj-fish3', N'Utfrj three', @Fam, SYSUTCDATETIME(), SYSUTCDATETIME(), 1, 1);
INSERT INTO dbo.WaterStation (id, mli, lakeName, locType, locName, locDesc, county, lat, lon, country, state, agency, stamp, supported, sid)
VALUES (@S, 'UTFRJ_003', 'Utfrj Lake', 1, 'Utfrj Station 3', 'Utfrj station', 'Utfrj', 45.0, -75.0, 'CA', 'ON', 'TEST', GETUTCDATE(), 1, 990603);
INSERT INTO dbo.fish_lunar_catch_probability (fish_id, [day], probability) VALUES (@F, @md, 60), (@F, CASE WHEN @md = 28 THEN 1 ELSE @md + 1 END, 92);
INSERT INTO dbo.fish_location (station_Id, fish_Id, probability, today, stamp) VALUES (@S, @F, 80, 80, GETUTCDATE());
SET @json = dbo.fn_fish_reasoning_json(990603, @F, @at);
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF   ISNULL(JSON_VALUE(@json, '$.moon.day'), '') <> CAST(@md AS varchar)
  OR JSON_VALUE(@json, '$.moon.value') <> '60'
  OR JSON_VALUE(@json, '$.moon.peak') <> '92'
  OR JSON_VALUE(@json, '$.migrates') <> 'true'
   RAISERROR ('TEST 3 FAIL [%dms]: moon day, value 60 and peak 92', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: moon day, curve value 60, peak 92'
IF @@TRANCOUNT > 0 ROLLBACK TRAN FRJ_Test3
GO
-- ============================================================================
-- TEST 4: week = 7 consecutive days, each with its own moon day
-- ============================================================================
BEGIN TRAN FRJ_Test4
DECLARE @tStart datetime2 = SYSUTCDATETIME(), @ElapsedMs int;
DECLARE @F uniqueidentifier = NEWID(), @S uniqueidentifier = NEWID(), @Fam uniqueidentifier = NEWID();
DECLARE @at datetime2 = '2026-06-28T09:00:00', @json nvarchar(max), @bad int;
BEGIN TRY  SET NOCOUNT ON;
INSERT INTO dbo.fish_family (Family_id, Family_name, fid, created) VALUES (@Fam, N'Utfrj family4', 900604, SYSUTCDATETIME());
INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, family_Id, created, stamp, fish_moon_sensitive, fish_migrate_pattern)
VALUES (@F, N'Utfrj-fish4', N'Utfrj four', @Fam, SYSUTCDATETIME(), SYSUTCDATETIME(), 0, 0);
INSERT INTO dbo.WaterStation (id, mli, lakeName, locType, locName, locDesc, county, lat, lon, country, state, agency, stamp, supported, sid)
VALUES (@S, 'UTFRJ_004', 'Utfrj Lake', 1, 'Utfrj Station 4', 'Utfrj station', 'Utfrj', 45.0, -75.0, 'CA', 'ON', 'TEST', GETUTCDATE(), 1, 990604);
-- June 100, July 200: the week crosses into July, so its factor doubles from 0.5 to 1
INSERT INTO dbo.fish_catch_probability (fish_id, [month], probability) VALUES (@F, 6, 100), (@F, 7, 200);
INSERT INTO dbo.fish_location (station_Id, fish_Id, probability, today, stamp) VALUES (@S, @F, 80, 80, GETUTCDATE());
SET @json = dbo.fn_fish_reasoning_json(990604, @F, @at);
SELECT @bad = COUNT(*) FROM OPENJSON(@json, '$.week') w
 WHERE CAST(JSON_VALUE(w.value, '$.date') AS date) <> DATEADD(DAY, CAST(w.[key] AS int), CAST(@at AS date))
    OR CAST(JSON_VALUE(w.value, '$.moonDay') AS int) <> dbo.fn_moon_day(DATEADD(DAY, CAST(w.[key] AS int), @at));
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF   (SELECT COUNT(*) FROM OPENJSON(@json, '$.week')) <> 7
  OR ISNULL(@bad, 1) <> 0
  OR JSON_VALUE(@json, '$.week[0].probability') <> '40'     -- June 28: 80 x 0.5
  OR JSON_VALUE(@json, '$.week[3].probability') <> '80'     -- July 1:  80 x 1
  OR JSON_VALUE(@json, '$.week[0].moonDay') <> JSON_VALUE(@json, '$.moon.day')
   RAISERROR ('TEST 4 FAIL [%dms]: 7 days, own moon day, June 40 then July 80', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 4 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: 7 days; June 28 -> 40, July 1 -> 80'
IF @@TRANCOUNT > 0 ROLLBACK TRAN FRJ_Test4
GO
-- ============================================================================
-- TEST 5: water readings, habitat ranges, spawn months, today's weather
-- ============================================================================
BEGIN TRAN FRJ_Test5
DECLARE @tStart datetime2 = SYSUTCDATETIME(), @ElapsedMs int;
DECLARE @F uniqueidentifier = NEWID(), @S uniqueidentifier = NEWID(), @Fam uniqueidentifier = NEWID(), @R uniqueidentifier;
DECLARE @at datetime2 = '2026-04-15T12:00:00', @json nvarchar(max);
BEGIN TRY  SET NOCOUNT ON;
INSERT INTO dbo.fish_family (Family_id, Family_name, fid, created) VALUES (@Fam, N'Utfrj family5', 900605, SYSUTCDATETIME());
INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, family_Id, created, stamp, fish_moon_sensitive, fish_migrate_pattern)
VALUES (@F, N'Utfrj-fish5', N'Utfrj five', @Fam, SYSUTCDATETIME(), SYSUTCDATETIME(), 0, 0);
SELECT @R = id FROM dbo.fish_Rule WHERE fish_Id = @F AND periodStart = -1 AND periodEnd = -1;
INSERT INTO dbo.real_interval (ri_parent_id, ri_type, ri_min, ri_low, ri_avg, ri_high, ri_max, ri_stamp)
VALUES (@R, 17, 4.0, 8.0, 12.0, 16.0, 22.0, GETUTCDATE()), (@R, 33, 3.0, 5.0, 8.0, 10.0, 14.0, GETUTCDATE());
DELETE FROM dbo.fish_Rule WHERE fish_Id = @F AND periodStart <> -1;
INSERT INTO dbo.fish_Rule (fish_Id, periodStart, periodEnd) VALUES (@F, 4, 5);
INSERT INTO dbo.WaterStation (id, mli, lakeName, locType, locName, locDesc, county, lat, lon, country, state, agency, stamp, supported, sid)
VALUES (@S, 'UTFRJ_005', 'Utfrj Lake', 1, 'Utfrj Station 5', 'Utfrj station', 'Utfrj', 45.0, -75.0, 'CA', 'ON', 'TEST', GETUTCDATE(), 1, 990605);
INSERT INTO dbo.CurrentWaterState (mli, temperature, oxygen, discharge, stamp, iterstamp, sid)
VALUES ('UTFRJ_005', 11.5, 9.0, 3.2, GETUTCDATE(), GETUTCDATE(), 990605);
INSERT INTO dbo.weather_Forecast (link, dt, tm, mli, shortText, tmHigh, tmLow, gpfDay, gpfNight, pop, wind_max_speed, wind_direction)
VALUES (@S, '2026-04-15', '12:00', 'UTFRJ_005', 'Partly cloudy', 14.2, 3.1, 0, 0, 30, 12.0, 'NW');
INSERT INTO dbo.fish_location (station_Id, fish_Id, probability, today, stamp) VALUES (@S, @F, 90, 90, GETUTCDATE());
SET @json = dbo.fn_fish_reasoning_json(990605, @F, @at);
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF   ISNULL(TRY_CONVERT(float, JSON_VALUE(@json, '$.water.temperature')), -1) <> 11.5
  OR TRY_CONVERT(float, JSON_VALUE(@json, '$.water.oxygen')) <> 9
  OR TRY_CONVERT(float, JSON_VALUE(@json, '$.ranges.temperature.avg')) <> 12
  OR TRY_CONVERT(float, JSON_VALUE(@json, '$.ranges.oxygen.max')) <> 14
  OR JSON_VALUE(@json, '$.spawn[0].monthStart')        <> '4'
  OR JSON_VALUE(@json, '$.inSpawnSeason')              <> 'true'
  OR JSON_VALUE(@json, '$.weather.conditions')         <> N'Partly cloudy'
  OR JSON_VALUE(@json, '$.week[0].weather.conditions') <> N'Partly cloudy'
  OR JSON_QUERY(@json, '$.week[1].weather') IS NOT NULL
   RAISERROR ('TEST 5 FAIL [%dms]: water, ranges, spawn and weather blocks', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 5 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: water, ranges, spawn season, weather'
IF @@TRANCOUNT > 0 ROLLBACK TRAN FRJ_Test5
GO
