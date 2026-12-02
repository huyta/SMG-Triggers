



CREATE PROCEDURE [dbo].[SP_Import_Data_From_ORM]             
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
	@AccessionNumber AS [varchar](50) ='',
	@Phone AS [varchar](50) = ''
 )             
 AS             
BEGIN
DECLARE 
@UserId AS int = 0,
@UserName AS [varchar](250),
@Password  AS [varchar](250),
@PatientReportCount AS int = 0

SELECT @UserName = RIGHT(@NRIC,4)+REPLACE(CONVERT(CHAR(10), @DateOfBirth, 103), '/', '')
SELECT @Password = CONVERT(VARCHAR(8), @DateOfBirth, 112)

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
			GetDate()          
		)
		SELECT TOP 1 @UserId = UserId FROM tblUsers WHERE UserName = @UserName
	END
ELSE
	BEGIN
		UPDATE tblUsers SET
		FullName = dbo.fn_InitCap(@PatientName),
		Gender = @Gender,
		Phone = @Phone,
		UpdatedBy = 222,
		UpdatedDateTime = GetDate()
		WHERE UserName = @UserName
	END
END

EXEC [dbo].[sp_PasswordEncriptionDecryption] N'Ìøçóèäïå°µ';