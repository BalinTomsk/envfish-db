SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for account deletion (envfish-droid P4-04): dbo.account_deletion, dbo.sp_account_deletion_request,
  dbo.sp_account_deletion_complete, dbo.fn_account_deletion_list.
  Each test is its own named transaction, rolled back at the end.

  TEST 1 - a request disables the account at once, unlinks its sign-in and keys, and is queued once
  TEST 2 - an admin account and an unknown account are refused; nothing changes
  TEST 3 - only an admin completes, and only an account that asked
  TEST 4 - private and unfinished catch logs go with their photos; a shared catch stays without its hidden photos
  TEST 5 - spots, follows, messages both ways, blocks, likes and open species suggestions go
  TEST 6 - live comments stay under "Deleted user"; comments the author had deleted are erased
  TEST 7 - the Users row and its copies keep no name, e-mail, phone or address; a second run changes nothing
  TEST 8 - push devices go at the request, not 30 days later; completing removes any left; others keep theirs
  TEST 9 - completing a deletion deletes the account's news alerts; others keep theirs
*/

BEGIN TRAN AD_Test1
DECLARE @R1 int, @R2 int, @Deleted bit, @Links int, @Keys int, @Rows int, @Listed int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U1 uniqueidentifier = NEWID();
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U1, 'ad_angler', 0x00000000000000000000000000000000, N'F', N'L', 'ad1@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
INSERT INTO dbo.UserExternalLogin (userId, provider, providerUserId) VALUES (@U1, 'Google', 'ad-test-sub-1');
INSERT INTO dbo.user_mcp_key (user_mcp_key_id, user_mcp_key_userid, user_mcp_key_label, user_mcp_key_sha256) VALUES (NEWID(), @U1, N'ad', REPLICATE('a', 64));

EXEC dbo.sp_account_deletion_request @userid=@U1, @source='app', @result=@R1 OUTPUT;
EXEC dbo.sp_account_deletion_request @userid=@U1, @source='web', @result=@R2 OUTPUT;
SELECT @Deleted = deleted FROM dbo.Users WHERE id = @U1 AND deletedUtc IS NOT NULL;
SELECT @Links = COUNT(*) FROM dbo.UserExternalLogin WHERE userId = @U1;
SELECT @Keys = COUNT(*) FROM dbo.user_mcp_key WHERE user_mcp_key_userid = @U1;
SELECT @Rows = COUNT(*) FROM dbo.account_deletion WHERE account_deletion_userid = @U1 AND account_deletion_source = 'app' AND account_deletion_completed IS NULL;
SELECT @Listed = COUNT(*) FROM dbo.fn_account_deletion_list() WHERE userid = @U1 AND due > requested;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R1,0) <> 1 OR ISNULL(@R2,0) <> 1 OR ISNULL(@Deleted,0) <> 1 OR @Links <> 0 OR @Keys <> 0 OR @Rows <> 1 OR @Listed <> 1
   RAISERROR ('TEST 1 FAIL: deletion request %s', 16, -1, @Err)
ELSE
    print 'TEST 1 PASS: request disables the account and queues it once'
ROLLBACK TRAN
GO

BEGIN TRAN AD_Test2
DECLARE @R1 int, @R2 int, @Deleted bit, @Rows int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @A uniqueidentifier = NEWID(), @X uniqueidentifier = NEWID();
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
VALUES (@A, 'ad_admin', 0x00000000000000000000000000000000, N'F', N'L', 'ad2@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 255, 47);

EXEC dbo.sp_account_deletion_request @userid=@A, @source='app', @result=@R1 OUTPUT;
EXEC dbo.sp_account_deletion_request @userid=@X, @source='app', @result=@R2 OUTPUT;
SELECT @Deleted = deleted FROM dbo.Users WHERE id = @A;
SELECT @Rows = COUNT(*) FROM dbo.account_deletion WHERE account_deletion_userid IN (@A, @X);
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R1,0) <> -2 OR ISNULL(@R2,0) <> -3 OR ISNULL(@Deleted,1) <> 0 OR @Rows <> 0
   RAISERROR ('TEST 2 FAIL: refused requests %s', 16, -1, @Err)
ELSE
    print 'TEST 2 PASS: admin and unknown accounts are not queued'
ROLLBACK TRAN
GO

