# SMG `tblUsers` Patient Credential Generation — Production Deployment Runbook

**Audience:** DevOps / DBA / release engineer  
**Target database:** `SMG`  
**Target table:** `dbo.tblUsers` (`UserRoleId = 2` Patient Accounts)  
**Related stored procedures & callers:** `dbo.SP_Import_Data_From_ORM`, `dbo.SP_Import_Data_From_Mirth`, `dbo.sp_ResetUserPassword`, Mirth Connect `SMG_DB.js`  
**Purpose:** Deploy automatic Patient Account (`UserRoleId = 2`) credential generation — `UserName` (`<Contact><First 2 lowercase initials of Name>`, or first 2 chars for 1-word names) and `Password` (`Lsi@<dd><dd>` encrypted via `dbo.fun_Password_EncriptionDecryption`) — and update ORM & ORU (Mirth) import procedures to locate patients by `NRIC + DateOfBirth`.

---

## 1. Change summary

Four database objects and one Mirth Connect script are in scope:

1. **DML trigger** `dbo.trg_tblUsers_AutoGenerateUserName` (`00.2.TRIGGER.sql`)
   - Runs `AFTER INSERT, UPDATE` on `dbo.tblUsers`, filtered strictly to **Patient Accounts (`UserRoleId = 2`)**. Non-patient accounts (admins, doctors, staff) are never touched.
   - Generates `UserName` using ASCII digits `0`–`9` from `Phone` followed by 2 lowercase letters from `FullName`:
     - **2 or more words:** 1st letter of word 1 + 1st letter of word 2 (lowercase).
     - **1 word only:** first 2 characters of the word (lowercase).
   - If `Phone` has no ASCII digits or `FullName` has no ASCII letters, leaves `UserName` unchanged.
   - Does **not** modify `Password` (initial `Lsi@<dd><dd>` passwords are set on `INSERT` by `SP_Import_Data_From_ORM` and `SP_Import_Data_From_Mirth`, so existing/custom patient passwords are never overwritten by the trigger).
   - Supports multi-row inserts and updates, uses binary case-sensitive checks (`COLLATE Latin1_General_BIN2`), and has two independent recursion guards (`TRIGGER_NESTLEVEL(@@PROCID) > 1` and `UPDATE(Phone) OR UPDATE(FullName) OR UPDATE(UserRoleId)` column gating).

2. **Altered stored procedure** `dbo.SP_Import_Data_From_ORM` (`00.1.ALTER_SP_Import_Data_From_ORM.sql`)
   - Locates and updates existing users by `NRIC = @NRIC` plus a calendar-date `DateOfBirth` range instead of `UserName = @UserName`.
   - Generates default `@Password = 'Lsi@' + @DobDay + @DobDay` encrypted via `dbo.fun_Password_EncriptionDecryption(@Password)`.
   - Preserves existing `Phone` on `UPDATE` if incoming `@Phone` is NULL, empty, or whitespace.

3. **Altered stored procedure & Mirth caller** `dbo.SP_Import_Data_From_Mirth` (`00.3.ALTER_SP_Import_Data_From_Mirth.sql`) + `SMG_DB.js`
   - Adds `@Phone AS VARCHAR(20) = ''` (11th parameter) passed from Mirth Connect `SMG_DB.js`.
   - Locates existing users by `NRIC + DateOfBirth` calendar-date range.
   - Generates default `@Password = 'Lsi@' + @DobDay + @DobDay` encrypted via `dbo.fun_Password_EncriptionDecryption(@Password)` on `INSERT`.
   - Updates existing user `Phone` (preserving existing when incoming `@Phone` is blank), `DateOfBirth`, `FullName`, `Gender`, `UpdatedBy = 222`, and `UpdatedDateTime = GETDATE()`, invoking the trigger to ensure `UserName` matches `<Contact><Initials>`.

4. **Altered stored procedure** `dbo.sp_ResetUserPassword` (`00.4.ALTER_sp_ResetUserPassword.sql`)
   - Resets Patient Accounts (`UserRoleId = 2`) to `dbo.fun_Password_EncriptionDecryption('Lsi@' + dd + dd)` while keeping `CONVERT(VARCHAR(8), DateOfBirth, 112)` and original rowcount behavior for non-patient accounts (`UserRoleId <> 2`).

### Credential format & examples (`UserRoleId = 2`)

```text
Username = SanitizedPhoneDigits + LowercaseNameInitials
Password = Lsi@ + dd + dd   (encrypted with dbo.fun_Password_EncriptionDecryption)
```

