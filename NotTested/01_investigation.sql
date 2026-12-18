/* =====================================================================
   01_investigation.sql
   READ-ONLY pre-implementation checks for SMG.dbo.tblUsers
   ---------------------------------------------------------------------
   Run in SSMS (Results to Grid). Nothing here changes data or schema
   (one #temp table is used for the data preview and dropped at the end).
   Review every result set against the checklist in README.md before
   running 02_deploy_trigger.sql.
   ===================================================================== */
USE [SMG];
GO
SET NOCOUNT ON;
GO

/* ---------------------------------------------------------------------
   1. SQL Server version, edition, compatibility level, collation
      The trigger needs SQL Server 2012+ (major version >= 11) for THROW.
   --------------------------------------------------------------------- */
SELECT  Check_                = '1. Version',
        FullVersion           = @@VERSION,
        ProductVersion        = SERVERPROPERTY('ProductVersion'),
        MajorVersion          = PARSENAME(CONVERT(varchar(32), SERVERPROPERTY('ProductVersion')), 4),
        ProductLevel          = SERVERPROPERTY('ProductLevel'),
        Edition               = SERVERPROPERTY('Edition'),
        DbCompatibilityLevel  = d.compatibility_level,
        DbCollation           = d.collation_name
FROM sys.databases AS d
WHERE d.name = DB_NAME();
GO

/* ---------------------------------------------------------------------
   2. Column definitions of dbo.tblUsers
      Look at: UserId (identity? type), UserName (length, NOT NULL,
      default?), Phone (length, nullable?), DateOfBirth (nullable?),
      rowversion/timestamp columns, computed columns, audit columns.
   --------------------------------------------------------------------- */
SELECT  Check_            = '2. Columns',
        c.column_id,
        ColumnName        = c.name,
        DataType          = TYPE_NAME(c.user_type_id),
        MaxChars          = CASE WHEN c.max_length = -1 THEN 'MAX'
                                 WHEN TYPE_NAME(c.system_type_id) IN ('nvarchar', 'nchar')
                                      THEN CAST(c.max_length / 2 AS varchar(10))
                                 ELSE CAST(c.max_length AS varchar(10)) END,
        c.is_nullable,
        c.is_identity,
        c.is_computed,
        c.collation_name,
        DefaultConstraint = dc.name,
        DefaultDefinition = dc.definition
FROM sys.columns AS c
LEFT JOIN sys.default_constraints AS dc
       ON dc.parent_object_id = c.object_id
      AND dc.parent_column_id = c.column_id
WHERE c.object_id = OBJECT_ID(N'dbo.tblUsers')
ORDER BY c.column_id;
GO

/* ---------------------------------------------------------------------
   3. Quick answers for the columns this feature depends on
   --------------------------------------------------------------------- */
DECLARE @t int = OBJECT_ID(N'dbo.tblUsers');

SELECT Check_ = '3. Key facts', Item, Result
FROM (VALUES
  (1, 'Table exists',
      CASE WHEN @t IS NULL THEN 'NO - STOP' ELSE 'YES' END),
  (2, 'DateOfBirth allows NULL',
      CASE COLUMNPROPERTY(@t, 'DateOfBirth', 'AllowsNull')
           WHEN 1 THEN 'YES - trigger does not use DateOfBirth; SPs use DateOfBirth for initial password on INSERT'
           WHEN 0 THEN 'NO - DateOfBirth is NOT NULL (trigger does not use DateOfBirth). Column will NOT be altered.'
           ELSE 'COLUMN NOT FOUND - STOP' END),
  (3, 'Phone allows NULL',
      CASE COLUMNPROPERTY(@t, 'Phone', 'AllowsNull')
           WHEN 1 THEN 'YES' WHEN 0 THEN 'NO (test 3 will be SKIPPED)' ELSE 'COLUMN NOT FOUND - STOP' END),
  (4, 'UserName allows NULL',
      CASE COLUMNPROPERTY(@t, 'UserName', 'AllowsNull')
           WHEN 0 THEN 'NO (as expected) - every INSERT must still supply a UserName or have a DEFAULT'
           WHEN 1 THEN 'YES (differs from spec)' ELSE 'COLUMN NOT FOUND - STOP' END),
  (5, 'UserId is IDENTITY',
      CASE COLUMNPROPERTY(@t, 'UserId', 'IsIdentity')
           WHEN 1 THEN 'YES' WHEN 0 THEN 'NO (tests assume IDENTITY - adjust 03_tests.sql)' ELSE 'COLUMN NOT FOUND - STOP' END),
  (6, 'UserId backed by a single-column PK/UNIQUE index',
      CASE WHEN EXISTS (
            SELECT 1
            FROM sys.indexes AS i
            WHERE i.object_id = @t AND i.is_unique = 1 AND i.has_filter = 0
              AND (SELECT COUNT(*) FROM sys.index_columns AS ic
                   WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 0) = 1
              AND EXISTS (SELECT 1 FROM sys.index_columns AS ic
                          JOIN sys.columns AS c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
                          WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id
                            AND ic.is_included_column = 0 AND c.name = N'UserId'))
           THEN 'YES' ELSE 'NO - STOP (trigger joins inserted/deleted on UserId)' END),
  (7, 'UserName has a UNIQUE index/constraint',
      CASE WHEN EXISTS (
            SELECT 1
            FROM sys.indexes AS i
            JOIN sys.index_columns AS ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 0
            JOIN sys.columns AS c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
            WHERE i.object_id = @t AND i.is_unique = 1 AND c.name = N'UserName')
           THEN 'YES - duplicates will fail with error 2601/2627 regardless of the trigger setting'
           ELSE 'NO - duplicates are only blocked by the trigger (@BlockDuplicateUserName = 1)' END)
) AS x(Seq, Item, Result)
ORDER BY Seq;
GO

