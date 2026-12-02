# SMG `tblUsers` Username Generation — Production Deployment Runbook

**Audience:** DevOps / DBA / release engineer  
**Target database:** `SMG`  
**Target table:** `dbo.tblUsers`  
**Related stored procedure:** `dbo.SP_Import_Data_From_ORM`  
**Purpose:** Deploy automatic username generation based on `Phone` and `DateOfBirth`, and update the ORM import procedure to locate users by `NRIC` + date of birth without changing its other business logic.

---

## 1. Change summary

Two database objects are in scope:

1. **New DML trigger** `dbo.trg_tblUsers_AutoGenerateUserName`
   - Runs after `INSERT` or `UPDATE` on `dbo.tblUsers`.
   - Generates `UserName` using the numeric digits from `Phone`, followed by the four-digit year from `DateOfBirth`.
   - If `DateOfBirth` is `NULL`, the generated username is the sanitized phone number only. The current production column is `NOT NULL`, so this branch is only future-ready unless the schema is separately changed and approved.
   - If the phone is `NULL`, empty, whitespace-only, or contains no ASCII digits, leaves the existing `UserName` unchanged.
   - Supports multi-row inserts and updates.
   - Avoids repeated username updates by returning when the trigger was invoked by an update that did not target `Phone` or `DateOfBirth`, and by updating only when the generated value differs.

2. **Altered stored procedure** `dbo.SP_Import_Data_From_ORM`
   - Changes only the three user lookup/update filters from `UserName = @UserName` to `NRIC = @NRIC` plus a date-only `DateOfBirth` range.
   - Keeps the existing username fallback calculation, password generation/encryption, insert columns/values, patient-name formatting, audit values, and update values unchanged.

### Username format

```text
SanitizedPhone + YYYY
```

`SanitizedPhone` means retain only characters `0` through `9`, in their original order. Leading zeroes are preserved. `PhoneCountryCode` and `PhoneCountryFlag` are not read or appended separately; only the stored `Phone` value is used.

| Stored `Phone` | `DateOfBirth` | Generated `UserName` |
|---|---|---|
| `0123456789` | `1990-05-20` | `01234567891990` |
| `+60 12-345 6789` | `1990-05-20` | `601234567891990` |
| `(012) 345-6789` | `1985-12-10` | `01234567891985` |
| `012.345.6789` | `2000-01-01` | `01234567892000` |
| `0123456789` | `NULL` | `0123456789` |
| `NULL` or no digits | Any date | Keep the existing username |

> **Important:** This change does not mass-update existing users. An existing username is regenerated only when a row is inserted or its `Phone` or `DateOfBirth` column is targeted by an update. The ORM procedure updates `Phone`, so a matching user's username will be regenerated on that procedure's update path when the phone contains digits.

---

## 2. Environment and findings collected so far

The following information was supplied from the database inspected during preparation. **Re-run the checks in Section 4 against the production server before deployment.** Do not assume staging/preparation findings automatically describe production.

| Item | Finding from preparation | Deployment implication |
|---|---|---|
| SQL Server Database Engine | Microsoft SQL Server 2017 RTM, `14.0.1000.169`, Enterprise Edition 64-bit | `CREATE OR ALTER TRIGGER` is supported. The trigger script below also avoids `STRING_AGG` and ordered-aggregation compatibility requirements. |
| SSMS | 15.0.18131.0 (SSMS 18 generation) | This is the client version, not the Database Engine version. |
| Existing triggers on `dbo.tblUsers` | Query returned no rows | No existing table trigger was found during preparation. Recheck production. |
| Unique indexes on `dbo.tblUsers` | Only `PK_tblUsers` on `UserId` | No unique index on `UserName` was reported. Usernames can therefore duplicate at the database level. Recheck production. |
| `UserName` | `varchar(100) NOT NULL` | Every insert must supply a non-empty username before an `AFTER INSERT` trigger runs. |
| `Phone` | `varchar(20) NULL` | Trigger reads up to 20 positions. |
| `DateOfBirth` | `datetime NOT NULL` | A `NULL` birthday cannot currently be stored. Do not alter this column as part of this deployment. |
| Existing stored procedure | `dbo.SP_Import_Data_From_ORM` exists and was provided for review | Keep all logic except the three filters described in Section 7. |

### Important technical notes

