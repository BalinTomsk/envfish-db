SET QUOTED_IDENTIFIER ON
GO

/*
  Unit tests for dbo.fn_default_latest_catch_json -- the "Latest Catch" card on the home page.
  Called by: FishTracker Default.aspx.cs (_Default.LoadLatestCatch).

  2026-12-17: the card shows its photo through ~/Editor/HandlerImage.ashx whenever the photo has an id,
  yet the function always embedded the photo bytes (base64) as well: ~313K chars (~626 KB NVARCHAR)
  per home page view, of which the page used ~1K. These tests pin the slim contract -- bytes only when
  the chosen photo has no catch_memo_photo_id -- while every other card field stays the same.
  Selection rules (newest public/complete/noted memo, most-liked photo) are covered by
  unit_test@CatchMemo.sql TEST 39 / TEST 40.
*/

-- ============================================================================
-- TEST 1: a photo with an id is referenced by id only -- its bytes are not embedded,
--         so a large photo no longer bloats the result
-- ============================================================================
BEGIN TRAN DLC_Test01
    declare @test_name sysname = N'DLC_Test01 [fn_default_latest_catch_json] : photo with an id is not embedded'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @Json nvarchar(max), @PhotoOut uniqueidentifier, @PicOut nvarchar(max), @JsonLen int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data for unit test: the newest eligible memo, with one ~300 KB photo

DECLARE @Lake01   uniqueidentifier = NEWID();
DECLARE @Author01 uniqueidentifier = NEWID();
DECLARE @Memo01   uniqueidentifier = NEWID();
DECLARE @BigPic   varbinary(max) = CAST(REPLICATE(CAST('A' AS varchar(max)), 300000) AS varbinary(max));
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@Lake01, 2, N'DLC Test01 Lake');
EXEC dbo.sp_add_catch_memo @id=@Memo01, @lake_id=@Lake01, @userid=@Author01,
    @text=N'DLC Test01 note', @catch_date='2099-12-31', @private=0;
EXEC dbo.sp_add_catch_memo_photo @memo_id=@Memo01, @userid=@Author01, @pic=@BigPic, @label=N'big', @ord=0;
DECLARE @Photo01 uniqueidentifier = (SELECT catch_memo_photo_id FROM dbo.fn_catch_memo_photo_list(@Memo01) WHERE catch_memo_photo_ord = 0);

-- 2. execute unit test

SET @Json     = dbo.fn_default_latest_catch_json();
SET @PhotoOut = TRY_CAST(JSON_VALUE(@Json, '$.catch_memo_photo_id') AS uniqueidentifier);
SET @PicOut   = JSON_VALUE(@Json, '$.catch_memo_photo_pic');
SET @JsonLen  = LEN(@Json);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. result verification (JSON_VALUE returns NULL for a value over 4000 chars, so size is checked too)

IF @PhotoOut IS NULL OR @PhotoOut <> @Photo01 OR @PicOut IS NOT NULL OR ISNULL(@JsonLen, 0) = 0 OR @JsonLen > 4000
   RAISERROR ('TEST 1 FAIL [%dms]: expected the photo id with no embedded bytes and a small result, got %d chars', 16, -1, @ElapsedMs, @JsonLen)
ELSE
    print 'TEST 1 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: photo referenced by id, bytes not embedded, result stays small'

ROLLBACK TRAN DLC_Test01
GO

-- ============================================================================
-- TEST 2: the JSON shape is unchanged -- catch_memo_photo_pic is still present, as null
-- ============================================================================
BEGIN TRAN DLC_Test02
    declare @test_name sysname = N'DLC_Test02 [fn_default_latest_catch_json] : catch_memo_photo_pic key kept as null'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @Json nvarchar(max), @PicType int;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data for unit test

