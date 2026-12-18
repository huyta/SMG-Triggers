# SMG Patient Account Credentials – Summary of Changes

**Branch:** `feat/patient-credentials-policy`  
**Database:** `SMG` (Microsoft SQL Server 2017+)  
**Target Table:** `dbo.tblUsers` (`UserRoleId = 2` Patient Accounts only)

---

## 1. Business Rules Implemented

### Scope
- All new username and password rules apply **strictly to Patient Accounts (`UserRoleId = 2`)**.
- Non-patient accounts (`UserRoleId <> 2`, such as admins, doctors, and staff) are never altered by the trigger, ORM/ORU imports, or the new patient password reset rule.

### Username Policy (Managed by Trigger `dbo.trg_tblUsers_AutoGenerateUserName`)
- **Format:** `<Sanitized Phone Digits><2-character lowercase name initials>`
  - **2 or more words in `FullName`:** 1st letter of word 1 + 1st letter of word 2 in lowercase (e.g., `Ice Milk Tea` + `98882233` → `98882233im`).
  - **1 word in `FullName`:** First 2 letters of the name in lowercase (e.g., `Madonna` + `98882233` → `98882233ma`).
  - **Formatting & delimiters:** Non-digit characters are stripped from `Phone` (up to 50 chars); punctuation and HL7 separators (space, `,`, `^`, `/`, `@`, tab/CR/LF) are normalized into single-space word boundaries (e.g., `Tan, Ah Kow` + `+65 9888-2233` → `6598882233ta`).
  - **Fallback safety:** If `Phone` contains no digits or `FullName` contains no English letters, `UserName` is left unchanged (preserving the fallback or existing username).

### Password Policy (Managed by Stored Procedures Only — Never by Trigger)
- **Format:** `Lsi@<dd><dd>` (where `<dd>` is the 2-digit day of `DateOfBirth`), encrypted via `dbo.fun_Password_EncriptionDecryption(...)` (e.g., DOB `01-02-1980` → `Lsi@0101`; DOB `15-08-1990` → `Lsi@1515`).
- **Where applied:**
  1. **New patient `INSERT`** in `dbo.SP_Import_Data_From_ORM` and `dbo.SP_Import_Data_From_Mirth`.
  2. **Explicit password reset** in `dbo.sp_ResetUserPassword` (when `UserRoleId = 2`; non-patient accounts keep their existing `yyyyMMdd` reset format).
- **Where NOT applied:** `dbo.trg_tblUsers_AutoGenerateUserName` **never reads or updates `Password`**, ensuring custom patient portal passwords are never overwritten on routine updates or repeat HL7 imports.

---

## 2. File-by-File Changes

### Primary Production SQL & Mirth Scripts

| File | Summary of Changes |
|---|---|
| `00.1.ALTER_SP_Import_Data_From_ORM.sql` | Updated `dbo.SP_Import_Data_From_ORM` to look up patients by `NRIC + DateOfBirth` (`UserRoleId = 2`), set encrypted `Lsi@<dd><dd>` password on `INSERT`, use locale-safe `CONVERT(DATE, @DateOfBirth)`, preserve existing `Phone` when incoming `@Phone` is blank/NULL, and update by `WHERE UserId = @UserId`. Added `USE [SMG]`, `SET ANSI_NULLS ON`, `SET QUOTED_IDENTIFIER ON`, and `GO` headers. |
| `00.2.TRIGGER.sql` | Created/updated `dbo.trg_tblUsers_AutoGenerateUserName` (`AFTER INSERT, UPDATE` on `dbo.tblUsers`) for `UserRoleId = 2` to generate `<PhoneDigits><Initials>` usernames only (never modifying `Password`). Includes empty-row guard, `TRIGGER_NESTLEVEL(@@PROCID) > 1` recursion guard, `UPDATE(Phone) OR UPDATE(FullName) OR UPDATE(UserRoleId)` column guard, and binary case-sensitive (`Latin1_General_BIN2`) no-op avoidance. |
| `00.3.ALTER_SP_Import_Data_From_Mirth.sql` & `ORU/ALTER_SP_Import_Data_From_Mirth.sql` | Updated `dbo.SP_Import_Data_From_Mirth` (both files kept byte-for-byte identical) to accept `@Phone` (11th parameter), match existing patients by `NRIC + DateOfBirth` (`UserRoleId = 2`), set encrypted `Lsi@<dd><dd>` password on `INSERT`, and update existing patient `Phone` (preserving existing when blank), `DateOfBirth`, `FullName`, and `Gender` while preserving `tblPatientReports` insert/update logic. |
| `00.4.ALTER_sp_ResetUserPassword.sql` | Added updated `dbo.sp_ResetUserPassword` so Patient Accounts (`UserRoleId = 2`) reset to encrypted `Lsi@<dd><dd>` while non-patient accounts (`UserRoleId <> 2`) retain existing `CONVERT(VARCHAR(8), DateOfBirth, 112)` (`yyyyMMdd`) reset behavior and original rowcount return semantics. |
| `00.5.ALTER_sp_ChangeUserPasswordWithOtherDetails.sql` | Fixed first-login change password + change phone. Updating `Phone` fires the trigger, which renames a patient's `UserName`; the SP's result `SELECT` filtered on the old `@UserName`, so it returned no rows and the app reported failure even though the password and phone were saved. The SP now captures the updated `UserId` (`OUTPUT ... INTO @UpdatedUsers`) and returns the row by `UserId`, including the new `UserName`. Parameters and result columns are unchanged. Backup: `00.BK.[dbo].[sp_ChangeUserPasswordWithOtherDetails].sql`. |
| `SMG_DB.js` & `ORU/SMG_DB.js` | Updated Mirth Connect Database Writer script (both files kept byte-for-byte identical) to pass `$('Phone')` as the 11th parameter (`EXEC SP_Import_Data_From_Mirth ?,?,?,?,?,?,?,?,?,?,?`) and removed `logger.info(params)` to avoid logging patient PII/report text. |
| `00.TEST.sql` | Added batch-separated `tblUsers` backup snippet (using `sp_executesql` to avoid compile-time `Msg 2714`), trigger status check, and rolled-back smoke tests covering multi-word/single-word/formatted/no-digit patient inserts, non-patient account isolation, `Phone`+`FullName`+`DOB` update password preservation, end-to-end `SP_Import_Data_From_ORM` insert, and `sp_ResetUserPassword` for both patient and staff roles. |

