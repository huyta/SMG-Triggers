# SMG – Username Generation & ORM Integration Deployment Plan

**Objective:** Deploy automatic username generation based on Phone + Year of Birth, and update the ORM import procedure to identify patients using NRIC + DateOfBirth.

**Estimated Total Duration: 2 Hours**

## Phase 1 – Database Backup (DevOps)

**Estimated Duration: 30 minutes**

Responsible: DevOps Team

1. Perform a full backup of the SMG production database.
2. Create a separate backup of `dbo.tblUsers`.
3. Verify backup completion and confirm the backup is accessible.
4. Inform the engineering team when the backup is ready.

**Deliverable:** Verified database backup and `tblUsers` backup.

## Phase 2 – Database Changes (Engineering Team)

**Estimated Duration: 30 minutes**

Responsible: Backend / Database Engineering Team

1. Update stored procedure `dbo.SP_Import_Data_From_ORM`:
   - Change patient lookup from UserName to NRIC + DateOfBirth.
   - Update the corresponding lookup after INSERT.
   - Update existing patient records using NRIC + DateOfBirth.
   - Preserve the existing business logic and other procedure behavior.

2. Create the new trigger `dbo.trg_tblUsers_AutoGenerateUserName`:
   - Automatically generate UserName when a user is inserted.
   - Regenerate UserName when Phone or DateOfBirth is updated.
   - Username format: sanitized Phone digits + four-digit birth year.
   - When DateOfBirth is NULL, use Phone digits only.
   - Handle NULL, empty and invalid phone values safely.
   - Support multi-row INSERT and UPDATE.
   - Prevent infinite trigger recursion.

3. Verify the stored procedure and trigger are deployed successfully.
4. Perform initial SQL-level verification.

**Deliverable:** Updated ORM stored procedure and active username-generation trigger.

## Phase 3 – End-user Verification (Users / Business Team)

**Estimated Duration: 1 Hour**

Responsible: End-users / Operation Team, with Engineering support

1. **ORM Integration**
   - Send a new patient record from ORM.
   - Verify that the patient is created successfully.
   - Verify that the generated username follows the Phone + Birth Year format.

2. **Existing Patient Update**
   - Send an ORM record for an existing patient using the same NRIC + DateOfBirth.
   - Verify that the existing patient is updated instead of creating a duplicate.
   - Verify that Phone changes generate the correct username.

3. **Web UI Verification**
   - Search for the patient in the Web UI.
   - Verify patient details, including FullName, NRIC, DateOfBirth and Phone.
   - Verify that the patient can be accessed using the generated username where applicable.
   - Update the patient's phone number through the Web UI and verify that the username is regenerated automatically.

4. **Final Verification**
   - Confirm that no duplicate patients are created.
   - Confirm that unrelated patient information remains unchanged.
   - Report any issues to the engineering team.

**Deliverable:** End-to-end verification completed and business team approval.

## Deployment Timeline

| Phase | Responsible Team | Duration |
| --- | --- | ---: |
| 1. Database Backup | DevOps | 30 minutes |
| 2. Database Changes | Engineering | 30 minutes |
| 3. End-user Verification | Operation / End-users + Engineering | 60 minutes |
| **Total** | | **2 Hours** |

## Deployment Coordination

- DevOps must confirm the backup is completed before engineering starts.
- Engineering must confirm both database changes are successfully deployed before end-user testing begins.
- End-users must complete the verification scenarios and report results.
- Engineering must remain available throughout verification to investigate and resolve issues.
- In case of a critical issue, stop further deployment activities and assess rollback using the prepared backup.

**Success Criteria:** ORM patient imports, existing patient updates, automatic username generation, and Web UI patient operations all work as expected without creating duplicate patient records or affecting existing business workflows.
