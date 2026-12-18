/* =====================================================================
   03_tests.sql  -  Test suite for dbo.trg_tblUsers_GenerateUserName
                    (Patient Account UserRoleId = 2 UserName only:
                     UserName = <PhoneDigits><2-char lowercase initials>;
                     Password is NEVER modified by the trigger)
   ---------------------------------------------------------------------
   * Everything runs inside ONE transaction that is ALWAYS rolled back.
     No test data remains. (IDENTITY values consumed by the rolled-back
     inserts are not reused -> small gaps in UserId. Run on a staging
     copy first if gaps matter.)
   * The transaction holds locks on tblUsers while it runs (seconds).
     Prefer a staging/UAT copy of SMG, or a quiet period.
   * Test rows use placeholder usernames 'ZZTEST_...' and phone numbers
     starting with 0000999 / 00999 so they cannot match real users.
   * The whole script is ONE batch - do not insert GO.
   * Output: one result grid with PASS / FAIL / SKIPPED per test.

   >>> CONFIGURE the section below before running. <<<
   ===================================================================== */
USE [SMG];
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

/* ===================== CONFIGURATION ================================
   Other NOT NULL columns of dbo.tblUsers that have NO default and must
   be supplied on INSERT (see result set 2 of 01_investigation.sql).
   @ExtraVals may reference b.Seq (unique per test row) for columns that
   must be unique, e.g. an Email column.
   ==================================================================== */
DECLARE @ExtraCols nvarchar(max) = N', [Gender], [NRIC], [IsActive], [CreatedBy], [CreatedDateTime]';
DECLARE @ExtraVals nvarchar(max) = N', ''F'', ''ZZNRIC'' + CAST(b.Seq AS varchar(10)), 1, 111, GETDATE()';
DECLARE @UnrelatedColumn   sysname       = N'Gender';              -- used by test 10
DECLARE @UnrelatedNewValue nvarchar(200) = N'M';
/* ==================================================================== */

DECLARE @R TABLE (Id int IDENTITY(1,1), TestNo nvarchar(10), Scenario nvarchar(300),
                  Expected nvarchar(400), Actual nvarchar(400));   -- table variable survives ROLLBACK

DECLARE @t int = OBJECT_ID(N'dbo.tblUsers');
DECLARE @Trg int = OBJECT_ID(N'dbo.trg_tblUsers_GenerateUserName', N'TR');

IF @Trg IS NULL OR OBJECTPROPERTY(@Trg, 'ExecIsTriggerDisabled') = 1
BEGIN
    RAISERROR(N'Trigger dbo.trg_tblUsers_GenerateUserName is missing or disabled. Run 02_deploy_trigger.sql first.', 16, 1);
    RETURN;
END;

DECLARE @PhoneNullable bit = CAST(COLUMNPROPERTY(@t, N'Phone', 'AllowsNull') AS bit);
DECLARE @Block bit = CASE WHEN OBJECT_DEFINITION(@Trg) LIKE N'%@BlockDuplicateUserName bit = 1;%' THEN 1 ELSE 0 END;
DECLARE @UserNameUnique bit = CASE WHEN EXISTS (
        SELECT 1 FROM sys.indexes AS i
        JOIN sys.index_columns AS ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 0
        JOIN sys.columns AS c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
        WHERE i.object_id = @t AND i.is_unique = 1 AND c.name = N'UserName') THEN 1 ELSE 0 END;
DECLARE @RecursiveOn bit = (SELECT is_recursive_triggers_on FROM sys.databases WHERE name = DB_NAME());
DECLARE @NestedOn int = (SELECT CAST(value_in_use AS int) FROM sys.configurations WHERE name = N'nested triggers');

/* Work tables (created before the transaction) */
IF OBJECT_ID(N'tempdb..#Batch') IS NOT NULL DROP TABLE #Batch;
IF OBJECT_ID(N'tempdb..#Ids')   IS NOT NULL DROP TABLE #Ids;
CREATE TABLE #Batch (
    Seq         int IDENTITY(1,1) PRIMARY KEY,
    UserName    nvarchar(200) NOT NULL,
    Password    nvarchar(250) NOT NULL,
    FullName    nvarchar(250) NULL,
    Phone       nvarchar(100) NULL,
    DateOfBirth datetime      NULL,
    UserRoleId  int           NOT NULL
);
SELECT TOP (0) u.UserId, Tag = CAST(N'' AS nvarchar(200))            -- the join stops IDENTITY being copied
INTO #Ids
FROM dbo.tblUsers AS u CROSS JOIN (SELECT 1 AS x) AS j;