| `FullName` | Stored `Phone` | `DateOfBirth` (`dd-MM-yyyy`) | Generated `UserName` | Plaintext `Password` |
|---|---|---|---|---|
| `Ice Milk Tea` | `98882233` | `01-02-1980` | `98882233im` | `Lsi@0101` |
| `Ice Milk Tea` | `+65 9888-2233` | `01-02-1980` | `6598882233im` | `Lsi@0101` |
| `Madonna` (1 word) | `98882233` | `15-08-1990` | `98882233ma` | `Lsi@1515` |
| `Tan, Ah Kow` | `(012) 345-6789` | `09-12-1985` | `0123456789ta` | `Lsi@0909` |
| `Ice Milk Tea` | `NULL` or no digits | `01-02-1980` | Keep fallback/existing `UserName` | `Lsi@0101` (on insert) |
| Any non-patient (`UserRoleId <> 2`) | Any | Any | Untouched | Untouched |

---

## 2. Environment findings

Re-confirm these checks against production in Section 4 before deploying:

| Item | Preparation finding | Implication |
|---|---|---|
| SQL Server Engine | SQL Server 2017 RTM (`14.0.1000.169`), Enterprise 64-bit | `CREATE OR ALTER TRIGGER` and `TRIGGER_NESTLEVEL` are supported. |
| Existing triggers on `dbo.tblUsers` | None | Recheck production before creating `trg_tblUsers_AutoGenerateUserName`. |
| Unique indexes on `dbo.tblUsers` | `PK_tblUsers` on `UserId` only | `UserName` has no unique constraint; run collision check in Section 4.6. |
| `UserName` | `varchar(100) NOT NULL` | Stored procedures retain fallback `@UserName` on `INSERT` before the `AFTER` trigger runs. |
| `Phone` | `varchar(20) NULL` | Trigger scans up to 50 positions for future safety. |
| `FullName` | `varchar(250)` | Trigger scans up to 250 characters to extract lowercase word initials. |
| `DateOfBirth` | `datetime NOT NULL` | `DAY(DateOfBirth)` extracts calendar day `1..31` independent of `DATEFORMAT`. |
| `dbo.fun_Password_EncriptionDecryption` | Scalar UDF used by ORM & Mirth SPs | Confirm existence in Section 4.1 before deploying trigger. |

---

## 3. Deployment prerequisites and order

- [ ] Confirm production SQL Server instance and `SMG` database.
- [ ] Pause ORM and Mirth ORU imports during the deployment window.
- [ ] Take and verify full native database backup (Section 5.1) and `tblUsers` snapshot table (Section 5.2).
- [ ] Save existing definitions of `dbo.SP_Import_Data_From_ORM` and `dbo.SP_Import_Data_From_Mirth` (Section 4.4).
- [ ] Review duplicate `NRIC + DOB` and candidate `UserName` collision queries (Sections 4.5–4.6).

**Deployment order:** pause ORM & Mirth imports → take backups → alter `SP_Import_Data_From_ORM` → alter `SP_Import_Data_From_Mirth` → update Mirth `SMG_DB.js` → create `trg_tblUsers_AutoGenerateUserName` → run smoke tests → resume imports.

---

## 4. Production pre-deployment checks

### 4.1 Confirm Database Engine, settings, and password encryption function

```sql
SELECT
    @@VERSION AS FullVersion,
    SERVERPROPERTY('ProductVersion') AS ProductVersion,
    SERVERPROPERTY('Edition') AS Edition,
    DB_NAME() AS CurrentDatabase,
    OBJECT_ID(N'dbo.fun_Password_EncriptionDecryption', N'FN') AS PasswordFunctionObjectId;
```

Confirm `CurrentDatabase = SMG` and `PasswordFunctionObjectId IS NOT NULL`.

### 4.2 Recheck triggers on `dbo.tblUsers`

```sql
SELECT
    t.name AS TriggerName,
    t.is_disabled AS IsDisabled,
    OBJECT_DEFINITION(t.object_id) AS TriggerSQL
FROM sys.triggers AS t
WHERE t.parent_id = OBJECT_ID(N'dbo.tblUsers');
```

### 4.3 Recheck relevant column definitions

```sql
SELECT
    name AS ColumnName,
    TYPE_NAME(user_type_id) AS DataType,
    max_length AS MaxLengthBytes,
    is_nullable AS IsNullable
FROM sys.columns
WHERE object_id = OBJECT_ID(N'dbo.tblUsers')
  AND name IN (N'UserId', N'UserName', N'Password', N'FullName', N'Phone', N'DateOfBirth', N'NRIC', N'UserRoleId');
```

### 4.4 Save current stored procedure definitions