### Supporting Scripts, Backups & Documentation

| File | Summary of Changes |
|---|---|
| `NotTested/01_investigation.sql`, `02_deploy_trigger.sql`, `03_tests.sql` | Aligned pre-flight investigation, alternative trigger deployment, and automated rolled-back test suite with the `<PhoneDigits><Initials>` username-only trigger rule (`UserRoleId = 2`). |
| `README.md` | Documented final credential rules, fixed misaligned columns in the examples table, and listed all production scripts including `00.4.ALTER_sp_ResetUserPassword.sql`. |
| `SMG_Plan.md` | Updated 2-hour deployment plan to include ORM, ORU/Mirth (plus HL7 `PID.13` transformer reminder), username-only trigger, and `sp_ResetUserPassword`. |
| `SMG Username Migration – Deployment Runbook.md` & `SMG_tblUsers_Username_Production_Runbook.md` | Updated step-by-step deployment, pre-flight collision/duplicate queries, verification checks, and rollback instructions (including warning notes on `00.BK.[dbo].[SP_Import_Data_From_ORM].sql`). |
| `00.BK.*` & `ORU/OLD/*` | Historical production backups preserved untouched (`00.BK.[dbo].[SP_Import_Data_From_ORM].sql`, `00.BK.[dbo].[SP_Import_Data_From_Mirth].sql`, `00.BK.[dbo].[sp_ResetUserPassword] .sql`, `ORU/OLD/`). |

---

## 3. MSSQL Compatibility & Safety Fixes Applied

1. **Removed XML `.value()` calls (`Msg 1934` prevention):** Replaced `(SELECT ... FOR XML PATH(''), TYPE).value(...)` with plain `CONVERT(VARCHAR(...), (SELECT ... FOR XML PATH('')))` in the trigger and preview queries. Because emitted characters are strictly `[0-9]` or `[a-z_]`, XML escaping cannot occur, and removing `.value()` prevents runtime `SET` option failures (`QUOTED_IDENTIFIER` / `ARITHABORT`) across legacy drivers (jTDS, `sqlcmd`, ODBC).
2. **Eliminated locale-dependent date string conversion (`Msg 242` / day-month swap prevention):** Replaced `CONVERT(VARCHAR(10), @DateOfBirth, 101)` (`MM/dd/yyyy`) in `SP_Import_Data_From_ORM` with `CONVERT(DATE, @DateOfBirth)`, preventing failures or silent day/month swaps on `dmy` SQL Server sessions.
3. **Flattened correlated `CROSS APPLY` blocks (`Msg 4104` prevention):** Unnested the derived table inside `00.2.TRIGGER.sql` into sequential `CROSS APPLY` steps and switched `ASCII(...)` to `UNICODE(...)` for safe `VARCHAR`/`NVARCHAR` handling.
4. **Scoped SP lookups to `UserRoleId = 2`:** Prevented ORM and ORU/Mirth imports from accidentally matching or overwriting a staff/doctor/admin user who happens to share an `NRIC + DateOfBirth`.
5. **Preserved ADO.NET `ExecuteNonQuery()` rowcount in `sp_ResetUserPassword`:** Kept `SET NOCOUNT` off in `00.4.ALTER_sp_ResetUserPassword.sql` so application code checking `rowsAffected > 0` continues to work.
6. **Fixed compile-time `Msg 2714` in `00.TEST.sql`:** Added `GO` batch separators and dynamic SQL around `SELECT * INTO dbo.tblUsers_Backup_20261211` so re-running `00.TEST.sql` after taking the backup does not fail at compile time.

---

## 4. Pre-Production Checklist

- [ ] **Mirth Connect HL7 Transformer:** Confirm `PID.13` is mapped to `channelMap.put('Phone', ...)` in the ORU channel transformer so `$('Phone')` is populated for `SMG_DB.js`.
- [ ] **Pre-flight SQL checks:** Run the duplicate `NRIC + DateOfBirth` and predicted `UserName` collision queries in `SMG_tblUsers_Username_Production_Runbook.md` (Sections 4.5 & 4.6).
- [ ] **Business communication:** Confirm stakeholders are aware that existing patients' `UserName` will update to `<PhoneDigits><Initials>` the next time their record is updated by ORM, ORU/Mirth, or the Web UI (while their existing password remains unchanged unless reset via `sp_ResetUserPassword`).
- [ ] **Staging smoke test:** Deploy `00.1`, `00.3`, `00.4`, and `00.2` on staging/UAT and execute Section 3 of `00.TEST.sql` to confirm all checks return `PASS`.
