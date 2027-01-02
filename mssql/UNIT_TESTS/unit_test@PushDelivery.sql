SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for the news alerts (envfish-droid P2-16): dbo.push_delivery, dbo.sp_push_delivery_claim,
  dbo.sp_push_delivery_result, dbo.fn_push_device_any. Account deletion: unit_test@AccountDeletion.sql TEST 9.
  Parallel callers: concurrency/PushDeliveryParallel.ps1.
  Each test is its own named transaction, rolled back at the end.

  TEST 1 - a follower is told on every phone; an account that follows something else, or has no phone, is not
  TEST 2 - no second send: not while claimed, not after sent, not after closed
  TEST 3 - nothing old: a story from before the follow, before the phone, or over 3 days old is not sent
  TEST 4 - a story that names a followed water body and a followed fish is one alert, about the water body
  TEST 5 - at most 5 stories per account and UTC day, the newest first; the rest the next day
  TEST 6 - a failed or unreported claim is tried again after 10 and 60 minutes, 3 times in all
  TEST 7 - a claim that was not tried is due again at once and does not count
  TEST 8 - a deleted account is not told
  TEST 9 - @max limits a call; the next call gets the rest
  TEST 10 - empty, broken and repeated stories do no harm
  TEST 11 - rows older than 30 days are deleted, newer ones kept
  TEST 12 - fn_push_device_any: 0 without phones, 1 with one
*/

BEGIN TRAN PN_Test1
DECLARE @All int, @Mine int, @About int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @O uniqueidentifier = NEWID(), @X uniqueidentifier = NEWID(), @L uniqueidentifier = NEWID();
DECLARE @N1 uniqueidentifier = NEWID(), @N2 uniqueidentifier = NEWID(), @J nvarchar(max), @Old datetime2 = DATEADD(DAY, -10, SYSUTCDATETIME());
DECLARE @T1 varchar(4096) = 'pn1:1:' + REPLICATE('a', 140), @T2 varchar(4096) = 'pn1:2:' + REPLICATE('a', 140), @T3 varchar(4096) = 'pn1:3:' + REPLICATE('a', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pn_u1', 0x00000000000000000000000000000000, N'F', N'L', 'pn_u1@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0)
     , (@O, 'pn_o1', 0x00000000000000000000000000000000, N'F', N'L', 'pn_o1@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0)
     , (@X, 'pn_x1', 0x00000000000000000000000000000000, N'F', N'L', 'pn_x1@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
INSERT INTO dbo.lake (lake_id, lake_name, locType) VALUES (@L, N'PN Test Lake', 1);
DECLARE @R TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096));
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target, user_follow_created) VALUES (@U, 1, @L, @Old);
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target, user_follow_created) VALUES (@X, 1, @L, @Old);
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target, user_follow_created) VALUES (@O, 1, NEWID(), @Old);
EXEC dbo.sp_push_device_set @userid=@U, @token=@T1; UPDATE dbo.push_device SET push_device_created = @Old WHERE push_device_token = @T1;
EXEC dbo.sp_push_device_set @userid=@U, @token=@T2; UPDATE dbo.push_device SET push_device_created = @Old WHERE push_device_token = @T2;
EXEC dbo.sp_push_device_set @userid=@O, @token=@T3; UPDATE dbo.push_device SET push_device_created = @Old WHERE push_device_token = @T3;
SET @J = (SELECT * FROM (SELECT @N1 AS newsId, CONVERT(varchar(23), DATEADD(MINUTE, -5, SYSUTCDATETIME()), 126) + 'Z' AS created, @L AS lakeId, JSON_QUERY('[]') AS fishIds) x FOR JSON PATH);
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SELECT @All = COUNT(*), @Mine = COUNT(DISTINCT CASE WHEN userId = CONVERT(char(36), @U) AND newsId = CONVERT(char(36), @N1) THEN token END),
       @About = COUNT(CASE WHEN about = N'PN Test Lake' AND newsId COLLATE Latin1_General_BIN2 = LOWER(newsId) THEN 1 END) FROM @R;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR @All <> 2 OR @Mine <> 2 OR @About <> 2
   RAISERROR ('TEST 1 FAIL: whom to tell %s', 16, -1, @Err)