- An `AFTER INSERT` trigger executes only after the insert and its constraints have succeeded. Because `UserName` is `NOT NULL`, the inserting application/procedure must continue supplying a non-empty value. The existing procedure supplies its legacy NRIC/date-based username as a fallback; the trigger replaces it when a usable phone number exists.
- The trigger does not change password handling or any audit fields.
- No unique constraint on `UserName` means duplicate generated usernames are possible. Check application authentication assumptions and the duplicate reports in Section 4 before deployment.
- The trigger's `UPDATE(Phone)` / `UPDATE(DateOfBirth)` checks identify whether those columns were included in the update statement; they do not prove that the value changed. The final `WHERE` clause prevents rewriting `UserName` when its generated value is already correct.

---

## 3. Deployment prerequisites and responsibilities

Before starting:

- [ ] Confirm the correct production SQL Server instance and `SMG` database.
- [ ] Obtain the approved change record and production deployment window.
- [ ] Notify the application / ORM integration owner. Pause ORM imports and any other process that inserts users or changes `Phone` / `DateOfBirth` while the stored procedure and trigger are being deployed and verified.
- [ ] Confirm a recent, restorable native database backup exists, or take one using the approved DBA backup location (Section 5.1).
- [ ] Create and verify the `tblUsers` snapshot table (Section 5.2), if approved for the production database.
- [ ] Save the current definition of `dbo.SP_Import_Data_From_ORM` to the change record or source-controlled deployment folder before altering it (Section 4.4).
- [ ] Confirm the expected `UserRoleId = 2` exists, because the existing stored procedure uses that value.
- [ ] Run the duplicate checks in Section 4.5 and review any results with the application/data owner.
- [ ] Test both scripts in staging before production.

**Recommended deployment order:** pause ORM imports → take backups → save the existing procedure definition → alter the stored procedure → create the trigger → verify and smoke-test → resume ORM imports.

The short pause is important. The old procedure searches by the old username format. If the trigger is enabled while the old procedure is still active, an insert can have its username changed by the trigger before the procedure performs its old post-insert username lookup. Deploy the updated procedure and trigger in the same controlled window before resuming imports.

---

## 4. Production pre-deployment checks

Run these checks after connecting to the production instance and selecting the `SMG` database.

### 4.1 Confirm Database Engine and database settings

```sql
SELECT
    @@VERSION AS FullVersion,
    SERVERPROPERTY('ProductVersion') AS ProductVersion,
    SERVERPROPERTY('ProductLevel') AS ProductLevel,
    SERVERPROPERTY('Edition') AS Edition,
    DB_NAME() AS CurrentDatabase;

SELECT
    name AS DatabaseName,
    compatibility_level,
    is_recursive_triggers_on
FROM sys.databases
WHERE name = N'SMG';

SELECT
    name,
    value AS ConfiguredValue,
    value_in_use AS ActiveValue
FROM sys.configurations
WHERE name = N'nested triggers';
```

Expected preparation environment: SQL Server `14.0.1000.169` (SQL Server 2017 RTM). If production is a different engine version, stop and validate the scripts against that version before proceeding.

### 4.2 Recheck triggers attached to `dbo.tblUsers`

```sql
SELECT
    t.name AS TriggerName,
    t.is_disabled AS IsDisabled,
    OBJECT_DEFINITION(t.object_id) AS TriggerSQL
FROM sys.triggers AS t
WHERE t.parent_id = OBJECT_ID(N'dbo.tblUsers');
```

Preparation query returned no rows. If production returns any rows, review the trigger definitions and execution interactions before deployment. Do not overwrite or drop existing triggers.

### 4.3 Recheck indexes and relevant column definitions

```sql
-- Unique index key columns
SELECT
    i.name AS IndexName,
    i.is_unique AS IsUnique,
    i.is_primary_key AS IsPrimaryKey,
    i.is_unique_constraint AS IsUniqueConstraint,
    c.name AS ColumnName,
    ic.key_ordinal AS KeyOrdinal
FROM sys.indexes AS i
INNER JOIN sys.index_columns AS ic
    ON i.object_id = ic.object_id
   AND i.index_id = ic.index_id
INNER JOIN sys.columns AS c
    ON ic.object_id = c.object_id
   AND ic.column_id = c.column_id
WHERE i.object_id = OBJECT_ID(N'dbo.tblUsers')
  AND i.is_unique = 1
  AND ic.key_ordinal > 0;

-- Column types and nullability
SELECT
    name AS ColumnName,
    TYPE_NAME(user_type_id) AS DataType,
    max_length AS MaxLengthBytes,
    is_nullable AS IsNullable
FROM sys.columns
WHERE object_id = OBJECT_ID(N'dbo.tblUsers')
  AND name IN (N'UserId', N'UserName', N'Phone', N'DateOfBirth', N'NRIC');
```