```sql
SELECT OBJECT_DEFINITION(OBJECT_ID(N'dbo.SP_Import_Data_From_ORM')) AS CurrentORMProcedure;
SELECT OBJECT_DEFINITION(OBJECT_ID(N'dbo.SP_Import_Data_From_Mirth')) AS CurrentMirthProcedure;
SELECT OBJECT_DEFINITION(OBJECT_ID(N'dbo.sp_ResetUserPassword')) AS CurrentResetPasswordProcedure;
```

### 4.5 Check duplicate `NRIC + DateOfBirth` and confirm `UserRoleId = 2`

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

SELECT ListItemId
FROM dbo.tblListItems
WHERE ListItemId = 2;
```

### 4.6 Read-only preview: candidate patient username collisions (`UserRoleId = 2`)

```sql
;WITH Tally AS
(
    SELECT TOP (250) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS Position
    FROM (VALUES (1),(2),(3),(4),(5),(6),(7),(8),(9),(10)) AS a(n)
    CROSS JOIN (VALUES (1),(2),(3),(4),(5),(6),(7),(8),(9),(10)) AS b(n)
    CROSS JOIN (VALUES (1),(2),(3)) AS c(n)
),
CandidateUserNames AS
(
    SELECT
        u.UserId,
        CASE
            WHEN CHARINDEX(' ', nm.NormalizedName) > 0
                THEN p.PhoneDigits
                     + LEFT(nm.NormalizedName, 1)
                     + SUBSTRING(nm.NormalizedName, CHARINDEX(' ', nm.NormalizedName) + 1, 1)
            ELSE p.PhoneDigits + LEFT(nm.NormalizedName, 2)
        END AS GeneratedUserName
    FROM dbo.tblUsers AS u
    CROSS APPLY
    (
        SELECT
            CONVERT(varchar(50), (
                SELECT SUBSTRING(u.Phone, t.Position, 1) AS [text()]
                FROM Tally AS t
                WHERE t.Position <= LEN(u.Phone)
                  AND UNICODE(SUBSTRING(u.Phone, t.Position, 1)) BETWEEN 48 AND 57
                ORDER BY t.Position
                FOR XML PATH('')
            )) AS PhoneDigits
    ) AS p
    CROSS APPLY
    (
        SELECT
            CONVERT(varchar(250), (
                SELECT
                    CASE
                        WHEN UNICODE(SUBSTRING(u.FullName, t.Position, 1)) BETWEEN 65 AND 90
                          OR UNICODE(SUBSTRING(u.FullName, t.Position, 1)) BETWEEN 97 AND 122
                            THEN LOWER(SUBSTRING(u.FullName, t.Position, 1))
                        WHEN SUBSTRING(u.FullName, t.Position, 1) IN (' ', ',', '^', '/', '@', CHAR(9), CHAR(10), CHAR(13))
                            THEN '_'
                        ELSE ''
                    END AS [text()]
                FROM Tally AS t
                WHERE t.Position <= LEN(u.FullName)
                ORDER BY t.Position
                FOR XML PATH('')
            )) AS CleanedName
    ) AS rawName
    CROSS APPLY
    (
        SELECT
            LTRIM(RTRIM(
                REPLACE(
                    REPLACE(
                        REPLACE(
                            REPLACE(ISNULL(rawName.CleanedName, ''), '_', ' '),
                        ' ', ' !'),
                    '! ', ''),
                '!', '')
            )) AS NormalizedName
    ) AS nm
    WHERE u.UserRoleId = 2
      AND NULLIF(p.PhoneDigits, '') IS NOT NULL
      AND nm.NormalizedName <> ''
)
SELECT
    GeneratedUserName,
    COUNT(*) AS TotalPatients
FROM CandidateUserNames
GROUP BY GeneratedUserName
HAVING COUNT(*) > 1
ORDER BY TotalPatients DESC;
```

---

## 5. Backup steps

### 5.1 Native SQL Server database backup

```sql
BACKUP DATABASE [SMG]
TO DISK = N'<APPROVED_SQL_SERVER_BACKUP_PATH>\SMG_PrePatientCredentials_YYYYMMDD_HHMMSS.bak'
WITH
    COPY_ONLY,
    COMPRESSION,
    CHECKSUM,
    STATS = 10;

RESTORE VERIFYONLY
FROM DISK = N'<APPROVED_SQL_SERVER_BACKUP_PATH>\SMG_PrePatientCredentials_YYYYMMDD_HHMMSS.bak'
WITH CHECKSUM;
```

### 5.2 `tblUsers` snapshot table

```sql
IF OBJECT_ID(N'dbo.tblUsers_Backup_20261211', N'U') IS NOT NULL
BEGIN
    RAISERROR('Backup table dbo.tblUsers_Backup_20261211 already exists. Choose a new backup table name.', 16, 1);
