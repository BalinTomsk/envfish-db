SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for database sizes (sp_database_size_report / fn_database_size_list).
  Uses the real table dbo.DatabaseSize (databaseName 'ut_db'). Each test rolls back its own transaction.

  TEST 1 - a report updates the seeded row and fn_database_size_list shows it
  TEST 2 - an older measurement does not replace a newer one
  TEST 3 - an unknown database is not added
  TEST 4 - the excluded databases are not in the list
*/
SET NOCOUNT ON;
GO
BEGIN TRAN Test01
DECLARE @tStart datetime2 = SYSUTCDATETIME(), @ElapsedMs int, @ok bit = 0;
DECLARE @r TABLE (applied int);
BEGIN TRY
    INSERT INTO dbo.DatabaseSize (databaseName, machineName, engine, sortOrder) VALUES ('ut_db', 'ut_host', 'x', 999);
    INSERT INTO @r EXEC dbo.sp_database_size_report 'ut_db', 'ut_host', 12345, '2026-10-01';
    IF (SELECT applied FROM @r) = 1 AND EXISTS (SELECT 1 FROM dbo.fn_database_size_list()
        WHERE databaseName = 'ut_db' AND sizeBytes = 12345 AND measuredUtc = '2026-10-01') SET @ok = 1;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage, 'Test01' AS ErrorProcedure;
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @ok = 1 PRINT 'TEST 1 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: report updates the row';
ELSE RAISERROR ('TEST 1 FAIL [%dms]: report did not update the row', 16, -1, @ElapsedMs);
ROLLBACK TRAN Test01
GO
BEGIN TRAN Test02
DECLARE @tStart datetime2 = SYSUTCDATETIME(), @ElapsedMs int, @ok bit = 0;
DECLARE @r TABLE (applied int);
BEGIN TRY
    INSERT INTO dbo.DatabaseSize (databaseName, machineName, engine, sortOrder) VALUES ('ut_db', 'ut_host', 'x', 999);
    INSERT INTO @r EXEC dbo.sp_database_size_report 'ut_db', 'ut_host', 200, '2026-10-02';
    DELETE FROM @r;
    INSERT INTO @r EXEC dbo.sp_database_size_report 'ut_db', 'ut_host', 100, '2026-10-01';
    IF (SELECT applied FROM @r) = 0 AND EXISTS (SELECT 1 FROM dbo.DatabaseSize
        WHERE databaseName = 'ut_db' AND sizeBytes = 200) SET @ok = 1;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage, 'Test02' AS ErrorProcedure;
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @ok = 1 PRINT 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: older measurement ignored';
ELSE RAISERROR ('TEST 2 FAIL [%dms]: older measurement replaced a newer one', 16, -1, @ElapsedMs);
ROLLBACK TRAN Test02
GO
BEGIN TRAN Test03
DECLARE @tStart datetime2 = SYSUTCDATETIME(), @ElapsedMs int, @ok bit = 0;
DECLARE @r TABLE (applied int);
BEGIN TRY
    INSERT INTO @r EXEC dbo.sp_database_size_report 'ut_unknown', 'ut_host', 1, '2026-10-01';
    IF (SELECT applied FROM @r) = 0 AND NOT EXISTS (SELECT 1 FROM dbo.DatabaseSize WHERE databaseName = 'ut_unknown')
        SET @ok = 1;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage, 'Test03' AS ErrorProcedure;
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @ok = 1 PRINT 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: unknown database not added';
ELSE RAISERROR ('TEST 3 FAIL [%dms]: unknown database was added', 16, -1, @ElapsedMs);
ROLLBACK TRAN Test03
GO
BEGIN TRAN Test04
DECLARE @tStart datetime2 = SYSUTCDATETIME(), @ElapsedMs int, @ok bit = 0;
BEGIN TRY
    IF NOT EXISTS (SELECT 1 FROM dbo.fn_database_size_list()
        WHERE databaseName IN ('mysql_111487_envfish', 'envmap_bd', 'envionx', 'envionx2')
           OR databaseName LIKE '%staging%') SET @ok = 1;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage, 'Test04' AS ErrorProcedure;
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @ok = 1 PRINT 'TEST 4 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: excluded databases are not listed';
ELSE RAISERROR ('TEST 4 FAIL [%dms]: an excluded database is listed', 16, -1, @ElapsedMs);
ROLLBACK TRAN Test04
GO
