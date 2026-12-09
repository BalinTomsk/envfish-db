-- Portal authentication contracts: each test rolls back real table fixtures.
SET QUOTED_IDENTIFIER ON
GO
BEGIN TRAN AccountPortal1
SET NOCOUNT ON;
DECLARE @start datetime2=SYSUTCDATETIME(), @ok bit=0;
BEGIN TRY
DECLARE @count int=(SELECT COUNT(*) FROM sys.objects WHERE name IN ('fn_account_profile','fn_account_id_by_email','fn_account_profile_validation','fn_email_login_token_age','fn_account_gateway_credential','sp_email_login_token_store','sp_email_login_token_claim','sp_email_change_token_store','sp_account_email_confirm','sp_account_profile_save','sp_account_profile_delete','sp_account_profile_ban'));
IF @count=12 SET @ok=1;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH
IF @ok=1 PRINT 'TEST 1 PASS: authentication contracts exist';
ELSE RAISERROR('TEST 1 FAIL: authentication contracts exist',16,1);
IF @@TRANCOUNT>0 ROLLBACK TRAN AccountPortal1;
GO
BEGIN TRAN AccountPortal2
SET NOCOUNT ON;
DECLARE @start datetime2=SYSUTCDATETIME(), @ok bit=0;
BEGIN TRY
DECLARE @hash binary(32)=HASHBYTES('SHA2_256',CONVERT(varchar(36),NEWID())),@email varchar(255)=CONVERT(varchar(36),NEWID())+'@test.invalid';
EXEC dbo.sp_email_login_token_store @email,@hash,20;
DECLARE @a TABLE(email varchar(255)); INSERT @a EXEC dbo.sp_email_login_token_claim @hash;
DECLARE @b TABLE(email varchar(255)); INSERT @b EXEC dbo.sp_email_login_token_claim @hash;

IF (SELECT COUNT(*) FROM @a WHERE email=@email)=1 AND NOT EXISTS(SELECT 1 FROM @b) AND dbo.fn_email_login_token_age(@email)<60 SET @ok=1;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH
IF @ok=1 PRINT 'TEST 2 PASS: email token store and single-use claim';
ELSE RAISERROR('TEST 2 FAIL: email token store and single-use claim',16,1);
IF @@TRANCOUNT>0 ROLLBACK TRAN AccountPortal2;
GO
BEGIN TRAN AccountPortal3
SET NOCOUNT ON;
DECLARE @start datetime2=SYSUTCDATETIME(), @ok bit=0;
BEGIN TRY
DECLARE @id uniqueidentifier=NEWID();
INSERT dbo.Users(id,userName,psw,firstName,lastName,email,question,answer,authType,deleted)
VALUES(@id,'portal_fixture',0x00000000000000000000000000000000,N'First',N'Last',CONVERT(varchar(36),@id)+'@test.invalid','q',0x00000000000000000000000000000000,'Local',0);
DECLARE @email varchar(128)=(SELECT email FROM dbo.Users WHERE id=@id);
EXEC dbo.sp_account_profile_save @id,@id,N'Changed',N'Name','Changed Name',1234567890,'CA';

IF EXISTS(SELECT 1 FROM dbo.fn_account_profile(@id) WHERE firstName=N'Changed' AND userName='Changed Name' AND email=@email AND cell=1234567890) SET @ok=1;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH
IF @ok=1 PRINT 'TEST 3 PASS: profile save preserves confirmed email';
ELSE RAISERROR('TEST 3 FAIL: profile save preserves confirmed email',16,1);
IF @@TRANCOUNT>0 ROLLBACK TRAN AccountPortal3;
GO
BEGIN TRAN AccountPortal4
SET NOCOUNT ON;
DECLARE @start datetime2=SYSUTCDATETIME(), @ok bit=0;
BEGIN TRY
DECLARE @id uniqueidentifier=NEWID();
INSERT dbo.Users(id,userName,psw,firstName,lastName,email,question,answer,authType,deleted)
VALUES(@id,'portal_fixture',0x00000000000000000000000000000000,N'First',N'Last',CONVERT(varchar(36),@id)+'@test.invalid','q',0x00000000000000000000000000000000,'Local',0);
DECLARE @denied bit=0;
BEGIN TRY EXEC dbo.sp_account_profile_save '51531700-4900-4000-8000-000000000001',@id,N'Changed',N'Name','Changed Name',NULL,'CA'; END TRY BEGIN CATCH SET @denied=1; END CATCH