ELSE
    print 'TEST 1 PASS: a follower is told on every phone, no one else is'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PN_Test2
DECLARE @First int, @While int, @After int, @R1 int, @R2 int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @L uniqueidentifier = NEWID();
DECLARE @N1 uniqueidentifier = NEWID(), @N2 uniqueidentifier = NEWID(), @J nvarchar(max), @Old datetime2 = DATEADD(DAY, -10, SYSUTCDATETIME());
DECLARE @T1 varchar(4096) = 'pn2:1:' + REPLICATE('a', 140), @T2 varchar(4096) = 'pn2:2:' + REPLICATE('a', 140), @T3 varchar(4096) = 'pn2:3:' + REPLICATE('a', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pn_u2', 0x00000000000000000000000000000000, N'F', N'L', 'pn_u2@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
INSERT INTO dbo.lake (lake_id, lake_name, locType) VALUES (@L, N'PN Test Lake', 1);
DECLARE @R TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096)); DECLARE @S TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096)); DECLARE @T TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096));
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target, user_follow_created) VALUES (@U, 1, @L, @Old);
EXEC dbo.sp_push_device_set @userid=@U, @token=@T1; UPDATE dbo.push_device SET push_device_created = @Old WHERE push_device_token = @T1;
SET @J = (SELECT * FROM (SELECT @N1 AS newsId, CONVERT(varchar(23), DATEADD(MINUTE, -5, SYSUTCDATETIME()), 126) + 'Z' AS created, @L AS lakeId, JSON_QUERY('[]') AS fishIds UNION ALL SELECT @N2 AS newsId, CONVERT(varchar(23), DATEADD(MINUTE, -6, SYSUTCDATETIME()), 126) + 'Z' AS created, @L AS lakeId, JSON_QUERY('[]') AS fishIds) x FOR JSON PATH);
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
INSERT INTO @S EXEC dbo.sp_push_delivery_claim @stories=@J;
EXEC dbo.sp_push_delivery_result @news=@N1, @userid=@U, @outcome=1, @result=@R1 OUTPUT;
EXEC dbo.sp_push_delivery_result @news=@N2, @userid=@U, @outcome=2;
EXEC dbo.sp_push_delivery_result @news=@N1, @userid=@U, @outcome=0, @result=@R2 OUTPUT;
UPDATE dbo.push_delivery SET push_delivery_claimed = DATEADD(HOUR, -5, push_delivery_claimed) WHERE push_delivery_userid = @U;
INSERT INTO @T EXEC dbo.sp_push_delivery_claim @stories=@J;
SELECT @First = COUNT(*) FROM @R;
SELECT @While = COUNT(*) FROM @S;
SELECT @After = COUNT(*) FROM @T;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR @First <> 2 OR @While <> 0 OR @After <> 0 OR ISNULL(@R1,0) <> 1 OR ISNULL(@R2,1) <> 0
   RAISERROR ('TEST 2 FAIL: no second send %s', 16, -1, @Err)
ELSE
    print 'TEST 2 PASS: a claimed, sent or closed alert is not sent again'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PN_Test3
