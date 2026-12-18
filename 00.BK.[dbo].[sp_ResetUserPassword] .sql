USE [SMG]
GO
/****** Object:  StoredProcedure [dbo].[sp_ResetUserPassword]    Script Date: 12/12/2026 1:10:37 PM ******/
SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO


ALTER PROCEDURE [dbo].[sp_ResetUserPassword]             
/***********************************************************            
* PROCEDURE DESCRIPTION: sp_ResetUserPassword            
* DATE:  18/07/2019            
* AUTHOR: zCon Solutions Pvt Ltd            
* TRY: sp_ResetUserPassword 1          
* CHANGES            
* DATE  MODIFIED BY   COMMENTS            
************************************************************            
*            
************************************************************/            
(          
@UserId int          
)          
As          
BEGIN
	UPDATE tblUsers SET [Password] = dbo.fun_Password_EncriptionDecryption(CONVERT(VARCHAR(8), [DateOfBirth], 112)) WHERE UserId = @UserId
End
