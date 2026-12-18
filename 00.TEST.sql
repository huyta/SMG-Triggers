-- =====================================================================
-- 00.TEST.sql - Backup snippet, trigger verification, and rolled-back
--               smoke tests for Patient Account credential generation
-- =====================================================================
USE [SMG];
GO

SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO

-- 1. Backup dbo.tblUsers (uses dynamic SQL so re-running does not hit compile-time Msg 2714)
DECLARE @BackupTable SYSNAME = N'tblUsers_Backup_20261211';
DECLARE @BackupFullName NVARCHAR(300) = N'dbo.' + QUOTENAME(@BackupTable);

IF OBJECT_ID(@BackupFullName, N'U') IS NOT NULL
BEGIN
    PRINT N'Backup table ' + @BackupFullName + N' already exists - skipping backup step.';
END
ELSE
BEGIN
    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @Sql NVARCHAR(MAX) =
            N'SELECT * INTO ' + @BackupFullName + N' FROM dbo.tblUsers WITH (TABLOCKX, HOLDLOCK);';
        EXEC sys.sp_executesql @Sql;

        DECLARE @CountSql NVARCHAR(MAX) =
            N'SELECT (SELECT COUNT_BIG(*) FROM dbo.tblUsers) AS OriginalRows, '
            + N'(SELECT COUNT_BIG(*) FROM ' + @BackupFullName + N') AS BackupRows;';
        EXEC sys.sp_executesql @CountSql;

        COMMIT TRANSACTION;

        PRINT N'tblUsers backup completed successfully.';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        THROW;
    END CATCH;
END;
GO


-- 2. Verify active triggers on dbo.tblUsers
SELECT
    name AS TriggerName,
    is_disabled AS IsDisabled
FROM sys.triggers
WHERE parent_id = OBJECT_ID(N'dbo.tblUsers');
GO


