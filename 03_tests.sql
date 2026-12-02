/* =====================================================================
   03_tests.sql  -  Test suite for dbo.trg_tblUsers_GenerateUserName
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
   Example:
     @ExtraCols = N', [FullName], [Password], [IsActive], [Email]'
     @ExtraVals = N', N''ZZTEST user'', N''x'', 1,
                     N''zztest'' + CAST(b.Seq AS nvarchar(10)) + N''@example.invalid'''
   ==================================================================== */
DECLARE @ExtraCols nvarchar(max) = N'';
DECLARE @ExtraVals nvarchar(max) = N'';
DECLARE @UnrelatedColumn   sysname       = N'FullName';            -- used by test 10
DECLARE @UnrelatedNewValue nvarchar(200) = N'ZZTEST changed name';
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

DECLARE @DobNullable   bit = CAST(COLUMNPROPERTY(@t, N'DateOfBirth', 'AllowsNull') AS bit);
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
CREATE TABLE #Batch (Seq int IDENTITY(1,1) PRIMARY KEY, UserName nvarchar(200) NOT NULL,
                     Phone nvarchar(100) NULL, DateOfBirth datetime NULL);
SELECT TOP (0) u.UserId, Tag = CAST(N'' AS nvarchar(200))            -- the join stops IDENTITY being copied
INTO #Ids
FROM dbo.tblUsers AS u CROSS JOIN (SELECT 1 AS x) AS j;

DECLARE @InsSql nvarchar(max) =
      N'INSERT INTO dbo.tblUsers (UserName, Phone, DateOfBirth' + @ExtraCols + N')
        OUTPUT inserted.UserId, inserted.UserName INTO #Ids (UserId, Tag)
        SELECT b.UserName, b.Phone, b.DateOfBirth' + @ExtraVals + N'
        FROM #Batch AS b
        ORDER BY b.Seq;';

/* Column list for "unrelated columns unchanged" checks */
DECLARE @Cols nvarchar(max) = STUFF((
        SELECT N', ' + QUOTENAME(c.name)
        FROM sys.columns AS c
        WHERE c.object_id = @t
          AND c.name NOT IN (N'UserName', N'Phone', N'DateOfBirth')
          AND c.is_computed = 0
          AND TYPE_NAME(c.system_type_id) NOT IN (N'timestamp')
        ORDER BY c.column_id
        FOR XML PATH('')), 1, 2, N'');
DECLARE @SnapSql nvarchar(max) =
      N'SELECT @x = (SELECT ' + @Cols + N'
                     FROM dbo.tblUsers AS u
                     WHERE u.UserId IN (SELECT i.UserId FROM #Ids AS i WHERE i.Tag = @tag)
                     FOR XML RAW, BINARY BASE64);';

/* Same, but also excluding the unrelated column changed by test 10 */
DECLARE @Cols2 nvarchar(max) = STUFF((
        SELECT N', ' + QUOTENAME(c.name)
        FROM sys.columns AS c
        WHERE c.object_id = @t
          AND c.name NOT IN (N'UserName', N'Phone', N'DateOfBirth', @UnrelatedColumn)
          AND c.is_computed = 0
          AND TYPE_NAME(c.system_type_id) NOT IN (N'timestamp')
        ORDER BY c.column_id
        FOR XML PATH('')), 1, 2, N'');
DECLARE @SnapSql2 nvarchar(max) = REPLACE(@SnapSql, @Cols, @Cols2);

DECLARE @Actual nvarchar(400), @Actual2 nvarchar(400), @Actual3 nvarchar(400);
DECLARE @Before nvarchar(max), @After nvarchar(max), @Sql nvarchar(max);
DECLARE @Step nvarchar(20) = N'start';
DECLARE @Err16 int, @Msg16 nvarchar(2048), @Expected16 nvarchar(400), @Actual16 nvarchar(400);
DECLARE @ErrNo int, @ErrMsg nvarchar(2048);