/* ---------------------------------------------------------------------
   4. Existing triggers on dbo.tblUsers (with full definitions)
      Look for: INSTEAD OF triggers, triggers that already set UserName,
      audit triggers that stamp ModifiedDate/ModifiedBy on every UPDATE
      (they WILL fire again on this trigger's internal UPDATE), and
      first/last firing order.
   --------------------------------------------------------------------- */
SELECT  Check_            = '4. Triggers',
        TriggerName       = t.name,
        t.is_disabled,
        t.is_instead_of_trigger,
        EventType         = te.type_desc,
        te.is_first,
        te.is_last,
        t.create_date,
        t.modify_date,
        SetsUserName      = CASE WHEN m.definition LIKE N'%UserName%' THEN 1 ELSE 0 END,
        Definition        = m.definition
FROM sys.triggers AS t
JOIN sys.trigger_events AS te ON te.object_id = t.object_id
LEFT JOIN sys.sql_modules AS m ON m.object_id = t.object_id
WHERE t.parent_id = OBJECT_ID(N'dbo.tblUsers')
ORDER BY t.name, te.type_desc;
GO

/* ---------------------------------------------------------------------
   5. Indexes on dbo.tblUsers
   --------------------------------------------------------------------- */
SELECT  Check_          = '5. Indexes',
        IndexName       = i.name,
        i.type_desc,
        i.is_primary_key,
        i.is_unique,
        i.is_unique_constraint,
        i.is_disabled,
        i.has_filter,
        i.filter_definition,
        KeyColumns      = STUFF((SELECT N', ' + c.name + CASE WHEN ic.is_descending_key = 1 THEN N' DESC' ELSE N'' END
                                 FROM sys.index_columns AS ic
                                 JOIN sys.columns AS c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
                                 WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 0
                                 ORDER BY ic.key_ordinal
                                 FOR XML PATH('')), 1, 2, N''),
        IncludedColumns = STUFF((SELECT N', ' + c.name
                                 FROM sys.index_columns AS ic
                                 JOIN sys.columns AS c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
                                 WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 1
                                 ORDER BY c.column_id
                                 FOR XML PATH('')), 1, 2, N'')
FROM sys.indexes AS i
WHERE i.object_id = OBJECT_ID(N'dbo.tblUsers')
  AND i.type > 0
ORDER BY i.index_id;
GO

/* ---------------------------------------------------------------------
   6. CHECK constraints and FOREIGN KEYS (both directions)
      A FK from another table to tblUsers.UserName would make username
      changes cascade or fail - check update_referential_action.
   --------------------------------------------------------------------- */
SELECT  Check_ = '6a. Check constraints', cc.name, cc.definition, cc.is_disabled, cc.is_not_trusted
FROM sys.check_constraints AS cc
WHERE cc.parent_object_id = OBJECT_ID(N'dbo.tblUsers');

