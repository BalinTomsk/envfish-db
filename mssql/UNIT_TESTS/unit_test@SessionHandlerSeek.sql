SET QUOTED_IDENTIFIER ON
GO
/*
  dbo.SessionHandler must be reached by index seek only, and the visit counter must not recount it.

  Production, 2026-12-19..22: 534 ban checks (dbo.IsIpBlocked, docapi /api/v1/ip-block) died as deadlock victims. The
  ban check, spRegisterPageHit and spPersistIpBan scanned all 570k rows, because a filtered index
  (WHERE ip4 IS NOT NULL AND ip4 <> '') is used only when the query itself says ip4 <> ''; and trg_UpdateGlobalConfig
  scanned them again inside each new visitor's insert, while that insert held its locks. A scan and an insert each
  held the page the other wanted. See concurrency/SessionHandlerDeadlocks.ps1 for the many-session reproduction.

  Tests 1-5 read the cached plans, so they need no second session. Tests 6-7: the old recount replaced the value.

  TEST 1 - IsIpBanned seeks                          TEST 5 - trg_UpdateGlobalConfig does not read SessionHandler
  TEST 2 - spRegisterPageHit seeks                   TEST 6 - a new visitor adds 1 to the counter
  TEST 3 - spPersistIpBan seeks                      TEST 7 - a multi-row insert adds one per visitor, none for no IP
  TEST 4 - fn_SessionHandlerTodayConsumedPages seeks TEST 8 - spPersistIpBan bans every row of the IP, and no other
*/
BEGIN TRAN SeekTest1
DECLARE @test_name sysname = N'SeekTest1 [IsIpBanned]', @tStart datetime2 = SYSUTCDATETIME(), @ElapsedMs int, @rst int, @g uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
-- on a nearly empty table a scan is the cheaper plan, so add rows (enough to recompile it)
INSERT INTO dbo.SessionHandler (ip4, userAgent, host, counterPage, baned)
SELECT TOP (3000) CONCAT('198.18.', r / 256, '.', r % 256), REPLICATE('x', 100), 'UT_FILL', 1, 0
  FROM (SELECT ROW_NUMBER() OVER (ORDER BY (SELECT 1)) r FROM sys.all_columns) n;
INSERT INTO dbo.SessionHandler (ip4, userAgent, host, counterPage, baned) VALUES ('192.0.2.11', 'UT_SEEK', 'UT_SEEK', 1, 0);
DECLARE @b bit = dbo.IsIpBanned('192.0.2.11');
WITH XMLNAMESPACES (DEFAULT 'http://schemas.microsoft.com/sqlserver/2004/07/showplan')
SELECT @rst = CASE WHEN SUM(x.reads) > 0 AND SUM(x.scans) = 0 THEN 1 ELSE 0 END
  FROM sys.dm_exec_function_stats q
 CROSS APPLY sys.dm_exec_query_plan(q.plan_handle) p
 CROSS APPLY (SELECT p.query_plan.value('count(//IndexScan/Object[@Table="[SessionHandler]"])', 'int') AS reads
                   , p.query_plan.value('count(//RelOp[@PhysicalOp="Index Scan" or @PhysicalOp="Clustered Index Scan"]/IndexScan/Object[@Table="[SessionHandler]"])', 'int') AS scans) x
 WHERE q.database_id = DB_ID() AND q.object_id = OBJECT_ID(N'dbo.IsIpBanned');
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @rst = 1
    PRINT 'TEST 1 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: IsIpBanned reaches SessionHandler by index seek'
ELSE
    RAISERROR ('TEST 1 FAIL [%dms]: IsIpBanned scans SessionHandler', 16, -1, @ElapsedMs)
IF @@TRANCOUNT > 0 ROLLBACK TRAN SeekTest1
GO
BEGIN TRAN SeekTest2
DECLARE @test_name sysname = N'SeekTest2 [spRegisterPageHit]', @tStart datetime2 = SYSUTCDATETIME(), @ElapsedMs int, @rst int, @g uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
-- on a nearly empty table a scan is the cheaper plan, so add rows (enough to recompile it)
INSERT INTO dbo.SessionHandler (ip4, userAgent, host, counterPage, baned)
SELECT TOP (3000) CONCAT('198.18.', r / 256, '.', r % 256), REPLICATE('x', 100), 'UT_FILL', 1, 0
  FROM (SELECT ROW_NUMBER() OVER (ORDER BY (SELECT 1)) r FROM sys.all_columns) n;
