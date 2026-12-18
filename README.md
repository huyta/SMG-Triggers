# SMG.dbo.tblUsers – Patient Account Credentials Generation & HL7 (ORM / ORU) Integration

## Patient Account Credential Rules (`UserRoleId = 2`)

- **Scope:** Applies **only** to patient accounts (`UserRoleId = 2`). Non-patient accounts (admins, doctors, staff) are never modified by the trigger.
- **Username:** `<Patient Contact Number (digits only)><First 2 initials of name as per NRIC in lowercase>`
  - If the patient name has **2 or more words**, take the **first letter of word 1 + first letter of word 2** (lowercase).
  - If the patient name comprises **only 1 word**, take the **first 2 characters** of the name (lowercase).
  - If `Phone` has no digits or `FullName` has no letters, the existing/fallback `UserName` is preserved.
- **Password:** `Lsi@<Day of DOB in dd format><Day of DOB in dd format>` (encrypted via `dbo.fun_Password_EncriptionDecryption(...)`).
  - Set on new patient `INSERT` by the ORM and ORU/Mirth stored procedures (`SP_Import_Data_From_ORM`, `SP_Import_Data_From_Mirth`), and on explicit password reset via `dbo.sp_ResetUserPassword` (`UserRoleId = 2` only).
  - **Not modified by the trigger:** existing/custom patient passwords are never overwritten on `UPDATE` or direct table edits.

### Examples

| Name (`FullName`) | Contact (`Phone`) | DOB (`dd-MM-yyyy`) | Generated `UserName` | Plaintext `Password` (before encryption) |
|---|---|---|---|---|
| `Ice Milk Tea` | `98882233` | `01-02-1980` | `98882233im` | `Lsi@0101` |
| `Ice Milk Tea` | `+65 9888-2233` | `01-02-1980` | `6598882233im` | `Lsi@0101` |
| `Madonna` (1 word) | `98882233` | `15-08-1990` | `98882233ma` | `Lsi@1515` |
| `Tan, Ah Kow` | `81234567` | `09-11-1975` | `81234567ta` | `Lsi@0909` |
| `Ice Milk Tea` | `NULL` / empty / `ABC-XYZ` (no digits) | `01-02-1980` | Fallback / unchanged | `Lsi@0101` (on insert) |

---

## Primary Production Files

| # | File | Purpose |
|---|---|---|
| 1 | `00.1.ALTER_SP_Import_Data_From_ORM.sql` | Updates `dbo.SP_Import_Data_From_ORM` to look up patients by `NRIC + DateOfBirth`, preserve existing `Phone` when incoming `@Phone` is blank, and encrypt `Lsi@<dd><dd>` passwords on insert. |
| 2 | `00.2.TRIGGER.sql` | Creates/updates `dbo.trg_tblUsers_AutoGenerateUserName` on `dbo.tblUsers` (`UserRoleId = 2` only) to generate `<PhoneDigits><Initials>` usernames (does not modify `Password`). |
| 3 | `00.3.ALTER_SP_Import_Data_From_Mirth.sql` | Updates `dbo.SP_Import_Data_From_Mirth` (synced with `ORU/ALTER_SP_Import_Data_From_Mirth.sql`) to accept `@Phone`, look up patients by `NRIC + DateOfBirth`, and encrypt `Lsi@<dd><dd>` passwords on insert. |
| 4 | `00.4.ALTER_sp_ResetUserPassword.sql` | Updates `dbo.sp_ResetUserPassword` to reset Patient Accounts (`UserRoleId = 2`) to `Lsi@<dd><dd>` while preserving existing `yyyyMMdd` reset behavior for non-patient accounts. |
| 4a | `00.5.ALTER_sp_ChangeUserPasswordWithOtherDetails.sql` | Fixes first-login "change password + change phone": the SP now reads its result by `UserId`, so it returns the row (with the trigger-regenerated `UserName`) instead of an empty result. |
| 5 | `SMG_DB.js` / `ORU/SMG_DB.js` | Mirth Connect database writer script passing all 11 parameters (including `Phone`) to `SP_Import_Data_From_Mirth`. |
| 6 | `00.TEST.sql` | Table backup snippet, trigger status check, and rolled-back smoke tests covering multi-word names (`Ice Milk Tea` -> `98882233im` / `Lsi@0101`), single-word names, non-patient roles, password never touched by the trigger, end-to-end ORM SP insert, and `sp_ResetUserPassword`. |
| 7 | `SMG_Plan.md` | High-level 2-hour deployment plan across DevOps, Engineering, and End-user verification. |
| 8 | `SMG Username Migration – Deployment Runbook.md` | Step-by-step deployment, technical verification, monitoring, and rollback runbook. |
| 9 | `SMG_tblUsers_Username_Production_Runbook.md` | Detailed DBA / production runbook with pre-flight checks, collision queries, object scripts, and rollback procedures. |

> Historical production backups are preserved untouched in `00.BK.[dbo].[SP_Import_Data_From_ORM].sql`, `00.BK.[dbo].[SP_Import_Data_From_Mirth].sql`, `00.BK.[dbo].[sp_ResetUserPassword] .sql`, and `ORU/OLD/`.