SELECT  Check_            = '6b. Foreign keys',
        ForeignKey        = fk.name,
        ReferencingTable  = OBJECT_SCHEMA_NAME(fk.parent_object_id) + N'.' + OBJECT_NAME(fk.parent_object_id),
        ReferencingColumn = pc.name,
        ReferencedTable   = OBJECT_SCHEMA_NAME(fk.referenced_object_id) + N'.' + OBJECT_NAME(fk.referenced_object_id),
        ReferencedColumn  = rc.name,
        fk.update_referential_action_desc,
        fk.delete_referential_action_desc,
        fk.is_disabled
FROM sys.foreign_keys AS fk
JOIN sys.foreign_key_columns AS fkc ON fkc.constraint_object_id = fk.object_id
JOIN sys.columns AS pc ON pc.object_id = fkc.parent_object_id     AND pc.column_id = fkc.parent_column_id
JOIN sys.columns AS rc ON rc.object_id = fkc.referenced_object_id AND rc.column_id = fkc.referenced_column_id
WHERE fk.parent_object_id     = OBJECT_ID(N'dbo.tblUsers')
   OR fk.referenced_object_id = OBJECT_ID(N'dbo.tblUsers');
GO

/* ---------------------------------------------------------------------
   7. Recursive / nested trigger settings (read only - DO NOT change)
   --------------------------------------------------------------------- */
SELECT  Check_ = '7a. Database settings',
        d.name,
        d.is_recursive_triggers_on,
        d.is_ansi_nulls_on,
        d.is_quoted_identifier_on,
        d.is_ansi_warnings_on,
        d.is_read_committed_snapshot_on,
        d.snapshot_isolation_state_desc
FROM sys.databases AS d
WHERE d.name = DB_NAME();

SELECT  Check_ = '7b. Server settings', c.name, c.value, c.value_in_use, c.description
FROM sys.configurations AS c
WHERE c.name IN (N'nested triggers', N'disallow results from triggers', N'server trigger recursion');
GO

/* ---------------------------------------------------------------------
   8. Change capture features that will record the extra UPDATE
   --------------------------------------------------------------------- */
SELECT  Check_          = '8. Change capture',
        t.is_tracked_by_cdc,
        ChangeTracking  = CASE WHEN ct.object_id IS NULL THEN 0 ELSE 1 END,
        t.is_replicated
FROM sys.tables AS t
LEFT JOIN sys.change_tracking_tables AS ct ON ct.object_id = t.object_id
WHERE t.object_id = OBJECT_ID(N'dbo.tblUsers');