Preparation findings were: only unique index `PK_tblUsers(UserId)`; `UserName varchar(100) NOT NULL`; `Phone varchar(20) NULL`; `DateOfBirth datetime NOT NULL`. Reconfirm these on production.

### 4.4 Save the current stored procedure definition

Run this **before** altering the procedure and save the returned text in the deployment/change record:

```sql
SELECT OBJECT_DEFINITION(OBJECT_ID(N'dbo.SP_Import_Data_From_ORM')) AS CurrentProcedureDefinition;
```

Also script the procedure from SSMS if that is your team's standard. This saved definition is the preferred rollback source.

### 4.5 Check duplicate patient identifiers and the role used by the existing procedure

The procedure will continue using `SELECT TOP 1`; it will not add new duplicate-handling logic. Check whether more than one user has the same NRIC and calendar date of birth:

```sql
SELECT
    NRIC,
    CONVERT(date, DateOfBirth) AS DateOfBirth,
    COUNT(*) AS TotalUsers
FROM dbo.tblUsers
WHERE NRIC IS NOT NULL
GROUP BY NRIC, CONVERT(date, DateOfBirth)
HAVING COUNT(*) > 1
ORDER BY TotalUsers DESC;

-- Existing procedure inserts with UserRoleId = 2.
SELECT ListItemId
FROM dbo.tblListItems
WHERE ListItemId = 2;
```

If duplicate NRIC/date-of-birth rows are returned, escalate to the data/application owner before release. Because the procedure keeps `TOP 1` and no ordering, it can select an arbitrary matching row when duplicates exist. The procedure is intentionally not changed to add new duplicate-resolution behavior.

### 4.6 Optional report: duplicate usernames that the trigger could generate

Because `UserName` is not unique in the preparation findings, different users may generate the same username if they share the same phone digits and birth year. Run this report and review the output with the authentication/application owner. It is read-only.

```sql
;WITH CandidateUserNames AS
(
    SELECT
        u.UserId,
        CASE
            WHEN u.DateOfBirth IS NULL THEN p.PhoneDigits
            ELSE p.PhoneDigits + CONVERT(varchar(4), YEAR(u.DateOfBirth))
        END AS GeneratedUserName
    FROM dbo.tblUsers AS u
    CROSS APPLY
    (
        SELECT
            (
                SELECT SUBSTRING(u.Phone, n.Position, 1) AS [text()]
                FROM
                (
                    VALUES
                        (1), (2), (3), (4), (5),
                        (6), (7), (8), (9), (10),
                        (11), (12), (13), (14), (15),
                        (16), (17), (18), (19), (20)
                ) AS n(Position)
                WHERE ASCII(SUBSTRING(u.Phone, n.Position, 1)) BETWEEN 48 AND 57
                ORDER BY n.Position
                FOR XML PATH(''), TYPE
            ).value('.', 'varchar(20)') AS PhoneDigits
    ) AS p
    WHERE NULLIF(p.PhoneDigits, '') IS NOT NULL
)
SELECT
    GeneratedUserName,
    COUNT(*) AS TotalUsers
FROM CandidateUserNames
GROUP BY GeneratedUserName
HAVING COUNT(*) > 1
ORDER BY TotalUsers DESC;
```

This report only evaluates rows with a phone number containing at least one digit. It does not change any usernames.

---

## 5. Backup steps

### 5.1 Take or confirm a native SQL Server database backup

Use the organization's approved backup solution and backup directory. If a manual copy-only backup is approved, replace the path with a directory that exists **on the SQL Server host** and is writable by the SQL Server Database Engine service account:

```sql
BACKUP DATABASE [SMG]
TO DISK = N'<APPROVED_SQL_SERVER_BACKUP_PATH>\SMG_PreUserNameChange_YYYYMMDD_HHMMSS.bak'
WITH
    COPY_ONLY,
    COMPRESSION,
    CHECKSUM,
    STATS = 10;
```

