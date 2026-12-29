SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for push device tokens (envfish-droid P2-15): dbo.push_device, dbo.sp_push_device_set,
  dbo.sp_push_device_remove. Account deletion: unit_test@AccountDeletion.sql TEST 8.
  Each test is its own named transaction, rolled back at the end.

  TEST 1 - register, and again: one row, the first time is kept, the last time moves on
  TEST 2 - a token another account had moves to the new one and starts its time again
  TEST 3 - tokens that differ only in letter case are two devices
  TEST 4 - the 11th device replaces the one registered longest ago; other accounts keep theirs
  TEST 5 - remove: only the caller's own token; again, or after the token moved, changes nothing
  TEST 6 - a deleted and an unknown account cannot register, and take no token from its owner
  TEST 7 - an empty, short, too long or NULL token is refused, never stored cut off
  TEST 8 - a 4096-character token is stored whole
*/

BEGIN TRAN PD_Test1
DECLARE @R1 int, @R2 int, @Rows int, @Created datetime2, @Seen datetime2, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @T varchar(max) = 'pd1:' + REPLICATE('a', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pd_u1', 0x00000000000000000000000000000000, N'F', N'L', 'pd_u1@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
EXEC dbo.sp_push_device_set @userid=@U, @token=@T, @result=@R1 OUTPUT;
UPDATE dbo.push_device SET push_device_created = '20260101', push_device_seen = '20260101' WHERE push_device_userid = @U;
EXEC dbo.sp_push_device_set @userid=@U, @token=@T, @result=@R2 OUTPUT;
SELECT @Rows = COUNT(*), @Created = MIN(push_device_created), @Seen = MIN(push_device_seen)
  FROM dbo.push_device WHERE push_device_userid = @U AND push_device_token = @T;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R1,0) <> 1 OR ISNULL(@R2,0) <> 1 OR @Rows <> 1 OR @Created <> '20260101' OR @Seen <= '20260101'
   RAISERROR ('TEST 1 FAIL: register twice %s', 16, -1, @Err)
ELSE
    print 'TEST 1 PASS: registering twice keeps one row and its first time'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PD_Test2
DECLARE @R int, @Rows int, @Mine int, @Created datetime2, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @O uniqueidentifier = NEWID(), @T varchar(max) = 'pd2:' + REPLICATE('a', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pd_u2', 0x00000000000000000000000000000000, N'F', N'L', 'pd_u2@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0)
     , (@O, 'pd_o2', 0x00000000000000000000000000000000, N'F', N'L', 'pd_o2@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
EXEC dbo.sp_push_device_set @userid=@U, @token=@T;
UPDATE dbo.push_device SET push_device_created = '20260101' WHERE push_device_userid = @U;
EXEC dbo.sp_push_device_set @userid=@O, @token=@T, @result=@R OUTPUT;
SELECT @Rows = COUNT(*) FROM dbo.push_device WHERE push_device_token = @T;
SELECT @Mine = COUNT(*), @Created = MIN(push_device_created) FROM dbo.push_device WHERE push_device_userid = @O;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R,0) <> 1 OR @Rows <> 1 OR @Mine <> 1 OR @Created = '20260101'
   RAISERROR ('TEST 2 FAIL: token of another account %s', 16, -1, @Err)
ELSE
    print 'TEST 2 PASS: a token moves to the account that registers it'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PD_Test3