DECLARE @All int, @Right int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @O uniqueidentifier = NEWID(), @L uniqueidentifier = NEWID();
DECLARE @N1 uniqueidentifier = NEWID(), @N2 uniqueidentifier = NEWID(), @J nvarchar(max), @Old datetime2 = DATEADD(DAY, -10, SYSUTCDATETIME());
DECLARE @T1 varchar(4096) = 'pn3:1:' + REPLICATE('a', 140), @T2 varchar(4096) = 'pn3:2:' + REPLICATE('a', 140), @T3 varchar(4096) = 'pn3:3:' + REPLICATE('a', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pn_u3', 0x00000000000000000000000000000000, N'F', N'L', 'pn_u3@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0)
     , (@O, 'pn_o3', 0x00000000000000000000000000000000, N'F', N'L', 'pn_o3@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
INSERT INTO dbo.lake (lake_id, lake_name, locType) VALUES (@L, N'PN Test Lake', 1);
DECLARE @N3 uniqueidentifier = NEWID(); DECLARE @R TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096));
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target, user_follow_created) VALUES (@U, 1, @L, @Old);
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target, user_follow_created) VALUES (@O, 1, @L, DATEADD(MINUTE, -30, SYSUTCDATETIME()));
EXEC dbo.sp_push_device_set @userid=@U, @token=@T1; UPDATE dbo.push_device SET push_device_created = @Old WHERE push_device_token = @T1;
EXEC dbo.sp_push_device_set @userid=@U, @token=@T2; UPDATE dbo.push_device SET push_device_created = DATEADD(MINUTE, -30, SYSUTCDATETIME()) WHERE push_device_token = @T2;
EXEC dbo.sp_push_device_set @userid=@O, @token=@T3; UPDATE dbo.push_device SET push_device_created = @Old WHERE push_device_token = @T3;
SET @J = (SELECT * FROM (SELECT @N1 AS newsId, CONVERT(varchar(23), DATEADD(MINUTE, -5, SYSUTCDATETIME()), 126) + 'Z' AS created, @L AS lakeId, JSON_QUERY('[]') AS fishIds UNION ALL SELECT @N2 AS newsId, CONVERT(varchar(23), DATEADD(MINUTE, -60, SYSUTCDATETIME()), 126) + 'Z' AS created, @L AS lakeId, JSON_QUERY('[]') AS fishIds UNION ALL SELECT @N3 AS newsId, CONVERT(varchar(23), DATEADD(MINUTE, -4325, SYSUTCDATETIME()), 126) + 'Z' AS created, @L AS lakeId, JSON_QUERY('[]') AS fishIds) x FOR JSON PATH);
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SELECT @All = COUNT(*), @Right = COUNT(CASE WHEN newsId = CONVERT(char(36), @N1) OR (newsId = CONVERT(char(36), @N2) AND token = @T1) THEN 1 END) FROM @R;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR @All <> 4 OR @Right <> 4
   RAISERROR ('TEST 3 FAIL: nothing old %s', 16, -1, @Err)
ELSE
    print 'TEST 3 PASS: stories from before the follow or the phone are not sent'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PN_Test4
DECLARE @Both int, @Fish int, @All int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @O uniqueidentifier = NEWID(), @L uniqueidentifier = NEWID();
DECLARE @N1 uniqueidentifier = NEWID(), @N2 uniqueidentifier = NEWID(), @J nvarchar(max), @Old datetime2 = DATEADD(DAY, -10, SYSUTCDATETIME());
DECLARE @T1 varchar(4096) = 'pn4:1:' + REPLICATE('a', 140), @T2 varchar(4096) = 'pn4:2:' + REPLICATE('a', 140), @T3 varchar(4096) = 'pn4:3:' + REPLICATE('a', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pn_u4', 0x00000000000000000000000000000000, N'F', N'L', 'pn_u4@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0)
     , (@O, 'pn_o4', 0x00000000000000000000000000000000, N'F', N'L', 'pn_o4@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
INSERT INTO dbo.lake (lake_id, lake_name, locType) VALUES (@L, N'PN Test Lake', 1);
DECLARE @F uniqueidentifier = (SELECT TOP (1) fish_id FROM dbo.fish ORDER BY fish_id); DECLARE @R TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096));
DECLARE @Name nvarchar(64) = (SELECT fish_name FROM dbo.fish WHERE fish_id = @F);
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target, user_follow_created) VALUES (@U, 1, @L, @Old);
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target, user_follow_created) VALUES (@U, 2, @F, @Old);
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target, user_follow_created) VALUES (@O, 2, @F, @Old);
EXEC dbo.sp_push_device_set @userid=@U, @token=@T1; UPDATE dbo.push_device SET push_device_created = @Old WHERE push_device_token = @T1;
EXEC dbo.sp_push_device_set @userid=@O, @token=@T2; UPDATE dbo.push_device SET push_device_created = @Old WHERE push_device_token = @T2;
SET @J = (SELECT * FROM (SELECT @N1 AS newsId, CONVERT(varchar(23), DATEADD(MINUTE, -5, SYSUTCDATETIME()), 126) + 'Z' AS created, @L AS lakeId, JSON_QUERY('["' + CONVERT(char(36), @F) + '"]') AS fishIds) x FOR JSON PATH);
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SELECT @All = COUNT(*), @Both = COUNT(CASE WHEN token = @T1 AND about = N'PN Test Lake' THEN 1 END),
       @Fish = COUNT(CASE WHEN token = @T2 AND about = @Name THEN 1 END) FROM @R;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR @All <> 2 OR @Both <> 1 OR @Fish <> 1
   RAISERROR ('TEST 4 FAIL: one alert %s', 16, -1, @Err)