DECLARE @InsSql nvarchar(max) =
      N'INSERT INTO dbo.tblUsers (UserName, Password, FullName, Phone, DateOfBirth, UserRoleId' + @ExtraCols + N')
        OUTPUT inserted.UserId, inserted.UserName INTO #Ids (UserId, Tag)
        SELECT b.UserName, b.Password, b.FullName, b.Phone, b.DateOfBirth, b.UserRoleId' + @ExtraVals + N'
        FROM #Batch AS b
        ORDER BY b.Seq;';

DECLARE @Actual nvarchar(400), @Actual2 nvarchar(400), @Actual3 nvarchar(400);
DECLARE @ActualPw nvarchar(400), @ExpectedPw nvarchar(400);
DECLARE @Sql nvarchar(max);
DECLARE @Step nvarchar(20) = N'start';
DECLARE @Err16 int, @Msg16 nvarchar(2048), @Expected16 nvarchar(400), @Actual16 nvarchar(400);
DECLARE @ErrNo int, @ErrMsg nvarchar(2048);

BEGIN TRY
    BEGIN TRANSACTION;

    /* ---------- T01 multi-word patient insert ---------- */
    SET @Step = N'01';
    DELETE #Batch;
    INSERT #Batch (UserName, Password, FullName, Phone, DateOfBirth, UserRoleId)
    VALUES (N'ZZTEST_T01', N'__INIT_PW_01__', N'Ice Milk Tea', N'00009990001', '19800201', 2);
    EXEC sys.sp_executesql @InsSql;
    SELECT @Actual = u.UserName, @ActualPw = u.Password
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T01';
    INSERT @R VALUES
        (N'01a', N'Insert Patient (multi-word): Ice Milk Tea, 00009990001 -> UserName', N'00009990001im', @Actual),
        (N'01b', N'Insert Patient: Password untouched by trigger', N'__INIT_PW_01__', @ActualPw);

    /* ---------- T02 single-word patient insert ---------- */
    SET @Step = N'02';
    DELETE #Batch;
    INSERT #Batch (UserName, Password, FullName, Phone, DateOfBirth, UserRoleId)
    VALUES (N'ZZTEST_T02', N'__INIT_PW_02__', N'Madonna', N'00009990002', '19900815', 2);
    EXEC sys.sp_executesql @InsSql;
    SELECT @Actual = u.UserName, @ActualPw = u.Password
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T02';
    INSERT @R VALUES
        (N'02a', N'Insert Patient (single-word): Madonna, 00009990002 -> UserName', N'00009990002ma', @Actual),
        (N'02b', N'Insert Patient: Password untouched by trigger', N'__INIT_PW_02__', @ActualPw);

    /* ---------- T03 formatted phone + comma/HL7 punctuation name ---------- */
    SET @Step = N'03';
    DELETE #Batch;
    INSERT #Batch (UserName, Password, FullName, Phone, DateOfBirth, UserRoleId)
    VALUES (N'ZZTEST_T03', N'__INIT_PW_03__', N'Tan, Ah Kow', N'+00 (999) 800-02.02', '19751109', 2);
    EXEC sys.sp_executesql @InsSql;
    SELECT @Actual = u.UserName, @ActualPw = u.Password
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T03';
    INSERT @R VALUES
        (N'03a', N'Insert Patient (formatted phone + comma name): UserName', N'009998000202ta', @Actual),
        (N'03b', N'Insert Patient: Password untouched by trigger', N'__INIT_PW_03__', @ActualPw);

    /* ---------- T04 non-patient account (UserRoleId = 1) untouched ---------- */
    SET @Step = N'04';
    DELETE #Batch;
    INSERT #Batch (UserName, Password, FullName, Phone, DateOfBirth, UserRoleId)
    VALUES (N'ZZTEST_T04_STAFF', N'__STAFF_PW__', N'Staff Admin User', N'00009990004', '19850520', 1);
    EXEC sys.sp_executesql @InsSql;
    SELECT @Actual = u.UserName, @ActualPw = u.Password
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T04_STAFF';
    INSERT @R VALUES
        (N'04a', N'Insert Non-Patient (UserRoleId = 1): UserName untouched', N'ZZTEST_T04_STAFF', @Actual),
        (N'04b', N'Insert Non-Patient (UserRoleId = 1): Password untouched', N'__STAFF_PW__', @ActualPw);

    /* ---------- T05 NULL / empty / no-digit phone keeps fallback UserName ---------- */
    SET @Step = N'05';
    IF @PhoneNullable = 1
    BEGIN
        DELETE #Batch;
        INSERT #Batch (UserName, Password, FullName, Phone, DateOfBirth, UserRoleId)
        VALUES (N'ZZTEST_T05A', N'__INIT__', N'Ice Milk Tea', NULL, '19800201', 2);
        EXEC sys.sp_executesql @InsSql;
        SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T05A';
        INSERT @R VALUES (N'05a', N'Insert Patient: Phone NULL -> keep supplied UserName', N'ZZTEST_T05A', @Actual);
    END
    ELSE
        INSERT @R VALUES (N'05a', N'Insert Patient: Phone NULL (Phone is NOT NULL)', N'SKIPPED', NULL);

    DELETE #Batch;
    INSERT #Batch (UserName, Password, FullName, Phone, DateOfBirth, UserRoleId)
    VALUES (N'ZZTEST_T05B', N'__INIT__', N'Ice Milk Tea', N'ABC-XYZ', '19800201', 2);
    EXEC sys.sp_executesql @InsSql;
    SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T05B';
    INSERT @R VALUES (N'05b', N'Insert Patient: Phone without digits -> keep supplied UserName', N'ZZTEST_T05B', @Actual);

    /* ---------- T06 update Phone & FullName preserves custom Password ---------- */
    SET @Step = N'06';
    UPDATE u SET u.Password = N'__CUSTOM_PORTAL_PW__'
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T01';

    UPDATE u SET u.Phone = N'0000 999 0007', u.FullName = N'Green Tea Latte'
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T01';
    SELECT @Actual = u.UserName, @ActualPw = u.Password
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T01';
    INSERT @R VALUES
        (N'06a', N'Update Phone + FullName -> UserName regenerated', N'00009990007gt', @Actual),
        (N'06b', N'Update Phone + FullName (DOB unchanged) -> custom Password preserved', N'__CUSTOM_PORTAL_PW__', @ActualPw);

    /* ---------- T07 update DateOfBirth leaves UserName & Password unchanged ---------- */
    SET @Step = N'07';
    UPDATE u SET u.DateOfBirth = '19800225'
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T01';
    SELECT @Actual = u.UserName, @ActualPw = u.Password
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T01';
    INSERT @R VALUES
        (N'07a', N'Update DOB -> UserName stays PhoneDigits + Initials', N'00009990007gt', @Actual),
        (N'07b', N'Update DOB -> Password untouched by trigger', N'__CUSTOM_PORTAL_PW__', @ActualPw);

    /* ---------- T08 unrelated column update leaves UserName & Password unchanged ---------- */
    SET @Step = N'08';
    UPDATE u SET u.UserName = N'ZZTEST_T08_MANUAL'
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T02';
    SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T02';
    INSERT @R VALUES (N'08a', N'UPDATE of UserName only is not overwritten by trigger', N'ZZTEST_T08_MANUAL', @Actual);

    IF COL_LENGTH(N'dbo.tblUsers', @UnrelatedColumn) IS NOT NULL
    BEGIN
        SET @Sql = N'UPDATE u SET u.' + QUOTENAME(@UnrelatedColumn) + N' = @v
                     FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = @tag;';
        EXEC sys.sp_executesql @Sql, N'@v nvarchar(200), @tag nvarchar(200)', @v = @UnrelatedNewValue, @tag = N'ZZTEST_T02';
        SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T02';
        INSERT @R VALUES (N'08b', N'Update ' + @UnrelatedColumn + N' only -> UserName unchanged', N'ZZTEST_T08_MANUAL', @Actual);
    END
    ELSE
        INSERT @R VALUES (N'08b', N'Unrelated column ' + @UnrelatedColumn + N' not found', N'SKIPPED', NULL);

    /* ---------- T09 multi-row insert (2 valid patients + 1 invalid phone) ---------- */
    SET @Step = N'09';
    DELETE #Batch;
    INSERT #Batch (UserName, Password, FullName, Phone, DateOfBirth, UserRoleId) VALUES
        (N'ZZTEST_T09A', N'__INIT__', N'Alpha Beta',  N'00009990111',     '19710104', 2),
        (N'ZZTEST_T09B', N'__INIT__', N'Solo',        N'(0000) 999-0112', '19720205', 2),
        (N'ZZTEST_T09C', N'__INIT__', N'No Digits',   N'N/A',             '19730306', 2);
    EXEC sys.sp_executesql @InsSql;
    SELECT @Actual = NULL, @Actual2 = NULL, @Actual3 = NULL;
    SELECT @Actual  = MAX(CASE WHEN i.Tag = N'ZZTEST_T09A' THEN u.UserName END),
           @Actual2 = MAX(CASE WHEN i.Tag = N'ZZTEST_T09B' THEN u.UserName END),
           @Actual3 = MAX(CASE WHEN i.Tag = N'ZZTEST_T09C' THEN u.UserName END)
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId;
    INSERT @R VALUES
        (N'09a', N'Multi-row insert row A (multi-word)', N'00009990111ab', @Actual),
        (N'09b', N'Multi-row insert row B (single-word)', N'00009990112so', @Actual2),
        (N'09c', N'Multi-row insert row C (Phone ''N/A'')', N'ZZTEST_T09C', @Actual3);

    /* ---------- T10 invalid phone update keeps existing UserName ---------- */
    SET @Step = N'10';
    UPDATE u SET u.Phone = N'ABC-XYZ'
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T09A';
    SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T09A';
    INSERT @R VALUES (N'10', N'Update Phone -> ''ABC-XYZ'' keeps existing UserName', N'00009990111ab', @Actual);

    /* ---------- T11 no infinite recursion ---------- */
    SET @Step = N'11';
    INSERT @R VALUES (N'11',
        N'All statements above completed without error 217 (max nesting). RECURSIVE_TRIGGERS='
          + CAST(@RecursiveOn AS nvarchar(1)) + N', nested triggers=' + CAST(@NestedOn AS nvarchar(1)),
        N'completed', N'completed');

    /* ---------- T12 identical phone + initials (MUST be the last test) ---------- */
    SET @Step = N'12';
    SET @Expected16 = CASE WHEN @Block = 1          THEN N'blocked: error 51002'
                           WHEN @UserNameUnique = 1 THEN N'blocked: unique index error 2601/2627'
                           ELSE N'both = 00009990016im' END;
    BEGIN TRY
        DELETE #Batch;
        INSERT #Batch (UserName, Password, FullName, Phone, DateOfBirth, UserRoleId) VALUES
            (N'ZZTEST_T12A', N'__INIT__', N'Ice Milk',   N'00009990016',   '19990909', 2),
            (N'ZZTEST_T12B', N'__INIT__', N'Ivan Meyer', N'0000-999-0016', '19990101', 2);
        EXEC sys.sp_executesql @InsSql;

        SELECT @Actual = NULL, @Actual2 = NULL;
        SELECT @Actual  = MAX(CASE WHEN i.Tag = N'ZZTEST_T12A' THEN u.UserName END),
               @Actual2 = MAX(CASE WHEN i.Tag = N'ZZTEST_T12B' THEN u.UserName END)
        FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId;
        SET @Actual16 = CASE WHEN @Actual = @Actual2 THEN N'both = ' + @Actual
                             ELSE N'A=' + ISNULL(@Actual, N'NULL') + N', B=' + ISNULL(@Actual2, N'NULL') END;
    END TRY
    BEGIN CATCH
        SELECT @Err16 = ERROR_NUMBER(), @Msg16 = ERROR_MESSAGE();
        SET @Actual16 = CASE WHEN @Err16 = 51002          THEN N'blocked: error 51002'
                             WHEN @Err16 IN (2601, 2627) THEN N'blocked: unique index error 2601/2627'
                             ELSE N'error ' + CAST(@Err16 AS nvarchar(10)) + N': ' + LEFT(@Msg16, 300) END;
    END CATCH;

    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;          -- always roll back
    INSERT @R VALUES (N'12', N'Two patients, identical phone digits + initials, one INSERT', @Expected16, @Actual16);
