# SMG Username Migration – Deployment Runbook

**System:** SMG  
**Database:** SQL Server – SMG  
**Change:** Standardize patient usernames using Phone + Date of Birth Year  
**Estimated Deployment Time:** 2 hours  
**Deployment Type:** Database trigger and stored procedure update

---

## 1. Deployment Overview

| Phase | Activity | Owner | Duration |
| --- | --- | --- | --- |
| 1 | Database backup and verification | DevOps | 30 min |
| 2 | Deploy trigger and stored procedures | Backend Engineering | 30 min |
| 3 | Integration and user verification | SMG / End Users | 1 hour |

### Username Format

Expected username:

`Phone Number (digits only) + Birth Year (YYYY)`

Example:

- Phone: `0123456789`
- DOB: `1985-05-10`
- Username: `01234567891985`

The trigger generates usernames automatically when users are inserted or when Phone or DateOfBirth is included in an UPDATE statement.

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
TO DISK = 'D:\SQLBackup\SMG_Before_Username_Migration.bak'
WITH INIT, COMPRESSION, STATS = 10;
```

Adjust the backup path according to the production server configuration.

### Step 1.3 – Verify backup

```sql
RESTORE VERIFYONLY
FROM DISK = 'D:\SQLBackup\SMG_Before_Username_Migration.bak';
```

### Step 1.4 – Record backup information

- Backup filename
- Backup location
- Backup completion time
- Verification result

**Checkpoint:** Do not proceed until the backup has completed and verification succeeds.

## 3. Phase 2 – Database and Application Changes

**Owner:** Backend Engineering  
**Duration:** 30 minutes

### Step 2.1 – Check existing trigger

```sql
SELECT
    name,
    is_disabled
FROM sys.triggers
WHERE parent_id = OBJECT_ID('dbo.tblUsers');
```

Confirm whether the username trigger already exists.

### Step 2.2 – Deploy username trigger

Deploy:

`dbo.trg_tblUsers_AutoGenerateUserName`

Verify:

```sql
SELECT
    name,
    is_disabled
FROM sys.triggers
WHERE name = 'trg_tblUsers_AutoGenerateUserName';
```

Expected: Trigger exists and `is_disabled = 0`.

### Step 2.3 – Deploy ORM stored procedure

Deploy the updated:

`SP_Import_Data_From_ORM`

Verify:

```sql
SELECT OBJECT_DEFINITION(
    OBJECT_ID('dbo.SP_Import_Data_From_ORM')
);
```

Confirm:

- User lookup uses NRIC + DateOfBirth.
- Existing business logic is preserved.
- No dependency on the previous username format remains in the user lookup.

### Step 2.4 – Deploy Mirth stored procedure

Deploy the updated:

`SP_Import_Data_From_Mirth`

Verify:

```sql
SELECT OBJECT_DEFINITION(
    OBJECT_ID('dbo.SP_Import_Data_From_Mirth')
);
```

Confirm:

- Existing users are found using NRIC + DateOfBirth.
- Existing users execute the no-op Phone/DOB update to invoke the trigger.
- New users are retrieved using NRIC + DateOfBirth.
- Existing patient report insert/update logic is preserved.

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
    'SP_Import_Data_From_Mirth'
);
```

**Checkpoint:** All objects must exist and the trigger must be enabled.

## 4. Phase 3 – Technical Testing

**Owner:** Backend Engineering

### Test 3.1 – New user username generation

Insert a test user through the approved test workflow.

Expected:

- User is created successfully.
- Username is generated using Phone + DOB Year.
- UserId is retrieved correctly.

### Test 3.2 – Existing user username correction

Select a test user whose username does not match the expected format.

```sql
UPDATE dbo.tblUsers
SET Phone = Phone,
    DateOfBirth = DateOfBirth
WHERE UserId = <TEST_USER_ID>;
```

Verify:

```sql
SELECT
    UserId,
    UserName,
    Phone,
    DateOfBirth
FROM dbo.tblUsers
WHERE UserId = <TEST_USER_ID>;
```

Expected: Username is corrected by the trigger, provided the phone contains digits.

### Test 3.3 – Phone update

Update the test user's phone number.