INSERT INTO dbo.SessionHandler (ip4, userAgent, host, counterPage, baned) VALUES ('192.0.2.12', 'UT_SEEK', 'UT_SEEK', 1, 0);
EXEC dbo.spRegisterPageHit 1, N'UT_SEEK', N'UT_SEEK', '192.0.2.12', N'/ut', 0, @g;
WITH XMLNAMESPACES (DEFAULT 'http://schemas.microsoft.com/sqlserver/2004/07/showplan')
SELECT @rst = CASE WHEN SUM(x.reads) > 0 AND SUM(x.scans) = 0 THEN 1 ELSE 0 END
  FROM sys.dm_exec_procedure_stats q
 CROSS APPLY sys.dm_exec_query_plan(q.plan_handle) p
 CROSS APPLY (SELECT p.query_plan.value('count(//IndexScan/Object[@Table="[SessionHandler]"])', 'int') AS reads
                   , p.query_plan.value('count(//RelOp[@PhysicalOp="Index Scan" or @PhysicalOp="Clustered Index Scan"]/IndexScan/Object[@Table="[SessionHandler]"])', 'int') AS scans) x
 WHERE q.database_id = DB_ID() AND q.object_id = OBJECT_ID(N'dbo.spRegisterPageHit');
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @rst = 1
    PRINT 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: spRegisterPageHit reaches SessionHandler by index seek'
ELSE
    RAISERROR ('TEST 2 FAIL [%dms]: spRegisterPageHit scans SessionHandler', 16, -1, @ElapsedMs)
IF @@TRANCOUNT > 0 ROLLBACK TRAN SeekTest2
GO
BEGIN TRAN SeekTest3
DECLARE @test_name sysname = N'SeekTest3 [spPersistIpBan]', @tStart datetime2 = SYSUTCDATETIME(), @ElapsedMs int, @rst int, @g uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
-- on a nearly empty table a scan is the cheaper plan, so add rows (enough to recompile it)
INSERT INTO dbo.SessionHandler (ip4, userAgent, host, counterPage, baned)
SELECT TOP (3000) CONCAT('198.18.', r / 256, '.', r % 256), REPLICATE('x', 100), 'UT_FILL', 1, 0
  FROM (SELECT ROW_NUMBER() OVER (ORDER BY (SELECT 1)) r FROM sys.all_columns) n;
INSERT INTO dbo.SessionHandler (ip4, userAgent, host, counterPage, baned) VALUES ('192.0.2.13', 'UT_SEEK', 'UT_SEEK', 1, 0);
EXEC dbo.spPersistIpBan 1, N'UT_SEEK', N'UT_SEEK', '192.0.2.13', N'/ut', 1, @g;
WITH XMLNAMESPACES (DEFAULT 'http://schemas.microsoft.com/sqlserver/2004/07/showplan')
SELECT @rst = CASE WHEN SUM(x.reads) > 0 AND SUM(x.scans) = 0 THEN 1 ELSE 0 END
  FROM sys.dm_exec_procedure_stats q
 CROSS APPLY sys.dm_exec_query_plan(q.plan_handle) p
 CROSS APPLY (SELECT p.query_plan.value('count(//IndexScan/Object[@Table="[SessionHandler]"])', 'int') AS reads
                   , p.query_plan.value('count(//RelOp[@PhysicalOp="Index Scan" or @PhysicalOp="Clustered Index Scan"]/IndexScan/Object[@Table="[SessionHandler]"])', 'int') AS scans) x
 WHERE q.database_id = DB_ID() AND q.object_id = OBJECT_ID(N'dbo.spPersistIpBan');
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @rst = 1
    PRINT 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: spPersistIpBan reaches SessionHandler by index seek'
