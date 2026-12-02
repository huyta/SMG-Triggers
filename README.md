# SMG.dbo.tblUsers – automatic UserName from Phone + DateOfBirth

## Files and run order

| # | File | What it does | Changes anything? |
|---|------|--------------|-------------------|
| 1 | `01_investigation.sql` | Version, columns, triggers, indexes, constraints, FKs, recursion settings, code that references `tblUsers`, data preview of generated usernames and predicted collisions | No (read-only) |
| 2 | `02_deploy_trigger.sql` | Pre-flight checks, then creates/updates `dbo.trg_tblUsers_GenerateUserName` | Creates one trigger only |
| 3 | `03_tests.sql` | 16 scenarios (plus sub-cases) in one transaction, always rolled back; prints PASS/FAIL/SKIPPED | No (rolled back) |
| 4 | `04_rollback.sql` | Disables or drops the new trigger | Removes the trigger only |

Run on a UAT/staging copy of SMG first, then production.

## Assumptions (to be confirmed by `01_investigation.sql`)

1. SQL Server 2012 or later (needed for `THROW`). The deploy script stops on older versions.
2. `UserId` is a single-column primary key or unique key and is never updated. The deploy script stops if it is not a key.
3. `UserName` is `NOT NULL` and holds ordinary text (nvarchar or varchar).
4. "Birth year" means `YEAR(DateOfBirth)` written as 4 digits.
5. Phone sanitization keeps only ASCII `0`–`9`, in order, leading zeros included. Nothing is added or removed for country codes, so `+60 12-345 6789` gives `60123456789` and `012-345 6789` gives `0123456789`.
6. No backfill. Existing rows only change the next time their Phone or DateOfBirth changes. Result 11 of the investigation script previews what a backfill would produce. A backfill is a separate decision.

## How it works and why it is safe

- **Mechanism:** an `AFTER INSERT, UPDATE` trigger. An `INSTEAD OF` trigger was rejected because it would have to re-implement the whole INSERT/UPDATE (every column, identity handling), and it changes how `SCOPE_IDENTITY()` and ORMs behave.
- **Which rows are processed:**
  - On INSERT, every row.
  - On UPDATE, the trigger exits at once unless `Phone` or `DateOfBirth` is in the SET list (`UPDATE()`).
  - It then keeps only rows where one of those values *actually changed*, using a NULL-safe `EXCEPT` comparison against `deleted`. So an ORM that writes `SET Phone = Phone, FullName = …` on every save does not overwrite usernames.
- **Rules:**
  - digits + `YYYY` when DateOfBirth is present
  - digits only when DateOfBirth is NULL
  - no change at all when Phone is NULL, empty, spaces only, or has no digits
  - an empty or year-only username can never be produced
- **No infinite recursion:** the trigger has two independent guards and does not depend on, or change, any setting.
  1. `TRIGGER_NESTLEVEL(@@PROCID) > 1 → RETURN`. If this trigger is already on the call stack, it exits whatever `RECURSIVE_TRIGGERS` or `nested triggers` are set to. It is scoped to this trigger only, so a change made by another table's trigger is still processed.
  2. The internal UPDATE sets only `UserName`, so the `UPDATE(Phone) OR UPDATE(DateOfBirth)` gate would also stop it.
- **Minimal writes:** only `UserName` is written, and only where the new value differs from the current one.
- **Set-based:** no cursors and no loops. Digits are extracted with an inline tally table and `FOR XML PATH('')`. This is plain string concatenation; no XML data-type methods are used, so there are no extra SET-option requirements on application connections.
- **Fail-safe errors:** these roll back the triggering statement, so no partial data is left.
  - `51001`: the generated value does not fit the `UserName` column.
  - `51002`: duplicate username (see below).

## Duplicate usernames (test 16)

Two users with the same phone digits and the same birth year get the same username. Spouses sharing a phone number, re-registered accounts, and test data are all realistic cases. Result sets 11c and 11d of the investigation script show how many such cases exist today.

**Default: block.** `@BlockDuplicateUserName = 1` in the trigger rejects the INSERT/UPDATE with error 51002. A username is a login identifier, and two accounts sharing one is a security and support problem. The spec forbids appending random suffixes, and silently keeping the old username would break the rule without telling anyone. The application should catch error 51002 and show a message such as "This phone number and birth year are already registered."

- **If `UserName` has a UNIQUE index:** duplicates fail anyway (error 2601/2627). The trigger only gives a clearer message.
- **If there is no UNIQUE index and the business does allow duplicates:** set the flag to `0` and redeploy.
- **Limitation:** without a UNIQUE index, the trigger's check is not race-proof. Two sessions inserting the same phone and year at the same instant could both pass it. Only a unique index guarantees uniqueness. That would be a schema change, so it is a recommendation here, not part of this script.

