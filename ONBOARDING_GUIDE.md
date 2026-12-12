# Developer Onboarding Guide: SMG Patient Account Credentials & HL7 Integration

Welcome! If you are new to this repository or the SMG system, this guide walks you through **how the system worked before**, **what business changes were requested**, and **how our SQL Server & Mirth Connect solution is designed and implemented**.

---

## 1. Background & Current Situation (Before This Change)

### What is SMG?
**SMG** is a healthcare Patient Portal backed by a Microsoft SQL Server database (`SMG`). Patients log into the portal to view their radiology/imaging reports and DICOM images. User accounts (patients, doctors, admins, and staff) are all stored in a single table: `dbo.tblUsers` (where **`UserRoleId = 2`** identifies **Patient Accounts**).

### How Patient Accounts Enter the System
Patient records and reports arrive from three main entry points:

1. **HL7 ORM (Order Messages) → `dbo.SP_Import_Data_From_ORM`**
   - Triggered when an imaging order/appointment is registered.
   - Creates or updates the patient record in `dbo.tblUsers` (usually includes `@Phone`).
2. **HL7 ORU (Observation/Report Messages) → Mirth Connect (`SMG_DB.js`) → `dbo.SP_Import_Data_From_Mirth`**
   - Triggered when a signed radiology report arrives through Mirth Connect.
   - Creates the patient in `dbo.tblUsers` (if missing) and inserts/updates the report in `dbo.tblPatientReports`.
3. **Web Portal / Admin UI → `dbo.tblUsers` & `dbo.sp_ResetUserPassword`**
   - Patients log in and may change their password; staff/admins can view/edit patient details or click "Reset Password" (which calls `dbo.sp_ResetUserPassword`).

### How Legacy Credentials Worked (and Why They Were Problematic)

