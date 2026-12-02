CREATE OR ALTER TRIGGER dbo.trg_tblUsers_AutoGenerateUserName
ON dbo.tblUsers
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON

    -- Avoid processing internal UserName updates
    IF EXISTS (SELECT 1 FROM deleted)
       AND NOT (UPDATE(Phone) OR UPDATE(DateOfBirth))
    BEGIN
        RETURN
    END

    -- Generate username for inserted/updated records
    UPDATE u
    SET u.UserName = g.GeneratedUserName
    FROM dbo.tblUsers AS u
    INNER JOIN inserted AS i
        ON u.UserId = i.UserId

    CROSS APPLY
    (
        SELECT
            (
                SELECT
                    SUBSTRING(i.Phone, n.Position, 1) AS [text()]
                FROM
                (
                    VALUES
                        (1), (2), (3), (4), (5),
                        (6), (7), (8), (9), (10),
                        (11), (12), (13), (14), (15),
                        (16), (17), (18), (19), (20)
                ) AS n(Position)
                WHERE ASCII(
                    SUBSTRING(i.Phone, n.Position, 1)
                ) BETWEEN 48 AND 57
                ORDER BY n.Position
                FOR XML PATH(''), TYPE
            ).value('.', 'VARCHAR(20)') AS PhoneDigits
    ) AS p

    CROSS APPLY
    (
        SELECT
            CASE
                WHEN i.DateOfBirth IS NULL
                    THEN p.PhoneDigits
                ELSE p.PhoneDigits
                     + CONVERT(VARCHAR(4), YEAR(i.DateOfBirth))
            END AS GeneratedUserName
    ) AS g

    WHERE
        NULLIF(p.PhoneDigits, '') IS NOT NULL
        AND u.UserName <> g.GeneratedUserName
END