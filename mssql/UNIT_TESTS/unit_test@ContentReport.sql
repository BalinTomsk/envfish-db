SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for content reports (envfish-droid P4-04): dbo.content_report, dbo.sp_content_report_add,
  dbo.sp_content_report_decide, dbo.fn_content_report_queue, and the "removed stays private" rule of dbo.sp_add_catch_memo.
  Each test is its own named transaction, rolled back at the end.

  TEST 1 - a reported comment is queued once per item, counted once per reporter, and stays visible
  TEST 2 - own content, hidden content, unknown ids and unknown kinds are refused
  TEST 3 - the 21st report of one account in a UTC day is refused
  TEST 4 - only an admin decides; removing a comment hides it and empties the queue
  TEST 5 - dismissing keeps the comment; a later report queues it again
  TEST 6 - removing a shared catch makes it private, and its owner cannot share it again
  TEST 7 - an angler is reported from a comment or a catch: one queue row per account, with the posts and the counts
  TEST 8 - reporting oneself, a deleted account or the author of a hidden post is refused; the daily cap is shared
  TEST 9 - deciding a reported angler closes the reports and changes none of the account's posts
  TEST 10 - a control character in a reason or a comment does not break the queue
*/

BEGIN TRAN CR_Test1
DECLARE @R1 int, @R2 int, @R3 int, @Items int, @Reports int, @Text nvarchar(max), @Author nvarchar(64), @Visible int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID(), @U uniqueidentifier = NEWID(), @P1 uniqueidentifier = NEWID(), @P2 uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'UT Report Lake');
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U, 'cr_author', 0x00000000000000000000000000000000, N'F', N'L', 'cr1@test', N'q', 0x00000000000000000000000000000000, N'Local', 0);
INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text) VALUES (@C, @L, @U, N'buy cheap watches');

EXEC dbo.sp_content_report_add @kind=1, @target=@C, @userid=@P1, @reason=N'spam', @result=@R1 OUTPUT;
EXEC dbo.sp_content_report_add @kind=1, @target=@C, @userid=@P1, @reason=N'spam again', @result=@R2 OUTPUT;
EXEC dbo.sp_content_report_add @kind=1, @target=@C, @userid=@P2, @reason=NULL, @result=@R3 OUTPUT;
SELECT @Items = COUNT(*), @Reports = MAX(reports), @Text = MAX(body), @Author = MAX(author) FROM dbo.fn_content_report_queue() WHERE target = @C;
SELECT @Visible = JSON_VALUE(dbo.fn_lake_comment_list_json(@L, @P1, 50), '$.total');
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R1,0) <> 1 OR ISNULL(@R2,0) <> 1 OR ISNULL(@R3,0) <> 1 OR @Items <> 1 OR @Reports <> 2
   OR ISNULL(@Text,N'') <> N'buy cheap watches' OR ISNULL(@Author,N'') <> N'cr_author' OR @Visible <> 1
   RAISERROR ('TEST 1 FAIL: report queue %s', 16, -1, @Err)
ELSE
    print 'TEST 1 PASS: a report is queued per item and the item stays visible'
ROLLBACK TRAN
GO

BEGIN TRAN CR_Test2
DECLARE @Own int, @Gone int, @Priv int, @Unknown int, @Kind int, @OwnCatch int, @Rows int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID(), @D uniqueidentifier = NEWID(), @M uniqueidentifier = NEWID(), @S uniqueidentifier = NEWID();
DECLARE @U uniqueidentifier = NEWID(), @P uniqueidentifier = NEWID(), @X uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'UT Report Lake 2');
INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text, lake_comment_deleted)
VALUES (@C, @L, @U, N'mine', 0), (@D, @L, @U, N'deleted', 1);
INSERT INTO dbo.catch_memo (catch_memo_id, catch_memo_lake_id, catch_memo_userid, catch_memo_private, catch_memo_catch_date)
VALUES (@M, @L, @U, 1, SYSUTCDATETIME()), (@S, @L, @U, 0, SYSUTCDATETIME());