END
ELSE
BEGIN
    BEGIN TRY
        BEGIN TRANSACTION;

        SELECT *
        INTO dbo.tblUsers_Backup_20261211
        FROM dbo.tblUsers WITH (TABLOCKX, HOLDLOCK);

        COMMIT TRANSACTION;

        SELECT
            (SELECT COUNT_BIG(*) FROM dbo.tblUsers) AS OriginalRows,
            (SELECT COUNT_BIG(*) FROM dbo.tblUsers_Backup_20261211) AS BackupRows;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END
```

---

## 6. Deploy stored procedures, Mirth script, and trigger

1. Execute `00.1.ALTER_SP_Import_Data_From_ORM.sql` in `SMG` (with `SET ANSI_NULLS ON` and `SET QUOTED_IDENTIFIER ON`).
2. Execute `00.3.ALTER_SP_Import_Data_From_Mirth.sql` in `SMG`.
3. Update the Mirth Connect ORU Database Writer script using `SMG_DB.js` (`EXEC SP_Import_Data_From_Mirth ?,?,?,?,?,?,?,?,?,?,?` passing `$('Phone')` as the 11th parameter), and confirm the Mirth channel transformer maps HL7 `PID.13` to `channelMap.put('Phone', ...)` so `$('Phone')` is populated.
4. Execute `00.4.ALTER_sp_ResetUserPassword.sql` in `SMG` to update `dbo.sp_ResetUserPassword`.
5. Execute `00.2.TRIGGER.sql` in `SMG` to create/alter `dbo.trg_tblUsers_AutoGenerateUserName`.

### Verify trigger creation and status

```sql
SELECT
    name AS TriggerName,
    is_disabled AS IsDisabled,
    OBJECT_DEFINITION(object_id) AS TriggerDefinition
FROM sys.triggers
WHERE parent_id = OBJECT_ID(N'dbo.tblUsers')
  AND name = N'trg_tblUsers_AutoGenerateUserName';
```

Expected: `TriggerName = trg_tblUsers_AutoGenerateUserName`, `IsDisabled = 0`.

---

## 7. Testing and verification

Run the rolled-back smoke test in Section 3 of `00.TEST.sql` (staging first, then during the approved maintenance window if authorized). Verify:

1. **Multi-word patient insert (`Ice Milk Tea`, `98882233`):**
   - `UserName = '98882233im'`, `Password` untouched by trigger.
2. **Single-word patient insert (`Madonna`, `98882233`):**
   - `UserName = '98882233ma'`, `Password` untouched by trigger.
3. **Non-patient insert (`UserRoleId = 1`):**
   - `UserName` and `Password` remain completely untouched.
4. **Patient `Phone` / `FullName` / `DateOfBirth` update:**
   - `UserName` regenerates (`97776655gt`), while `Password` remains completely untouched by the trigger.
5. **End-to-end ORM SP insert (`Ice Milk Tea`, `98882233`, `1980-02-01`):**
   - `UserName = '98882233im'` (trigger) and `Password = dbo.fun_Password_EncriptionDecryption('Lsi@0101')` (stored procedure).
6. **Password reset SP (`dbo.sp_ResetUserPassword`):**
   - Patient (`UserRoleId = 2`, DOB `1980-02-25`) resets to `Lsi@2525`; Staff (`UserRoleId = 1`, DOB `1985-05-20`) resets to `19850520`; `UserName` remains untouched for both.

---

## 8. Rollback plan

1. Pause ORM and Mirth imports.
2. Disable (or drop) the trigger first:
   ```sql
   DISABLE TRIGGER dbo.trg_tblUsers_AutoGenerateUserName ON dbo.tblUsers;
   ```
3. Restore Mirth `ORU/OLD/SMG_DB.js` (10 parameters) **first**, then re-run the definitions saved in Section 4.4 (preferred) or `00.BK.[dbo].[SP_Import_Data_From_Mirth].sql`, `00.BK.[dbo].[SP_Import_Data_From_ORM].sql`, and `00.BK.[dbo].[sp_ResetUserPassword] .sql`.
   - **Warning:** `00.BK.[dbo].[SP_Import_Data_From_ORM].sql` uses `CREATE PROCEDURE` (change it to `ALTER PROCEDURE`) and ends with a stray `EXEC [dbo].[sp_PasswordEncriptionDecryption] ...` line (delete it before running).
4. If specific patient credentials created during the window need reverting, perform a targeted `UserId`-based restore from `dbo.tblUsers_Backup_20261211`.
5. Verify ORM, Mirth, and Web UI workflows, then resume imports.