IF @denied=1 AND EXISTS(SELECT 1 FROM dbo.Users WHERE id=@id AND firstName=N'First') SET @ok=1;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH
IF @ok=1 PRINT 'TEST 4 PASS: profile save refuses unrelated account';
ELSE RAISERROR('TEST 4 FAIL: profile save refuses unrelated account',16,1);
IF @@TRANCOUNT>0 ROLLBACK TRAN AccountPortal4;
GO
BEGIN TRAN AccountPortal5
SET NOCOUNT ON;
DECLARE @start datetime2=SYSUTCDATETIME(), @ok bit=0;
BEGIN TRY
DECLARE @id uniqueidentifier=NEWID();
INSERT dbo.Users(id,userName,psw,firstName,lastName,email,question,answer,authType,deleted)
VALUES(@id,'portal_fixture',0x00000000000000000000000000000000,N'First',N'Last',CONVERT(varchar(36),@id)+'@test.invalid','q',0x00000000000000000000000000000000,'Local',0);
DECLARE @hash binary(32)=HASHBYTES('SHA2_256',CONVERT(varchar(36),NEWID())),@new varchar(128)=CONVERT(varchar(36),NEWID())+'@test.invalid';
EXEC dbo.sp_email_change_token_store @id,@new,@hash,4320;
DECLARE @a TABLE(status varchar(32),email varchar(128));INSERT @a EXEC dbo.sp_account_email_confirm @hash;
DECLARE @b TABLE(status varchar(32),email varchar(128));INSERT @b EXEC dbo.sp_account_email_confirm @hash;

IF EXISTS(SELECT 1 FROM @a WHERE status='ok' AND email=@new) AND EXISTS(SELECT 1 FROM @b WHERE status='expired') AND EXISTS(SELECT 1 FROM dbo.Users WHERE id=@id AND email=@new) SET @ok=1;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH
IF @ok=1 PRINT 'TEST 5 PASS: email confirmation commits once';
ELSE RAISERROR('TEST 5 FAIL: email confirmation commits once',16,1);
IF @@TRANCOUNT>0 ROLLBACK TRAN AccountPortal5;
GO
BEGIN TRAN AccountPortal6
SET NOCOUNT ON;
DECLARE @start datetime2=SYSUTCDATETIME(), @ok bit=0;
BEGIN TRY
DECLARE @id uniqueidentifier=NEWID();
INSERT dbo.Users(id,userName,psw,firstName,lastName,email,question,answer,authType,deleted)
VALUES(@id,'portal_fixture',0x00000000000000000000000000000000,N'First',N'Last',CONVERT(varchar(36),@id)+'@test.invalid','q',0x00000000000000000000000000000000,'Local',0);
INSERT dbo.UserExternalLogin(userId,provider,providerUserId,email) SELECT @id,'Google',CONVERT(varchar(36),@id),email FROM dbo.Users WHERE id=@id;
DECLARE @hash binary(32)=HASHBYTES('SHA2_256',CONVERT(varchar(36),NEWID()));
EXEC dbo.sp_email_change_token_store @id,'new@test.invalid',@hash,4320;
EXEC dbo.sp_account_profile_delete @id,@id;

IF EXISTS(SELECT 1 FROM dbo.Users WHERE id=@id AND deleted=1 AND deletedUtc IS NOT NULL) AND NOT EXISTS(SELECT 1 FROM dbo.UserExternalLogin WHERE userId=@id) AND NOT EXISTS(SELECT 1 FROM dbo.EmailChangeToken WHERE userId=@id) SET @ok=1;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH
IF @ok=1 PRINT 'TEST 6 PASS: soft delete keeps history and releases links';
ELSE RAISERROR('TEST 6 FAIL: soft delete keeps history and releases links',16,1);
IF @@TRANCOUNT>0 ROLLBACK TRAN AccountPortal6;
GO
BEGIN TRAN AccountPortal7
SET NOCOUNT ON;
DECLARE @start datetime2=SYSUTCDATETIME(), @ok bit=0;
BEGIN TRY
DECLARE @id uniqueidentifier=NEWID();
INSERT dbo.Users(id,userName,psw,firstName,lastName,email,question,answer,authType,deleted)
VALUES(@id,'portal_fixture',0x00000000000000000000000000000000,N'First',N'Last',CONVERT(varchar(36),@id)+'@test.invalid','q',0x00000000000000000000000000000000,'Local',0);
EXEC dbo.sp_account_profile_ban 'bb30165a-fd1a-4b54-b921-9334242c9bf6',@id;
EXEC dbo.sp_account_profile_ban 'bb30165a-fd1a-4b54-b921-9334242c9bf6',@id;

