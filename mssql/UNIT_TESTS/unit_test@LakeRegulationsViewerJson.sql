SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for dbo.fn_lake_regulations_viewer_json (2026-12-19): everything one view of
  Resources/wfRiverViewRegulations.aspx (the public Regulations tab) reads, as one JSON document, so the page can take
  it from docapi (GET /api/v1/river/regulations/{guid}) instead of running up to four queries itself.

  The document carries the page's old reads under the SQL column names: river (the fn_river_view_regulations row),
  header + first_zone (the page's fallback when that row is missing: vw_lake + states, and the first
  fn_GetAllLakeZones zone), rules (fn_lake_regulation_view_rules, newest year first, then species).

  TEST 1 - an unknown water body is NULL
  TEST 2 - river is the fn_river_view_regulations row; no header / first_zone then
  TEST 3 - without that row: river is null, header is the vw_lake + states row, first_zone the first zone
  TEST 4 - rules are fn_lake_regulation_view_rules, newest year first, with the columns the page shows
*/

BEGIN TRAN TestRegulationsViewer1
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    SET @tStart = SYSUTCDATETIME();
    IF dbo.fn_lake_regulations_viewer_json(NEWID()) IS NULL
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
ROLLBACK TRAN TestRegulationsViewer1
GO

BEGIN TRAN TestRegulationsViewer2
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @River uniqueidentifier = NEWID();
    INSERT INTO dbo.States (state, country, name, shift, rules, park_rules, resident_fee, non_resident_fee)
    VALUES ('ZQ', 'CA', N'UT Province', 0, N'UT rules', NULL, N'UT 10', N'UT 55');
    INSERT INTO dbo.lake (lake_id, locType, lake_name, regulations) VALUES (@River, 2, N'UT Regs River 2', N'UT no bait');
    -- TR_Lake_INS gives the new water body its own source (16) row: give it a place
    UPDATE dbo.Tributaries SET Country = 'CA', State = 'ZQ', city = N'UT City', county = N'UT County', zone = 16,
                               location = N'UT location'
     WHERE Main_Lake_id = @River AND side = 16;

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_lake_regulations_viewer_json(@River);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    DECLARE @want TABLE (stateCountry nvarchar(200), [description] nvarchar(max), lake_name nvarchar(max), location nvarchar(max),
                         stateName nvarchar(200), stateRules nvarchar(max), regulations nvarchar(max), zone nvarchar(200),
                         IsException int);
    INSERT INTO @want SELECT TOP 1 stateCountry, [description], lake_name, location, stateName, stateRules, regulations, zone,
                                   IsException
                        FROM dbo.fn_river_view_regulations(@River);

    IF (SELECT COUNT(*) FROM @want) = 1
       AND JSON_VALUE(@doc, '$.river.stateCountry')     = (SELECT stateCountry FROM @want)
       AND JSON_VALUE(@doc, '$.river.description')      = (SELECT [description] FROM @want)
       AND JSON_VALUE(@doc, '$.river.lake_name')        = N'UT Regs River 2'
       AND JSON_VALUE(@doc, '$.river.location')         = (SELECT location FROM @want)
       AND JSON_VALUE(@doc, '$.river.stateName')        = N'UT Province'
       AND JSON_VALUE(@doc, '$.river.stateRules')       = N'UT rules'
       AND JSON_VALUE(@doc, '$.river.stateResidentFee') = N'UT 10'
       AND JSON_VALUE(@doc, '$.river.regulations')      = (SELECT regulations FROM @want)
       AND JSON_VALUE(@doc, '$.river.zone')             = (SELECT zone FROM @want)
       AND JSON_VALUE(@doc, '$.river.IsException')      = '0'
       AND JSON_PATH_EXISTS(@doc, '$.river.stateParkRules') = 1          -- NULLs are written, not left out
       AND JSON_QUERY(@doc, '$.header') IS NULL
       AND JSON_VALUE(@doc, '$.first_zone') IS NULL
       AND (SELECT COUNT(*) FROM OPENJSON(@doc, '$.rules')) = 0
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 2 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: river is the fn_river_view_regulations row, no fallback then';
ELSE
    RAISERROR ('TEST 2 FAIL [%dms]: river does not match fn_river_view_regulations', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestRegulationsViewer2
GO

BEGIN TRAN TestRegulationsViewer3
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @Lake uniqueidentifier = NEWID();
    INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@Lake, 1, N'UT Regs Lake 3');
    -- a source with a zone but no province: fn_river_view_regulations (JOIN states) has no row
    UPDATE dbo.Tributaries SET Country = 'CA', State = NULL, zone = 7 WHERE Main_Lake_id = @Lake AND side = 16;

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_lake_regulations_viewer_json(@Lake);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    IF NOT EXISTS (SELECT 1 FROM dbo.fn_river_view_regulations(@Lake))
       AND JSON_QUERY(@doc, '$.river') IS NULL
       AND JSON_VALUE(@doc, '$.header.lake_name') = N'UT Regs Lake 3'
       AND JSON_VALUE(@doc, '$.header.st') IS NULL
       AND JSON_PATH_EXISTS(@doc, '$.header.stateName') = 1
       AND JSON_VALUE(@doc, '$.header.lake_country') =
           (SELECT TOP 1 NULLIF(source_country, '') FROM dbo.vw_lake WHERE lake_id = @Lake)
       AND JSON_VALUE(@doc, '$.first_zone') =
           (SELECT TOP 1 CAST(zone_id AS varchar(12)) FROM dbo.fn_GetAllLakeZones(@Lake) ORDER BY zone_id)
       AND JSON_VALUE(@doc, '$.first_zone') = '7'
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 3 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: without a source row the header falls back to vw_lake + states and the first zone';
ELSE
    RAISERROR ('TEST 3 FAIL [%dms]: the header fallback does not match vw_lake / fn_GetAllLakeZones', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestRegulationsViewer3
GO

BEGIN TRAN TestRegulationsViewer4
DECLARE @tStart datetime2, @ElapsedMs int, @ok bit = 0;
BEGIN TRY  SET NOCOUNT ON;
    DECLARE @Lake uniqueidentifier = NEWID();
    INSERT INTO dbo.lake (lake_id, locType, lake_name) VALUES (@Lake, 1, N'UT Regs Lake 4');
    UPDATE dbo.Tributaries SET Country = 'CA', State = 'ON' WHERE Main_Lake_id = @Lake AND side = 16;
    INSERT INTO dbo.regulations (regulations_part, resident_type, country, state, Lake_id, reg_year,
                                 regulations_date_start, regulations_date_end, regulations_sport, method_flags,
                                 regulations_code, regulations_link, regulations_text)
    VALUES (N'UT bay', 1, 'CA', 'ON', @Lake, 2025, '2025-05-01', '2025-09-30', 2, 3, NULL, N'https://example.test/r', N'UT old'),
           (N'UT bay', 1, 'CA', 'ON', @Lake, 2026, '2026-05-15', '2026-10-15', 4, NULL, 1, NULL, N'UT new');

    SET @tStart = SYSUTCDATETIME();
    DECLARE @doc nvarchar(max) = dbo.fn_lake_regulations_viewer_json(@Lake);
    SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

    IF (SELECT COUNT(*) FROM OPENJSON(@doc, '$.rules')) = (SELECT COUNT(*) FROM dbo.fn_lake_regulation_view_rules(@Lake))
       AND (SELECT COUNT(*) FROM OPENJSON(@doc, '$.rules')) = 2
       AND JSON_VALUE(@doc, '$.rules[0].reg_year') = '2026'
       AND JSON_VALUE(@doc, '$.rules[0].regulations_code') = '1'
       AND JSON_VALUE(@doc, '$.rules[0].regulations_sport') = '4'
       AND JSON_VALUE(@doc, '$.rules[0].reg_level') = '1'
       AND TRY_CONVERT(uniqueidentifier, JSON_VALUE(@doc, '$.rules[0].Lake_id')) = @Lake
       AND JSON_PATH_EXISTS(@doc, '$.rules[0].regulations_link') = 1
       AND JSON_VALUE(@doc, '$.rules[1].reg_year') = '2025'
       AND JSON_VALUE(@doc, '$.rules[1].regulations_part') = N'UT bay'
       AND JSON_VALUE(@doc, '$.rules[1].resident_type') = '1'
       AND LEFT(JSON_VALUE(@doc, '$.rules[1].regulations_date_start'), 10) = '2025-05-01'
       AND JSON_VALUE(@doc, '$.rules[1].method_flags') = '3'
       AND JSON_VALUE(@doc, '$.rules[1].regulations_link') = N'https://example.test/r'
       AND JSON_VALUE(@doc, '$.rules[1].regulations_text') = N'UT old'
       AND JSON_VALUE(@doc, '$.rules[1].country') = 'CA'
       AND JSON_VALUE(@doc, '$.rules[1].state') = 'ON'
        SET @ok = 1;
END TRY
BEGIN CATCH
    SET @ok = 0; PRINT 'TEST 4 ERROR: ' + ERROR_MESSAGE();
END CATCH
IF @ok = 1
    PRINT 'TEST 4 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: rules are fn_lake_regulation_view_rules, newest year first';
ELSE
    RAISERROR ('TEST 4 FAIL [%dms]: rules do not match fn_lake_regulation_view_rules', 16, -1, @ElapsedMs)
ROLLBACK TRAN TestRegulationsViewer4
GO