-- 3. Rolled-back smoke test covering the Patient Account rules (UserRoleId = 2):
--    Trigger behavior (UserName ONLY — Password must NEVER be modified by trigger):
--      Example 1 (Multi-word name):  Ice Milk Tea | 98882233 -> 98882233im (Password unchanged)
--      Example 2 (Single-word name): Madonna      | 98882233 -> 98882233ma (Password unchanged)
--      Example 3 (Formatted phone):  Tan, Ah Kow  | +65 9888-2233 -> 6598882233ta (Password unchanged)
--      Example 4 (No digits):        Ice Milk Tea | ABC-XYZ  -> fallback preserved (Password unchanged)
--      Example 5 (Non-patient):      UserRoleId = 1          -> UserName & Password untouched
--      Example 6 (Phone/Name/DOB updates): UserName updates on Phone/FullName; Password ALWAYS preserved
--    Stored Procedure behavior (SP_Import_Data_From_ORM):
--      Sets initial encrypted Password = Lsi@<dd><dd> on INSERT (e.g. 1980-02-01 -> Lsi@0101),
--      while the trigger sets UserName = 98882233im.
BEGIN TRY
    BEGIN TRANSACTION;

    DECLARE @TestUsers TABLE (Tag VARCHAR(30), UserId INT);

    INSERT INTO dbo.tblUsers
    (
        UserName,
        Password,
        FullName,
        DateOfBirth,
        Gender,
        NRIC,
        Phone,
        UserRoleId,
        IsActive,
        CreatedBy,
        CreatedDateTime
    )
    OUTPUT INSERTED.UserName, INSERTED.UserId INTO @TestUsers(Tag, UserId)
    VALUES
    (
        '__TEST_MULTI_WORD__',
        '__INIT_PW_1__',
        'Ice Milk Tea',
        '1980-02-01',
        'F',
        'S9999901A',
        '98882233',
        2,            -- Patient account
        1,
        111,
        GETDATE()
    ),
    (
        '__TEST_SINGLE_WORD__',
        '__INIT_PW_2__',
        'Madonna',
        '1990-08-15',
        'F',
        'S9999902B',
        '98882233',
        2,            -- Patient account
        1,
        111,
        GETDATE()
    ),
    (
        '__TEST_FORMATTED__',
        '__INIT_PW_3__',
        'Tan, Ah Kow',
        '1975-11-09',
        'M',
        'S9999904D',
        '+65 9888-2233',
        2,            -- Patient account
        1,
        111,
        GETDATE()
    ),
    (
        '__TEST_NO_DIGITS__',
        '__INIT_PW_4__',
        'Ice Milk Tea',
        '1980-02-01',
        'F',
        'S9999905E',
        'ABC-XYZ',
        2,            -- Patient account
        1,
        111,
        GETDATE()
    ),
    (
        '__TEST_STAFF_USER__',
        '__STAFF_PW__',
        'Staff Admin User',
        '1985-05-20',
        'M',
        'S9999903C',
        '91112222',
        1,            -- Non-patient account (must NOT be modified)
        1,
        111,
        GETDATE()
    );

    -- Verify trigger INSERT results (UserName generated for patients; Password NEVER modified by trigger)
    SELECT
        t.Tag,
        u.UserId,
        u.UserRoleId,
        u.FullName,
        u.Phone,
        CONVERT(CHAR(10), u.DateOfBirth, 105) AS DOB_DDMMYYYY,
        u.UserName AS ActualUserName,
        exp.ExpectedUserName,
        CASE
            WHEN u.UserName COLLATE Latin1_General_BIN2 = exp.ExpectedUserName COLLATE Latin1_General_BIN2
                THEN 'PASS'
            ELSE 'FAIL'
        END AS UserNameCheck,
        CASE
            WHEN u.Password COLLATE Latin1_General_BIN2 = exp.ExpectedPassword COLLATE Latin1_General_BIN2
                THEN 'PASS (Untouched by trigger)'
            ELSE 'FAIL'
        END AS PasswordCheck
    FROM dbo.tblUsers AS u
    INNER JOIN @TestUsers AS t
        ON t.UserId = u.UserId
    CROSS APPLY
    (
        SELECT
            CASE t.Tag
                WHEN '__TEST_MULTI_WORD__'  THEN '98882233im'
                WHEN '__TEST_SINGLE_WORD__' THEN '98882233ma'
                WHEN '__TEST_FORMATTED__'   THEN '6598882233ta'
                WHEN '__TEST_NO_DIGITS__'   THEN '__TEST_NO_DIGITS__'
                WHEN '__TEST_STAFF_USER__'  THEN '__TEST_STAFF_USER__'
            END AS ExpectedUserName,
            CASE t.Tag
                WHEN '__TEST_MULTI_WORD__'  THEN '__INIT_PW_1__'
                WHEN '__TEST_SINGLE_WORD__' THEN '__INIT_PW_2__'
                WHEN '__TEST_FORMATTED__'   THEN '__INIT_PW_3__'
                WHEN '__TEST_NO_DIGITS__'   THEN '__INIT_PW_4__'
                WHEN '__TEST_STAFF_USER__'  THEN '__STAFF_PW__'
            END AS ExpectedPassword
    ) AS exp;

    -- Test UPDATE of Phone, FullName, and DateOfBirth (UserName updates; Password MUST remain unchanged)
    UPDATE u
    SET u.Password = '__CUSTOM_PORTAL_PW__'
    FROM dbo.tblUsers AS u
    INNER JOIN @TestUsers AS t ON t.UserId = u.UserId
    WHERE t.Tag = '__TEST_MULTI_WORD__';

    UPDATE u
    SET u.Phone = '97776655',
        u.FullName = 'Green Tea Latte',
        u.DateOfBirth = '1980-02-25'
    FROM dbo.tblUsers AS u
    INNER JOIN @TestUsers AS t ON t.UserId = u.UserId
    WHERE t.Tag = '__TEST_MULTI_WORD__';

    -- Expected: UserName = '97776655gt', Password still '__CUSTOM_PORTAL_PW__' even after DOB change
    SELECT
        'Phone+FullName+DOB Update' AS Scenario,
        u.UserId,
        u.FullName,
        u.Phone,
        CONVERT(CHAR(10), u.DateOfBirth, 105) AS DOB_DDMMYYYY,
        u.UserName AS ActualUserName,
        '97776655gt' AS ExpectedUserName,
        CASE
            WHEN u.UserName COLLATE Latin1_General_BIN2 = '97776655gt' COLLATE Latin1_General_BIN2
                THEN 'PASS'
            ELSE 'FAIL'
        END AS UserNameCheck,
        CASE
            WHEN u.Password COLLATE Latin1_General_BIN2 = '__CUSTOM_PORTAL_PW__' COLLATE Latin1_General_BIN2
                THEN 'PASS (Password untouched by trigger)'
            ELSE 'FAIL'
        END AS PasswordCheck
    FROM dbo.tblUsers AS u
    INNER JOIN @TestUsers AS t ON t.UserId = u.UserId
    WHERE t.Tag = '__TEST_MULTI_WORD__';

    -- End-to-end ORM SP test: SP sets Lsi@0101 password on INSERT + trigger sets UserName = 98882233im
    EXEC dbo.SP_Import_Data_From_ORM
        @PatientName     = 'ICE MILK TEA',
        @NRIC            = 'S9999999Z',
        @DateOfBirth     = '1980-02-01',
        @Gender          = 'F',
        @AccessionNumber = 'ACC_TEST_001',
        @Phone           = '98882233';

    SELECT
        'ORM SP Insert (End-to-End)' AS Scenario,
        u.UserId,
        u.FullName,
        u.Phone,
        CONVERT(CHAR(10), u.DateOfBirth, 105) AS DOB_DDMMYYYY,
        u.UserName AS ActualUserName,
        '98882233im' AS ExpectedUserName,
        CASE
            WHEN u.UserName COLLATE Latin1_General_BIN2 = '98882233im' COLLATE Latin1_General_BIN2
                THEN 'PASS'
            ELSE 'FAIL'
        END AS UserNameCheck,
        CASE
            WHEN u.Password COLLATE Latin1_General_BIN2 = dbo.fun_Password_EncriptionDecryption('Lsi@0101') COLLATE Latin1_General_BIN2
                THEN 'PASS (Lsi@0101 from SP)'
            ELSE 'FAIL'
        END AS PasswordCheck
    FROM dbo.tblUsers AS u
    WHERE u.NRIC = 'S9999999Z'
      AND u.UserRoleId = 2;

    -- Password reset SP test (dbo.sp_ResetUserPassword):
    --   Patient (UserRoleId = 2, DOB 1980-02-25) -> resets to Lsi@2525, UserName stays 97776655gt
    --   Staff   (UserRoleId = 1, DOB 1985-05-20) -> resets to 19850520, UserName stays __TEST_STAFF_USER__
    DECLARE @ResetPatientId INT = (SELECT UserId FROM @TestUsers WHERE Tag = '__TEST_MULTI_WORD__');
    DECLARE @ResetStaffId   INT = (SELECT UserId FROM @TestUsers WHERE Tag = '__TEST_STAFF_USER__');

    EXEC dbo.sp_ResetUserPassword @UserId = @ResetPatientId;
    EXEC dbo.sp_ResetUserPassword @UserId = @ResetStaffId;

    SELECT
        'sp_ResetUserPassword' AS Scenario,
        t.Tag,
        u.UserId,
        u.UserRoleId,
        CONVERT(CHAR(10), u.DateOfBirth, 105) AS DOB_DDMMYYYY,
        u.UserName AS ActualUserName,
        CASE
            WHEN t.Tag = '__TEST_MULTI_WORD__'
                 AND u.UserName COLLATE Latin1_General_BIN2 = '97776655gt' COLLATE Latin1_General_BIN2
                THEN 'PASS'
            WHEN t.Tag = '__TEST_STAFF_USER__'
                 AND u.UserName COLLATE Latin1_General_BIN2 = '__TEST_STAFF_USER__' COLLATE Latin1_General_BIN2
                THEN 'PASS'
            ELSE 'FAIL'
        END AS UserNameCheck,
        CASE
            WHEN t.Tag = '__TEST_MULTI_WORD__'
                 AND u.Password COLLATE Latin1_General_BIN2 = dbo.fun_Password_EncriptionDecryption('Lsi@2525') COLLATE Latin1_General_BIN2
                THEN 'PASS (Patient -> Lsi@2525)'
            WHEN t.Tag = '__TEST_STAFF_USER__'
                 AND u.Password COLLATE Latin1_General_BIN2 = dbo.fun_Password_EncriptionDecryption('19850520') COLLATE Latin1_General_BIN2
                THEN 'PASS (Staff -> 19850520)'
            ELSE 'FAIL'
        END AS PasswordCheck
    FROM dbo.tblUsers AS u
    INNER JOIN @TestUsers AS t ON t.UserId = u.UserId
    WHERE t.Tag IN ('__TEST_MULTI_WORD__', '__TEST_STAFF_USER__');

    -- First-login change password + change phone (dbo.sp_ChangeUserPasswordWithOtherDetails):
    --   Patient logs in as 97776655gt / Lsi@2525, sets a new password AND a new phone 91234567.
    --   Trigger renames UserName to 91234567gt; the SP must still return 1 row with the NEW UserName.
    --   (Before the fix the SP's result set was empty because it filtered on the old UserName.)
    EXEC dbo.sp_ChangeUserPasswordWithOtherDetails
        @UserName         = '97776655gt',
        @Email            = N'test.patient@example.com',
        @Phone            = N'91234567',
        @Password         = 'Lsi@2525',
        @NewPassword      = 'NewPw@2026',
        @PhoneCountryCode = '+65',
        @PhoneCountryFlag = 'sg';

    SELECT
        'sp_ChangeUserPasswordWithOtherDetails (phone changed)' AS Scenario,
        u.UserId,
        u.Phone,
        u.UserName AS ActualUserName,
        '91234567gt' AS ExpectedUserName,
        CASE
            WHEN u.UserName COLLATE Latin1_General_BIN2 = '91234567gt' COLLATE Latin1_General_BIN2
                THEN 'PASS'
            ELSE 'FAIL'
        END AS UserNameCheck,
        CASE
            WHEN u.Password COLLATE Latin1_General_BIN2 = dbo.fun_Password_EncriptionDecryption('NewPw@2026') COLLATE Latin1_General_BIN2
                THEN 'PASS (New password saved)'
            ELSE 'FAIL'
        END AS PasswordCheck
    FROM dbo.tblUsers AS u
    INNER JOIN @TestUsers AS t ON t.UserId = u.UserId
    WHERE t.Tag = '__TEST_MULTI_WORD__';

    ROLLBACK TRANSACTION;
    PRINT 'Smoke test completed and rolled back cleanly.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0
        ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO
