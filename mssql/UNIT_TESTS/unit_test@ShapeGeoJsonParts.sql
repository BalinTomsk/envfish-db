SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for dbo.fn_shape_geojson_parts(@g): one geography as GeoJSON geometries (part, gtype, coordinates),
  coordinates in [lon, lat]. Called by dbo.fn_shapes_bbox_geojson.

  TEST 1 - LineString                          -> one part 0, [lon,lat] order
  TEST 2 - Polygon with an island              -> Polygon with 2 rings
  TEST 3 - MultiLineString and MultiPolygon    -> right nesting depth
  TEST 4 - GeometryCollection                  -> split into parts, the point left out
  TEST 5 - Point                               -> no rows
*/
PRINT 'Unit tests for fn_shape_geojson_parts (geography to GeoJSON geometries)';
GO
-- ============================================================================
-- TEST 1: LineString in [lon,lat], 3 points
-- ============================================================================
BEGIN TRAN SGP_Test1
    declare @test_name sysname = N'SGP_Test1 [fn_shape_geojson_parts] : line'
DECLARE @tStart datetime2, @ElapsedMs int, @ok int = 0;
DECLARE @r TABLE (part int, gtype nvarchar(60), coordinates nvarchar(max));
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

INSERT INTO @r SELECT * FROM dbo.fn_shape_geojson_parts(geography::STGeomFromText('LINESTRING(-66.5 46.1, -66.4 46.2, -66.3 46.25)', 4326));
IF (SELECT COUNT(*) FROM @r WHERE part = 0 AND gtype = 'LineString') = 1
  AND (SELECT COUNT(*) FROM @r r CROSS APPLY OPENJSON(r.coordinates)) = 3
  AND (SELECT TRY_CONVERT(float, JSON_VALUE(coordinates, '$[0][0]')) FROM @r) = -66.5
  AND (SELECT TRY_CONVERT(float, JSON_VALUE(coordinates, '$[0][1]')) FROM @r) = 46.1
    SET @ok = 1;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @ok <> 1
   RAISERROR ('TEST 1 FAIL [%dms]: LineString in [lon,lat], 3 points', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 1 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: LineString in [lon,lat], 3 points'

ROLLBACK TRAN SGP_Test1
GO
-- ============================================================================
-- TEST 2: Polygon with 2 rings
-- ============================================================================
BEGIN TRAN SGP_Test2
    declare @test_name sysname = N'SGP_Test2 [fn_shape_geojson_parts] : island'
DECLARE @tStart datetime2, @ElapsedMs int, @ok int = 0;
DECLARE @r TABLE (part int, gtype nvarchar(60), coordinates nvarchar(max));
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

INSERT INTO @r SELECT * FROM dbo.fn_shape_geojson_parts(geography::STGeomFromText('POLYGON((-66 46, -65.9 46, -65.9 46.1, -66 46.1, -66 46), (-65.97 46.03, -65.97 46.06, -65.93 46.06, -65.93 46.03, -65.97 46.03))', 4326));
IF (SELECT COUNT(*) FROM @r WHERE gtype = 'Polygon') = 1
  AND (SELECT COUNT(*) FROM @r r CROSS APPLY OPENJSON(r.coordinates)) = 2
  AND (SELECT COUNT(*) FROM @r r CROSS APPLY OPENJSON(r.coordinates, '$[0]')) = 5
    SET @ok = 1;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @ok <> 1
   RAISERROR ('TEST 2 FAIL [%dms]: Polygon with 2 rings', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: Polygon with 2 rings'

ROLLBACK TRAN SGP_Test2
GO
-- ============================================================================
-- TEST 3: MultiLineString + MultiPolygon nested right
-- ============================================================================
BEGIN TRAN SGP_Test3
    declare @test_name sysname = N'SGP_Test3 [fn_shape_geojson_parts] : multi'
DECLARE @tStart datetime2, @ElapsedMs int, @ok int = 0;
DECLARE @r TABLE (part int, gtype nvarchar(60), coordinates nvarchar(max));
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

INSERT INTO @r SELECT * FROM dbo.fn_shape_geojson_parts(geography::STGeomFromText('MULTILINESTRING((-66.5 46.1, -66.4 46.2), (-66.3 46.3, -66.2 46.4, -66.1 46.45))', 4326));
INSERT INTO @r SELECT * FROM dbo.fn_shape_geojson_parts(geography::STGeomFromText('MULTIPOLYGON(((-66 46, -65.9 46, -65.9 46.1, -66 46.1, -66 46)), ((-65 47, -64.9 47, -64.9 47.1, -65 47.1, -65 47)))', 4326));
IF EXISTS (SELECT 1 FROM @r r WHERE r.gtype = 'MultiLineString' AND (SELECT COUNT(*) FROM OPENJSON(r.coordinates, '$[1]')) = 3)
  AND EXISTS (SELECT 1 FROM @r r WHERE r.gtype = 'MultiPolygon' AND (SELECT COUNT(*) FROM OPENJSON(r.coordinates)) = 2
                AND TRY_CONVERT(float, JSON_VALUE(r.coordinates, '$[1][0][0][0]')) IS NOT NULL)
    SET @ok = 1;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @ok <> 1
   RAISERROR ('TEST 3 FAIL [%dms]: MultiLineString + MultiPolygon nested right', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: MultiLineString + MultiPolygon nested right'

ROLLBACK TRAN SGP_Test3
GO
-- ============================================================================
-- TEST 4: collection split, point left out
-- ============================================================================
BEGIN TRAN SGP_Test4
    declare @test_name sysname = N'SGP_Test4 [fn_shape_geojson_parts] : collection'
DECLARE @tStart datetime2, @ElapsedMs int, @ok int = 0;
DECLARE @r TABLE (part int, gtype nvarchar(60), coordinates nvarchar(max));
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

INSERT INTO @r SELECT * FROM dbo.fn_shape_geojson_parts(geography::STGeomFromText('GEOMETRYCOLLECTION(POLYGON((-66 46, -65 46, -65 47, -66 47, -66 46)), LINESTRING(-64 46, -63.9 46.1), POINT(-63 46))', 4326));
IF (SELECT COUNT(*) FROM @r) = 2
  AND EXISTS (SELECT 1 FROM @r WHERE gtype = 'Polygon' AND part >= 1 AND ISJSON(coordinates) = 1)
  AND EXISTS (SELECT 1 FROM @r WHERE gtype = 'LineString' AND part >= 1 AND ISJSON(coordinates) = 1)
    SET @ok = 1;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @ok <> 1
   RAISERROR ('TEST 4 FAIL [%dms]: collection split, point left out', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 4 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: collection split, point left out'

ROLLBACK TRAN SGP_Test4
GO
-- ============================================================================
-- TEST 5: a point gives no rows
-- ============================================================================
BEGIN TRAN SGP_Test5
    declare @test_name sysname = N'SGP_Test5 [fn_shape_geojson_parts] : point'
DECLARE @tStart datetime2, @ElapsedMs int, @ok int = 0;
DECLARE @r TABLE (part int, gtype nvarchar(60), coordinates nvarchar(max));
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

INSERT INTO @r SELECT * FROM dbo.fn_shape_geojson_parts(geography::STGeomFromText('POINT(-63 46)', 4326));
IF NOT EXISTS (SELECT 1 FROM @r)
    SET @ok = 1;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

IF @ok <> 1
   RAISERROR ('TEST 5 FAIL [%dms]: a point gives no rows', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 5 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: a point gives no rows'

ROLLBACK TRAN SGP_Test5
GO
