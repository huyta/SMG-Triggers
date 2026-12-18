# SMG Patient Credentials Migration – Deployment Runbook

**System:** SMG  
**Database:** SQL Server – SMG  
**Change:** Standardize Patient Account (`UserRoleId = 2`) usernames (`<Contact><Initials>`) and passwords (`Lsi@<dd><dd>`) across ORM, ORU (Mirth), and `tblUsers` trigger  
**Estimated Deployment Time:** 2 hours  
**Deployment Type:** Database trigger, stored procedure, and Mirth Connect caller update

---

## 1. Deployment Overview

| Phase | Activity | Owner | Duration |
| --- | --- | --- | --- |
| 1 | Database backup and verification | DevOps | 30 min |
| 2 | Deploy trigger, stored procedures, and Mirth script | Backend Engineering | 30 min |
| 3 | Integration and user verification | SMG / End Users | 1 hour |

### Patient Credential Format (`UserRoleId = 2` only)

- **Username:** `<Patient Contact Number (digits only)><First 2 initials of Name as per NRIC in lowercase>`
  - **2 or more words:** First letter of word 1 + first letter of word 2 (lowercase).
  - **1 word only:** First 2 characters of the word (lowercase).
- **Password:** `Lsi@<Day of DOB in dd format><Day of DOB in dd format>` (encrypted via `dbo.fun_Password_EncriptionDecryption`).

#### Example 1 (Multi-word Name)
- **Name:** `Ice Milk Tea`
- **Contact:** `98882233`
- **DOB:** `01-02-1980` (`dd-MM-yyyy`, Day = `01`)
- **Username:** `98882233im`
- **Password:** `Lsi@0101`

#### Example 2 (Single-word Name)
- **Name:** `Madonna`
- **Contact:** `98882233`
- **DOB:** `15-08-1990` (`dd-MM-yyyy`, Day = `15`)
- **Username:** `98882233ma`
- **Password:** `Lsi@1515`

The trigger applies **only** to patient accounts (`UserRoleId = 2`). It generates `UserName` on `INSERT` and whenever `Phone`, `FullName`, or `UserRoleId` is updated. It does **not** modify `Password`; initial `Lsi@<dd><dd>` passwords are set on new patient `INSERT` by `SP_Import_Data_From_ORM` and `SP_Import_Data_From_Mirth`.

---

## 2. Phase 1 – Database Backup

**Owner:** DevOps  
**Duration:** 30 minutes

### Step 1.1 – Confirm database

```sql
SELECT DB_NAME() AS CurrentDatabase;
```

Expected result: `SMG`

### Step 1.2 – Create database backup

```sql
BACKUP DATABASE [SMG]
TO DISK = 'D:\SQLBackup\SMG_Before_Patient_Credentials_Migration.bak'
WITH INIT, COMPRESSION, STATS = 10;
```

Adjust the backup path according to the production server configuration.

### Step 1.3 – Verify backup

```sql
RESTORE VERIFYONLY
FROM DISK = 'D:\SQLBackup\SMG_Before_Patient_Credentials_Migration.bak';
```

### Step 1.4 – Record backup information

- Backup filename
- Backup location
- Backup completion time
- Verification result

**Checkpoint:** Do not proceed until the backup has completed and verification succeeds.

---

## 3. Phase 2 – Database and Application Changes

**Owner:** Backend Engineering  
**Duration:** 30 minutes

### Step 2.1 – Check existing triggers on `dbo.tblUsers`

```sql
SELECT
    name,
    is_disabled
FROM sys.triggers
WHERE parent_id = OBJECT_ID('dbo.tblUsers');
```

### Step 2.2 – Deploy patient credentials trigger (`00.2.TRIGGER.sql`)

Deploy: `dbo.trg_tblUsers_AutoGenerateUserName`

Verify:

```sql
SELECT
    name,
    is_disabled
FROM sys.triggers
WHERE name = 'trg_tblUsers_AutoGenerateUserName';
```

Expected: Trigger exists and `is_disabled = 0`.

### Step 2.3 – Deploy ORM stored procedure (`00.1.ALTER_SP_Import_Data_From_ORM.sql`)

Deploy the updated `dbo.SP_Import_Data_From_ORM`.

Verify:

```sql
SELECT OBJECT_DEFINITION(
    OBJECT_ID('dbo.SP_Import_Data_From_ORM')
);
```

Confirm:

- User lookup uses `NRIC + DateOfBirth`.
- Password uses `'Lsi@' + @DobDay + @DobDay` with `dbo.fun_Password_EncriptionDecryption`.
- Empty `@Phone` on `UPDATE` preserves existing `Phone`.