ELSE
    print 'TEST 4 PASS: a story with a followed lake and fish is one alert'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PN_Test5
DECLARE @Day1 int, @Newest int, @Again int, @Day2 int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @L uniqueidentifier = NEWID();
DECLARE @N1 uniqueidentifier = NEWID(), @N2 uniqueidentifier = NEWID(), @J nvarchar(max), @Old datetime2 = DATEADD(DAY, -10, SYSUTCDATETIME());
DECLARE @T1 varchar(4096) = 'pn5:1:' + REPLICATE('a', 140), @T2 varchar(4096) = 'pn5:2:' + REPLICATE('a', 140), @T3 varchar(4096) = 'pn5:3:' + REPLICATE('a', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pn_u5', 0x00000000000000000000000000000000, N'F', N'L', 'pn_u5@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
INSERT INTO dbo.lake (lake_id, lake_name, locType) VALUES (@L, N'PN Test Lake', 1);
DECLARE @R TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096)); DECLARE @S TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096)); DECLARE @T TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096)); DECLARE @News TABLE (id uniqueidentifier, n int);
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target, user_follow_created) VALUES (@U, 1, @L, @Old);
EXEC dbo.sp_push_device_set @userid=@U, @token=@T1; UPDATE dbo.push_device SET push_device_created = @Old WHERE push_device_token = @T1;
INSERT INTO @News SELECT NEWID(), n FROM (VALUES (1),(2),(3),(4),(5),(6),(7)) v(n);
SET @J = (SELECT id AS newsId, CONVERT(varchar(23), DATEADD(MINUTE, -n, SYSUTCDATETIME()), 126) + 'Z' AS created, @L AS lakeId FROM @News FOR JSON PATH);
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
INSERT INTO @S EXEC dbo.sp_push_delivery_claim @stories=@J;
UPDATE dbo.push_delivery SET push_delivery_created = DATEADD(DAY, -1, push_delivery_created), push_delivery_state = 1 WHERE push_delivery_userid = @U;
INSERT INTO @T EXEC dbo.sp_push_delivery_claim @stories=@J;
SELECT @Day1 = COUNT(*), @Newest = COUNT(CASE WHEN n <= 5 THEN 1 END) FROM @R r JOIN @News w ON w.id = r.newsId;
SELECT @Again = COUNT(*) FROM @S;
SELECT @Day2 = COUNT(*) FROM @T r JOIN @News w ON w.id = r.newsId AND w.n > 5;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR @Day1 <> 5 OR @Newest <> 5 OR @Again <> 0 OR @Day2 <> 2
   RAISERROR ('TEST 5 FAIL: daily limit %s', 16, -1, @Err)
ELSE
    print 'TEST 5 PASS: 5 alerts a day, the newest first, the rest the next day'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PN_Test6
