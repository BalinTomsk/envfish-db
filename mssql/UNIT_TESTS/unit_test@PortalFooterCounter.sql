SET NOCOUNT ON;
IF OBJECT_ID(N'dbo.fn_portal_footer_counter', N'FN') IS NULL
    THROW 51000, 'TEST 1 FAIL: native footer read contract is missing', 1;
GO
BEGIN TRAN FooterCounter1;
UPDATE dbo.global_configuration SET config_value=N'523428' WHERE config_attribute='counter';
IF dbo.fn_portal_footer_counter()=N'523428' PRINT 'TEST 1 PASS: footer returns the original raw counter';
ELSE RAISERROR('TEST 1 FAIL: raw counter differs',16,1);
ROLLBACK TRAN FooterCounter1;
GO
BEGIN TRAN FooterCounter2;
DELETE dbo.global_configuration WHERE config_attribute='counter';
IF dbo.fn_portal_footer_counter()=N'' PRINT 'TEST 2 PASS: missing counter retains source empty string';
ELSE RAISERROR('TEST 2 FAIL: missing counter differs',16,1);
ROLLBACK TRAN FooterCounter2;
GO
BEGIN TRAN FooterCounter3;
UPDATE dbo.global_configuration SET config_value=NULL WHERE config_attribute='counter';
IF dbo.fn_portal_footer_counter()=N'' PRINT 'TEST 3 PASS: null counter retains source empty string';
ELSE RAISERROR('TEST 3 FAIL: null counter differs',16,1);
ROLLBACK TRAN FooterCounter3;
GO
BEGIN TRAN FooterCounter4;
UPDATE dbo.global_configuration SET config_value=N' 523,428 ' WHERE config_attribute='counter';
IF DATALENGTH(dbo.fn_portal_footer_counter())=18 AND dbo.fn_portal_footer_counter()=N' 523,428 '
 PRINT 'TEST 4 PASS: formatting remains the API client responsibility';
ELSE RAISERROR('TEST 4 FAIL: stored text was reformatted',16,1);
ROLLBACK TRAN FooterCounter4;
GO
BEGIN TRAN FooterCounter5;
UPDATE dbo.global_configuration SET config_value=N'not-a-number' WHERE config_attribute='counter';
IF dbo.fn_portal_footer_counter()=N'not-a-number' PRINT 'TEST 5 PASS: reader preserves invalid text for original client fallback';
ELSE RAISERROR('TEST 5 FAIL: reader changed invalid text',16,1);
ROLLBACK TRAN FooterCounter5;
GO
