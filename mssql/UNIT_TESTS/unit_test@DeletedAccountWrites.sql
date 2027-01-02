SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for dbo.fn_user_is_deleted and the procedures that use it: a deleted account (dbo.Users.deleted = 1) saves
  nothing new, even from a browser session or token that is still valid.
  Each test is its own named transaction, rolled back at the end.

  TEST 1 - fn_user_is_deleted: 1 only for a deleted account; 0 for a live, an unknown and a NULL one
  TEST 2 - the same writes by a live and by a deleted account: the live one saves each, the deleted one saves none
  TEST 3 - catch logs: no new one even with @is_admin = 1 (docapi always sends it), no change, no photo, can_edit = 0
  TEST 4 - an admin can still change a catch log that a deleted account left
  TEST 5 - the profile and the e-mail of a deleted account cannot be filled in again; a live account's can
*/

BEGIN TRAN DW_Test1
DECLARE @Live bit, @Gone bit, @Unknown bit, @Null bit, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @D uniqueidentifier = NEWID();
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@L, 'dw_l1', 0x00000000000000000000000000000000, N'F', N'L', 'dw1l@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0)
     , (@D, 'dw_d1', 0x00000000000000000000000000000000, N'F', N'L', 'dw1d@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 1);
SELECT @Live = dbo.fn_user_is_deleted(@L), @Gone = dbo.fn_user_is_deleted(@D),
       @Unknown = dbo.fn_user_is_deleted(NEWID()), @Null = dbo.fn_user_is_deleted(NULL);
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@Live,1) <> 0 OR ISNULL(@Gone,0) <> 1 OR ISNULL(@Unknown,1) <> 0 OR ISNULL(@Null,1) <> 0
   RAISERROR ('TEST 1 FAIL: fn_user_is_deleted %s', 16, -1, @Err)
ELSE
    print 'TEST 1 PASS: only a deleted account counts as deleted'
ROLLBACK TRAN
GO

BEGIN TRAN DW_Test2
DECLARE @Bad nvarchar(1000) = N'', @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @D uniqueidentifier = NEWID(), @O uniqueidentifier = NEWID(), @Lake uniqueidentifier = NEWID();
DECLARE @Memo uniqueidentifier = NEWID(), @Photo uniqueidentifier = NEWID(), @Comment uniqueidentifier = NEWID();
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@L, 'dw_l2', 0x00000000000000000000000000000000, N'F', N'L', 'dw2l@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0)
     , (@D, 'dw_d2', 0x00000000000000000000000000000000, N'F', N'L', 'dw2d@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 1)
     , (@O, 'dw_o2', 0x00000000000000000000000000000000, N'F', N'L', 'dw2o@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0);
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@Lake, 1, N'dw lake');
INSERT INTO dbo.catch_memo (catch_memo_id, catch_memo_lake_id, catch_memo_userid, catch_memo_private, catch_memo_catch_date)
VALUES (@Memo, @Lake, @O, 0, SYSUTCDATETIME());
INSERT INTO dbo.catch_memo_photo (catch_memo_photo_id, catch_memo_photo_memoid, catch_memo_photo_pic) VALUES (@Photo, @Memo, 0x01);
INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text) VALUES (@Comment, @Lake, @O, N'x');