ELSE
    RAISERROR ('TEST 3 FAIL [%dms]: spPersistIpBan scans SessionHandler', 16, -1, @ElapsedMs)
IF @@TRANCOUNT > 0 ROLLBACK TRAN SeekTest3
GO
BEGIN TRAN SeekTest4
DECLARE @test_name sysname = N'SeekTest4 [fn_SessionHandlerTodayConsumedPages]', @tStart datetime2 = SYSUTCDATETIME(), @ElapsedMs int, @rst int, @g uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
-- on a nearly empty table a scan is the cheaper plan, so add rows (enough to recompile it)
INSERT INTO dbo.SessionHandler (ip4, userAgent, host, counterPage, baned)
SELECT TOP (3000) CONCAT('198.18.', r / 256, '.', r % 256), REPLICATE('x', 100), 'UT_FILL', 1, 0
  FROM (SELECT ROW_NUMBER() OVER (ORDER BY (SELECT 1)) r FROM sys.all_columns) n;
INSERT INTO dbo.SessionHandler (ip4, userAgent, host, counterPage, baned) VALUES ('192.0.2.14', 'UT_SEEK', 'UT_SEEK', 1, 0);
DECLARE @n int = dbo.fn_SessionHandlerTodayConsumedPages('192.0.2.14', 'UT_SEEK');
WITH XMLNAMESPACES (DEFAULT 'http://schemas.microsoft.com/sqlserver/2004/07/showplan')
SELECT @rst = MIN(p.query_plan.exist('//IndexScan[Object/@Table="[SessionHandler]"]/SeekPredicates//RangeColumns/ColumnReference[@Column="ip4"]') + 0)
  FROM sys.dm_exec_function_stats q
 CROSS APPLY sys.dm_exec_query_plan(q.plan_handle) p
 WHERE q.database_id = DB_ID() AND q.object_id = OBJECT_ID(N'dbo.fn_SessionHandlerTodayConsumedPages');
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @rst = 1
    PRINT 'TEST 4 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: fn_SessionHandlerTodayConsumedPages seeks on the IP'
ELSE
    RAISERROR ('TEST 4 FAIL [%dms]: fn_SessionHandlerTodayConsumedPages reads every row of the host', 16, -1, @ElapsedMs)
IF @@TRANCOUNT > 0 ROLLBACK TRAN SeekTest4
GO
BEGIN TRAN SeekTest5
DECLARE @test_name sysname = N'SeekTest5 [trg_UpdateGlobalConfig]', @tStart datetime2 = SYSUTCDATETIME(), @ElapsedMs int, @rst int, @g uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
INSERT INTO dbo.SessionHandler (ip4, userAgent, host, counterPage, baned) VALUES ('192.0.2.15', 'UT_SEEK', 'UT_SEEK', 1, 0);

WITH XMLNAMESPACES (DEFAULT 'http://schemas.microsoft.com/sqlserver/2004/07/showplan')
SELECT @rst = 1 - MAX(p.query_plan.exist('//IndexScan/Object[@Table="[SessionHandler]"]') + 0)
  FROM sys.dm_exec_trigger_stats q
 CROSS APPLY sys.dm_exec_query_plan(q.plan_handle) p
 WHERE q.database_id = DB_ID() AND q.object_id = OBJECT_ID(N'dbo.trg_UpdateGlobalConfig');
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @rst = 1
    PRINT 'TEST 5 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: trg_UpdateGlobalConfig does not read SessionHandler'
ELSE
    RAISERROR ('TEST 5 FAIL [%dms]: trg_UpdateGlobalConfig recounts SessionHandler inside the insert', 16, -1, @ElapsedMs)
IF @@TRANCOUNT > 0 ROLLBACK TRAN SeekTest5
GO
BEGIN TRAN SeekTest6
DECLARE @test_name sysname = N'SeekTest6 [trg_UpdateGlobalConfig]', @tStart datetime2 = SYSUTCDATETIME(), @ElapsedMs int, @rst int, @g uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
DECLARE @before bigint, @after bigint;
UPDATE dbo.global_configuration SET config_value = '523428' WHERE config_attribute = 'counter';
INSERT INTO dbo.SessionHandler (ip4, userAgent, host, counterPage, baned) VALUES ('192.0.2.16', 'UT_SEEK', 'UT_SEEK', 1, 0);

