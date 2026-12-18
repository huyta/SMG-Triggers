# SMG – Patient Credential Generation, ORM & ORU Integration Deployment Plan

**Objective:** Deploy automatic patient account (`UserRoleId = 2`) credential generation — **Username** (`<Contact Number><First 2 lowercase initials of Name as per NRIC>`, or first 2 characters for single-word names) and **Password** (`Lsi@<dd><dd>` from Day of DOB) — and update both ORM and ORU (Mirth Connect) import procedures to identify patients using `NRIC + DateOfBirth`.

**Example Credentials:**
- **Name:** `Ice Milk Tea` (single-word example: `Madonna` → `ma`)
- **Contact:** `98882233`
- **DOB:** `01-02-1980` (`dd-MM-yyyy`, Day = `01`)
- **Generated Username:** `98882233im`
- **Generated Password:** `Lsi@0101` (stored encrypted via `dbo.fun_Password_EncriptionDecryption`)

**Estimated Total Duration: 2 Hours**

## Phase 1 – Database Backup (DevOps)

**Estimated Duration: 30 minutes**

**Responsible:** DevOps Team

1. Perform a full backup of the SMG production database.
2. Create a separate backup of `dbo.tblUsers`.
3. Verify backup completion and confirm the backups are accessible.
4. Inform the engineering team when the backups are ready.

**Deliverable:** Verified database backup and `tblUsers` backup.

## Phase 2 – Database Changes (Engineering Team)

**Estimated Duration: 30 minutes**

**Responsible:** Backend / Database Engineering Team

### 1. Update ORM Stored Procedure – `dbo.SP_Import_Data_From_ORM`

- Change patient lookup from `UserName` to `NRIC + DateOfBirth`.
- Update the corresponding lookup after `INSERT`.
- Update default patient password generation on `INSERT` to `Lsi@<dd><dd>` encrypted via `dbo.fun_Password_EncriptionDecryption`.
- Update existing patient records using `NRIC + DateOfBirth`, preserving existing `Phone` when incoming `@Phone` is NULL, empty, or whitespace.
- Preserve existing business logic and other procedure behavior.

### 2. Update ORU Stored Procedure – `dbo.SP_Import_Data_From_Mirth`

- Add the `@Phone` parameter to receive the patient's phone number from Mirth Connect.
- Change patient lookup from `UserName` to `NRIC + DateOfBirth`.
- Update the corresponding lookup after `INSERT` using `NRIC + DateOfBirth`.
- Update default patient password generation on `INSERT` to `Lsi@<dd><dd>` encrypted via `dbo.fun_Password_EncriptionDecryption`.
- Update existing patient information:
  - `Phone`: Update only when incoming `Phone` is not NULL, empty, or whitespace. Otherwise, preserve the existing phone number.
  - `DateOfBirth`: Update using the incoming value.
  - `FullName`: Update using the incoming patient name (`dbo.fn_InitCap(@PatientName)`).
  - `Gender`: Update using the incoming value.
- Set `UpdatedBy = 222` and `UpdatedDateTime = GETDATE()` for existing user updates.
- Allow the trigger to automatically regenerate `UserName` when `Phone` or `FullName` is updated (the trigger does not modify `Password`, so existing patient passwords are always preserved).
- Preserve existing patient report duplicate checking and report insert/update logic.
- Update the Mirth Connect caller (`SMG_DB.js`) to pass the additional `@Phone` parameter, and ensure the Mirth HL7 Transformer maps `PID.13` into `channelMap.put('Phone', ...)`.

### 3. Create Patient Username Trigger – `dbo.trg_tblUsers_AutoGenerateUserName`

- Scope strictly to **Patient Accounts** (`UserRoleId = 2`); non-patient roles (admins, doctors, staff) are never modified.
- Automatically generate `UserName` when a patient user is inserted, or when `Phone`, `FullName`, or `UserRoleId` is updated:
  - Username format: sanitized `Phone` digits + first 2 lowercase initials of `FullName` (or first 2 lowercase characters if `FullName` is a single word).
  - Leave `UserName` unchanged if `Phone` contains no digits or `FullName` contains no letters.
- Do **not** modify `Password` inside the trigger (initial encrypted `Lsi@<dd><dd>` passwords are set on `INSERT` by `SP_Import_Data_From_ORM` and `SP_Import_Data_From_Mirth`).
- Support multi-row `INSERT` and `UPDATE`.
- Prevent unnecessary updates (using binary case-sensitive comparison) and prevent infinite trigger recursion.

### 4. Update Password Reset Stored Procedure – `dbo.sp_ResetUserPassword`

- Reset Patient Accounts (`UserRoleId = 2`) to `Lsi@<dd><dd>` encrypted via `dbo.fun_Password_EncriptionDecryption`.
- Preserve existing `yyyyMMdd` (`CONVERT(VARCHAR(8), DateOfBirth, 112)`) password reset behavior and rowcount return semantics for non-patient accounts (`UserRoleId <> 2`).

