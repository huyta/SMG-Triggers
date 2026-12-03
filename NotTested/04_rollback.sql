/* =====================================================================
   04_rollback.sql  -  Remove dbo.trg_tblUsers_GenerateUserName
   ---------------------------------------------------------------------
   * Drops ONLY the new trigger. No table, data, other trigger or setting
     is touched.
   * Usernames that the trigger already generated are NOT reverted
     (they are valid data written by legitimate INSERT/UPDATEs).
     If a revert is ever required, it needs the pre-deployment backup of
     UserId/UserName described in README.md (deployment checklist).
   * Option A (fast, reversible): DISABLE the trigger.
     Option B (permanent): DROP the trigger.
   ===================================================================== */
USE [SMG];
GO

/* ---- Option A: emergency switch-off (re-enable with ENABLE TRIGGER) ----
IF OBJECT_ID(N'dbo.trg_tblUsers_GenerateUserName', N'TR') IS NOT NULL
    DISABLE TRIGGER dbo.trg_tblUsers_GenerateUserName ON dbo.tblUsers;
GO
-- ENABLE TRIGGER dbo.trg_tblUsers_GenerateUserName ON dbo.tblUsers;
*/

/* ---- Option B: remove permanently ---- */
IF OBJECT_ID(N'dbo.trg_tblUsers_GenerateUserName', N'TR') IS NOT NULL
BEGIN
    DROP TRIGGER dbo.trg_tblUsers_GenerateUserName;
    PRINT N'Trigger dbo.trg_tblUsers_GenerateUserName dropped.';
END
ELSE
    PRINT N'Trigger dbo.trg_tblUsers_GenerateUserName does not exist - nothing to do.';
GO

/* ---- Verify: remaining triggers on dbo.tblUsers (should match the
        list captured by 01_investigation.sql before deployment) ---- */
SELECT t.name, t.is_disabled, t.is_instead_of_trigger, t.modify_date
FROM sys.triggers AS t
WHERE t.parent_id = OBJECT_ID(N'dbo.tblUsers')
ORDER BY t.name;
GO
