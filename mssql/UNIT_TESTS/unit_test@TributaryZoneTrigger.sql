-- TR_UPD_Tributaries copies a lake's zone and elevation onto the river ends linked to it. It must never clear a river
-- end's zone: not when the lake is in another state, not when the lake has no State (Atlantic Ocean), not when the lake
-- has no zone. Until 2026-12-16 all three wrote NULL and erased zones assigned by /add-zone.
SET NOCOUNT ON;
print 'Unit tests for TR_UPD_Tributaries zone propagation'
GO
BEGIN TRAN Test01
DECLARE @L uniqueidentifier = NEWID(), @R uniqueidentifier = NEWID(), @rst int, @tStart datetime2 = SYSUTCDATETIME(), @ms int;
BEGIN TRY
    INSERT dbo.lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'zz trigger test lake');
    INSERT dbo.lake (Lake_id, locType, lake_name) VALUES (@R, 2, N'zz trigger test river');
    UPDATE dbo.Tributaries SET Lake_id = @L, Country = 'US', State = 'OR', zone = 7 WHERE Main_Lake_id = @R AND side = 32;
    UPDATE dbo.Tributaries SET Country = 'US', State = 'ID', zone = 3 WHERE Main_Lake_id = @L AND side = 16;
    SELECT @rst = zone FROM dbo.Tributaries WHERE Main_Lake_id = @R AND side = 32;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ms = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @rst IS NULL OR @rst <> 7
    RAISERROR ('TEST 1 FAIL [%dms]: a lake in another state must not change the river end zone', 16, -1, @ms)
ELSE
    print 'TEST 1 PASS [' + CAST(@ms AS varchar) + 'ms]: a lake in another state keeps the river end zone'
ROLLBACK TRAN Test01
GO
BEGIN TRAN Test02
DECLARE @L uniqueidentifier = NEWID(), @R uniqueidentifier = NEWID(), @rst int, @tStart datetime2 = SYSUTCDATETIME(), @ms int;
BEGIN TRY
    INSERT dbo.lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'zz trigger test lake');
    INSERT dbo.lake (Lake_id, locType, lake_name) VALUES (@R, 2, N'zz trigger test river');
    UPDATE dbo.Tributaries SET Lake_id = @L, Country = 'CA', State = 'NB', zone = 2 WHERE Main_Lake_id = @R AND side = 32;
    UPDATE dbo.Tributaries SET zone = zone WHERE Main_Lake_id = @L AND side = 16;
    SELECT @rst = zone FROM dbo.Tributaries WHERE Main_Lake_id = @R AND side = 32;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ms = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @rst IS NULL OR @rst <> 2
    RAISERROR ('TEST 2 FAIL [%dms]: a lake with no State must not change the river end zone', 16, -1, @ms)
ELSE
    print 'TEST 2 PASS [' + CAST(@ms AS varchar) + 'ms]: a lake with no State keeps the river end zone'
ROLLBACK TRAN Test02
GO
BEGIN TRAN Test03
DECLARE @L uniqueidentifier = NEWID(), @R uniqueidentifier = NEWID(), @rst int, @tStart datetime2 = SYSUTCDATETIME(), @ms int;
BEGIN TRY
    INSERT dbo.lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'zz trigger test lake');
    INSERT dbo.lake (Lake_id, locType, lake_name) VALUES (@R, 2, N'zz trigger test river');
    UPDATE dbo.Tributaries SET Lake_id = @L, Country = 'US', State = 'ID', zone = 4 WHERE Main_Lake_id = @R AND side = 32;
    UPDATE dbo.Tributaries SET Country = 'US', State = 'ID', zone = NULL WHERE Main_Lake_id = @L AND side = 16;
    SELECT @rst = zone FROM dbo.Tributaries WHERE Main_Lake_id = @R AND side = 32;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ms = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @rst IS NULL OR @rst <> 4
    RAISERROR ('TEST 3 FAIL [%dms]: a same-state lake with no zone must not clear the river end zone', 16, -1, @ms)
ELSE
    print 'TEST 3 PASS [' + CAST(@ms AS varchar) + 'ms]: a same-state lake with no zone keeps the river end zone'
ROLLBACK TRAN Test03
GO
BEGIN TRAN Test04
DECLARE @L uniqueidentifier = NEWID(), @R uniqueidentifier = NEWID(), @rst int, @elev int, @tStart datetime2 = SYSUTCDATETIME(), @ms int;
BEGIN TRY
    INSERT dbo.lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'zz trigger test lake');
    INSERT dbo.lake (Lake_id, locType, lake_name) VALUES (@R, 2, N'zz trigger test river');
    UPDATE dbo.Tributaries SET Lake_id = @L, Country = 'US', State = 'ID', zone = 4 WHERE Main_Lake_id = @R AND side = 32;
    UPDATE dbo.Tributaries SET Country = 'US', State = 'ID', zone = 6, elevation = 1234 WHERE Main_Lake_id = @L AND side = 16;
    SELECT @rst = zone, @elev = elevation FROM dbo.Tributaries WHERE Main_Lake_id = @R AND side = 32;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ms = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());
IF @rst IS NULL OR @rst <> 6 OR @elev IS NULL OR @elev <> 1234
    RAISERROR ('TEST 4 FAIL [%dms]: a same-state lake must still copy its zone and elevation to the river end', 16, -1, @ms)
ELSE
    print 'TEST 4 PASS [' + CAST(@ms AS varchar) + 'ms]: a same-state lake copies its zone and elevation to the river end'
ROLLBACK TRAN Test04
GO
