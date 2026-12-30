SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for dbo.fn_lake_regulation_all_json (docapi GET /api/v1/river/regulation/{guid}/all): every rule that
  applies to a water body (its own, its zones', its province / state's, its country's) in the row format of
  dbo.fn_lake_regulation_json, plus level.

  TEST 1 - an unknown water body is NULL
  TEST 2 - own, zone, province and country rules come back with their level; another zone's rule does not
  TEST 3 - a zone rule about a fish shows only when that fish is on the water body
  TEST 4 - an own rule has every field fn_lake_regulation_json gives it, with the same values
*/
PRINT 'Unit tests for fn_lake_regulation_all_json';
GO
BEGIN TRAN TestRegulationAll1
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    SET @tStart = SYSUTCDATETIME();
    IF dbo.fn_lake_regulation_all_json(NEWID()) IS NULL
        SET @ok = 1;
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 1 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 1 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: an unknown water body is NULL';
ELSE
    RAISERROR ('TEST 1 FAIL [%dms]: an unknown water body is not NULL', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestRegulationAll1
GO

BEGIN TRAN TestRegulationAll2
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @Lake uniqueidentifier = NEWID();
    INSERT INTO dbo.States (state, country, name, shift) VALUES ('ZQ', 'CA', N'UT Province', 0);
    INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@Lake, 1, N'UT All Rules Lake');
    UPDATE dbo.Tributaries SET Country = 'CA', State = 'ZQ', zone = 7 WHERE Main_Lake_id = @Lake AND side = 16;
    INSERT INTO dbo.regulations (regulations_part, resident_type, country, state, zone_id, Lake_id, reg_year, regulations_sport)
    VALUES (N'UT own',     0, 'CA', 'ZQ', NULL, @Lake, 2026, 1),
           (N'UT zone 7',  0, 'CA', 'ZQ', 7,    NULL,  2026, 2),
           (N'UT zone 8',  0, 'CA', 'ZQ', 8,    NULL,  2026, 3),
           (N'UT state',   0, 'CA', 'ZQ', NULL, NULL,  2026, 4),
           (N'UT country', 0, 'CA', NULL, NULL, NULL,  2026, 5);

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_lake_regulation_all_json(@Lake);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    DECLARE @got nvarchar(max) =
        (SELECT STRING_AGG(CAST(CONCAT([level], ':', part, ':', sport, ':', zoneId) AS nvarchar(max)), '|')
                WITHIN GROUP (ORDER BY [level])
           FROM OPENJSON(@doc, '$.regulations')
                WITH ([level] int '$.level', part nvarchar(255) '$.part', sport int '$.sport', zoneId int '$.zoneId')
          WHERE part LIKE N'UT %');
    IF @got = N'1:UT own:1:|2:UT zone 7:2:7|3:UT state:4:|4:UT country:5:'
       AND JSON_VALUE(@doc, '$.regulations[0].part') = N'UT own'       -- the closest level first within a year
       AND JSON_VALUE(@doc, '$.lakeName') = N'UT All Rules Lake'
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@doc, '$.guid')) = @Lake
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 2 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: own, zone, province, country rules with level';
ELSE
    RAISERROR ('TEST 2 FAIL [%dms]: the rules or their levels are wrong', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestRegulationAll2
GO

BEGIN TRAN TestRegulationAll3
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @Lake uniqueidentifier = NEWID(), @Here uniqueidentifier, @Absent uniqueidentifier;
    SELECT TOP 1 @Here = fish_id FROM dbo.fish ORDER BY fish_id;
    SELECT TOP 1 @Absent = fish_id FROM dbo.fish WHERE fish_id <> @Here ORDER BY fish_id;
    INSERT INTO dbo.States (state, country, name, shift) VALUES ('ZQ', 'CA', N'UT Province', 0);
    INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@Lake, 1, N'UT All Rules Lake');
    UPDATE dbo.Tributaries SET Country = 'CA', State = 'ZQ', zone = 7 WHERE Main_Lake_id = @Lake AND side = 16;
    INSERT INTO dbo.lake_fish (lake_id, fish_id, probability) VALUES (@Lake, @Here, 0);
    INSERT INTO dbo.regulations (regulations_part, resident_type, country, state, zone_id, fish_id, reg_year)
    VALUES (N'UT here', 0, 'CA', 'ZQ', 7, @Here, 2026), (N'UT absent', 0, 'CA', 'ZQ', 7, @Absent, 2026);

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_lake_regulation_all_json(@Lake);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    IF @Absent IS NOT NULL
       AND EXISTS (SELECT 1 FROM OPENJSON(@doc, '$.regulations') WITH (part nvarchar(255), fishId varchar(36))
                    WHERE part = N'UT here' AND TRY_CONVERT(uniqueidentifier, fishId) = @Here)
       AND NOT EXISTS (SELECT 1 FROM OPENJSON(@doc, '$.regulations') WITH (part nvarchar(255)) WHERE part = N'UT absent')
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 3 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: a zone rule shows only for fish on the water body';
ELSE
    RAISERROR ('TEST 3 FAIL [%dms]: zone rules are not limited to the fish on the water body', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestRegulationAll3
GO

BEGIN TRAN TestRegulationAll4
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @Lake uniqueidentifier = NEWID();
    INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@Lake, 1, N'UT All Rules Lake');
    INSERT INTO dbo.regulations (regulations_part, resident_type, country, state, Lake_id, reg_year, regulations_date_start,
                                 regulations_date_end, regulations_sport, possession_sport, min_length_cm, slot_min_cm,
                                 slot_max_cm, slot_over_limit, method_flags, day_flags, regulations_code, regulations_text)
    VALUES (N'UT slot', 0, 'CA', 'ON', @Lake, 2026, '2026-05-15', '2026-10-15', 4, 8, 30, 40, 55, 1, 3, 65, 8, N'UT text');

    SET @tStart = SYSUTCDATETIME();
    DECLARE @all nvarchar(max) = JSON_QUERY(dbo.fn_lake_regulation_all_json(@Lake), '$.regulations[0]');
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
    DECLARE @own nvarchar(max) = JSON_QUERY(dbo.fn_lake_regulation_json(@Lake), '$.regulations[0]');

    IF (SELECT COUNT(*) FROM OPENJSON(@own)) > 20
       AND NOT EXISTS (SELECT [key], value, type FROM OPENJSON(@own) EXCEPT SELECT [key], value, type FROM OPENJSON(@all))
       AND (SELECT COUNT(*) FROM OPENJSON(@all)) = (SELECT COUNT(*) FROM OPENJSON(@own)) + 1      -- level
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 4 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 4 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: an own rule has the fn_lake_regulation_json fields';
ELSE
    RAISERROR ('TEST 4 FAIL [%dms]: an own rule differs from fn_lake_regulation_json', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestRegulationAll4
GO