DECLARE @Log varchar(20) = '', @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @L uniqueidentifier = NEWID();
DECLARE @N1 uniqueidentifier = NEWID(), @N2 uniqueidentifier = NEWID(), @J nvarchar(max), @Old datetime2 = DATEADD(DAY, -10, SYSUTCDATETIME());
DECLARE @T1 varchar(4096) = 'pn6:1:' + REPLICATE('a', 140), @T2 varchar(4096) = 'pn6:2:' + REPLICATE('a', 140), @T3 varchar(4096) = 'pn6:3:' + REPLICATE('a', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pn_u6', 0x00000000000000000000000000000000, N'F', N'L', 'pn_u6@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
INSERT INTO dbo.lake (lake_id, lake_name, locType) VALUES (@L, N'PN Test Lake', 1);
DECLARE @R TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096));
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target, user_follow_created) VALUES (@U, 1, @L, @Old);
EXEC dbo.sp_push_device_set @userid=@U, @token=@T1; UPDATE dbo.push_device SET push_device_created = @Old WHERE push_device_token = @T1;
SET @J = (SELECT * FROM (SELECT @N1 AS newsId, CONVERT(varchar(23), DATEADD(MINUTE, -5, SYSUTCDATETIME()), 126) + 'Z' AS created, @L AS lakeId, JSON_QUERY('[]') AS fishIds) x FOR JSON PATH);
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SET @Log += CONVERT(varchar(9), (SELECT COUNT(*) FROM @R)); DELETE FROM @R;
EXEC dbo.sp_push_delivery_result @news=@N1, @userid=@U, @outcome=0;
UPDATE dbo.push_delivery SET push_delivery_claimed = DATEADD(MINUTE, -9, SYSUTCDATETIME()) WHERE push_delivery_userid = @U;
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SET @Log += CONVERT(varchar(9), (SELECT COUNT(*) FROM @R)); DELETE FROM @R;
UPDATE dbo.push_delivery SET push_delivery_claimed = DATEADD(MINUTE, -11, SYSUTCDATETIME()) WHERE push_delivery_userid = @U;
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SET @Log += CONVERT(varchar(9), (SELECT COUNT(*) FROM @R)); DELETE FROM @R;
UPDATE dbo.push_delivery SET push_delivery_claimed = DATEADD(MINUTE, -59, SYSUTCDATETIME()) WHERE push_delivery_userid = @U;
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SET @Log += CONVERT(varchar(9), (SELECT COUNT(*) FROM @R)); DELETE FROM @R;
UPDATE dbo.push_delivery SET push_delivery_claimed = DATEADD(MINUTE, -61, SYSUTCDATETIME()) WHERE push_delivery_userid = @U;
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SET @Log += CONVERT(varchar(9), (SELECT COUNT(*) FROM @R)); DELETE FROM @R;
UPDATE dbo.push_delivery SET push_delivery_claimed = DATEADD(MINUTE, -9999, SYSUTCDATETIME()) WHERE push_delivery_userid = @U;
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SET @Log += CONVERT(varchar(9), (SELECT COUNT(*) FROM @R)); DELETE FROM @R;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR @Log <> '101010'
   RAISERROR ('TEST 6 FAIL: retry %s', 16, -1, @Err)
ELSE
    print 'TEST 6 PASS: a failed alert is tried again after 10 and 60 min, 3 times'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PN_Test7
