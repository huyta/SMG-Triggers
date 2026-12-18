USE [SMG]
GO

SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE OR ALTER TRIGGER dbo.trg_tblUsers_AutoGenerateUserName
ON dbo.tblUsers
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    -- Nothing affected
    IF NOT EXISTS (SELECT 1 FROM inserted)
    BEGIN
        RETURN;
    END;

    -- Guard 1: Prevent trigger self-recursion regardless of database settings
    IF TRIGGER_NESTLEVEL(@@PROCID) > 1
    BEGIN
        RETURN;
    END;

    -- Guard 2: On UPDATE, skip if none of the username source columns were targeted
    IF EXISTS (SELECT 1 FROM deleted)
       AND NOT (UPDATE(Phone) OR UPDATE(FullName) OR UPDATE(UserRoleId))
    BEGIN
        RETURN;
    END;

    -- Patient Account-Related only (UserRoleId = 2):
    --   Username: <Sanitized Phone Digits><First 2 initials of FullName in lowercase>
    --             (If FullName has only 1 word, take the first 2 characters in lowercase)
    --   Password is NOT modified by this trigger (initial Lsi@<dd><dd> password is set on INSERT by ORM/ORU SPs).
    UPDATE u
    SET u.UserName = g.GeneratedUserName
    FROM dbo.tblUsers AS u
    INNER JOIN inserted AS i
        ON u.UserId = i.UserId

    -- 1. Extract ASCII digits (0-9) from Phone (supports up to 50 characters; plain FOR XML PATH avoids XML .value() SET-option errors)
    CROSS APPLY
    (
        SELECT
            CONVERT(VARCHAR(50), (
                SELECT
                    SUBSTRING(i.Phone, n.Position, 1) AS [text()]
                FROM
                (
                    VALUES
                        (1), (2), (3), (4), (5), (6), (7), (8), (9), (10),
                        (11), (12), (13), (14), (15), (16), (17), (18), (19), (20),
                        (21), (22), (23), (24), (25), (26), (27), (28), (29), (30),
                        (31), (32), (33), (34), (35), (36), (37), (38), (39), (40),
                        (41), (42), (43), (44), (45), (46), (47), (48), (49), (50)
                ) AS n(Position)
                WHERE n.Position <= LEN(i.Phone)
                  AND UNICODE(SUBSTRING(i.Phone, n.Position, 1)) BETWEEN 48 AND 57
                ORDER BY n.Position
                FOR XML PATH('')
            )) AS PhoneDigits
    ) AS p

    -- 2a. Extract lowercase ASCII letters and word separators from FullName (up to 250 characters)
    CROSS APPLY
    (
        SELECT
            CONVERT(VARCHAR(250), (
                SELECT
                    CASE
                        WHEN UNICODE(SUBSTRING(i.FullName, pos.Position, 1)) BETWEEN 65 AND 90
                          OR UNICODE(SUBSTRING(i.FullName, pos.Position, 1)) BETWEEN 97 AND 122
                            THEN LOWER(SUBSTRING(i.FullName, pos.Position, 1))
                        WHEN SUBSTRING(i.FullName, pos.Position, 1) IN (' ', ',', '^', '/', '@', CHAR(9), CHAR(10), CHAR(13))
                            THEN '_'
                        ELSE ''
                    END AS [text()]
                FROM
                (
                    SELECT TOP (250)
                        ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS Position
                    FROM
                        (VALUES (1),(2),(3),(4),(5),(6),(7),(8),(9),(10)) AS a(n)
                    CROSS JOIN
                        (VALUES (1),(2),(3),(4),(5),(6),(7),(8),(9),(10)) AS b(n)
                    CROSS JOIN
                        (VALUES (1),(2),(3)) AS c(n)
                ) AS pos
                WHERE pos.Position <= LEN(i.FullName)
                ORDER BY pos.Position
                FOR XML PATH('')
            )) AS CleanedName
    ) AS rawName

    -- 2b. Collapse repeated separators to single spaces and trim
    CROSS APPLY
    (
        SELECT
            LTRIM(RTRIM(
                REPLACE(
                    REPLACE(
                        REPLACE(
                            REPLACE(ISNULL(rawName.CleanedName, ''), '_', ' '),
                        ' ', ' !'),
                    '! ', ''),
                '!', '')
            )) AS NormalizedName
    ) AS nm

    -- 3. Compute NameInitials and GeneratedUserName
    CROSS APPLY
    (
        SELECT
            CASE
                WHEN nm.NormalizedName = ''
                    THEN ''
                WHEN CHARINDEX(' ', nm.NormalizedName) > 0
                    THEN LEFT(nm.NormalizedName, 1)
                         + SUBSTRING(nm.NormalizedName, CHARINDEX(' ', nm.NormalizedName) + 1, 1)
                ELSE LEFT(nm.NormalizedName, 2)
            END AS NameInitials
    ) AS parts

    CROSS APPLY
    (
        SELECT
            CASE
                WHEN NULLIF(p.PhoneDigits, '') IS NOT NULL
                     AND NULLIF(parts.NameInitials, '') IS NOT NULL
                    THEN p.PhoneDigits + parts.NameInitials
                ELSE NULL
            END AS GeneratedUserName
    ) AS g

    WHERE
        i.UserRoleId = 2
        AND g.GeneratedUserName IS NOT NULL
        AND ISNULL(u.UserName, '') COLLATE Latin1_General_BIN2 <> g.GeneratedUserName COLLATE Latin1_General_BIN2;
END;
GO
