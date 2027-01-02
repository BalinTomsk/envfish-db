SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for the end of a deleted water-body comment (envfish-droid P4-05): the deletion time in
  dbo.lake_comment.lake_comment_deleted_utc and dbo.sp_lake_comment_purge.
  Each test is its own named transaction, rolled back at the end.

  TEST 1 - the author's delete stores when
  TEST 2 - an admin's removal stores when, and keeps the author's earlier time
  TEST 3 - the purge deletes 31 days old, keeps 29 days old and comments that are not deleted
  TEST 4 - a deleted comment without a time gets one and stays
  TEST 5 - a waiting report of a purged comment is closed; other reports are untouched
  TEST 6 - fewer than 1 day (or NULL) is refused: nothing is deleted
*/
BEGIN TRAN LP_Test1
DECLARE @R int, @At datetime2, @From datetime2 = SYSUTCDATETIME(), @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID(), @U uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'UT Purge Lake 1');
INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text) VALUES (@C, @L, @U, N'mine');

EXEC dbo.sp_lake_comment_delete @lake=@L, @comment_id=@C, @userid=@U, @is_admin=0, @result=@R OUTPUT;
SELECT @At = lake_comment_deleted_utc FROM dbo.lake_comment WHERE lake_comment_id = @C;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@R,0) <> 1 OR @At IS NULL OR @At < @From OR @At > SYSUTCDATETIME()
   RAISERROR ('TEST 1 FAIL: deletion time not stored %s', 16, -1, @Err)
ELSE
    print 'TEST 1 PASS: the author''s delete stores its time'
ROLLBACK TRAN
GO

BEGIN TRAN LP_Test2
DECLARE @R int, @New datetime2, @Kept datetime2, @From datetime2 = SYSUTCDATETIME(), @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID(), @D uniqueidentifier = NEWID(), @U uniqueidentifier = NEWID(),
        @P uniqueidentifier = NEWID(), @A uniqueidentifier = NEWID(), @Earlier datetime2 = '2026-01-02T03:04:05';
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'UT Purge Lake 2');
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
VALUES (@A, 'lp_admin', 0x00000000000000000000000000000000, N'F', N'L', 'lp2a@test', N'q', 0x00000000000000000000000000000000, N'Local', 0, 255, 47);
INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text, lake_comment_deleted, lake_comment_deleted_utc)
VALUES (@C, @L, @U, N'visible', 0, NULL), (@D, @L, @U, N'the author deleted it', 1, @Earlier);
INSERT INTO dbo.content_report (content_report_id, content_report_kind, content_report_target, content_report_userid)
VALUES (NEWID(), 1, @C, @P), (NEWID(), 1, @D, @P);

EXEC dbo.sp_content_report_decide @actor=@A, @kind=1, @target=@C, @remove=1, @result=@R OUTPUT;
EXEC dbo.sp_content_report_decide @actor=@A, @kind=1, @target=@D, @remove=1, @result=@R OUTPUT;
SELECT @New = lake_comment_deleted_utc FROM dbo.lake_comment WHERE lake_comment_id = @C;
SELECT @Kept = lake_comment_deleted_utc FROM dbo.lake_comment WHERE lake_comment_id = @D;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR @New IS NULL OR @New < @From OR @Kept IS NULL OR @Kept <> '2026-01-02T03:04:05'
   RAISERROR ('TEST 2 FAIL: admin removal time %s', 16, -1, @Err)
ELSE
    print 'TEST 2 PASS: an admin''s removal stores its time, never restarts it'
ROLLBACK TRAN
GO

BEGIN TRAN LP_Test3
DECLARE @N int, @Old int, @Young int, @Live int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @O uniqueidentifier = NEWID(), @Y uniqueidentifier = NEWID(), @V uniqueidentifier = NEWID(), @U uniqueidentifier = NEWID();
DELETE FROM dbo.lake_comment WHERE lake_comment_deleted = 1;
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'UT Purge Lake 3');
INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text, lake_comment_created, lake_comment_deleted, lake_comment_deleted_utc)
VALUES (@O, @L, @U, N'old',   DATEADD(DAY, -90, SYSUTCDATETIME()), 1, DATEADD(DAY, -31, SYSUTCDATETIME()))
     , (@Y, @L, @U, N'young', DATEADD(DAY, -90, SYSUTCDATETIME()), 1, DATEADD(DAY, -29, SYSUTCDATETIME()))
     , (@V, @L, @U, N'live',  DATEADD(DAY, -90, SYSUTCDATETIME()), 0, NULL);