IF COL_LENGTH('sys.tables', 'temporal_type') IS NOT NULL   -- SQL Server 2016+
    EXEC (N'SELECT Check_ = ''8b. Temporal'', temporal_type_desc
            FROM sys.tables WHERE object_id = OBJECT_ID(N''dbo.tblUsers'');');
GO

/* ---------------------------------------------------------------------
   9. Database code that touches tblUsers (procs, functions, views,
      triggers). Pay attention to rows with MentionsUserName = 1:
      they may set/compare UserName and conflict with the trigger.
      NOTE: application code (C#, Java, ORM mappings) must be reviewed
      separately - see README.md.
   --------------------------------------------------------------------- */
SELECT  Check_              = '9. Modules referencing tblUsers',
        SchemaName          = OBJECT_SCHEMA_NAME(m.object_id),
        ObjectName          = OBJECT_NAME(m.object_id),
        o.type_desc,
        MentionsUserName    = CASE WHEN m.definition LIKE N'%UserName%'    THEN 1 ELSE 0 END,
        MentionsPhone       = CASE WHEN m.definition LIKE N'%Phone%'       THEN 1 ELSE 0 END,
        MentionsDateOfBirth = CASE WHEN m.definition LIKE N'%DateOfBirth%' THEN 1 ELSE 0 END,
        o.modify_date,
        Definition          = m.definition
FROM sys.sql_modules AS m
JOIN sys.objects AS o ON o.object_id = m.object_id
WHERE m.definition LIKE N'%tblUsers%'
ORDER BY MentionsUserName DESC, ObjectName;
GO

/* 9b. SQL Agent job steps that mention tblUsers (needs msdb read access) */
BEGIN TRY
    EXEC (N'SELECT Check_ = ''9b. Agent jobs'', j.name AS JobName, s.step_id, s.step_name, s.database_name, s.command
            FROM msdb.dbo.sysjobs AS j
            JOIN msdb.dbo.sysjobsteps AS s ON s.job_id = j.job_id
            WHERE s.command LIKE N''%tblUsers%'';');
END TRY
BEGIN CATCH
    PRINT N'9b skipped (no msdb access): ' + ERROR_MESSAGE();
END CATCH;
GO

/* ---------------------------------------------------------------------
   10. Other tables that store a copy of a username
       (a changed UserName will NOT propagate to these)
   --------------------------------------------------------------------- */
SELECT  Check_ = '10. Other UserName-like columns',
        TABLE_SCHEMA, TABLE_NAME, COLUMN_NAME, DATA_TYPE, CHARACTER_MAXIMUM_LENGTH
FROM INFORMATION_SCHEMA.COLUMNS
WHERE COLUMN_NAME LIKE N'%UserName%'
  AND NOT (TABLE_SCHEMA = N'dbo' AND TABLE_NAME = N'tblUsers')
ORDER BY TABLE_SCHEMA, TABLE_NAME;
GO

/* ---------------------------------------------------------------------
   11. DATA PREVIEW (read only): what the Patient Account trigger rule
       (UserRoleId = 2) WOULD produce for existing rows' UserName:
         UserName = <SanitizedPhoneDigits><2-char lowercase name initials>
       The trigger does NOT modify Password and does NOT backfill existing
       rows; a row only changes the next time Phone or FullName is updated.
   --------------------------------------------------------------------- */
IF OBJECT_ID(N'tempdb..#Preview') IS NOT NULL DROP TABLE #Preview;

;WITH E1(n) AS (SELECT 1 FROM (VALUES (1),(1),(1),(1),(1),(1),(1),(1),(1),(1)) AS v(n)),
Tally(n) AS (
    SELECT TOP (4000) ROW_NUMBER() OVER (ORDER BY (SELECT NULL))
    FROM E1 AS a CROSS JOIN E1 AS b CROSS JOIN E1 AS c CROSS JOIN E1 AS d
),
P AS (
    SELECT  u.UserId, u.UserRoleId, u.UserName, u.FullName, u.Phone, u.DateOfBirth,
            Digits = (SELECT SUBSTRING(u.Phone, t.n, 1)
                      FROM Tally AS t
                      WHERE t.n <= LEN(u.Phone)
                        AND UNICODE(SUBSTRING(u.Phone, t.n, 1)) BETWEEN 48 AND 57
                      ORDER BY t.n
                      FOR XML PATH('')),
            CleanedName = CONVERT(varchar(250), (
                            SELECT CASE
                                     WHEN UNICODE(SUBSTRING(u.FullName, t.n, 1)) BETWEEN 65 AND 90
                                       OR UNICODE(SUBSTRING(u.FullName, t.n, 1)) BETWEEN 97 AND 122
                                         THEN LOWER(SUBSTRING(u.FullName, t.n, 1))
                                     WHEN SUBSTRING(u.FullName, t.n, 1) IN (' ', ',', '^', '/', '@', CHAR(9), CHAR(10), CHAR(13))
                                         THEN '_'
                                     ELSE ''
                                   END AS [text()]
                            FROM Tally AS t
                            WHERE t.n <= LEN(u.FullName)
                            ORDER BY t.n
                            FOR XML PATH('')))
    FROM dbo.tblUsers AS u
    WHERE u.UserRoleId = 2
),
N AS (
    SELECT  P.*,
            NormalizedName = LTRIM(RTRIM(
                REPLACE(
                    REPLACE(
                        REPLACE(
                            REPLACE(ISNULL(P.CleanedName, ''), '_', ' '),
                        ' ', ' !'),
                    '! ', ''),
                '!', '')
            ))
    FROM P
)
SELECT  N.UserId, N.UserName, N.FullName, N.Phone, N.DateOfBirth, N.Digits,
        NameInitials = CASE
                         WHEN N.NormalizedName = '' THEN ''
                         WHEN CHARINDEX(' ', N.NormalizedName) > 0
                             THEN LEFT(N.NormalizedName, 1)
                                  + SUBSTRING(N.NormalizedName, CHARINDEX(' ', N.NormalizedName) + 1, 1)
                         ELSE LEFT(N.NormalizedName, 2)
                       END,
        Predicted = CASE
                      WHEN N.Digits IS NULL OR N.Digits = N'' OR N.NormalizedName = '' THEN NULL
                      WHEN CHARINDEX(' ', N.NormalizedName) > 0
                          THEN N.Digits
                               + LEFT(N.NormalizedName, 1)
                               + SUBSTRING(N.NormalizedName, CHARINDEX(' ', N.NormalizedName) + 1, 1)
                      ELSE N.Digits + LEFT(N.NormalizedName, 2)
                    END,
        PredictedPlainPassword = CASE
                                   WHEN N.DateOfBirth IS NULL THEN NULL
                                   ELSE 'Lsi@'
                                        + RIGHT('0' + CONVERT(varchar(2), DAY(N.DateOfBirth)), 2)
                                        + RIGHT('0' + CONVERT(varchar(2), DAY(N.DateOfBirth)), 2)
                                 END
INTO #Preview
FROM N;

DECLARE @UserNameMaxChars int =
    (SELECT CASE WHEN c.max_length = -1 THEN 2147483647
                 WHEN TYPE_NAME(c.system_type_id) IN ('nvarchar', 'nchar') THEN c.max_length / 2
                 ELSE c.max_length END
     FROM sys.columns AS c
     WHERE c.object_id = OBJECT_ID(N'dbo.tblUsers') AND c.name = N'UserName');

/* 11a. Profile */
SELECT  Check_                     = '11a. Data profile',
        TotalRows                  = COUNT(*),
        PhoneNull                  = SUM(CASE WHEN Phone IS NULL THEN 1 ELSE 0 END),
        PhoneEmptyOrSpaces         = SUM(CASE WHEN Phone IS NOT NULL AND LTRIM(RTRIM(Phone)) = N'' THEN 1 ELSE 0 END),
        PhoneWithoutDigits         = SUM(CASE WHEN Phone IS NOT NULL AND LTRIM(RTRIM(Phone)) <> N'' AND (Digits IS NULL OR Digits = N'') THEN 1 ELSE 0 END),
        NameWithoutLetters         = SUM(CASE WHEN NameInitials = '' THEN 1 ELSE 0 END),
        DobNull                    = SUM(CASE WHEN DateOfBirth IS NULL THEN 1 ELSE 0 END),
        WouldGenerate              = SUM(CASE WHEN Predicted IS NOT NULL THEN 1 ELSE 0 END),
        AlreadyMatchesRule         = SUM(CASE WHEN Predicted IS NOT NULL AND Predicted COLLATE Latin1_General_BIN2 = ISNULL(UserName, '') COLLATE Latin1_General_BIN2 THEN 1 ELSE 0 END),
        WouldChangeOnNextEdit      = SUM(CASE WHEN Predicted IS NOT NULL AND Predicted COLLATE Latin1_General_BIN2 <> ISNULL(UserName, '') COLLATE Latin1_General_BIN2 THEN 1 ELSE 0 END),
        MaxPredictedLength         = MAX(LEN(Predicted)),
        UserNameColumnMaxChars     = @UserNameMaxChars,
        RowsTooLongForColumn       = SUM(CASE WHEN LEN(Predicted) > @UserNameMaxChars THEN 1 ELSE 0 END)
FROM #Preview;

/* 11b. Duplicate usernames that ALREADY exist today */
SELECT  Check_ = '11b. Existing duplicate UserName', UserName, Cnt = COUNT(*)
FROM dbo.tblUsers
GROUP BY UserName
HAVING COUNT(*) > 1
ORDER BY Cnt DESC;

/* 11c. Patients who would share the SAME generated username
        (same phone digits + same 2-char name initials) */
SELECT  Check_ = '11c. Predicted collisions', Predicted, Cnt = COUNT(*),
        UserIds = STUFF((SELECT N', ' + CAST(p2.UserId AS nvarchar(50))
                         FROM #Preview AS p2 WHERE p2.Predicted = p.Predicted
                         ORDER BY p2.UserId FOR XML PATH('')), 1, 2, N'')
FROM #Preview AS p
WHERE Predicted IS NOT NULL
GROUP BY Predicted
HAVING COUNT(*) > 1
ORDER BY Cnt DESC;

/* 11d. Generated username that equals ANOTHER user's current username */
SELECT  Check_ = '11d. Predicted = other user''s current UserName',
        p.UserId, p.Predicted, ConflictsWithUserId = u.UserId, u.UserName
FROM #Preview AS p
JOIN dbo.tblUsers AS u ON u.UserName = p.Predicted AND u.UserId <> p.UserId;

/* 11e. Sample of rows whose username would change on their next Phone/FullName edit */
SELECT TOP (50) Check_ = '11e. Sample would-change', UserId, UserName, FullName, Phone, DateOfBirth, Predicted, PredictedPlainPassword
FROM #Preview
WHERE Predicted IS NOT NULL AND Predicted COLLATE Latin1_General_BIN2 <> UserName COLLATE Latin1_General_BIN2
ORDER BY UserId;

DROP TABLE #Preview;
GO