BEGIN TRAN AD_Test3
DECLARE @R0 int, @R1 int, @R2 int, @R3 int, @Spots int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @O uniqueidentifier = NEWID(), @A uniqueidentifier = NEWID();
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
VALUES (@U, 'ad_u3', 0x00000000000000000000000000000000, N'F', N'L', 'ad3@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 0, 1)
     , (@O, 'ad_o3', 0x00000000000000000000000000000000, N'F', N'L', 'ad3o@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 0, 1)
     , (@A, 'ad_a3', 0x00000000000000000000000000000000, N'F', N'L', 'ad3a@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 255, 47);
INSERT INTO dbo.user_spot (user_spot_id, user_spot_userid, user_spot_name, user_spot_lat, user_spot_lon) VALUES (NEWID(), @U, N'dock', 43, -80);

EXEC dbo.sp_account_deletion_complete @actor=@A, @userid=@U, @result=@R0 OUTPUT;   -- has not asked
EXEC dbo.sp_account_deletion_request @userid=@U, @source='app', @result=@R1 OUTPUT;
EXEC dbo.sp_account_deletion_complete @actor=@O, @userid=@U, @result=@R2 OUTPUT;   -- not an admin
EXEC dbo.sp_account_deletion_complete @actor=NULL, @userid=@U, @result=@R3 OUTPUT;
SELECT @Spots = COUNT(*) FROM dbo.user_spot WHERE user_spot_userid = @U;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R0,0) <> -2 OR ISNULL(@R2,0) <> -1 OR ISNULL(@R3,0) <> -1 OR @Spots <> 1
   RAISERROR ('TEST 3 FAIL: completion guards %s', 16, -1, @Err)
ELSE
    print 'TEST 3 PASS: only an admin completes, only for an account that asked'
ROLLBACK TRAN
GO

BEGIN TRAN AD_Test4
DECLARE @R1 int, @R2 int, @Kept int, @Gone int, @Visible int, @Hidden int, @PrivPhotos int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @A uniqueidentifier = NEWID(), @L uniqueidentifier = NEWID();
DECLARE @Priv uniqueidentifier = NEWID(), @Stub uniqueidentifier = NEWID(), @Dated uniqueidentifier = NEWID(), @Pictured uniqueidentifier = NEWID();
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
VALUES (@U, 'ad_u4', 0x00000000000000000000000000000000, N'F', N'L', 'ad4@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 0, 1)
     , (@A, 'ad_a4', 0x00000000000000000000000000000000, N'F', N'L', 'ad4a@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 255, 47);
INSERT INTO dbo.catch_memo (catch_memo_id, catch_memo_lake_id, catch_memo_userid, catch_memo_private, catch_memo_catch_date)
VALUES (@Priv, @L, @U, 1, SYSUTCDATETIME()), (@Stub, @L, @U, 0, NULL), (@Dated, @L, @U, 0, SYSUTCDATETIME()), (@Pictured, @L, @U, 0, NULL);
INSERT INTO dbo.catch_memo_photo (catch_memo_photo_id, catch_memo_photo_memoid, catch_memo_photo_pic, catch_memo_photo_hidden)
VALUES (NEWID(), @Priv, 0x01, 0), (NEWID(), @Stub, 0x01, 1), (NEWID(), @Dated, 0x01, 1), (NEWID(), @Pictured, 0x01, 0);

EXEC dbo.sp_account_deletion_request @userid=@U, @source='app', @result=@R1 OUTPUT;
EXEC dbo.sp_account_deletion_complete @actor=@A, @userid=@U, @result=@R2 OUTPUT;
SELECT @Kept = COUNT(*) FROM dbo.catch_memo WHERE catch_memo_id IN (@Dated, @Pictured);
SELECT @Gone = COUNT(*) FROM dbo.catch_memo WHERE catch_memo_id IN (@Priv, @Stub);
SELECT @Visible = COUNT(*) FROM dbo.catch_memo_photo WHERE catch_memo_photo_memoid = @Pictured;
SELECT @Hidden = COUNT(*) FROM dbo.catch_memo_photo WHERE catch_memo_photo_memoid = @Dated;
SELECT @PrivPhotos = COUNT(*) FROM dbo.catch_memo_photo WHERE catch_memo_photo_memoid IN (@Priv, @Stub);
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R2,0) <> 1 OR @Kept <> 2 OR @Gone <> 0 OR @Visible <> 1 OR @Hidden <> 0 OR @PrivPhotos <> 0
   RAISERROR ('TEST 4 FAIL: catch logs %s', 16, -1, @Err)
ELSE
    print 'TEST 4 PASS: private catches go, shared ones stay without hidden photos'
ROLLBACK TRAN
GO

BEGIN TRAN AD_Test5
DECLARE @R1 int, @R2 int, @Left int, @Others int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @O uniqueidentifier = NEWID(), @A uniqueidentifier = NEWID(), @L uniqueidentifier = NEWID();
DECLARE @M uniqueidentifier = NEWID(), @P uniqueidentifier = NEWID();
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
VALUES (@U, 'ad_u5', 0x00000000000000000000000000000000, N'F', N'L', 'ad5@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 0, 1)
     , (@O, 'ad_o5', 0x00000000000000000000000000000000, N'F', N'L', 'ad5o@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 0, 1)
     , (@A, 'ad_a5', 0x00000000000000000000000000000000, N'F', N'L', 'ad5a@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 255, 47);
INSERT INTO dbo.user_spot (user_spot_id, user_spot_userid, user_spot_name, user_spot_lat, user_spot_lon) VALUES (NEWID(), @U, N'dock', 43, -80), (NEWID(), @O, N'other dock', 43, -80);
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target) VALUES (@U, 1, @L), (@O, 1, @L);
INSERT INTO dbo.user_message (user_message_id, user_message_from, user_message_to, user_message_text) VALUES (NEWID(), @U, @O, N'out'), (NEWID(), @O, @U, N'in'), (NEWID(), @O, @A, N'not theirs');
INSERT INTO dbo.user_message_block (user_message_block_userid, user_message_block_blockedid) VALUES (@U, @O), (@O, @U), (@O, @A);
INSERT INTO dbo.user_send_ban (user_send_ban_userid) VALUES (@U);
INSERT INTO dbo.catch_memo (catch_memo_id, catch_memo_lake_id, catch_memo_userid, catch_memo_private, catch_memo_catch_date) VALUES (@M, @L, @O, 0, SYSUTCDATETIME());
INSERT INTO dbo.catch_memo_photo (catch_memo_photo_id, catch_memo_photo_memoid, catch_memo_photo_pic) VALUES (@P, @M, 0x01);
INSERT INTO dbo.catch_memo_photo_like (catch_memo_photo_like_photoid, catch_memo_photo_like_userid) VALUES (@P, @U), (@P, @O);
INSERT INTO dbo.catch_pending_fish (catch_pending_fish_id, catch_pending_fish_lake_id, catch_pending_fish_userid, catch_pending_fish_name) VALUES (NEWID(), @L, @U, N'open'), (NEWID(), @L, @O, N'other');

EXEC dbo.sp_account_deletion_request @userid=@U, @source='app', @result=@R1 OUTPUT;
EXEC dbo.sp_account_deletion_complete @actor=@A, @userid=@U, @result=@R2 OUTPUT;
SELECT @Left = (SELECT COUNT(*) FROM dbo.user_spot WHERE user_spot_userid = @U)
             + (SELECT COUNT(*) FROM dbo.user_follow WHERE user_follow_userid = @U)
             + (SELECT COUNT(*) FROM dbo.user_message WHERE @U IN (user_message_from, user_message_to))
             + (SELECT COUNT(*) FROM dbo.user_message_block WHERE @U IN (user_message_block_userid, user_message_block_blockedid))
             + (SELECT COUNT(*) FROM dbo.user_send_ban WHERE user_send_ban_userid = @U)
             + (SELECT COUNT(*) FROM dbo.catch_memo_photo_like WHERE catch_memo_photo_like_userid = @U)
             + (SELECT COUNT(*) FROM dbo.catch_pending_fish WHERE catch_pending_fish_userid = @U);
SELECT @Others = (SELECT COUNT(*) FROM dbo.user_spot WHERE user_spot_userid = @O)
               + (SELECT COUNT(*) FROM dbo.user_follow WHERE user_follow_userid = @O)
               + (SELECT COUNT(*) FROM dbo.user_message WHERE user_message_from = @O AND user_message_to = @A)
               + (SELECT COUNT(*) FROM dbo.user_message_block WHERE user_message_block_userid = @O AND user_message_block_blockedid = @A)
               + (SELECT COUNT(*) FROM dbo.catch_memo_photo_like WHERE catch_memo_photo_like_userid = @O)
               + (SELECT COUNT(*) FROM dbo.catch_pending_fish WHERE catch_pending_fish_userid = @O);
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R2,0) <> 1 OR @Left <> 0 OR @Others <> 6
   RAISERROR ('TEST 5 FAIL: private tables %s', 16, -1, @Err)
ELSE
    print 'TEST 5 PASS: spots, follows, messages and likes go, others keep theirs'
ROLLBACK TRAN
GO

BEGIN TRAN AD_Test6
DECLARE @R1 int, @R2 int, @Author nvarchar(64), @Text nvarchar(2000), @LakeRows int, @MemoRows int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @O uniqueidentifier = NEWID(), @A uniqueidentifier = NEWID(), @L uniqueidentifier = NEWID(), @M uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'UT Deletion Lake');
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
VALUES (@U, 'ad_u6', 0x00000000000000000000000000000000, N'F', N'L', 'ad6@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 0, 1)
     , (@A, 'ad_a6', 0x00000000000000000000000000000000, N'F', N'L', 'ad6a@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 255, 47);
INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text, lake_comment_deleted)
VALUES (NEWID(), @L, @U, N'stays', 0), (NEWID(), @L, @U, N'was deleted', 1);
INSERT INTO dbo.catch_memo (catch_memo_id, catch_memo_lake_id, catch_memo_userid, catch_memo_private, catch_memo_catch_date) VALUES (@M, @L, @O, 0, SYSUTCDATETIME());
INSERT INTO dbo.catch_memo_comment (catch_memo_comment_id, catch_memo_comment_memoid, catch_memo_comment_userid, catch_memo_comment_text, catch_memo_comment_deleted)
VALUES (NEWID(), @M, @U, N'nice fish', 0), (NEWID(), @M, @U, N'was deleted', 1);

EXEC dbo.sp_account_deletion_request @userid=@U, @source='app', @result=@R1 OUTPUT;
EXEC dbo.sp_account_deletion_complete @actor=@A, @userid=@U, @result=@R2 OUTPUT;
DECLARE @J nvarchar(max) = dbo.fn_lake_comment_list_json(@L, @A, 50);
SELECT @Author = JSON_VALUE(@J, '$.comments[0].author'), @Text = JSON_VALUE(@J, '$.comments[0].text');
SELECT @LakeRows = COUNT(*) FROM dbo.lake_comment WHERE lake_comment_userid = @U;
SELECT @MemoRows = COUNT(*) FROM dbo.catch_memo_comment WHERE catch_memo_comment_userid = @U;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R2,0) <> 1 OR ISNULL(@Author,N'') <> N'Deleted user' OR ISNULL(@Text,N'') <> N'stays' OR @LakeRows <> 1 OR @MemoRows <> 1
   RAISERROR ('TEST 6 FAIL: comments %s', 16, -1, @Err)
ELSE
    print 'TEST 6 PASS: live comments stay as "Deleted user", deleted ones are erased'
ROLLBACK TRAN
GO

BEGIN TRAN AD_Test7
DECLARE @R1 int, @R2 int, @R3 int, @Row int, @Outbox int, @Sess int, @Log int, @Done int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @A uniqueidentifier = NEWID();
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, cell, postal, ipaddr, addr, agent, host, country)
VALUES (@U, 'Pat Testangler', 0x00000000000000000000000000000000, N'Pat', N'Testangler', 'ad7@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0, 4165550100, 'N2L3G1', '192.0.2.7', '192.0.2.7', 'ut-agent', 'ut-host', 'CA');
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
VALUES (@A, 'ad_a7', 0x00000000000000000000000000000000, N'F', N'L', 'ad7a@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 255, 47);
INSERT INTO dbo.SessionHandler (ip4, startSess, userAgent, host, userId, counterPage, baned) VALUES ('192.0.2.7', GETUTCDATE(), 'ut-agent', 'ut-host', @U, 1, 0);
DECLARE @Uid bigint = (SELECT UsersId FROM dbo.Users WHERE id = @U);
INSERT INTO dbo.LogException (msg, Users_Id, page_name, ip, email) VALUES (N'ut-ad7', @Uid, N'ut', '192.0.2.7', N'ad7@test');

EXEC dbo.sp_account_deletion_request @userid=@U, @source='app', @result=@R1 OUTPUT;
EXEC dbo.sp_account_deletion_complete @actor=@A, @userid=@U, @result=@R2 OUTPUT;
EXEC dbo.sp_account_deletion_complete @actor=@A, @userid=@U, @result=@R3 OUTPUT;
SELECT @Row = COUNT(*) FROM dbo.Users WHERE id = @U AND deleted = 1 AND userName = 'Deleted user' AND firstName = N'' AND lastName = N''
   AND email = 'deleted_' + REPLACE(CONVERT(varchar(36), @U), '-', '') + '@users.fishfind.info'
   AND cell IS NULL AND postal IS NULL AND ipaddr IS NULL AND addr IS NULL AND agent IS NULL AND host IS NULL AND country IS NULL;
SELECT @Outbox = COUNT(*) FROM dbo.UsersSyncOutbox WHERE id = @U AND (email = 'ad7@test' OR userName = 'Pat Testangler');
SELECT @Sess = COUNT(*) FROM dbo.SessionHandler WHERE userId = @U OR (ip4 = '192.0.2.7' AND userAgent = 'ut-agent');
SELECT @Log = COUNT(*) FROM dbo.LogException WHERE msg = N'ut-ad7' AND (email <> N'' OR ip IS NOT NULL);
SELECT @Done = COUNT(*) FROM dbo.fn_account_deletion_list() WHERE userid = @U;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R2,0) <> 1 OR ISNULL(@R3,9) <> 0 OR @Row <> 1 OR @Outbox <> 0 OR @Sess <> 0 OR @Log <> 0 OR @Done <> 0
   RAISERROR ('TEST 7 FAIL: identity %s', 16, -1, @Err)
ELSE
    print 'TEST 7 PASS: no name, e-mail, phone or address left; second run is a no-op'
ROLLBACK TRAN
GO

BEGIN TRAN AD_Test8
DECLARE @R1 int, @R2 int, @R3 int, @AtRequest int, @Later int, @Others int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @O uniqueidentifier = NEWID(), @A uniqueidentifier = NEWID();
DECLARE @T1 varchar(4096) = 'ad8:1:' + REPLICATE('a', 140), @T2 varchar(4096) = 'ad8:2:' + REPLICATE('a', 140), @T3 varchar(4096) = 'ad8:3:' + REPLICATE('a', 140);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
VALUES (@U, 'ad_u8', 0x00000000000000000000000000000000, N'F', N'L', 'ad8@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 0, 1)
     , (@O, 'ad_o8', 0x00000000000000000000000000000000, N'F', N'L', 'ad8o@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 0, 1)
     , (@A, 'ad_a8', 0x00000000000000000000000000000000, N'F', N'L', 'ad8a@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 255, 47);
EXEC dbo.sp_push_device_set @userid=@U, @token=@T1;
EXEC dbo.sp_push_device_set @userid=@U, @token=@T2;
EXEC dbo.sp_push_device_set @userid=@O, @token=@T3;

EXEC dbo.sp_account_deletion_request @userid=@U, @source='app', @result=@R1 OUTPUT;
SELECT @AtRequest = COUNT(*) FROM dbo.push_device WHERE push_device_userid = @U;
EXEC dbo.sp_push_device_set @userid=@U, @token=@T1, @result=@R2 OUTPUT;    -- a phone that is still signed in
INSERT INTO dbo.push_device (push_device_hash, push_device_userid, push_device_token) VALUES (HASHBYTES('SHA2_256', @T2), @U, @T2);  -- as from another node
EXEC dbo.sp_account_deletion_complete @actor=@A, @userid=@U, @result=@R3 OUTPUT;
SELECT @Later = COUNT(*) FROM dbo.push_device WHERE push_device_userid = @U;
SELECT @Others = COUNT(*) FROM dbo.push_device WHERE push_device_userid = @O;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R1,0) <> 1 OR @AtRequest <> 0 OR ISNULL(@R2,0) <> -3 OR ISNULL(@R3,0) <> 1 OR @Later <> 0 OR @Others <> 1
   RAISERROR ('TEST 8 FAIL: push devices %s', 16, -1, @Err)
ELSE
    print 'TEST 8 PASS: push devices go at the request, others keep theirs'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO

BEGIN TRAN AD_Test9
DECLARE @R int, @Mine int, @Others int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @U uniqueidentifier = NEWID(), @O uniqueidentifier = NEWID(), @A uniqueidentifier = NEWID();
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
VALUES (@U, 'ad_u9', 0x00000000000000000000000000000000, N'F', N'L', 'ad9@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 0, 1)
     , (@O, 'ad_o9', 0x00000000000000000000000000000000, N'F', N'L', 'ad9o@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 0, 1)
     , (@A, 'ad_a9', 0x00000000000000000000000000000000, N'F', N'L', 'ad9a@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 255, 47);
INSERT INTO dbo.push_delivery (push_delivery_news, push_delivery_userid) VALUES (NEWID(), @U), (NEWID(), @O);
EXEC dbo.sp_account_deletion_request @userid=@U, @source='app';
EXEC dbo.sp_account_deletion_complete @actor=@A, @userid=@U, @result=@R OUTPUT;
SELECT @Mine = COUNT(CASE WHEN push_delivery_userid = @U THEN 1 END), @Others = COUNT(CASE WHEN push_delivery_userid = @O THEN 1 END) FROM dbo.push_delivery;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R,0) <> 1 OR @Mine <> 0 OR @Others <> 1
   RAISERROR ('TEST 9 FAIL: news alerts %s', 16, -1, @Err)
ELSE
    print 'TEST 9 PASS: completing deletes the news alerts, others keep theirs'
IF @@TRANCOUNT > 0 ROLLBACK TRAN
GO