SELECT @after = TRY_CONVERT(bigint, config_value) FROM dbo.global_configuration WHERE config_attribute = 'counter';
SET @rst = CASE WHEN @after = 523428 + 1 THEN 1 ELSE 0 END;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @rst = 1
    PRINT 'TEST 6 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: a new visitor adds 1 to the counter'
ELSE
    RAISERROR ('TEST 6 FAIL [%dms]: the counter did not grow by 1', 16, -1, @ElapsedMs)
IF @@TRANCOUNT > 0 ROLLBACK TRAN SeekTest6
GO
BEGIN TRAN SeekTest7
DECLARE @test_name sysname = N'SeekTest7 [trg_UpdateGlobalConfig]', @tStart datetime2 = SYSUTCDATETIME(), @ElapsedMs int, @rst int, @g uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
DECLARE @before bigint, @after bigint;
UPDATE dbo.global_configuration SET config_value = '523428' WHERE config_attribute = 'counter';
INSERT INTO dbo.SessionHandler (ip4, userAgent, host, counterPage, baned)
VALUES ('192.0.2.17', 'UT_SEEK', 'UT_SEEK', 1, 0), ('192.0.2.18', 'UT_SEEK', 'UT_SEEK', 1, 0), (NULL, 'UT_SEEK', 'UT_SEEK', 1, 0), ('', 'UT_SEEK', 'UT_SEEK', 1, 0);
SELECT @after = TRY_CONVERT(bigint, config_value) FROM dbo.global_configuration WHERE config_attribute = 'counter';
SET @rst = CASE WHEN @after = 523428 + 2 THEN 1 ELSE 0 END;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @rst = 1
    PRINT 'TEST 7 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: a multi-row insert adds one per visitor and none without an IP'
ELSE
    RAISERROR ('TEST 7 FAIL [%dms]: the counter did not grow by 2', 16, -1, @ElapsedMs)
IF @@TRANCOUNT > 0 ROLLBACK TRAN SeekTest7
GO
BEGIN TRAN SeekTest8
DECLARE @test_name sysname = N'SeekTest8 [spPersistIpBan]', @tStart datetime2 = SYSUTCDATETIME(), @ElapsedMs int, @rst int, @g uniqueidentifier = NEWID();
BEGIN TRY  SET NOCOUNT ON;
INSERT INTO dbo.SessionHandler (ip4, startSess, userAgent, host, counterPage, baned)
VALUES ('192.0.2.19', GETUTCDATE(), 'UT_SEEK', 'UT_SEEK', 1, 0), ('192.0.2.19', GETUTCDATE() - 1, 'UT_SEEK', 'UT_SEEK', 1, 1)
     , ('192.0.2.20', GETUTCDATE(), 'UT_SEEK', 'UT_SEEK', 1, 0), ('', GETUTCDATE(), 'UT_SEEK', 'UT_SEEK', 1, 0);
EXEC dbo.spPersistIpBan 7, N'UT_SEEK', N'UT_SEEK', '192.0.2.19', N'/ut', 1, @g;
SELECT @rst = CASE WHEN SUM(CASE WHEN ip4 = '192.0.2.19' AND baned = 1 AND counterPage = 7 THEN 1 ELSE 0 END) = 2
                     AND COUNT(*) = 4 AND SUM(CAST(baned AS int)) = 2 THEN 1 ELSE 0 END
  FROM dbo.SessionHandler WHERE host = 'UT_SEEK';
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, @test_name AS ErrorProcedure, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @rst = 1
    PRINT 'TEST 8 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: spPersistIpBan bans every row of the IP and no other'
ELSE
    RAISERROR ('TEST 8 FAIL [%dms]: wrong rows were banned', 16, -1, @ElapsedMs)
IF @@TRANCOUNT > 0 ROLLBACK TRAN SeekTest8
GO