DECLARE @Rows int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @O uniqueidentifier = NEWID();
DECLARE @T1 varchar(max) = 'pd3:' + REPLICATE('a', 140), @T2 varchar(max) = 'pd3:' + REPLICATE('A', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pd_u3', 0x00000000000000000000000000000000, N'F', N'L', 'pd_u3@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0)
     , (@O, 'pd_o3', 0x00000000000000000000000000000000, N'F', N'L', 'pd_o3@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
EXEC dbo.sp_push_device_set @userid=@U, @token=@T1;
EXEC dbo.sp_push_device_set @userid=@O, @token=@T2;
EXEC dbo.sp_push_device_remove @userid=@U, @token=@T2;
SELECT @Rows = COUNT(*) FROM dbo.push_device WHERE push_device_userid IN (@U, @O);
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR @Rows <> 2
   RAISERROR ('TEST 3 FAIL: letter case %s', 16, -1, @Err)
ELSE
    print 'TEST 3 PASS: tokens that differ only in case are two devices'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PD_Test4
DECLARE @R int, @Rows int, @Oldest int, @Newest int, @Other int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @O uniqueidentifier = NEWID(), @i int = 1, @T varchar(max);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pd_u4', 0x00000000000000000000000000000000, N'F', N'L', 'pd_u4@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0)
     , (@O, 'pd_o4', 0x00000000000000000000000000000000, N'F', N'L', 'pd_o4@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
EXEC dbo.sp_push_device_set @userid=@O, @token='pd4:other-account-0000000000000000000000';
WHILE @i <= 10
BEGIN
    SET @T = CONCAT('pd4:', @i, ':', REPLICATE('a', 140));
    EXEC dbo.sp_push_device_set @userid=@U, @token=@T;
    UPDATE dbo.push_device SET push_device_seen = DATEADD(DAY, @i, '20260101') WHERE push_device_userid = @U AND push_device_token = @T;
    SET @i += 1;
END
-- number 1 is registered again, so number 2 is now the one registered longest ago
SET @T = CONCAT('pd4:1:', REPLICATE('a', 140));  EXEC dbo.sp_push_device_set @userid=@U, @token=@T;
SET @T = CONCAT('pd4:11:', REPLICATE('a', 140)); EXEC dbo.sp_push_device_set @userid=@U, @token=@T, @result=@R OUTPUT;
SELECT @Rows = COUNT(*), @Oldest = COUNT(CASE WHEN push_device_token LIKE 'pd4:2:%' THEN 1 END),
       @Newest = COUNT(CASE WHEN push_device_token LIKE 'pd4:1:%' OR push_device_token LIKE 'pd4:11:%' THEN 1 END)
  FROM dbo.push_device WHERE push_device_userid = @U;
SELECT @Other = COUNT(*) FROM dbo.push_device WHERE push_device_userid = @O;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R,0) <> 1 OR @Rows <> 10 OR @Oldest <> 0 OR @Newest <> 2 OR @Other <> 1
   RAISERROR ('TEST 4 FAIL: 10 devices %s', 16, -1, @Err)
ELSE
    print 'TEST 4 PASS: an 11th device replaces the oldest of that account'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PD_Test5
DECLARE @R1 int, @R2 int, @R3 int, @R4 int, @Left int, @Rows int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @O uniqueidentifier = NEWID();
DECLARE @T varchar(max) = 'pd5:' + REPLICATE('a', 140), @M varchar(max) = 'pd5:' + REPLICATE('m', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pd_u5', 0x00000000000000000000000000000000, N'F', N'L', 'pd_u5@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0)
     , (@O, 'pd_o5', 0x00000000000000000000000000000000, N'F', N'L', 'pd_o5@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
EXEC dbo.sp_push_device_set @userid=@U, @token=@T;
EXEC dbo.sp_push_device_set @userid=@U, @token=@M;
EXEC dbo.sp_push_device_set @userid=@O, @token=@M;                          -- moved to @O
EXEC dbo.sp_push_device_remove @userid=@O, @token=@T, @result=@R1 OUTPUT;   -- not theirs
EXEC dbo.sp_push_device_remove @userid=@U, @token=@M, @result=@R2 OUTPUT;   -- no longer theirs
SELECT @Left = COUNT(*) FROM dbo.push_device WHERE push_device_userid IN (@U, @O);
EXEC dbo.sp_push_device_remove @userid=@U, @token=@T, @result=@R3 OUTPUT;
EXEC dbo.sp_push_device_remove @userid=@U, @token=@T, @result=@R4 OUTPUT;
SELECT @Rows = COUNT(*) FROM dbo.push_device WHERE push_device_userid IN (@U, @O);
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R1,9) <> 0 OR ISNULL(@R2,9) <> 0 OR @Left <> 2 OR ISNULL(@R3,9) <> 1 OR ISNULL(@R4,9) <> 0 OR @Rows <> 1
   RAISERROR ('TEST 5 FAIL: remove %s', 16, -1, @Err)
