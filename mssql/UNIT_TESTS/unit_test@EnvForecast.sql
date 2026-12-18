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
