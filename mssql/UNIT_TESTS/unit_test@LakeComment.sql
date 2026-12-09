SET QUOTED_IDENTIFIER ON
GO
/*
  Unit tests for comments on a water body (envfish-droid P4-02): dbo.lake_comment, dbo.sp_lake_comment_add,
  dbo.sp_lake_comment_delete, dbo.fn_lake_comment_list_json, and the lake_comment step of dbo.sp_MergeLakes.
  Each test is its own named transaction, rolled back at the end.

  TEST 1 - add two comments; the list is newest first, with author name, mine flag and total
  TEST 2 - an e-mail userName is not shown as the author; @limit caps the list, total does not
  TEST 3 - empty or over-long text, and an unknown water body, are refused; nothing stored
  TEST 4 - delete: another account is refused, the author deletes it (row kept, flagged, left out of the list)
  TEST 5 - an admin deletes another account's comment; a second delete is not_found
  TEST 6 - the 51st comment of one account in a UTC day is refused
  TEST 7 - an unknown water body lists as NULL; a known one without comments lists []
  TEST 8 - sp_MergeLakes moves the merged water body's comments to the survivor
*/

-- ============================================================================
-- TEST 1: add, list newest first
-- ============================================================================
BEGIN TRAN LC_Test1
    declare @test_name sysname = N'LC_Test1 [sp_lake_comment_add / fn_lake_comment_list_json] : add, list'
DECLARE @tStart datetime2, @ElapsedMs int, @R1 int, @R2 int, @C1 uniqueidentifier, @C2 uniqueidentifier,
        @J nvarchar(max), @N int, @Total int, @First nvarchar(2000), @Author nvarchar(64), @Mine0 bit, @Mine1 bit;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data for unit test

DECLARE @Lake1 uniqueidentifier = NEWID(), @U1 uniqueidentifier = NEWID(), @U2 uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@Lake1, 1, N'UT Comment Lake 1');
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U1, 'lc_angler_one', 0x00000000000000000000000000000000, N'F', N'L', 'lc1@test', N'q',
        0x00000000000000000000000000000000, N'Local', 0);

-- 2. execute unit test

EXEC dbo.sp_lake_comment_add @lake=@Lake1, @userid=@U1, @text=N'  Ice is out on the north bay.  ',
     @comment_id=@C1 OUTPUT, @result=@R1 OUTPUT;
EXEC dbo.sp_lake_comment_add @lake=@Lake1, @userid=@U2, @text=N'Walleye biting at dusk.',
     @comment_id=@C2 OUTPUT, @result=@R2 OUTPUT;
SET @J = dbo.fn_lake_comment_list_json(@Lake1, @U1, 50);
SELECT @N = COUNT(*) FROM OPENJSON(@J, '$.comments');
SELECT @Total = JSON_VALUE(@J, '$.total'), @First = JSON_VALUE(@J, '$.comments[0].text'),
       @Author = JSON_VALUE(@J, '$.comments[1].author'),
       @Mine0 = CAST(JSON_VALUE(@J, '$.comments[0].mine') AS bit), @Mine1 = CAST(JSON_VALUE(@J, '$.comments[1].mine') AS bit);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. result verification

IF @R1 IS NULL OR @R1 <> 1 OR @R2 <> 1 OR @C1 IS NULL OR @N <> 2 OR @Total <> 2
   OR @First <> N'Walleye biting at dusk.' OR @Author <> N'lc_angler_one' OR @Mine0 <> 0 OR @Mine1 <> 1
   RAISERROR ('TEST 1 FAIL [%dms]: add or newest-first list wrong', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 1 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: two comments, newest first'

ROLLBACK TRAN LC_Test1
GO

-- ============================================================================
-- TEST 2: e-mail userName hidden, limit
-- ============================================================================
BEGIN TRAN LC_Test2
    declare @test_name sysname = N'LC_Test2 [fn_lake_comment_list_json] : e-mail name hidden, limit'
DECLARE @tStart datetime2, @ElapsedMs int, @R int, @C uniqueidentifier, @J nvarchar(max), @N int, @Total int,
        @AuthorType int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data for unit test

DECLARE @Lake2 uniqueidentifier = NEWID(), @U1 uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@Lake2, 1, N'UT Comment Lake 2');
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
VALUES (@U1, 'lc2@example.com', 0x00000000000000000000000000000000, N'F', N'L', 'lc2@example.com', N'q',
        0x00000000000000000000000000000000, N'OAuth', 0);

-- 2. execute unit test

EXEC dbo.sp_lake_comment_add @lake=@Lake2, @userid=@U1, @text=N'one', @comment_id=@C OUTPUT, @result=@R OUTPUT;
EXEC dbo.sp_lake_comment_add @lake=@Lake2, @userid=@U1, @text=N'two', @comment_id=@C OUTPUT, @result=@R OUTPUT;
EXEC dbo.sp_lake_comment_add @lake=@Lake2, @userid=@U1, @text=N'three', @comment_id=@C OUTPUT, @result=@R OUTPUT;
SET @J = dbo.fn_lake_comment_list_json(@Lake2, NULL, 2);
SELECT @N = COUNT(*) FROM OPENJSON(@J, '$.comments');
SET @Total = JSON_VALUE(@J, '$.total');
SELECT @AuthorType = [type] FROM OPENJSON(JSON_QUERY(@J, '$.comments[0]')) WHERE [key] = 'author';

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. result verification