Afterward, run `RESTORE VERIFYONLY` against the exact backup file:

```sql
RESTORE VERIFYONLY
FROM DISK = N'<APPROVED_SQL_SERVER_BACKUP_PATH>\SMG_PreUserNameChange_YYYYMMDD_HHMMSS.bak'
WITH CHECKSUM;
```

`RESTORE VERIFYONLY` is a verification step; it is not a substitute for the organization's periodic restore test. Record the backup path, completion status, and verification result in the change record.

### 5.2 Create a `tblUsers` data snapshot table

This is an additional logical snapshot, not a replacement for the native database backup. The table is created in the same database, so it is not protection against loss of the database or storage.

The example name uses the preparation date. If it already exists, choose a new unique suffix before running the script. Run the entire block as one batch. The exclusive table lock can block writes to `tblUsers` while the copy runs; schedule it during an approved low-activity window.

```sql
IF OBJECT_ID(N'dbo.tblUsers_Backup_20261201', N'U') IS NOT NULL
BEGIN
    RAISERROR('Backup table dbo.tblUsers_Backup_20261201 already exists. Choose a new backup table name.', 16, 1)
END
ELSE
BEGIN
    BEGIN TRY
        BEGIN TRANSACTION

        SELECT *
        INTO dbo.tblUsers_Backup_20261201
        FROM dbo.tblUsers WITH (TABLOCKX, HOLDLOCK)

        COMMIT TRANSACTION

        SELECT
            (SELECT COUNT_BIG(*) FROM dbo.tblUsers) AS OriginalRows,
            (SELECT COUNT_BIG(*) FROM dbo.tblUsers_Backup_20261201) AS BackupRows
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        THROW
    END CATCH
END
```

Confirm `OriginalRows` equals `BackupRows`. Also check the resulting table exists:

```sql
SELECT OBJECT_ID(N'dbo.tblUsers_Backup_20261201', N'U') AS BackupTableObjectId;

SELECT TOP (10) *
FROM dbo.tblUsers_Backup_20261201;
```

`SELECT INTO` copies the table's data and column definitions and normally carries the identity property for this simple direct-table copy. It does **not** copy the source table's indexes, constraints, triggers, or permissions. Do not treat this snapshot as a structurally complete replacement for `dbo.tblUsers`.

---

## 6. Deploy the username-generation trigger

### 6.1 Select the `SMG` database

In the SQL client, select `SMG` as the active database. If using a client that does not handle `GO` batch separators, execute the following trigger definition as one complete statement/batch. Do not prepend another SQL statement to the same batch; `CREATE OR ALTER TRIGGER` should be the first statement in its batch.

### 6.2 Create or update the trigger

```sql
CREATE OR ALTER TRIGGER dbo.trg_tblUsers_AutoGenerateUserName
ON dbo.tblUsers
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON

    -- For an UPDATE, skip if neither source column was targeted.
    -- The trigger's own UserName-only UPDATE therefore returns here.
    IF EXISTS (SELECT 1 FROM deleted)
       AND NOT (UPDATE(Phone) OR UPDATE(DateOfBirth))
    BEGIN
        RETURN
    END

    -- Set-based operation: supports one or many inserted/updated rows.
    UPDATE u
    SET u.UserName = g.GeneratedUserName
    FROM dbo.tblUsers AS u
    INNER JOIN inserted AS i
        ON u.UserId = i.UserId
    CROSS APPLY
    (
        SELECT
            (
                SELECT
                    SUBSTRING(i.Phone, n.Position, 1) AS [text()]
                FROM
                (
                    VALUES
                        (1), (2), (3), (4), (5),
                        (6), (7), (8), (9), (10),
                        (11), (12), (13), (14), (15),
                        (16), (17), (18), (19), (20)
                ) AS n(Position)
                WHERE ASCII(
                    SUBSTRING(i.Phone, n.Position, 1)
                ) BETWEEN 48 AND 57
                ORDER BY n.Position
                FOR XML PATH(''), TYPE
            ).value('.', 'VARCHAR(20)') AS PhoneDigits
    ) AS p
    CROSS APPLY
    (
        SELECT
            CASE
                WHEN i.DateOfBirth IS NULL
                    THEN p.PhoneDigits
                ELSE p.PhoneDigits
                     + CONVERT(VARCHAR(4), YEAR(i.DateOfBirth))
            END AS GeneratedUserName
    ) AS g
    WHERE
        NULLIF(p.PhoneDigits, '') IS NOT NULL
        AND u.UserName <> g.GeneratedUserName
END
```