## Risks, limitations and conflicts to check before production

1. **INSERT must still supply a UserName.** `NOT NULL` is checked *before* an AFTER trigger runs, so an INSERT that omits `UserName` fails even when the phone is valid, unless a DEFAULT exists.
   - The application should send a placeholder, for example `''` or the raw phone, and the trigger replaces it.
   - For a NULL or invalid phone, the supplied value is kept, which is Rule 3.
2. **Entity Framework Core 7+.** EF Core uses `OUTPUT` (without `INTO`) for INSERT/UPDATE. SQL Server refuses this on tables with triggers ("…cannot have any enabled triggers if the statement contains an OUTPUT clause without INTO clause").
   - If the application uses EF Core 7+, configure `entity.ToTable(tb => tb.HasTrigger("trg_tblUsers_GenerateUserName"))` *before* deploying.
   - If `tblUsers` already has triggers, the application already handles this.
3. **The username is a login and it will change.**
   - When a user's phone or birth date is edited, their login name changes immediately.
   - Users, support staff and any "remember me" or cached-session logic must be prepared for this.
   - Other tables that copy the username (result set 10) will not be updated.
4. **Application overrides.** If the application sets `UserName` explicitly in the same INSERT/UPDATE that changes Phone or DOB, the trigger's value wins.
   - Check procedures with `MentionsUserName = 1` (result set 9) and the application code.
5. **Other triggers fire again.** The internal `UPDATE … SET UserName` is a real UPDATE, so other AFTER UPDATE triggers on `tblUsers` (for example, audit triggers stamping ModifiedDate/ModifiedBy or writing history rows) fire once more.
   - This trigger itself never touches audit columns, but an existing audit trigger might.
   - Review result set 4.
   - Test 15a shows any extra column change.
6. **Change capture.** CDC, Change Tracking, temporal history, and replication (result set 8) record one extra change per generated username.
7. **rowversion / optimistic concurrency.** If `tblUsers` has a `rowversion` column, it changes again after the trigger's update. An ORM that read the row version before the trigger ran may report a concurrency conflict on the next save.
8. **Indirect cascades.** If another trigger fired by this trigger's update changes `Phone` again, the guard means that change is not regenerated. This is unlikely, but check result set 4.
9. **Performance.** The duplicate check looks up `UserName`. Without an index on `UserName`, each INSERT/UPDATE of Phone/DOB scans `tblUsers`. This is acceptable for small tables; with a large table, ask for an index.
10. **Phone formats are not normalized.** `+84 90…` and `090…` are different usernames for the same subscriber. This follows the spec ("do not add or remove the country code").
11. **DateOfBirth is NOT NULL today.** The phone-only rule is implemented and will work if the column becomes nullable. Until then it cannot occur, and tests 6 and 9 report SKIPPED. The column is not altered.
12. **Deployment lock.** `ALTER TRIGGER` briefly takes a schema lock on `tblUsers`. Deploy in a quiet window.
13. **Test side effect.** Rolled-back test inserts consume IDENTITY values, which leaves gaps in `UserId`. Run tests on UAT if that matters.

## Deployment checklist

1. Run `01_investigation.sql` and save the output. Resolve every STOP and review risks 1–5.
2. Configure `@ExtraCols` / `@ExtraVals` in `03_tests.sql` (required NOT NULL columns).
3. On UAT, run `02_deploy_trigger.sql`, then `03_tests.sql`. All tests should show PASS or SKIPPED.
4. On UAT, smoke-test the real application: register a user, edit the profile, edit the phone, and save without changes.
5. Production:
   1. Optionally keep a revert copy of the current usernames, for example `SELECT UserId, UserName INTO dbo.tblUsers_UserName_bak_YYYYMMDD FROM dbo.tblUsers;` (a separate table, created only if the DBA agrees).
   2. Run `02_deploy_trigger.sql`.
   3. Run `03_tests.sql`.
6. If anything goes wrong, run `04_rollback.sql`. Option A disables the trigger instantly; option B drops it.

## Expected results (from the spec)

| Phone | DateOfBirth | UserName |
|---|---|---|
| `0123456789` | 1990-05-20 | `01234567891990` |
| `+60 12-345 6789` | 1990-05-20 | `601234567891990` |
| `(012) 345-6789` | 1985-12-10 | `01234567891985` |
| `012.345.6789` | 2000-01-01 | `01234567892000` |
| `0123456789` | NULL | `0123456789` |
| `+60 12-345 6789` | NULL | `60123456789` |
| NULL / empty / `ABC-XYZ` | any | unchanged |