DECLARE @Like table (liked bit, n int);
DECLARE @Reply table (id uniqueidentifier, t nvarchar(2000), c datetime2, u nvarchar(64));
DECLARE @Sent table (s varchar(20), b bit);
DECLARE @U uniqueidentifier = @L, @Pass int = 1, @Want int, @R int, @New uniqueidentifier, @Name nvarchar(120), @Who nvarchar(10);
WHILE @Pass <= 2
BEGIN
    SELECT @Want = 2 - @Pass, @Who = CASE @Pass WHEN 1 THEN N' live' ELSE N' deleted' END, @Name = CONCAT(N'dw fish ', @Pass);

    SET @New = NEWID(); EXEC dbo.sp_add_catch_memo @id=@New, @lake_id=@Lake, @userid=@U, @title=N'dw';
    IF (SELECT COUNT(*) FROM dbo.catch_memo WHERE catch_memo_id = @New) <> @Want SET @Bad += N' catch' + @Who;
    SET @New = NEWID(); EXEC dbo.sp_clone_catch_memo @source_id=@Memo, @new_id=@New, @userid=@U;
    IF (SELECT COUNT(*) FROM dbo.catch_memo WHERE catch_memo_id = @New) <> @Want SET @Bad += N' clone' + @Who;

    SET @New = NEWID(); SET @R = NULL; EXEC dbo.sp_user_spot_save @id=@New, @userid=@U, @name=N'dock', @lat=43, @lon=-80, @result=@R OUTPUT;
    IF (SELECT COUNT(*) FROM dbo.user_spot WHERE user_spot_userid = @U) <> @Want OR @R <> CASE @Want WHEN 1 THEN 1 ELSE -2 END SET @Bad += N' spot' + @Who;
    SET @R = NULL; EXEC dbo.sp_user_follow_set @userid=@U, @kind=1, @target=@Lake, @follow=1, @result=@R OUTPUT;
    IF (SELECT COUNT(*) FROM dbo.user_follow WHERE user_follow_userid = @U) <> @Want OR @R <> CASE @Want WHEN 1 THEN 1 ELSE -2 END SET @Bad += N' follow' + @Who;

    DELETE FROM @Like; INSERT INTO @Like EXEC dbo.sp_toggle_catch_memo_photo_like @photo_id=@Photo, @userid=@U;
    IF (SELECT COUNT(*) FROM dbo.catch_memo_photo_like WHERE catch_memo_photo_like_userid = @U) <> @Want
       OR NOT EXISTS (SELECT 1 FROM @Like WHERE liked = @Want AND n = 1) SET @Bad += N' like' + @Who;
    DELETE FROM @Reply; INSERT INTO @Reply EXEC dbo.sp_add_catch_memo_comment @memo_id=@Memo, @userid=@U, @text=N'hi';
    IF (SELECT COUNT(*) FROM dbo.catch_memo_comment WHERE catch_memo_comment_userid = @U) <> @Want
       OR (SELECT COUNT(*) FROM @Reply) <> @Want SET @Bad += N' reply' + @Who;

    SET @R = NULL; EXEC dbo.sp_content_report_add @kind=1, @target=@Comment, @userid=@U, @reason=N'r', @result=@R OUTPUT;
    IF (SELECT COUNT(*) FROM dbo.content_report WHERE content_report_userid = @U) <> @Want OR @R <> CASE @Want WHEN 1 THEN 1 ELSE -2 END SET @Bad += N' report' + @Who;
    SET @R = NULL; EXEC dbo.sp_lake_comment_add @lake=@Lake, @userid=@U, @text=N'hi', @comment_id=@New OUTPUT, @result=@R OUTPUT;
    IF (SELECT COUNT(*) FROM dbo.lake_comment WHERE lake_comment_userid = @U) <> @Want OR @R <> CASE @Want WHEN 1 THEN 1 ELSE -2 END SET @Bad += N' comment' + @Who;

    DELETE FROM @Sent; INSERT INTO @Sent EXEC dbo.sp_send_user_message @from=@U, @text=N'hi', @to_id=@O;
    IF (SELECT COUNT(*) FROM dbo.user_message WHERE user_message_from = @U) <> @Want
       OR NOT EXISTS (SELECT 1 FROM @Sent WHERE s = CASE @Want WHEN 1 THEN 'sent' ELSE 'banned' END) SET @Bad += N' message' + @Who;
    EXEC dbo.sp_block_user_sender @userid=@U, @blockedid=@O;
    IF (SELECT COUNT(*) FROM dbo.user_message_block WHERE user_message_block_userid = @U) <> @Want SET @Bad += N' block' + @Who;
    EXEC dbo.sp_add_catch_pending_fish @lake_id=@Lake, @userid=@U, @fish_name=@Name;
    IF (SELECT COUNT(*) FROM dbo.catch_pending_fish WHERE catch_pending_fish_userid = @U) <> @Want SET @Bad += N' species' + @Who;

    SELECT @U = @D, @Pass += 1;
END
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR @Bad <> N''
   RAISERROR ('TEST 2 FAIL: wrong for:%s %s', 16, -1, @Bad, @Err)
ELSE
    print 'TEST 2 PASS: a live account saves everything, a deleted one nothing'
ROLLBACK TRAN
GO

BEGIN TRAN DW_Test3
DECLARE @New int, @Title nvarchar(200), @Photos int, @CanGone bit, @CanLive bit, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @D uniqueidentifier = NEWID(), @Lake uniqueidentifier = NEWID();
DECLARE @MD uniqueidentifier = NEWID(), @ML uniqueidentifier = NEWID(), @N uniqueidentifier = NEWID();
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@L, 'dw_l3', 0x00000000000000000000000000000000, N'F', N'L', 'dw3l@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0)
     , (@D, 'dw_d3', 0x00000000000000000000000000000000, N'F', N'L', 'dw3d@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 1);
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@Lake, 1, N'dw lake');
INSERT INTO dbo.catch_memo (catch_memo_id, catch_memo_lake_id, catch_memo_userid, catch_memo_title, catch_memo_private)
VALUES (@MD, @Lake, @D, N'before', 0), (@ML, @Lake, @L, N'before', 0);