IF @N IS NULL OR @N <> 2 OR @Total <> 3 OR @AuthorType IS NULL OR @AuthorType <> 0
   RAISERROR ('TEST 2 FAIL [%dms]: e-mail author shown or limit ignored', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: e-mail author null, limit 2 of 3'

ROLLBACK TRAN LC_Test2
GO

-- ============================================================================
-- TEST 3: invalid text, unknown water body
-- ============================================================================
BEGIN TRAN LC_Test3
    declare @test_name sysname = N'LC_Test3 [sp_lake_comment_add] : invalid text, unknown water body'
DECLARE @tStart datetime2, @ElapsedMs int, @R1 int, @R2 int, @R3 int, @R4 int, @C uniqueidentifier, @Rows int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data for unit test

DECLARE @Lake3 uniqueidentifier = NEWID(), @U1 uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@Lake3, 1, N'UT Comment Lake 3');

-- 2. execute unit test

EXEC dbo.sp_lake_comment_add @lake=@Lake3, @userid=@U1, @text=N'   ', @comment_id=@C OUTPUT, @result=@R1 OUTPUT;
EXEC dbo.sp_lake_comment_add @lake=@Lake3, @userid=@U1, @text=NULL, @comment_id=@C OUTPUT, @result=@R2 OUTPUT;
DECLARE @Long nvarchar(max) = REPLICATE(CAST(N'x' AS nvarchar(max)), 2001);
EXEC dbo.sp_lake_comment_add @lake=@Lake3, @userid=@U1, @text=@Long, @comment_id=@C OUTPUT, @result=@R3 OUTPUT;
EXEC dbo.sp_lake_comment_add @lake=@U1, @userid=@U1, @text=N'hello', @comment_id=@C OUTPUT, @result=@R4 OUTPUT;
SET @Rows = (SELECT COUNT(*) FROM dbo.lake_comment WHERE lake_comment_userid = @U1);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. result verification

IF @R1 IS NULL OR @R1 <> -2 OR @R2 <> -2 OR @R3 <> -2 OR @R4 <> -3 OR @Rows <> 0
   RAISERROR ('TEST 3 FAIL [%dms]: invalid text or unknown lake accepted', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: empty, 2001 chars, unknown lake refused'

ROLLBACK TRAN LC_Test3
GO

-- ============================================================================
-- TEST 4: delete own only (soft)
-- ============================================================================
BEGIN TRAN LC_Test4
    declare @test_name sysname = N'LC_Test4 [sp_lake_comment_delete] : author only, soft delete'
DECLARE @tStart datetime2, @ElapsedMs int, @R int, @D1 int, @D2 int, @C uniqueidentifier, @Flag bit, @N int,
        @Total int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data for unit test

DECLARE @Lake4 uniqueidentifier = NEWID(), @U1 uniqueidentifier = NEWID(), @U2 uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@Lake4, 1, N'UT Comment Lake 4');
EXEC dbo.sp_lake_comment_add @lake=@Lake4, @userid=@U1, @text=N'mine', @comment_id=@C OUTPUT, @result=@R OUTPUT;

-- 2. execute unit test

EXEC dbo.sp_lake_comment_delete @lake=@Lake4, @comment_id=@C, @userid=@U2, @is_admin=0, @result=@D1 OUTPUT;
EXEC dbo.sp_lake_comment_delete @lake=@Lake4, @comment_id=@C, @userid=@U1, @is_admin=0, @result=@D2 OUTPUT;
SET @Flag = (SELECT lake_comment_deleted FROM dbo.lake_comment WHERE lake_comment_id = @C);
DECLARE @J nvarchar(max) = dbo.fn_lake_comment_list_json(@Lake4, @U1, 50);
SELECT @N = COUNT(*) FROM OPENJSON(@J, '$.comments');
SET @Total = JSON_VALUE(@J, '$.total');

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. result verification

IF @D1 IS NULL OR @D1 <> -1 OR @D2 <> 1 OR @Flag IS NULL OR @Flag <> 1 OR @N <> 0 OR @Total <> 0
   RAISERROR ('TEST 4 FAIL [%dms]: delete by non-author allowed or not soft', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 4 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: other refused, author soft-deletes'

ROLLBACK TRAN LC_Test4
GO

-- ============================================================================
-- TEST 5: admin delete, repeat
-- ============================================================================
BEGIN TRAN LC_Test5
    declare @test_name sysname = N'LC_Test5 [sp_lake_comment_delete] : admin, repeat, wrong lake'
DECLARE @tStart datetime2, @ElapsedMs int, @R int, @D0 int, @D1 int, @D2 int, @C uniqueidentifier;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data for unit test

DECLARE @Lake5 uniqueidentifier = NEWID(), @U1 uniqueidentifier = NEWID(), @Admin uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@Lake5, 1, N'UT Comment Lake 5');
EXEC dbo.sp_lake_comment_add @lake=@Lake5, @userid=@U1, @text=N'spam', @comment_id=@C OUTPUT, @result=@R OUTPUT;