EXEC dbo.sp_content_report_add @kind=1, @target=@C, @userid=@U, @reason=NULL, @result=@Own OUTPUT;
EXEC dbo.sp_content_report_add @kind=1, @target=@D, @userid=@P, @reason=NULL, @result=@Gone OUTPUT;
EXEC dbo.sp_content_report_add @kind=2, @target=@M, @userid=@P, @reason=NULL, @result=@Priv OUTPUT;
EXEC dbo.sp_content_report_add @kind=2, @target=@X, @userid=@P, @reason=NULL, @result=@Unknown OUTPUT;
EXEC dbo.sp_content_report_add @kind=9, @target=@C, @userid=@P, @reason=NULL, @result=@Kind OUTPUT;
EXEC dbo.sp_content_report_add @kind=2, @target=@S, @userid=@U, @reason=NULL, @result=@OwnCatch OUTPUT;
SELECT @Rows = COUNT(*) FROM dbo.content_report WHERE content_report_target IN (@C, @D, @M, @S, @X);
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@Own,0) <> -4 OR ISNULL(@Gone,0) <> -3 OR ISNULL(@Priv,0) <> -3 OR ISNULL(@Unknown,0) <> -3 OR ISNULL(@Kind,0) <> -2 OR ISNULL(@OwnCatch,0) <> -4 OR @Rows <> 0
   RAISERROR ('TEST 2 FAIL: report refusals %s', 16, -1, @Err)
ELSE
    print 'TEST 2 PASS: own, hidden and unknown items cannot be reported'
ROLLBACK TRAN
GO

BEGIN TRAN CR_Test3
DECLARE @Last int, @Over int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @U uniqueidentifier = NEWID(), @P uniqueidentifier = NEWID(), @C uniqueidentifier, @i int = 0, @r int;
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'UT Report Lake 3');
WHILE @i < 21
BEGIN
    SET @C = NEWID();
    INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text) VALUES (@C, @L, @U, N'c');
    EXEC dbo.sp_content_report_add @kind=1, @target=@C, @userid=@P, @reason=NULL, @result=@r OUTPUT;
    SET @i += 1;
    IF @i = 20 SET @Last = @r;
    IF @i = 21 SET @Over = @r;
END
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@Last,0) <> 1 OR ISNULL(@Over,0) <> -1
   RAISERROR ('TEST 3 FAIL: daily cap %s', 16, -1, @Err)
ELSE
    print 'TEST 3 PASS: the 21st report in a day is refused'
ROLLBACK TRAN
GO

BEGIN TRAN CR_Test4
DECLARE @R1 int, @NotAdmin int, @Ok int, @Again int, @Visible int, @Queued int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID(), @U uniqueidentifier = NEWID(), @P uniqueidentifier = NEWID(), @A uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'UT Report Lake 4');
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
VALUES (@A, 'cr_admin', 0x00000000000000000000000000000000, N'F', N'L', 'cr4a@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 255, 47)
     , (@P, 'cr_user', 0x00000000000000000000000000000000, N'F', N'L', 'cr4@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 0, 1);
INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text) VALUES (@C, @L, @U, N'abuse');

EXEC dbo.sp_content_report_add @kind=1, @target=@C, @userid=@P, @reason=NULL, @result=@R1 OUTPUT;
EXEC dbo.sp_content_report_decide @actor=@P, @kind=1, @target=@C, @remove=1, @result=@NotAdmin OUTPUT;
EXEC dbo.sp_content_report_decide @actor=@A, @kind=1, @target=@C, @remove=1, @result=@Ok OUTPUT;
EXEC dbo.sp_content_report_decide @actor=@A, @kind=1, @target=@C, @remove=1, @result=@Again OUTPUT;
SELECT @Visible = JSON_VALUE(dbo.fn_lake_comment_list_json(@L, @P, 50), '$.total');
SELECT @Queued = COUNT(*) FROM dbo.fn_content_report_queue() WHERE target = @C;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@NotAdmin,0) <> -1 OR ISNULL(@Ok,0) <> 1 OR ISNULL(@Again,9) <> 0 OR @Visible <> 0 OR @Queued <> 0
   RAISERROR ('TEST 4 FAIL: remove comment %s', 16, -1, @Err)
