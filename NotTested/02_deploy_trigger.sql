/* =====================================================================
   02_deploy_trigger.sql  -  PRODUCTION DEPLOYMENT
   Creates/updates AFTER INSERT, UPDATE trigger
       SMG.dbo.trg_tblUsers_GenerateUserName
   ---------------------------------------------------------------------
   * Re-runnable (idempotent): creates a stub if missing, then ALTERs it.
   * Makes NO table, column, index, constraint or database/server
     setting changes.
   * Pre-flight checks stop the script (SET NOEXEC ON) if the table does
     not match the assumptions.
   * ALTER TRIGGER takes a short schema-modification lock on tblUsers:
     run in a low-traffic window.
   * Requires SQL Server 2012 or later.
   ===================================================================== */
USE [SMG];
GO
SET NOCOUNT ON;
SET NOEXEC OFF;
GO

/* ---------------------------------------------------------------------
   PRE-FLIGHT CHECKS
   --------------------------------------------------------------------- */
DECLARE @err   nvarchar(2048) = N'';
DECLARE @t     int = OBJECT_ID(N'dbo.tblUsers', N'U');
DECLARE @major int = CAST(PARSENAME(CONVERT(varchar(32), SERVERPROPERTY('ProductVersion')), 4) AS int);

IF @major < 11
    SET @err += N'SQL Server 2012 or later is required. ';

IF @t IS NULL
    SET @err += N'dbo.tblUsers not found in database SMG. ';
ELSE
BEGIN
    IF COL_LENGTH(N'dbo.tblUsers', N'UserId')      IS NULL SET @err += N'Column UserId missing. ';
    IF COL_LENGTH(N'dbo.tblUsers', N'UserName')    IS NULL SET @err += N'Column UserName missing. ';
    IF COL_LENGTH(N'dbo.tblUsers', N'FullName')    IS NULL SET @err += N'Column FullName missing. ';
    IF COL_LENGTH(N'dbo.tblUsers', N'Phone')       IS NULL SET @err += N'Column Phone missing. ';
    IF COL_LENGTH(N'dbo.tblUsers', N'UserRoleId')  IS NULL SET @err += N'Column UserRoleId missing. ';

    /* UserId must be a single-column PK/UNIQUE key (trigger joins on it) */
    IF NOT EXISTS (
        SELECT 1
        FROM sys.indexes AS i
        WHERE i.object_id = @t AND i.is_unique = 1 AND i.has_filter = 0 AND i.is_disabled = 0
          AND (SELECT COUNT(*) FROM sys.index_columns AS ic
               WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 0) = 1
          AND EXISTS (SELECT 1
                      FROM sys.index_columns AS ic
                      JOIN sys.columns AS c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
                      WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id
                        AND ic.is_included_column = 0 AND c.name = N'UserId'))
        SET @err += N'UserId is not a single-column PRIMARY KEY/UNIQUE key. ';

    /* Warnings only (do not block): review them against 01_investigation.sql */
    IF EXISTS (SELECT 1 FROM sys.triggers WHERE parent_id = @t AND is_instead_of_trigger = 1)
        PRINT N'WARNING: dbo.tblUsers has an INSTEAD OF trigger. Confirm it still performs the INSERT/UPDATE.';
    IF EXISTS (SELECT 1 FROM sys.triggers AS tr JOIN sys.sql_modules AS m ON m.object_id = tr.object_id
               WHERE tr.parent_id = @t AND tr.name <> N'trg_tblUsers_GenerateUserName'
                 AND m.definition LIKE N'%UserName%')
        PRINT N'WARNING: another trigger on dbo.tblUsers references UserName. Review for conflicts.';
    IF COLUMNPROPERTY(@t, N'DateOfBirth', 'AllowsNull') = 0
        PRINT N'INFO: DateOfBirth is NOT NULL. Column is NOT altered.';
END;

IF @err <> N''
BEGIN
    RAISERROR(N'PRE-FLIGHT FAILED - nothing was deployed: %s', 16, 1, @err);
    SET NOEXEC ON;   -- skip every remaining batch
END
ELSE
    PRINT N'Pre-flight checks passed.';
GO

/* ---------------------------------------------------------------------
   STUB (only when the trigger does not exist yet)
   --------------------------------------------------------------------- */