BEGIN TRY
    BEGIN TRANSACTION;

    /* ---------- T01 single-row insert, valid phone + DOB ---------- */
    SET @Step = N'01';
    DELETE #Batch;
    INSERT #Batch (UserName, Phone, DateOfBirth) VALUES (N'ZZTEST_T01', N'00009990001', '19900520');
    EXEC sys.sp_executesql @InsSql;
    SET @Actual = NULL;
    SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T01';
    INSERT @R VALUES (N'01', N'Insert: Phone 00009990001, DOB 1990-05-20', N'000099900011990', @Actual);

    /* ---------- T02 phone with + spaces - ( ) . ---------- */
    SET @Step = N'02';
    DELETE #Batch;
    INSERT #Batch (UserName, Phone, DateOfBirth) VALUES (N'ZZTEST_T02', N'+00 (999) 800-02.02', '19851210');
    EXEC sys.sp_executesql @InsSql;
    SET @Actual = NULL;
    SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T02';
    INSERT @R VALUES (N'02', N'Insert: Phone ''+00 (999) 800-02.02'', DOB 1985-12-10', N'0099980002021985', @Actual);

    /* ---------- T03 NULL phone ---------- */
    SET @Step = N'03';
    IF @PhoneNullable = 1
    BEGIN
        DELETE #Batch;
        INSERT #Batch (UserName, Phone, DateOfBirth) VALUES (N'ZZTEST_T03', NULL, '19900520');
        EXEC sys.sp_executesql @InsSql;
        SET @Actual = NULL;
        SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T03';
        INSERT @R VALUES (N'03', N'Insert: Phone NULL -> keep supplied UserName', N'ZZTEST_T03', @Actual);
    END
    ELSE
        INSERT @R VALUES (N'03', N'Insert: Phone NULL (Phone column is NOT NULL)', N'SKIPPED', NULL);

    /* ---------- T04 empty phone, and spaces-only phone ---------- */
    SET @Step = N'04';
    DELETE #Batch;
    INSERT #Batch (UserName, Phone, DateOfBirth) VALUES (N'ZZTEST_T04', N'', '19900520');
    EXEC sys.sp_executesql @InsSql;
    SET @Actual = NULL;
    SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T04';
    INSERT @R VALUES (N'04a', N'Insert: Phone '''' -> keep supplied UserName', N'ZZTEST_T04', @Actual);

    DELETE #Batch;
    INSERT #Batch (UserName, Phone, DateOfBirth) VALUES (N'ZZTEST_T04B', N'    ', '19900520');
    EXEC sys.sp_executesql @InsSql;
    SET @Actual = NULL;
    SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T04B';
    INSERT @R VALUES (N'04b', N'Insert: Phone of spaces only -> keep supplied UserName', N'ZZTEST_T04B', @Actual);

    /* ---------- T05 phone without digits ---------- */
    SET @Step = N'05';
    DELETE #Batch;
    INSERT #Batch (UserName, Phone, DateOfBirth) VALUES (N'ZZTEST_T05', N'ABC-XYZ', '19900520');
    EXEC sys.sp_executesql @InsSql;
    SET @Actual = NULL;
    SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T05';
    INSERT @R VALUES (N'05', N'Insert: Phone ''ABC-XYZ'' -> keep supplied UserName', N'ZZTEST_T05', @Actual);

    /* ---------- T06 valid phone, NULL DOB ---------- */
    SET @Step = N'06';
    IF @DobNullable = 1
    BEGIN
        DELETE #Batch;
        INSERT #Batch (UserName, Phone, DateOfBirth) VALUES (N'ZZTEST_T06', N'+00 999-0006', NULL);
        EXEC sys.sp_executesql @InsSql;
        SET @Actual = NULL;
        SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T06';
        INSERT @R VALUES (N'06', N'Insert: Phone ''+00 999-0006'', DOB NULL -> phone only', N'009990006', @Actual);
    END
    ELSE
        INSERT @R VALUES (N'06', N'Insert: DOB NULL (DateOfBirth column is NOT NULL - rule cannot occur)', N'SKIPPED', NULL);

    /* ---------- T07 update phone (+ T15 unrelated columns unchanged) ---------- */
    SET @Step = N'07';
    SET @Before = NULL;
    EXEC sys.sp_executesql @SnapSql, N'@tag nvarchar(200), @x nvarchar(max) OUTPUT', @tag = N'ZZTEST_T01', @x = @Before OUTPUT;

    UPDATE u SET u.Phone = N'0000 999 0007'
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T01';
    SET @Actual = NULL;
    SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T01';
    INSERT @R VALUES (N'07', N'Update Phone -> ''0000 999 0007'' (DOB 1990)', N'000099900071990', @Actual);

    /* ---------- T08 update DOB ---------- */
    SET @Step = N'08';
    UPDATE u SET u.DateOfBirth = '20000101'
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T01';
    SET @Actual = NULL;
    SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T01';
    INSERT @R VALUES (N'08', N'Update DateOfBirth -> 2000-01-01', N'000099900072000', @Actual);

    /* T15 (part 1): after Phone + DOB updates, all other columns identical */
    SET @Step = N'15a';
    SET @After = NULL;
    EXEC sys.sp_executesql @SnapSql, N'@tag nvarchar(200), @x nvarchar(max) OUTPUT', @tag = N'ZZTEST_T01', @x = @After OUTPUT;
    INSERT @R VALUES (N'15a', N'Other columns unchanged after Phone/DOB updates (audit columns would show here)',
                      N'unchanged', CASE WHEN @Before = @After THEN N'unchanged' ELSE N'CHANGED: ' + LEFT(@After, 380) END);

    /* ---------- T09 DOB valid -> NULL ---------- */
    SET @Step = N'09';
    IF @DobNullable = 1
    BEGIN
        UPDATE u SET u.DateOfBirth = NULL
        FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T01';
        SET @Actual = NULL;
        SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T01';
        INSERT @R VALUES (N'09', N'Update DateOfBirth 2000-01-01 -> NULL -> phone only', N'00009990007', @Actual);
    END
    ELSE
        INSERT @R VALUES (N'09', N'Update DOB to NULL (DateOfBirth column is NOT NULL - rule cannot occur)', N'SKIPPED', NULL);

    /* ---------- T10 unrelated column update keeps UserName ---------- */
    SET @Step = N'10';
    -- make UserName differ from the rule so a wrong regeneration would be visible
    UPDATE u SET u.UserName = N'ZZTEST_T10_MANUAL'
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T02';
    SET @Actual = NULL;
    SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T02';
    INSERT @R VALUES (N'10a', N'UPDATE of UserName only is not overwritten by the trigger', N'ZZTEST_T10_MANUAL', @Actual);

    IF COL_LENGTH(N'dbo.tblUsers', @UnrelatedColumn) IS NOT NULL
    BEGIN
        SET @Before = NULL;
        EXEC sys.sp_executesql @SnapSql2, N'@tag nvarchar(200), @x nvarchar(max) OUTPUT', @tag = N'ZZTEST_T02', @x = @Before OUTPUT;

        SET @Sql = N'UPDATE u SET u.' + QUOTENAME(@UnrelatedColumn) + N' = @v
                     FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = @tag;';
        EXEC sys.sp_executesql @Sql, N'@v nvarchar(200), @tag nvarchar(200)', @v = @UnrelatedNewValue, @tag = N'ZZTEST_T02';
        SET @Actual = NULL;
        SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T02';
        INSERT @R VALUES (N'10b', N'Update ' + @UnrelatedColumn + N' only -> UserName unchanged', N'ZZTEST_T10_MANUAL', @Actual);

        SET @After = NULL;
        EXEC sys.sp_executesql @SnapSql2, N'@tag nvarchar(200), @x nvarchar(max) OUTPUT', @tag = N'ZZTEST_T02', @x = @After OUTPUT;
        INSERT @R VALUES (N'15b', N'After updating ' + @UnrelatedColumn + N', every other column is unchanged',
                          N'unchanged',
                          CASE WHEN @Before = @After THEN N'unchanged' ELSE N'CHANGED: ' + LEFT(@After, 380) END);
    END
    ELSE
        INSERT @R VALUES (N'10b', N'Unrelated column ' + @UnrelatedColumn + N' not found - set @UnrelatedColumn', N'SKIPPED', NULL);

    /* ORM-style update: Phone/DOB in SET list with the SAME values */
    UPDATE u SET u.Phone = u.Phone, u.DateOfBirth = u.DateOfBirth
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T02';
    SET @Actual = NULL;
    SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T02';
    INSERT @R VALUES (N'10c', N'SET Phone = Phone, DateOfBirth = DateOfBirth (no real change) -> UserName unchanged', N'ZZTEST_T10_MANUAL', @Actual);

    /* ---------- T11 multi-row insert (2 valid + 1 invalid) ---------- */
    SET @Step = N'11';
    DELETE #Batch;
    INSERT #Batch (UserName, Phone, DateOfBirth) VALUES
        (N'ZZTEST_T11A', N'00009990111',     '19710101'),
        (N'ZZTEST_T11B', N'(0000) 999-0112', '19720202'),
        (N'ZZTEST_T11C', N'N/A',             '19730303');
    EXEC sys.sp_executesql @InsSql;
    SELECT @Actual = NULL, @Actual2 = NULL, @Actual3 = NULL;
    SELECT @Actual  = MAX(CASE WHEN i.Tag = N'ZZTEST_T11A' THEN u.UserName END),
           @Actual2 = MAX(CASE WHEN i.Tag = N'ZZTEST_T11B' THEN u.UserName END),
           @Actual3 = MAX(CASE WHEN i.Tag = N'ZZTEST_T11C' THEN u.UserName END)
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId;
    INSERT @R VALUES (N'11a', N'Multi-row insert row A', N'000099901111971', @Actual),
                     (N'11b', N'Multi-row insert row B', N'000099901121972', @Actual2),
                     (N'11c', N'Multi-row insert row C (Phone ''N/A'')', N'ZZTEST_T11C', @Actual3);

    /* ---------- T12 multi-row update ---------- */
    SET @Step = N'12';
    UPDATE u SET u.DateOfBirth = DATEADD(YEAR, 10, u.DateOfBirth)
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId
    WHERE i.Tag IN (N'ZZTEST_T11A', N'ZZTEST_T11B', N'ZZTEST_T11C');
    SELECT @Actual = NULL, @Actual2 = NULL, @Actual3 = NULL;
    SELECT @Actual  = MAX(CASE WHEN i.Tag = N'ZZTEST_T11A' THEN u.UserName END),
           @Actual2 = MAX(CASE WHEN i.Tag = N'ZZTEST_T11B' THEN u.UserName END),
           @Actual3 = MAX(CASE WHEN i.Tag = N'ZZTEST_T11C' THEN u.UserName END)
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId;
    INSERT @R VALUES (N'12a', N'Multi-row update row A (DOB +10y)', N'000099901111981', @Actual),
                     (N'12b', N'Multi-row update row B (DOB +10y)', N'000099901121982', @Actual2),
                     (N'12c', N'Multi-row update row C (invalid phone stays preserved)', N'ZZTEST_T11C', @Actual3);

    /* ---------- T13 no infinite recursion ---------- */
    SET @Step = N'13';
    INSERT @R VALUES (N'13',
        N'All statements above completed without error 217 (max nesting). RECURSIVE_TRIGGERS='
          + CAST(@RecursiveOn AS nvarchar(1)) + N', nested triggers=' + CAST(@NestedOn AS nvarchar(1)),
        N'completed', N'completed');

    /* ---------- T14 invalid phone does not overwrite existing username ---------- */
    SET @Step = N'14';
    UPDATE u SET u.Phone = N''
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T11A';
    SET @Actual = NULL;
    SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T11A';
    INSERT @R VALUES (N'14a', N'Update Phone -> '''' keeps existing username', N'000099901111981', @Actual);

    UPDATE u SET u.Phone = N'ABC-XYZ'
    FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T11A';
    SET @Actual = NULL;
    SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T11A';
    INSERT @R VALUES (N'14b', N'Update Phone -> ''ABC-XYZ'' keeps existing username', N'000099901111981', @Actual);

    IF @PhoneNullable = 1
    BEGIN
        UPDATE u SET u.Phone = NULL
        FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T11A';
        SET @Actual = NULL;
        SELECT @Actual = u.UserName FROM dbo.tblUsers AS u JOIN #Ids AS i ON i.UserId = u.UserId WHERE i.Tag = N'ZZTEST_T11A';
        INSERT @R VALUES (N'14c', N'Update Phone -> NULL keeps existing username', N'000099901111981', @Actual);
    END;

    /* ---------- T16 identical phone + DOB (MUST be the last test:
                  an error inside a trigger dooms the transaction) ---------- */
    SET @Step = N'16';
    SET @Expected16 = CASE WHEN @Block = 1          THEN N'blocked: error 51002'
                           WHEN @UserNameUnique = 1 THEN N'blocked: unique index error 2601/2627'
                           ELSE N'both = 000099900161999' END;
    BEGIN TRY
        DELETE #Batch;
        INSERT #Batch (UserName, Phone, DateOfBirth) VALUES
            (N'ZZTEST_T16A', N'00009990016',   '19990909'),
            (N'ZZTEST_T16B', N'0000-999-0016', '19990101');
        EXEC sys.sp_executesql @InsSql;

        SELECT @Actual = NULL, @Actual2 = NULL;
        SELECT @Actual  = MAX(CASE WHEN i.Tag = N'ZZTEST_T16A' THEN u.UserName END),
               @Actual2 = MAX(CASE WHEN i.Tag = N'ZZTEST_T16B' THEN u.UserName END)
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
    INSERT @R VALUES (N'16', N'Two users, identical phone digits + birth year, one INSERT', @Expected16, @Actual16);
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
                      WHEN Expected = Actual     THEN N'PASS'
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
