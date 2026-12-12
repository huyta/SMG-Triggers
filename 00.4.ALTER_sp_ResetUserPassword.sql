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
* DATE        MODIFIED BY   COMMENTS
* 12/12/2026  Engineering   Patient Accounts (UserRoleId = 2) reset to Lsi@<dd><dd>;
*                           non-patient accounts keep existing yyyyMMdd reset format.
************************************************************/
(
    @UserId INT
)
AS
BEGIN
    -- Note: Do NOT add SET NOCOUNT ON here so callers checking ExecuteNonQuery() rowcount still receive 1.
    UPDATE u
    SET u.[Password] = CASE
        WHEN u.[UserRoleId] = 2
            THEN dbo.fun_Password_EncriptionDecryption(
                     'Lsi@' + d.DobDay + d.DobDay
                 )
        ELSE dbo.fun_Password_EncriptionDecryption(
                 CONVERT(VARCHAR(8), u.[DateOfBirth], 112)
             )
    END
    FROM dbo.tblUsers AS u
    CROSS APPLY
    (
        SELECT RIGHT('0' + CONVERT(VARCHAR(2), DAY(u.[DateOfBirth])), 2) AS DobDay
    ) AS d
    WHERE u.[UserId] = @UserId;
END
GO