EXEC dbo.sp_add_catch_memo @id=@N, @lake_id=@Lake, @userid=@D, @title=N'dw', @is_admin=1;
EXEC dbo.sp_add_catch_memo @id=@MD, @lake_id=@Lake, @userid=@D, @title=N'after';
EXEC dbo.sp_add_catch_memo_photo @memo_id=@MD, @userid=@D, @pic=0x01;
SELECT @New = COUNT(*) FROM dbo.catch_memo WHERE catch_memo_id = @N;
SELECT @Title = catch_memo_title FROM dbo.catch_memo WHERE catch_memo_id = @MD;
SELECT @Photos = COUNT(*) FROM dbo.catch_memo_photo WHERE catch_memo_photo_memoid = @MD;
SELECT @CanGone = can_edit FROM dbo.fn_catch_memo_get(@MD, @D, 0);
SELECT @CanLive = can_edit FROM dbo.fn_catch_memo_get(@ML, @L, 0);
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR @New <> 0 OR @Title <> N'before' OR @Photos <> 0 OR ISNULL(@CanGone,1) <> 0 OR ISNULL(@CanLive,0) <> 1
   RAISERROR ('TEST 3 FAIL: catch log of a deleted account %s', 16, -1, @Err)
ELSE
    print 'TEST 3 PASS: a deleted account adds and changes no catch log or photo'
ROLLBACK TRAN
GO

BEGIN TRAN DW_Test4
DECLARE @Title nvarchar(200), @Photos int, @Can bit, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @A uniqueidentifier = NEWID(), @D uniqueidentifier = NEWID(), @Lake uniqueidentifier = NEWID(), @M uniqueidentifier = NEWID();
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
VALUES (@A, 'dw_a4', 0x00000000000000000000000000000000, N'F', N'L', 'dw4a@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 255, 47)
     , (@D, 'dw_d4', 0x00000000000000000000000000000000, N'F', N'L', 'dw4d@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 1, 0, 1);
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@Lake, 1, N'dw lake');
INSERT INTO dbo.catch_memo (catch_memo_id, catch_memo_lake_id, catch_memo_userid, catch_memo_title, catch_memo_private) VALUES (@M, @Lake, @D, N'before', 0);

EXEC dbo.sp_add_catch_memo @id=@M, @lake_id=@Lake, @userid=@A, @title=N'by admin', @is_admin=1;
EXEC dbo.sp_add_catch_memo_photo @memo_id=@M, @userid=@A, @pic=0x01, @is_admin=1;
SELECT @Title = catch_memo_title FROM dbo.catch_memo WHERE catch_memo_id = @M AND catch_memo_userid = @D;
SELECT @Photos = COUNT(*) FROM dbo.catch_memo_photo WHERE catch_memo_photo_memoid = @M;
SELECT @Can = can_edit FROM dbo.fn_catch_memo_get(@M, @A, 1);
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@Title,N'') <> N'by admin' OR @Photos <> 1 OR ISNULL(@Can,0) <> 1
   RAISERROR ('TEST 4 FAIL: admin edit of a kept catch log %s', 16, -1, @Err)
ELSE
    print 'TEST 4 PASS: an admin still changes a catch log a deleted account left'
ROLLBACK TRAN
GO

BEGIN TRAN DW_Test5
DECLARE @Refused bit = 0, @Gone nvarchar(64), @Live nvarchar(64), @TokGone int, @TokLive int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @D uniqueidentifier = NEWID();
DECLARE @H1 binary(32) = CRYPT_GEN_RANDOM(32), @H2 binary(32) = CRYPT_GEN_RANDOM(32);
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@L, 'dw_l5', 0x00000000000000000000000000000000, N'F', N'L', 'dw5l@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 0)
     , (@D, 'dw_d5', 0x00000000000000000000000000000000, N'F', N'L', 'dw5d@test', N'q', 0x00000000000000000000000000000000, N'OAuth', 1);

EXEC dbo.sp_account_profile_save @actor=@L, @id=@L, @first=N'New', @last=N'Name', @name='dw_l5', @cell=NULL, @country=NULL;
EXEC dbo.sp_email_change_token_store @id=@L, @email='dw5l2@test', @hash=@H1, @minutes=10;
EXEC dbo.sp_email_change_token_store @id=@D, @email='dw5d2@test', @hash=@H2, @minutes=10;
BEGIN TRY
    EXEC dbo.sp_account_profile_save @actor=@D, @id=@D, @first=N'New', @last=N'Name', @name='dw_d5', @cell=NULL, @country=NULL;
END TRY
BEGIN CATCH
    SET @Refused = 1;
END CATCH
SELECT @Live = firstName FROM dbo.Users WHERE id = @L;
SELECT @Gone = firstName FROM dbo.Users WHERE id = @D;
SELECT @TokLive = COUNT(*) FROM dbo.EmailChangeToken WHERE userId = @L;
SELECT @TokGone = COUNT(*) FROM dbo.EmailChangeToken WHERE userId = @D;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR @Refused <> 1 OR @Live <> N'New' OR @Gone <> N'F' OR @TokLive <> 1 OR @TokGone <> 0
   RAISERROR ('TEST 5 FAIL: profile of a deleted account %s', 16, -1, @Err)
ELSE
    print 'TEST 5 PASS: a deleted account cannot fill in its profile or e-mail again'
ROLLBACK TRAN
GO