Expected: Username is regenerated using the updated phone and existing DOB.

### Test 3.4 – DOB update

Update the test user's DateOfBirth.

Expected: Username is regenerated using the existing phone and updated birth year.

### Test 3.5 – Mirth integration

Send a test patient import through Mirth.

Verify:

- Existing user is identified correctly.
- Username is recalculated if necessary.
- New user is created correctly when no match exists.
- Patient report is inserted or updated correctly.

### Test 3.6 – ORM integration

Create or update a test patient through ORM.

Verify:

- User lookup works using NRIC + DOB.
- Username generation works.
- Existing patient information is preserved according to the original business logic.

## 5. Phase 4 – End-User Verification

**Owner:** SMG / End Users  
**Duration:** 1 hour

Ask the end users to verify the following:

| No. | Verification | Expected Result |
| --- | --- | --- |
| 1 | Register a new patient through ORM | Username generated correctly |
| 2 | Import a patient through Mirth | User identified correctly |
| 3 | Import an existing patient | Username corrected if necessary |
| 4 | Open patient details in Web UI | Patient information displayed correctly |
| 5 | Access patient reports | Reports available correctly |
| 6 | Login using the generated username | Login works successfully |

Collect feedback and record any issues.

**Checkpoint:** Obtain confirmation from the SMG team before closing the deployment.

## 6. Monitoring After Deployment

**Owner:** Backend / DevOps

Monitor:

- ORM import failures.
- Mirth import failures.
- SQL Server errors.
- Duplicate patient records.
- Username generation issues.
- User login failures.
- Patient report insertion/update failures.

### Check for duplicate usernames

```sql
SELECT
    UserName,
    COUNT(*) AS Total
FROM dbo.tblUsers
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

Review any duplicates before deciding whether corrective action is needed.

## 7. Rollback Procedure

**Owner:** Backend Engineering / DevOps

If the deployment causes critical issues:

### Step 7.1 – Stop incoming imports

Temporarily pause ORM and Mirth imports to prevent additional inconsistent records.

### Step 7.2 – Disable the trigger

```sql
DISABLE TRIGGER dbo.trg_tblUsers_AutoGenerateUserName
ON dbo.tblUsers;
```

### Step 7.3 – Restore previous stored procedures

Restore the previous versions of:

- `SP_Import_Data_From_ORM`
- `SP_Import_Data_From_Mirth`

### Step 7.4 – Assess affected user records

Identify records with incorrect usernames and determine whether they need correction.

### Step 7.5 – Database restoration

Only restore the full database backup if necessary and after assessing all data changes since backup time.

### Step 7.6 – Verify original workflows

Test ORM, Mirth, patient reports, and user login.

### Step 7.7 – Resume imports

Resume integrations after approval from the technical team.

## 8. Deployment Sign-off

| Responsibility | Owner | Status |
| --- | --- | --- |
| Database backup verified | DevOps | Pending |
| Trigger deployed | Backend | Pending |
| ORM procedure deployed | Backend | Pending |
| Mirth procedure deployed | Backend | Pending |
| Technical tests passed | Backend | Pending |
| ORM verification completed | SMG Team | Pending |
| Mirth verification completed | SMG Team | Pending |
| Web UI verification completed | SMG Team | Pending |
| Deployment approved | Project / Product Owner | Pending |

---

## 9. Important Deployment Notes

1. The trigger extracts numeric characters from the first 20 phone-number positions. Confirm this is sufficient for production phone formats.
2. The current trigger does not remove country codes; it only extracts digits.
3. If Phone is NULL or contains no digits, the trigger leaves the existing username unchanged.
4. Check for duplicate NRIC + DOB records before deployment because the stored procedures use `TOP 1`.
5. The trigger recalculates the username when Phone or DateOfBirth is included in an UPDATE statement, even if the value remains unchanged.
6. Do not run a bulk username update during deployment unless separately approved and tested.
7. The 30-minute engineering window assumes the updated SQL scripts have already been reviewed and tested in a non-production environment.

**Deployment completion:** The change is complete when the database objects are deployed, ORM and Mirth integrations pass testing, and the SMG team confirms successful verification through the Web UI.