ELSE
    print 'TEST 4 PASS: only an admin removes a reported comment'
ROLLBACK TRAN
GO

BEGIN TRAN CR_Test5
DECLARE @R1 int, @Ok int, @R2 int, @Visible int, @After int, @Queued int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID(), @U uniqueidentifier = NEWID(), @P uniqueidentifier = NEWID(), @A uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'UT Report Lake 5');
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
VALUES (@A, 'cr_admin5', 0x00000000000000000000000000000000, N'F', N'L', 'cr5a@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 255, 47);
INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text) VALUES (@C, @L, @U, N'fine');

EXEC dbo.sp_content_report_add @kind=1, @target=@C, @userid=@P, @reason=NULL, @result=@R1 OUTPUT;
EXEC dbo.sp_content_report_decide @actor=@A, @kind=1, @target=@C, @remove=0, @result=@Ok OUTPUT;
SELECT @Visible = JSON_VALUE(dbo.fn_lake_comment_list_json(@L, @P, 50), '$.total');
SELECT @After = COUNT(*) FROM dbo.fn_content_report_queue() WHERE target = @C;
EXEC dbo.sp_content_report_add @kind=1, @target=@C, @userid=@P, @reason=N'look again', @result=@R2 OUTPUT;
SELECT @Queued = COUNT(*) FROM dbo.fn_content_report_queue() WHERE target = @C AND reports = 1;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@Ok,0) <> 1 OR @Visible <> 1 OR @After <> 0 OR ISNULL(@R2,0) <> 1 OR @Queued <> 1
   RAISERROR ('TEST 5 FAIL: dismiss %s', 16, -1, @Err)
ELSE
    print 'TEST 5 PASS: a dismissed comment stays and can be reported again'
ROLLBACK TRAN
GO

BEGIN TRAN CR_Test6
DECLARE @R1 int, @Ok int, @Before bit, @Removed bit, @Reshared bit, @Other bit, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @M uniqueidentifier = NEWID(), @N uniqueidentifier = NEWID(), @U uniqueidentifier = NEWID(), @P uniqueidentifier = NEWID(), @A uniqueidentifier = NEWID();
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
VALUES (@A, 'cr_admin6', 0x00000000000000000000000000000000, N'F', N'L', 'cr6a@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 255, 47);
EXEC dbo.sp_add_catch_memo @id=@M, @lake_id=@L, @userid=@U, @catch_date='2026-12-01', @private=0;
SELECT @Before = catch_memo_private FROM dbo.catch_memo WHERE catch_memo_id = @M;

EXEC dbo.sp_content_report_add @kind=2, @target=@M, @userid=@P, @reason=N'not a fish', @result=@R1 OUTPUT;
EXEC dbo.sp_content_report_decide @actor=@A, @kind=2, @target=@M, @remove=1, @result=@Ok OUTPUT;
SELECT @Removed = catch_memo_private FROM dbo.catch_memo WHERE catch_memo_id = @M;
EXEC dbo.sp_add_catch_memo @id=@M, @lake_id=@L, @userid=@U, @catch_date='2026-12-01', @private=0, @is_admin=1;
SELECT @Reshared = catch_memo_private FROM dbo.catch_memo WHERE catch_memo_id = @M;
EXEC dbo.sp_add_catch_memo @id=@N, @lake_id=@L, @userid=@U, @catch_date='2026-12-02', @private=0;
SELECT @Other = catch_memo_private FROM dbo.catch_memo WHERE catch_memo_id = @N;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@Before,1) <> 0 OR ISNULL(@R1,0) <> 1 OR ISNULL(@Ok,0) <> 1 OR ISNULL(@Removed,0) <> 1 OR ISNULL(@Reshared,0) <> 1 OR ISNULL(@Other,1) <> 0
   RAISERROR ('TEST 6 FAIL: remove catch %s', 16, -1, @Err)
