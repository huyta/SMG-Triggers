
CREATE PROCEDURE [dbo].[sp_ChangeUserPasswordWithOtherDetails]             
/***********************************************************            
* PROCEDURE DESCRIPTION: [sp_ChangeUserPassword]            
* DATE:  08/02/2019            
* AUTHOR: zCon Solutions Pvt Ltd            
* TRY: [sp_ChangeUserPasswordWithOtherDetails] 'tom','password','newpassword'          
* CHANGES            
* DATE  MODIFIED BY   COMMENTS            
************************************************************            
*            
************************************************************/            
(          
@UserName varchar(100),         
@Email nvarchar(100),
@Phone nvarchar(100), 
@Password varchar(100),
@NewPassword varchar(100),
@PhoneCountryCode varchar(10), 
@PhoneCountryFlag varchar(10)
)          
As          
BEGIN
	UPDATE tblUsers SET 
	Email = @Email, Phone = @Phone,
	PhoneCountryCode = @PhoneCountryCode,
	PhoneCountryFlag = @PhoneCountryFlag,
	Password = dbo.fun_Password_EncriptionDecryption(@NewPassword), LastPasswordChanged = getdate() 
	WHERE UserName = @UserName AND Password = dbo.fun_Password_EncriptionDecryption(@Password) AND IsActive = 1

	SELECT 
		USR.UserId,
		USR.UserName,
		USR.FullName,
		LI.ListItemCode AS UserRole,
		USR.NRIC,
		USR.DateOfBirth,
		USR.Email,
		USR.Phone,
		USR.PhoneCountryCode,
		USR.PhoneCountryFlag,
		USR.LastPasswordChanged
	FROM 
		tblUsers USR
		LEFT JOIN tblListItems LI ON LI.ListItemId = USR.UserRoleId
	WHERE USR.UserName = @UserName AND USR.Password = dbo.fun_Password_EncriptionDecryption(@NewPassword) AND USR.IsActive = 1
End