### Step 2.4 – Deploy Mirth stored procedure (`00.3.ALTER_SP_Import_Data_From_Mirth.sql`) & Mirth JS (`SMG_DB.js`)

Deploy the updated `dbo.SP_Import_Data_From_Mirth` and update the Mirth Connect Database Writer step with `SMG_DB.js` (11 parameters including `Phone`). Also confirm the Mirth Connect HL7 Transformer maps `PID.13` into `channelMap.put('Phone', ...)` so `$('Phone')` is populated.

Verify:

```sql
SELECT OBJECT_DEFINITION(
    OBJECT_ID('dbo.SP_Import_Data_From_Mirth')
);
```

Confirm:

- `@Phone` (11th parameter) is accepted and passed by Mirth Connect.
- Existing users are found using `NRIC + DateOfBirth`.
- Password on `INSERT` uses `'Lsi@' + @DobDay + @DobDay` encrypted via `dbo.fun_Password_EncriptionDecryption`.
- Existing users preserve `Phone` if incoming `@Phone` is blank, and invoke the trigger to recalculate `UserName` (`<PhoneDigits><Initials>`).
- Existing patient report insert/update logic is preserved.

### Step 2.4b – Deploy password reset stored procedure (`00.4.ALTER_sp_ResetUserPassword.sql`)

Deploy the updated `dbo.sp_ResetUserPassword` so Patient Accounts (`UserRoleId = 2`) reset to `Lsi@<dd><dd>` while non-patient roles keep `yyyyMMdd`.

Verify:

```sql
SELECT OBJECT_DEFINITION(
    OBJECT_ID('dbo.sp_ResetUserPassword')
);
```

### Step 2.5 – Verify database objects

```sql
SELECT
    name,
    type_desc,
    modify_date
FROM sys.objects
WHERE name IN
(
    'trg_tblUsers_AutoGenerateUserName',
    'SP_Import_Data_From_ORM',
    'SP_Import_Data_From_Mirth',
    'sp_ResetUserPassword'
);
```

**Checkpoint:** All objects must exist and the trigger must be enabled.

---

## 4. Phase 3 – Technical Testing

**Owner:** Backend Engineering

### Test 3.1 – Rolled-back trigger smoke test (`00.TEST.sql`)

Run section 3 of `00.TEST.sql` to verify inside a rolled-back transaction:

- `Ice Milk Tea` / `98882233` → `UserName = 98882233im`, `Password` untouched by trigger.
- `Madonna` / `98882233` → `UserName = 98882233ma`, `Password` untouched by trigger.
- Non-patient account (`UserRoleId = 1`) → `UserName` and `Password` untouched.
- `Phone` + `FullName` + `DateOfBirth` update → `UserName` updates while `Password` remains untouched by trigger.
- End-to-end `SP_Import_Data_From_ORM` insert (`Ice Milk Tea`, `98882233`, `1980-02-01`) → `UserName = 98882233im` (from trigger) and `Password = dbo.fun_Password_EncriptionDecryption('Lsi@0101')` (from SP).

### Test 3.2 – Existing patient username correction

Select a test patient (`UserRoleId = 2`) whose username does not yet match `<Contact><Initials>`:

```sql
UPDATE dbo.tblUsers
SET Phone = Phone,
    FullName = FullName
WHERE UserId = <TEST_PATIENT_USER_ID>
  AND UserRoleId = 2;
```

Verify:

```sql
SELECT
    UserId,
    UserRoleId,
    FullName,
    Phone,
    DateOfBirth,
    UserName
FROM dbo.tblUsers
WHERE UserId = <TEST_PATIENT_USER_ID>;
```

Expected: `UserName` is updated to `<PhoneDigits><Initials>`, provided `Phone` has digits and `FullName` has letters.

### Test 3.3 – Phone or Name update

Update a test patient's `Phone` or `FullName`.

Expected: `UserName` is regenerated using the updated phone digits and lowercase name initials; existing `Password` is preserved.

### Test 3.4 – DOB update

Update a test patient's `DateOfBirth` to a different day of month.

Expected: `Password` and `UserName` remain untouched by the trigger (the trigger does not modify `Password`).

### Test 3.5 – Mirth (ORU) integration

Send a test patient import through Mirth.

Verify:

- New patient gets `<Contact><Initials>` username and `Lsi@<dd><dd>` password.
- Existing user is matched by `NRIC + DOB` and username is recalculated if necessary; their existing password is never changed.
- Patient report is inserted or updated correctly.

### Test 3.6 – ORM integration

Create or update a test patient through ORM.

Verify:

- User lookup works using `NRIC + DOB`.
- New patient gets `<Contact><Initials>` username and `Lsi@<dd><dd>` password.

---

## 5. Phase 4 – End-User Verification