END TRY
BEGIN CATCH
    SELECT @ErrNo = ERROR_NUMBER(), @ErrMsg = ERROR_MESSAGE();
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    INSERT @R VALUES (@Step, N'UNEXPECTED ERROR - suite aborted at this step (check @ExtraCols/@ExtraVals)',
                      N'no error', N'error ' + CAST(@ErrNo AS nvarchar(10)) + N': ' + LEFT(@ErrMsg, 350));
END CATCH;

/* ---------- RESULTS ---------- */
SELECT  TestNo, Scenario, Expected, Actual,
        Result = CASE WHEN Expected = N'SKIPPED' THEN N'SKIPPED'
                      WHEN Expected COLLATE Latin1_General_BIN2 = Actual COLLATE Latin1_General_BIN2 THEN N'PASS'
                      ELSE N'FAIL' END
FROM @R
ORDER BY Id;

/* ---------- Confirm nothing was left behind ---------- */
SELECT  LeftoverTestRows = COUNT(*),
        OpenTransactions = @@TRANCOUNT
FROM dbo.tblUsers
WHERE UserName LIKE N'ZZTEST[_]%'
   OR UserName LIKE N'0000999%'
   OR UserName LIKE N'00999%';

DROP TABLE #Batch;
DROP TABLE #Ids;
GO
