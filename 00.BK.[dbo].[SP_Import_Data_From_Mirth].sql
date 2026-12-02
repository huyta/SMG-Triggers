USE [SMG]
GO
/****** Object:  StoredProcedure [dbo].[SP_Import_Data_From_Mirth]    Script Date: 12/2/2026 11:13:15 AM ******/
SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO

ALTER PROCEDURE [dbo].[SP_Import_Data_From_Mirth]             
/***********************************************************             
* PROCEDURE DESCRIPTION: * DATE:  27/02/2019
* AUTHOR: zCon Solutions Pvt Ltd    
**********************************             
* ************************************************************/             
(
	@PatientName AS [varchar](250) ='',
	@NRIC [varchar](50) ='',
	@DateOfBirth AS [datetime],
	@Gender AS [varchar](10) ='',
	@ReferringPhysician AS [varchar](150) NULL,
	@DateOfService AS [datetime] NULL,
	@AccessionNumber AS [varchar](50) ='',
	@StudyPerformed AS [varchar](255) ='',
	@Report AS [varchar](MAX) ='',
	@SignedBy AS [varchar](255) =''
 )             
 AS             
BEGIN
DECLARE 
@UserId AS int = 0,
@UserName AS [varchar](250),
@Password  AS [varchar](250),
@PatientReportCount AS int = 0

SELECT @UserName = RIGHT(@NRIC,4)+REPLACE(CONVERT(CHAR(10), @DateOfBirth, 103), '/', '')
SELECT @Password = REPLACE(CONVERT(CHAR(10), @DateOfBirth, 111), '/', '')

SELECT TOP 1 @UserId = UserId FROM tblUsers WHERE UserName = @UserName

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
			GetDate()          
		)
		SELECT TOP 1 @UserId = UserId FROM tblUsers WHERE UserName = @UserName
	END


	SELECT @PatientReportCount = COUNT(*) FROM [dbo].[tblPatientReports] WHERE AccessionNumber = @AccessionNumber AND NRIC = @NRIC AND UserId = @UserId

	IF @PatientReportCount = 0 AND @UserId > 0
	BEGIN
		INSERT INTO [dbo].[tblPatientReports]
		(
			[UserId], 
			[PatientName], 
			[NRIC], 
			[DateOfBirth], 
			[ReferringPhysician], 
			[DateOfService], 
			[AccessionNumber], 
			[StudyPerformed], 
			[Report], 
			[SignedBy], 
			[IsReportSent], 
			[CreatedBy], 
			[CreatedDateTime]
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
		)
	END
	ELSE
	BEGIN
		UPDATE [dbo].[tblPatientReports]
		SET [PatientName] = @PatientName, 
			[DateOfBirth] = @DateOfBirth, 
			[ReferringPhysician] = @ReferringPhysician, 
			[DateOfService] = @DateOfService, 
			[StudyPerformed] = @StudyPerformed, 
			[Report] = @Report, 
			[SignedBy] = @SignedBy, 
			[IsReportSent] = 'N', 
			[CreatedBy] = 1
		WHERE
			[AccessionNumber] = @AccessionNumber AND NRIC = @NRIC AND UserId = @UserId
	END
END