ELSE
    print 'TEST 6 PASS: a removed catch is private and cannot be shared again'
ROLLBACK TRAN
GO

BEGIN TRAN CR_Test7
DECLARE @R1 int, @R2 int, @R3 int, @Again int, @Rows int, @Reports int, @Comments int, @Shared int, @Body nvarchar(max), @Reasons nvarchar(max), @Who nvarchar(64), @Id uniqueidentifier, @ItemRows int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID(), @M uniqueidentifier = NEWID(), @U uniqueidentifier = NEWID(), @P1 uniqueidentifier = NEWID(), @P2 uniqueidentifier = NEWID(), @A uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'UT Report Lake 7');
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
VALUES (@U, 'cr_author7', 0x00000000000000000000000000000000, N'F', N'L', 'cr7@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 0, 1)
     , (@A, 'cr_admin7', 0x00000000000000000000000000000000, N'F', N'L', 'cr7a@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 255, 47);
INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text) VALUES (@C, @L, @U, N'you are all idiots');
INSERT INTO dbo.catch_memo (catch_memo_id, catch_memo_lake_id, catch_memo_userid, catch_memo_private, catch_memo_catch_date, catch_memo_species, catch_memo_title)
VALUES (@M, @L, @U, 0, SYSUTCDATETIME(), N'Pike', N'Rude title'), (NEWID(), @L, @U, 1, SYSUTCDATETIME(), N'Perch', NULL);
EXEC dbo.sp_content_report_add @kind=1, @target=@C, @userid=@P1, @reason=N'insults', @author=1, @result=@R1 OUTPUT;
EXEC dbo.sp_content_report_add @kind=2, @target=@M, @userid=@P1, @reason=N'again', @author=1, @result=@Again OUTPUT;
WAITFOR DELAY '00:00:00.020';
EXEC dbo.sp_content_report_add @kind=2, @target=@M, @userid=@P2, @reason=N'rude', @author=1, @result=@R2 OUTPUT;
EXEC dbo.sp_content_report_add @kind=1, @target=@C, @userid=@P1, @reason=NULL, @result=@R3 OUTPUT;
SELECT @Rows = COUNT(*), @Reports = MAX(reports), @Comments = MAX(comments), @Shared = MAX(sharedCatches), @Body = MAX(body), @Reasons = MAX(reasons), @Who = MAX(author)
  FROM dbo.fn_content_report_queue() WHERE kind = 3 AND target = @U;
SELECT @Id = authorId FROM dbo.fn_content_report_queue() WHERE kind = 3 AND target = @U;
SELECT @ItemRows = COUNT(*) FROM dbo.fn_content_report_queue() WHERE kind = 1 AND target = @C AND comments IS NULL;
IF @Id <> @U SET @Who = N'wrong id';
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R1,0) <> 1 OR ISNULL(@R2,0) <> 1 OR ISNULL(@R3,0) <> 1 OR ISNULL(@Again,0) <> 1 OR @Rows <> 1 OR @Reports <> 2 OR ISNULL(@Comments,0) <> 1
   OR ISNULL(@Shared,0) <> 1 OR ISNULL(@Body,N'') <> N'Comment: you are all idiots' + NCHAR(10) + N'Catch log: Pike | Rude title'
   OR ISNULL(@Reasons,N'') <> N'insults; rude' OR ISNULL(@Who,N'') <> N'cr_author7' OR @ItemRows <> 1
   RAISERROR ('TEST 7 FAIL: report an angler %s', 16, -1, @Err)
ELSE
    print 'TEST 7 PASS: an angler is queued once, with the reported posts'
ROLLBACK TRAN
GO