ELSE
    print 'TEST 5 PASS: only the owner removes a token, twice is harmless'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PD_Test6
DECLARE @R1 int, @R2 int, @R3 int, @Rows int, @Kept int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @D uniqueidentifier = NEWID(), @X uniqueidentifier = NEWID(), @T varchar(max) = 'pd6:' + REPLICATE('a', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pd_u6', 0x00000000000000000000000000000000, N'F', N'L', 'pd_u6@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0)
     , (@D, 'pd_d6', 0x00000000000000000000000000000000, N'F', N'L', 'pd_d6@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 1);
EXEC dbo.sp_push_device_set @userid=@U, @token=@T;
EXEC dbo.sp_push_device_set @userid=@D, @token=@T, @result=@R1 OUTPUT;
EXEC dbo.sp_push_device_set @userid=@X, @token=@T, @result=@R2 OUTPUT;
EXEC dbo.sp_push_device_set @userid=NULL, @token=@T, @result=@R3 OUTPUT;
SELECT @Rows = COUNT(*), @Kept = COUNT(CASE WHEN push_device_userid = @U THEN 1 END) FROM dbo.push_device WHERE push_device_token = @T;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R1,0) <> -3 OR ISNULL(@R2,0) <> -3 OR ISNULL(@R3,0) <> -3 OR @Rows <> 1 OR @Kept <> 1
   RAISERROR ('TEST 6 FAIL: deleted account %s', 16, -1, @Err)
ELSE
    print 'TEST 6 PASS: deleted and unknown accounts cannot register'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PD_Test7
DECLARE @R1 int, @R2 int, @R3 int, @R4 int, @Rows int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @Long varchar(max) = REPLICATE(CONVERT(varchar(max), 'x'), 4097);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pd_u7', 0x00000000000000000000000000000000, N'F', N'L', 'pd_u7@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
EXEC dbo.sp_push_device_set @userid=@U, @token='', @result=@R1 OUTPUT;
EXEC dbo.sp_push_device_set @userid=@U, @token='short', @result=@R2 OUTPUT;
EXEC dbo.sp_push_device_set @userid=@U, @token=@Long, @result=@R3 OUTPUT;
EXEC dbo.sp_push_device_set @userid=@U, @token=NULL, @result=@R4 OUTPUT;
SELECT @Rows = COUNT(*) FROM dbo.push_device WHERE push_device_userid = @U;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R1,0) <> -2 OR ISNULL(@R2,0) <> -2 OR ISNULL(@R3,0) <> -2 OR ISNULL(@R4,0) <> -2 OR @Rows <> 0
   RAISERROR ('TEST 7 FAIL: bad token %s', 16, -1, @Err)
ELSE
    print 'TEST 7 PASS: empty, short and too long tokens are refused'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PD_Test8
DECLARE @R int, @Rows int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @T varchar(max) = REPLICATE(CONVERT(varchar(max), 'x'), 4096);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pd_u8', 0x00000000000000000000000000000000, N'F', N'L', 'pd_u8@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
EXEC dbo.sp_push_device_set @userid=@U, @token=@T, @result=@R OUTPUT;
SELECT @Rows = COUNT(*) FROM dbo.push_device WHERE push_device_userid = @U AND DATALENGTH(push_device_token) = 4096;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R,0) <> 1 OR @Rows <> 1
   RAISERROR ('TEST 8 FAIL: longest token %s', 16, -1, @Err)
ELSE
    print 'TEST 8 PASS: a 4096-character token is stored whole'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO
