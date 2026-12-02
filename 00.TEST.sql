-- Check whether today's backup table already exists
IF OBJECT_ID('dbo.tblUsers_Backup_20261201', 'U') IS NOT NULL
BEGIN
    RAISERROR('Backup table already exists. Please use another backup name.', 16, 1);
    RETURN;
END;

BEGIN TRY
    BEGIN TRANSACTION;

    -- Create backup and copy all records
    SELECT *
    INTO dbo.tblUsers_Backup_20261201
    FROM dbo.tblUsers WITH (TABLOCKX, HOLDLOCK);

    -- Verify record counts
    SELECT
        (SELECT COUNT_BIG(*) FROM dbo.tblUsers) AS OriginalRows,
        (SELECT COUNT_BIG(*) FROM dbo.tblUsers_Backup_20261201) AS BackupRows;

    COMMIT TRANSACTION;

    PRINT 'tblUsers backup completed successfully.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0
        ROLLBACK TRANSACTION;

    THROW;
END CATCH;




SELECT
    name AS TriggerName,
    is_disabled AS IsDisabled
FROM sys.triggers
WHERE parent_id = OBJECT_ID('dbo.tblUsers');


-- Replace 123 with an actual UserId
UPDATE dbo.tblUsers
SET Phone = '83545554' --  83545554
WHERE UserId = 123;

SELECT
    UserId,
    Phone,
    DateOfBirth,
    UserName
FROM dbo.tblUsers
WHERE UserId = 123;