DECLARE @Log varchar(20) = '', @Tries int, @R1 int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @L uniqueidentifier = NEWID();
DECLARE @N1 uniqueidentifier = NEWID(), @N2 uniqueidentifier = NEWID(), @J nvarchar(max), @Old datetime2 = DATEADD(DAY, -10, SYSUTCDATETIME());
DECLARE @T1 varchar(4096) = 'pn7:1:' + REPLICATE('a', 140), @T2 varchar(4096) = 'pn7:2:' + REPLICATE('a', 140), @T3 varchar(4096) = 'pn7:3:' + REPLICATE('a', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pn_u7', 0x00000000000000000000000000000000, N'F', N'L', 'pn_u7@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
INSERT INTO dbo.lake (lake_id, lake_name, locType) VALUES (@L, N'PN Test Lake', 1);
DECLARE @R TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096));
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target, user_follow_created) VALUES (@U, 1, @L, @Old);
EXEC dbo.sp_push_device_set @userid=@U, @token=@T1; UPDATE dbo.push_device SET push_device_created = @Old WHERE push_device_token = @T1;
SET @J = (SELECT * FROM (SELECT @N1 AS newsId, CONVERT(varchar(23), DATEADD(MINUTE, -5, SYSUTCDATETIME()), 126) + 'Z' AS created, @L AS lakeId, JSON_QUERY('[]') AS fishIds) x FOR JSON PATH);
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SET @Log += CONVERT(varchar(9), (SELECT COUNT(*) FROM @R)); DELETE FROM @R;
EXEC dbo.sp_push_delivery_result @news=@N1, @userid=@U, @outcome=-1, @result=@R1 OUTPUT;
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SET @Log += CONVERT(varchar(9), (SELECT COUNT(*) FROM @R)); DELETE FROM @R;
EXEC dbo.sp_push_delivery_result @news=@N1, @userid=@U, @outcome=-1, @result=@R1 OUTPUT;
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SET @Log += CONVERT(varchar(9), (SELECT COUNT(*) FROM @R)); DELETE FROM @R;
EXEC dbo.sp_push_delivery_result @news=@N1, @userid=@U, @outcome=-1, @result=@R1 OUTPUT;
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SET @Log += CONVERT(varchar(9), (SELECT COUNT(*) FROM @R)); DELETE FROM @R;
EXEC dbo.sp_push_delivery_result @news=@N1, @userid=@U, @outcome=-1, @result=@R1 OUTPUT;
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SET @Log += CONVERT(varchar(9), (SELECT COUNT(*) FROM @R)); DELETE FROM @R;
UPDATE dbo.push_delivery SET push_delivery_claimed = DATEADD(MINUTE, -11, SYSUTCDATETIME()) WHERE push_delivery_userid = @U;
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SET @Log += CONVERT(varchar(9), (SELECT COUNT(*) FROM @R)); DELETE FROM @R;
EXEC dbo.sp_push_delivery_result @news=@N1, @userid=@U, @outcome=-1;
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SET @Log += CONVERT(varchar(9), (SELECT COUNT(*) FROM @R)); DELETE FROM @R;
SELECT @Tries = push_delivery_tries FROM dbo.push_delivery WHERE push_delivery_userid = @U;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR @Log <> '1111111' OR ISNULL(@R1,0) <> 1 OR ISNULL(@Tries,0) <> 2
   RAISERROR ('TEST 7 FAIL: not tried %s', 16, -1, @Err)
ELSE
    print 'TEST 7 PASS: an alert that was not tried is due at once and not counted'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PN_Test8
DECLARE @All int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @L uniqueidentifier = NEWID();
DECLARE @N1 uniqueidentifier = NEWID(), @N2 uniqueidentifier = NEWID(), @J nvarchar(max), @Old datetime2 = DATEADD(DAY, -10, SYSUTCDATETIME());
DECLARE @T1 varchar(4096) = 'pn8:1:' + REPLICATE('a', 140), @T2 varchar(4096) = 'pn8:2:' + REPLICATE('a', 140), @T3 varchar(4096) = 'pn8:3:' + REPLICATE('a', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pn_u8', 0x00000000000000000000000000000000, N'F', N'L', 'pn_u8@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
INSERT INTO dbo.lake (lake_id, lake_name, locType) VALUES (@L, N'PN Test Lake', 1);
DECLARE @R TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096));
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target, user_follow_created) VALUES (@U, 1, @L, @Old);
EXEC dbo.sp_push_device_set @userid=@U, @token=@T1; UPDATE dbo.push_device SET push_device_created = @Old WHERE push_device_token = @T1;
UPDATE dbo.Users SET deleted = 1 WHERE id = @U;
SET @J = (SELECT * FROM (SELECT @N1 AS newsId, CONVERT(varchar(23), DATEADD(MINUTE, -5, SYSUTCDATETIME()), 126) + 'Z' AS created, @L AS lakeId, JSON_QUERY('[]') AS fishIds) x FOR JSON PATH);
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SELECT @All = COUNT(*) FROM @R;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR @All <> 0
   RAISERROR ('TEST 8 FAIL: deleted account %s', 16, -1, @Err)
ELSE
    print 'TEST 8 PASS: a deleted account is not told'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PN_Test9