| Aspect | Legacy Behavior | Problem / Limitation |
|---|---|---|
| **Legacy Username** | `<Last 4 chars of NRIC><DOB as ddMMyyyy>` (e.g., `901A01021980`) | Hard to remember and tied to NRIC characters. |
| **Legacy Password** | `<DOB as yyyyMMdd>` (e.g., `19800201`), encrypted via `dbo.fun_Password_EncriptionDecryption` | Weak default format; `sp_ResetUserPassword`, ORM, and ORU all hardcoded `yyyyMMdd`. |
| **Patient Lookup in SPs** | `SELECT TOP 1 @UserId = UserId FROM tblUsers WHERE UserName = @UserName` | **Critical coupling:** Because stored procedures searched by `UserName`, changing the username rule (or changing a patient's phone number/name) would cause lookups to fail and create **duplicate patient accounts**! |
| **Phone in Mirth (ORU)** | `SP_Import_Data_From_Mirth` only accepted 10 parameters (no `@Phone`) and never updated existing users | Patients created via ORU had no phone number stored, making phone-based usernames impossible. |
| **Direct Table Edits** | No trigger existed on `dbo.tblUsers` | Editing a patient's `Phone` or `FullName` in the Web UI would leave their `UserName` stale. |

---

## 2. The Requested Changes

The business requested a new credential standard **strictly for Patient Accounts (`UserRoleId = 2`)**:

1. **Scope:**
   - **Patient Account-Related only (`UserRoleId = 2`)**.
   - Non-patient accounts (`UserRoleId <> 2`, such as admins, doctors, and staff) must **not** be affected.
2. **Username Rule:**
   - Format: `<Patient Contact Number (digits only)><First 2 initials of name as per NRIC in lowercase>`
   - **2 or more words:** Take the **1st letter of word 1 + 1st letter of word 2** (lowercase).
   - **1 word only:** Take the **first 2 characters** of the name (lowercase).
   - If `Phone` has no digits or `FullName` has no letters, keep the existing/fallback username.
3. **Password Rule:**
   - Format: `Lsi@<Day of DOB in dd format><Day of DOB in dd format>` (stored encrypted via `dbo.fun_Password_EncriptionDecryption`).

### Concrete Examples

| Patient Name (`FullName`) | Contact (`Phone`) | DOB (`dd-MM-yyyy`) | Generated `UserName` | Plaintext `Password` (before encryption) |
|---|---|---|---|---|
| `Ice Milk Tea` (3 words) | `98882233` | `01-02-1980` | **`98882233im`** | **`Lsi@0101`** |
| `Ice Milk Tea` (formatted phone) | `+65 9888-2233` | `01-02-1980` | **`6598882233im`** | **`Lsi@0101`** |
| `Madonna` (1 word) | `98882233` | `15-08-1990` | **`98882233ma`** | **`Lsi@1515`** |
| `Tan, Ah Kow` (comma / HL7 delimiters) | `81234567` | `09-11-1975` | **`81234567ta`** | **`Lsi@0909`** |
| `Ice Milk Tea` (missing/non-digit phone) | `NULL` / `ABC-XYZ` | `01-02-1980` | Fallback / existing preserved | **`Lsi@0101`** (on insert) |
| Staff / Doctor / Admin (`UserRoleId <> 2`) | Any | Any | **Untouched** | **Untouched** (resets stay `yyyyMMdd`) |

---

## 3. How the Solution Is Implemented

### High-Level Architecture

```mermaid
flowchart TD
    ORM["HL7 ORM Feed"] -->|"Calls"| SP_ORM["00.1: dbo.SP_Import_Data_From_ORM"]
    ORU["HL7 ORU Feed (Mirth Connect)"] -->|"PID.13 -> Phone + SMG_DB.js (11 params)"| SP_MIRTH["00.3: dbo.SP_Import_Data_From_Mirth"]
    UI_RESET["Web Portal: Reset Password"] -->|"Calls"| SP_RESET["00.4: dbo.sp_ResetUserPassword"]
    UI_EDIT["Web Portal: Edit Patient Phone / Name"] -->|"UPDATE"| TBL["dbo.tblUsers"]

    SP_ORM -->|"Lookup by NRIC + DOB (UserRoleId=2)<br/>INSERT sets Password = enc(Lsi@dddd)"| TBL
    SP_MIRTH -->|"Lookup by NRIC + DOB (UserRoleId=2)<br/>INSERT sets Password = enc(Lsi@dddd)"| TBL
    SP_RESET -->|"UserRoleId=2 -> enc(Lsi@dddd)<br/>UserRoleId<>2 -> enc(yyyyMMdd)"| TBL

    TBL -->|"AFTER INSERT, UPDATE"| TRG["00.2: dbo.trg_tblUsers_AutoGenerateUserName"]
    TRG -->|"UserRoleId=2 ONLY:<br/>Updates UserName = PhoneDigits + Initials<br/>(NEVER touches Password)"| TBL
```

### Core Architectural Decision: Why `UserName` Is in a Trigger, While `Password` Is in Stored Procedures

A key design question newcomers often ask is: *"Why doesn't the trigger generate both `UserName` and `Password`?"*

- **`UserName` belongs in the trigger (`dbo.trg_tblUsers_AutoGenerateUserName`):**
  - `UserName` is a **derived property** of `Phone` + `FullName` for patients (`UserRoleId = 2`).
  - Whether a patient is inserted by ORM, inserted/updated by Mirth ORU, or edited in the Web Portal UI, the trigger guarantees `UserName` always stays synchronized with `<PhoneDigits><Initials>`.
- **`Password` belongs in the stored procedures (`SP_Import_Data_From_ORM`, `SP_Import_Data_From_Mirth`, `sp_ResetUserPassword`) — NOT in the trigger:**
  - Patients can change their password in the Web Portal after their account is created.
  - If a trigger recalculated `Password` on `UPDATE`, routine HL7 imports or profile edits could accidentally overwrite a patient's custom password!
  - Therefore, `Lsi@<dd><dd>` is set **only** when creating a brand-new patient (`INSERT` in ORM/ORU SPs) or when explicitly resetting a patient's password (`sp_ResetUserPassword`). The trigger **never** reads or modifies `Password`.

---

### Component-by-Component Walkthrough

#### 1. Decoupling Patient Lookup (`00.1` ORM SP & `00.3` Mirth SP)
Previously, both SPs looked up existing users with `WHERE UserName = @UserName`. Because `UserName` now depends on `Phone` and `FullName` (which can change), both SPs were changed to identify patients by **`NRIC + DateOfBirth` + `UserRoleId = 2`**:

```sql
SELECT TOP 1 @UserId = UserId
FROM dbo.tblUsers
WHERE NRIC = @NRIC
  AND UserRoleId = 2
  AND DateOfBirth >= CONVERT(DATE, @DateOfBirth)
  AND DateOfBirth < DATEADD(DAY, 1, CONVERT(DATE, @DateOfBirth));
```
- **Why a date range (`>= Date` and `< Date + 1 day`)?** `DateOfBirth` is a `DATETIME` column; a half-open calendar-day range safely matches any time-of-day on that date while remaining index-friendly (SARGable).
- **Why `AND UserRoleId = 2`?** Prevents an HL7 patient import from ever matching or overwriting a staff/doctor account if a staff member is also a patient at the clinic.
- **Preserving `Phone` on blank updates:** Many HL7 updates arrive without a phone number (`''` or `NULL`). Both SPs use:
  ```sql
  Phone = CASE
              WHEN NULLIF(LTRIM(RTRIM(@Phone)), '') IS NOT NULL THEN @Phone
              ELSE Phone
          END
  ```
  so an empty incoming `@Phone` never wipes out a valid saved phone number.
- **Fallback `@UserName` on `INSERT`:** Because `tblUsers.UserName` is `NOT NULL` and the trigger is an `AFTER` trigger, the SP still supplies the legacy fallback `@UserName` during `INSERT`. Milliseconds later (inside the same transaction), the `AFTER INSERT` trigger overwrites it with `<PhoneDigits><Initials>` if `Phone` and `FullName` are valid, or leaves the fallback intact if `Phone` was blank.

#### 2. Mirth Connect Integration (`SMG_DB.js` & `00.3.ALTER_SP_Import_Data_From_Mirth.sql`)
- Added `@Phone AS VARCHAR(20) = ''` as the **11th parameter** to `dbo.SP_Import_Data_From_Mirth` (defaulted to `''` for backward compatibility).
- Updated `SMG_DB.js` to append `params.add($('Phone'))` and call `"EXEC SP_Import_Data_From_Mirth ?,?,?,?,?,?,?,?,?,?,?"` (11 `?` placeholders), and removed `logger.info(params)` so sensitive patient PII/reports aren't written to Mirth text logs.
- **Important Mirth Transformer dependency:** The Mirth ORU channel's HL7 Transformer must map `PID.13` into `channelMap.put('Phone', ...)` so `$('Phone')` is populated when `SMG_DB.js` runs.

#### 3. Patient Username Trigger (`00.2.TRIGGER.sql`)
When any `INSERT` or `UPDATE` occurs on `dbo.tblUsers`, `dbo.trg_tblUsers_AutoGenerateUserName` executes in 5 stages:

1. **Fast Exit Guards:**
   - Exits if `inserted` is empty (`0` rows affected).
   - Exits if `TRIGGER_NESTLEVEL(@@PROCID) > 1` (prevents the trigger's own `UPDATE` from recursively re-triggering itself).
   - Exits on `UPDATE` if none of `Phone`, `FullName`, or `UserRoleId` were targeted (`NOT (UPDATE(Phone) OR UPDATE(FullName) OR UPDATE(UserRoleId))`).
2. **Phone Digit Extraction (`CROSS APPLY p`):**
   - Uses an inline 1–50 tally table + `FOR XML PATH('')` to keep only ASCII digits `0`–`9` (`UNICODE(...) BETWEEN 48 AND 57`).
   - `'+65 9888-2233'` → `'6598882233'`.
3. **Name Cleaning & Whitespace Normalization (`CROSS APPLY rawName` & `nm`):**
   - Scans up to 250 characters of `FullName`: letters `A–Z`/`a–z` are lowercased; word delimiters (space, `,`, `^`, `/`, `@`, tab, CR, LF) become `'_'`; other punctuation/digits are stripped.
   - Replaces `'_'` with `' '` and uses the `' '` → `' !'` → remove `'! '` → remove `'!'` idiom to collapse multiple consecutive spaces into a single space, then trims leading/trailing spaces.
   - `'Tan,   Ah Kow'` → `'tan___ah_kow'` → `'tan ah kow'`.
4. **Initials Calculation (`CROSS APPLY parts` & `g`):**
   - If `NormalizedName` contains a space (`CHARINDEX(' ', ...) > 0`), takes `LEFT(NormalizedName, 1)` + the character right after the first space (`'ice milk tea'` → `'im'`).
   - Otherwise (1-word name), takes `LEFT(NormalizedName, 2)` (`'madonna'` → `'ma'`).
   - Combines `PhoneDigits + NameInitials` only when **both** are non-empty; otherwise outputs `NULL` so existing/fallback `UserName` is untouched.
5. **Scoped, Case-Sensitive Update:**
   - Filters `WHERE i.UserRoleId = 2 AND g.GeneratedUserName IS NOT NULL` and compares `ISNULL(u.UserName, '') COLLATE Latin1_General_BIN2 <> g.GeneratedUserName COLLATE Latin1_General_BIN2`.
   - Using binary collation (`Latin1_General_BIN2`) ensures `'98882233IM'` is corrected to lowercase `'98882233im'` even on a case-insensitive SQL Server database, while rows that already match incur zero writes.

#### 4. Password Reset Procedure (`00.4.ALTER_sp_ResetUserPassword.sql`)
- Uses `CASE WHEN u.[UserRoleId] = 2` to reset patients to encrypted `Lsi@<dd><dd>`, while keeping `CONVERT(VARCHAR(8), u.[DateOfBirth], 112)` (`yyyyMMdd`) for staff/doctors/admins (`UserRoleId <> 2`).
- Intentionally omits `SET NOCOUNT ON` so C# / ADO.NET callers checking `cmd.ExecuteNonQuery() > 0` still receive `1` row affected.

---

## 4. SQL Server Gotchas We Solved (Good to Know!)

If you maintain these scripts in the future, watch out for these SQL Server pitfalls that were deliberately engineered out:

1. **No XML `.value()` methods in triggers (`Msg 1934`):**
   - Using `(SELECT ... FOR XML PATH(''), TYPE).value('.', 'VARCHAR(50)')` requires strict session `SET` options (`QUOTED_IDENTIFIER ON`, `ARITHABORT`, etc.). Legacy clients or `sqlcmd` without `-I` can fail at runtime with `Msg 1934`. Plain `CONVERT(VARCHAR(50), (SELECT ... FOR XML PATH('')))` avoids XML methods completely and is safe here because `[0-9]` and `[a-z_]` contain no XML-escaped characters (`<`, `>`, `&`).
2. **No `CONVERT(VARCHAR(10), @DateOfBirth, 101)` (`Msg 242` / day-month swap):**
   - Style `101` formats dates as US `MM/dd/yyyy` strings. On British/Singapore (`dmy`) SQL Server logins, implicit conversion back to `DATETIME` crashes on days `13..31` or **silently swaps month and day** (turning `01-02-1980` into `02-01-1980` and generating `Lsi@0202` instead of `Lsi@0101`!). Always use `CONVERT(DATE, @DateOfBirth)`.
3. **Dynamic SQL for `SELECT ... INTO` in `00.TEST.sql` (`Msg 2714`):**
   - SQL Server validates `SELECT * INTO dbo.tblUsers_Backup_...` at **batch compile time** before running `IF OBJECT_ID(...) IS NOT NULL`. Wrapping `SELECT * INTO` inside `sp_executesql` allows `00.TEST.sql` to be re-run safely when the backup table already exists.

---

## 5. Repository File Map

```text
SMG-Triggers/
├── 00.1.ALTER_SP_Import_Data_From_ORM.sql       # [DEPLOY] Updated ORM patient import SP
├── 00.2.TRIGGER.sql                             # [DEPLOY] Patient username trigger (UserRoleId = 2)
├── 00.3.ALTER_SP_Import_Data_From_Mirth.sql     # [DEPLOY] Updated ORU/Mirth patient & report import SP
├── 00.4.ALTER_sp_ResetUserPassword.sql          # [DEPLOY] Updated password reset SP (patient vs staff)
├── SMG_DB.js                                    # [DEPLOY] Mirth Connect Database Writer JS (11 params)
├── 00.TEST.sql                                  # [VERIFY] Table backup + rolled-back smoke tests
│
├── ORU/
│   ├── ALTER_SP_Import_Data_From_Mirth.sql      # Identical copy of 00.3 kept in ORU folder
│   ├── SMG_DB.js                                # Identical copy of SMG_DB.js
│   └── OLD/                                     # Pre-change Mirth JS, Mapping JS, and SP backups
│
├── 00.BK.[dbo].[SP_Import_Data_From_ORM].sql    # Untouched production backup of ORM SP
├── 00.BK.[dbo].[SP_Import_Data_From_Mirth].sql  # Untouched production backup of Mirth SP
├── 00.BK.[dbo].[sp_ResetUserPassword] .sql      # Untouched production backup of Reset Password SP
│
├── NotTested/                                   # Exploratory investigation/alternative trigger suite (DO NOT deploy to prod)
│
├── README.md                                    # Quick reference & file index
├── ONBOARDING_GUIDE.md                          # This newcomer guide
├── CHANGES_SUMMARY.md                           # Audit & engineering change summary
├── SMG_Plan.md                                  # 2-hour cross-team deployment plan
├── SMG Username Migration – Deployment Runbook.md
└── SMG_tblUsers_Username_Production_Runbook.md  # Detailed DBA runbook & pre-flight queries
```

> **Warning for newcomers:** Never deploy `NotTested/02_deploy_trigger.sql` alongside `00.2.TRIGGER.sql` — it uses a different trigger name (`trg_tblUsers_GenerateUserName` vs `trg_tblUsers_AutoGenerateUserName`) and would result in two triggers on `dbo.tblUsers`. Always deploy `00.1` → `00.3` → `00.4` → `SMG_DB.js` → `00.2`.

---

## 6. How to Test Safely & Key Operational Behaviors

- **Running Smoke Tests:** Open `00.TEST.sql` and run **Section 3** against a staging/UAT copy of `SMG`. Everything inside Section 3 runs inside `BEGIN TRANSACTION ... ROLLBACK TRANSACTION`, verifying multi-word names, single-word names, formatted phones, non-digit fallbacks, non-patient role isolation, password preservation on updates, `SP_Import_Data_From_ORM`, and `sp_ResetUserPassword` without leaving test data behind.
- **Existing Patients on Future Imports:** The trigger does **not** bulk-backfill historical rows on deployment day. However, the next time an existing patient has an ORM/ORU import or profile update, their `UserName` will regenerate to `<PhoneDigits><Initials>`, while their existing password remains untouched unless reset via `sp_ResetUserPassword`.
- **Shared Family Phone Numbers:** Two family members who share both the same phone number and the same two initials (e.g., `Tan Ah Kow` and `Tan Ah Mei` using `98882233` → `98882233ta`) will generate the same `UserName` (`dbo.tblUsers` has no unique index on `UserName`). Use the collision query in Section 4.6 of `SMG_tblUsers_Username_Production_Runbook.md` to monitor collisions.