### 6.3 Verify trigger creation and enabled status

```sql
SELECT
    name AS TriggerName,
    is_disabled AS IsDisabled,
    OBJECT_DEFINITION(object_id) AS TriggerDefinition
FROM sys.triggers
WHERE parent_id = OBJECT_ID(N'dbo.tblUsers')
  AND name = N'trg_tblUsers_AutoGenerateUserName';
```

Expected: one row, `TriggerName = trg_tblUsers_AutoGenerateUserName`, `IsDisabled = 0`.

### 6.4 How recursion is avoided

The trigger performs a second update that changes only `UserName`. If that causes the trigger to execute again, `deleted` contains rows but neither `Phone` nor `DateOfBirth` was targeted by that internal update. The trigger immediately returns. The final `WHERE` clause also updates only rows where the calculated username differs from the current value.

No database-wide or server-wide recursive-trigger settings are changed by this deployment.

---

## 7. Update `dbo.SP_Import_Data_From_ORM`

### 7.1 Exact scope of the procedure change

The original procedure built a legacy/fallback username as:

```sql
SELECT @UserName = RIGHT(@NRIC,4)
    + REPLACE(CONVERT(CHAR(10), @DateOfBirth, 103), '/', '')
```

That calculation is intentionally retained. The trigger overwrites this value after an insert when the phone contains digits. If phone is missing or invalid, the fallback username remains.

Only these three filters change:

**Before:**

```sql
WHERE UserName = @UserName
```

**After:**

```sql
WHERE NRIC = @NRIC
  AND DateOfBirth >= CONVERT(DATE, @DateOfBirth)
  AND DateOfBirth < DATEADD(DAY, 1, CONVERT(DATE, @DateOfBirth))
```

The date range matches any time on the supplied calendar date. It also avoids applying `CAST` to the table's `DateOfBirth` column, allowing SQL Server to make use of an appropriate index range if one exists.

### 7.2 Alter the procedure

Save the old procedure definition first (Section 4.4). Select `SMG` as the active database. The original script sets `ANSI_NULLS` and `QUOTED_IDENTIFIER` to `ON`; preserve those settings when altering the procedure. Execute these two settings in the same connection/session before the procedure definition, then execute the `ALTER PROCEDURE` definition as its own batch. Do not put another statement before `ALTER PROCEDURE` in that batch. If using SSMS, `GO` can be used as the batch separator; for a client that does not support `GO`, execute each batch separately.

```sql
SET ANSI_NULLS ON
```

```sql
SET QUOTED_IDENTIFIER ON
```

```sql
ALTER PROCEDURE [dbo].[SP_Import_Data_From_ORM]
(
    @PatientName AS [varchar](250) = '',
    @NRIC [varchar](50) = '',
    @DateOfBirth AS [datetime],
    @Gender AS [varchar](10) = '',
    @AccessionNumber AS [varchar](50) = '',
    @Phone AS [varchar](50) = ''
)
AS
BEGIN
    DECLARE
        @UserId AS int = 0,
        @UserName AS [varchar](250),
        @Password AS [varchar](250),
        @PatientReportCount AS int = 0

    SELECT @UserName = RIGHT(@NRIC,4)+REPLACE(CONVERT(CHAR(10), @DateOfBirth, 103), '/', '')
    SELECT @Password = CONVERT(VARCHAR(8), @DateOfBirth, 112)

    -- CHANGE 1: Find existing user by NRIC + calendar date of birth.
    SELECT TOP 1 @UserId = UserId
    FROM tblUsers
    WHERE NRIC = @NRIC
      AND DateOfBirth >= CONVERT(DATE, @DateOfBirth)
      AND DateOfBirth < DATEADD(DAY, 1, CONVERT(DATE, @DateOfBirth))

    IF @UserId = 0
    BEGIN
        INSERT INTO tblUsers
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
        VALUES
        (
            @UserName,
            dbo.fun_Password_EncriptionDecryption(@Password),
            dbo.fn_InitCap(@PatientName),
            CONVERT(VARCHAR(10), @DateOfBirth, 101),
            @Gender,
            @NRIC,
            @Phone,
            2,
            1,
            111,
            GETDATE()
        )

        -- CHANGE 2: Re-find the inserted user without relying on UserName,
        -- because the AFTER INSERT trigger may already have regenerated it.
        SELECT TOP 1 @UserId = UserId
        FROM tblUsers
        WHERE NRIC = @NRIC
          AND DateOfBirth >= CONVERT(DATE, @DateOfBirth)
          AND DateOfBirth < DATEADD(DAY, 1, CONVERT(DATE, @DateOfBirth))
    END
    ELSE
    BEGIN
        UPDATE tblUsers SET
            FullName = dbo.fn_InitCap(@PatientName),
            Gender = @Gender,
            Phone = @Phone,
            UpdatedBy = 222,
            UpdatedDateTime = GETDATE()
        -- CHANGE 3: Update the patient found by NRIC + calendar date of birth.
        WHERE NRIC = @NRIC
          AND DateOfBirth >= CONVERT(DATE, @DateOfBirth)
          AND DateOfBirth < DATEADD(DAY, 1, CONVERT(DATE, @DateOfBirth))
    END
END
```