DECLARE @One int, @Two int, @Three int, @Oldest int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @O uniqueidentifier = NEWID(), @L uniqueidentifier = NEWID();
DECLARE @N1 uniqueidentifier = NEWID(), @N2 uniqueidentifier = NEWID(), @J nvarchar(max), @Old datetime2 = DATEADD(DAY, -10, SYSUTCDATETIME());
DECLARE @T1 varchar(4096) = 'pn9:1:' + REPLICATE('a', 140), @T2 varchar(4096) = 'pn9:2:' + REPLICATE('a', 140), @T3 varchar(4096) = 'pn9:3:' + REPLICATE('a', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pn_u9', 0x00000000000000000000000000000000, N'F', N'L', 'pn_u9@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0)
     , (@O, 'pn_o9', 0x00000000000000000000000000000000, N'F', N'L', 'pn_o9@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
INSERT INTO dbo.lake (lake_id, lake_name, locType) VALUES (@L, N'PN Test Lake', 1);
DECLARE @R TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096)); DECLARE @S TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096)); DECLARE @T TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096));
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target, user_follow_created) VALUES (@U, 1, @L, @Old);
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target, user_follow_created) VALUES (@O, 1, @L, @Old);
EXEC dbo.sp_push_device_set @userid=@U, @token=@T1; UPDATE dbo.push_device SET push_device_created = @Old WHERE push_device_token = @T1;
EXEC dbo.sp_push_device_set @userid=@O, @token=@T2; UPDATE dbo.push_device SET push_device_created = @Old WHERE push_device_token = @T2;
SET @J = (SELECT * FROM (SELECT @N1 AS newsId, CONVERT(varchar(23), DATEADD(MINUTE, -5, SYSUTCDATETIME()), 126) + 'Z' AS created, @L AS lakeId, JSON_QUERY('[]') AS fishIds UNION ALL SELECT @N2 AS newsId, CONVERT(varchar(23), DATEADD(MINUTE, -50, SYSUTCDATETIME()), 126) + 'Z' AS created, @L AS lakeId, JSON_QUERY('[]') AS fishIds) x FOR JSON PATH);
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J, @max=3;
INSERT INTO @S EXEC dbo.sp_push_delivery_claim @stories=@J, @max=3;
INSERT INTO @T EXEC dbo.sp_push_delivery_claim @stories=@J, @max=3;
SELECT @One = COUNT(*), @Oldest = COUNT(CASE WHEN newsId = CONVERT(char(36), @N2) THEN 1 END) FROM @R;
SELECT @Two = COUNT(*) FROM @S;
SELECT @Three = COUNT(*) FROM @T;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR @One <> 3 OR @Oldest <> 2 OR @Two <> 1 OR @Three <> 0
   RAISERROR ('TEST 9 FAIL: batches %s', 16, -1, @Err)
ELSE
    print 'TEST 9 PASS: a call claims at most @max, the next one the rest'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PN_Test10
DECLARE @All int, @None int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @L uniqueidentifier = NEWID();
DECLARE @N1 uniqueidentifier = NEWID(), @N2 uniqueidentifier = NEWID(), @J nvarchar(max), @Old datetime2 = DATEADD(DAY, -10, SYSUTCDATETIME());
DECLARE @T1 varchar(4096) = 'pn10:1:' + REPLICATE('a', 140), @T2 varchar(4096) = 'pn10:2:' + REPLICATE('a', 140), @T3 varchar(4096) = 'pn10:3:' + REPLICATE('a', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pn_u10', 0x00000000000000000000000000000000, N'F', N'L', 'pn_u10@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
INSERT INTO dbo.lake (lake_id, lake_name, locType) VALUES (@L, N'PN Test Lake', 1);
DECLARE @R TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096)); DECLARE @S TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096));
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target, user_follow_created) VALUES (@U, 1, @L, @Old);
EXEC dbo.sp_push_device_set @userid=@U, @token=@T1; UPDATE dbo.push_device SET push_device_created = @Old WHERE push_device_token = @T1;
INSERT INTO @S EXEC dbo.sp_push_delivery_claim @stories=NULL;
INSERT INTO @S EXEC dbo.sp_push_delivery_claim @stories=N'[]';
SET @J = CONCAT(N'[{"newsId":"x","created":"y","lakeId":"z","fishIds":["q"]},{"newsId":"', NEWID(), N'","created":null,"lakeId":"', @L, N'"},{}]');
INSERT INTO @S EXEC dbo.sp_push_delivery_claim @stories=@J;
SET @J = (SELECT * FROM (SELECT @N1 AS newsId, CONVERT(varchar(23), DATEADD(MINUTE, -5, SYSUTCDATETIME()), 126) + 'Z' AS created, @L AS lakeId, JSON_QUERY('[]') AS fishIds UNION ALL SELECT @N1 AS newsId, CONVERT(varchar(23), DATEADD(MINUTE, -5, SYSUTCDATETIME()), 126) + 'Z' AS created, @L AS lakeId, JSON_QUERY('[]') AS fishIds) x FOR JSON PATH);
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SELECT @All = COUNT(*) FROM @R;
SELECT @None = COUNT(*) FROM @S;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR @All <> 1 OR @None <> 0
   RAISERROR ('TEST 10 FAIL: broken stories %s', 16, -1, @Err)