-- 2. execute unit test

EXEC dbo.sp_lake_comment_delete @lake=@Admin, @comment_id=@C, @userid=@U1, @is_admin=0, @result=@D0 OUTPUT;
EXEC dbo.sp_lake_comment_delete @lake=@Lake5, @comment_id=@C, @userid=@Admin, @is_admin=1, @result=@D1 OUTPUT;
EXEC dbo.sp_lake_comment_delete @lake=@Lake5, @comment_id=@C, @userid=@Admin, @is_admin=1, @result=@D2 OUTPUT;

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. result verification

IF @D0 IS NULL OR @D0 <> 0 OR @D1 <> 1 OR @D2 <> 0
   RAISERROR ('TEST 5 FAIL [%dms]: admin delete or not_found wrong', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 5 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: admin deletes; repeat, wrong lake not_found'

ROLLBACK TRAN LC_Test5
GO

-- ============================================================================
-- TEST 6: 50 a day per account
-- ============================================================================
BEGIN TRAN LC_Test6
    declare @test_name sysname = N'LC_Test6 [sp_lake_comment_add] : 50 per account per UTC day'
DECLARE @tStart datetime2, @ElapsedMs int, @R int, @R51 int, @C uniqueidentifier, @Rows int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data for unit test

DECLARE @Lake6 uniqueidentifier = NEWID(), @U1 uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@Lake6, 1, N'UT Comment Lake 6');
INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text)
SELECT TOP (50) NEWID(), @Lake6, @U1, N'old' FROM sys.all_objects;

-- 2. execute unit test

EXEC dbo.sp_lake_comment_add @lake=@Lake6, @userid=@U1, @text=N'51st', @comment_id=@C OUTPUT, @result=@R51 OUTPUT;
SET @Rows = (SELECT COUNT(*) FROM dbo.lake_comment WHERE lake_comment_userid = @U1);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. result verification

IF @R51 IS NULL OR @R51 <> -1 OR @Rows <> 50
   RAISERROR ('TEST 6 FAIL [%dms]: 51st comment of the day accepted', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 6 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: 51st comment of the day refused'

ROLLBACK TRAN LC_Test6
GO

-- ============================================================================
-- TEST 7: unknown water body NULL, empty list []
-- ============================================================================
BEGIN TRAN LC_Test7
    declare @test_name sysname = N'LC_Test7 [fn_lake_comment_list_json] : unknown NULL, none []'
DECLARE @tStart datetime2, @ElapsedMs int, @JU nvarchar(max), @JE nvarchar(max), @Arr nvarchar(max), @Name nvarchar(200);
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data for unit test

DECLARE @Lake7 uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@Lake7, 1, N'UT Comment Lake 7');

-- 2. execute unit test

SET @JU = dbo.fn_lake_comment_list_json(NEWID(), NULL, 50);
SET @JE = dbo.fn_lake_comment_list_json(@Lake7, NULL, 50);
SET @Arr = JSON_QUERY(@JE, '$.comments');
SET @Name = JSON_VALUE(@JE, '$.lakeName');

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. result verification

IF @JU IS NOT NULL OR @Arr IS NULL OR @Arr <> N'[]' OR @Name IS NULL OR @Name <> N'UT Comment Lake 7'
   RAISERROR ('TEST 7 FAIL [%dms]: unknown lake not NULL or empty list wrong', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 7 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: unknown lake NULL, no comments []'

ROLLBACK TRAN LC_Test7
GO

-- ============================================================================
-- TEST 8: sp_MergeLakes moves comments
-- ============================================================================
BEGIN TRAN LC_Test8
    declare @test_name sysname = N'LC_Test8 [sp_MergeLakes] : comments move to the survivor'
DECLARE @tStart datetime2, @ElapsedMs int, @R int, @C uniqueidentifier, @OnSurvivor int, @OnMerged int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data for unit test

DECLARE @From uniqueidentifier = NEWID(), @To uniqueidentifier = NEWID(), @U1 uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@From, 1, N'UT Comment Merge From');
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@To, 1, N'UT Comment Merge To');
EXEC dbo.sp_lake_comment_add @lake=@From, @userid=@U1, @text=N'moved', @comment_id=@C OUTPUT, @result=@R OUTPUT;

-- 2. execute unit test

EXEC dbo.sp_MergeLakes @fromLake=@From, @toLake=@To;
SET @OnSurvivor = (SELECT COUNT(*) FROM dbo.lake_comment WHERE lake_comment_lakeid = @To);
SET @OnMerged = (SELECT COUNT(*) FROM dbo.lake_comment WHERE lake_comment_lakeid = @From);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. result verification

IF @OnSurvivor IS NULL OR @OnSurvivor <> 1 OR @OnMerged <> 0
   RAISERROR ('TEST 8 FAIL [%dms]: comment not moved by the merge', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 8 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: merge moved the comment'

ROLLBACK TRAN LC_Test8
GO