IF OBJECT_ID(N'dbo.trg_tblUsers_GenerateUserName', N'TR') IS NULL
    EXEC (N'CREATE TRIGGER dbo.trg_tblUsers_GenerateUserName ON dbo.tblUsers
            AFTER INSERT, UPDATE AS BEGIN SET NOCOUNT ON; END');
GO

SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO

/* ---------------------------------------------------------------------
   TRIGGER
   --------------------------------------------------------------------- */
ALTER TRIGGER dbo.trg_tblUsers_GenerateUserName
ON dbo.tblUsers
AFTER INSERT, UPDATE
AS
/* ---------------------------------------------------------------------
   Generates Patient Account (UserRoleId = 2) UserName only:
     UserName = digits(Phone) + lowercase 2-char initials(FullName)
                (first 2 chars if FullName has 1 word)
   Note: Password is NOT modified by this trigger.
   --------------------------------------------------------------------- */
BEGIN
    SET NOCOUNT ON;

    /* 0. Nothing affected */
    IF NOT EXISTS (SELECT 1 FROM inserted)
        RETURN;

    /* 1. Recursion guard: this trigger is already on the call stack */
    IF TRIGGER_NESTLEVEL(@@PROCID) > 1
        RETURN;

    /* 2. UPDATE that does not touch Phone, FullName, or UserRoleId */
    IF EXISTS (SELECT 1 FROM deleted)
       AND NOT (UPDATE(Phone) OR UPDATE(FullName) OR UPDATE(UserRoleId))
        RETURN;

    /* 3. Configuration */
    DECLARE @BlockDuplicateUserName bit = 0;   -- 0 = match production schema (no unique index on UserName); 1 = block duplicates
    DECLARE @MaxLen int;

    SELECT @MaxLen = CASE WHEN c.max_length = -1 THEN 2147483647
                          WHEN TYPE_NAME(c.system_type_id) IN (N'nvarchar', N'nchar') THEN c.max_length / 2
                          ELSE c.max_length END
    FROM sys.columns AS c
    WHERE c.object_id = OBJECT_ID(N'dbo.tblUsers')
      AND c.name = N'UserName';

    /* 4. Compute new UserName for Patient Account rows (UserRoleId = 2) */
    ;WITH E1(n) AS (SELECT 1 FROM (VALUES (1),(1),(1),(1),(1),(1),(1),(1),(1),(1)) AS v(n)),
    Tally(n) AS (
        SELECT TOP (4000) ROW_NUMBER() OVER (ORDER BY (SELECT NULL))
        FROM E1 AS a CROSS JOIN E1 AS b CROSS JOIN E1 AS c CROSS JOIN E1 AS d
    ),
    Candidates AS (
        SELECT
            i.UserId,
            i.FullName,
            i.Phone
        FROM inserted AS i
        LEFT JOIN deleted AS d
               ON d.UserId = i.UserId
        WHERE i.UserRoleId = 2
          AND (
                d.UserId IS NULL
                OR EXISTS (SELECT i.Phone, i.FullName, i.UserRoleId
                           EXCEPT
                           SELECT d.Phone, d.FullName, d.UserRoleId)
              )
    ),
    Sanitized AS (
        SELECT  c.UserId,
                Digits = (SELECT SUBSTRING(c.Phone, t.n, 1)
                          FROM Tally AS t
                          WHERE t.n <= LEN(c.Phone)
                            AND UNICODE(SUBSTRING(c.Phone, t.n, 1)) BETWEEN 48 AND 57
                          ORDER BY t.n
                          FOR XML PATH('')),
                CleanedName = CONVERT(varchar(250), (
                                SELECT CASE
                                         WHEN UNICODE(SUBSTRING(c.FullName, t.n, 1)) BETWEEN 65 AND 90
                                           OR UNICODE(SUBSTRING(c.FullName, t.n, 1)) BETWEEN 97 AND 122
                                             THEN LOWER(SUBSTRING(c.FullName, t.n, 1))
                                         WHEN SUBSTRING(c.FullName, t.n, 1) IN (' ', ',', '^', '/', '@', CHAR(9), CHAR(10), CHAR(13))
                                             THEN '_'
                                         ELSE ''
                                       END AS [text()]
                                FROM Tally AS t
                                WHERE t.n <= LEN(c.FullName)
                                ORDER BY t.n
                                FOR XML PATH('')))
        FROM Candidates AS c
    ),
    Normalized AS (
        SELECT  s.*,
                NormalizedName = LTRIM(RTRIM(
                    REPLACE(
                        REPLACE(
                            REPLACE(
                                REPLACE(ISNULL(s.CleanedName, ''), '_', ' '),
                            ' ', ' !'),
                        '! ', ''),
                    '!', '')
                ))
        FROM Sanitized AS s
    )
    SELECT  n.UserId,
            NewUserName = CASE
                WHEN CHARINDEX(' ', n.NormalizedName) > 0
                    THEN CAST(n.Digits
                              + LEFT(n.NormalizedName, 1)
                              + SUBSTRING(n.NormalizedName, CHARINDEX(' ', n.NormalizedName) + 1, 1) AS nvarchar(4000))
                ELSE CAST(n.Digits + LEFT(n.NormalizedName, 2) AS nvarchar(4000))
            END
    INTO #trgUserNameGen
    FROM Normalized AS n
    WHERE n.Digits IS NOT NULL
      AND n.Digits <> N''
      AND n.NormalizedName <> '';

    IF NOT EXISTS (SELECT 1 FROM #trgUserNameGen)
        RETURN;

    /* 5. Length guard (explicit message instead of a truncation error) */
    IF @MaxLen IS NOT NULL
       AND EXISTS (SELECT 1 FROM #trgUserNameGen WHERE LEN(NewUserName) > @MaxLen)
    BEGIN
        ;THROW 51001, N'trg_tblUsers_GenerateUserName: generated UserName is longer than the UserName column. Statement rolled back.', 1;
    END;

    /* 6. Duplicate guard */
    IF @BlockDuplicateUserName = 1
    BEGIN
        IF EXISTS (SELECT 1
                   FROM #trgUserNameGen
                   GROUP BY NewUserName
                   HAVING COUNT(*) > 1)
           OR EXISTS (SELECT 1
                      FROM #trgUserNameGen AS g
                      JOIN dbo.tblUsers AS u
                        ON u.UserName = g.NewUserName COLLATE DATABASE_DEFAULT
                       AND u.UserId  <> g.UserId
                      WHERE NOT EXISTS (SELECT 1 FROM #trgUserNameGen AS g2
                                        WHERE g2.UserId = u.UserId))
        BEGIN
            ;THROW 51002, N'trg_tblUsers_GenerateUserName: generated UserName (Phone digits + name initials) already belongs to another user. Statement rolled back.', 1;
        END;
    END;

    /* 7. Apply - only when different (binary case-sensitive check) */
    UPDATE u
       SET u.UserName = g.NewUserName
    FROM dbo.tblUsers AS u
    JOIN #trgUserNameGen AS g
      ON g.UserId = u.UserId
    WHERE ISNULL(u.UserName, N'') COLLATE Latin1_General_BIN2 <> g.NewUserName COLLATE Latin1_General_BIN2;
END;
GO

/* ---------------------------------------------------------------------
   POST-DEPLOYMENT VERIFICATION
   --------------------------------------------------------------------- */
SELECT  TriggerName = t.name,
        t.is_disabled,
        t.is_instead_of_trigger,
        Events      = STUFF((SELECT N', ' + te.type_desc FROM sys.trigger_events AS te
                             WHERE te.object_id = t.object_id FOR XML PATH('')), 1, 2, N''),
        m.uses_ansi_nulls,
        m.uses_quoted_identifier,
        t.modify_date
FROM sys.triggers AS t
JOIN sys.sql_modules AS m ON m.object_id = t.object_id
WHERE t.parent_id = OBJECT_ID(N'dbo.tblUsers')
  AND t.name = N'trg_tblUsers_GenerateUserName';
GO

/* Optional: if another AFTER trigger must see the generated UserName,
   make this trigger fire first (review existing first/last order first):
   EXEC sp_settriggerorder @triggername = N'dbo.trg_tblUsers_GenerateUserName',
                           @order = N'First', @stmttype = N'INSERT';
   EXEC sp_settriggerorder @triggername = N'dbo.trg_tblUsers_GenerateUserName',
                           @order = N'First', @stmttype = N'UPDATE';
*/

SET NOEXEC OFF;
GO
IF OBJECT_ID(N'dbo.trg_tblUsers_GenerateUserName', N'TR') IS NOT NULL
    PRINT N'Trigger is present. Check the messages above for PRE-FLIGHT FAILED before continuing; then run 03_tests.sql (it rolls back all test data).';
ELSE
    PRINT N'Trigger was NOT deployed. See messages above.';
GO
