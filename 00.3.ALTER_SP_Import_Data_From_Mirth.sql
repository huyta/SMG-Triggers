
USE [SMG]
GO

SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

ALTER PROCEDURE [dbo].[SP_Import_Data_From_Mirth]
(
    @PatientName AS VARCHAR(250) = '',
    @NRIC VARCHAR(50) = '',
    @DateOfBirth AS DATETIME,
    @Gender AS VARCHAR(10) = '',
    @ReferringPhysician AS VARCHAR(150) NULL,
    @DateOfService AS DATETIME NULL,
    @AccessionNumber AS VARCHAR(50) = '',
    @StudyPerformed AS VARCHAR(255) = '',
    @Report AS VARCHAR(MAX) = '',
    @SignedBy AS VARCHAR(255) = ''
)
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE
        @UserId AS INT = 0,
        @UserName AS VARCHAR(250),
        @Password AS VARCHAR(250),
        @PatientReportCount AS INT = 0;

    SELECT @UserName =
        RIGHT(@NRIC, 4)
        + REPLACE(CONVERT(CHAR(10), @DateOfBirth, 103), '/', '');

    SELECT @Password =
        REPLACE(CONVERT(CHAR(10), @DateOfBirth, 111), '/', '');

    -- Find existing user using NRIC and DateOfBirth
    SELECT TOP 1
        @UserId = UserId
    FROM dbo.tblUsers
    WHERE NRIC = @NRIC
      AND DateOfBirth >= CONVERT(DATE, @DateOfBirth)
      AND DateOfBirth < DATEADD(DAY, 1, CONVERT(DATE, @DateOfBirth));

    IF @UserId = 0
    BEGIN
        -- Create new user
        INSERT INTO dbo.tblUsers
        (
            UserName,
            Password,
            FullName,
            DateOfBirth,
            Gender,
            NRIC,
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
            2,
            1,
            1,
            GETDATE()
        );

        -- Get newly created user using NRIC and DateOfBirth
        SELECT TOP 1
            @UserId = UserId
        FROM dbo.tblUsers
        WHERE NRIC = @NRIC
          AND DateOfBirth >= CONVERT(DATE, @DateOfBirth)
          AND DateOfBirth < DATEADD(DAY, 1, CONVERT(DATE, @DateOfBirth));
    END
    ELSE
    BEGIN
        -- Force username recalculation using existing Phone and DateOfBirth
        UPDATE dbo.tblUsers
        SET Phone = Phone,
            DateOfBirth = DateOfBirth
        WHERE UserId = @UserId;
    END;

    -- Check whether the patient report already exists
    SELECT
        @PatientReportCount = COUNT(*)
    FROM dbo.tblPatientReports
    WHERE AccessionNumber = @AccessionNumber
      AND NRIC = @NRIC
      AND UserId = @UserId;

    IF @PatientReportCount = 0 AND @UserId > 0
    BEGIN
        -- Insert new patient report
        INSERT INTO dbo.tblPatientReports
        (
            UserId,
            PatientName,
            NRIC,
            DateOfBirth,
            ReferringPhysician,
            DateOfService,
            AccessionNumber,
            StudyPerformed,
            Report,
            SignedBy,
            IsReportSent,
            CreatedBy,
            CreatedDateTime
        )
        VALUES
        (
            @UserId,
            @PatientName,
            @NRIC,
            @DateOfBirth,
            @ReferringPhysician,
            @DateOfService,
            @AccessionNumber,
            @StudyPerformed,
            @Report,
            @SignedBy,
            'N',
            1,
            GETDATE()
        );
    END
    ELSE
    BEGIN
        -- Update existing patient report
        UPDATE dbo.tblPatientReports
        SET PatientName = @PatientName,
            DateOfBirth = @DateOfBirth,
            ReferringPhysician = @ReferringPhysician,
            DateOfService = @DateOfService,
            StudyPerformed = @StudyPerformed,
            Report = @Report,
            SignedBy = @SignedBy,
            IsReportSent = 'N',
            CreatedBy = 1
        WHERE AccessionNumber = @AccessionNumber
          AND NRIC = @NRIC
          AND UserId = @UserId;
    END;
END
GO