### 7.3 What was deliberately not changed

- Procedure name and parameters.
- Legacy/fallback `@UserName` calculation.
- Password date format and `dbo.fun_Password_EncriptionDecryption` call.
- `dbo.fn_InitCap(@PatientName)` calls.
- Insert column list and values, including `UserRoleId = 2`, `CreatedBy = 111`, and `GETDATE()`.
- Existing-user update fields and audit values (`UpdatedBy = 222`, `UpdatedDateTime = GETDATE()`).
- `@PatientReportCount` declaration and other existing behavior.
- No new validation, transaction, duplicate-resolution, or schema logic has been introduced.

> The `SELECT TOP 1` behavior is intentionally retained. If duplicate `NRIC` + calendar-date-of-birth rows exist, the selected row is not deterministic because there is no `ORDER BY`. Resolve duplicates with the data owner before release rather than silently changing the procedure's business logic.

---

## 8. Testing and verification

### 8.1 Verify the trigger is enabled

```sql
SELECT
    name,
    is_disabled
FROM sys.triggers
WHERE parent_id = OBJECT_ID(N'dbo.tblUsers')
  AND name = N'trg_tblUsers_AutoGenerateUserName';
```

### 8.2 Trigger smoke test — staging preferred

Run in staging first. For a production smoke test, use only an approved maintenance window and approved test data. This test inserts two temporary rows, verifies generated usernames and updates, and rolls the rows back. It assumes `UserRoleId = 2` exists, consistent with the existing import procedure.

```sql
DECLARE @TestUsers TABLE (UserId int)

IF NOT EXISTS (SELECT 1 FROM dbo.tblListItems WHERE ListItemId = 2)
BEGIN
    RAISERROR('UserRoleId 2 does not exist. Stop the test and confirm a valid test role.', 16, 1)
END
ELSE
BEGIN
    BEGIN TRY
        BEGIN TRANSACTION

        INSERT INTO dbo.tblUsers
        (
            UserName,
            Password,
            FullName,
            DateOfBirth,
            Gender,
            UserRoleId,
            Phone,
            IsActive
        )
        OUTPUT INSERTED.UserId INTO @TestUsers(UserId)
        VALUES
        (
            '__USERNAME_TRIGGER_TEST_1__',
            'TEST_ONLY',
            'Username Trigger Test 1',
            '1990-05-20',
            'M',
            2,
            '+60 12-345 6789',
            1
        ),
        (
            '__USERNAME_TRIGGER_TEST_2__',
            'TEST_ONLY',
            'Username Trigger Test 2',
            '1985-12-10',
            'M',
            2,
            '(012) 345-6789',
            1
        )

        -- Expected: 601234567891990 and 01234567891985.
        SELECT UserId, UserName, Phone, DateOfBirth
        FROM dbo.tblUsers
        WHERE UserId IN (SELECT UserId FROM @TestUsers)
        ORDER BY UserId

        -- Update Phone; username should be regenerated.
        UPDATE u
        SET Phone = '012-999-8888'
        FROM dbo.tblUsers AS u
        INNER JOIN @TestUsers AS t ON t.UserId = u.UserId
        WHERE u.FullName = 'Username Trigger Test 1'

        -- Update DateOfBirth; username should be regenerated.
        UPDATE u
        SET DateOfBirth = '1995-12-10'
        FROM dbo.tblUsers AS u
        INNER JOIN @TestUsers AS t ON t.UserId = u.UserId
        WHERE u.FullName = 'Username Trigger Test 2'

        -- Update unrelated column; username should remain unchanged.
        UPDATE u
        SET FullName = 'Username Trigger Test Updated'
        FROM dbo.tblUsers AS u
        INNER JOIN @TestUsers AS t ON t.UserId = u.UserId

        SELECT UserId, UserName, Phone, DateOfBirth, FullName
        FROM dbo.tblUsers
        WHERE UserId IN (SELECT UserId FROM @TestUsers)
        ORDER BY UserId

        ROLLBACK TRANSACTION
        PRINT 'Trigger smoke test completed and test rows were rolled back.'
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION
        THROW
    END CATCH
END
```