BEGIN TRAN CR_Test8
DECLARE @Own int, @Priv int, @Gone int, @Item int, @Over int, @Rows int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID(), @M uniqueidentifier = NEWID(), @U uniqueidentifier = NEWID(), @P1 uniqueidentifier = NEWID(), @P2 uniqueidentifier = NEWID(), @A uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'UT Report Lake 8');
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
VALUES (@U, 'cr_author8', 0x00000000000000000000000000000000, N'F', N'L', 'cr8@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 0, 1)
     , (@A, 'cr_admin8', 0x00000000000000000000000000000000, N'F', N'L', 'cr8a@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 255, 47);
INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text) VALUES (@C, @L, @U, N'you are all idiots');
INSERT INTO dbo.catch_memo (catch_memo_id, catch_memo_lake_id, catch_memo_userid, catch_memo_private, catch_memo_catch_date, catch_memo_species, catch_memo_title)
VALUES (@M, @L, @U, 0, SYSUTCDATETIME(), N'Pike', N'Rude title'), (NEWID(), @L, @U, 1, SYSUTCDATETIME(), N'Perch', NULL);
EXEC dbo.sp_content_report_add @kind=1, @target=@C, @userid=@U, @reason=NULL, @author=1, @result=@Own OUTPUT;
UPDATE dbo.catch_memo SET catch_memo_private = 1 WHERE catch_memo_id = @M;
EXEC dbo.sp_content_report_add @kind=2, @target=@M, @userid=@P1, @reason=NULL, @author=1, @result=@Priv OUTPUT;
INSERT INTO dbo.content_report (content_report_id, content_report_kind, content_report_target, content_report_userid)
SELECT TOP (20) NEWID(), 1, NEWID(), @P2 FROM sys.all_objects;
EXEC dbo.sp_content_report_add @kind=1, @target=@C, @userid=@P2, @reason=NULL, @author=1, @result=@Over OUTPUT;
UPDATE dbo.Users SET deleted = 1 WHERE id = @U;
EXEC dbo.sp_content_report_add @kind=1, @target=@C, @userid=@P1, @reason=NULL, @author=1, @result=@Gone OUTPUT;
SELECT @Rows = COUNT(*) FROM dbo.content_report WHERE content_report_kind = 3 AND content_report_target = @U;
EXEC dbo.sp_content_report_add @kind=1, @target=@C, @userid=@P1, @reason=NULL, @result=@Item OUTPUT;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@Own,0) <> -4 OR ISNULL(@Priv,0) <> -3 OR ISNULL(@Over,0) <> -1 OR ISNULL(@Gone,0) <> -3 OR @Rows <> 0 OR ISNULL(@Item,0) <> 1
   RAISERROR ('TEST 8 FAIL: angler refusals %s', 16, -1, @Err)
ELSE
    print 'TEST 8 PASS: own, deleted and hidden authors cannot be reported'
ROLLBACK TRAN
GO