### 5. Deployment Verification

- Verify all three stored procedures (`SP_Import_Data_From_ORM`, `SP_Import_Data_From_Mirth`, `sp_ResetUserPassword`) are deployed successfully.
- Verify the trigger exists and is enabled.
- Verify the Mirth Connect caller passes all 11 parameters correctly.
- Perform initial SQL-level verification for multi-word names, single-word names, non-patient roles, password reset, and existing users.

**Deliverable:** Updated ORM, ORU, and password reset stored procedures, updated Mirth caller, and active patient username trigger.

## Phase 3 – End-user Verification (Users / Business Team)

**Estimated Duration: 1 Hour**

**Responsible:** End-users / Operation Team, with Engineering support.

### 1. ORM Integration

- Send a new patient record from ORM (e.g., multi-word name and single-word name).
- Verify that the patient is created successfully (`UserRoleId = 2`).
- Verify that the generated username follows `<Contact><2-char lowercase initials>` (or first 2 chars for 1-word name) and login succeeds with password `Lsi@<dd><dd>`.

### 2. ORU / Mirth Integration

- Send a new patient record through Mirth Connect.
- Verify that the patient is created successfully and phone number is stored.
- Verify that the generated username follows `<Contact><Initials>` and password follows `Lsi@<dd><dd>`.
- Send an existing patient record using the same `NRIC + DateOfBirth`.
- Verify that the existing patient is updated instead of creating a duplicate.
- Verify that `Phone`, `FullName`, `Gender`, and `DateOfBirth` are updated correctly.
- Verify that an incoming NULL, empty, or whitespace `Phone` does not overwrite the existing phone number.
- Verify that `UserName` is regenerated correctly when `Phone` or `FullName` changes, and that the patient's existing password is never changed for existing patients.
- Verify that patient reports are inserted or updated correctly.

### 3. Existing Patient Update

- Send an ORM record for an existing patient using the same `NRIC + DateOfBirth`.
- Verify that the existing patient is updated instead of creating a duplicate.
- Verify that `Phone` or `FullName` changes generate the correct `<Contact><Initials>` username.

### 4. Web UI Verification

- Search for the patient in the Web UI.
- Verify patient details, including `FullName`, `NRIC`, `DateOfBirth`, `Gender`, and `Phone`.
- Verify patient portal login using generated `UserName` (`<Contact><Initials>`) and `Password` (`Lsi@<dd><dd>`).
- Update the patient's phone number or name through the Web UI and verify that `UserName` is regenerated automatically.
- Verify that editing a staff/doctor/admin account (`UserRoleId <> 2`) does **not** alter their username or password.

### 5. Final Verification

- Confirm that no duplicate patients are created.
- Confirm that non-patient accounts and unrelated patient fields remain unchanged.
- Confirm that patient reports are available and correctly associated with the patient.
- Report any issues to the engineering team.

**Deliverable:** End-to-end ORM, ORU/Mirth, and Web UI verification completed and business team approval.

## Deployment Timeline

| Phase | Responsible Team | Duration |
| --- | --- | ---: |
| 1. Database Backup | DevOps | 30 minutes |
| 2. Database Changes | Engineering | 30 minutes |
| 3. End-user Verification | Operation / End-users + Engineering | 60 minutes |
| **Total** | | **2 Hours** |

## Deployment Coordination

- DevOps must confirm the backup is completed before engineering starts.
- Engineering must confirm both stored procedures and the trigger are successfully deployed before end-user testing begins.
- Engineering must verify that the Mirth Connect caller is compatible with the updated ORU procedure (11 parameters).
- End-users must complete the ORM, ORU/Mirth, and Web UI verification scenarios and report results.
- Engineering must remain available throughout verification to investigate and resolve issues.
- In case of a critical issue, stop further deployment activities and assess rollback using the prepared backup.

## Success Criteria

- ORM patient imports work correctly with `<Contact><Initials>` username and `Lsi@<dd><dd>` password.
- ORU/Mirth patient imports work correctly with `<Contact><Initials>` username and `Lsi@<dd><dd>` password.
- Non-patient accounts (`UserRoleId <> 2`) are unaffected.
- Existing patients are identified using `NRIC + DateOfBirth`.
- Existing patient `Phone`, `FullName`, `Gender`, and `DateOfBirth` are updated correctly through ORU.
- NULL or empty incoming phone numbers do not overwrite existing phone numbers.
- Automatic username generation works for multi-word and single-word patient names.
- Mirth Connect successfully passes the additional `Phone` parameter.
- Patient reports are inserted and updated correctly.
- Web UI patient operations and patient portal login work as expected.
- No unexpected duplicate patient records are created.