**Expected values after the updates:**

- Test user 1: `Phone = 012-999-8888`, DOB year `1990` → `UserName = 01299988881990`.
- Test user 2: `Phone = (012) 345-6789`, DOB year `1995` → `UserName = 01234567891995`.
- The `FullName`-only update must not change either username.
- After the test, both test rows must be absent because the transaction is rolled back. SQL Server identity values may still have gaps after rollback; this is normal.

### 8.3 Verify unrelated updates do not change usernames

This is demonstrated by the smoke test above. The trigger's early return should prevent username-generation work when only `FullName`, `Password`, or another unrelated column is updated.

### 8.4 Verify ORM stored procedure behavior

Test in staging with a controlled patient/test identifier. Do not run a test import using a real patient's NRIC unless specifically approved.

Required scenarios:

1. New NRIC + DOB + valid phone: one user is inserted; trigger generates sanitized phone + birth year.
2. Same NRIC + same calendar DOB: existing user is found and updated; no second user is inserted.
3. Same NRIC + same calendar DOB + changed phone: existing user's phone is updated and trigger regenerates username.
4. Same NRIC + different DOB: procedure treats it as a different match and follows the existing insert path.
5. Phone null/empty/no digits: trigger leaves the fallback/existing username unchanged.

The procedure keeps `TOP 1`. If multiple rows match NRIC + calendar DOB, it can select one arbitrarily. Resolve duplicates before testing the update scenario.

### 8.5 Post-deployment object and data checks

```sql
-- Confirm trigger exists and is enabled.
SELECT name, is_disabled
FROM sys.triggers
WHERE parent_id = OBJECT_ID(N'dbo.tblUsers');

-- Confirm the stored procedure exists and can be read.
SELECT OBJECT_DEFINITION(OBJECT_ID(N'dbo.SP_Import_Data_From_ORM')) AS ProcedureDefinition;

-- Check a known test patient/user after an approved test import.
SELECT UserId, UserName, NRIC, DateOfBirth, Phone, FullName
FROM dbo.tblUsers
WHERE NRIC = '<APPROVED_TEST_NRIC>';
```

---

## 9. Rollback plan

### 9.1 Stop username generation

If the trigger causes an issue, disable it first:

```sql
DISABLE TRIGGER dbo.trg_tblUsers_AutoGenerateUserName ON dbo.tblUsers;
```

Verify:

```sql
SELECT name, is_disabled
FROM sys.triggers
WHERE parent_id = OBJECT_ID(N'dbo.tblUsers')
  AND name = N'trg_tblUsers_AutoGenerateUserName';
```

Expected after disabling: `is_disabled = 1`.

To re-enable after the issue is fixed:

```sql
ENABLE TRIGGER dbo.trg_tblUsers_AutoGenerateUserName ON dbo.tblUsers;
```

To remove the trigger completely, if approved:

```sql
DROP TRIGGER dbo.trg_tblUsers_AutoGenerateUserName;
```

### 9.2 Roll back the stored procedure

Restore the exact pre-deployment definition captured in Section 4.4 or from the approved source-control release. The functional rollback is to restore the original three filters:

```sql
WHERE UserName = @UserName
```

That original filter must be restored in all three locations: initial lookup, post-insert lookup, and existing-user update.

**Rollback order if restoring the old procedure:** disable or drop the new trigger first, then restore the old stored procedure. The old procedure relies on the legacy username format; leaving the new trigger enabled can change that username during insert/update and make the old lookup fail.

### 9.3 Data rollback warning