BEGIN TRAN CR_Test9
DECLARE @R1 int, @NotAdmin int, @Ok int, @Queued int, @Status int, @Live int, @R2 int, @Kept int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID(), @M uniqueidentifier = NEWID(), @U uniqueidentifier = NEWID(), @P1 uniqueidentifier = NEWID(), @P2 uniqueidentifier = NEWID(), @A uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'UT Report Lake 9');
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
VALUES (@U, 'cr_author9', 0x00000000000000000000000000000000, N'F', N'L', 'cr9@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 0, 1)
     , (@A, 'cr_admin9', 0x00000000000000000000000000000000, N'F', N'L', 'cr9a@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 255, 47);
INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text) VALUES (@C, @L, @U, N'you are all idiots');
INSERT INTO dbo.catch_memo (catch_memo_id, catch_memo_lake_id, catch_memo_userid, catch_memo_private, catch_memo_catch_date, catch_memo_species, catch_memo_title)
VALUES (@M, @L, @U, 0, SYSUTCDATETIME(), N'Pike', N'Rude title'), (NEWID(), @L, @U, 1, SYSUTCDATETIME(), N'Perch', NULL);
EXEC dbo.sp_content_report_add @kind=2, @target=@M, @userid=@P1, @reason=NULL, @author=1, @result=@R1 OUTPUT;
EXEC dbo.sp_content_report_decide @actor=@U, @kind=3, @target=@U, @remove=1, @result=@NotAdmin OUTPUT;
EXEC dbo.sp_content_report_decide @actor=@A, @kind=3, @target=@U, @remove=1, @result=@Ok OUTPUT;
SELECT @Queued = COUNT(*) FROM dbo.fn_content_report_queue() WHERE target = @U;
SELECT @Status = MAX(content_report_status) FROM dbo.content_report WHERE content_report_target = @U;
EXEC dbo.sp_content_report_add @kind=1, @target=@C, @userid=@P1, @reason=NULL, @author=1, @result=@R2 OUTPUT;
EXEC dbo.sp_content_report_decide @actor=@A, @kind=3, @target=@U, @remove=0, @result=@Kept OUTPUT;
SELECT @Live = (SELECT COUNT(*) FROM dbo.lake_comment WHERE lake_comment_id = @C AND lake_comment_deleted = 0)
             + (SELECT COUNT(*) FROM dbo.catch_memo WHERE catch_memo_id = @M AND catch_memo_private = 0)
             + (SELECT COUNT(*) FROM dbo.Users WHERE id = @U AND deleted = 0);
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R1,0) <> 1 OR ISNULL(@NotAdmin,0) <> -1 OR ISNULL(@Ok,0) <> 1 OR @Queued <> 0 OR @Status <> 1 OR ISNULL(@R2,0) <> 1 OR ISNULL(@Kept,0) <> 1 OR @Live <> 3
   RAISERROR ('TEST 9 FAIL: decide an angler %s', 16, -1, @Err)
ELSE
    print 'TEST 9 PASS: deciding an angler closes the reports, posts stay'
ROLLBACK TRAN
GO

BEGIN TRAN CR_Test10
DECLARE @R1 int, @R2 int, @Rows int, @Len int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID(), @M uniqueidentifier = NEWID(), @U uniqueidentifier = NEWID(), @P1 uniqueidentifier = NEWID(), @P2 uniqueidentifier = NEWID(), @A uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'UT Report Lake 10');
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
VALUES (@U, 'cr_author10', 0x00000000000000000000000000000000, N'F', N'L', 'cr10@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 0, 1)
     , (@A, 'cr_admin10', 0x00000000000000000000000000000000, N'F', N'L', 'cr10a@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 255, 47);
INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text) VALUES (@C, @L, @U, N'you are all idiots');
INSERT INTO dbo.catch_memo (catch_memo_id, catch_memo_lake_id, catch_memo_userid, catch_memo_private, catch_memo_catch_date, catch_memo_species, catch_memo_title)
VALUES (@M, @L, @U, 0, SYSUTCDATETIME(), N'Pike', N'Rude title'), (NEWID(), @L, @U, 1, SYSUTCDATETIME(), N'Perch', NULL);
UPDATE dbo.lake_comment SET lake_comment_text = N'bad' + NCHAR(1) + N'text' WHERE lake_comment_id = @C;
DECLARE @Why nvarchar(20) = N'odd' + NCHAR(2) + N'reason';
EXEC dbo.sp_content_report_add @kind=1, @target=@C, @userid=@P1, @reason=@Why, @result=@R1 OUTPUT;
EXEC dbo.sp_content_report_add @kind=1, @target=@C, @userid=@P1, @reason=@Why, @author=1, @result=@R2 OUTPUT;
SELECT @Rows = COUNT(*), @Len = MIN(LEN(reasons)) + MIN(LEN(body)) FROM dbo.fn_content_report_queue() WHERE target IN (@C, @U);
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R1,0) <> 1 OR ISNULL(@R2,0) <> 1 OR @Rows <> 2 OR ISNULL(@Len,0) < 18
   RAISERROR ('TEST 10 FAIL: control characters %s', 16, -1, @Err)
ELSE
    print 'TEST 10 PASS: a control character does not break the queue'
ROLLBACK TRAN
GO