**Owner:** SMG / End Users  
**Duration:** 1 hour

| No. | Verification | Expected Result |
| --- | --- | --- |
| 1 | Register a new patient (`Ice Milk Tea` style multi-word & single-word) through ORM | Username `<Contact><Initials>` & password `Lsi@<dd><dd>` generated |
| 2 | Import a patient through Mirth (ORU) | Patient identified/created and report linked |
| 3 | Import an existing patient | Username corrected to `<Contact><Initials>` if necessary |
| 4 | Open patient details in Web UI | Patient information displayed correctly |
| 5 | Access patient reports | Reports available correctly |
| 6 | Login as patient using `<Contact><Initials>` and `Lsi@<dd><dd>` | Login works successfully |
| 7 | Edit a non-patient staff/doctor account | Staff username and password remain unaffected |

**Checkpoint:** Obtain confirmation from the SMG team before closing the deployment.

---

## 6. Monitoring After Deployment

**Owner:** Backend / DevOps

### Check for duplicate patient usernames

```sql
SELECT
    UserName,
    COUNT(*) AS Total
FROM dbo.tblUsers
WHERE UserRoleId = 2
GROUP BY UserName
HAVING COUNT(*) > 1;
```

### Check for duplicate NRIC + DOB

```sql
SELECT
    NRIC,
    CONVERT(DATE, DateOfBirth) AS DOB,
    COUNT(*) AS Total
FROM dbo.tblUsers
GROUP BY
    NRIC,
    CONVERT(DATE, DateOfBirth)
HAVING COUNT(*) > 1;
```

---

## 7. Rollback Procedure

**Owner:** Backend Engineering / DevOps

1. **Stop incoming imports:** Temporarily pause ORM and Mirth imports.
2. **Disable the trigger:**
   ```sql
   DISABLE TRIGGER dbo.trg_tblUsers_AutoGenerateUserName
   ON dbo.tblUsers;
   ```
3. **Restore previous Mirth caller & stored procedures:** Restore `ORU/OLD/SMG_DB.js` (10 parameters) **first**, then `00.BK.[dbo].[SP_Import_Data_From_Mirth].sql`, `00.BK.[dbo].[SP_Import_Data_From_ORM].sql`, and `00.BK.[dbo].[sp_ResetUserPassword] .sql`.
   > **Warning:** `00.BK.[dbo].[SP_Import_Data_From_ORM].sql` starts with `CREATE PROCEDURE` (change it to `ALTER PROCEDURE`) and ends with a stray `EXEC [dbo].[sp_PasswordEncriptionDecryption] ...` line (delete it before running). Using the definitions saved before deployment is preferred.
4. **Assess affected user records:** Recover specific `UserId` rows from the pre-deployment `tblUsers` backup snapshot if required.
5. **Verify original workflows & resume imports.**

---

## 8. Deployment Sign-off

| Responsibility | Owner | Status |
| --- | --- | --- |
| Database backup verified | DevOps | Pending |
| Trigger deployed (`00.2.TRIGGER.sql`) | Backend | Pending |
| ORM procedure deployed (`00.1.ALTER_SP_Import_Data_From_ORM.sql`) | Backend | Pending |
| Mirth procedure & JS deployed (`00.3` + `SMG_DB.js`) | Backend | Pending |
| Password reset procedure deployed (`00.4.ALTER_sp_ResetUserPassword.sql`) | Backend | Pending |
| Technical tests passed (`00.TEST.sql`) | Backend | Pending |
| ORM & Mirth verification completed | SMG Team | Pending |
| Web UI & patient login verification completed | SMG Team | Pending |
| Deployment approved | Project / Product Owner | Pending |

---

## 9. Important Deployment Notes

1. Credential generation is scoped strictly to **Patient Accounts (`UserRoleId = 2`)**.
2. The trigger extracts numeric characters (`0`–`9`) from up to 50 positions of `Phone` without stripping country codes.
3. Name initials take lowercase `LEFT(word1, 1) + LEFT(word2, 1)` when `FullName` has 2+ words, or `LEFT(word1, 2)` when `FullName` has 1 word.
4. If `Phone` has no digits or `FullName` has no letters, `UserName` is left unchanged.
5. Initial `Password` (`Lsi@<dd><dd>`) is encrypted via `dbo.fun_Password_EncriptionDecryption` and set on new patient `INSERT` by `SP_Import_Data_From_ORM` and `SP_Import_Data_From_Mirth`. The trigger never modifies `Password`.
6. Check for duplicate `NRIC + DOB` records before deployment because the stored procedures retain `SELECT TOP 1`.
7. Do not run an unapproved bulk backfill on existing rows during the deployment window unless separately requested.