IF EXISTS(SELECT 1 FROM dbo.Users WHERE id=@id AND suspended=1) AND (SELECT COUNT(*) FROM dbo.BannedUser WHERE userId=@id)=1 SET @ok=1;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH
IF @ok=1 PRINT 'TEST 7 PASS: admin ban is idempotent and suspends';
ELSE RAISERROR('TEST 7 FAIL: admin ban is idempotent and suspends',16,1);
IF @@TRANCOUNT>0 ROLLBACK TRAN AccountPortal7;
GO
BEGIN TRAN AccountPortal8
SET NOCOUNT ON;
DECLARE @start datetime2=SYSUTCDATETIME(), @ok bit=0;
BEGIN TRY
DECLARE @id uniqueidentifier=NEWID();
INSERT dbo.Users(id,userName,psw,firstName,lastName,email,question,answer,authType,deleted)
VALUES(@id,'portal_fixture',0x00000000000000000000000000000000,N'First',N'Last',CONVERT(varchar(36),@id)+'@test.invalid','q',0x00000000000000000000000000000000,'Local',0);
DECLARE @count int=0;
BEGIN TRY EXEC dbo.sp_account_profile_ban @id,@id; END TRY BEGIN CATCH SET @count+=1; END CATCH
BEGIN TRY EXEC dbo.sp_account_profile_ban '51531700-4900-4000-8000-000000000001',@id; END TRY BEGIN CATCH SET @count+=1; END CATCH

IF @count=2 AND NOT EXISTS(SELECT 1 FROM dbo.BannedUser WHERE userId=@id) SET @ok=1;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH
IF @ok=1 PRINT 'TEST 8 PASS: self ban and nonadmin ban refused';
ELSE RAISERROR('TEST 8 FAIL: self ban and nonadmin ban refused',16,1);
IF @@TRANCOUNT>0 ROLLBACK TRAN AccountPortal8;
GO
BEGIN TRAN AccountPortal9
SET NOCOUNT ON;
DECLARE @start datetime2=SYSUTCDATETIME(), @ok bit=0;
BEGIN TRY
DECLARE @hash binary(32)=HASHBYTES('SHA2_256',CONVERT(varchar(36),NEWID()));
INSERT dbo.EmailLoginToken(email,tokenHash,expiresUtc) VALUES('expired@test.invalid',@hash,DATEADD(second,-1,SYSUTCDATETIME()));
DECLARE @a TABLE(email varchar(255));INSERT @a EXEC dbo.sp_email_login_token_claim @hash;

IF NOT EXISTS(SELECT 1 FROM @a) SET @ok=1;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH
IF @ok=1 PRINT 'TEST 9 PASS: expired email link cannot be claimed';
ELSE RAISERROR('TEST 9 FAIL: expired email link cannot be claimed',16,1);
IF @@TRANCOUNT>0 ROLLBACK TRAN AccountPortal9;
GO
BEGIN TRAN AccountPortal10
SET NOCOUNT ON;
DECLARE @start datetime2=SYSUTCDATETIME(), @ok bit=0;
BEGIN TRY
DECLARE @id uniqueidentifier=NEWID();
INSERT dbo.Users(id,userName,psw,firstName,lastName,email,question,answer,authType,deleted)
VALUES(@id,'portal_fixture',0x00000000000000000000000000000000,N'First',N'Last',CONVERT(varchar(36),@id)+'@test.invalid','q',0x00000000000000000000000000000000,'Local',0);
DECLARE @hash binary(32)=HASHBYTES('SHA2_256',CONVERT(varchar(36),NEWID())),@new varchar(128)=CONVERT(varchar(36),NEWID())+'@test.invalid';
INSERT dbo.BannedUser(email) VALUES(@new);
EXEC dbo.sp_email_change_token_store @id,@new,@hash,4320;
DECLARE @a TABLE(status varchar(32),email varchar(128));INSERT @a EXEC dbo.sp_account_email_confirm @hash;

IF EXISTS(SELECT 1 FROM @a WHERE status='banned') AND NOT EXISTS(SELECT 1 FROM dbo.Users WHERE id=@id AND email=@new) SET @ok=1;
END TRY
BEGIN CATCH
    PRINT ERROR_MESSAGE();
END CATCH
IF @ok=1 PRINT 'TEST 10 PASS: confirmation rejects banned address';
ELSE RAISERROR('TEST 10 FAIL: confirmation rejects banned address',16,1);
IF @@TRANCOUNT>0 ROLLBACK TRAN AccountPortal10;
GO