ELSE
    print 'TEST 10 PASS: empty, broken and repeated stories do no harm'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PN_Test11
DECLARE @Gone int, @Kept int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @L uniqueidentifier = NEWID();
DECLARE @N1 uniqueidentifier = NEWID(), @N2 uniqueidentifier = NEWID(), @J nvarchar(max), @Old datetime2 = DATEADD(DAY, -10, SYSUTCDATETIME());
DECLARE @T1 varchar(4096) = 'pn11:1:' + REPLICATE('a', 140), @T2 varchar(4096) = 'pn11:2:' + REPLICATE('a', 140), @T3 varchar(4096) = 'pn11:3:' + REPLICATE('a', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pn_u11', 0x00000000000000000000000000000000, N'F', N'L', 'pn_u11@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
INSERT INTO dbo.lake (lake_id, lake_name, locType) VALUES (@L, N'PN Test Lake', 1);
DECLARE @R TABLE (newsId char(36), userId char(36), about nvarchar(64), token varchar(4096));
INSERT INTO dbo.push_delivery (push_delivery_news, push_delivery_userid, push_delivery_created) VALUES (@N1, @U, DATEADD(DAY, -31, SYSUTCDATETIME())), (@N2, @U, DATEADD(DAY, -29, SYSUTCDATETIME()));
SET @J = N'[]';
INSERT INTO @R EXEC dbo.sp_push_delivery_claim @stories=@J;
SELECT @Gone = COUNT(CASE WHEN push_delivery_news = @N1 THEN 1 END), @Kept = COUNT(CASE WHEN push_delivery_news = @N2 THEN 1 END) FROM dbo.push_delivery WHERE push_delivery_userid = @U;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR @Gone <> 0 OR @Kept <> 1
   RAISERROR ('TEST 11 FAIL: old rows %s', 16, -1, @Err)
ELSE
    print 'TEST 11 PASS: rows older than 30 days are deleted'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN PN_Test12
DECLARE @None bit, @One bit, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @L uniqueidentifier = NEWID();
DECLARE @N1 uniqueidentifier = NEWID(), @N2 uniqueidentifier = NEWID(), @J nvarchar(max), @Old datetime2 = DATEADD(DAY, -10, SYSUTCDATETIME());
DECLARE @T1 varchar(4096) = 'pn12:1:' + REPLICATE('a', 140), @T2 varchar(4096) = 'pn12:2:' + REPLICATE('a', 140), @T3 varchar(4096) = 'pn12:3:' + REPLICATE('a', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'pn_u12', 0x00000000000000000000000000000000, N'F', N'L', 'pn_u12@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
INSERT INTO dbo.lake (lake_id, lake_name, locType) VALUES (@L, N'PN Test Lake', 1);
DELETE FROM dbo.push_device;
SET @None = dbo.fn_push_device_any();
EXEC dbo.sp_push_device_set @userid=@U, @token=@T1; UPDATE dbo.push_device SET push_device_created = @Old WHERE push_device_token = @T1;
SET @One = dbo.fn_push_device_any();
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@None,1) <> 0 OR ISNULL(@One,0) <> 1
   RAISERROR ('TEST 12 FAIL: any phone %s', 16, -1, @Err)
ELSE
    print 'TEST 12 PASS: fn_push_device_any tells whether a phone is registered'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO
