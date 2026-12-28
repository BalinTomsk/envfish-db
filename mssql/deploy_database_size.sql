-- Applies DatabaseSize to a live database. Re-runnable. The source of truth is script01/02/08.
SET QUOTED_IDENTIFIER ON
GO
IF OBJECT_ID('dbo.DatabaseSize') IS NULL
BEGIN
CREATE TABLE DatabaseSize
(
    id           uniqueidentifier NOT NULL,
    databaseName varchar(64)   NOT NULL,
    machineName  varchar(64)   NOT NULL,
    engine       varchar(32)   NOT NULL,
    usedBy       varchar(256)  NULL,
    sortOrder    int           NOT NULL,
    sizeBytes    bigint        NULL,        -- NULL until measured
    measuredUtc  datetime2(0)  NULL
)
ALTER TABLE DatabaseSize ADD CONSTRAINT PK_DatabaseSize PRIMARY KEY CLUSTERED (id)
ALTER TABLE DatabaseSize ADD CONSTRAINT DF_DatabaseSize_id DEFAULT NEWSEQUENTIALID() FOR id
CREATE UNIQUE NONCLUSTERED INDEX UK_DatabaseSize_name ON DatabaseSize(databaseName, machineName)
END
GO
-------------------------------------------------------------------------------------------------------------------------------------------------
---  Called by: fishfind-frontend stats/Default.aspx (tab "Databases and sizes").
-------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_database_size_list' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_database_size_list
GO
CREATE FUNCTION dbo.fn_database_size_list()
RETURNS TABLE
AS
RETURN
    SELECT databaseName, machineName, engine, usedBy, sortOrder, sizeBytes, measuredUtc
      FROM dbo.DatabaseSize
GO
-------------------------------------------------------------------------------------------------------------------------------------------------------------
--- Called by: efcs-backend adminservice (DatabaseSizeRepository.ReportAsync) and adminservice/tools/
---   Report-CtrlDatabaseSizes.ps1. Stores the newest size of one database. Only seeded (database, machine) rows
---   are updated; an older measurement never replaces a newer one. Returns applied = 1 when a row changed.
-------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.objects WHERE name = 'sp_database_size_report' AND type IN ('P'))
    DROP PROCEDURE dbo.sp_database_size_report
GO
CREATE PROCEDURE dbo.sp_database_size_report
    @databaseName varchar(64),
    @machineName  varchar(64),
    @sizeBytes    bigint,
    @measuredUtc  datetime2(0)
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.DatabaseSize
       SET sizeBytes = @sizeBytes, measuredUtc = @measuredUtc
     WHERE databaseName = @databaseName AND machineName = @machineName
       AND @sizeBytes >= 0
       AND (measuredUtc IS NULL OR measuredUtc <= @measuredUtc);
    SELECT applied = @@ROWCOUNT;
END
GO
--------------------------------------------------------------------------------------------------------
--- Database sizes: the rows of stats/Default.aspx "Databases and sizes". Start values measured 2026-12-25.
--------------------------------------------------------------------------------------------------------
IF NOT EXISTS (SELECT 1 FROM dbo.DatabaseSize WHERE databaseName = 'production' AND machineName = 'Winhost')
    INSERT INTO dbo.DatabaseSize (databaseName, machineName, engine, usedBy, sortOrder, sizeBytes, measuredUtc)
    VALUES ('production', 'Winhost', 'SQL Server', 'website, docapi, env_service, adminservice', 10, NULL, NULL);
IF NOT EXISTS (SELECT 1 FROM dbo.DatabaseSize WHERE databaseName = 'news' AND machineName = 'Winhost')
    INSERT INTO dbo.DatabaseSize (databaseName, machineName, engine, usedBy, sortOrder, sizeBytes, measuredUtc)
    VALUES ('news', 'Winhost', 'MySQL', 'csnews-env; news_idx reads it', 20, NULL, NULL);
IF NOT EXISTS (SELECT 1 FROM dbo.DatabaseSize WHERE databaseName = 'envdata' AND machineName = 'debian-mysql')
    INSERT INTO dbo.DatabaseSize (databaseName, machineName, engine, usedBy, sortOrder, sizeBytes, measuredUtc)
    VALUES ('envdata', 'debian-mysql', 'MySQL 8.4', 'water and weather pushers, env_service', 30, 1578400481, '2026-12-25');
IF NOT EXISTS (SELECT 1 FROM dbo.DatabaseSize WHERE databaseName = 'envmap' AND machineName = 'debian-mysql')
    INSERT INTO dbo.DatabaseSize (databaseName, machineName, engine, usedBy, sortOrder, sizeBytes, measuredUtc)
    VALUES ('envmap', 'debian-mysql', 'MySQL 8.4', 'envmap service', 40, 5787468431, '2026-12-25');
IF NOT EXISTS (SELECT 1 FROM dbo.DatabaseSize WHERE databaseName = 'envdata' AND machineName = 'CTRL')
    INSERT INTO dbo.DatabaseSize (databaseName, machineName, engine, usedBy, sortOrder, sizeBytes, measuredUtc)
    VALUES ('envdata', 'CTRL', 'MySQL 8.0', 'two way replication db from debian-mysql.envdata - actual weather and water state (60 days) and forecast (7 days)', 50, 1116691497, '2026-12-25');
IF NOT EXISTS (SELECT 1 FROM dbo.DatabaseSize WHERE databaseName = 'envmap' AND machineName = 'CTRL')
    INSERT INTO dbo.DatabaseSize (databaseName, machineName, engine, usedBy, sortOrder, sizeBytes, measuredUtc)
    VALUES ('envmap', 'CTRL', 'MySQL 8.0', 'lake related isolines and service information (fishing spots, ...)', 60, 5508295557, '2026-12-25');
IF NOT EXISTS (SELECT 1 FROM dbo.DatabaseSize WHERE databaseName = 'historical' AND machineName = 'CTRL')
    INSERT INTO dbo.DatabaseSize (databaseName, machineName, engine, usedBy, sortOrder, sizeBytes, measuredUtc)
    VALUES ('historical', 'CTRL', 'MySQL 8.0', 'archive; no service reads it yet', 70, 955630223, '2026-12-25');
IF NOT EXISTS (SELECT 1 FROM dbo.DatabaseSize WHERE databaseName = 'geomap' AND machineName = 'CTRL')
    INSERT INTO dbo.DatabaseSize (databaseName, machineName, engine, usedBy, sortOrder, sizeBytes, measuredUtc)
    VALUES ('geomap', 'CTRL', 'MySQL 8.0', 'modelling', 80, 311921999872, '2026-12-25');
IF NOT EXISTS (SELECT 1 FROM dbo.DatabaseSize WHERE databaseName = 'news_articles, news_articles_bm25' AND machineName = 'CTRL')
    INSERT INTO dbo.DatabaseSize (databaseName, machineName, engine, usedBy, sortOrder, sizeBytes, measuredUtc)
    VALUES ('news_articles, news_articles_bm25', 'CTRL', 'Qdrant', 'news_idx', 90, 536870912, '2026-12-25');
IF NOT EXISTS (SELECT 1 FROM dbo.DatabaseSize WHERE databaseName = 'SQLite files (accounts mirror, keys)' AND machineName = 'debian-cproxy')
    INSERT INTO dbo.DatabaseSize (databaseName, machineName, engine, usedBy, sortOrder, sizeBytes, measuredUtc)
    VALUES ('SQLite files (accounts mirror, keys)', 'debian-cproxy', 'SQLite', 'cproxy; mproxy reads the accounts mirror', 100, NULL, NULL);
GO