DECLARE @Lake02   uniqueidentifier = NEWID();
DECLARE @Author02 uniqueidentifier = NEWID();
DECLARE @Memo02   uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@Lake02, 2, N'DLC Test02 Lake');
EXEC dbo.sp_add_catch_memo @id=@Memo02, @lake_id=@Lake02, @userid=@Author02,
    @text=N'DLC Test02 note', @catch_date='2099-12-31', @private=0;
EXEC dbo.sp_add_catch_memo_photo @memo_id=@Memo02, @userid=@Author02, @pic=0x0102, @label=N'p', @ord=0;

-- 2. execute unit test (OPENJSON type 0 = JSON null)

SET @Json = dbo.fn_default_latest_catch_json();
SELECT @PicType = [type] FROM OPENJSON(@Json) WHERE [key] = N'catch_memo_photo_pic';

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. result verification

IF @PicType IS NULL OR @PicType <> 0
   RAISERROR ('TEST 2 FAIL [%dms]: catch_memo_photo_pic must be present and null (OPENJSON type %d)', 16, -1, @ElapsedMs, @PicType)
ELSE
    print 'TEST 2 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: catch_memo_photo_pic present as null'

ROLLBACK TRAN DLC_Test02
GO

-- ============================================================================
-- TEST 3: the card fields are unchanged -- memo, lake, note and display date
-- ============================================================================
BEGIN TRAN DLC_Test03
    declare @test_name sysname = N'DLC_Test03 [fn_default_latest_catch_json] : card fields unchanged'
DECLARE @tStart datetime2, @ElapsedMs int;
DECLARE @Json nvarchar(max), @MemoOut uniqueidentifier, @LakeOut uniqueidentifier, @LakeName nvarchar(64), @Note nvarchar(max), @Shown date;
BEGIN TRY  SET NOCOUNT ON;
SET @tStart = SYSUTCDATETIME();

-- 1. prepare data for unit test

DECLARE @Lake03   uniqueidentifier = NEWID();
DECLARE @Author03 uniqueidentifier = NEWID();
DECLARE @Memo03   uniqueidentifier = NEWID();
INSERT INTO dbo.Lake (Lake_id, locType, lake_name) VALUES (@Lake03, 2, N'DLC Test03 Lake');
EXEC dbo.sp_add_catch_memo @id=@Memo03, @lake_id=@Lake03, @userid=@Author03,
    @text=N'DLC Test03 note', @catch_date='2099-12-31', @private=0;
EXEC dbo.sp_add_catch_memo_photo @memo_id=@Memo03, @userid=@Author03, @pic=0x03, @label=N'p', @ord=0;

-- 2. execute unit test

SET @Json     = dbo.fn_default_latest_catch_json();
SET @MemoOut  = TRY_CAST(JSON_VALUE(@Json, '$.catch_memo_id') AS uniqueidentifier);
SET @LakeOut  = TRY_CAST(JSON_VALUE(@Json, '$.catch_memo_lake_id') AS uniqueidentifier);
SET @LakeName = JSON_VALUE(@Json, '$.lake_name');
SET @Note     = JSON_VALUE(@Json, '$.catch_memo_text');
SET @Shown    = TRY_CAST(JSON_VALUE(@Json, '$.catch_memo_display_date') AS date);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , @test_name     AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage
END CATCH
SET @ElapsedMs = DATEDIFF(millisecond, @tStart, SYSUTCDATETIME());

-- 3. result verification

IF @MemoOut IS NULL OR @MemoOut <> @Memo03 OR @LakeOut <> @Lake03 OR @LakeName <> N'DLC Test03 Lake'
   OR @Note <> N'DLC Test03 note' OR @Shown IS NULL OR @Shown <> '2099-12-31'
   RAISERROR ('TEST 3 FAIL [%dms]: card fields (memo/lake/name/note/date) not as expected', 16, -1, @ElapsedMs)
ELSE
    print 'TEST 3 PASS [' + CAST(@ElapsedMs AS varchar) + 'ms]: memo, lake, note and display date returned as before'

ROLLBACK TRAN DLC_Test03
GO
