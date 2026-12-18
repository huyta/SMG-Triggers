USE [SMG]
GO

SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

ALTER PROCEDURE [dbo].[SP_Import_Data_From_ORM]
(
    @PatientName AS VARCHAR(250) = '',
    @NRIC VARCHAR(50) = '',
    @DateOfBirth AS DATETIME,
    @Gender AS VARCHAR(10) = '',
    @AccessionNumber AS VARCHAR(50) = '',
    @Phone AS VARCHAR(50) = ''
)
AS
BEGIN

    DECLARE
        @UserId AS INT = 0,
        @UserName AS VARCHAR(250),
        @Password AS VARCHAR(250),
        @DobDay AS CHAR(2),
        @PatientReportCount AS INT = 0

    -- Fallback username if Phone has no digits (overwritten by trigger when Phone + FullName are valid)
    SELECT @UserName =
        RIGHT(@NRIC, 4)
        + REPLACE(CONVERT(CHAR(10), @DateOfBirth, 103), '/', '')

    -- Patient Password format: Lsi@<dd><dd> (e.g. DOB 01-02-1980 -> Lsi@0101)
    SELECT @DobDay = RIGHT('0' + CONVERT(VARCHAR(2), DAY(@DateOfBirth)), 2)
    SELECT @Password = 'Lsi@' + @DobDay + @DobDay

    -- CHANGE 1: Find existing patient user by NRIC + DateOfBirth (UserRoleId = 2 only)
    SELECT TOP 1 @UserId = UserId
    FROM dbo.tblUsers
    WHERE NRIC = @NRIC
      AND UserRoleId = 2
      AND DateOfBirth >= CONVERT(DATE, @DateOfBirth)
      AND DateOfBirth < DATEADD(DAY, 1, CONVERT(DATE, @DateOfBirth))

    IF @UserId = 0
    BEGIN

        INSERT INTO dbo.tblUsers
        (
            UserName,
            Password,
            FullName,
            DateOfBirth,
            Gender,
            NRIC,
            Phone,
            UserRoleId,
            IsActive,
            CreatedBy,
            CreatedDateTime
        )
        VALUES
        (
            @UserName,
            dbo.fun_Password_EncriptionDecryption(@Password),
            dbo.fn_InitCap(@PatientName),
            CONVERT(DATE, @DateOfBirth),
            @Gender,
            @NRIC,
            @Phone,
            2,
            1,
            111,
            GETDATE()
        )

        -- CHANGE 2: Retrieve inserted patient user by NRIC + DateOfBirth
        SELECT TOP 1 @UserId = UserId
        FROM dbo.tblUsers
        WHERE NRIC = @NRIC
          AND UserRoleId = 2
          AND DateOfBirth >= CONVERT(DATE, @DateOfBirth)
          AND DateOfBirth < DATEADD(DAY, 1, CONVERT(DATE, @DateOfBirth))

    END
    ELSE
    BEGIN

        UPDATE dbo.tblUsers
        SET
            FullName = dbo.fn_InitCap(@PatientName),
            Gender = @Gender,
            Phone = CASE
                        WHEN NULLIF(LTRIM(RTRIM(@Phone)), '') IS NOT NULL
                            THEN @Phone
                        ELSE Phone
                    END,
            UpdatedBy = 222,
            UpdatedDateTime = GETDATE()

        -- CHANGE 3: Update the matched patient user
        WHERE UserId = @UserId

    END

END
GO