Disabling or dropping the trigger does not revert usernames that have already been generated. Do not restore the entire `tblUsers` backup table over the live table as a routine rollback; that could remove valid users or overwrite changes made after the snapshot. If usernames must be reverted, perform a separately reviewed, `UserId`-based recovery using the backup snapshot and an approved list of affected rows.

---

## 10. Known limitations and risks — sign-off required

1. **Username changes can affect login:** If `UserName` is the login identifier, users whose phone or DOB is updated may need to sign in using the new phone-digits + birth-year username. Confirm this with the application/authentication owner before production release.
2. **Username collisions are possible:** No unique index on `UserName` was reported. Two users with the same sanitized phone and birth year can receive identical usernames. Review Section 4.6 and confirm application behavior. This change does not append suffixes or alter the required format.
3. **Existing usernames are not backfilled:** Only inserts and updates that target `Phone` or `DateOfBirth` cause generation. A separate, explicitly approved data migration would be needed to regenerate usernames for all existing users.
4. **NULL DOB is not currently possible:** `DateOfBirth` is `NOT NULL`. The trigger includes the phone-only branch for future compatibility, but this deployment does not alter the column or make the stored procedure accept null DOB.
5. **Phone width:** `dbo.tblUsers.Phone` is `varchar(20)`, while the procedure parameter is `varchar(50)`. This deployment does not change that existing design. Ensure values passed to the procedure fit the target column; investigate any truncation/length errors separately.
6. **Patient-match duplicates:** The procedure retains `SELECT TOP 1` with no `ORDER BY`. Duplicate NRIC + calendar DOB rows must be reviewed before deployment.
7. **Invalid phone behavior:** If phone has no ASCII digits, the trigger leaves the current username unchanged; it does not create a year-only or empty username.
8. **No global trigger setting changes:** The deployment does not change `RECURSIVE_TRIGGERS`, `nested triggers`, or server-wide settings.
9. **Table snapshot scope:** The `SELECT INTO` backup table is a data snapshot only and lives in the same database. It is not a replacement for a verified native database backup.

---

## 11. Production execution checklist

### Before change

- [ ] Production server and database confirmed (`SMG`).
- [ ] SQL Server engine version confirmed.
- [ ] Existing triggers, indexes, and column nullability rechecked.
- [ ] Duplicate NRIC + calendar DOB report reviewed.
- [ ] Potential generated-username collisions reviewed with application owner.
- [ ] ORM import paused / maintenance window active.
- [ ] Native database backup completed and verification recorded.
- [ ] `tblUsers` snapshot created and row counts match (if approved).
- [ ] Existing stored procedure definition saved.
- [ ] `UserRoleId = 2` confirmed.

### Deployment

- [ ] Alter `dbo.SP_Import_Data_From_ORM` with only the three filter changes.
- [ ] Create `dbo.trg_tblUsers_AutoGenerateUserName`.
- [ ] Verify trigger exists and is enabled.
- [ ] Verify stored procedure definition.
- [ ] Run approved smoke tests in staging; production smoke test only if approved.
- [ ] Verify ORM import insert/update scenarios.
- [ ] Confirm usernames and application login behavior with owner.

### After change

- [ ] Resume ORM imports only after all checks pass.
- [ ] Monitor ORM import errors, user creation/update behavior, and login issues.
- [ ] Retain the database backup and `tblUsers` snapshot according to the change-retention policy.
- [ ] Record deployment timestamp, operator, SQL output, test results, and sign-off.

---

## 12. References

- Microsoft Learn — [CREATE TRIGGER (Transact-SQL)](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-trigger-transact-sql?view=sql-server-ver17): `CREATE OR ALTER` support and trigger syntax.
- Microsoft Learn — [Use the inserted and deleted tables](https://learn.microsoft.com/en-us/sql/relational-databases/triggers/use-the-inserted-and-deleted-tables?view=sql-server-2017): how DML triggers receive the affected rows and why set-based logic is required.
- Microsoft Learn — [SELECT...INTO clause (Transact-SQL)](https://learn.microsoft.com/en-us/sql/t-sql/queries/select-into-clause-transact-sql?view=sql-server-ver17): behavior and limitations of the logical snapshot table, including indexes/constraints/triggers not being copied.

---

**Deployment status:** This document is a deployment plan. No production SQL has been executed by the assistant. The production operator must run the scripts, capture outputs, and complete the checklist above.