EXEC dbo.sp_lake_comment_purge @olderThanDays=30, @deleted=@N OUTPUT;
SELECT @Old = COUNT(*) FROM dbo.lake_comment WHERE lake_comment_id = @O;
SELECT @Young = COUNT(*) FROM dbo.lake_comment WHERE lake_comment_id = @Y;
SELECT @Live = COUNT(*) FROM dbo.lake_comment WHERE lake_comment_id = @V;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@N,0) <> 1 OR @Old <> 0 OR @Young <> 1 OR @Live <> 1
   RAISERROR ('TEST 3 FAIL: 30-day purge %s', 16, -1, @Err)
ELSE
    print 'TEST 3 PASS: only comments deleted over 30 days ago are purged'
ROLLBACK TRAN
GO

BEGIN TRAN LP_Test4
DECLARE @N int, @At datetime2, @From datetime2 = SYSUTCDATETIME(), @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'UT Purge Lake 4');
INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text, lake_comment_created, lake_comment_deleted)
VALUES (@C, @L, NEWID(), N'no time', DATEADD(DAY, -90, SYSUTCDATETIME()), 1);

EXEC dbo.sp_lake_comment_purge @olderThanDays=30, @deleted=@N OUTPUT;
SELECT @At = lake_comment_deleted_utc FROM dbo.lake_comment WHERE lake_comment_id = @C;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR @At IS NULL OR @At < @From
   RAISERROR ('TEST 4 FAIL: comment without a time %s', 16, -1, @Err)
ELSE
    print 'TEST 4 PASS: a deletion without a time starts its 30 days now'
ROLLBACK TRAN
GO

BEGIN TRAN LP_Test5
DECLARE @N int, @Before int, @After int, @Closed int, @Other int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @O uniqueidentifier = NEWID(), @V uniqueidentifier = NEWID(), @M uniqueidentifier = NEWID(),
        @U uniqueidentifier = NEWID(), @P uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'UT Purge Lake 5');
INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text, lake_comment_deleted, lake_comment_deleted_utc)
VALUES (@O, @L, @U, N'old', 1, DATEADD(DAY, -31, SYSUTCDATETIME())), (@V, @L, @U, N'live', 0, NULL);
INSERT INTO dbo.catch_memo (catch_memo_id, catch_memo_lake_id, catch_memo_userid, catch_memo_private, catch_memo_catch_date)
VALUES (@M, @L, @U, 0, SYSUTCDATETIME());
INSERT INTO dbo.content_report (content_report_id, content_report_kind, content_report_target, content_report_userid)
VALUES (NEWID(), 1, @O, @P), (NEWID(), 1, @V, @P), (NEWID(), 2, @M, @P);
SELECT @Before = COUNT(*) FROM dbo.fn_content_report_queue() WHERE target = @O;

EXEC dbo.sp_lake_comment_purge @olderThanDays=30, @deleted=@N OUTPUT;
SELECT @After = COUNT(*) FROM dbo.fn_content_report_queue() WHERE target = @O;
SELECT @Closed = COUNT(*) FROM dbo.content_report
 WHERE content_report_target = @O AND content_report_status = 1 AND content_report_decided IS NOT NULL AND content_report_decided_by IS NULL;
SELECT @Other = COUNT(*) FROM dbo.fn_content_report_queue() WHERE target IN (@V, @M);
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@Before,0) <> 1 OR @After <> 0 OR @Closed <> 1 OR @Other <> 2
   RAISERROR ('TEST 5 FAIL: reports of a purged comment %s', 16, -1, @Err)
ELSE
    print 'TEST 5 PASS: a purged comment leaves the report queue, others stay'
ROLLBACK TRAN
GO

BEGIN TRAN LP_Test6
DECLARE @N0 int, @N1 int, @Left int, @Err nvarchar(2048);
BEGIN TRY  SET NOCOUNT ON;
DECLARE @L uniqueidentifier = NEWID(), @C uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@L, 1, N'UT Purge Lake 6');
INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text, lake_comment_deleted, lake_comment_deleted_utc)
VALUES (@C, @L, NEWID(), N'old', 1, DATEADD(DAY, -31, SYSUTCDATETIME()));

EXEC dbo.sp_lake_comment_purge @olderThanDays=0, @deleted=@N0 OUTPUT;
EXEC dbo.sp_lake_comment_purge @olderThanDays=NULL, @deleted=@N1 OUTPUT;
SELECT @Left = COUNT(*) FROM dbo.lake_comment WHERE lake_comment_id = @C;
END TRY
BEGIN CATCH
    SET @Err = ERROR_MESSAGE();
END CATCH
IF @Err IS NOT NULL OR ISNULL(@N0,0) <> -1 OR ISNULL(@N1,0) <> -1 OR @Left <> 1
   RAISERROR ('TEST 6 FAIL: bad number of days %s', 16, -1, @Err)
ELSE
    print 'TEST 6 PASS: a purge of less than 1 day is refused'
ROLLBACK TRAN
GO
