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
        @PatientReportCount AS INT = 0

    SELECT @UserName =
        RIGHT(@NRIC, 4)
        + REPLACE(CONVERT(CHAR(10), @DateOfBirth, 103), '/', '')

    SELECT @Password = CONVERT(VARCHAR(8), @DateOfBirth, 112)

    -- CHANGE 1: Find user by NRIC + DateOfBirth
    SELECT TOP 1 @UserId = UserId
    FROM tblUsers
    WHERE NRIC = @NRIC
      AND DateOfBirth >= CONVERT(DATE, @DateOfBirth)
      AND DateOfBirth < DATEADD(DAY, 1, CONVERT(DATE, @DateOfBirth))

    IF @UserId = 0
    BEGIN

        INSERT INTO tblUsers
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
            CONVERT(VARCHAR(10), @DateOfBirth, 101),
            @Gender,
            @NRIC,
            @Phone,
            2,
            1,
            111,
            GETDATE()
        )

        -- CHANGE 2: Retrieve inserted user by NRIC + DateOfBirth
        SELECT TOP 1 @UserId = UserId
        FROM tblUsers
        WHERE NRIC = @NRIC
          AND DateOfBirth >= CONVERT(DATE, @DateOfBirth)
          AND DateOfBirth < DATEADD(DAY, 1, CONVERT(DATE, @DateOfBirth))

    END
    ELSE
    BEGIN

        UPDATE tblUsers
        SET
            FullName = dbo.fn_InitCap(@PatientName),
            Gender = @Gender,
            Phone = @Phone,
            UpdatedBy = 222,
            UpdatedDateTime = GETDATE()

        -- CHANGE 3: Update user by NRIC + DateOfBirth
        WHERE NRIC = @NRIC
          AND DateOfBirth >= CONVERT(DATE, @DateOfBirth)
          AND DateOfBirth < DATEADD(DAY, 1, CONVERT(DATE, @DateOfBirth))

    END

END
