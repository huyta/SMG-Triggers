# SMG – Username Generation, ORM & ORU Integration Deployment Plan

**Objective:** Deploy automatic username generation based on Phone + Year of Birth, and update both ORM and ORU (Mirth Connect) import procedures to identify patients using NRIC + DateOfBirth.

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

- Change patient lookup from UserName to NRIC + DateOfBirth.
- Update the corresponding lookup after INSERT.
- Update existing patient records using NRIC + DateOfBirth.
- Preserve the existing business logic and other procedure behavior.

### 2. Update ORU Stored Procedure – `dbo.SP_Import_Data_From_Mirth`

- Add the `@Phone` parameter to receive the patient's phone number from Mirth Connect.
- Change patient lookup from UserName to NRIC + DateOfBirth.
- Update the corresponding lookup after INSERT using NRIC + DateOfBirth.
- Update existing patient information:
  - Phone: Update only when incoming Phone is not NULL, empty, or whitespace. Otherwise, preserve the existing phone number.
  - DateOfBirth: Update using the incoming value.
  - FullName: Update using the incoming patient name.
  - Gender: Update using the incoming value.
- Set `UpdatedBy = 222` and `UpdatedDateTime = GETDATE()` for existing user updates.
- Allow the username trigger to automatically regenerate UserName when Phone or DateOfBirth is updated.
- Preserve existing password generation, patient report duplicate checking, and report insert/update logic.
- Update the Mirth Connect caller to pass the additional `@Phone` parameter.

### 3. Create Username Generation Trigger – `dbo.trg_tblUsers_AutoGenerateUserName`

- Automatically generate UserName when a user is inserted.
- Regenerate UserName when Phone or DateOfBirth is included in an UPDATE statement.
- Username format: sanitized Phone digits + four-digit birth year.
- When DateOfBirth is NULL, use Phone digits only.
- Handle NULL, empty, and invalid phone values safely.
- Support multi-row INSERT and UPDATE.
- Prevent unnecessary username updates and infinite trigger recursion.

### 4. Deployment Verification

- Verify both stored procedures are deployed successfully.
- Verify the trigger exists and is enabled.
- Verify the Mirth Connect caller passes all 11 parameters correctly.
- Perform initial SQL-level verification for new and existing users.

**Deliverable:** Updated ORM and ORU stored procedures, updated Mirth caller, and active username-generation trigger.

## Phase 3 – End-user Verification (Users / Business Team)

**Estimated Duration: 1 Hour**

**Responsible:** End-users / Operation Team, with Engineering support.

### 1. ORM Integration

- Send a new patient record from ORM.
- Verify that the patient is created successfully.
- Verify that the generated username follows the Phone + Birth Year format.

### 2. ORU / Mirth Integration

- Send a new patient record through Mirth Connect.
- Verify that the patient is created successfully.
- Verify that the phone number is received and stored correctly.
- Verify that the generated username follows the Phone + Birth Year format.
- Send an existing patient record using the same NRIC + DateOfBirth.
- Verify that the existing patient is updated instead of creating a duplicate.
- Verify that Phone, FullName, Gender, and DateOfBirth are updated correctly.
- Verify that an incoming NULL, empty, or whitespace Phone does not overwrite the existing phone number.
- Verify that the username is regenerated correctly when Phone or DateOfBirth changes.
- Verify that patient reports are inserted or updated correctly.

### 3. Existing Patient Update

- Send an ORM record for an existing patient using the same NRIC + DateOfBirth.
- Verify that the existing patient is updated instead of creating a duplicate.
- Verify that Phone changes generate the correct username.

### 4. Web UI Verification

- Search for the patient in the Web UI.
- Verify patient details, including FullName, NRIC, DateOfBirth, Gender, and Phone.
- Verify that the patient can be accessed using the generated username where applicable.
- Update the patient's phone number through the Web UI and verify that the username is regenerated automatically.

### 5. Final Verification

- Confirm that no duplicate patients are created.
- Confirm that unrelated patient information remains unchanged.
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
- Engineering must verify that the Mirth Connect caller is compatible with the updated ORU procedure.
- End-users must complete the ORM, ORU/Mirth, and Web UI verification scenarios and report results.
- Engineering must remain available throughout verification to investigate and resolve issues.
- In case of a critical issue, stop further deployment activities and assess rollback using the prepared backup.

## Success Criteria

- ORM patient imports work correctly.
- ORU/Mirth patient imports work correctly.
- Existing patients are identified using NRIC + DateOfBirth.
- Existing patient Phone, FullName, Gender, and DateOfBirth are updated correctly through ORU.
- NULL or empty incoming phone numbers do not overwrite existing phone numbers.
- Automatic username generation works for new and existing users.
- Mirth Connect successfully passes the additional Phone parameter.
- Patient reports are inserted and updated correctly.
- Web UI patient operations work as expected.
- No unexpected duplicate patient records are created.
- Existing business workflows remain unaffected.
