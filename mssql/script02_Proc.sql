-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_NewGuidV7' AND type = 'P')
    DROP PROCEDURE dbo.sp_NewGuidV7
GO
-- sp_NewGuidV7 : RFC 9562 UUID version 7 -- a 48-bit big-endian Unix-epoch-millisecond timestamp
-- followed by random bits (version/variant nibbles set per spec). See the "Important" section in
-- database/CLAUDE.md: this database replicates peer-to-peer across several nodes, so a new row's
-- primary key must be safely generatable independently on any node. NEWSEQUENTIALID()'s
-- "sequential" property is per-machine only -- it does NOT interleave in timestamp order once rows
-- from different nodes are merged -- and NEWID() is fully random with no chronological locality at
-- all. A v7 GUID generated on any node sorts roughly by wall-clock time once merged (node clocks
-- are assumed reasonably synced), which is why it's the default choice for new primary keys in
-- this schema. Usage: DECLARE @id UNIQUEIDENTIFIER; EXEC dbo.sp_NewGuidV7 @id OUTPUT;
--
-- This is a stored procedure, not a function: NEWID() and CRYPT_GEN_RANDOM() are both rejected
-- inside ANY kind of user-defined function body -- scalar, inline, or multi-statement -- with
-- "Invalid use of a side-effecting operator". That restriction does not apply to stored procedures.
CREATE PROCEDURE dbo.sp_NewGuidV7
    @new_id UNIQUEIDENTIFIER OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @unixMs BIGINT   = DATEDIFF_BIG(MILLISECOND, '1970-01-01', SYSUTCDATETIME());
    DECLARE @tsHex  CHAR(12) = RIGHT(CONVERT(VARCHAR(16), CAST(@unixMs AS VARBINARY(8)), 2), 12);

    DECLARE @r    BINARY(16) = CAST(NEWID() AS BINARY(16));
    DECLARE @rHex CHAR(32)   = CONVERT(VARCHAR(32), @r, 2);

    -- time_hi_and_version (4 hex): version nibble '7' + 12 random bits
    DECLARE @verGroup CHAR(4) = '7' + SUBSTRING(@rHex, 3, 3);

    -- clock_seq_hi_and_reserved + clock_seq_low (4 hex): variant '10xx' (2 fixed + 2 random bits
    -- packed into one nibble via mod 4) + 12 more random bits
    DECLARE @variantNibble CHAR(1) = SUBSTRING('89AB', (CAST(SUBSTRING(@r, 1, 1) AS INT) % 4) + 1, 1);
    DECLARE @clockSeqGroup CHAR(4) = @variantNibble + SUBSTRING(@rHex, 6, 3);

    -- node (12 hex): remaining 48 random bits
    DECLARE @nodeGroup CHAR(12) = SUBSTRING(@rHex, 9, 12);

    SET @new_id = CAST(
        SUBSTRING(@tsHex, 1, 8) + '-' + SUBSTRING(@tsHex, 9, 4) + '-' +
        @verGroup + '-' + @clockSeqGroup + '-' + @nodeGroup
        AS UNIQUEIDENTIFIER);
END
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_user_prime_bounds' AND type = 'P')
    DROP PROCEDURE dbo.sp_user_prime_bounds
GO
/******
 * dbo.sp_user_prime_bounds : where the two prime sequences currently end.
 *
 * The app calls this first, generates the primes it needs above these bounds in C#
 * (FishTracker.PrimeGenerator), then writes them back through dbo.sp_user_prime_assign.
 * Both reads are a backwards seek to the end of a unique index (UK_Users_prime, UK_Users_Prime),
 * not a scan, so this stays O(1) as the tables grow.
 *
 * The seed floors live here rather than in C# so the "where does the sequence start" policy stays
 * in one place: MAX() returns 0 (not NULL) as soon as any row holds the Users.prime default, so an
 * explicit floor is needed, not just ISNULL.
 *
 * Called from: FishTracker.UserPrimeAllocator (aspnet/Database/UserPrimeAllocator.cs).
 *
 * OUTPUT PARAMETERS:
 *    @afterUserPrime bigint - generate the Users.prime value strictly above this
 *    @afterDayPrime  bigint - generate the 365 Users_Prime values strictly above this
 *
 *  Usage:
        DECLARE @u bigint, @d bigint;
        EXEC dbo.sp_user_prime_bounds @u OUTPUT, @d OUTPUT;
 */
CREATE PROCEDURE dbo.sp_user_prime_bounds
      @afterUserPrime bigint OUTPUT
    , @afterDayPrime  bigint OUTPUT
AS
SET NOCOUNT ON
BEGIN
    SELECT @afterUserPrime = ISNULL(MAX(prime), 0) FROM dbo.Users;
    IF @afterUserPrime < 1000000 SET @afterUserPrime = 1000000;   -- seed: first account gets 1000003

    SELECT @afterDayPrime = ISNULL(MAX(prime), 0) FROM dbo.Users_Prime;
    IF @afterDayPrime < 97 SET @afterDayPrime = 97;               -- seed: first account gets 101..2687
END
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_user_prime_assign' AND type = 'P')
    DROP PROCEDURE dbo.sp_user_prime_assign
GO
/******
 * dbo.sp_user_prime_assign : store the primes C# generated for a newly registered account.
 *
 *   1. dbo.Users.prime  <- @userPrime
 *   2. dbo.Users_Prime  <- one row per @dayPrimes entry (day_year 1..365)
 *
 * This procedure does NOT generate primes -- FishTracker.PrimeGenerator does, and
 * FishTracker.UserPrimeAllocator passes the results in. The database's job is to store them and to
 * enforce the invariant that actually matters: UK_Users_prime and UK_Users_Prime are UNIQUE, so a
 * prime is issued to exactly one row, ever.
 *
 * There is deliberately NO locking here. Two registrations that read the same bounds will generate
 * the same primes and the second INSERT fails on the unique index (error 2601/2627); the caller
 * re-reads dbo.sp_user_prime_bounds and retries. That is why the earlier UPDLOCK/HOLDLOCK is gone --
 * it serialised every registration in the system (measured: 0.86x throughput on 4 concurrent
 * sessions, i.e. worse than running them one at a time).
 *
 * Errors are re-THROWn, never swallowed, so a failed allocation reaches the retry loop instead of
 * silently leaving the account without primes.
 *
 * Re-callable for the same user -- each half is skipped once done -- so a retried registration or a
 * backfill pass over pre-existing accounts neither burns primes nor violates PK_Users_Prime.
 * FK_Users_Prime references Users.id, so an unknown @userid is ignored rather than failed.
 *
 * Called from: FishTracker.UserPrimeAllocator (aspnet/Database/UserPrimeAllocator.cs), which runs on
 * every path that creates a dbo.Users row -- Account/Register.aspx (local) and OAuthUserMapper
 * (every OAuth / magic-link provider on Account/Login.aspx).
 *
 * INPUT PARAMETERS:
 *    @userid     uniqueidentifier   - dbo.Users.id of the account to allocate for
 *    @userPrime  bigint             - the prime for Users.prime
 *    @dayPrimes  dbo.UserPrimeList  - the 365 (day_year, prime) pairs
 *
 *  Usage:
        DECLARE @p dbo.UserPrimeList;
        INSERT INTO @p (day_year, prime) VALUES (1, 101), (2, 103);
        EXEC dbo.sp_user_prime_assign 'BA497981-7F23-40A2-8B59-641DBE36F442', 1000037, @p;
 */
CREATE PROCEDURE dbo.sp_user_prime_assign
      @userid    uniqueidentifier
    , @userPrime bigint
    , @dayPrimes dbo.UserPrimeList READONLY
AS
SET NOCOUNT ON
-- Both declared before TRY so CATCH can still read them.
DECLARE @ownTran bit = 0;      -- 1 when this procedure opened the transaction itself
DECLARE @saved   bit = 0;      -- 1 when it marked a savepoint inside a caller's transaction
BEGIN TRY
    IF @userid IS NULL RETURN;
    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE id = @userid) RETURN;   -- FK_Users_Prime guard

    -- The two writes below must be all-or-nothing: the Users.prime UPDATE happens first, so if the
    -- Users_Prime INSERT then hits a duplicate prime, an un-rolled-back UPDATE would leave the
    -- account holding a prime it was never actually issued -- and the caller's retry would skip
    -- re-assigning it (the "already has a prime" guard). ROLLBACK does not unwind a nested
    -- BEGIN TRANSACTION, only the outermost one, so when a caller already has a transaction open we
    -- mark a SAVEPOINT and unwind to that instead of touching the caller's work.
    IF @@TRANCOUNT = 0
    BEGIN
        BEGIN TRANSACTION;
        SET @ownTran = 1;
    END
    ELSE
    BEGIN
        SAVE TRANSACTION user_prime_assign;
        SET @saved = 1;
    END

    IF @userPrime > 0 AND NOT EXISTS (SELECT 1 FROM dbo.Users WHERE id = @userid AND prime > 0)
        UPDATE dbo.Users SET prime = @userPrime WHERE id = @userid;

    IF EXISTS (SELECT 1 FROM @dayPrimes) AND NOT EXISTS (SELECT 1 FROM dbo.Users_Prime WHERE user_id = @userid)
        INSERT INTO dbo.Users_Prime (user_id, day_year, prime)
            SELECT @userid, d.day_year, d.prime FROM @dayPrimes d;

    IF @ownTran = 1 COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF @ownTran = 1 AND @@TRANCOUNT > 0
        ROLLBACK TRANSACTION;
    ELSE IF @saved = 1 AND XACT_STATE() = 1
        ROLLBACK TRANSACTION user_prime_assign;   -- only our own writes; XACT_STATE() = -1 means
                                                  -- the transaction is doomed and cannot be
                                                  -- partially unwound, so leave it to the caller
    THROW;
END CATCH;
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'spSaveUser' AND type = 'P')
    DROP PROCEDURE dbo.spSaveUser
GO
/*
    Register new User Account

    Primes are NOT allocated here. FishTracker.UserPrimeAllocator (aspnet/Database/) calls
    dbo.sp_user_prime_bounds -> generates in C# -> dbo.sp_user_prime_assign, immediately after this
    procedure returns. The row therefore exists briefly with prime = 0, which is legal because
    UK_Users_prime is filtered on prime <> 0.
*/
create PROCEDURE dbo.spSaveUser @ipaddr varchar(32), @agent varchar(128)
    , @addr varchar(32), @host varchar(255), @user varchar(255), @email varchar(255), @country char(2)
    , @postal varchar(16), @fname nvarchar(64), @lname nvarchar(64), @psw varchar(128)
AS
SET NOCOUNT ON
BEGIN TRY
    INSERT INTO Users (userName, email, ipaddr, agent, addr, host, country, postal, firstName, lastName, psw, question, answer)
        VALUES (@user, @email, @ipaddr, @agent, @addr, @host, @country, @postal, @fname, @lname, HashBytes('MD5', @psw + '*solt'), 'dog', 0x0024);
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;
GO

/*
DECLARE @userId uniqueidentifier

EXEC dbo.spAddUser 'guest',   'password',   'Mr.', 'John', 'Doe', 'tn@mail.ru',            'N2M5L3', 1, 'kon',  'palto', 15198045308, @userId OUT
EXEC dbo.spAddUser 'BassPro', 'Toronto123', 'Mr.', 'John', 'Doe', 'LBarmalgeen@gmail.com', 'N2M5L5', 1, 'Bass', 'Pro',   15198045308, @userId OUT
UPDATE Users SET access = 3 WHERE id= @userId    -- 3- reseller, 255 - superadmin, 1 - normal user, 2 - typewriter
SELECT @userId
GO
*/
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'spTestUser' AND type = 'P')
    DROP PROCEDURE dbo.spTestUser
GO

CREATE PROCEDURE spTestUser @userName  varchar(64), @psw varchar(128), @userId uniqueidentifier OUT
AS
SET NOCOUNT ON
BEGIN TRY
  SELECT @userId = ID FROM Users WHERE HashBytes('MD5', @psw + '*solt')= psw AND RTRIM(@userName) = userName
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;     
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'spOAuthLoginOrCreateUser' AND type = 'P')
    DROP PROCEDURE dbo.spOAuthLoginOrCreateUser
GO

CREATE PROCEDURE dbo.spOAuthLoginOrCreateUser
      @provider        NVARCHAR(100)
    , @providerUserId  NVARCHAR(256)
    , @email           NVARCHAR(255)
    , @givenName       NVARCHAR(64) = NULL
    , @familyName      NVARCHAR(64) = NULL
    , @ipaddr          VARCHAR(32) = NULL
    , @agent           VARCHAR(128) = NULL
    , @addr            VARCHAR(32) = NULL
    , @host            VARCHAR(255) = NULL
    , @country         CHAR(2) = NULL
    , @postal          VARCHAR(16) = NULL
    , @userId          UNIQUEIDENTIFIER OUTPUT
    , @userName        NVARCHAR(256) OUTPUT
    , @isNewUser       BIT OUTPUT
AS
SET NOCOUNT ON

-- Ban enforcement. Done BEFORE the TRY block on purpose: a RAISERROR here propagates to the
-- caller (the inline OAuth/magic-link callbacks) as a real error, which they surface to the user
-- as the sign-in failure message. Inside the TRY it would be swallowed by the CATCH below.
DECLARE @banMsg VARCHAR(200) =
    'Your Fish Find account has been suspended. If you believe this is a mistake, contact support.';
DECLARE @banEmail VARCHAR(128) = LEFT(NULLIF(LTRIM(RTRIM(@email)), N''), 128);

-- (a) the email being signed in with is banned
IF @banEmail IS NOT NULL AND EXISTS (SELECT 1 FROM dbo.BannedUser b WHERE b.email = @banEmail)
BEGIN
    RAISERROR(@banMsg, 16, 1);
    RETURN;
END

-- (b) a returning account (this provider+sub) whose stored email or phone is banned
IF EXISTS (
    SELECT 1
    FROM dbo.UserExternalLogin l
    INNER JOIN dbo.Users u ON u.id = l.userId
    INNER JOIN dbo.BannedUser b
        ON b.email = u.email OR (b.cell IS NOT NULL AND b.cell = u.cell)
    WHERE l.provider = NULLIF(LTRIM(RTRIM(@provider)), N'')
      AND l.providerUserId = NULLIF(LTRIM(RTRIM(@providerUserId)), N'')
      AND u.deleted = 0
)
BEGIN
    RAISERROR(@banMsg, 16, 1);
    RETURN;
END

BEGIN TRY
    SET @userId = NULL;
    SET @userName = NULL;
    SET @isNewUser = 0;

    SET @email          = NULLIF(LTRIM(RTRIM(@email)), N'');
    SET @provider       = NULLIF(LTRIM(RTRIM(@provider)), N'');
    SET @providerUserId = NULLIF(LTRIM(RTRIM(@providerUserId)), N'');

    -- Default the provider to Google when the caller omits it.
    IF @provider IS NULL SET @provider = N'Google';

    -- Every Users row needs a unique email. Providers that do not expose one (e.g. the
    -- Twitter/X OAuth2 API has no email scope) must pass a synthetic address from the
    -- caller (twitter_<id>@users.fishfind.info), so @email is still required here.
    IF @email IS NULL
    BEGIN
        RAISERROR('OAuth login requires an email claim.', 16, 1);
        RETURN;
    END

    IF @providerUserId IS NULL
    BEGIN
        RAISERROR('OAuth login requires a provider user id (sub).', 16, 1);
        RETURN;
    END

    DECLARE @displayName NVARCHAR(256) =
        NULLIF(LTRIM(RTRIM(ISNULL(@givenName, N'') + N' ' + ISNULL(@familyName, N''))), N'');

    --------------------------------------------------------------------------------
    -- 1) Known external login -> return its user, refresh the login row.
    --------------------------------------------------------------------------------
    SELECT TOP 1
          @userId   = u.id
        , @userName = u.userName
    FROM dbo.UserExternalLogin l
    INNER JOIN dbo.Users u ON u.id = l.userId
    WHERE l.provider = @provider
      AND l.providerUserId = @providerUserId
      AND u.deleted = 0;          -- a soft-deleted account is not reused; fall through to create a new one

    IF @userId IS NOT NULL
    BEGIN
        UPDATE dbo.UserExternalLogin
           SET lastLoginUtc = SYSUTCDATETIME()
             , email        = LEFT(@email, 128)
             , displayName  = @displayName
         WHERE provider = @provider
           AND providerUserId = @providerUserId;

        -- Self-heal: early Google logins stored the email as userName. If this user's
        -- userName is still exactly their email (i.e. never customized) and the provider
        -- now gives a real name, upgrade the userName to the display name on this login.
        IF DATALENGTH(@displayName) >= 3 AND @userName = @email
        BEGIN
            UPDATE dbo.Users
               SET userName = LEFT(@displayName, 64)
             WHERE id = @userId AND userName = @email;

            SET @userName = LEFT(@displayName, 64);
        END

        SET @isNewUser = 0;
        RETURN;
    END

    --------------------------------------------------------------------------------
    -- 2) No external login yet: link to an existing user with the same email,
    --    otherwise create a brand-new user.
    --------------------------------------------------------------------------------
    SELECT TOP 1
          @userId   = id
        , @userName = userName
    FROM dbo.Users
    WHERE email = @email
      AND deleted = 0;            -- ignore a soft-deleted row with this email; a new profile is created

    IF @userId IS NULL
    BEGIN
        SET @userId = NEWID();

        -- Show the provider's real display name (first + last, or @handle for X) as the
        -- userName for every provider. Fall back to the email only when the provider gave
        -- no usable name.
        IF DATALENGTH(@displayName) >= 3
            SET @userName = LEFT(@displayName, 64);
        ELSE
            SET @userName = @email;

        -- Primes are NOT allocated here -- FishTracker.UserPrimeAllocator does it from
        -- OAuthUserMapper as soon as this returns @isNewUser = 1. The row exists briefly with
        -- prime = 0, which UK_Users_prime (filtered on prime <> 0) allows.
        INSERT INTO dbo.Users
        (
              ID
            , userName
            , email
            , ipaddr
            , agent
            , addr
            , host
            , country
            , postal
            , firstName
            , lastName
            , psw
            , question
            , answer
            , authType
        )
        VALUES
        (
              @userId
            , @userName
            , @email
            , ISNULL(@ipaddr, '')
            , ISNULL(@agent, '')
            , ISNULL(@addr, '')
            , ISNULL(@host, '')
            , ISNULL(@country, 'CA')
            , ISNULL(@postal, '')
            , ISNULL(@givenName, '')
            , ISNULL(@familyName, '')
            , HASHBYTES('MD5', CONVERT(VARCHAR(36), NEWID()) + '*oauth')
            , 'oauth'
            , 0x0024
            , 'OAuth'
        );

        SET @isNewUser = 1;
    END

    -- Link the external login to the (new or existing) user.
    INSERT INTO dbo.UserExternalLogin
        ( userId, provider, providerUserId, email, displayName, lastLoginUtc )
    VALUES
        ( @userId, @provider, @providerUserId, LEFT(@email, 128), @displayName, SYSUTCDATETIME() );
END TRY
BEGIN CATCH
    SELECT
          ERROR_NUMBER()    AS ErrorNumber
        , ERROR_SEVERITY()  AS ErrorSeverity
        , ERROR_STATE()     AS ErrorState
        , ERROR_PROCEDURE() AS ErrorProcedure
        , ERROR_LINE()      AS ErrorLine
        , ERROR_MESSAGE()   AS ErrorMessage;
END CATCH
GO
-------------------------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'spSaveSession' AND type = 'P')
    DROP PROCEDURE dbo.spSaveSession
GO

CREATE PROCEDURE dbo.spSaveSession @ipaddr varchar(32), @agent varchar(128)
    , @host varchar(32), @page varchar(MAX), @cookie varchar(64), @sessionId uniqueidentifier OUT
AS
SET NOCOUNT ON
BEGIN TRY
    IF @page LIKE '%PushStation.aspx'
        RETURN
  SET @sessionId = NULL
  DECLARE @tmp TABLE( id uniqueidentifier )
  IF @page NOT IN ('/Default.aspx', '/Resources/wfRiverViewer.aspx')
	  INSERT INTO SessionHandler(  ip4,  userAgent,  host,  startPage ) 
		OUTPUT INSERTED.ID INTO @tmp( id ) VALUES ( @ipaddr, @agent, @host, @page )
  IF EXISTS (SELECT * FROM @tmp ) 
    SELECT TOP 1 @sessionId = id FROM @tmp
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;     
GO

-------------------------------------- -------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'spSaveWeatherState' AND type = 'P')
    DROP PROCEDURE dbo.spSaveWeatherState
GO

CREATE PROCEDURE spSaveWeatherState @condition varchar(255), @placeId int, @mli varchar(64) OUT
WITH EXEC AS CALLER
AS
BEGIN TRY
SET NOCOUNT ON
  SELECT @mli = mli FROM WaterStation WHERE  sid = @placeId
  UPDATE WaterStation SET condition=@condition, wheatherStamp = GETUTCDATE() WHERE sid = @placeId
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;     
GO
------------------------------------------------------------------------------

--  EXEC spStepPushSpeciesFromLakeToStation
-----------------------------------  related push--------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'spStepPushSpeciesFromLakeToStation' AND type = 'P')
    DROP PROCEDURE dbo.spStepPushSpeciesFromLakeToStation
GO

CREATE PROCEDURE spStepPushSpeciesFromLakeToStation
WITH EXEC AS CALLER
AS
BEGIN TRY  
  SET NOCOUNT ON;
  DECLARE @return_value int = -1
    -- push fishes from lakes to station place with the same type
  INSERT dbo.fish_location (station_Id, fish_Id, today ) 
    SELECT id, fish_Id, (CASE WHEN today > 100 THEN 100 ELSE today END ) AS today FROM
    (
        select id, fish_Id, ( MAX((50 * spawnPeriod) + probability * ( today / 100)) ) AS today FROM
        (
            select id, fish_Id, today, spawnPeriod
                 , (CASE WHEN probability > 0.1 THEN ( probability - correction / way_correction ) ELSE probability END) AS probability FROM
            ( 
                select w.id, lf.fish_Id, probability, spawnPeriod,
                    (CASE probability_source_type WHEN 0 then 100 when 1 then 90 when 2 then 75 when 4 then 50 else 0 end) as today,
                    (CASE WHEN tributaries = 1 THEN 0 ELSE 0.1 END) AS correction,            -- probability correction
                    (CASE WHEN m.lake_id = lf.lake_Id THEN 1 ELSE 2 END) AS way_correction      -- outflow increase probability
                    FROM dbo.lake_fish lf
                    left join Tributaries m ON lf.lake_id = m.main_lake_id
                    left join Tributaries s ON lf.lake_id = s.main_lake_id
                    join lake l ON (m.lake_id = lf.lake_Id or s.lake_id = lf.lake_Id)
                    join 
                     (
                        SELECT fish_id, habitat, spawnPeriod, periodStart, periodEnd FROM 
                        (
                          SELECT fish_id, habitat, 0 AS spawnPeriod, periodStart, periodEnd 
                            FROM fish_rule WHERE -1 = periodStart AND -1 = periodEnd
                          UNION ALL
                          SELECT fish_id, habitat, 1 AS spawnPeriod, periodStart, periodEnd 
                            FROM fish_rule WHERE -1 <> periodStart AND -1 <> periodEnd
                        )e WHERE spawnPeriod = (CASE WHEN DATEPART( MM, getdate()) BETWEEN periodStart AND periodEnd THEN 1 ELSE 0 END)
                      )d
                        ON ( d.fish_id = lf.fish_id AND d.habitat = ( l.locType & d.habitat ) )
                    join dbo.WaterStation w ON (w.lakeId  = l.lake_id )

            )c
        )b  group by  id, fish_Id
    ) a
    WHERE NOT EXISTS (SELECT * FROM fish_location fl WHERE fl.station_Id = a.id AND fl.fish_Id = a.fish_Id)

    SET @return_value = @@ROWCOUNT;
    RETURN @return_value;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;     
GO
----------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'spGetPlaceByFish' AND xtype = 'P')
    DROP PROCEDURE dbo.spGetPlaceByFish
GO
-- SELECT sid, name, county, state, lat, lon, today FROM dbo.GetLocations( 'Burbot', 42, -80, 1 )
-- SELECT [name], county, state, lat, lon, today FROM dbo.GetLocations( 'Lake Chub', 42, -80, 1 )  ORDER BY state ASC
create PROCEDURE dbo.spGetPlaceByFish @fishName  varchar(64), @lat float, @lon float, @dist float
AS 
SET NOCOUNT ON
BEGIN TRY
  DECLARE @fishId uniqueidentifier
  DECLARE @tbl TABLE(  mli varchar(64) PRIMARY KEY, county varchar(64), state char(2), country char(2)
                     , location varchar(max), sid int, lat float, lon float, today int, lakeId uniqueidentifier)
  SELECT @fishId = fish_ID FROM dbo.fish WHERE fish_name like @fishName
  INSERT INTO @tbl 
    SELECT  w.mli, w.county, w.state, w.country, w.LocName, w.sid, w.lat, w.lon, f.today , w.lakeId
     FROM dbo.vWaterStation w 
       JOIN dbo.fish_location f ON ( f.station_Id = w.id )
       JOIN dbo.fish       s ON ( f.fish_Id    = s.fish_Id )
      WHERE ( w.lat between (@lat-@dist) AND (@lat+@dist) ) AND (w.lon between (@lon-@dist) AND (@lon+@dist) ) 
           AND s.fish_name like @fishName  
   -- delete  fishes ae not belong to watershield
   DELETE FROM @tbl WHERE country = 'CA' AND state = 'ON' 
      AND mli NOT IN (SELECT w.mli FROM dbo.WaterStation w, Lake_fish l  
       WHERE w.lakeId=l.lake_Id AND l.fish_Id = @fishId AND w.country = 'CA' AND w.state = 'ON')
   SELECT * FROM @tbl
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;     
GO
----------------------------------------------------------------------------------------------------------------------------
----------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_weather_save_city' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_weather_save_city
GO

CREATE PROCEDURE dbo.sp_weather_save_city @city_id int, @city_name nvarchar(32), @lat float, @lon float
                                        , @country char(2), @population int, @mli varchar(64)
WITH EXEC AS CALLER
AS
BEGIN TRY  
  SET NOCOUNT ON;
  DECLARE @return_value int = -1

    IF NOT EXISTS (SELECT * FROM city WHERE @city_name = place 
       AND @country = country  AND ( ABS(lat) BETWEEN ( ABS(CAST(@lat AS INT))-1 ) AND ( ABS(CAST(@lat AS INT))+1 ) ) 
                               AND ( ABS(lon) BETWEEN ( ABS(CAST(@lon AS INT))-1 ) AND ( ABS(CAST(@lon AS INT))+1 ) ) )
    BEGIN
        INSERT INTO city ( place,  state, lat, lon, country, region, city_id, population, stamp )
                VALUES ( @city_name, '  ', @lat, @lon, @country, -1, @city_id, @population, getutcdate()  )
    END ELSE
        IF EXISTS (SELECT * FROM city WHERE @city_name = place 
           AND @country = country  AND ( ABS(lat) BETWEEN ( ABS(CAST(@lat AS INT))-1 ) AND ( ABS(CAST(@lat AS INT))+1 ) ) 
                                   AND ( ABS(lon) BETWEEN ( ABS(CAST(@lon AS INT))-1 ) AND ( ABS(CAST(@lon AS INT))+1 ) ) )
        BEGIN
          UPDATE city SET city_id = @city_id WHERE @city_name = place AND @country = country
            AND ( ABS(lat) BETWEEN ( ABS(CAST(@lat AS INT))-1 ) AND ( ABS(CAST(@lat AS INT))+1 ) ) 
            AND ( ABS(lon) BETWEEN ( ABS(CAST(@lon AS INT))-1 ) AND ( ABS(CAST(@lon AS INT))+1 ) ) 
        END
    UPDATE WaterStation SET city_id = @city_id WHERE mli = @mli
    RETURN @@ROWCOUNT;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH
GO
------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'spGetPlaceByFish_stale' AND xtype = 'P')
    DROP PROCEDURE dbo.spGetPlaceByFish_stale
GO

create PROCEDURE spGetPlaceByFish_stale @fishName  varchar(64), @lat float, @lon float, @dist float
AS     -- exec [dbo].[spGetPlaceByFish] 'burbot', 43, -81, 3
SET NOCOUNT ON    --lat, lon, today, location, sid, country, state, county
  DECLARE @fishId uniqueidentifier = (SELECT TOP 1 fish_id FROM fish WHERE fish_name like @fishName )
  DECLARE @tbl TABLE(  lat float, lon float, today int, location varchar(max), sid int
                     , country char(2), state char(2), county varchar(64))
  INSERT INTO @tbl 
   SELECT lat,  lon , today, LocName, sid, country, state, county FROM
   (
        SELECT  w.lat, w.lon, f.today, w.LocName, w.sid, w.country, w.state, w.county 
         FROM dbo.vWaterStation w 
           JOIN dbo.fish_location f ON ( f.station_Id = w.id )
           JOIN dbo.fish          s ON ( f.fish_Id    = s.fish_Id )
          WHERE  
 --           ( w.lat between (@lat-@dist) AND (@lat+@dist) ) AND (w.lon between (@lon-@dist) AND (@lon+@dist) ) AND 
               s.fish_id = @fishId
   )a
   SELECT lat, lon, today, location, sid, country, state, county FROM @tbl
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_add_tributary' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_add_tributary
GO

-- 1 - left, 2- right, 4 - inflows, 8 - outflows, 16 - source, 32 - mouth
CREATE PROCEDURE sp_add_tributary @Main_Lake_id uniqueidentifier, @Lake_id uniqueidentifier, @side int, @flow int, @lat float, @lon float, @level int
WITH EXEC AS CALLER
AS 
BEGIN TRY  
SET NOCOUNT ON

    IF EXISTS (SELECT * FROM lake WHERE lake_id = @Lake_id AND locType in (1, 8, 8192))
    BEGIN
        INSERT INTO Tributaries (Main_Lake_id, Lake_id, side, lat, lon, elevation) values (@Lake_id, @Main_Lake_id, @side, @lat, @lon, @level);
    END
    ELSE
    BEGIN
        update  Tributaries SET Lake_id = @Main_Lake_id, lat = COALESCE(@lat, lat), lon = COALESCE(@lon, lon) , elevation = COALESCE(@level, elevation)  
            WHERE Main_Lake_id = @Lake_id AND side = 32
    END
    IF @@ROWCOUNT > 0
        UPDATE lake SET stamp = getdate() WHERE lake_id IN (@Main_Lake_id, @Lake_id)
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;        
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'spSaveException' AND xtype = 'P')
    DROP PROCEDURE dbo.spSaveException
GO

create PROCEDURE spSaveException @ip varchar(64), @msg nvarchar(1024), @page_name sysname, @email sysname
AS
SET NOCOUNT ON
BEGIN TRY  
  INSERT INTO LogException( ip, msg, page_name, email ) values (@ip, @msg, @page_name, @email);
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;          
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_add_fish_river' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_add_fish_river
GO

/******
 *  add the fish to the river or update existing with ner fact
 *  @fish_id     uniqueidentifier        - fish identifyer
 *  @lake_id     uniqueidentifier        - lake identifyer
 *  @link        nvarchar(512)          - http link to the source
 *  @created     datetime2              - date when information was entered
 *  @probability int                    - 0 - science documents (high priority), 1- site owner, 2 - paid fishers, 3 - unknown fishers
 *  @note        nvarchar(1024)         - note about fishing
 *
 *  Usage: exec sp_add_fish_river 'F124F917-D11F-4ED9-9B59-863D184CBFED', '1864853F-F9B7-41E7-A66C-3359961AB6A4', 'http://files.ontario.ca/environment-and-energy/fishing/mnr_e001331.pdf', '2014', 0
 *
 */
create PROCEDURE sp_add_fish_river @fish_id uniqueidentifier, @lake_id uniqueidentifier, @link nvarchar(512)
              , @created datetime2 = NULL, @probability int = 0, @note nvarchar(1024)  = null
WITH EXEC AS CALLER
AS 
BEGIN TRY  
SET NOCOUNT ON
    IF @created Is NULL SET @created = '19000101'

    declare @init_prb int = CASE
        WHEN @probability IN (0,1) THEN 100
        WHEN @probability = 2 THEN 90
        WHEN @probability = 3 THEN 75 ELSE 50 END;

    declare @fish uniqueidentifier = ( select fish_id from fish where fish_id = @fish_id );
    declare @lake uniqueidentifier = ( select lake_id from lake where lake_id = @lake_id );

    if ( @fish IS NULL AND @lake IS NULL ) 
    BEGIN
        SET @fish = @lake_id;
        SET @lake = @fish_id;
    END ELSE
    BEGIN
      IF @fish IS NULL
        SET @fish = ( select fish_id from fish where fish_name = @fish_id );
      IF @lake IS NULL
        SET @lake = ( select lake_id from lake where lake_name = @lake_id );
    END
    SET @fish = ( select fish_id from fish where fish_id = @fish_id );
    SET @lake = ( select lake_id from lake where lake_id = @lake_id );

    if ( @fish IS NULL AND @lake IS NULL ) 
    BEGIN
        SET @fish = @lake_id;
        SET @lake = @fish_id;
    END

    IF NOT EXISTS (SELECT link FROM lake_fish WHERE @fish_id = fish_id AND @lake_id = lake_id AND probability_source_type = @probability)
    BEGIN
    INSERT INTO lake_fish (  lake_id,  fish_id, link,   created, probability, probability_source_type, note )
        VALUES            ( @lake_id, @fish_id, @link, @created, @init_prb,   @probability, @note);
    END
    ELSE
    BEGIN
        UPDATE lake_fish SET link = COALESCE(@link, link), note = COALESCE(@note, note), created = getdate()
            WHERE  lake_id = @lake_id AND fish_id = @fish_id AND probability_source_type > @probability;
    END

    SELECT l.lake_name, f.fish_name, l.lake_id, f.fish_id FROM lake l 
        JOIN lake_fish lf ON l.lake_id = lf.lake_Id 
        JOIN fish       f ON f.fish_id = lf.fish_Id 
        WHERE l.lake_id = @lake_id ORDER BY lf.created DESC
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;   
GO
---------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_add_regulation' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_add_regulation
GO

-- add regulation to river/lake
-- http://files.ontario.ca/environment-and-energy/fishing/mnr_e001331.pdf
-- 1 - Fish sanctuary - no fishing
/*
    @zone_id        int                         -- regulation zone 1-17 in Ontario
    @part           nvarchar(255)               -- 'Kenny, Gladman, Flett, Gooderham and Milne Twps. '
    @date_start     varchar(64)                 -- date, could be day of week or special event
    @date_end       varchar(64)                 -- date, could be day of week or special event
    @sport          nvarchar(255)               -- number of fishes for sport license 
    @reacr          nvarchar(255)               -- number of fishes for recreational license license 
    @code           int                         -- code
    @fish_id        uniqueidentifier
    @lake_id        uniqueidentifier
    @link           nvarchar(255)               -- http link to document
    @enter_year     int                         -- year when regualation was published

    EXEC sp_add_regulation 'ON', 10, 'Method: Bow and arrow during daylight hours only', 'May 1', 'July 31', NULL, NULL, NULL, 'D1814745-D6C3-4A95-8503-3C6DFB5B8B21'
        , NULL, 'https://files.ontario.ca/on-con-188/ONCON-188_MNRF_CR_ontario-fishing-regulations-summary-v2.pdf', 2019, 1

    EXEC sp_add_regulation 'ON', 1, '', 'January 1', 'December 31', NULL, NULL, NULL, 'a35109a0-63ba-4bf5-8a25-2e7e39b74f6e'
        , NULL, 'https://www.ontario.ca/page/sport-fishing-variation-order-fisheries-management-zone-1', 2019, 1

    EXEC sp_add_regulation 'ON', 1, '', 'January 1', 'December 31', '5, not more than 1 greater than 40 cm', '2, not more than 1 greater than 40'
        , NULL, 'a35109a0-63ba-4bf5-8a25-2e7e39b74f6e', NULL, 'https://www.ontario.ca/page/sport-fishing-variation-order-fisheries-management-zone-1', 2019, 1

-- select * from regulations
-- delete from regulations

*/

CREATE PROCEDURE dbo.sp_add_regulation @state char(2), @zone_id int, @part nvarchar(255), @date_start varchar(64), @date_end varchar(64)
        , @sport nvarchar(255), @reacr nvarchar(255), @code int
        , @fish_id uniqueidentifier, @lake_id uniqueidentifier, @link nvarchar(255), @enter_year int = NULL, @postview bit = 0
WITH EXEC AS CALLER
AS 
BEGIN TRY  
SET NOCOUNT ON
    IF @enter_year IS NULL
    BEGIN
        SET @enter_year = DATEPART(YEAR, getdate());
    END
    IF @date_start IS NULL 
    BEGIN
        SET @date_start = CAST(DATEPART(YEAR, getdate()) AS varchar(4)) + '0101';
    END
    IF @date_end IS NULL 
    BEGIN
        SET @date_end = CAST(DATEPART(YEAR, getdate()) AS varchar(4)) + '1231';
    END;

    -- set zone to river
    IF @zone_id IS NOt NULL AND @lake_id IS NOT NULL
    BEGIN
        UPDATE Tributaries SET zone = @zone_id WHERE lake_id = @lake_id AND main_lake_id = @lake_id ANd side=32

        exec sp_add_fish_river @fish_id, @lake_id, @link, null, 0, '';
    END
    declare @start date = (SELECT TRY_PARSE(@date_start AS datetime USING 'en-US') );
    declare @end date = (SELECT TRY_PARSE(@date_end AS datetime USING 'en-US') );
    declare @regulations_start  varchar(64), @regulations_end varchar(64);

    declare @sportint int = TRY_CONVERT(int, @sport);
    declare @reacrint int = TRY_CONVERT(int, @reacr);

    IF @start IS NULL
        SET @regulations_start = @date_start;

    IF @end IS NULL
        SET @regulations_end = @date_end;

    declare @idstart int = (SELECT MAX(id) FROM regulations)

--    IF @start IS NOT NULL AND @end IS NOT NULL 
    BEGIN
        insert into regulations ( state, zone_id, fish_id, lake_id, regulations_start, regulations_date_start, regulations_end, regulations_date_end
                                , regulations_part, regulations_sport, regulations_sport_text, regulations_consr, regulations_consr_text, regulations_code, regulations_link) 
                    values      ( @state, @zone_id, @fish_id, @lake_id, @regulations_start, @start, @regulations_end, @end, @part, @sportint, @sport, @reacrint, @reacr, @code, @link);
    END
    If @postview = 1
        SELECT * FROM regulations WHERE @idstart < id OR @idstart IS NULL
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;   
GO
---------------------------------------------------------------------------------------------------------------------------------------------
---------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_MergeLakes' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_MergeLakes
GO

-- Merges a duplicate water body (@fromLake, deleted at the end) into the surviving one (@toLake).
-- Called by hand (envfish-db/tools/lakeeditor.sql, Editor lake merge) and by one-off merge scripts.
-- Rule: the survivor's own values win. The merged row only fills what the survivor lacks, and every row that points
-- at the merged row follows the survivor:
--   lake fields   : empty survivor fields (NULL, or '' for text) take the merged row's; its GUID becomes the survivor's
--                   secondary_id when that is empty; CGNDB / CGNDM: the survivor keeps its keys, takes the merged row's
--                   into the empty slots
--   own points    : source to source, mouth to mouth (side 16 / 32): the survivor keeps its point and fills its empty
--                   attributes; a survivor point linked to nothing gives way to the merged row's linked one (with its
--                   point), so a lake keeps its outflow river; a missing survivor point is taken over
--   links         : other water bodies' source / mouth rows and Lake.source / Lake.mouth -> survivor (never a self link)
--   lake_fish     : species the survivor lacks (same fish + probability) are inserted, so TR_insLakes_Fish raises IsFish
--                   and adds fish_location for its stations; a shared one keeps the survivor's row; lake_bytefish follows
--   Lake_State    : a month the survivor has keeps its values and fills NULLs; other months move
--   Lake.line_m   : the larger of the two (gen_line_m.py later sets it from envmap's merged shapes)
--   user_follow   : followers of the merged row follow the survivor; an account that follows both keeps one row, with the
--                   earlier date
--   other tables  : WaterStation, spot, fish_spot, user_spot, catch_memo, lake_comment, catch_pending_fish, zone_regulations,
--                   regulations, fish_record, fish_Rule, lake_image (duplicates of a survivor row are dropped where a
--                   unique key would refuse them)
-- Not here, two MySQL halves to run after this merge with the same water bodies:
--   news.lake_id (news lives in MySQL): CALL sp_MergeLakes('<fromLake>', '<toLake>') (mysql/script02_Proc.sql);
--   shapes, dams, waterfalls, map files (MySQL envmap, group D): CALL sp_merge_lakes('<fromLake>', '<toLake>', @r)
--     (mysql/envmap/script02_Proc.sql; us_import/gen_merge_envmap.py writes it for a merge batch), then
--     barrier_angle.py --update --lakes for the survivors.
-- envdata's station.lake_id follows WaterStation by itself (the hourly full station mirror).
-- One transaction (a savepoint inside a caller's); any error rolls the merge back and is raised. A merged row that is
-- already gone is a no-op; a missing survivor or the same id twice is an error.
create PROCEDURE dbo.sp_MergeLakes @fromLake uniqueidentifier, @toLake uniqueidentifier
WITH EXEC AS CALLER
AS
SET NOCOUNT ON;
DECLARE @ownTran bit = 0;      -- 1 when this procedure opened the transaction itself
DECLARE @saved   bit = 0;      -- 1 when it marked a savepoint inside a caller's transaction
-- input checks: raised before anything is written (their own message says what is wrong)
IF @fromLake IS NULL OR @toLake IS NULL
BEGIN
    RAISERROR('sp_MergeLakes: both water-body ids are required', 16, 1);
    RETURN;
END
IF @fromLake = @toLake
BEGIN
    RAISERROR('sp_MergeLakes: a water body cannot be merged into itself', 16, 1);
    RETURN;
END
IF NOT EXISTS (SELECT 1 FROM dbo.lake WHERE lake_id = @fromLake)
    RETURN;                                                -- already merged: a re-run changes nothing
IF NOT EXISTS (SELECT 1 FROM dbo.lake WHERE lake_id = @toLake)
BEGIN
    RAISERROR('sp_MergeLakes: the surviving water body does not exist', 16, 1);
    RETURN;
END
BEGIN TRY

    -- ROLLBACK undoes only the outermost BEGIN TRANSACTION, so inside a caller's transaction use a savepoint
    IF @@TRANCOUNT = 0
    BEGIN
        BEGIN TRANSACTION;
        SET @ownTran = 1;
    END
    ELSE
    BEGIN
        SAVE TRANSACTION merge_lakes;
        SET @saved = 1;
    END

    -- 1. lake fields: the survivor's win, the merged row fills the gaps (IsFish / noFish follow lake_fish's triggers)
    UPDATE t SET
          link             = COALESCE(NULLIF(t.link, N''), s.link)
        , length           = COALESCE(t.length, s.length)
        , depth            = COALESCE(t.depth, s.depth)
        , width            = COALESCE(t.width, s.width)
        , old_id           = COALESCE(NULLIF(t.old_id, ''), s.old_id)
        , basin            = COALESCE(NULLIF(t.basin, ''), s.basin)
        , descript         = COALESCE(NULLIF(t.descript, N''), s.descript)
        , regulations      = COALESCE(NULLIF(t.regulations, N''), s.regulations)
        , link_reg         = COALESCE(NULLIF(t.link_reg, N''), s.link_reg)
        , drainage         = COALESCE(NULLIF(t.drainage, N''), s.drainage)
        , Discharge        = COALESCE(NULLIF(t.Discharge, N''), s.Discharge)
        , watershield      = COALESCE(NULLIF(t.watershield, N''), s.watershield)
        , fishing          = COALESCE(NULLIF(t.fishing, N''), s.fishing)
        , Volume           = COALESCE(t.Volume, s.Volume)
        , Shoreline        = COALESCE(t.Shoreline, s.Shoreline)
        , surface          = COALESCE(t.surface, s.surface)
        , lake_road_access = COALESCE(NULLIF(t.lake_road_access, N''), s.lake_road_access)
        , geom             = CASE WHEN t.geom IS NULL THEN s.geom ELSE t.geom END
        , native           = COALESCE(NULLIF(t.native, N''), s.native)
        , isWell           = COALESCE(t.isWell, s.isWell)
        , french_name      = COALESCE(NULLIF(t.french_name, N''), s.french_name)
        , alt_name         = COALESCE(NULLIF(t.alt_name, N''), s.alt_name)
        , isolated         = COALESCE(t.isolated, s.isolated)
        , former_name      = COALESCE(NULLIF(t.former_name, N''), s.former_name)
        , spanish_name     = COALESCE(NULLIF(t.spanish_name, N''), s.spanish_name)
        , original_name    = COALESCE(NULLIF(t.original_name, N''), s.original_name)
        , state_id         = COALESCE(NULLIF(t.state_id, ''), s.state_id)
        , secondary_id     = COALESCE(t.secondary_id, @fromLake)
        , line_m           = CASE WHEN s.line_m > ISNULL(t.line_m, 0) THEN s.line_m ELSE t.line_m END
    FROM dbo.lake t JOIN dbo.lake s ON s.lake_id = @fromLake
    WHERE t.lake_id = @toLake;

    -- CGNDB keys (one per province): the target keeps its own, then takes the source's into the empty slots,
    -- CGNDB first, then CGNDM (Reindeer Lake: MB GAWWT + SK HAINF). The source's keys are cleared first --
    -- UK_lake_CGNDB / UK_lake_CGNDM refuse one key on two rows. A third distinct key cannot be kept.
    DECLARE @codes TABLE (ord int IDENTITY, code varchar(10));
    INSERT INTO @codes (code)
        SELECT v.code FROM dbo.lake l CROSS APPLY (VALUES (1, l.CGNDB), (2, l.CGNDM)) v(n, code)
         WHERE l.lake_id = @toLake AND NULLIF(RTRIM(v.code), '') IS NOT NULL ORDER BY v.n;
    INSERT INTO @codes (code)
        SELECT v.code FROM dbo.lake l CROSS APPLY (VALUES (1, l.CGNDB), (2, l.CGNDM)) v(n, code)
         WHERE l.lake_id = @fromLake AND NULLIF(RTRIM(v.code), '') IS NOT NULL
           AND v.code NOT IN (SELECT code FROM @codes) ORDER BY v.n;
    UPDATE dbo.lake SET CGNDB = NULL, CGNDM = NULL WHERE lake_id = @fromLake;
    UPDATE dbo.lake SET CGNDB = (SELECT code FROM @codes WHERE ord = 1)
                      , CGNDM = (SELECT code FROM @codes WHERE ord = 2)
     WHERE lake_id = @toLake;

    -- 2. links of other water bodies (and the survivor's own point linked to the merged row) -> survivor;
    --    TR_UPD_Tributaries sets their Lake.source / Lake.mouth
    UPDATE dbo.Tributaries SET Lake_id = @toLake WHERE Lake_id = @fromLake AND Main_Lake_id <> @fromLake;
    UPDATE dbo.lake SET mouth  = @toLake WHERE mouth  = @fromLake AND lake_id NOT IN (@fromLake, @toLake);
    UPDATE dbo.lake SET source = @toLake WHERE source = @fromLake AND lake_id NOT IN (@fromLake, @toLake);

    -- 3. own points, side by side (UK_Tributaries_Source / _Mouth: one per water body and side)
    DECLARE @side int = 16;
    WHILE @side IN (16, 32)
    BEGIN
        IF EXISTS (SELECT 1 FROM dbo.Tributaries WHERE Main_Lake_id = @fromLake AND side = @side)
        BEGIN
            -- a survivor point linked to nothing gives way to the merged row's linked point
            DELETE t FROM dbo.Tributaries t
             WHERE t.Main_Lake_id = @toLake AND t.side = @side AND t.Lake_id = @toLake
               AND EXISTS (SELECT 1 FROM dbo.Tributaries f WHERE f.Main_Lake_id = @fromLake AND f.side = @side
                                                            AND f.Lake_id NOT IN (@fromLake, @toLake));
            IF EXISTS (SELECT 1 FROM dbo.Tributaries WHERE Main_Lake_id = @toLake AND side = @side)
                UPDATE t SET
                      lat          = CASE WHEN t.lat IS NULL THEN f.lat ELSE t.lat END
                    , lon          = CASE WHEN t.lat IS NULL THEN f.lon ELSE t.lon END
                    , State        = CASE WHEN t.lat IS NULL THEN COALESCE(f.State, t.State) ELSE COALESCE(t.State, f.State) END
                    , Country      = CASE WHEN t.lat IS NULL THEN COALESCE(f.Country, t.Country) ELSE COALESCE(t.Country, f.Country) END
                    , location     = COALESCE(NULLIF(t.location, N''), f.location)
                    , elevation    = COALESCE(t.elevation, f.elevation)
                    , zone         = COALESCE(t.zone, f.zone)
                    , city         = COALESCE(NULLIF(t.city, N''), f.city)
                    , county       = COALESCE(NULLIF(t.county, N''), f.county)
                    , descript     = COALESCE(NULLIF(t.descript, N''), f.descript)
                    , district     = COALESCE(NULLIF(t.district, N''), f.district)
                    , municipality = COALESCE(NULLIF(t.municipality, N''), f.municipality)
                    , region       = COALESCE(NULLIF(t.region, N''), f.region)
                    , coast        = COALESCE(NULLIF(t.coast, ''), f.coast)
                    , road         = COALESCE(NULLIF(t.road, N''), f.road)
                FROM dbo.Tributaries t JOIN dbo.Tributaries f ON f.Main_Lake_id = @fromLake AND f.side = @side
                WHERE t.Main_Lake_id = @toLake AND t.side = @side;
            ELSE
                UPDATE dbo.Tributaries
                   SET Main_Lake_id = @toLake, Lake_id = CASE WHEN Lake_id = @fromLake THEN @toLake ELSE Lake_id END
                 WHERE Main_Lake_id = @fromLake AND side = @side;
        END
        SET @side = @side * 2;
    END
    -- other rows the merged row owns (not its source / mouth)
    UPDATE dbo.Tributaries SET Main_Lake_id = @toLake
     WHERE Main_Lake_id = @fromLake AND Lake_id <> @fromLake AND side NOT IN (16, 32);
    DELETE FROM dbo.Tributaries WHERE Main_Lake_id = @fromLake;
    -- the survivor never flows into / out of itself or the merged row
    UPDATE dbo.lake SET mouth  = NULL WHERE lake_id = @toLake AND mouth  IN (@fromLake, @toLake);
    UPDATE dbo.lake SET source = NULL WHERE lake_id = @toLake AND source IN (@fromLake, @toLake);

    -- 4. fish: a shared row (same fish + probability) stays the survivor's and takes the bytefish months it lacks
    INSERT INTO dbo.lake_bytefish (lake_fish_id, month, bytefish1_id, bytefish2_id, bytefish3_id)
        SELECT t.lake_fish_id, b.month, b.bytefish1_id, b.bytefish2_id, b.bytefish3_id
          FROM dbo.lake_fish s
          JOIN dbo.lake_fish t ON t.lake_Id = @toLake AND t.fish_Id = s.fish_Id AND t.probability = s.probability
          JOIN dbo.lake_bytefish b ON b.lake_fish_id = s.lake_fish_id
         WHERE s.lake_Id = @fromLake
           AND NOT EXISTS (SELECT 1 FROM dbo.lake_bytefish x WHERE x.lake_fish_id = t.lake_fish_id AND x.month = b.month);
    DECLARE @newFish TABLE (lake_fish_id uniqueidentifier, fish_Id uniqueidentifier, probability tinyint);
    INSERT INTO dbo.lake_fish (lake_Id, fish_Id, created, link, probability, probability_source_type, spawn,
                               tributaries, forbidden, Distribution, note, status, method, last_catch, stamp)
        OUTPUT inserted.lake_fish_id, inserted.fish_Id, inserted.probability INTO @newFish
        SELECT @toLake, s.fish_Id, s.created, s.link, s.probability, s.probability_source_type, s.spawn,
               s.tributaries, s.forbidden, s.Distribution, s.note, s.status, s.method, s.last_catch, s.stamp
          FROM dbo.lake_fish s
         WHERE s.lake_Id = @fromLake
           AND NOT EXISTS (SELECT 1 FROM dbo.lake_fish t WHERE t.lake_Id = @toLake AND t.fish_Id = s.fish_Id
                                                           AND t.probability = s.probability);
    INSERT INTO dbo.lake_bytefish (lake_fish_id, month, bytefish1_id, bytefish2_id, bytefish3_id)
        SELECT n.lake_fish_id, b.month, b.bytefish1_id, b.bytefish2_id, b.bytefish3_id
          FROM @newFish n
          JOIN dbo.lake_fish s ON s.lake_Id = @fromLake AND s.fish_Id = n.fish_Id AND s.probability = n.probability
          JOIN dbo.lake_bytefish b ON b.lake_fish_id = s.lake_fish_id;
    DELETE FROM dbo.lake_fish WHERE lake_Id = @fromLake;   -- FK_lake_bytefish cascades the old bytefish rows

    -- 5. water state by month
    UPDATE t SET
          PH = COALESCE(t.PH, s.PH), phosphorus = COALESCE(t.phosphorus, s.phosphorus), TDS = COALESCE(t.TDS, s.TDS)
        , Conductivity = COALESCE(t.Conductivity, s.Conductivity), Alkalinity = COALESCE(t.Alkalinity, s.Alkalinity)
        , Hardness = COALESCE(t.Hardness, s.Hardness), Sodium = COALESCE(t.Sodium, s.Sodium)
        , Chloride = COALESCE(t.Chloride, s.Chloride), Bicarbonate = COALESCE(t.Bicarbonate, s.Bicarbonate)
        , transparency = COALESCE(t.transparency, s.transparency), oxygen = COALESCE(t.oxygen, s.oxygen)
        , Salinity = COALESCE(t.Salinity, s.Salinity), clarity = COALESCE(t.clarity, s.clarity)
        , velocity = COALESCE(t.velocity, s.velocity), water_degree = COALESCE(t.water_degree, s.water_degree)
        , air_degree = COALESCE(t.air_degree, s.air_degree), cold_cool = COALESCE(t.cold_cool, s.cold_cool)
        , flow_stand = COALESCE(t.flow_stand, s.flow_stand)
    FROM dbo.Lake_State t JOIN dbo.Lake_State s ON s.Lake_id = @fromLake AND s.month = t.month
    WHERE t.Lake_id = @toLake;
    DELETE s FROM dbo.Lake_State s
     WHERE s.Lake_id = @fromLake AND EXISTS (SELECT 1 FROM dbo.Lake_State t WHERE t.Lake_id = @toLake AND t.month = s.month);
    UPDATE dbo.Lake_State SET Lake_id = @toLake WHERE Lake_id = @fromLake;

    -- 6. everything else that points at the merged row (shapes and barriers: envmap's sp_merge_lakes, see the header)
    UPDATE dbo.WaterStation       SET lakeid = @toLake                     WHERE lakeid = @fromLake;
    UPDATE dbo.spot               SET lake_id = @toLake                    WHERE lake_id = @fromLake;
    UPDATE dbo.fish_spot          SET lake_id = @toLake                    WHERE lake_id = @fromLake;
    UPDATE dbo.user_spot          SET user_spot_lake_id = @toLake          WHERE user_spot_lake_id = @fromLake;
    UPDATE dbo.catch_memo         SET catch_memo_lake_id = @toLake         WHERE catch_memo_lake_id = @fromLake;
    UPDATE dbo.lake_comment       SET lake_comment_lakeid = @toLake        WHERE lake_comment_lakeid = @fromLake;
    UPDATE dbo.catch_pending_fish SET catch_pending_fish_lake_id = @toLake WHERE catch_pending_fish_lake_id = @fromLake;
    UPDATE dbo.zone_regulations   SET lake_id = @toLake                    WHERE lake_id = @fromLake;
    UPDATE dbo.fish_Rule          SET lake_id = @toLake                    WHERE lake_id = @fromLake;
    UPDATE dbo.lake_image         SET lake_image_ownerid = @toLake         WHERE lake_image_ownerid = @fromLake;
    -- unique keys that include the lake: drop the merged row's duplicates of a survivor row, move the rest
    UPDATE k SET user_follow_created = f.user_follow_created
      FROM dbo.user_follow k
      JOIN dbo.user_follow f ON f.user_follow_userid = k.user_follow_userid AND f.user_follow_kind = 1 AND f.user_follow_target = @fromLake
     WHERE k.user_follow_kind = 1 AND k.user_follow_target = @toLake AND f.user_follow_created < k.user_follow_created;
    DELETE f FROM dbo.user_follow f
     WHERE f.user_follow_kind = 1 AND f.user_follow_target = @fromLake
       AND EXISTS (SELECT 1 FROM dbo.user_follow k WHERE k.user_follow_userid = f.user_follow_userid
                                                     AND k.user_follow_kind = 1 AND k.user_follow_target = @toLake);
    UPDATE dbo.user_follow SET user_follow_target = @toLake WHERE user_follow_kind = 1 AND user_follow_target = @fromLake;
    DELETE r FROM dbo.fish_record r
     WHERE r.lake_id = @fromLake
       AND EXISTS (SELECT 1 FROM dbo.fish_record k WHERE k.lake_id = @toLake AND k.fish_id = r.fish_id AND k.stamp = r.stamp);
    UPDATE dbo.fish_record SET lake_id = @toLake WHERE lake_id = @fromLake;
    DELETE r FROM dbo.regulations r                        -- UIX_reg_no_fish / UIX_reg_with_fish (NULLs compare equal)
     WHERE r.Lake_id = @fromLake
       AND EXISTS (SELECT 1 FROM dbo.regulations k
                    WHERE k.Lake_id = @toLake
                      AND EXISTS (SELECT k.reg_year, k.country, k.state, k.zone_id, k.fish_id, k.regulations_part,
                                         k.resident_type, k.regulations_date_start
                                  INTERSECT
                                  SELECT r.reg_year, r.country, r.state, r.zone_id, r.fish_id, r.regulations_part,
                                         r.resident_type, r.regulations_date_start));
    UPDATE dbo.regulations SET Lake_id = @toLake WHERE Lake_id = @fromLake;

    -- 8. the merged row (TR_DEL_Lake removes whatever of its own is left)
    DELETE FROM dbo.lake WHERE lake_id = @fromLake;

    IF @ownTran = 1 COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    -- what went wrong, as a result row (where and why); then the merge is undone and the error raised
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
    IF @ownTran = 1 AND @@TRANCOUNT > 0
        ROLLBACK TRANSACTION;
    ELSE IF @saved = 1 AND XACT_STATE() = 1
        ROLLBACK TRANSACTION merge_lakes;           -- only this merge's writes; a doomed (-1) transaction is the caller's
    THROW;
END CATCH;
GO
---------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_update_fish_general' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_update_fish_general
GO

create PROCEDURE sp_update_fish_general @fish_id uniqueidentifier, @locked bit, @editor uniqueidentifier, @fish_description nvarchar(2048), @fish_uses nvarchar(2048)
AS
SET NOCOUNT ON
BEGIN TRY  
    UPDATE dbo.fish Set stamp = GETUTCDATE(), locked = @locked, editor=@editor, descrip = @fish_description, uses = @fish_uses
        WHERE fish_id =  @fish_Id;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH
GO
---------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_update_interval' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_update_interval
GO

create PROCEDURE dbo.sp_update_interval @parent_id uniqueidentifier, @type int, @min float, @max float, @low float=null, @avg float=null, @high float=null
AS
SET NOCOUNT ON
BEGIN TRY  
    IF @parent_id IS NOt NULL AND @type IS NOT NULL
    BEGIN
        IF NOT EXISTS (SELECT * FROM real_interval WHERE ri_parent_id = @parent_id AND ri_type = @type)
        BEGIN
            INSERT INTO real_interval (ri_parent_id, ri_type, ri_min, ri_max, ri_low, ri_avg, ri_high, ri_stamp)
                VALUES (@parent_id, @type, @min, @max, @low, @avg, @high, getdate())
        END
        ELSE
        BEGIN
            UPDATE real_interval SET ri_max=@max, ri_min=@min, ri_low = @low, ri_high = @high, ri_avg = @avg, ri_stamp=getdate()
                WHERE ri_parent_id = @parent_id AND ri_type = @type
        END
    END
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH
GO
---------------------------------------------------------------------------------------------------------------------------------------------
-- Caller: FishFind.Web.Features.Species.NativeFishHabitatCommands.
-- Ports TFishEditor.SaveFishEditData / SaveFishEditFishRules / ButtonSubmit_Click.
-- The caller owns the transaction. Legacy best-effort phases and interval error rows
-- are retained: one failed interval does not skip the following interval saves.
IF OBJECT_ID(N'dbo.sp_fish_habitat_save',N'P') IS NOT NULL
    DROP PROCEDURE dbo.sp_fish_habitat_save
GO
CREATE PROCEDURE dbo.sp_fish_habitat_save @fish uniqueidentifier,@editor uniqueidentifier,@body nvarchar(max)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @name nvarchar(max),@latin nvarchar(max),@alt nvarchar(max),@distribution nvarchar(max);
    SELECT @name=name,@latin=latin,@alt=altName,@distribution=distribution FROM OPENJSON(@body)
        WITH(name nvarchar(max),latin nvarchar(max),altName nvarchar(max),distribution nvarchar(max));
    -- Raw empty input is filtered by the caller; whitespace is trimmed to an empty
    -- string by TValue and still follows the original save path.
    IF @name IS NULL RETURN;
    DECLARE @parent uniqueidentifier=(SELECT id FROM dbo.fish_Rule WHERE fish_id=@fish AND periodStart=-1 AND periodEnd=-1);
    BEGIN TRY
        UPDATE dbo.fish SET fish_name=@name,alt_name=@alt,
            fish_latin=@latin,stamp=GETUTCDATE(),
            water_type=ISNULL(TRY_CONVERT(int,JSON_VALUE(@body,'$.waterType')),0),
            fish_Type=ISNULL(TRY_CONVERT(int,JSON_VALUE(@body,'$.fishType')),0),
            fish_ability=ISNULL(TRY_CONVERT(int,JSON_VALUE(@body,'$.ability')),0),
            fish_home_range=TRY_CONVERT(int,JSON_VALUE(@body,'$.homeRange')),
            fish_distribution_area=@distribution
        WHERE fish_id=@fish;
    END TRY
    BEGIN CATCH
        SELECT ERROR_NUMBER() ErrorNumber,ERROR_SEVERITY() ErrorSeverity,ERROR_STATE() ErrorState,
            ERROR_PROCEDURE() ErrorProcedure,ERROR_LINE() ErrorLine,ERROR_MESSAGE() ErrorMessage;
    END CATCH;
    BEGIN TRY
        DECLARE @userName varchar(128)='system';
        IF @editor IS NOT NULL AND @editor<>'00000000-0000-0000-0000-000000000000'
            -- GetSingleString answered an unknown account with an empty name.
            SET @userName=ISNULL((SELECT TOP 1 userName FROM dbo.Users WHERE id=@editor),'');
        UPDATE dbo.fish_Rule SET habitat=ISNULL(TRY_CONVERT(int,JSON_VALUE(@body,'$.habitat')),0),
            feedsOver=ISNULL(TRY_CONVERT(int,JSON_VALUE(@body,'$.feedsOver')),0),
            react_color=ISNULL(TRY_CONVERT(int,JSON_VALUE(@body,'$.reactColor')),0),
            locked=CASE WHEN JSON_VALUE(@body,'$.locked')='true' THEN 1 ELSE 0 END,
            editor=@userName,stamp=GETUTCDATE()
        -- Legacy repeats periodStart=-1; do not silently narrow this to periodEnd=-1.
        WHERE fish_id=@fish AND periodStart=-1;
    END TRY
    BEGIN CATCH
        SELECT ERROR_NUMBER() ErrorNumber,ERROR_SEVERITY() ErrorSeverity,ERROR_STATE() ErrorState,
            ERROR_PROCEDURE() ErrorProcedure,ERROR_LINE() ErrorLine,ERROR_MESSAGE() ErrorMessage;
    END CATCH;
    IF @parent IS NOT NULL
    BEGIN
        DECLARE @type int,@min float,@low float,@avg float,@high float,@max float;
        DECLARE intervals CURSOR LOCAL FAST_FORWARD FOR
            SELECT type,min,low,avg,high,max FROM OPENJSON(@body,'$.intervals')
            WITH(type int,min float,low float,avg float,high float,max float)
            WHERE type IN(3,9,17,25,33,41,49,57,65,73);
        OPEN intervals;
        FETCH NEXT FROM intervals INTO @type,@min,@low,@avg,@high,@max;
        WHILE @@FETCH_STATUS=0
        BEGIN
            EXEC dbo.sp_update_interval @parent,@type,@min,@max,@low,@avg,@high;
            FETCH NEXT FROM intervals INTO @type,@min,@low,@avg,@high,@max;
        END
        CLOSE intervals;
        DEALLOCATE intervals;
    END
END
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_update_fish' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_update_fish
GO

-- 1 - sport, 2 - Coarse, 4 - commersial, 8 - invading, 128 - migrate pattern (inverted logic by default)
create PROCEDURE dbo.sp_update_fish @fish_Id uniqueidentifier
   , @habitat int,  @feedsOver int
   , @veL float, @veH float, @locked bit, @editor uniqueidentifier
   , @depthMin   float, @depthMax float
   , @react_color int
AS
SET NOCOUNT ON
BEGIN TRY  
    declare @instance_id uniqueidentifier = (SELECT TOP 1 id FROM dbo.fish_Rule WHERE fish_Id = @fish_Id AND periodStart = -1 AND periodEnd = -1);
    if( @instance_id is not null )
    BEGIN
        UPDATE dbo.fish_Rule SET  locked=@locked, editor=@editor, habitat = @habitat,  feedsOver = @feedsOver WHERE @instance_id = id
    END
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;     
GO
---------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_update_fish_spawn' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_update_fish_spawn
GO

/*
* save period settings for fish spawn
* called from SavePeriodSpawn
*/
create PROCEDURE sp_update_fish_spawn @fish_id uniqueidentifier, @spawn_period_start int, @spawn_period_end int
   , @spawn_at int, @spawn_over int, @locked bit, @editor uniqueidentifier
   , @veL float, @veH float, @depthMin   float, @depthMax float
   
AS
SET NOCOUNT ON
BEGIN TRY  
  IF ( @spawn_period_start BETWEEN 1 AND 12 ) AND ( @spawn_period_end BETWEEN @spawn_period_start AND 12)
  BEGIN
    UPDATE dbo.fish Set stamp = GETUTCDATE() WHERE fish_id =  @fish_Id;

    declare @instance_id uniqueidentifier = (SELECT TOP 1 id FROM dbo.fish_Rule WHERE fish_Id = @fish_Id AND periodStart <> -1 AND periodEnd <> -1);
    if( @instance_id is null )
    BEGIN
        INSERT INTO fish_Rule (fish_Id, periodStart, periodEnd, id) values (@fish_id, @spawn_period_start, @spawn_period_end, newid())
        SET @instance_id = (SELECT TOP 1 id FROM dbo.fish_Rule WHERE fish_Id = @fish_Id AND periodStart <> -1 AND periodEnd <> -1);
    END

    IF  @instance_id IS NOt NULL
    BEGIN
        UPDATE dbo.fish_Rule 
            SET periodStart = @spawn_period_start, periodEnd = @spawn_period_end, stamp = GETUTCDATE(), habitat = @spawn_at, spawnsOver = @spawn_over, locked = @locked, editor=@editor
            FROM dbo.fish_Rule WHERE fish_Id = @fish_Id AND periodStart <> -1 AND periodEnd <> -1
    END
  END
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH
GO
---------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_save_fish_spawn_general' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_save_fish_spawn_general
GO

/*
* save general settings for fish spawn
* called from SaveGeneralSpawn
*/
create PROCEDURE sp_save_fish_spawn_general @fish_id uniqueidentifier, @age_female int, @age_male int, @egg_min int, @egg_max int
                                           , @desc nvarchar(max), @location nvarchar(max), @strategy nvarchar(max)
AS
SET NOCOUNT ON
BEGIN TRY  
    IF( NOT EXISTS (SELECT * FROM fish_spawn WHERE fish_id = @fish_id ))
    BEGIN
        INSERT INTO fish_spawn (fish_id, fish_spawn_age_female, fish_spawn_age_male
                  , fish_spawn_eggs_min, fish_spawn_eggs_max, fish_spawn_description, fish_spawn_location, reproductive_strategy)
            VALUES (@fish_id, @age_female, @age_male, @egg_min, @egg_max, @desc, @location, @strategy);
    END
    ELSE
    BEGIN
        UPDATE fish_spawn SET fish_spawn_age_female = @age_female, fish_spawn_age_male = @age_male
        , fish_spawn_eggs_min = @egg_min, fish_spawn_eggs_max = @egg_max
        , fish_spawn_description = @desc, fish_spawn_location = @location, reproductive_strategy=@strategy
        , fish_spawn_stamp = getdate() WHERE fish_id = @fish_id
    END
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH
GO
---------------------------------------------------------------------------------------------------------------------------------------------
-- dbo.sp_weather_forecast16 RETIRED (2026-08-11).
-- The OpenWeatherMap 16-day forecast writer. Two reasons it went:
--   * its INSERT omitted three NOT NULL columns of dbo.weather_Forecast (link, gpfDay, gpfNight),
--     so it could never insert a row - on production either;
--   * it called dbo.fn_direction_by_win_degree, a function that exists in no database.
-- No caller in any repository; forecasts are collected through dbo.ows_meteo / dbo.sp_ows_meteo
-- and read through dbo.fn_plot_weather / dbo.fn_station_weather_today today.
-- An older copy in scriptA100_fillForecast.sql (legacy column names maxWin/degree/direction) was
-- removed at the same time. The DROP is kept so an existing database sheds the dead procedure.
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_weather_forecast16' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_weather_forecast16
GO
---------------------------------------------------------------------------------------------------------------------------------------------
-- dbo.sp_weather_station RETIRED (2026-08-11).
-- It inserted into a table dbo.Weather_station that exists in NO database - not in a fresh build
-- and not on production - so every call has always ended in its own CATCH block, and its only
-- other statement (UPDATE WaterStation SET weather_station_id = ...) was already commented out.
-- No caller in any repository, and unlike UScode / fn_Parser there was nothing on production to
-- restore it from. Weather stations are handled by dbo.weather_gov_station +
-- dbo.sp_save_weather_gov_station and dbo.weather_station_coverage today.
-- The DROP is kept so an existing database sheds the dead procedure.
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_weather_station' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_weather_station
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'spAddExtUser' AND xtype = 'P')
    DROP PROCEDURE dbo.spAddExtUser
GO

create PROCEDURE spAddExtUser @userName  varchar(64), @psw varchar(128),     @titul nvarchar(32)
    , @firstName nvarchar(64), @lastName nvarchar(64), @email varchar(128), @postal varchar(16)
    , @userId uniqueidentifier
AS
SET NOCOUNT ON
BEGIN TRY  
  DECLARE @hash bigint = NULL
  INSERT INTO Users( userName,  psw,                                 titul,  firstName,  lastName,  email
                   , postal,    access, question, answer, id ) 
            VALUES ( @userName, HashBytes('MD5', @psw + '*solt'),    @titul, @firstName, @lastName, @email
                   , @postal,   1,      N'Type your original email', HashBytes('MD5', @email + '+zuker'), @userId )
  SELECT @hash = CAST(psw AS bigint) FROM Users WHERE id =  @userId
  IF @hash IS NOT NULL
    SELECT @userId AS userId, @hash AS [hash]
  ELSE
    SELECT '00000000-0000-0000-0000-000000000000' AS userId, 0 AS [hash]
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;     
GO
---------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'spAddUser' AND xtype = 'P')
    DROP PROCEDURE dbo.spAddUser
GO

create PROCEDURE spAddUser @userName  varchar(64), @psw varchar(128),     @titul nvarchar(32)
    , @firstName nvarchar(64), @lastName nvarchar(64), @email varchar(128), @postal varchar(16)
    , @subs BIT, @question nvarchar(64), @answer nvarchar(64), @cell bigint, @userId uniqueidentifier OUT
AS
SET NOCOUNT ON
BEGIN TRY  
  SET @userId = NULL
  DECLARE @tmp TABLE( id uniqueidentifier )
  INSERT INTO Users( userName, psw, titul, firstName, lastName, email, postal, subs, question, answer, cell ) 
  OUTPUT INSERTED.ID INTO @tmp( id )
                     VALUES ( @userName, HashBytes('MD5', @psw + '*solt'), @titul, @firstName, @lastName, @email
                     , @postal, @subs, @question, HashBytes('MD5', @answer + '+zuker'), @cell )
  IF EXISTS (SELECT * FROM @tmp ) 
    SELECT TOP 1 @userId = id FROM @tmp
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;     
GO
---------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'spPushSpeciesFromLakeToStation' AND xtype = 'P')
    DROP PROCEDURE dbo.spPushSpeciesFromLakeToStation
GO

-- exec spPushSpeciesFromLakeToStation 
create PROCEDURE spPushSpeciesFromLakeToStation 
WITH EXEC AS CALLER
AS
BEGIN TRY  
  SET NOCOUNT ON;
  DECLARE @return_value int = -1
    -- push fishes from lakes to station place
    insert dbo.fish_location (station_Id, fish_Id, probability, today )
        select id, fish_Id, today, today FROM
        (
            select id, fish_Id, max(today) AS today FROM
            (
              select w.id, f.fish_Id, probability, 
                (CASE [probability_source_type] WHEN 0 then 100 when 1 then 90 when 2 then 75 when 4 then 50 else 0 end) as today
                from  [dbo].[lake_fish] f
                  join [dbo].[WaterStation] w on (w.[lakeId]  = f.[lake_id] )
            )b  group by  id, fish_Id
        ) a
        WHERE NOT EXISTS (SELECT * FROM fish_location fl WHERE fl.station_Id = a.id AND fl.fish_Id = a.fish_Id)
    SET @return_value = @@ROWCOUNT;
    RETURN @return_value;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;     
GO
---------------------------------------------------------------------------------------------------------------------------------------------
-- (A second, byte-identical copy of dbo.spSaveUser used to sit here. Because this script is
-- concatenated and executed top-to-bottom, it silently replaced the documented definition above,
-- so any edit made there was thrown away on every build. Removed 2026-09-04 -- the single
-- definition now lives next to spTestUser / spOAuthLoginOrCreateUser with the other account procs.)
---------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_add_fish_image' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_add_fish_image
GO

/******
 * on page EditFishZoo save image to fish_image and set id to repalted form table: fish_zoo
 * depend on fn_river_view
 *
 * INPUT PARAMETERS:
 *
 *    @@lake_id   uniqueidentifier  - a lake guid
 *    @image      image             - actual image
 *    @tablename  sysname           - this table will be update to related id
 *    @colname    sysname           - this @tablename.column will be update to related id
 *
 *  Usage:
            EXEC sp_add_fish_image 'f83d9508-bf50-41b8-b22c-7accbb6713dd', 0xFF, N'fish_zoo', N'fish_zoo_image', 1, 0, N'source', N'author', N'www.ca', N'label', N'location', 40, -80, N'tag', '2026-01-01'
 */
/*
 select * from fish_image 
 delete from fish_image where fish_id = 'C2E8C307-F470-458B-8CEE-000999277126'
 update fish_zoo set [fish_zoo_image] = null
*/
CREATE PROCEDURE [dbo].[sp_add_fish_image]
    @fish_id   uniqueidentifier, @image varbinary(max), @tablename sysname, @colname sysname,
    @gender bit, @juvenile bit, @source nvarchar(255), @author nvarchar(255), @link nvarchar(255), @label nvarchar(255),
    @location nvarchar(255), @lat float, @lon float, @tag nvarchar(255), @stamp nvarchar(255)
AS
SET NOCOUNT ON
BEGIN TRY
    DECLARE @execsql nvarchar(500);
    DECLARE @imageId  int;
    DECLARE @newHash  varbinary(256);

    IF @fish_id IS NOT NULL
    BEGIN
        SET @newHash = HASHBYTES('SHA1', @image);

        -- reuse existing row if same image content
        SELECT @imageId = fish_image_id FROM dbo.fish_image WHERE fish_image_hash = @newHash;

        IF @imageId IS NULL
        BEGIN
            INSERT INTO dbo.fish_image
                ( fish_id, fish_image_pic, fish_image_gender, fish_image_juvenile, fish_image_source, fish_image_author,
                  fish_image_link, fish_image_label, fish_image_location, fish_image_lat, fish_image_lon,
                  fish_image_tag, fish_image_stamp, fish_image_hash )
            VALUES
                ( @fish_id, @image, @gender, @juvenile, @source, @author,
                  @link, @label, @location, @lat, @lon,
                  @tag, @stamp, @newHash );
            SET @imageId = SCOPE_IDENTITY();
        END

        IF @imageId IS NOT NULL
           AND EXISTS (SELECT * FROM sys.tables  WHERE name = @tablename)
           AND EXISTS (SELECT * FROM sys.columns WHERE name = @colname)
        BEGIN
            SET @execsql = N'UPDATE ' + @tablename + N' SET ' + @colname
                         + N' = ' + CAST(@imageId AS nvarchar(20))
                         + N' WHERE fish_id = ''' + CAST(@fish_id AS nvarchar(36)) + N'''';
            EXEC (@execsql);
        END
    END
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_SEVERITY() AS ErrorSeverity,
           ERROR_STATE() AS ErrorState, ERROR_PROCEDURE() AS ErrorProcedure,
           ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage;
END CATCH;
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_add_fish_document' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_add_fish_document
GO

/******
 * Used by ~/Editor/FishEditor.aspx to attach (or replace) the single downloadable PDF document
 * of a fish species. ONE document per fish: any existing row for @fish_id is deleted first, then
 * the new bytes are inserted, so re-uploading simply replaces the old file.
 *
 *    @fish_id   uniqueidentifier  - the owning fish species guid
 *    @image     varbinary(max)    - the file bytes
 *    @label     nvarchar          - original file name (drives the download filename)
 *
 *  Usage:
 *      EXEC sp_add_fish_document '58FC0EFC-3728-4A7E-9622-43C9747078E8', 0x255044462D, N'guide.pdf'
 */
CREATE PROCEDURE [dbo].[sp_add_fish_document]
    @fish_id uniqueidentifier, @image varbinary(max), @label nvarchar(256)
AS
SET NOCOUNT ON
BEGIN TRY
    IF @fish_id IS NOT NULL AND @image IS NOT NULL
    BEGIN
        DELETE FROM dbo.fish_document WHERE fish_id = @fish_id;

        INSERT INTO dbo.fish_document ( fish_id, fish_document_pic, fish_document_label, fish_document_stamp )
        VALUES ( @fish_id, @image, @label, GETUTCDATE() );
    END
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_SEVERITY() AS ErrorSeverity,
           ERROR_STATE() AS ErrorState, ERROR_PROCEDURE() AS ErrorProcedure,
           ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage;
END CATCH;
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_del_fish_document' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_del_fish_document
GO

/******
 * Used by ~/Editor/FishEditor.aspx to remove the PDF document attached to a fish species.
 *    @fish_id   uniqueidentifier  - the owning fish species guid
 */
CREATE PROCEDURE [dbo].[sp_del_fish_document]
    @fish_id uniqueidentifier
AS
SET NOCOUNT ON
BEGIN TRY
    IF @fish_id IS NOT NULL
        DELETE FROM dbo.fish_document WHERE fish_id = @fish_id;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_SEVERITY() AS ErrorSeverity,
           ERROR_STATE() AS ErrorState, ERROR_PROCEDURE() AS ErrorProcedure,
           ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage;
END CATCH;
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_add_lake_image' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_add_lake_image
GO

/******
 * Used by ~/Editor/LakeEditor.aspx (btnBriefUpload_Click) to attach a PHOTO to a water body.
 * A water body can own MANY photos (gallery); the relationship is on the row (lake_image_ownerid).
 * Dedup is GLOBAL by picture hash: UK_lake_image is UNIQUE on lake_image_hash ALONE, so the same
 * image is stored once across the whole table. Re-uploading a picture already stored (for this OR
 * any other owner) is therefore a silent no-op instead of a duplicate-key error that would abort
 * the upload batch and get logged.
 *
 *    @lake_id  uniqueidentifier - owning water body (lake/river) guid
 *    @image    varbinary(max)   - the (already resized) picture bytes
 *    @source   nvarchar         - source caption
 *    @author   nvarchar         - photo credit / author
 *    @link     nvarchar         - external link shown with the caption
 *    @hash     varbinary(256)   - hash of @image, computed by the caller (MD5 today)
 *    @stamp    datetime2        - upload timestamp
 *
 * Returns ONE row: lake_image_id (existing or new), inserted (1 = a new row was added, 0 = dup).
 *
 *  Usage:
 *      EXEC sp_add_lake_image 'fc0d917b-d053-11d8-92e2-080020a0f4c9', 0xFFD8, N'src', N'author', N'http://x', 0x1234, '2026-01-01'
 */
CREATE PROCEDURE [dbo].[sp_add_lake_image]
    @lake_id uniqueidentifier, @image varbinary(max),
    @source nvarchar(255), @author nvarchar(255), @link nvarchar(256),
    @hash varbinary(256), @stamp datetime2
AS
SET NOCOUNT ON
BEGIN TRY
    DECLARE @imgId int = NULL;
    DECLARE @inserted bit = 0;

    IF @lake_id IS NOT NULL AND @image IS NOT NULL AND @hash IS NOT NULL
    BEGIN
        -- UK_lake_image is UNIQUE on lake_image_hash (global), so a picture is stored once.
        SELECT @imgId = lake_image_id FROM dbo.lake_image WHERE lake_image_hash = @hash;

        IF @imgId IS NULL
        BEGIN
            -- lake_image_source/author/link are NOT NULL: coalesce blanks so a missing caption
            -- never turns a valid upload into a constraint failure.
            INSERT INTO dbo.lake_image
                ( lake_image_ownerid, lake_image_pic, lake_image_source, lake_image_author,
                  lake_image_link, lake_image_hash, lake_image_stamp )
            VALUES
                ( @lake_id, @image, ISNULL(@source, N''), ISNULL(@author, N''),
                  ISNULL(@link, N''), @hash, @stamp );
            SET @imgId = SCOPE_IDENTITY();
            SET @inserted = 1;
        END
    END

    SELECT @imgId AS lake_image_id, @inserted AS inserted;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_SEVERITY() AS ErrorSeverity,
           ERROR_STATE() AS ErrorState, ERROR_PROCEDURE() AS ErrorProcedure,
           ERROR_LINE() AS ErrorLine, ERROR_MESSAGE() AS ErrorMessage;
END CATCH;
GO
---------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_update_fish_zoo' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_update_fish_zoo
GO

CREATE PROCEDURE dbo.sp_update_fish_zoo @fish_id uniqueidentifier, @locked bit, @editor uniqueidentifier
   , @max_length float, @max_weight float, @avg_length float, @avg_weight float, @natural_color int, @longevity int
   , @fin nvarchar(max), @body nvarchar(max), @counts nvarchar(max), @shape nvarchar(max), @em nvarchar(max), @im nvarchar(max)
   
AS
SET NOCOUNT ON
BEGIN TRY  
  if @fish_Id IS NOT NULL 
  BEGIN
    DECLARE @rowcnt int = 0
    IF NOT EXISTS (SELECT * FROM dbo.fish_zoo WHERE fish_Id = @fish_Id)
    BEGIN
        INSERT INTO dbo.fish_zoo( fish_id, fish_max_length, fish_avg_length, fish_max_weight, fish_avg_weight
            , natural_color, longevity, fin, body, counts, shape, external_morphology, internal_morphology  )
         VALUES (@fish_Id, @max_length, @avg_length, @max_weight, @avg_weight, @natural_color, @longevity, @fin, @body, @counts, @shape, @em, @im );
        SET @rowcnt = @@ROWCOUNT
    END
    ELSE
    BEGIN
        UPDATE dbo.fish_zoo SET fish_max_length=@max_length, fish_avg_length=@avg_length, fish_max_weight=@max_weight, fish_avg_weight=@avg_weight
          , natural_color = @natural_color, longevity = @longevity, fin = @fin
           , body = @body, counts = @counts, shape = @shape, external_morphology = @em, internal_morphology = @im 
          WHERE fish_Id = @fish_Id
        SET @rowcnt = @@ROWCOUNT
    END
    IF @rowcnt > 1
        UPDATE dbo.fish Set stamp = GETUTCDATE() WHERE fish_id =  @fish_Id;
  END
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;     
GO
------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_add_lake' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_add_lake
GO
-- to add new lakes/rivers
CREATE PROCEDURE dbo.sp_add_lake @lake_name sysname, @type int, @country char(2), @state char(2), @county nvarchar(64)
AS
SET NOCOUNT ON
BEGIN TRY  
    set @lake_name = RTRIM(LTRIM(@lake_name))
    insert into lake (lake_id, [locType], [lake_name], alt_name ) values (newid(), @type, @lake_name, null)

    declare @lake_id uniqueidentifier = (select TOP 1 lake_id from lake where lake_name = @lake_name ORDER BY stamp DESC);
    update Tributaries set country=@country, state=@state , county = @county  where side = 16 AND [Main_Lake_id]=Lake_id 
        and Lake_id = @lake_id ;
    select @lake_id, (select lake_name from lake where lake_id=@lake_id);
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;     
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_save_lake' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_save_lake
GO
-- declare @link_list xml = CAST(N'<a>0a194de0-2892-e811-9104-00155d007b12</a><a>4f174d22-1c54-43ec-8f0d-eb8e80b7b25a</a><a>e31e6d05-fe6c-48b2-9b66-f36423812d61</a>' AS XML);
-- to link lakes/rivers
-- exec sp_save_lake '64cf30df-2892-e811-9104-00155d007b12'
CREATE PROCEDURE dbo.sp_save_lake @lake_id uniqueidentifier
AS
SET NOCOUNT ON
BEGIN TRY  
    IF @lake_id = NULL
        RETURN
    IF EXISTS (SELECT * FROM Tributaries WHERE lake_id = main_lake_id AND lake_id = @lake_id AND side = 16 )  -- source
    BEGIN
        DECLARE @source uniqueidentifier = (SELECT source FROM Lake WHERE lake_id = @lake_id );
        IF @source IS NOT NULL
        BEGIN
            UPDATE Tributaries SET main_lake_id = @source WHERE main_lake_id = lake_id AND lake_id = @lake_id AND side = 16 

            IF NOT EXISTS( SELECT * FROM Tributaries WHERE main_lake_id <> lake_id AND lake_id = @source )
            BEGIN
                INSERT INTO Tributaries (main_lake_id, lake_id, side) VALUES (@source, @lake_id, 64)    -- unknown status
            END
        END
    END ELSE
    BEGIN       -- INSERT instance
        INSERT INTO Tributaries (main_lake_id, lake_id, side) VALUES (@source, @lake_id, 16)
    END
    IF NOT EXISTS (SELECT * FROM Tributaries WHERE lake_id = main_lake_id AND lake_id = @lake_id AND side = 32 )  -- mouth
    BEGIN
        INSERT INTO Tributaries (main_lake_id, lake_id, side) VALUES (@source, @lake_id, 32)
    END
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;     
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_add_lake_shape' AND xtype = 'P')
    DROP PROCEDURE dbo.sp_add_lake_shape            -- removed (group C, 2026-12-07): no caller
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'spAddFish' AND type = 'P')
    DROP PROCEDURE dbo.spAddFish
GO
-- EXEC spAddFish '0c5d1cc6-849c-20c3-cf02-6258e4e37990', 734, '', 0
-- SELECT * FROM fish where sid = 734
CREATE PROCEDURE spAddFish @lakeid uniqueidentifier, @fishid int, @link nvarchar(512), @trustLevel int, @status tinyint, @method nvarchar(max)
AS
SET NOCOUNT ON
BEGIN TRY
   DECLARE @probability int = 10
   IF @trustLevel = 0  SET @probability = 100
   IF @trustLevel = 1  SET @probability = 80
   IF @trustLevel = 2  SET @probability = 65
   IF @trustLevel = 3  SET @probability = 30

   IF LEN(ISNULL(@link, '')) = 0 SET @link = (SELECT TOP 1 link FROM lake_fish ORDER BY created DESC)
 
  INSERT INTO lake_fish( Lake_id,fish_id,link,probability,probability_source_type,created, status, method ) 
	SELECT @lakeid, fish_id, @link, @probability, @trustLevel, GETDATE(), @status, @method FROM fish f WHERE sid = @fishid
		AND NOT EXISTS (SELECT * FROM lake_fish l WHERE lake_id = @lakeid AND f.fish_id = l.fish_id)
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- Called by: docapi RiverController (PATCH /api/v1/river/fish/{guid}) via JdbcRiverFishCommandRepository,
--   the write counterpart of dbo.fn_lake_fishing_json -- itself modeled on the "Add" form of
--   FishTracker.Editor.EditLakeFish.aspx (AddFishToLake). Upserts a BATCH of species assignments for one
--   water body in a single call, writing the same fields the Add form writes: source link, Trust Level
--   (probability / probability_source_type), catch/release year (last_catch, year-only), and the
--   per-water-body conservation status bitmask.
--
--   @fish is a JSON array: [{"fishId":"<guid>","link":"<url>","trustLevel":0-4,"year":2024,"status":0}, ...]
--   trustLevel: 0 high priority (->probability 100), 1 site owner (80), 2 paid fisher (65),
--     3 unknown source (30), anything else/omitted (10) -- mirrors ddlTrustLevel on EditLakeFish.aspx.
--   status: bitmask, 1 at risk, 2 invasive, 4 special concern, 8 threatened, 16 non-native (0 = normal).
--
--   Deliberately conservative about what it overwrites -- this endpoint is for filling in NEW species
--   or enriching ones still missing a source, never for silently clobbering already-sourced data:
--     - fish not yet assigned to this lake                       -> INSERT,  action 'inserted'
--     - fish already assigned with an EMPTY/NULL link             -> UPDATE,  action 'updated'
--     - fish already assigned with a NON-EMPTY link                -> left alone, action 'skipped'
--     - fishId is a well-formed guid but not in dbo.fish           -> action 'unknown_fish'
--     - fishId is missing/not a guid at all                        -> action 'invalid_fish_id'
--   Unknown @lake_id -> a single NULL row (results IS NULL), same "not found" contract as
--   dbo.fn_lake_fishing_json / dbo.fn_lake_view_json.
--
--     EXEC dbo.sp_lake_fish_upsert_batch 'a55caadf-2892-e811-9104-00155d007b12',
--          N'[{"fishId":"a85ebf22-4ab9-4a91-a14a-cef6c8e64d97","link":"http://example.com","trustLevel":0,"year":2024,"status":0}]';
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_lake_fish_upsert_batch' AND type = 'P')
    DROP PROCEDURE dbo.sp_lake_fish_upsert_batch
GO
CREATE PROCEDURE dbo.sp_lake_fish_upsert_batch
    @lake_id uniqueidentifier,
    @fish    nvarchar(max)
WITH EXEC AS CALLER
AS
SET NOCOUNT ON
BEGIN TRY
    IF NOT EXISTS (SELECT 1 FROM dbo.lake WHERE lake_id = @lake_id)
    BEGIN
        SELECT CAST(NULL AS nvarchar(max)) AS results;
        RETURN;
    END

    DECLARE @items TABLE (
        rn         int IDENTITY(1,1) PRIMARY KEY,
        rawFishId  nvarchar(64) NULL,
        fishId     uniqueidentifier NULL,
        link       nvarchar(max) NULL,
        trustLevel int NULL,
        [year]     int NULL,
        status     tinyint NULL
    );

    INSERT INTO @items (rawFishId, fishId, link, trustLevel, [year], status)
    SELECT
        JSON_VALUE(value, '$.fishId'),
        TRY_CONVERT(uniqueidentifier, JSON_VALUE(value, '$.fishId')),
        NULLIF(LTRIM(RTRIM(JSON_VALUE(value, '$.link'))), ''),
        TRY_CONVERT(int, JSON_VALUE(value, '$.trustLevel')),
        TRY_CONVERT(int, JSON_VALUE(value, '$.year')),
        TRY_CONVERT(tinyint, JSON_VALUE(value, '$.status'))
    FROM OPENJSON(@fish);

    DECLARE @results TABLE (rn int, fishId nvarchar(64), fishName nvarchar(256), action varchar(20));

    DECLARE @rn int, @rawFishId nvarchar(64), @fishId uniqueidentifier, @link nvarchar(max),
            @trustLevel int, @year int, @status tinyint, @fishName nvarchar(256),
            @rowExists bit, @existingLink nvarchar(max), @probability tinyint;

    DECLARE items_cursor CURSOR LOCAL FAST_FORWARD FOR
        SELECT rn, rawFishId, fishId, link, trustLevel, [year], status FROM @items ORDER BY rn;
    OPEN items_cursor;
    FETCH NEXT FROM items_cursor INTO @rn, @rawFishId, @fishId, @link, @trustLevel, @year, @status;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @fishName = NULL;
        SET @rowExists = 0;
        SET @existingLink = NULL;

        IF @fishId IS NULL
        BEGIN
            INSERT INTO @results (rn, fishId, fishName, action) VALUES (@rn, @rawFishId, NULL, 'invalid_fish_id');
        END
        ELSE
        BEGIN
            SELECT @fishName = fish_name FROM dbo.fish WHERE fish_id = @fishId;

            IF @fishName IS NULL
            BEGIN
                INSERT INTO @results (rn, fishId, fishName, action)
                VALUES (@rn, CONVERT(varchar(36), @fishId), NULL, 'unknown_fish');
            END
            ELSE
            BEGIN
                SELECT TOP 1 @existingLink = link, @rowExists = 1
                FROM dbo.lake_fish WHERE lake_id = @lake_id AND fish_id = @fishId
                ORDER BY created DESC;

                SET @probability = CASE ISNULL(@trustLevel, 4)
                                        WHEN 0 THEN 100 WHEN 1 THEN 80 WHEN 2 THEN 65 WHEN 3 THEN 30 ELSE 10 END;

                IF @rowExists = 0
                BEGIN
                    INSERT INTO dbo.lake_fish
                        (Lake_id, fish_id, link, probability, probability_source_type, created, last_catch, status)
                    VALUES
                        (@lake_id, @fishId, @link, @probability, ISNULL(@trustLevel, 0), GETUTCDATE(),
                         CASE WHEN @year IS NOT NULL THEN DATEFROMPARTS(@year, 1, 1) ELSE NULL END,
                         ISNULL(@status, 0));

                    INSERT INTO @results (rn, fishId, fishName, action)
                    VALUES (@rn, CONVERT(varchar(36), @fishId), @fishName, 'inserted');
                END
                ELSE IF LTRIM(RTRIM(ISNULL(@existingLink, ''))) = ''
                BEGIN
                    UPDATE dbo.lake_fish
                    SET link = @link,
                        probability = @probability,
                        probability_source_type = ISNULL(@trustLevel, probability_source_type),
                        created = GETUTCDATE(),
                        last_catch = CASE WHEN @year IS NOT NULL THEN DATEFROMPARTS(@year, 1, 1) ELSE last_catch END,
                        status = ISNULL(@status, status)
                    WHERE lake_id = @lake_id AND fish_id = @fishId;

                    INSERT INTO @results (rn, fishId, fishName, action)
                    VALUES (@rn, CONVERT(varchar(36), @fishId), @fishName, 'updated');
                END
                ELSE
                BEGIN
                    INSERT INTO @results (rn, fishId, fishName, action)
                    VALUES (@rn, CONVERT(varchar(36), @fishId), @fishName, 'skipped');
                END
            END
        END

        FETCH NEXT FROM items_cursor INTO @rn, @rawFishId, @fishId, @link, @trustLevel, @year, @status;
    END
    CLOSE items_cursor;
    DEALLOCATE items_cursor;

    SELECT ISNULL((
        SELECT fishId, fishName, action
        FROM @results
        ORDER BY rn
        FOR JSON PATH
    ), N'[]') AS results;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- Called by: docapi RiverController (PATCH /api/v1/river/description/{guid}) via
--   JdbcRiverDescriptionCommandRepository -- the write counterpart of dbo.fn_lake_view_json /
--   dbo.fn_lake_description_json, modeled on the "General" tab of Editor/LakeEditor.aspx
--   (SaveLakeGeneral). A JSON MERGE PATCH: only keys present in @patch are touched, so a caller can
--   change one field without re-sending the whole document; sending a key with JSON null clears it.
--
--   Deliberately excludes the identity/linkage fields LakeEditor.aspx shows read-only in this same
--   spot -- lake_name, the lake_id itself, and source/mouth (both the resolved name AND the id) --
--   plus isFish (a derived cache no proc may write, see TR_insLakes_Fish/TR_delLakes_Fish) and mli
--   (a WaterStation linkage, a different kind of edit entirely). Any of
--   lakeName/source/sourceId/mouth/mouthId present in @patch is reported back as "protected", not
--   silently dropped, so a caller knows it did not take effect.
--
--   noFish honors the same rule LakeEditor.aspx enforces client-side: it cannot be set to true while
--   the lake has any assigned species (dbo.lake_fish) -- reported back as "ignored" rather than
--   silently applied or erroring the whole request.
--
--     EXEC dbo.sp_lake_description_update 'a55caadf-2892-e811-9104-00155d007b12',
--          N'{"description":"A small headwater stream.","link":"http://example.com","reviewed":true}';
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_lake_description_update' AND type = 'P')
    DROP PROCEDURE dbo.sp_lake_description_update
GO
CREATE PROCEDURE dbo.sp_lake_description_update
    @lake_id uniqueidentifier,
    @patch   nvarchar(max)
WITH EXEC AS CALLER
AS
SET NOCOUNT ON
BEGIN TRY
    IF NOT EXISTS (SELECT 1 FROM dbo.lake WHERE lake_id = @lake_id)
    BEGIN
        SELECT CAST(NULL AS nvarchar(max)) AS results;
        RETURN;
    END
    IF @patch IS NULL OR ISJSON(@patch) = 0
    BEGIN
        SELECT (SELECT CONVERT(varchar(36), @lake_id) AS lakeId,
                       JSON_QUERY('[]') AS updated, JSON_QUERY('[]') AS ignored,
                       JSON_QUERY('[{"field":"$","reason":"body is not well-formed JSON"}]') AS protectedFields
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS results;
        RETURN;
    END

    -- SQL Server does not allow a subquery inside an inline DECLARE @v = ... initializer, so @hasFish
    -- is declared then assigned in a separate SET.
    DECLARE @hasFish bit;
    SET @hasFish = CAST(CASE WHEN EXISTS (SELECT 1 FROM dbo.lake_fish WHERE lake_id = @lake_id)
                              THEN 1 ELSE 0 END AS bit);
    DECLARE @noFishGiven bit = CASE WHEN JSON_PATH_EXISTS(@patch, '$.noFish') = 1 THEN 1 ELSE 0 END;
    DECLARE @noFishValue bit = TRY_CONVERT(bit, JSON_VALUE(@patch, '$.noFish'));
    DECLARE @noFishBlocked bit = CASE WHEN @noFishGiven = 1 AND @noFishValue = 1 AND @hasFish = 1
                                       THEN 1 ELSE 0 END;

    UPDATE dbo.lake SET
        alt_name         = CASE WHEN JSON_PATH_EXISTS(@patch, '$.altName')       = 1 THEN JSON_VALUE(@patch, '$.altName')       ELSE alt_name END,
        [native]         = CASE WHEN JSON_PATH_EXISTS(@patch, '$.nativeName')    = 1 THEN JSON_VALUE(@patch, '$.nativeName')    ELSE [native] END,
        french_name      = CASE WHEN JSON_PATH_EXISTS(@patch, '$.french')        = 1 THEN JSON_VALUE(@patch, '$.french')        ELSE french_name END,
        link             = CASE WHEN JSON_PATH_EXISTS(@patch, '$.link')          = 1 THEN JSON_VALUE(@patch, '$.link')          ELSE link END,
        locType          = CASE WHEN JSON_PATH_EXISTS(@patch, '$.type')          = 1 THEN TRY_CONVERT(int, JSON_VALUE(@patch, '$.type'))          ELSE locType END,
        length           = CASE WHEN JSON_PATH_EXISTS(@patch, '$.length_km')     = 1 THEN TRY_CONVERT(int, JSON_VALUE(@patch, '$.length_km'))     ELSE length END,
        width            = CASE WHEN JSON_PATH_EXISTS(@patch, '$.width_km')      = 1 THEN TRY_CONVERT(int, JSON_VALUE(@patch, '$.width_km'))      ELSE width END,
        Shoreline        = CASE WHEN JSON_PATH_EXISTS(@patch, '$.shoreline_km')  = 1 THEN TRY_CONVERT(int, JSON_VALUE(@patch, '$.shoreline_km'))  ELSE Shoreline END,
        depth            = CASE WHEN JSON_PATH_EXISTS(@patch, '$.maxDepth_m')    = 1 THEN TRY_CONVERT(int, JSON_VALUE(@patch, '$.maxDepth_m'))    ELSE depth END,
        Volume           = CASE WHEN JSON_PATH_EXISTS(@patch, '$.volume_km3')    = 1 THEN TRY_CONVERT(int, JSON_VALUE(@patch, '$.volume_km3'))    ELSE Volume END,
        surface          = CASE WHEN JSON_PATH_EXISTS(@patch, '$.surface_km2')   = 1 THEN TRY_CONVERT(int, JSON_VALUE(@patch, '$.surface_km2'))   ELSE surface END,
        Discharge        = CASE WHEN JSON_PATH_EXISTS(@patch, '$.discharge_m3s') = 1 THEN JSON_VALUE(@patch, '$.discharge_m3s') ELSE Discharge END,
        basin            = CASE WHEN JSON_PATH_EXISTS(@patch, '$.basin_km2')     = 1 THEN JSON_VALUE(@patch, '$.basin_km2')     ELSE basin END,
        watershield      = CASE WHEN JSON_PATH_EXISTS(@patch, '$.watershield_km2') = 1 THEN JSON_VALUE(@patch, '$.watershield_km2') ELSE watershield END,
        drainage         = CASE WHEN JSON_PATH_EXISTS(@patch, '$.drainage')      = 1 THEN JSON_VALUE(@patch, '$.drainage')      ELSE drainage END,
        CGNDB            = CASE WHEN JSON_PATH_EXISTS(@patch, '$.cgndb')         = 1 THEN JSON_VALUE(@patch, '$.cgndb')         ELSE CGNDB END,
        CGNDM            = CASE WHEN JSON_PATH_EXISTS(@patch, '$.cgndm')         = 1 THEN JSON_VALUE(@patch, '$.cgndm')         ELSE CGNDM END,
        state_id         = CASE WHEN JSON_PATH_EXISTS(@patch, '$.stateId')       = 1 THEN NULLIF(LTRIM(RTRIM(JSON_VALUE(@patch, '$.stateId'))), '') ELSE state_id END,
        lake_road_access = CASE WHEN JSON_PATH_EXISTS(@patch, '$.roadAccess')    = 1 THEN JSON_VALUE(@patch, '$.roadAccess')    ELSE lake_road_access END,
        is_fishing_prohibited = CASE WHEN JSON_PATH_EXISTS(@patch, '$.fishingProhibited') = 1 THEN TRY_CONVERT(bit, JSON_VALUE(@patch, '$.fishingProhibited')) ELSE is_fishing_prohibited END,
        isolated         = CASE WHEN JSON_PATH_EXISTS(@patch, '$.isolated')      = 1 THEN TRY_CONVERT(bit, JSON_VALUE(@patch, '$.isolated'))      ELSE isolated END,
        noFish           = CASE WHEN @noFishGiven = 1 AND @noFishBlocked = 0 THEN @noFishValue ELSE noFish END,
        reviewed         = CASE WHEN JSON_PATH_EXISTS(@patch, '$.reviewed')      = 1 THEN TRY_CONVERT(bit, JSON_VALUE(@patch, '$.reviewed'))      ELSE reviewed END,
        descript         = CASE WHEN JSON_PATH_EXISTS(@patch, '$.description')   = 1 THEN JSON_VALUE(@patch, '$.description')   ELSE descript END
    WHERE lake_id = @lake_id;

    DECLARE @updated TABLE (field nvarchar(50));
    INSERT INTO @updated (field)
    SELECT v.f FROM (VALUES
        ('altName'),('nativeName'),('french'),('link'),('type'),('length_km'),('width_km'),
        ('shoreline_km'),('maxDepth_m'),('volume_km3'),('surface_km2'),('discharge_m3s'),
        ('basin_km2'),('watershield_km2'),('drainage'),('cgndb'),('cgndm'),('stateId'),('roadAccess'),
        ('fishingProhibited'),('isolated'),('reviewed'),('description')
    ) AS v(f)
    WHERE JSON_PATH_EXISTS(@patch, '$.' + v.f) = 1;
    IF @noFishGiven = 1 AND @noFishBlocked = 0
        INSERT INTO @updated (field) VALUES ('noFish');

    DECLARE @ignored TABLE (field nvarchar(50), reason nvarchar(200));
    IF @noFishBlocked = 1
        INSERT INTO @ignored (field, reason)
        VALUES ('noFish', 'lake has assigned species -- No Fish cannot be set while species are assigned');

    DECLARE @protectedFields TABLE (field nvarchar(50), reason nvarchar(200));
    INSERT INTO @protectedFields (field, reason)
    SELECT v.f, 'not editable through this endpoint'
    FROM (VALUES ('lakeName'),('guid'),('source'),('sourceId'),('mouth'),('mouthId')) AS v(f)
    WHERE JSON_PATH_EXISTS(@patch, '$.' + v.f) = 1;

    SELECT (
        SELECT
            CONVERT(varchar(36), @lake_id) AS lakeId,
            JSON_QUERY(ISNULL((SELECT field FROM @updated FOR JSON PATH), '[]')) AS updated,
            JSON_QUERY(ISNULL((SELECT field, reason FROM @ignored FOR JSON PATH), '[]')) AS ignored,
            JSON_QUERY(ISNULL((SELECT field, reason FROM @protectedFields FOR JSON PATH), '[]')) AS protectedFields
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
    ) AS results;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- Called by: docapi RiverController (PATCH /api/v1/river/source/{guid}) via
--   JdbcRiverLinkCommandRepository -- the write counterpart of dbo.fn_lake_source_json, modeled on the
--   Source tab of Editor/EditLakeLink.aspx?Type=16 (ButtonSubmit_Click). A JSON MERGE PATCH against the
--   single dbo.Tributaries row where Main_Lake_id = @lake_id AND side = 16 (at most one such row exists
--   -- see UK_Tributaries_Source): only keys present in @patch are touched, a key holding JSON null
--   clears that field.
--
--   Deliberately excludes every identity/linkage field EditLakeLink.aspx shows read-only in this exact
--   spot -- lakeName, guid (the main water body itself), and the linked point's own pointName/pointId
--   -- plus the row id and stamp, which are not user-editable fields at all. Any of those keys present
--   in @patch is reported back as "protected", not silently dropped, so a caller knows it did not take
--   effect. Relinking the source to a different water body (pointId) stays a UI-only action, same as
--   the identity fields on sp_lake_description_update.
--
--     EXEC dbo.sp_lake_source_update 'a55caadf-2892-e811-9104-00155d007b12',
--          N'{"lat":52.1,"lon":-95.4,"elevation":355,"description":"Headwater creek."}';
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_lake_source_update' AND type = 'P')
    DROP PROCEDURE dbo.sp_lake_source_update
GO
CREATE PROCEDURE dbo.sp_lake_source_update
    @lake_id uniqueidentifier,
    @patch   nvarchar(max)
WITH EXEC AS CALLER
AS
SET NOCOUNT ON
BEGIN TRY
    IF NOT EXISTS (SELECT 1 FROM dbo.lake WHERE lake_id = @lake_id)
    BEGIN
        SELECT CAST(NULL AS nvarchar(max)) AS results;
        RETURN;
    END
    IF @patch IS NULL OR ISJSON(@patch) = 0
    BEGIN
        SELECT (SELECT CONVERT(varchar(36), @lake_id) AS lakeId,
                       JSON_QUERY('[]') AS updated, JSON_QUERY('[]') AS ignored,
                       JSON_QUERY('[{"field":"$","reason":"body is not well-formed JSON"}]') AS protectedFields
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS results;
        RETURN;
    END

    UPDATE dbo.Tributaries SET
        lat          = CASE WHEN JSON_PATH_EXISTS(@patch, '$.lat')          = 1 THEN TRY_CONVERT(float, JSON_VALUE(@patch, '$.lat'))       ELSE lat END,
        lon          = CASE WHEN JSON_PATH_EXISTS(@patch, '$.lon')          = 1 THEN TRY_CONVERT(float, JSON_VALUE(@patch, '$.lon'))       ELSE lon END,
        elevation    = CASE WHEN JSON_PATH_EXISTS(@patch, '$.elevation')    = 1 THEN TRY_CONVERT(int, JSON_VALUE(@patch, '$.elevation'))   ELSE elevation END,
        Country      = CASE WHEN JSON_PATH_EXISTS(@patch, '$.country')      = 1 THEN JSON_VALUE(@patch, '$.country')                       ELSE Country END,
        State        = CASE WHEN JSON_PATH_EXISTS(@patch, '$.state')       = 1 THEN JSON_VALUE(@patch, '$.state')                         ELSE State END,
        county       = CASE WHEN JSON_PATH_EXISTS(@patch, '$.county')      = 1 THEN JSON_VALUE(@patch, '$.county')                        ELSE county END,
        city         = CASE WHEN JSON_PATH_EXISTS(@patch, '$.city')        = 1 THEN JSON_VALUE(@patch, '$.city')                          ELSE city END,
        district     = CASE WHEN JSON_PATH_EXISTS(@patch, '$.district')    = 1 THEN JSON_VALUE(@patch, '$.district')                      ELSE district END,
        municipality = CASE WHEN JSON_PATH_EXISTS(@patch, '$.municipality') = 1 THEN JSON_VALUE(@patch, '$.municipality')                 ELSE municipality END,
        region       = CASE WHEN JSON_PATH_EXISTS(@patch, '$.region')      = 1 THEN JSON_VALUE(@patch, '$.region')                        ELSE region END,
        zone         = CASE WHEN JSON_PATH_EXISTS(@patch, '$.zone')        = 1 THEN TRY_CONVERT(int, JSON_VALUE(@patch, '$.zone'))        ELSE zone END,
        coast        = CASE WHEN JSON_PATH_EXISTS(@patch, '$.coast')       = 1 THEN JSON_VALUE(@patch, '$.coast')                         ELSE coast END,
        location     = CASE WHEN JSON_PATH_EXISTS(@patch, '$.location')    = 1 THEN JSON_VALUE(@patch, '$.location')                      ELSE location END,
        descript     = CASE WHEN JSON_PATH_EXISTS(@patch, '$.description') = 1 THEN JSON_VALUE(@patch, '$.description')                   ELSE descript END
    WHERE Main_Lake_id = @lake_id AND side = 16;

    DECLARE @updated TABLE (field nvarchar(50));
    INSERT INTO @updated (field)
    SELECT v.f FROM (VALUES
        ('lat'),('lon'),('elevation'),('country'),('state'),('county'),('city'),
        ('district'),('municipality'),('region'),('zone'),('coast'),('location'),('description')
    ) AS v(f)
    WHERE JSON_PATH_EXISTS(@patch, '$.' + v.f) = 1;

    DECLARE @protectedFields TABLE (field nvarchar(50), reason nvarchar(200));
    INSERT INTO @protectedFields (field, reason)
    SELECT v.f, 'not editable through this endpoint'
    FROM (VALUES ('guid'),('lakeName'),('id'),('pointId'),('pointName'),('stamp')) AS v(f)
    WHERE JSON_PATH_EXISTS(@patch, '$.' + v.f) = 1;

    SELECT (
        SELECT
            CONVERT(varchar(36), @lake_id) AS lakeId,
            JSON_QUERY(ISNULL((SELECT field FROM @updated FOR JSON PATH), '[]')) AS updated,
            JSON_QUERY('[]') AS ignored,
            JSON_QUERY(ISNULL((SELECT field, reason FROM @protectedFields FOR JSON PATH), '[]')) AS protectedFields
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
    ) AS results;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- Called by: docapi RiverController (PATCH /api/v1/river/mouth/{guid}) via
--   JdbcRiverLinkCommandRepository -- same shape as dbo.sp_lake_source_update, but targets the
--   dbo.Tributaries row where Main_Lake_id = @lake_id AND side = 32 (the Mouth tab of
--   Editor/EditLakeLink.aspx?Type=32; at most one such row exists -- see UK_Tributaries_Mouth).
--
--     EXEC dbo.sp_lake_mouth_update 'a55caadf-2892-e811-9104-00155d007b12',
--          N'{"lat":51.9,"lon":-94.8,"elevation":198}';
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_lake_mouth_update' AND type = 'P')
    DROP PROCEDURE dbo.sp_lake_mouth_update
GO
CREATE PROCEDURE dbo.sp_lake_mouth_update
    @lake_id uniqueidentifier,
    @patch   nvarchar(max)
WITH EXEC AS CALLER
AS
SET NOCOUNT ON
BEGIN TRY
    IF NOT EXISTS (SELECT 1 FROM dbo.lake WHERE lake_id = @lake_id)
    BEGIN
        SELECT CAST(NULL AS nvarchar(max)) AS results;
        RETURN;
    END
    IF @patch IS NULL OR ISJSON(@patch) = 0
    BEGIN
        SELECT (SELECT CONVERT(varchar(36), @lake_id) AS lakeId,
                       JSON_QUERY('[]') AS updated, JSON_QUERY('[]') AS ignored,
                       JSON_QUERY('[{"field":"$","reason":"body is not well-formed JSON"}]') AS protectedFields
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS results;
        RETURN;
    END

    UPDATE dbo.Tributaries SET
        lat          = CASE WHEN JSON_PATH_EXISTS(@patch, '$.lat')          = 1 THEN TRY_CONVERT(float, JSON_VALUE(@patch, '$.lat'))       ELSE lat END,
        lon          = CASE WHEN JSON_PATH_EXISTS(@patch, '$.lon')          = 1 THEN TRY_CONVERT(float, JSON_VALUE(@patch, '$.lon'))       ELSE lon END,
        elevation    = CASE WHEN JSON_PATH_EXISTS(@patch, '$.elevation')    = 1 THEN TRY_CONVERT(int, JSON_VALUE(@patch, '$.elevation'))   ELSE elevation END,
        Country      = CASE WHEN JSON_PATH_EXISTS(@patch, '$.country')      = 1 THEN JSON_VALUE(@patch, '$.country')                       ELSE Country END,
        State        = CASE WHEN JSON_PATH_EXISTS(@patch, '$.state')       = 1 THEN JSON_VALUE(@patch, '$.state')                         ELSE State END,
        county       = CASE WHEN JSON_PATH_EXISTS(@patch, '$.county')      = 1 THEN JSON_VALUE(@patch, '$.county')                        ELSE county END,
        city         = CASE WHEN JSON_PATH_EXISTS(@patch, '$.city')        = 1 THEN JSON_VALUE(@patch, '$.city')                          ELSE city END,
        district     = CASE WHEN JSON_PATH_EXISTS(@patch, '$.district')    = 1 THEN JSON_VALUE(@patch, '$.district')                      ELSE district END,
        municipality = CASE WHEN JSON_PATH_EXISTS(@patch, '$.municipality') = 1 THEN JSON_VALUE(@patch, '$.municipality')                 ELSE municipality END,
        region       = CASE WHEN JSON_PATH_EXISTS(@patch, '$.region')      = 1 THEN JSON_VALUE(@patch, '$.region')                        ELSE region END,
        zone         = CASE WHEN JSON_PATH_EXISTS(@patch, '$.zone')        = 1 THEN TRY_CONVERT(int, JSON_VALUE(@patch, '$.zone'))        ELSE zone END,
        coast        = CASE WHEN JSON_PATH_EXISTS(@patch, '$.coast')       = 1 THEN JSON_VALUE(@patch, '$.coast')                         ELSE coast END,
        location     = CASE WHEN JSON_PATH_EXISTS(@patch, '$.location')    = 1 THEN JSON_VALUE(@patch, '$.location')                      ELSE location END,
        descript     = CASE WHEN JSON_PATH_EXISTS(@patch, '$.description') = 1 THEN JSON_VALUE(@patch, '$.description')                   ELSE descript END
    WHERE Main_Lake_id = @lake_id AND side = 32;

    DECLARE @updated TABLE (field nvarchar(50));
    INSERT INTO @updated (field)
    SELECT v.f FROM (VALUES
        ('lat'),('lon'),('elevation'),('country'),('state'),('county'),('city'),
        ('district'),('municipality'),('region'),('zone'),('coast'),('location'),('description')
    ) AS v(f)
    WHERE JSON_PATH_EXISTS(@patch, '$.' + v.f) = 1;

    DECLARE @protectedFields TABLE (field nvarchar(50), reason nvarchar(200));
    INSERT INTO @protectedFields (field, reason)
    SELECT v.f, 'not editable through this endpoint'
    FROM (VALUES ('guid'),('lakeName'),('id'),('pointId'),('pointName'),('stamp')) AS v(f)
    WHERE JSON_PATH_EXISTS(@patch, '$.' + v.f) = 1;

    SELECT (
        SELECT
            CONVERT(varchar(36), @lake_id) AS lakeId,
            JSON_QUERY(ISNULL((SELECT field FROM @updated FOR JSON PATH), '[]')) AS updated,
            JSON_QUERY('[]') AS ignored,
            JSON_QUERY(ISNULL((SELECT field, reason FROM @protectedFields FOR JSON PATH), '[]')) AS protectedFields
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
    ) AS results;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- Called by: docapi RiverController (PATCH /api/v1/river/source/{guid}/point and
--   PATCH /api/v1/river/mouth/{guid}/point) via JdbcRiverLinkCommandRepository.assignPoint -- the
--   "Point" relink of Editor/EditLakeLink.aspx?Type=16|32 (ButtonSubmit_Click, t_id <> old_point_id):
--   re-points the single dbo.Tributaries row Main_Lake_id = @lake_id AND side = @side to @point_id,
--   then runs dbo.sp_assign_border exactly as the page does. TR_UPD_Tributaries copies the new point
--   into lake.source / lake.mouth.
--
--   A legacy water body with no side-16/32 placeholder row (TR_Lake_INS creates one for every new lake)
--   gets one first, so the UPDATE path -- and its trigger -- is the same for every caller.
--
--   Results (one row, one column):
--     NULL                                                    -- no water body @lake_id (-> 404)
--     {lakeId, side, pointId, pointName, previousPointId, previousPointName, changed, error}
--   error is NULL on success, else invalidSide (side not 16/32) / pointNotFound / selfPoint, and
--   nothing was written.
--
--     EXEC dbo.sp_lake_link_assign 'a55caadf-2892-e811-9104-00155d007b12', 32,
--          '0b7f3c1e-5d55-e811-80f0-00155d007b12';
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_lake_link_assign' AND type = 'P')
    DROP PROCEDURE dbo.sp_lake_link_assign
GO
CREATE PROCEDURE dbo.sp_lake_link_assign
    @lake_id  uniqueidentifier,
    @side     int,
    @point_id uniqueidentifier
WITH EXEC AS CALLER
AS
SET NOCOUNT ON
BEGIN TRY
    IF NOT EXISTS (SELECT 1 FROM dbo.lake WHERE lake_id = @lake_id)
    BEGIN
        SELECT CAST(NULL AS nvarchar(max)) AS results;
        RETURN;
    END

    DECLARE @error varchar(32) =
        CASE WHEN @side IS NULL OR @side NOT IN (16, 32)                           THEN 'invalidSide'
             WHEN @point_id IS NULL
               OR NOT EXISTS (SELECT 1 FROM dbo.lake WHERE lake_id = @point_id)    THEN 'pointNotFound'
             WHEN @point_id = @lake_id                                             THEN 'selfPoint'
        END;

    DECLARE @previous uniqueidentifier, @changed bit = 0;

    IF @error IS NULL
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM dbo.Tributaries WHERE Main_Lake_id = @lake_id AND side = @side)
            INSERT INTO dbo.Tributaries (Main_Lake_id, Lake_id, side) VALUES (@lake_id, @lake_id, @side);

        SELECT @previous = Lake_id FROM dbo.Tributaries WHERE Main_Lake_id = @lake_id AND side = @side;

        IF @previous <> @point_id
        BEGIN
            UPDATE dbo.Tributaries SET Lake_id = @point_id, Tributaries_stamp = getutcdate()
            WHERE Main_Lake_id = @lake_id AND side = @side;

            EXEC dbo.sp_assign_border @lake_id;
            SET @changed = 1;
        END
    END
    ELSE
        SELECT @previous = Lake_id FROM dbo.Tributaries
        WHERE Main_Lake_id = @lake_id AND side = @side AND @side IN (16, 32);

    SELECT (
        SELECT
            CONVERT(varchar(36), @lake_id) AS lakeId,
            @side AS side,
            CONVERT(varchar(36), CASE WHEN @error IS NULL THEN @point_id ELSE @previous END) AS pointId,
            (SELECT lake_name FROM dbo.lake WHERE lake_id = CASE WHEN @error IS NULL THEN @point_id ELSE @previous END) AS pointName,
            CONVERT(varchar(36), @previous) AS previousPointId,
            (SELECT lake_name FROM dbo.lake WHERE lake_id = @previous) AS previousPointName,
            CAST(@changed AS bit) AS changed,
            @error AS error
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    ) AS results;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- Called by: docapi RegulationController (PATCH /api/v1/regulation) via
--   JdbcRegulationCommandRepository -- the write counterpart of Editor/LakeRegulation.aspx
--   (ButtonSubmit_Click / FindExistingRegId). Upserts ONE row of dbo.regulations, matched by the same
--   identity the ASPX page uses to decide Add-vs-Update -- the columns behind the two filtered unique
--   indexes UIX_reg_with_fish / UIX_reg_no_fish:
--     (reg_year, state, zone_id, Lake_id, fish_id, regulations_part, resident_type, regulations_date_start)
--
--   Scope is inferred from which of @lake / @zone are present in @body, exactly like the ASPX page's
--   scope modes (region / zone / water body):
--     lakeId set            -> water-body rule (fishId optional)
--     zoneId set (no lakeId) -> zone rule (fishId optional)
--     neither set            -> region rule: whole-country when stateGiven is omitted, else
--                                province/state-wide (fishId optional either way)
--   lakeId and zoneId are mutually exclusive -- a rule is never both (matches the ASPX's single
--   scope-mode selector). Unlike sp_lake_description_update this is not a partial merge-patch of an
--   existing row: country/state/year/scope identify WHICH row, and every other field it supports is
--   replaced outright on that row (mirrors BindRegParams, which always writes every field from the form).
--
--   country: as sent; when omitted, the water body's own source country for a lakeId rule, else CA.
--   A zoneId rule must carry its state: zone numbers repeat across provinces/states
--   (error 'zoneId requires state', nothing written).
--
--   Note: dbo.TR_regulations (FOR INSERT) auto-adds the row to lake_fish when a NEW water-body rule
--   also carries a fishId and that pairing isn't already there -- same as it does for a row inserted
--   by the ASPX page. A caller that expects PATCH /api/v1/river/fish/{guid}'s inserted/updated/skipped
--   reporting won't get it for this side effect; it is silent here, exactly as it is in the UI.
--
--     EXEC dbo.sp_regulation_upsert
--          N'{"country":"CA","state":"NL","lakeId":"200d4de0-2892-e811-9104-00155d007b12","year":2026,
--             "fishId":"a35109a0-63ba-4bf5-8a25-2e7e39b74f6e",
--             "link":"https://laws-lois.justice.gc.ca/eng/regulations/SOR-78-443/FullText.html",
--             "text":"Schedule I item 155: Bear Cove River, including Billy''s Pond Brook."}';
--     -- whole-country rule: omit "state" (or send it JSON null) entirely
--     EXEC dbo.sp_regulation_upsert N'{"country":"US","year":2026,"sport":5}';
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_regulation_upsert' AND type = 'P')
    DROP PROCEDURE dbo.sp_regulation_upsert
GO
CREATE PROCEDURE dbo.sp_regulation_upsert
    @body nvarchar(max),
    @edit_id int = NULL,
    @editor bit = 0
WITH EXEC AS CALLER
AS
SET NOCOUNT ON
-- docapi callers retain the one-argument, country-scoped upsert contract.
-- FishFind.Web.Features.Water.NativeLakeRegulationEditorCommands additionally supplies
-- @editor=1: legacy Editor/LakeRegulation.aspx matches identity without country,
-- permits an explicit ID to change identity, and preserves that row's country.
-- Authorization is enforced by the portal administrator allowlist, not this flag.
BEGIN TRY
    IF @body IS NULL OR ISJSON(@body) = 0
    BEGIN
        SELECT (SELECT CAST(NULL AS int) AS id, CAST(NULL AS varchar(20)) AS action,
                       N'body is not well-formed JSON' AS [error]
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS results;
        RETURN;
    END

    -- country: as sent; else (below) the water body's own country; else the legacy default CA
    DECLARE @country char(2)   = JSON_VALUE(@body, '$.country');
    DECLARE @state char(2)     = JSON_VALUE(@body, '$.state');
    DECLARE @year  smallint    = CASE WHEN @editor=1 THEN CONVERT(smallint, JSON_VALUE(@body, '$.year')) ELSE TRY_CONVERT(smallint, JSON_VALUE(@body, '$.year')) END;
    IF @year IS NULL
    BEGIN
        SELECT (SELECT CAST(NULL AS int) AS id, CAST(NULL AS varchar(20)) AS action,
                       N'year is required' AS [error]
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS results;
        RETURN;
    END

    DECLARE @zone int              = TRY_CONVERT(int, JSON_VALUE(@body, '$.zoneId'));
    DECLARE @lake uniqueidentifier = TRY_CONVERT(uniqueidentifier, JSON_VALUE(@body, '$.lakeId'));
    IF @zone IS NOT NULL AND @lake IS NOT NULL
    BEGIN
        SELECT (SELECT CAST(NULL AS int) AS id, CAST(NULL AS varchar(20)) AS action,
                       N'zoneId and lakeId are mutually exclusive' AS [error]
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS results;
        RETURN;
    END
    IF @lake IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dbo.lake WHERE lake_id = @lake)
    BEGIN
        SELECT (SELECT CAST(NULL AS int) AS id, CAST(NULL AS varchar(20)) AS action,
                       N'lakeId not found' AS [error]
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS results;
        RETURN;
    END
    -- zone numbers are per province/state (Ontario FMZ 10 is not Quebec zone 10): a zone rule needs its state
    IF @zone IS NOT NULL AND @state IS NULL
    BEGIN
        SELECT (SELECT CAST(NULL AS int) AS id, CAST(NULL AS varchar(20)) AS action,
                       N'zoneId requires state' AS [error]
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS results;
        RETURN;
    END
    IF @country IS NULL AND @lake IS NOT NULL
        SELECT TOP 1 @country = NULLIF(source_country, '') FROM dbo.vw_lake WHERE lake_id = @lake;
    SET @country = ISNULL(@country, 'CA');

    DECLARE @fish uniqueidentifier = TRY_CONVERT(uniqueidentifier, JSON_VALUE(@body, '$.fishId'));
    IF @fish IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dbo.fish WHERE fish_id = @fish)
    BEGIN
        SELECT (SELECT CAST(NULL AS int) AS id, CAST(NULL AS varchar(20)) AS action,
                       N'fishId not found' AS [error]
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS results;
        RETURN;
    END

    DECLARE @part            nvarchar(255) = ISNULL(JSON_VALUE(@body, '$.part'), N'');
    DECLARE @resident        tinyint       = ISNULL(CASE WHEN @editor=1 THEN CONVERT(tinyint, JSON_VALUE(@body, '$.residentType')) ELSE TRY_CONVERT(tinyint, JSON_VALUE(@body, '$.residentType')) END, 0);
    DECLARE @dateStart       date          = TRY_CONVERT(date, JSON_VALUE(@body, '$.dateStart'));
    DECLARE @startText       varchar(64)   = JSON_VALUE(@body, '$.startText');
    DECLARE @dateEnd         date          = TRY_CONVERT(date, JSON_VALUE(@body, '$.dateEnd'));
    DECLARE @endText         varchar(64)   = JSON_VALUE(@body, '$.endText');
    DECLARE @dayFlags        tinyint       = TRY_CONVERT(tinyint, JSON_VALUE(@body, '$.dayFlags'));
    DECLARE @sport           int           = TRY_CONVERT(int, JSON_VALUE(@body, '$.sport'));
    DECLARE @consr           int           = TRY_CONVERT(int, JSON_VALUE(@body, '$.consr'));
    DECLARE @possessionSport int           = TRY_CONVERT(int, JSON_VALUE(@body, '$.possessionSport'));
    DECLARE @possessionConsr int           = TRY_CONVERT(int, JSON_VALUE(@body, '$.possessionConsr'));
    DECLARE @minLengthCm     decimal(5,1)  = CASE WHEN @editor=1 THEN CONVERT(decimal(5,1), JSON_VALUE(@body, '$.minLengthCm')) ELSE TRY_CONVERT(decimal(5,1), JSON_VALUE(@body, '$.minLengthCm')) END;
    DECLARE @slotMinCm       decimal(5,1)  = CASE WHEN @editor=1 THEN CONVERT(decimal(5,1), JSON_VALUE(@body, '$.slotMinCm')) ELSE TRY_CONVERT(decimal(5,1), JSON_VALUE(@body, '$.slotMinCm')) END;
    DECLARE @slotMaxCm       decimal(5,1)  = CASE WHEN @editor=1 THEN CONVERT(decimal(5,1), JSON_VALUE(@body, '$.slotMaxCm')) ELSE TRY_CONVERT(decimal(5,1), JSON_VALUE(@body, '$.slotMaxCm')) END;
    DECLARE @slotOverLimit   tinyint       = CASE WHEN @editor=1 THEN CONVERT(tinyint, JSON_VALUE(@body, '$.slotOverLimit')) ELSE TRY_CONVERT(tinyint, JSON_VALUE(@body, '$.slotOverLimit')) END;
    DECLARE @methodFlags     tinyint       = TRY_CONVERT(tinyint, JSON_VALUE(@body, '$.methodFlags'));
    DECLARE @code            int           = TRY_CONVERT(int, JSON_VALUE(@body, '$.code'));
    DECLARE @link            nvarchar(255) = JSON_VALUE(@body, '$.link');
    DECLARE @text            nvarchar(max);
    SELECT @text = [text] FROM OPENJSON(@body) WITH ([text] nvarchar(max) '$.text');

    DECLARE @existingId int = CASE WHEN @editor = 1 THEN @edit_id END;
    IF @existingId IS NULL
    SELECT TOP 1 @existingId = id FROM dbo.regulations
    WHERE reg_year = @year AND (@editor = 1 OR country = @country)
      AND ((@state IS NULL AND state IS NULL) OR state = @state)
      AND ((@zone IS NULL AND zone_id IS NULL) OR zone_id = @zone)
      AND ((@lake IS NULL AND Lake_id IS NULL) OR Lake_id = @lake)
      AND ((@fish IS NULL AND fish_id IS NULL) OR fish_id = @fish)
      AND regulations_part = @part AND resident_type = @resident
      AND ((@dateStart IS NULL AND regulations_date_start IS NULL) OR regulations_date_start = @dateStart);

    DECLARE @action varchar(20);
    IF @existingId IS NULL
    BEGIN
        INSERT INTO dbo.regulations (country, state, zone_id, Lake_id, fish_id, reg_year, regulations_part, resident_type
            , regulations_date_start, regulations_start, regulations_date_end, regulations_end, day_flags
            , regulations_sport, regulations_consr, possession_sport, possession_consr
            , min_length_cm, slot_min_cm, slot_max_cm, slot_over_limit, method_flags
            , regulations_code, regulations_link, regulations_text)
        VALUES (@country, @state, @zone, @lake, @fish, @year, @part, @resident
            , @dateStart, @startText, @dateEnd, @endText, @dayFlags
            , @sport, @consr, @possessionSport, @possessionConsr
            , @minLengthCm, @slotMinCm, @slotMaxCm, @slotOverLimit, @methodFlags
            , @code, @link, @text);
        SET @existingId = SCOPE_IDENTITY();
        SET @action = 'inserted';
    END
    ELSE
    BEGIN
        UPDATE dbo.regulations SET
            state = @state, zone_id = @zone, Lake_id = @lake, fish_id = @fish,
            reg_year = @year, regulations_part = @part, resident_type = @resident,
            regulations_date_start = @dateStart, regulations_start = @startText,
            regulations_date_end   = @dateEnd,   regulations_end   = @endText,
            day_flags              = @dayFlags,
            regulations_sport      = @sport,     regulations_consr = @consr,
            possession_sport       = @possessionSport, possession_consr = @possessionConsr,
            min_length_cm           = @minLengthCm, slot_min_cm = @slotMinCm, slot_max_cm = @slotMaxCm,
            slot_over_limit         = @slotOverLimit, method_flags = @methodFlags,
            regulations_code        = @code, regulations_link = @link, regulations_text = @text,
            regulations_stamp       = GETUTCDATE()
        WHERE id = @existingId;
        SET @action = 'updated';
    END

    SELECT (
        SELECT @existingId AS id, @action AS action,
               CASE WHEN @lake IS NOT NULL THEN 'waterBody' WHEN @zone IS NOT NULL THEN 'zone' ELSE 'region' END AS scope
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
    ) AS results;
END TRY
BEGIN CATCH
    IF @editor=1 THROW; -- preserve legacy typed-parameter failures; do not clear invalid numeric limits
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- Native counterparts of Editor/LakeRegulation.aspx commands.
-- Caller: FishFind.Web.Features.Water.NativeLakeRegulationEditorCommands.SendAsync.
-- The caller owns the transaction and administrator authorization.
IF EXISTS (SELECT 1 FROM sys.procedures WHERE object_id=OBJECT_ID(N'dbo.sp_regulation_clone'))
    DROP PROCEDURE dbo.sp_regulation_clone
GO
CREATE PROCEDURE dbo.sp_regulation_clone
    @source uniqueidentifier, @target uniqueidentifier,
    @copied int OUTPUT, @skipped int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    INSERT dbo.regulations
      (country,state,zone_id,Lake_id,fish_id,chain,reg_year,regulations_part,resident_type,
       regulations_date_start,regulations_start,regulations_date_end,regulations_end,day_flags,
       regulations_sport,regulations_consr,possession_sport,possession_consr,
       min_length_cm,slot_min_cm,slot_max_cm,slot_over_limit,method_flags,
       regulations_code,regulations_link,regulations_text)
    SELECT s.country,s.state,s.zone_id,@target,s.fish_id,s.chain,s.reg_year,s.regulations_part,s.resident_type,
       s.regulations_date_start,s.regulations_start,s.regulations_date_end,s.regulations_end,s.day_flags,
       s.regulations_sport,s.regulations_consr,s.possession_sport,s.possession_consr,
       s.min_length_cm,s.slot_min_cm,s.slot_max_cm,s.slot_over_limit,s.method_flags,
       s.regulations_code,s.regulations_link,s.regulations_text
    FROM dbo.regulations s
    WHERE s.Lake_id=@source
      AND (s.fish_id IS NULL OR EXISTS
           (SELECT 1 FROM dbo.lake_fish lf WHERE lf.lake_id=@target AND lf.fish_id=s.fish_id))
      AND NOT EXISTS
          (SELECT 1 FROM dbo.regulations t WHERE t.Lake_id=@target AND t.reg_year=s.reg_year
           AND ISNULL(t.zone_id,-1)=ISNULL(s.zone_id,-1)
           AND ISNULL(CONVERT(char(36),t.fish_id),'')=ISNULL(CONVERT(char(36),s.fish_id),'')
           AND t.regulations_part=s.regulations_part AND t.resident_type=s.resident_type
           AND ISNULL(CONVERT(char(8),t.regulations_date_start,112),'')=
               ISNULL(CONVERT(char(8),s.regulations_date_start,112),''));
    SET @copied=@@ROWCOUNT;
    SELECT @skipped=COUNT(*) FROM dbo.regulations s
      WHERE s.Lake_id=@source AND s.fish_id IS NOT NULL
        AND NOT EXISTS(SELECT 1 FROM dbo.lake_fish lf WHERE lf.lake_id=@target AND lf.fish_id=s.fish_id);
END
GO

IF EXISTS (SELECT 1 FROM sys.procedures WHERE object_id=OBJECT_ID(N'dbo.sp_regulation_delete'))
    DROP PROCEDURE dbo.sp_regulation_delete
GO
CREATE PROCEDURE dbo.sp_regulation_delete @id int
AS
BEGIN
    SET NOCOUNT ON;
    -- ID-based deletion also applies to an inherited zone or province rule,
    -- exactly as the legacy administrator editor does.
    DELETE dbo.regulations WHERE id=@id;
END
GO
-- Caller: FishFind.Web.Features.Water.NativeLakeRegulationEditorRepository.LoadAsync.
-- Five result sets: header, fish catalogue, own fish, zone fish, all editable rules.
-- Historical years remain present; the editor applies the legacy superseded styling.
IF OBJECT_ID(N'dbo.sp_lake_regulation_editor_load',N'P') IS NOT NULL
    DROP PROCEDURE dbo.sp_lake_regulation_editor_load
GO
CREATE PROCEDURE dbo.sp_lake_regulation_editor_load @lake uniqueidentifier, @extra_zone int=NULL
AS
BEGIN
    SET NOCOUNT ON;
    -- header: state is NULL when the water body has no source province/state (no 'ON' fallback);
    -- country (3rd column) is the water body's source country, NULL when unknown.
    SELECT TOP 1 lake_name,CAST(NULLIF(source_state,'') AS char(2)) AS state,
        NULLIF(source_country,'') AS country FROM dbo.vw_lake WHERE lake_id=@lake;
    SELECT fish_id,fish_name FROM dbo.fish ORDER BY fish_name;
    SELECT fish_id FROM dbo.fn_regulation_editor_fish(@lake,0);
    SELECT fish_id FROM dbo.fn_regulation_editor_fish(@lake,1);
    SELECT r.id,r.zone_id,r.Lake_id,r.fish_id,ISNULL(r.fish_name,'') AS fish_name,
        r.reg_year,r.regulations_part,r.resident_type,r.regulations_date_start,r.regulations_start,
        r.regulations_date_end,r.regulations_end,r.day_flags,r.regulations_sport,r.regulations_consr,
        r.possession_sport,r.possession_consr,r.min_length_cm,r.slot_min_cm,r.slot_max_cm,
        r.slot_over_limit,r.method_flags,r.regulations_code,r.regulations_link,r.regulations_text
    FROM dbo.fn_lake_regulation_editor_rules(@lake,@extra_zone) r
    ORDER BY r.reg_year DESC,r.fish_name;
END
GO
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_del_river' AND type = 'P')
    DROP PROCEDURE dbo.sp_del_river
GO
CREATE PROCEDURE [dbo].[sp_del_river]  @lake_id uniqueidentifier 
WITH EXEC AS CALLER
AS 
BEGIN TRY  
SET NOCOUNT ON
    -- (the DELETE FROM Parking_Spot that stood here went with that retired table, 2026-08-11)
    DELETE FROM lake_fish WHERE @lake_id = lake_id
    DELETE FROM dbo.Tributaries  WHERE @lake_id = Main_Lake_id OR  @lake_id = Lake_id
	DELETE FROM lake  WHERE @lake_id = lake_id
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;  
GO 
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_add_tributary' AND type = 'P')
    DROP PROCEDURE dbo.sp_add_tributary
GO
/*
    @main_lake_id - could be  a river throu @lake_id
*/
CREATE PROCEDURE sp_add_tributary @main_lake_id uniqueidentifier, @lake_id uniqueidentifier, @type int, @lat float = NULL, @lon float = NULL
WITH EXEC AS CALLER
AS 
BEGIN TRY  
SET NOCOUNT ON
    DECLARE @loctype int =  (SELECT locType FROM lake WHERE lake_id = @lake_id);
    IF @type = 1   -- link to lake
	BEGIN
        INSERT INTO Tributaries ([Main_Lake_id], [Lake_id], side, lat, lon) VALUES (@main_lake_id, @lake_id, 1, @lat, @lon ); 
	END ELSE
	IF  @loctype IN (1, 8, 8192)
	BEGIN
        -- The reciprocal row is always INSERTed (@type = 2 "through" = inflow AND outflow).
        -- It must never re-point the water body's own self-referencing source (side 16) / mouth
        -- (side 32) rows: TR_Lake_INS creates those for every new lake, UK_Tributaries_Source /
        -- UK_Tributaries_Mouth keep them unique (one each), and dbo.fn_EditLakeLink returns them
        -- (its "code 2" branch, Main_Lake_id = Lake_id) for the Source/Mouth tabs of
        -- Editor/EditLakeLink.aspx -- they carry that point's zone/district/county/city/elevation.
        -- Sides 4 and 8 are under no unique index, so a water body may hold several inflows/outflows
        -- and an unconditional INSERT here cannot collide.
        --
        -- Until 2026-07-30 each branch read
        --     IF @srcid IS NOT NULL INSERT ... ELSE UPDATE ... WHERE id = @srcid AND @srcid IS NOT NULL
        -- whose ELSE could never match (@srcid is NULL exactly when that branch runs). Two bugs:
        -- a legacy lake with no source placeholder silently got NO reciprocal row at all, and the
        -- @type = 8 branch tested @srcid but updated @mthid -- re-pointing the mouth row into a
        -- side-8 row and destroying the Mouth tab's data. Covered by unit_test@Tributary.sql
        -- TEST 5-8 (5 and 8 confirmed FAILing first).
        IF @type IN (2, 4)   -- inflow
            INSERT INTO Tributaries (main_lake_id, lake_id, side, lat, lon) VALUES (@lake_id, @main_lake_id, 4, @lat, @lon);

        IF @type IN (2, 8)   -- outflow
            INSERT INTO Tributaries (main_lake_id, lake_id, side, lat, lon) VALUES (@lake_id, @main_lake_id, 8, @lat, @lon);
	END
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;  
GO 
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- Full legacy Editor/EditTributary.aspx Add operation; reciprocal rules remain in
-- sp_add_tributary. Caller: FishFind.Web.Features.Water.NativeTributaryEditorCommands.
-- The legacy Link operation deliberately inserts two forward side-1 rows.
IF OBJECT_ID(N'dbo.sp_tributary_editor_add',N'P') IS NOT NULL
    DROP PROCEDURE dbo.sp_tributary_editor_add
GO
CREATE PROCEDURE dbo.sp_tributary_editor_add
    @main_lake_id uniqueidentifier, @lake_id uniqueidentifier, @type int,
    @lat float=NULL, @lon float=NULL, @elevation float=NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @type NOT IN(1,2,4,8,64) OR @type IS NULL
        THROW 51000, 'Select a flow type and enter a valid water-body GUID.', 1;
    DECLARE @entry int=@@TRANCOUNT, @row int;
    IF @entry=0 BEGIN TRANSACTION;
    ELSE SAVE TRANSACTION TributaryEditorAdd;
    BEGIN TRY
        INSERT dbo.Tributaries(Main_Lake_id,Lake_id,side,lat,lon,elevation)
        VALUES(@main_lake_id,@lake_id,@type,@lat,@lon,@elevation);
        SET @row=CONVERT(int,SCOPE_IDENTITY());

        -- The shared procedure reports a failure as a row rather than raising.
        -- Capture it so the forward row and any trigger effects are rolled back too.
        DECLARE @errors TABLE(ErrorNumber int,ErrorSeverity int,ErrorState int,
            ErrorProcedure nvarchar(128),ErrorLine int,ErrorMessage nvarchar(4000));
        INSERT @errors EXEC dbo.sp_add_tributary @main_lake_id,@lake_id,@type,@lat,@lon;
        IF EXISTS(SELECT 1 FROM @errors)
            THROW 51001, 'The reciprocal tributary could not be added.', 1;
        IF @entry=0 COMMIT TRANSACTION;
        RETURN @row;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()=1
        BEGIN
            IF @entry=0 ROLLBACK TRANSACTION;
            ELSE ROLLBACK TRANSACTION TributaryEditorAdd;
        END
        ELSE IF XACT_STATE()=-1 AND @entry=0 ROLLBACK TRANSACTION;
        -- A doomed outer transaction belongs to the caller; never unwind it here.
        THROW;
    END CATCH;
END
GO

-- Caller: FishFind.Web.Features.Water.NativeTributaryEditorCommands.
-- Match the legacy fn_EditTributary visibility/side guard. Delete one selected row
-- only; do not cascade to its counterpart or alter source/mouth placeholders.
IF OBJECT_ID(N'dbo.sp_tributary_editor_delete',N'P') IS NOT NULL
    DROP PROCEDURE dbo.sp_tributary_editor_delete
GO
CREATE PROCEDURE dbo.sp_tributary_editor_delete @lake uniqueidentifier,@row int
AS
BEGIN
    SET NOCOUNT ON;
    DELETE t FROM dbo.Tributaries t
    WHERE t.id=@row AND EXISTS
        (SELECT 1 FROM dbo.fn_EditTributary(@lake) visible
         WHERE visible.id=t.id AND visible.side<=8);
    RETURN @@ROWCOUNT;
END
GO
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_assign_border' AND type = 'P')
    DROP PROCEDURE dbo.sp_assign_border
GO
/*
    when assign mouth or source the exchange lat/lon if missed
    called from FishTracker.Editor.EditLakeLink.ButtonSubmit_Click
*/
CREATE PROCEDURE sp_assign_border @lake_id uniqueidentifier
WITH EXEC AS CALLER
AS 
BEGIN TRY  
SET NOCOUNT ON;
    UPDATE LAKE SET stamp = getdate() WHERE lake_id = @lake_id
    -- set source/mouth if mouth/source was assigned
    UPDATE l SET lake_id = @lake_id FROM Tributaries l JOIN Tributaries t ON t.Main_Lake_id = @lake_id AND t.Lake_id = l.Main_Lake_id
        WHERE EXISTS (SELECT * FROM lake where locType IN (1,8,256) AND lake.lake_id = l.Main_Lake_id)
            AND l.Main_Lake_id = l.lake_id AND l.side IN (16,32) AND t.side IN (16,32) AND l.side <> t.side 
    -- se lat/lon
    UPDATE t SET t.lat = COALESCE(t.lat, m.lat), t.lon = COALESCE(t.lon, m.lon)
        FROM Tributaries t 
        JOIN ( SELECT * FROM Tributaries WHERE Main_Lake_id = @lake_id AND side IN (16,32) )m 
            ON t.Main_Lake_id = m.lake_id AND t.side <> m.side
        WHERE t.side IN (16,32)
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;  
GO 
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_exchange_latlon' AND type = 'P')
    DROP PROCEDURE dbo.sp_exchange_latlon
GO
/*
   exchange src/mnth ..  used only in MSSQLSMS mode
*/
CREATE PROCEDURE sp_exchange_latlon @lake_id uniqueidentifier
WITH EXEC AS CALLER
AS 
BEGIN TRY  
SET NOCOUNT ON;
 DECLARE @slat float, @slon float, @mlat float, @mlon float 
 select @slat = lat, @slon = lon from [Tributaries] where Main_Lake_id=Lake_id and side = 32 and Main_Lake_id = @lake_id
 select @mlat = lat, @mlon = lon from [Tributaries] where Main_Lake_id=Lake_id and side = 16 and Main_Lake_id = @lake_id
 update [Tributaries] set lat= @slat, lon = @slon WHERE Main_Lake_id=Lake_id and side = 16 and Main_Lake_id = @lake_id
 update [Tributaries] set lat= @mlat, lon = @mlon WHERE Main_Lake_id=Lake_id and side = 32 and Main_Lake_id = @lake_id
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;  
GO 
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_build_regulations' AND type = 'P')
    DROP PROCEDURE dbo.sp_build_regulations
GO
/*
   extract dor for river regulations in xml format
   Usage: EXEC sp_build_regulations '0c369d7b-849c-20c3-6274-0fd28a9dbbf4'
   Link:   https://files.ontario.ca/on-con-188/ONCON-188_MNRF_CR_ontario-fishing-regulations-summary-v2.pdf
   Source: https://www.ontario.ca/page/sport-fishing-variation-order-fisheries-management-zone-1
*/
CREATE PROCEDURE sp_build_regulations @lake_id uniqueidentifier
WITH EXEC AS CALLER
AS 
BEGIN TRY  
SET NOCOUNT ON;
    DECLARE @locType int, @lake_name sysname, @link nvarchar(1024), @IsFish bit, @regulations nvarchar(255), @link_reg nvarchar(255), @noFish bit

    SELECT @locType=locType, @lake_name=lake_name, @link=link, @IsFish=IsFish, @regulations=regulations, @link_reg=link_reg, @noFish=noFish 
        FROM lake v LEFT JOIN Tributaries t ON v.lake_id = t.Lake_id AND t.side IN (16, 32)
        WHERE v.lake_id = @lake_id;

    DECLARE @rg XML = (SELECT * FROM dbo.fn_GetLakeRegulations( @lake_id ) WHERE lake_id = @lake_id FOR XML AUTO)

    IF @lake_name IS NOt NULL
    BEGIN
        DECLARE @rs XML = (SELECT lake_id, @locType AS locType, @lake_name AS lake_name, @link AS link, @IsFish AS IsFish
            , @regulations AS regulations, @link_reg AS link_reg, @noFish AS noFish FROM lake WHERE lake_id = @lake_id FOR XML AUTO, BINARY BASE64)
        IF @rs IS NOT NULL
        BEGIN
          SELECT CAST( COALESCE(CAST(@rs AS nvarchar(MAX)), '') + COALESCE(CAST(@rg AS nvarchar(MAX)), '') AS xml) AS doc;
        END
    END
    RETURN @@ROWCOUNT      
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;  
GO 
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_delete_with_cascade' AND type = 'P')
    DROP PROCEDURE dbo.sp_delete_with_cascade
GO
/* 
Recursive row delete procedure. 

It deletes all rows in the table specified that conform to the criteria selected, 
while also deleting any child/grandchild records and so on.  This is designed to do the 
same sort of thing as Access's cascade delete function. It first reads the sysforeignkeys 
table to find any child tables, then deletes the soon-to-be orphan records from them using 
recursive calls to this procedure. Once all child records are gone, the rows are deleted 
from the selected table.   It is designed at this time to be run at the command line. It could 
also be used in code, but the printed output will not be available.
*/
CREATE PROCEDURE dbo.sp_delete_with_cascade
(
@cTableName varchar(50), /* name of the table where rows are to be deleted */
@cCriteria nvarchar(1000) /* criteria used to delete the rows required */
)
As
BEGIN
SET NOCOUNT ON
declare     @cTab varchar(255), /* name of the child table */
    @cCol varchar(255), /* name of the linking field on the child table */
    @cRefTab varchar(255), /* name of the parent table */
    @cRefCol varchar(255), /* name of the linking field in the parent table */
    @cFKName varchar(255), /* name of the foreign key */
    @cSQL nvarchar(1000), /* query string passed to the sp_ExecuteSQL procedure */
    @cChildCriteria nvarchar(1000) /* criteria to be used to delete 
                                           records from the child table */


/* declare the cursor containing the foreign key constraint information */
DECLARE cFKey CURSOR LOCAL FOR 
SELECT SO1.name AS Tab, 
       SC1.name AS Col, 
       SO2.name AS RefTab, 
       SC2.name AS RefCol, 
       FO.name AS FKName
FROM dbo.sysforeignkeys FK  
INNER JOIN dbo.syscolumns SC1 ON FK.fkeyid = SC1.id 
                              AND FK.fkey = SC1.colid 
INNER JOIN dbo.syscolumns SC2 ON FK.rkeyid = SC2.id 
                              AND FK.rkey = SC2.colid 
INNER JOIN dbo.sysobjects SO1 ON FK.fkeyid = SO1.id 
INNER JOIN dbo.sysobjects SO2 ON FK.rkeyid = SO2.id 
INNER JOIN dbo.sysobjects FO ON FK.constid = FO.id
WHERE SO2.Name = @cTableName

OPEN cFKey
FETCH NEXT FROM cFKey INTO @cTab, @cCol, @cRefTab, @cRefCol, @cFKName
WHILE @@FETCH_STATUS = 0
     BEGIN
    /* build the criteria to delete rows from the child table. As it uses the 
           criteria passed to this procedure, it gets progressively larger with 
           recursive calls */
    SET @cChildCriteria = @cCol + ' in (SELECT [' + @cRefCol + '] FROM [' + 
                              @cRefTab +'] WHERE ' + @cCriteria + ')'
    /* call this procedure to delete the child rows */
    EXEC sp_delete_with_cascade @cTab, @cChildCriteria 
    FETCH NEXT FROM cFKey INTO @cTab, @cCol, @cRefTab, @cRefCol, @cFKName
     END
Close cFKey
DeAllocate cFKey
/* finally delete the rows from this table and display the rows affected  */
SET @cSQL = 'DELETE FROM [' + @cTableName + '] WHERE ' + @cCriteria
/* change NOCOUNT option as smartgwt as complains if there is no count returned */
SET NOCOUNT OFF
EXEC sp_ExecuteSQL @cSQL;
END;
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_sys_update_loc' AND type = 'P')
    DROP PROCEDURE dbo.sp_sys_update_loc
GO
 
CREATE PROCEDURE sp_sys_update_loc @line sysname, @loc sysname, @district sysname
WITH EXEC AS CALLER
AS 
BEGIN TRY  
SET NOCOUNT ON;
	update [Tributaries] set [district] = @district, location = @loc  where TRIM(@line) in (location, [district])

	update [Tributaries] set location = @district, [district] = @loc  where [district] = @loc
 
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;  
GO 


------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_save_lake_state' AND type = 'P')
    DROP PROCEDURE dbo.sp_save_lake_state
GO

/*
	save river state to database

	declare @data xml = N'<root PH="4" TDS="3.4"/>';
	EXEC sp_save_lake_state @data,  '743a5733-bf0d-11d8-92e2-080020a0f4c9', 4
	SELECT * FROM Lake_State WHERE lake_id = '743a5733-bf0d-11d8-92e2-080020a0f4c9'
*/
 
CREATE PROCEDURE dbo.sp_save_lake_state @data xml, @lake_id uniqueidentifier,  @month int
WITH EXEC AS CALLER
AS 
BEGIN TRY  
SET NOCOUNT ON;
  IF NOT EXISTS (SELECT * FROM Lake_State WHERE Lake_id = @lake_id AND [month] = @month)
  BEGIN   -- get latest changed month
	INSERT INTO Lake_State (PH, phosphorus, TDS, Conductivity, Alkalinity, Hardness, Sodium
		, Chloride, Bicarbonate, Transparency, Oxygen, Salinity, Clarity, Velocity, water_degree, air_degree
		, [month], lake_id )
		SELECT TOP 1 PH, phosphorus, TDS, Conductivity, Alkalinity, Hardness, Sodium
		, Chloride, Bicarbonate, Transparency, Oxygen, Salinity, Clarity, Velocity, water_degree, air_degree
		, @month, lake_id FROM Lake_State
			WHERE lake_id = @lake_id ORDER BY stamp DESC

	IF NOT EXISTS (SELECT * FROM Lake_State WHERE Lake_id = @lake_id AND [month] = @month)
		INSERT INTO Lake_State ( [month], lake_id) VALUES (@month, @lake_id)
  END;

  ;WITH cte AS
  (
	SELECT  X.C.value(N'@PH', N'float')      as ph
	 , X.C.value(N'@phosphorus', N'float')   as phosphorus
	 , X.C.value(N'@TDS', N'float')          as tds
	 , X.C.value(N'@Conductivity', N'float') as Conductivity
	 , X.C.value(N'@Alkalinity', N'float')   as Alkalinity
	 , X.C.value(N'@Hardness', N'float')     as Hardness
	 , X.C.value(N'@Sodium', N'float')       as Sodium
	 , X.C.value(N'@Chloride', N'float')     as Chloride
	 , X.C.value(N'@Bicarbonate', N'float')  as Bicarbonate
	 , X.C.value(N'@Transparency', N'float') as Transparency
	 , X.C.value(N'@Oxygen', N'float')       as Oxygen
	 , X.C.value(N'@Salinity', N'float')     as Salinity
	 , X.C.value(N'@Clarity', N'float')      as Clarity
	 , X.C.value(N'@Velocity', N'float')     as Velocity
	 , X.C.value(N'@water_degree', N'float') as water_degree
	 , X.C.value(N'@air_degree', N'float')   as air_degree
	 , X.C.value(N'@cold_cool', N'bit')      as cold_cool
	 , X.C.value(N'@flow_stand', N'bit')     as flow_stand
	  FROM (SELECT @data AS XML_DATA) DATA CROSS APPLY DATA.XML_DATA.nodes(N'/root') as X(C)
  )update l SET l.ph = cte.ph,           l.phosphorus  = cte.phosphorus 
	, l.Conductivity = cte.Conductivity, l.Alkalinity  = cte.Alkalinity 
	, l.Hardness     = cte.Hardness ,    l.Sodium      = cte.Sodium 
	, l.Chloride     = cte.Chloride  ,   l.Bicarbonate = cte.Bicarbonate 
	, l.Transparency = cte.Transparency, l.Oxygen      = cte.Oxygen 
	, l.Salinity     = cte.Salinity  ,   l.Clarity     = cte.Clarity 
	, l.Velocity     = cte.Velocity ,    l.tds         = cte.tds
	, l.water_degree = cte.water_degree, l.air_degree  = cte.air_degree
	, l.flow_stand = cte.flow_stand,     l.cold_cool  = cte.cold_cool
  FROM cte JOIN Lake_State l ON l.lake_id = @lake_id AND l.month = @month

  RETURN @@ROWCOUNT;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;     

GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'spUpdateFishFood' AND type = 'P')
    DROP PROCEDURE dbo.spUpdateFishFood
GO


CREATE PROCEDURE dbo.spUpdateFishFood @fish_id uniqueidentifier
   , @food_habitat int, @locked bit, @editor uniqueidentifier
   , @terrestrial_insects int
   , @terrestrial_animals int
   , @crustaceans int
   , @node_food_habitat nvarchar(max)
WITH EXEC AS CALLER
AS 
BEGIN TRY  
SET NOCOUNT ON;
	UPDATE dbo.fish Set stamp = GETUTCDATE(), locked = @locked, editor=@editor 
	  , food_habitat=@food_habitat, terrestrial_insects=@terrestrial_insects
	  , terrestrial_animals=@terrestrial_animals, crustaceans=@crustaceans
	  , node_food_habitat = @node_food_habitat
	  WHERE fish_id =  @fish_Id;

  RETURN @@ROWCOUNT;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;   
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'spUpdateFishPredator' AND type = 'P')
    DROP PROCEDURE dbo.spUpdateFishPredator
GO

/*
		Add fish as a food for predator

		EXEC  dbo.spUpdateFishPredator '2cffb500-3e59-4120-9460-055856e9ac5c', 'dc38e981-2a0e-4f55-9179-6c6f9619cf0b'
*/

CREATE PROCEDURE dbo.spUpdateFishPredator @fish_id uniqueidentifier, @predator_id uniqueidentifier
WITH EXEC AS CALLER
AS 
BEGIN TRY  
SET NOCOUNT ON;
    IF @fish_id = @predator_id
		RETURN;
	If NOT EXISTS (SELECT * FROM fish_predator WHERE fish_id = @fish_id AND @predator_id = predator_id)
		INSERT INTO fish_predator (fish_id, predator_id) VALUES (@fish_id, @predator_id);

  RETURN @@ROWCOUNT;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;   
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- used in water data services
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_DisableWaterStation' AND type = 'P')
    DROP PROCEDURE dbo.sp_DisableWaterStation
GO

CREATE OR ALTER PROCEDURE dbo.sp_DisableWaterStation
    @mli varchar(64)
AS
SET NOCOUNT ON
BEGIN TRY 

    UPDATE dbo.WaterStation SET supported = 0 WHERE mli = @mli;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH

GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- Drop existing procedure if it exists
IF OBJECT_ID('dbo.sp_upsert_fish_catch_probability', 'P') IS NOT NULL
    DROP PROCEDURE dbo.sp_upsert_fish_catch_probability;
GO
/*
-- Example: Set catch probabilities for Salmon, Chinook
EXEC dbo.sp_upsert_fish_catch_probability 
    @fish_id = '5d069a33-6b36-4314-bd49-8a32a6c92245',
    @probability_jan = 5,
    @probability_feb = 5,
    @probability_mar = 10,
    @probability_apr = 30,
    @probability_may = 100,
    @probability_jun = 220,
    @probability_jul = 380,
    @probability_aug = 500,
    @probability_sep = 480,
    @probability_oct = 260,
    @probability_nov = 80,
    @probability_dec = 10;
*/

/*  stored procedure that accepts a fish ID and 12 probability values for storing the catch probability for each month. 
The procedure will validate the input, then use a MERGE statement to insert or update the probabilities 
in the fish_catch_probability table. It will return the number of rows affected.
*/
CREATE PROCEDURE dbo.sp_upsert_fish_catch_probability
(
    @fish_id            uniqueidentifier,
    @probability_jan    smallint,
    @probability_feb    smallint,
    @probability_mar    smallint,
    @probability_apr    smallint,
    @probability_may    smallint,
    @probability_jun    smallint,
    @probability_jul    smallint,
    @probability_aug    smallint,
    @probability_sep    smallint,
    @probability_oct    smallint,
    @probability_nov    smallint,
    @probability_dec    smallint
)
AS
SET NOCOUNT ON
	BEGIN TRY 
 -- Validate fish_id exists
    IF NOT EXISTS (SELECT 1 FROM dbo.fish WHERE fish_id = @fish_id)
    BEGIN
        RAISERROR('Fish ID does not exist in fish table', 16, 1);
        RETURN;
    END

    -- Validate all probabilities are in valid range (0-500)
    IF (@probability_jan NOT BETWEEN 0 AND 500 OR
        @probability_feb NOT BETWEEN 0 AND 500 OR
        @probability_mar NOT BETWEEN 0 AND 500 OR
        @probability_apr NOT BETWEEN 0 AND 500 OR
        @probability_may NOT BETWEEN 0 AND 500 OR
        @probability_jun NOT BETWEEN 0 AND 500 OR
        @probability_jul NOT BETWEEN 0 AND 500 OR
        @probability_aug NOT BETWEEN 0 AND 500 OR
        @probability_sep NOT BETWEEN 0 AND 500 OR
        @probability_oct NOT BETWEEN 0 AND 500 OR
        @probability_nov NOT BETWEEN 0 AND 500 OR
        @probability_dec NOT BETWEEN 0 AND 500)
    BEGIN
        RAISERROR('All probability values must be between 0 and 500', 16, 1);
        RETURN;
    END

    -- Create a table variable with all 12 months
    DECLARE @MonthData TABLE (month tinyint, probability smallint);
    
    INSERT INTO @MonthData (month, probability)
    VALUES 
        (1,  @probability_jan),
        (2,  @probability_feb),
        (3,  @probability_mar),
        (4,  @probability_apr),
        (5,  @probability_may),
        (6,  @probability_jun),
        (7,  @probability_jul),
        (8,  @probability_aug),
        (9,  @probability_sep),
        (10, @probability_oct),
        (11, @probability_nov),
        (12, @probability_dec);

    -- Use MERGE to insert or update all 12 months
    MERGE INTO dbo.fish_catch_probability AS target
    USING @MonthData AS source
    ON target.fish_id = @fish_id AND target.month = source.month
    WHEN MATCHED THEN
        UPDATE SET target.probability = source.probability
    WHEN NOT MATCHED THEN
        INSERT (fish_id, month, probability)
        VALUES (@fish_id, source.month, source.probability);
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;          
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- Step 1: Create a User-Defined Table Type
IF TYPE_ID('dbo.DailyProbabilityType') IS NOT NULL
    DROP TYPE dbo.DailyProbabilityType;
GO

/*
-- Declare and populate the table variable
DECLARE @probs dbo.DailyProbabilityType;

INSERT INTO @probs ([day], probability)
VALUES 
    (1, 30), (2, 35), (3, 40), (4, 45), (5, 50), (6, 55), (7, 60),
    (8, 65), (9, 70), (10, 75), (11, 80), (12, 85), (13, 90), (14, 95),
    (15, 100), (16, 95), (17, 90), (18, 85), (19, 80), (20, 75),
    (21, 70), (22, 65), (23, 60), (24, 55), (25, 50), (26, 45), (27, 40), (28, 35);

EXEC dbo.sp_upsert_fish_lunar_catch_probability 
    @fish_id = '5d069a33-6b36-4314-bd49-8a32a6c92245',
    @probabilities = @probs;    


    Alternative procedure that accepts a fish ID and a table-valued parameter (TVP) containing day and probability values. 
    The procedure will validate the input, then use a MERGE statement to insert or update the probabilities in the fish_lunar_catch_probability table. 
    It will return the number of rows affected.
*/

CREATE TYPE dbo.DailyProbabilityType AS TABLE
(
    [day]       tinyint NOT NULL PRIMARY KEY,
    probability smallint NOT NULL
);
GO

-- Step 2: Create the stored procedure using TVP
IF OBJECT_ID('dbo.sp_upsert_fish_lunar_catch_probability', 'P') IS NOT NULL
    DROP PROCEDURE dbo.sp_upsert_fish_lunar_catch_probability;
GO

CREATE PROCEDURE dbo.sp_upsert_fish_lunar_catch_probability
(
    @fish_id uniqueidentifier,
    @probabilities dbo.DailyProbabilityType READONLY
)
AS
SET NOCOUNT ON
BEGIN TRY

    -- Validate fish_id exists
    IF NOT EXISTS (SELECT 1 FROM dbo.fish WHERE fish_id = @fish_id)
    BEGIN
        RAISERROR('Fish ID does not exist in fish table', 16, 1);
        RETURN;
    END

    -- Validate day range (1-28)
    IF EXISTS (SELECT 1 FROM @probabilities WHERE [day] < 1 OR [day] > 28)
    BEGIN
        RAISERROR('Day values must be between 1 and 28', 16, 1);
        RETURN;
    END

    -- Validate probability range (0-100)
    IF EXISTS (SELECT 1 FROM @probabilities WHERE probability < 0 OR probability > 100)
    BEGIN
        RAISERROR('Probability values must be between 0 and 100', 16, 1);
        RETURN;
    END

    -- MERGE to insert or update
    MERGE INTO dbo.fish_lunar_catch_probability AS target
    USING @probabilities AS source
    ON target.fish_id = @fish_id AND target.[day] = source.[day]
    WHEN MATCHED THEN
        UPDATE SET target.probability = source.probability
    WHEN NOT MATCHED THEN
        INSERT (fish_id, [day], probability)
        VALUES (@fish_id, source.[day], source.probability);

END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'spPersistIpBan' AND type = 'P')
    DROP PROCEDURE dbo.spPersistIpBan
GO

-- Called by FishTracker Global.asax.cs PersistIpBan. ip4 <> '' lets the filtered indexes be used (see dbo.IsIpBanned);
-- baned IN (0, 1) is every row, stated so that IX_SessionHandler_Baned_Ip4 (baned, ip4) is seeked twice, not scanned.
-- FORCESEEK: see dbo.IsIpBanned.
-- The rows are found first and updated by id, so this locks the table row before the index row, as spRegisterPageHit
-- does. In one statement it locked them the other way round, and a ban deadlocked with a page hit of the same IP.
CREATE PROCEDURE [dbo].spPersistIpBan (@counterPage int, @agent nvarchar(255), @host nvarchar(255), @ip4 varchar(15), @startPage nvarchar(255), @baned bit, @id uniqueidentifier)
AS
SET NOCOUNT ON
	BEGIN TRY 
	 DECLARE @rows TABLE (id uniqueidentifier NOT NULL PRIMARY KEY)
	 INSERT INTO @rows (id) SELECT id FROM dbo.SessionHandler WITH (FORCESEEK (IX_SessionHandler_Baned_Ip4 (baned, ip4))) WHERE baned IN (0, 1) AND ip4 = @ip4 AND ip4 <> ''
	 UPDATE s SET counterPage = @counterPage, userAgent = @agent, host = @host, baned = 1 FROM dbo.SessionHandler s JOIN @rows r ON r.id = s.id
     IF @@ROWCOUNT > 0
     BEGIN
        RETURN;
     END
     INSERT INTO SessionHandler (id, userAgent, host, startPage, baned, ip4, counterPage) VALUES (@id, @agent, @host, @startPage, @baned, @ip4, @counterPage)
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;          
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'spRegisterPageHit' AND type = 'P')
    DROP PROCEDURE dbo.spRegisterPageHit
GO

-- Called by FishTracker Global.asax.cs RegisterPageHit. ip4 <> '' lets the filtered indexes be used (see dbo.IsIpBanned).
CREATE PROCEDURE [dbo].spRegisterPageHit(@counterPage int, @agent nvarchar(255), @host nvarchar(255), @ip4 varchar(15), @startPage nvarchar(255), @baned bit, @id uniqueidentifier)
AS
SET NOCOUNT ON
	BEGIN TRY 
	 UPDATE SessionHandler SET counterPage = ISNULL(counterPage, 0) + @counterPage, userAgent = @agent, host = @host, startPage = @startPage, baned = 0 WHERE activityDate = CAST(GETUTCDATE() AS date) AND ip4 = @ip4 AND ip4 <> ''
     IF @@ROWCOUNT > 0
     BEGIN
        RETURN;
     END
     INSERT INTO SessionHandler (id, userAgent, host, startPage, baned, ip4, counterPage) VALUES (@id, @agent, @host, @startPage, @baned, @ip4, @counterPage)
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER()    AS ErrorNumber,    ERROR_SEVERITY() AS ErrorSeverity, ERROR_STATE()   AS ErrorState
         , ERROR_PROCEDURE() AS ErrorProcedure, ERROR_LINE()     AS ErrorLine,     ERROR_MESSAGE() AS ErrorMessage;
END CATCH;          
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_add_catch_memo' AND type = 'P')
    DROP PROCEDURE dbo.sp_add_catch_memo
GO

-- 7. sp_add_catch_memo : upsert (author + 60-day lock enforced) --------------
CREATE OR ALTER PROCEDURE dbo.sp_add_catch_memo
    @id          UNIQUEIDENTIFIER,
    @lake_id     UNIQUEIDENTIFIER,
    @userid      UNIQUEIDENTIFIER,
    @fish_id     UNIQUEIDENTIFIER = NULL,
    @species     NVARCHAR(120)    = NULL,
    @angler      NVARCHAR(200)    = NULL,   -- who caught it, when not the author; NULL on update keeps it
    @title       NVARCHAR(200)    = NULL,
    @text        NVARCHAR(MAX)    = NULL,
    @lat         FLOAT            = NULL,
    @lon         FLOAT            = NULL,
    @method      NVARCHAR(200)    = NULL,
    @tackle      NVARCHAR(200)    = NULL,
    @lure        NVARCHAR(200)    = NULL,
    @catch_date  DATETIME2        = NULL,
    @weight      FLOAT            = NULL,
    @weight_unit NVARCHAR(8)      = NULL,   -- 'kg' | 'lb'
    @length      FLOAT            = NULL,
    @length_unit NVARCHAR(8)      = NULL,   -- 'cm' | 'in'
    @released    BIT              = NULL,   -- 1 = catch & release
    @private     BIT              = 0,      -- 1 = only author + admins see it
    @weather_temp     FLOAT         = NULL,   -- snapshot from dbo.fn_catch_weather_snapshot at save time
    @weather_pressure FLOAT         = NULL,
    @weather_text     NVARCHAR(64)  = NULL,
    @weather_icon     NVARCHAR(255) = NULL,
    @water_temp       FLOAT         = NULL,   -- water temp snapshot from dbo.fn_catch_weather_snapshot
    @is_admin    BIT              = 0
AS
BEGIN
    SET NOCOUNT ON;

    -- a catch log an admin took down after reports (sp_content_report_decide) cannot be shared again
    IF EXISTS (SELECT 1 FROM dbo.content_report
                WHERE content_report_kind = 2 AND content_report_target = @id AND content_report_status = 1)
        SET @private = 1;

    IF EXISTS (SELECT 1 FROM dbo.catch_memo WHERE catch_memo_id = @id)
    BEGIN
        UPDATE dbo.catch_memo
        SET catch_memo_fish_id     = @fish_id,
            catch_memo_species     = @species,
            catch_memo_angler      = COALESCE(@angler, catch_memo_angler),
            catch_memo_title       = @title,
            catch_memo_text        = @text,
            catch_memo_lat         = @lat,
            catch_memo_lon         = @lon,
            catch_memo_method      = @method,
            catch_memo_tackle      = @tackle,
            catch_memo_lure        = @lure,
            catch_memo_catch_date  = @catch_date,
            catch_memo_weight      = @weight,
            catch_memo_weight_unit = @weight_unit,
            catch_memo_length      = @length,
            catch_memo_length_unit = @length_unit,
            catch_memo_released    = @released,
            catch_memo_private     = ISNULL(@private, 0),
            catch_memo_weather_temp     = @weather_temp,
            catch_memo_weather_pressure = @weather_pressure,
            catch_memo_weather_text     = @weather_text,
            catch_memo_weather_icon     = @weather_icon,
            catch_memo_water_temp       = @water_temp,
            catch_memo_updated     = SYSUTCDATETIME()
        WHERE catch_memo_id = @id
          AND ( @is_admin = 1
                OR ( catch_memo_userid = @userid
                     AND DATEDIFF(DAY, catch_memo_created, SYSUTCDATETIME()) <= 60
                     AND dbo.fn_user_is_deleted(@userid) = 0 ) );
    END
    -- a deleted account adds nothing new; @is_admin does not matter here, docapi always sends 1
    ELSE IF dbo.fn_user_is_deleted(@userid) = 0
    BEGIN
        INSERT INTO dbo.catch_memo
            (catch_memo_id, catch_memo_lake_id, catch_memo_userid, catch_memo_fish_id,
             catch_memo_species, catch_memo_angler, catch_memo_title, catch_memo_text, catch_memo_lat, catch_memo_lon,
             catch_memo_method, catch_memo_tackle, catch_memo_lure, catch_memo_catch_date,
             catch_memo_weight, catch_memo_weight_unit, catch_memo_length, catch_memo_length_unit,
             catch_memo_released, catch_memo_private,
             catch_memo_weather_temp, catch_memo_weather_pressure, catch_memo_weather_text, catch_memo_weather_icon,
             catch_memo_water_temp)
        VALUES
            (@id, @lake_id, @userid, @fish_id,
             @species, @angler, @title, @text, @lat, @lon,
             @method, @tackle, @lure, @catch_date,
             @weight, @weight_unit, @length, @length_unit,
             @released, ISNULL(@private, 0),
             @weather_temp, @weather_pressure, @weather_text, @weather_icon,
             @water_temp);
    END
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_user_spot_save' AND type = 'P')
    DROP PROCEDURE dbo.sp_user_spot_save
GO
-- sp_user_spot_save : creates or changes one of @userid's saved spots (dbo.user_spot). @id is the caller's, so a
-- retried save updates instead of duplicating. A spot of another account is never touched. Coordinates must be on the
-- globe and the name not blank; @lake_id that is not a dbo.lake row is stored as NULL.
--   @result  1 inserted, 2 updated, 0 the id belongs to another account, -1 the account already has 500 spots,
--            -2 bad name or coordinates, or a deleted account
-- Called by: docapi SpotController POST /api/v1/spot (envfish-droid saved spots).
CREATE OR ALTER PROCEDURE dbo.sp_user_spot_save
    @id      UNIQUEIDENTIFIER,
    @userid  UNIQUEIDENTIFIER,
    @name    NVARCHAR(128),
    @lat     FLOAT,
    @lon     FLOAT,
    @lake_id UNIQUEIDENTIFIER = NULL,
    @note    NVARCHAR(1000)   = NULL,
    @result  INT              = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @name = NULLIF(LTRIM(RTRIM(@name)), N'');
    SET @note = NULLIF(LTRIM(RTRIM(@note)), N'');
    IF @id IS NULL OR @userid IS NULL OR @name IS NULL OR @lat IS NULL OR @lon IS NULL
       OR @lat NOT BETWEEN -90 AND 90 OR @lon NOT BETWEEN -180 AND 180
       OR dbo.fn_user_is_deleted(@userid) = 1
    BEGIN
        SET @result = -2;
        RETURN;
    END;
    IF @lake_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dbo.lake WHERE lake_id = @lake_id)
        SET @lake_id = NULL;

    DECLARE @owner UNIQUEIDENTIFIER = (SELECT user_spot_userid FROM dbo.user_spot WHERE user_spot_id = @id);
    IF @owner IS NOT NULL
    BEGIN
        IF @owner <> @userid
        BEGIN
            SET @result = 0;
            RETURN;
        END;
        UPDATE dbo.user_spot
           SET user_spot_name = @name, user_spot_lat = @lat, user_spot_lon = @lon, user_spot_lake_id = @lake_id,
               user_spot_note = @note, user_spot_updated = SYSUTCDATETIME()
         WHERE user_spot_id = @id;
        SET @result = 2;
        RETURN;
    END;
    IF (SELECT COUNT(*) FROM dbo.user_spot WHERE user_spot_userid = @userid) >= 500
    BEGIN
        SET @result = -1;
        RETURN;
    END;
    INSERT INTO dbo.user_spot (user_spot_id, user_spot_userid, user_spot_lake_id, user_spot_name, user_spot_lat,
                               user_spot_lon, user_spot_note)
    VALUES (@id, @userid, @lake_id, @name, @lat, @lon, @note);
    SET @result = 1;
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_user_spot_delete' AND type = 'P')
    DROP PROCEDURE dbo.sp_user_spot_delete
GO
-- sp_user_spot_delete : deletes one of @userid's saved spots. @deleted = 1 when it was theirs and is gone, else 0
-- (no such spot, or another account's: the two are not told apart).
-- Called by: docapi SpotController POST /api/v1/spot/{id}/delete.
CREATE OR ALTER PROCEDURE dbo.sp_user_spot_delete
    @id      UNIQUEIDENTIFIER,
    @userid  UNIQUEIDENTIFIER,
    @deleted INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DELETE FROM dbo.user_spot WHERE user_spot_id = @id AND user_spot_userid = @userid;
    SET @deleted = @@ROWCOUNT;
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_user_follow_set' AND type = 'P')
    DROP PROCEDURE dbo.sp_user_follow_set
GO
-- sp_user_follow_set : @userid starts (@follow = 1) or stops (@follow = 0) following a water body (@kind 1) or a fish
-- (@kind 2). Repeating either is harmless, also at the same instant, so a retried call is safe.
--   @result  1 now followed (new or already), 0 now not followed (removed or never was), -1 the account already
--            follows 500, -2 bad kind, a deleted account, or the target is not a dbo.lake / dbo.fish row
-- Called by: docapi FollowController POST /api/v1/follow (envfish-droid Follow buttons).
CREATE OR ALTER PROCEDURE dbo.sp_user_follow_set
    @userid UNIQUEIDENTIFIER,
    @kind   TINYINT,
    @target UNIQUEIDENTIFIER,
    @follow BIT,
    @result INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    IF @userid IS NULL OR @target IS NULL OR @follow IS NULL OR @kind NOT IN (1, 2) OR dbo.fn_user_is_deleted(@userid) = 1
    BEGIN
        SET @result = -2;
        RETURN;
    END;
    IF @follow = 0
    BEGIN
        DELETE FROM dbo.user_follow
         WHERE user_follow_userid = @userid AND user_follow_kind = @kind AND user_follow_target = @target;
        SET @result = 0;
        RETURN;
    END;
    IF EXISTS (SELECT 1 FROM dbo.user_follow
                WHERE user_follow_userid = @userid AND user_follow_kind = @kind AND user_follow_target = @target)
    BEGIN
        SET @result = 1;
        RETURN;
    END;
    IF (@kind = 1 AND NOT EXISTS (SELECT 1 FROM dbo.lake WHERE lake_id = @target))
       OR (@kind = 2 AND NOT EXISTS (SELECT 1 FROM dbo.fish WHERE fish_id = @target))
    BEGIN
        SET @result = -2;
        RETURN;
    END;
    IF (SELECT COUNT(*) FROM dbo.user_follow WHERE user_follow_userid = @userid) >= 500
    BEGIN
        -- the same call running in parallel may have added it as number 500
        SET @result = CASE WHEN EXISTS (SELECT 1 FROM dbo.user_follow
                                         WHERE user_follow_userid = @userid AND user_follow_kind = @kind AND user_follow_target = @target)
                           THEN 1 ELSE -1 END;
        RETURN;
    END;
    -- the same call running in parallel may have added it since the check above. These locks make the second one wait here
    -- and then add nothing; they are taken on the primary key, the index every insert and delete locks first
    INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target)
    SELECT @userid, @kind, @target
     WHERE NOT EXISTS (SELECT 1 FROM dbo.user_follow WITH (UPDLOCK, HOLDLOCK, INDEX(PK_user_follow))
                        WHERE user_follow_userid = @userid AND user_follow_kind = @kind AND user_follow_target = @target);
    SET @result = 1;
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_push_device_set' AND type = 'P')
    DROP PROCEDURE dbo.sp_push_device_set
GO
-- sp_push_device_set : account @userid wants push alerts on the phone that holds FCM token @token. A token another
-- account had moves to this one. Registering again only moves push_device_seen, so a retried call is safe. An account
-- keeps the 10 devices it registered last: an 11th replaces the one registered longest ago (an app that was removed
-- leaves its token behind, and refusing would shut out the phone in use).
--   @result  1 registered, -2 bad token (shorter than 32 or longer than 4096 characters), -3 no such live account
-- Called by: docapi PushDeviceController POST /api/v1/push/device (envfish-droid News alerts switch).
CREATE OR ALTER PROCEDURE dbo.sp_push_device_set
    @userid UNIQUEIDENTIFIER,
    @token  VARCHAR(MAX),        -- MAX, so a longer one is refused here and not cut off
    @result INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF ISNULL(DATALENGTH(@token), 0) NOT BETWEEN 32 AND 4096
    BEGIN
        SET @result = -2;
        RETURN;
    END;
    DECLARE @hash BINARY(32) = HASHBYTES('SHA2_256', @token), @now DATETIME2 = SYSUTCDATETIME(), @live UNIQUEIDENTIFIER, @lock INT;
    BEGIN TRANSACTION;
    -- one registration at a time (they are rare and short): two accounts swapping phones would deadlock, and two phones
    -- of one account could pass the limit of 10
    EXEC @lock = sp_getapplock @Resource = N'sp_push_device_set', @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 3000;
    IF @lock < 0
        THROW 50000, N'sp_push_device_set: another registration is still running', 1;
    -- this lock makes sp_account_deletion_request wait, or this call wait for it: no row appears after its clean-up
    SELECT @live = id FROM dbo.Users WITH (UPDLOCK, ROWLOCK) WHERE id = @userid AND deleted = 0;
    IF @live IS NULL
    BEGIN
        COMMIT TRANSACTION;
        SET @result = -3;
        RETURN;
    END;
    UPDATE dbo.push_device
       SET push_device_created = CASE WHEN push_device_userid = @userid THEN push_device_created ELSE @now END,
           push_device_userid = @userid, push_device_seen = @now
     WHERE push_device_hash = @hash;
    IF @@ROWCOUNT = 0
        INSERT INTO dbo.push_device (push_device_hash, push_device_userid, push_device_token, push_device_created, push_device_seen)
        VALUES (@hash, @userid, @token, @now, @now);
    DELETE d FROM (SELECT ROW_NUMBER() OVER (ORDER BY CASE WHEN push_device_hash = @hash THEN 0 ELSE 1 END,
                                                      push_device_seen DESC, push_device_hash) AS n
                     FROM dbo.push_device WHERE push_device_userid = @userid) d
     WHERE d.n > 10;
    COMMIT TRANSACTION;
    SET @result = 1;
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_push_device_remove' AND type = 'P')
    DROP PROCEDURE dbo.sp_push_device_remove
GO
-- sp_push_device_remove : no more push alerts for account @userid on the phone that holds FCM token @token (sign-out, or
-- the News alerts switch goes off). Only the account's own row: a token that moved to another account stays there.
--   @result  1 removed, 0 the account has no such device (repeating is harmless)
-- Called by: docapi PushDeviceController POST /api/v1/push/device/remove (envfish-droid).
CREATE OR ALTER PROCEDURE dbo.sp_push_device_remove
    @userid UNIQUEIDENTIFIER,
    @token  VARCHAR(MAX),
    @result INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DELETE FROM dbo.push_device
     WHERE push_device_hash = CONVERT(BINARY(32), HASHBYTES('SHA2_256', @token)) AND push_device_userid = @userid;
    SET @result = @@ROWCOUNT;
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_push_delivery_claim' AND type = 'P')
    DROP PROCEDURE dbo.sp_push_delivery_claim
GO
-- sp_push_delivery_claim : whom to tell about the recent stories in @stories, at most @max accounts x stories a call. What
-- it returns is claimed: no other call gets it, so the caller sends it and then reports it to sp_push_delivery_result.
-- Call it again until it returns nothing.
--   @stories  JSON [{"newsId", "created" (UTC, when the story was created), "lakeId" (or null), "fishIds": []}]
--   Told: a live account that follows the water body or a fish of the story, on each phone registered to it. Only a story
--   created in the last 3 days, after the follow began and after the phone was registered, so a new follower or phone gets
--   nothing old. At most 5 stories per account and UTC day, the newest first; the rest wait for the next day.
--   Tried again: a claim with no result, or a failed one, after 10 minutes and then after 60, at most 3 times in all.
--   Returns   newsId, userId, about (name of the followed water body, else fish), token: one row per phone, the oldest
--             story first. No rows while another call is running.
-- The token must not be logged. Each step reads one index only: an index seek with a lookup can deadlock with a phone
-- being registered or a follow being removed.
-- Called by: docapi PushDeliveryRepository (PushNotifier).
CREATE OR ALTER PROCEDURE dbo.sp_push_delivery_claim
    @stories NVARCHAR(MAX),
    @max     INT = 50
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @now DATETIME2 = SYSUTCDATETIME(), @lock INT;
    DECLARE @today DATETIME2 = CONVERT(DATE, @now);
    DECLARE @story TABLE (news UNIQUEIDENTIFIER NOT NULL PRIMARY KEY, created DATETIME2 NOT NULL, lake UNIQUEIDENTIFIER NULL, fish NVARCHAR(MAX) NULL);
    DECLARE @tag   TABLE (news UNIQUEIDENTIFIER NOT NULL, kind TINYINT NOT NULL, target UNIQUEIDENTIFIER NOT NULL, PRIMARY KEY (kind, target, news));
    DECLARE @match TABLE (news UNIQUEIDENTIFIER NOT NULL, userid UNIQUEIDENTIFIER NOT NULL, kind TINYINT NOT NULL, target UNIQUEIDENTIFIER NOT NULL,
                          PRIMARY KEY (userid, kind, target, news));
    DECLARE @who   TABLE (news UNIQUEIDENTIFIER NOT NULL, userid UNIQUEIDENTIFIER NOT NULL, created DATETIME2 NOT NULL, kind TINYINT NOT NULL,
                          target UNIQUEIDENTIFIER NOT NULL, PRIMARY KEY (userid, news));
    DECLARE @phone TABLE (hash BINARY(32) NOT NULL, userid UNIQUEIDENTIFIER NOT NULL, token VARCHAR(4096) NOT NULL, created DATETIME2 NOT NULL,
                          PRIMARY KEY (userid, created, hash));
    DECLARE @pick  TABLE (news UNIQUEIDENTIFIER NOT NULL, userid UNIQUEIDENTIFIER NOT NULL, again BIT NOT NULL, PRIMARY KEY (userid, news));

    INSERT INTO @story (news, created, lake, fish)
    SELECT news, created, lake, fish
      FROM (SELECT TRY_CONVERT(UNIQUEIDENTIFIER, j.newsId) AS news, TRY_CONVERT(DATETIME2, j.created, 127) AS created,
                   TRY_CONVERT(UNIQUEIDENTIFIER, j.lakeId) AS lake, j.fishIds AS fish,
                   ROW_NUMBER() OVER (PARTITION BY TRY_CONVERT(UNIQUEIDENTIFIER, j.newsId) ORDER BY j.created DESC) AS n
              FROM OPENJSON(@stories) WITH (newsId NVARCHAR(64), created NVARCHAR(40), lakeId NVARCHAR(64), fishIds NVARCHAR(MAX) AS JSON) j) x
     WHERE news IS NOT NULL AND n = 1 AND created > DATEADD(DAY, -3, @now);

    INSERT INTO @tag (news, kind, target)
    SELECT news, 1, lake FROM @story WHERE lake IS NOT NULL
     UNION
    SELECT s.news, 2, TRY_CONVERT(UNIQUEIDENTIFIER, f.value)
      FROM @story s CROSS APPLY OPENJSON(s.fish) f
     WHERE TRY_CONVERT(UNIQUEIDENTIFIER, f.value) IS NOT NULL;

    BEGIN TRANSACTION;
    EXEC @lock = sp_getapplock @Resource = N'sp_push_delivery_claim', @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 0;
    IF @lock < 0
        DELETE FROM @tag;   -- another call is claiming; this one returns no rows

    INSERT INTO @match (news, userid, kind, target)
    SELECT t.news, f.user_follow_userid, t.kind, t.target
      FROM @tag t
      JOIN dbo.user_follow f WITH (INDEX(IX_user_follow_target)) ON f.user_follow_kind = t.kind AND f.user_follow_target = t.target
    OPTION (RECOMPILE);

    INSERT INTO @who (news, userid, created, kind, target)
    SELECT news, userid, created, kind, target
      FROM (SELECT m.news, m.userid, s.created, m.kind, m.target,
                   ROW_NUMBER() OVER (PARTITION BY m.userid, m.news ORDER BY m.kind, m.target) AS n
              FROM @match m
              JOIN @story s ON s.news = m.news
              JOIN dbo.user_follow f WITH (INDEX(PK_user_follow)) ON f.user_follow_userid = m.userid AND f.user_follow_kind = m.kind AND f.user_follow_target = m.target
             WHERE f.user_follow_created <= s.created) x
     WHERE n = 1
    OPTION (RECOMPILE);

    INSERT INTO @phone (hash, userid, token, created)
    SELECT push_device_hash, push_device_userid, push_device_token, push_device_created
      FROM dbo.push_device WITH (INDEX(PK_push_device))
     WHERE push_device_userid IN (SELECT userid FROM @who)
    OPTION (RECOMPILE);

    DELETE w FROM @who w
     WHERE NOT EXISTS (SELECT 1 FROM @phone p WHERE p.userid = w.userid AND p.created <= w.created)
        OR NOT EXISTS (SELECT 1 FROM dbo.Users u WITH (INDEX(PK_Users)) WHERE u.id = w.userid AND u.deleted = 0)
    OPTION (RECOMPILE);

    INSERT INTO @pick (news, userid, again)
    SELECT TOP (@max) news, userid, again
      FROM (SELECT w.news, w.userid, w.created, 1 AS again
              FROM @who w
              JOIN dbo.push_delivery d ON d.push_delivery_userid = w.userid AND d.push_delivery_news = w.news
             WHERE d.push_delivery_state = 0 AND d.push_delivery_tries < 3
               AND d.push_delivery_claimed <= DATEADD(MINUTE, CASE d.push_delivery_tries WHEN 1 THEN -10 ELSE -60 END, @now)
             UNION ALL
            SELECT x.news, x.userid, x.created, 0
              FROM (SELECT w.news, w.userid, w.created, ROW_NUMBER() OVER (PARTITION BY w.userid ORDER BY w.created DESC, w.news) AS n
                      FROM @who w
                     WHERE NOT EXISTS (SELECT 1 FROM dbo.push_delivery d WHERE d.push_delivery_userid = w.userid AND d.push_delivery_news = w.news)) x
             WHERE x.n <= 5 - (SELECT COUNT(*) FROM dbo.push_delivery d WHERE d.push_delivery_userid = x.userid AND d.push_delivery_created >= @today)) c
     ORDER BY created, news, userid
    OPTION (RECOMPILE);

    UPDATE d SET push_delivery_claimed = @now, push_delivery_tries += 1
      FROM dbo.push_delivery d
      JOIN @pick k ON k.userid = d.push_delivery_userid AND k.news = d.push_delivery_news
     WHERE k.again = 1;
    INSERT INTO dbo.push_delivery (push_delivery_news, push_delivery_userid, push_delivery_created, push_delivery_claimed)
    SELECT news, userid, @now, @now FROM @pick WHERE again = 0;
    IF @lock >= 0
        DELETE TOP (1000) FROM dbo.push_delivery WHERE push_delivery_created < DATEADD(DAY, -30, @now);
    COMMIT TRANSACTION;

    SELECT LOWER(CONVERT(CHAR(36), w.news)) AS newsId, LOWER(CONVERT(CHAR(36), w.userid)) AS userId,
           CASE w.kind WHEN 1 THEN (SELECT l.lake_name FROM dbo.lake l WHERE l.lake_id = w.target)
                       ELSE (SELECT f.fish_name FROM dbo.fish f WHERE f.fish_id = w.target) END AS about,
           p.token
      FROM @pick k
      JOIN @who w ON w.userid = k.userid AND w.news = k.news
      JOIN @phone p ON p.userid = w.userid AND p.created <= w.created
     ORDER BY w.created, w.news, w.userid, p.hash;
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_push_delivery_result' AND type = 'P')
    DROP PROCEDURE dbo.sp_push_delivery_result
GO
-- sp_push_delivery_result : what became of story @news for account @userid, which sp_push_delivery_claim handed out.
--   @outcome  1 a phone got it: never sent again
--             2 no phone can get it (every token is dead or refused): never tried again
--             0 failed: tried again after a while, at most 3 times in all
--            -1 not tried (the push service is down, or docapi is stopping): the claim is undone and does not count
--   @result   1 recorded, 0 there is no open claim (repeating is harmless)
-- A dead token is removed with sp_push_device_remove.
-- Called by: docapi PushDeliveryRepository (PushNotifier).
CREATE OR ALTER PROCEDURE dbo.sp_push_delivery_result
    @news    UNIQUEIDENTIFIER,
    @userid  UNIQUEIDENTIFIER,
    @outcome INT,
    @result  INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @result = 0;
    IF @outcome IN (1, 2)
    BEGIN
        UPDATE dbo.push_delivery SET push_delivery_state = @outcome
         WHERE push_delivery_userid = @userid AND push_delivery_news = @news AND push_delivery_state = 0;
        SET @result = @@ROWCOUNT;
    END
    ELSE IF @outcome = 0
        SELECT @result = COUNT(*) FROM dbo.push_delivery
         WHERE push_delivery_userid = @userid AND push_delivery_news = @news AND push_delivery_state = 0;
    ELSE IF @outcome = -1
    BEGIN
        -- the first claim goes away; a later one goes back to the try before it and is due at once
        DELETE FROM dbo.push_delivery
         WHERE push_delivery_userid = @userid AND push_delivery_news = @news AND push_delivery_state = 0 AND push_delivery_tries = 1;
        SET @result = @@ROWCOUNT;
        IF @result = 0
        BEGIN
            UPDATE dbo.push_delivery SET push_delivery_tries -= 1, push_delivery_claimed = DATEADD(MINUTE, -60, push_delivery_claimed)
             WHERE push_delivery_userid = @userid AND push_delivery_news = @news AND push_delivery_state = 0 AND push_delivery_tries > 1;
            SET @result = @@ROWCOUNT;
        END;
    END;
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_add_catch_memo_photo' AND type = 'P')
    DROP PROCEDURE dbo.sp_add_catch_memo_photo
GO
-- 8. sp_add_catch_memo_photo : attach one photo (author + lock enforced, max 3
--    non-hidden photos per memo -- covers both the web form and the mobile
--    endpoint, which both call this proc) -------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_add_catch_memo_photo
    @memo_id     UNIQUEIDENTIFIER,
    @userid      UNIQUEIDENTIFIER,
    @pic         VARBINARY(MAX),
    @label       NVARCHAR(260) = NULL,
    @ord         INT           = 0,
    @description NVARCHAR(500) = NULL,
    @author      NVARCHAR(200) = NULL,
    @is_admin    BIT           = 0
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @photo_count INT;
    SELECT @photo_count = COUNT(*) FROM dbo.catch_memo_photo
    WHERE catch_memo_photo_memoid = @memo_id AND catch_memo_photo_hidden = 0;

    IF @photo_count < 3
       AND EXISTS (
        SELECT 1 FROM dbo.catch_memo
        WHERE catch_memo_id = @memo_id
          AND ( @is_admin = 1
                OR ( catch_memo_userid = @userid
                     AND DATEDIFF(DAY, catch_memo_created, SYSUTCDATETIME()) <= 60
                     AND dbo.fn_user_is_deleted(@userid) = 0 ) ) )
    BEGIN
        -- id generated here (not a table DEFAULT): catch_memo_photo_id is a UNIQUEIDENTIFIER, safe
        -- to generate independently on any peer-to-peer replication node, unlike the INT IDENTITY
        -- this column used to be.
        DECLARE @new_id UNIQUEIDENTIFIER;
        EXEC dbo.sp_NewGuidV7 @new_id OUTPUT;
        INSERT INTO dbo.catch_memo_photo
            (catch_memo_photo_id, catch_memo_photo_memoid, catch_memo_photo_pic, catch_memo_photo_label, catch_memo_photo_ord,
             catch_memo_photo_description, catch_memo_photo_author)
        VALUES (@new_id, @memo_id, @pic, @label, @ord, @description, @author);
    END
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_del_catch_memo' AND type = 'P')
    DROP PROCEDURE dbo.sp_del_catch_memo
GO

-- 9. sp_del_catch_memo : delete a memo (photos cascade) ----------------------
CREATE OR ALTER PROCEDURE dbo.sp_del_catch_memo
    @id       UNIQUEIDENTIFIER,
    @userid   UNIQUEIDENTIFIER,
    @is_admin BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    DELETE FROM dbo.catch_memo
    WHERE catch_memo_id = @id
      AND ( @is_admin = 1
            OR ( catch_memo_userid = @userid
                 AND DATEDIFF(DAY, catch_memo_created, SYSUTCDATETIME()) <= 60 ) );
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_clone_catch_memo' AND type = 'P')
    DROP PROCEDURE dbo.sp_clone_catch_memo
GO
-- sp_clone_catch_memo : copy an existing memo for @userid as a starting point for a new catch --
-- everything EXCEPT species/weight/length/photos (the angler fills those in for the new catch).
-- @new_id is generated by the caller (wfCatchMemoEdit.aspx.cs, via Models/GuidV7.cs), matching how
-- sp_add_catch_memo already works. No-ops (0 rows inserted) when:
--   * @userid already has an unfinished clone (fn_catch_memo_pending_clone_id) -- one at a time,
--     enforced here too even though the C# page already checks this before calling in.
--   * @source_id doesn't exist, or is a private memo not owned by @userid/an admin -- a private
--     memo's other fields are only ever visible to its author/admins, so cloning must respect that
--     even though a non-owner would never be offered the "Clone" link for it in the first place.
CREATE OR ALTER PROCEDURE dbo.sp_clone_catch_memo
    @source_id UNIQUEIDENTIFIER,
    @new_id    UNIQUEIDENTIFIER,
    @userid    UNIQUEIDENTIFIER,
    @is_admin  BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_user_is_deleted(@userid) = 1 RETURN;   -- a deleted account saves nothing new

    IF dbo.fn_catch_memo_pending_clone_id(@userid) IS NOT NULL
        RETURN;

    INSERT INTO dbo.catch_memo
        (catch_memo_id, catch_memo_lake_id, catch_memo_userid, catch_memo_title, catch_memo_text,
         catch_memo_lat, catch_memo_lon, catch_memo_method, catch_memo_tackle, catch_memo_lure,
         catch_memo_catch_date, catch_memo_released, catch_memo_private,
         catch_memo_weather_temp, catch_memo_weather_pressure, catch_memo_weather_text, catch_memo_weather_icon,
         catch_memo_water_temp, catch_memo_cloned_from)
    SELECT
        @new_id, catch_memo_lake_id, @userid, catch_memo_title, catch_memo_text,
        catch_memo_lat, catch_memo_lon, catch_memo_method, catch_memo_tackle, catch_memo_lure,
        catch_memo_catch_date, catch_memo_released, catch_memo_private,
        catch_memo_weather_temp, catch_memo_weather_pressure, catch_memo_weather_text, catch_memo_weather_icon,
        catch_memo_water_temp, catch_memo_id
    FROM dbo.catch_memo
    WHERE catch_memo_id = @source_id
      AND ( catch_memo_private = 0 OR @is_admin = 1 OR catch_memo_userid = @userid );
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_del_catch_memo_photo' AND type = 'P')
    DROP PROCEDURE dbo.sp_del_catch_memo_photo
GO

 

-- 10. sp_del_catch_memo_photo : remove a single photo (author + lock enforced) -
--     Admins physically delete the row. Everyone else only "hides" it (sets
--     catch_memo_photo_hidden = 1) -- the row/bytes stay for admin review;
--     fn_catch_memo_photo_list / fn_catch_memo_photo_handler both exclude
--     hidden photos, so it disappears from every view either way.
CREATE OR ALTER PROCEDURE dbo.sp_del_catch_memo_photo
    @photo_id UNIQUEIDENTIFIER,
    @userid   UNIQUEIDENTIFIER,
    @is_admin BIT = 0
AS
BEGIN
    SET NOCOUNT ON;

    IF @is_admin = 1
    BEGIN
        DELETE FROM dbo.catch_memo_photo WHERE catch_memo_photo_id = @photo_id;
    END
    ELSE
    BEGIN
        UPDATE p
        SET catch_memo_photo_hidden = 1
        FROM dbo.catch_memo_photo p
        JOIN dbo.catch_memo m ON m.catch_memo_id = p.catch_memo_photo_memoid
        WHERE p.catch_memo_photo_id = @photo_id
          AND m.catch_memo_userid = @userid
          AND DATEDIFF(DAY, m.catch_memo_created, SYSUTCDATETIME()) <= 60;
    END
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_toggle_catch_memo_photo_like' AND type = 'P')
    DROP PROCEDURE dbo.sp_toggle_catch_memo_photo_like
GO
-- sp_toggle_catch_memo_photo_like : a logged-in user likes / unlikes a Catch Log photo (binary
-- toggle). Any authenticated user may like any visible photo (no author/lock check -- likes are
-- public appreciation, not editing). A like on a hidden or non-existent photo is ignored. Returns a
-- single row (liked, like_count) reflecting the NEW state, which the HandlerLike.ashx endpoint
-- echoes back to the page as JSON.
CREATE OR ALTER PROCEDURE dbo.sp_toggle_catch_memo_photo_like
    @photo_id UNIQUEIDENTIFIER,
    @userid   UNIQUEIDENTIFIER
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @liked BIT = 0;

    IF EXISTS (SELECT 1 FROM dbo.catch_memo_photo
               WHERE catch_memo_photo_id = @photo_id AND catch_memo_photo_hidden = 0)
    BEGIN
        IF EXISTS (SELECT 1 FROM dbo.catch_memo_photo_like
                   WHERE catch_memo_photo_like_photoid = @photo_id
                     AND catch_memo_photo_like_userid  = @userid)
        BEGIN
            DELETE FROM dbo.catch_memo_photo_like
            WHERE catch_memo_photo_like_photoid = @photo_id
              AND catch_memo_photo_like_userid  = @userid;
            SET @liked = 0;
        END
        ELSE IF dbo.fn_user_is_deleted(@userid) = 0   -- a deleted account likes nothing new
        BEGIN
            INSERT INTO dbo.catch_memo_photo_like (catch_memo_photo_like_photoid, catch_memo_photo_like_userid)
            VALUES (@photo_id, @userid);
            SET @liked = 1;
        END
    END

    SELECT
        @liked AS liked,
        ( SELECT COUNT(*) FROM dbo.catch_memo_photo_like
          WHERE catch_memo_photo_like_photoid = @photo_id ) AS like_count;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_add_catch_memo_comment' AND type = 'P')
    DROP PROCEDURE dbo.sp_add_catch_memo_comment
GO
-- sp_add_catch_memo_comment : any logged-in user posts a comment to a memo's discussion. No
-- author/lock check (discussion is open to all registered users); empty text and non-existent memos
-- are ignored. Returns the created row (id, text, created, author name) so HandlerComment.ashx can
-- echo it straight back to the page without a re-query.
CREATE OR ALTER PROCEDURE dbo.sp_add_catch_memo_comment
    @memo_id UNIQUEIDENTIFIER,
    @userid  UNIQUEIDENTIFIER,
    @text    NVARCHAR(2000)
AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_user_is_deleted(@userid) = 1 RETURN;   -- a deleted account saves nothing new

    IF @text IS NULL OR LEN(LTRIM(RTRIM(@text))) = 0 RETURN;
    IF NOT EXISTS (SELECT 1 FROM dbo.catch_memo WHERE catch_memo_id = @memo_id) RETURN;

    DECLARE @new_id UNIQUEIDENTIFIER;
    EXEC dbo.sp_NewGuidV7 @new_id OUTPUT;

    INSERT INTO dbo.catch_memo_comment
        (catch_memo_comment_id, catch_memo_comment_memoid, catch_memo_comment_userid, catch_memo_comment_text)
    VALUES (@new_id, @memo_id, @userid, LTRIM(RTRIM(@text)));

    SELECT
        c.catch_memo_comment_id,
        c.catch_memo_comment_text,
        c.catch_memo_comment_created,
        u.userName AS catch_memo_comment_user_name
    FROM dbo.catch_memo_comment c
    LEFT JOIN dbo.Users u ON u.id = c.catch_memo_comment_userid
    WHERE c.catch_memo_comment_id = @new_id;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_del_catch_memo_comment' AND type = 'P')
    DROP PROCEDURE dbo.sp_del_catch_memo_comment
GO
-- sp_del_catch_memo_comment : SOFT-delete a single comment (the row and its text are kept). The
-- comment's own author may delete it; admins may delete any (moderation). Everyone else is a no-op.
-- The kept text lets an admin still see what was said (rendered struck-through); non-admins just
-- see the word "deleted". Already-deleted comments are a clean no-op.
CREATE OR ALTER PROCEDURE dbo.sp_del_catch_memo_comment
    @comment_id UNIQUEIDENTIFIER,
    @userid     UNIQUEIDENTIFIER,
    @is_admin   BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.catch_memo_comment
    SET catch_memo_comment_deleted = 1
    WHERE catch_memo_comment_id = @comment_id
      AND catch_memo_comment_deleted = 0
      AND ( @is_admin = 1 OR catch_memo_comment_userid = @userid );
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
--  Account deletion and content reports (envfish-droid P4-04)
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_account_deletion_request' AND type = 'P')
    DROP PROCEDURE dbo.sp_account_deletion_request
GO
-- sp_account_deletion_request : the owner of account @userid asks for it to be deleted. The account is disabled at once
-- (soft-deleted, its external sign-ins, e-mail change links, API / MCP keys and push devices removed) and queued in
-- dbo.account_deletion for an admin. No content is erased here. Asking again is harmless, also at the same instant.
--   @result  1 queued (now or before), -2 an admin account (it must drop its admin rights first),
--            -3 no such live account and no request waiting
-- Called by: docapi AccountDeletionController POST /api/v1/account/deletion (envfish-droid Me > Settings > Account),
--            FishTracker Account/Profile.aspx (Delete account).
CREATE OR ALTER PROCEDURE dbo.sp_account_deletion_request
    @userid UNIQUEIDENTIFIER,
    @source VARCHAR(8),
    @result INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRANSACTION;
    -- the same request running in parallel waits here, and then finds this one queued. account_deletion is locked before
    -- Users, as in sp_account_deletion_complete: the other order deadlocks with it
    IF EXISTS (SELECT 1 FROM dbo.account_deletion WITH (UPDLOCK, HOLDLOCK)
                WHERE account_deletion_userid = @userid AND account_deletion_completed IS NULL)
    BEGIN
        COMMIT TRANSACTION;
        SET @result = 1;
        RETURN;
    END;
    DECLARE @access INT = (SELECT access FROM dbo.Users WHERE id = @userid AND deleted = 0);
    IF @access IS NULL
    BEGIN
        COMMIT TRANSACTION;
        SET @result = -3;
        RETURN;
    END;
    IF @access = 255
    BEGIN
        COMMIT TRANSACTION;
        SET @result = -2;
        RETURN;
    END;
    INSERT INTO dbo.account_deletion (account_deletion_userid, account_deletion_source) VALUES (@userid, @source);
    UPDATE dbo.Users SET deleted = 1, deletedUtc = SYSUTCDATETIME() WHERE id = @userid;
    DELETE FROM dbo.UserExternalLogin WHERE userId = @userid;
    DELETE FROM dbo.EmailChangeToken WHERE userId = @userid;
    DELETE FROM dbo.user_api_key WHERE user_api_key_userid = @userid;
    DELETE FROM dbo.user_mcp_key WHERE user_mcp_key_userid = @userid;
    DELETE FROM dbo.push_device WHERE push_device_userid = @userid;
    COMMIT TRANSACTION;
    SET @result = 1;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_account_deletion_complete' AND type = 'P')
    DROP PROCEDURE dbo.sp_account_deletion_complete
GO
-- sp_account_deletion_complete : admin @actor erases the data of account @userid, which asked for it. Cannot be undone.
--   Deleted : private catch logs, catch logs that were never public (no date and no visible photo), hidden photos,
--             saved spots, follows, push devices and alerts, messages sent and received, blocks, photo likes, open species suggestions,
--             comments the author had already deleted, sign-in links and keys.
--   Kept    : shared catch logs with their visible photos, and live comments. They stay attached to the Users row,
--             which is kept as "Deleted user" with no name, e-mail, phone, postal code or address. Users_Prime and
--             BannedUser are kept.
--   @result  1 done, 0 it was already done, -1 @actor is not an admin, -2 this account never asked
-- Called by: FishTracker Editor/Moderation.aspx.
CREATE OR ALTER PROCEDURE dbo.sp_account_deletion_complete
    @actor  UNIQUEIDENTIFIER,
    @userid UNIQUEIDENTIFIER,
    @result INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE id = @actor AND access = 255 AND deleted = 0)
    BEGIN
        SET @result = -1;
        RETURN;
    END;
    BEGIN TRANSACTION;
    -- claims the request, so two admins clicking at once erase once
    UPDATE dbo.account_deletion
       SET account_deletion_completed = SYSUTCDATETIME(), account_deletion_completed_by = @actor
     WHERE account_deletion_userid = @userid AND account_deletion_completed IS NULL;
    IF @@ROWCOUNT = 0
    BEGIN
        SET @result = CASE WHEN EXISTS (SELECT 1 FROM dbo.account_deletion WHERE account_deletion_userid = @userid) THEN 0 ELSE -2 END;
        COMMIT TRANSACTION;
        RETURN;
    END;
    DECLARE @UsersId BIGINT, @email VARCHAR(128);
    SELECT @UsersId = UsersId, @email = email FROM dbo.Users WHERE id = @userid;

    -- catch logs; their photos, photo likes and comments follow by cascade
    DELETE m FROM dbo.catch_memo m
     WHERE m.catch_memo_userid = @userid
       AND (m.catch_memo_private = 1
            OR (m.catch_memo_catch_date IS NULL
                AND NOT EXISTS (SELECT 1 FROM dbo.catch_memo_photo p
                                 WHERE p.catch_memo_photo_memoid = m.catch_memo_id AND p.catch_memo_photo_hidden = 0)));
    DELETE p FROM dbo.catch_memo_photo p
      JOIN dbo.catch_memo m ON m.catch_memo_id = p.catch_memo_photo_memoid
     WHERE m.catch_memo_userid = @userid AND p.catch_memo_photo_hidden = 1;
    DELETE FROM dbo.catch_memo_photo_like WHERE catch_memo_photo_like_userid = @userid;
    DELETE FROM dbo.catch_memo_comment WHERE catch_memo_comment_userid = @userid AND catch_memo_comment_deleted = 1;
    DELETE FROM dbo.lake_comment WHERE lake_comment_userid = @userid AND lake_comment_deleted = 1;

    DELETE FROM dbo.user_message WHERE user_message_from = @userid OR user_message_to = @userid;
    DELETE FROM dbo.user_message_block WHERE user_message_block_userid = @userid OR user_message_block_blockedid = @userid;
    DELETE FROM dbo.user_send_ban WHERE user_send_ban_userid = @userid;
    DELETE FROM dbo.catch_pending_fish WHERE catch_pending_fish_userid = @userid AND catch_pending_fish_status = 0;
    DELETE FROM dbo.user_spot WHERE user_spot_userid = @userid;
    DELETE FROM dbo.user_follow WHERE user_follow_userid = @userid;
    DELETE FROM dbo.push_device WHERE push_device_userid = @userid;
    DELETE FROM dbo.push_delivery WHERE push_delivery_userid = @userid;
    DELETE FROM dbo.user_api_key WHERE user_api_key_userid = @userid;
    DELETE FROM dbo.user_mcp_key WHERE user_mcp_key_userid = @userid;
    DELETE FROM dbo.EmailChangeToken WHERE userId = @userid;
    DELETE FROM dbo.UserExternalLogin WHERE userId = @userid;
    -- the address may belong to a new account by now; its sign-in links are not ours to delete
    DELETE FROM dbo.EmailLoginToken
     WHERE email = LOWER(@email)
       AND NOT EXISTS (SELECT 1 FROM dbo.Users WHERE email = @email AND deleted = 0);

    UPDATE dbo.content_report SET content_report_reason = NULL WHERE content_report_userid = @userid;
    UPDATE dbo.SessionHandler SET userId = NULL, ip4 = NULL, userAgent = '', host = '' WHERE userId = @userid;
    UPDATE dbo.LogException SET email = N'', ip = NULL
     WHERE Users_Id = @UsersId
        OR (email = @email AND NOT EXISTS (SELECT 1 FROM dbo.Users WHERE email = @email AND deleted = 0));

    DECLARE @anon VARCHAR(128) = 'deleted_' + REPLACE(CONVERT(varchar(36), @userid), '-', '') + '@users.fishfind.info';
    UPDATE dbo.Users
       SET userName = 'Deleted user', email = @anon, firstName = N'', lastName = N'', titul = NULL, postal = NULL,
           cell = NULL, subs = 0, ipaddr = NULL, addr = NULL, agent = NULL, host = NULL, country = NULL,
           question = N'-', psw = CRYPT_GEN_RANDOM(16), answer = CRYPT_GEN_RANDOM(16),
           deleted = 1, deletedUtc = ISNULL(deletedUtc, SYSUTCDATETIME())
     WHERE id = @userid;
    UPDATE dbo.UsersSyncOutbox SET userName = 'Deleted user', email = @anon WHERE id = @userid;
    COMMIT TRANSACTION;
    SET @result = 1;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_content_report_add' AND type = 'P')
    DROP PROCEDURE dbo.sp_content_report_add
GO
-- sp_content_report_add : @userid reports a water-body comment (@kind 1) or a shared catch log (@kind 2) for an admin
-- to look at. The item stays visible. A second report of the same item by the same account changes nothing.
-- @author = 1 reports the angler who wrote that item instead of the item (stored as kind 3, target = the author's
-- Users.id, the item in content_report_item), so the caller never handles an account id.
--   @result  1 queued (now or before), -1 the account already sent 20 reports this UTC day, -2 bad kind or no (live) account,
--            -3 no such item that others can see, or (@author = 1) its author's account is deleted, -4 it is the account's own
-- Called by: docapi ContentReportController POST /api/v1/report (envfish-droid Report action).
CREATE OR ALTER PROCEDURE dbo.sp_content_report_add
    @kind   TINYINT,
    @target UNIQUEIDENTIFIER,
    @userid UNIQUEIDENTIFIER,
    @reason NVARCHAR(MAX),
    @result INT = NULL OUTPUT,
    @author BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    IF @userid IS NULL OR @kind IS NULL OR @kind NOT IN (1, 2) OR dbo.fn_user_is_deleted(@userid) = 1
    BEGIN
        SET @result = -2;
        RETURN;
    END;
    DECLARE @author_id UNIQUEIDENTIFIER = CASE @kind
        WHEN 1 THEN (SELECT lake_comment_userid FROM dbo.lake_comment
                      WHERE lake_comment_id = @target AND lake_comment_deleted = 0)
        ELSE (SELECT m.catch_memo_userid FROM dbo.catch_memo m
               WHERE m.catch_memo_id = @target AND m.catch_memo_private = 0
                 AND (m.catch_memo_catch_date IS NOT NULL
                      OR EXISTS (SELECT 1 FROM dbo.catch_memo_photo p
                                  WHERE p.catch_memo_photo_memoid = m.catch_memo_id AND p.catch_memo_photo_hidden = 0)))
        END;
    IF @author_id IS NULL OR (@author = 1 AND dbo.fn_user_is_deleted(@author_id) = 1)
    BEGIN
        SET @result = -3;
        RETURN;
    END;
    IF @author_id = @userid
    BEGIN
        SET @result = -4;
        RETURN;
    END;
    DECLARE @item UNIQUEIDENTIFIER;
    IF @author = 1
        SELECT @item = @target, @kind = 3, @target = @author_id;
    IF EXISTS (SELECT 1 FROM dbo.content_report
                WHERE content_report_kind = @kind AND content_report_target = @target
                  AND content_report_status = 0 AND content_report_userid = @userid)
    BEGIN
        SET @result = 1;
        RETURN;
    END;
    DECLARE @dayStart DATETIME2 = CAST(CAST(SYSUTCDATETIME() AS date) AS datetime2);
    IF (SELECT COUNT(*) FROM dbo.content_report
         WHERE content_report_userid = @userid AND content_report_created >= @dayStart) >= 20
    BEGIN
        SET @result = -1;
        RETURN;
    END;
    DECLARE @new_id UNIQUEIDENTIFIER;
    EXEC dbo.sp_NewGuidV7 @new_id OUTPUT;
    INSERT INTO dbo.content_report (content_report_id, content_report_kind, content_report_target, content_report_userid, content_report_reason,
                                    content_report_item)
    VALUES (@new_id, @kind, @target, @userid, LEFT(NULLIF(LTRIM(RTRIM(@reason)), N''), 500), @item);
    SET @result = 1;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_content_report_decide' AND type = 'P')
    DROP PROCEDURE dbo.sp_content_report_decide
GO
-- sp_content_report_decide : admin @actor answers every waiting report of one item. @remove = 1 takes the item down
-- (a comment is soft-deleted, a catch log is made private; sp_add_catch_memo then keeps it private), @remove = 0 keeps it.
-- A reported angler (kind 3): both only close the reports, 1 = the admin acted on the account, 0 = nothing to do. The
-- account itself is banned on Account/Profile.aspx?userId=.
--   @result  1 done, 0 no report of that item is waiting, -1 @actor is not an admin
-- Called by: FishTracker Editor/Moderation.aspx.
CREATE OR ALTER PROCEDURE dbo.sp_content_report_decide
    @actor  UNIQUEIDENTIFIER,
    @kind   TINYINT,
    @target UNIQUEIDENTIFIER,
    @remove BIT,
    @result INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @remove IS NULL OR NOT EXISTS (SELECT 1 FROM dbo.Users WHERE id = @actor AND access = 255 AND deleted = 0)
    BEGIN
        SET @result = -1;
        RETURN;
    END;
    BEGIN TRANSACTION;
    UPDATE dbo.content_report
       SET content_report_status = CASE WHEN @remove = 1 THEN 1 ELSE 2 END,
           content_report_decided = SYSUTCDATETIME(), content_report_decided_by = @actor
     WHERE content_report_kind = @kind AND content_report_target = @target AND content_report_status = 0;
    SET @result = CASE WHEN @@ROWCOUNT > 0 THEN 1 ELSE 0 END;
    IF @result = 1 AND @remove = 1
    BEGIN
        IF @kind = 1
            -- a comment its author already deleted keeps that time
            UPDATE dbo.lake_comment
               SET lake_comment_deleted = 1, lake_comment_deleted_utc = COALESCE(lake_comment_deleted_utc, SYSUTCDATETIME())
             WHERE lake_comment_id = @target;
        ELSE IF @kind = 2
            UPDATE dbo.catch_memo SET catch_memo_private = 1, catch_memo_updated = SYSUTCDATETIME() WHERE catch_memo_id = @target;
    END;
    COMMIT TRANSACTION;
END
GO

IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_lake_comment_add' AND type = 'P')
    DROP PROCEDURE dbo.sp_lake_comment_add
GO
-- sp_lake_comment_add : @userid posts @text (trimmed, 1-2000 characters) on water body @lake. @result: 1 added
-- (@comment_id = the new v7 id), -1 the account already posted 50 comments this UTC day, -2 empty or too long text
-- or no (live) account, -3 @lake is not a water body. Nothing is stored unless 1.
-- Called by: docapi RiverCommentController POST /api/v1/river/comments/{guid} (envfish-droid water-body "Comments").
CREATE OR ALTER PROCEDURE dbo.sp_lake_comment_add
    @lake       UNIQUEIDENTIFIER,
    @userid     UNIQUEIDENTIFIER,
    @text       NVARCHAR(MAX),
    @comment_id UNIQUEIDENTIFIER OUTPUT,
    @result     INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @comment_id = NULL;
    DECLARE @t NVARCHAR(MAX) = LTRIM(RTRIM(@text));
    IF @userid IS NULL OR @t IS NULL OR LEN(@t) = 0 OR LEN(@t) > 2000 OR dbo.fn_user_is_deleted(@userid) = 1
    BEGIN
        SET @result = -2;
        RETURN;
    END
    IF NOT EXISTS (SELECT 1 FROM dbo.lake WHERE lake_id = @lake)
    BEGIN
        SET @result = -3;
        RETURN;
    END
    DECLARE @dayStart DATETIME2 = CAST(CAST(SYSUTCDATETIME() AS date) AS datetime2);
    IF (SELECT COUNT(*) FROM dbo.lake_comment
         WHERE lake_comment_userid = @userid AND lake_comment_created >= @dayStart) >= 50
    BEGIN
        SET @result = -1;
        RETURN;
    END
    DECLARE @new_id UNIQUEIDENTIFIER;
    EXEC dbo.sp_NewGuidV7 @new_id OUTPUT;
    INSERT INTO dbo.lake_comment (lake_comment_id, lake_comment_lakeid, lake_comment_userid, lake_comment_text)
    VALUES (@new_id, @lake, @userid, @t);
    SET @comment_id = @new_id;
    SET @result = 1;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_lake_comment_delete' AND type = 'P')
    DROP PROCEDURE dbo.sp_lake_comment_delete
GO
-- sp_lake_comment_delete : SOFT-delete comment @comment_id on water body @lake (the list leaves it out; the row and text
-- stay 30 days, until sp_lake_comment_purge). Its author may delete it, an admin (@is_admin = 1) any. @result: 1 deleted, 0 no such comment on that water
-- body (or already deleted), -1 written by another account.
-- Called by: docapi RiverCommentController PATCH /api/v1/river/comments/{guid}/{commentId} (envfish-droid "Comments").
CREATE OR ALTER PROCEDURE dbo.sp_lake_comment_delete
    @lake       UNIQUEIDENTIFIER,
    @comment_id UNIQUEIDENTIFIER,
    @userid     UNIQUEIDENTIFIER,
    @is_admin   BIT,
    @result     INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @author UNIQUEIDENTIFIER = (SELECT lake_comment_userid FROM dbo.lake_comment
                                          WHERE lake_comment_id = @comment_id AND lake_comment_lakeid = @lake
                                            AND lake_comment_deleted = 0);
    IF @author IS NULL
    BEGIN
        SET @result = 0;
        RETURN;
    END
    IF ISNULL(@is_admin, 0) = 0 AND (@userid IS NULL OR @author <> @userid)
    BEGIN
        SET @result = -1;
        RETURN;
    END
    UPDATE dbo.lake_comment SET lake_comment_deleted = 1, lake_comment_deleted_utc = SYSUTCDATETIME()
     WHERE lake_comment_id = @comment_id AND lake_comment_deleted = 0;
    SET @result = CASE WHEN @@ROWCOUNT = 1 THEN 1 ELSE 0 END;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_lake_comment_purge' AND type = 'P')
    DROP PROCEDURE dbo.sp_lake_comment_purge
GO
-- sp_lake_comment_purge : removes for good the water-body comments deleted more than @olderThanDays days ago (by their
-- author or by an admin). A deleted comment without a time gets the current one, so its days start now. A waiting report
-- of a comment that no longer exists is closed as removed (status 1, decided_by NULL = by the purge), or the admin
-- queue would show it empty for ever; the report row itself stays. Safe to run at any time, any number of times.
--   @deleted  the number of comments removed, -1 when @olderThanDays is NULL or below 1 (nothing is done)
-- Called by: docapi DeletedCommentPurger, every 6 hours.
CREATE OR ALTER PROCEDURE dbo.sp_lake_comment_purge
    @olderThanDays INT = 30,
    @deleted       INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @olderThanDays IS NULL OR @olderThanDays < 1
    BEGIN
        SET @deleted = -1;
        RETURN;
    END;
    BEGIN TRANSACTION;
    UPDATE dbo.lake_comment SET lake_comment_deleted_utc = SYSUTCDATETIME()
     WHERE lake_comment_deleted = 1 AND lake_comment_deleted_utc IS NULL;
    DELETE FROM dbo.lake_comment
     WHERE lake_comment_deleted = 1 AND lake_comment_deleted_utc < DATEADD(DAY, -@olderThanDays, SYSUTCDATETIME());
    SET @deleted = @@ROWCOUNT;
    UPDATE r SET content_report_status = 1, content_report_decided = SYSUTCDATETIME()
      FROM dbo.content_report r
     WHERE r.content_report_kind = 1 AND r.content_report_status = 0
       AND NOT EXISTS (SELECT 1 FROM dbo.lake_comment c WHERE c.lake_comment_id = r.content_report_target);
    COMMIT TRANSACTION;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
--  Private user-to-user messaging
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_send_user_message' AND type = 'P')
    DROP PROCEDURE dbo.sp_send_user_message
GO
-- sp_send_user_message : deliver a private message from @from to a recipient (given by @to_id, or
-- resolved from @to_name). Returns a single row (status, banned):
--   status = 'sent'         -- delivered
--          | 'banned'       -- @from holds an account send ban (the >50 anti-spam ban) or is deleted: nothing sent
--          | 'blocked'      -- the recipient has blocked @from
--          | 'no_recipient' -- @to_name/@to_id doesn't resolve to a live user
--          | 'self'         -- can't message yourself
--          | 'empty'        -- blank text
--   banned = 1 when THIS send pushed @from over 50 messages and auto-banned the account.
CREATE OR ALTER PROCEDURE dbo.sp_send_user_message
    @from    UNIQUEIDENTIFIER,
    @text    NVARCHAR(2000),
    @to_id   UNIQUEIDENTIFIER = NULL,
    @to_name NVARCHAR(64)     = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @to UNIQUEIDENTIFIER = NULL;

    IF EXISTS (SELECT 1 FROM dbo.user_send_ban WHERE user_send_ban_userid = @from)
       OR dbo.fn_user_is_deleted(@from) = 1
    BEGIN
        SELECT 'banned' AS status, CAST(1 AS BIT) AS banned; RETURN;
    END
    IF @text IS NULL OR LEN(LTRIM(RTRIM(@text))) = 0
    BEGIN
        SELECT 'empty' AS status, CAST(0 AS BIT) AS banned; RETURN;
    END

    -- resolve the recipient (id wins; otherwise by unique userName), live users only
    IF @to_id IS NOT NULL AND EXISTS (SELECT 1 FROM dbo.Users WHERE id = @to_id AND deleted = 0)
        SET @to = @to_id;
    ELSE IF @to_name IS NOT NULL
        SELECT TOP 1 @to = id FROM dbo.Users WHERE userName = @to_name AND deleted = 0;

    IF @to IS NULL
    BEGIN
        SELECT 'no_recipient' AS status, CAST(0 AS BIT) AS banned; RETURN;
    END
    IF @to = @from
    BEGIN
        SELECT 'self' AS status, CAST(0 AS BIT) AS banned; RETURN;
    END
    IF EXISTS (SELECT 1 FROM dbo.user_message_block
               WHERE user_message_block_userid = @to AND user_message_block_blockedid = @from)
    BEGIN
        SELECT 'blocked' AS status, CAST(0 AS BIT) AS banned; RETURN;
    END

    DECLARE @id UNIQUEIDENTIFIER;
    EXEC dbo.sp_NewGuidV7 @id OUTPUT;
    INSERT INTO dbo.user_message (user_message_id, user_message_from, user_message_to, user_message_text)
    VALUES (@id, @from, @to, LTRIM(RTRIM(@text)));

    -- Anti-spam: once a user has sent MORE THAN 50 messages, ban the account from sending further.
    -- (The message that tips it over 50 is still delivered; the next attempt returns 'banned'.)
    DECLARE @banned BIT = 0;
    IF (SELECT COUNT(*) FROM dbo.user_message WHERE user_message_from = @from) > 50
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM dbo.user_send_ban WHERE user_send_ban_userid = @from)
            INSERT INTO dbo.user_send_ban (user_send_ban_userid, user_send_ban_reason)
            VALUES (@from, N'auto: over 50 messages sent');
        SET @banned = 1;
    END

    SELECT 'sent' AS status, @banned AS banned;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_block_user_sender' AND type = 'P')
    DROP PROCEDURE dbo.sp_block_user_sender
GO
-- sp_block_user_sender : the recipient @userid blocks @blockedid from sending them messages
-- (idempotent; can't block yourself).
CREATE OR ALTER PROCEDURE dbo.sp_block_user_sender
    @userid    UNIQUEIDENTIFIER,
    @blockedid UNIQUEIDENTIFIER
AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_user_is_deleted(@userid) = 1 RETURN;   -- a deleted account saves nothing new
    IF @userid = @blockedid RETURN;
    IF NOT EXISTS (SELECT 1 FROM dbo.user_message_block
                   WHERE user_message_block_userid = @userid AND user_message_block_blockedid = @blockedid)
        INSERT INTO dbo.user_message_block (user_message_block_userid, user_message_block_blockedid)
        VALUES (@userid, @blockedid);
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_unblock_user_sender' AND type = 'P')
    DROP PROCEDURE dbo.sp_unblock_user_sender
GO
-- sp_unblock_user_sender : the recipient @userid lifts their block on @blockedid.
CREATE OR ALTER PROCEDURE dbo.sp_unblock_user_sender
    @userid    UNIQUEIDENTIFIER,
    @blockedid UNIQUEIDENTIFIER
AS
BEGIN
    SET NOCOUNT ON;
    DELETE FROM dbo.user_message_block
    WHERE user_message_block_userid = @userid AND user_message_block_blockedid = @blockedid;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_mark_user_messages_read' AND type = 'P')
    DROP PROCEDURE dbo.sp_mark_user_messages_read
GO
-- sp_mark_user_messages_read : mark all of @userid's received messages as read (called when they
-- open their inbox).
CREATE OR ALTER PROCEDURE dbo.sp_mark_user_messages_read
    @userid UNIQUEIDENTIFIER
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.user_message SET user_message_read = 1
    WHERE user_message_to = @userid AND user_message_read = 0;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_admin_unban_user' AND type = 'P')
    DROP PROCEDURE dbo.sp_admin_unban_user
GO
-- sp_admin_unban_user : lift an account send ban (admin-only -- HandlerMessage.ashx checks
-- DbLayer.IsAdminUser before calling). Target given by @userid or resolved from @name. Returns a
-- single row (status = 'unbanned' | 'no_user').
CREATE OR ALTER PROCEDURE dbo.sp_admin_unban_user
    @userid UNIQUEIDENTIFIER = NULL,
    @name   NVARCHAR(64)     = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @u UNIQUEIDENTIFIER = @userid;
    IF @u IS NULL AND @name IS NOT NULL
        SELECT TOP 1 @u = id FROM dbo.Users WHERE userName = @name AND deleted = 0;

    IF @u IS NULL
    BEGIN
        SELECT 'no_user' AS status; RETURN;
    END
    DELETE FROM dbo.user_send_ban WHERE user_send_ban_userid = @u;
    SELECT 'unbanned' AS status;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_users_sync_outbox_take' AND type = 'P')
    DROP PROCEDURE dbo.sp_users_sync_outbox_take
GO
-- sp_users_sync_outbox_take : called by the fishfind-frontend RabbitMQ users-sync dispatcher
-- (aspnet/tools/Run-UsersSyncDispatch.ps1) to read the oldest undispatched dbo.UsersSyncOutbox
-- rows. The caller must ack each row (sp_users_sync_outbox_ack) only after it has been durably
-- published to RabbitMQ; a row left unacked is simply re-read next run -- harmless, because the
-- cproxy consumer dedups by the outbox_id-derived eventId.
CREATE OR ALTER PROCEDURE dbo.sp_users_sync_outbox_take
    @batchSize INT = 25
AS
BEGIN
    SET NOCOUNT ON;
    SELECT TOP (@batchSize)
          outbox_id, action, id, UsersId, userName, email, lastVisit, access, suspended, authType, deleted, deletedUtc
        , prime, prime_expired, userType, created_utc
    FROM dbo.UsersSyncOutbox
    WHERE dispatched_utc IS NULL
    ORDER BY outbox_id;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_users_sync_outbox_ack' AND type = 'P')
    DROP PROCEDURE dbo.sp_users_sync_outbox_ack
GO
-- sp_users_sync_outbox_ack : marks one dbo.UsersSyncOutbox row dispatched after the fishfind-frontend
-- dispatcher confirms RabbitMQ accepted the publish ({"routed":true}). Idempotent -- acking an
-- already-dispatched or unknown outbox_id updates zero rows rather than erroring.
CREATE OR ALTER PROCEDURE dbo.sp_users_sync_outbox_ack
    @outbox_id BIGINT
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.UsersSyncOutbox SET dispatched_utc = SYSUTCDATETIME()
    WHERE outbox_id = @outbox_id AND dispatched_utc IS NULL;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_users_sync_outbox_purge' AND type = 'P')
    DROP PROCEDURE dbo.sp_users_sync_outbox_purge
GO
-- sp_users_sync_outbox_purge : deletes dispatched dbo.UsersSyncOutbox rows older than @olderThanDays
-- so the outbox stays bounded. Never deletes an undispatched row, however old.
CREATE OR ALTER PROCEDURE dbo.sp_users_sync_outbox_purge
    @olderThanDays INT = 7
AS
BEGIN
    SET NOCOUNT ON;
    DELETE FROM dbo.UsersSyncOutbox
    WHERE dispatched_utc IS NOT NULL
      AND dispatched_utc < DATEADD(DAY, -@olderThanDays, SYSUTCDATETIME());
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_user_prime_sync_outbox_take' AND type = 'P')
    DROP PROCEDURE dbo.sp_user_prime_sync_outbox_take
GO
-- sp_user_prime_sync_outbox_take : the dbo.Users_Prime counterpart of sp_users_sync_outbox_take,
-- called by the same dispatcher (aspnet/tools/Run-UsersSyncDispatch.ps1) to read the oldest
-- undispatched dbo.UserPrimeSyncOutbox rows. Same ack contract: a row must be acked
-- (sp_user_prime_sync_outbox_ack) only once durably published, and a row left unacked is simply
-- re-read next run -- harmless, because cproxy dedups on the outbox_id-derived eventId.
--
-- @batchSize defaults LOWER than the users-sync take (5 vs 25) on purpose: each row here carries a
-- ~10 KB JSON array of 365 primes rather than a single flat user snapshot, so a batch of 25 would be
-- a quarter-megabyte of payload held in the dispatcher at once for no benefit.
CREATE OR ALTER PROCEDURE dbo.sp_user_prime_sync_outbox_take
    @batchSize INT = 5
AS
BEGIN
    SET NOCOUNT ON;
    SELECT TOP (@batchSize)
          outbox_id, action, user_id, day_count, primes, created_utc
    FROM dbo.UserPrimeSyncOutbox
    WHERE dispatched_utc IS NULL
    ORDER BY outbox_id;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_user_prime_sync_outbox_ack' AND type = 'P')
    DROP PROCEDURE dbo.sp_user_prime_sync_outbox_ack
GO
-- sp_user_prime_sync_outbox_ack : marks one dbo.UserPrimeSyncOutbox row dispatched after the
-- dispatcher confirms RabbitMQ accepted the publish ({"routed":true}). Idempotent -- acking an
-- already-dispatched or unknown outbox_id updates zero rows rather than erroring.
CREATE OR ALTER PROCEDURE dbo.sp_user_prime_sync_outbox_ack
    @outbox_id BIGINT
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.UserPrimeSyncOutbox SET dispatched_utc = SYSUTCDATETIME()
    WHERE outbox_id = @outbox_id AND dispatched_utc IS NULL;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_user_prime_sync_outbox_purge' AND type = 'P')
    DROP PROCEDURE dbo.sp_user_prime_sync_outbox_purge
GO
-- sp_user_prime_sync_outbox_purge : deletes dispatched dbo.UserPrimeSyncOutbox rows older than
-- @olderThanDays so the outbox stays bounded. Never deletes an undispatched row, however old.
-- Worth running at least as often as the users-sync purge: these rows are ~10 KB each rather than a
-- few hundred bytes, so the same row count costs far more space.
CREATE OR ALTER PROCEDURE dbo.sp_user_prime_sync_outbox_purge
    @olderThanDays INT = 7
AS
BEGIN
    SET NOCOUNT ON;
    DELETE FROM dbo.UserPrimeSyncOutbox
    WHERE dispatched_utc IS NOT NULL
      AND dispatched_utc < DATEADD(DAY, -@olderThanDays, SYSUTCDATETIME());
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_user_prime_sync_backfill' AND type = 'P')
    DROP PROCEDURE dbo.sp_user_prime_sync_backfill
GO
-- sp_user_prime_sync_backfill : enqueues a 'created' dbo.UserPrimeSyncOutbox row for every account
-- whose dbo.Users_Prime allocation exists but was never captured by TR_Users_Prime_SyncOutbox.
--
-- WHY THIS EXISTS. The trigger was created 2026-09-08. Every account allocated before that -- which
-- on prod was all of them -- got its 365 primes without an outbox row, and a trigger does not fire
-- retroactively. The result was a fully built pipeline (trigger -> outbox -> dispatcher -> RabbitMQ
-- -> cproxy SQLite mirror) that had delivered exactly zero primes: dbo.UserPrimeSyncOutbox was
-- empty and cproxy's user_prime_sync table had 0 rows, which is why the gateway could not turn on
-- CPROXY_JWT_REQUIRE_USER (every JWT `user` claim would fail against an empty mirror).
--
-- It emits rows in EXACTLY the shape the trigger emits -- one row per account, day_count = the
-- number of pairs, primes = a [{"day":N,"prime":M},...] JSON array ordered by day_year -- so the
-- dispatcher and cproxy cannot tell a backfilled row from a triggered one, and neither needed a
-- change to consume it.
--
-- IDEMPOTENT, and that is the whole safety story. An account is skipped when it already has ANY
-- 'created' row in the outbox, dispatched or not: dispatched means the mirror already has those
-- primes, undispatched means it is about to. Re-running therefore enqueues nothing, so this is safe
-- to run twice, safe to run while the trigger is live, and safe to leave deployed. Without that
-- guard a second run would put a duplicate ~10 KB payload on the queue for every account.
--
-- @user_id NULL (the default) scans every account; pass one to repair a single account. @enqueued
-- returns how many outbox rows were written, which is what an operator checks against the number of
-- accounts they expected.
--
-- Called by: operators / one-off migration (script20_Migration.sql). Not called by application code
-- -- normal registrations are covered by TR_Users_Prime_SyncOutbox and need nothing from here.
CREATE OR ALTER PROCEDURE dbo.sp_user_prime_sync_backfill
    @user_id  uniqueidentifier = NULL,
    @enqueued int              = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO dbo.UserPrimeSyncOutbox (action, user_id, day_count, primes)
    SELECT 'created', p.user_id, COUNT(*)
         , (SELECT q.day_year AS [day], q.prime AS [prime]
              FROM dbo.Users_Prime q
             WHERE q.user_id = p.user_id
             ORDER BY q.day_year
               FOR JSON PATH)
      FROM dbo.Users_Prime p
     WHERE (@user_id IS NULL OR p.user_id = @user_id)
       AND NOT EXISTS (SELECT 1
                         FROM dbo.UserPrimeSyncOutbox o
                        WHERE o.user_id = p.user_id
                          AND o.action  = 'created')
     GROUP BY p.user_id;

    SET @enqueued = @@ROWCOUNT;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_add_catch_pending_fish' AND type = 'P')
    DROP PROCEDURE dbo.sp_add_catch_pending_fish
GO
-- sp_add_catch_pending_fish : queue a typed species suggestion (dedup + skip-known)
CREATE OR ALTER PROCEDURE dbo.sp_add_catch_pending_fish
    @lake_id   UNIQUEIDENTIFIER,
    @userid    UNIQUEIDENTIFIER,
    @fish_name NVARCHAR(120)
AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_user_is_deleted(@userid) = 1 RETURN;   -- a deleted account saves nothing new
    IF @fish_name IS NULL OR LTRIM(RTRIM(@fish_name)) = N'' RETURN;
    SET @fish_name = LTRIM(RTRIM(@fish_name));

    -- already a species of this water body? then it isn't "new"
    IF EXISTS (SELECT 1 FROM dbo.lake_fish lf JOIN dbo.fish f ON f.fish_id = lf.fish_id
               WHERE lf.lake_Id = @lake_id AND f.fish_name = @fish_name)
        RETURN;

    -- already queued for this water body?
    IF EXISTS (SELECT 1 FROM dbo.catch_pending_fish
               WHERE catch_pending_fish_lake_id = @lake_id
                 AND catch_pending_fish_name    = @fish_name
                 AND catch_pending_fish_status  = 0)
        RETURN;

    -- id generated here (not a table DEFAULT): catch_pending_fish_id is a UNIQUEIDENTIFIER, safe
    -- to generate independently on any peer-to-peer replication node, unlike the INT IDENTITY
    -- this column used to be.
    DECLARE @new_id UNIQUEIDENTIFIER;
    EXEC dbo.sp_NewGuidV7 @new_id OUTPUT;
    INSERT INTO dbo.catch_pending_fish
        (catch_pending_fish_id, catch_pending_fish_lake_id, catch_pending_fish_userid, catch_pending_fish_name)
    VALUES (@new_id, @lake_id, @userid, @fish_name);
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_set_catch_pending_fish_status' AND type = 'P')
    DROP PROCEDURE dbo.sp_set_catch_pending_fish_status
GO
-- sp_set_catch_pending_fish_status : admin approve(1) / dismiss(2) ----------
CREATE OR ALTER PROCEDURE dbo.sp_set_catch_pending_fish_status
    @id           UNIQUEIDENTIFIER,
    @status       TINYINT,
    @admin_userid UNIQUEIDENTIFIER
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.catch_pending_fish
    SET catch_pending_fish_status     = @status,
        catch_pending_fish_decided    = SYSUTCDATETIME(),
        catch_pending_fish_decided_by = @admin_userid
    WHERE catch_pending_fish_id = @id;
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------

IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_water_station_503_refresh_due' AND type = 'P')
    DROP PROCEDURE dbo.sp_water_station_503_refresh_due
GO
/*
    Called by service/waterservice StationHttp503BackoffRepository.refreshDue before loading stations.
    Any water station whose weekly/monthly retry date has arrived is re-enabled by resetting backoffstate.
    vwWaterStation includes only supported stations, so restored rows become eligible for processing again.
*/
CREATE PROCEDURE dbo.sp_water_station_503_refresh_due
      @today date
AS
BEGIN
    SET NOCOUNT ON;

    UPDATE dbo.WaterStation
       SET backoffstate = 0
         , backoff_next_date = NULL
         , supported = 1
     WHERE backoffstate IN (2, 3)
       AND backoff_next_date IS NOT NULL
       AND backoff_next_date <= @today;
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_water_station_503_record' AND type = 'P')
    DROP PROCEDURE dbo.sp_water_station_503_record
GO
/*
    Called by service/waterservice StationHttp503BackoffRepository.recordHttp503.
    Advances HTTP 503 backoff on dbo.WaterStation:
      - backoffstate 0/1 are daily tracking states and remain supported.
      - 3 consecutive daily 503 dates => backoffstate 2 (weekly), supported=0.
      - 4 weekly 503 dates => backoffstate 3 (monthly), supported=0.
      - repeated 503 on the same date is idempotent.
*/
CREATE PROCEDURE dbo.sp_water_station_503_record
      @provider    sysname
    , @country     char(2)
    , @station_mli varchar(64)
    , @state       char(2)
    , @today       date
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE
          @backoffstate int
        , @daily int
        , @weekly int
        , @last date
        , @next date;

    SELECT
          @backoffstate = backoffstate
        , @daily = backoff_daily_503_count
        , @weekly = backoff_weekly_503_count
        , @last = backoff_last_503_date
      FROM dbo.WaterStation WITH (UPDLOCK, HOLDLOCK)
     WHERE country = @country
       AND mli = @station_mli;

    IF @backoffstate IS NULL
    BEGIN
        RETURN;
    END

    IF @backoffstate IN (0, 1)
    BEGIN
        SET @daily = CASE
            WHEN @last IS NULL THEN 1
            WHEN @last = @today THEN @daily
            WHEN @last = DATEADD(day, -1, @today) THEN @daily + 1
            ELSE 1
        END;
        SET @weekly = 0;

        IF @daily >= 3
        BEGIN
            SET @backoffstate = 2;
            SET @next = DATEADD(day, 7, @today);
        END
        ELSE
        BEGIN
            SET @backoffstate = 1;
            SET @next = NULL;
        END
    END
    ELSE IF @backoffstate = 2
    BEGIN
        SET @weekly = CASE WHEN @last = @today THEN @weekly ELSE @weekly + 1 END;

        IF @weekly >= 4
        BEGIN
            SET @backoffstate = 3;
            SET @next = DATEADD(month, 1, @today);
        END
        ELSE
        BEGIN
            SET @next = DATEADD(day, 7, @today);
        END
    END
    ELSE
    BEGIN
        SET @backoffstate = 3;
        SET @next = DATEADD(month, 1, @today);
    END

    UPDATE dbo.WaterStation
       SET state = @state
         , backoffstate = @backoffstate
         , backoff_daily_503_count = @daily
         , backoff_weekly_503_count = @weekly
         , backoff_last_503_date = @today
         , backoff_next_date = @next
         , supported = CASE WHEN @backoffstate IN (2, 3) THEN 0 ELSE supported END
     WHERE country = @country
       AND mli = @station_mli;
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_water_station_503_reset' AND type = 'P')
    DROP PROCEDURE dbo.sp_water_station_503_reset
GO
/*
    Called by service/waterservice StationHttp503BackoffRepository.recordProcessed.
    A successful station processing run removes any HTTP 503 backoff state and restores support.
*/
CREATE PROCEDURE dbo.sp_water_station_503_reset
      @provider    sysname
    , @country     char(2)
    , @station_mli varchar(64)
AS
BEGIN
    SET NOCOUNT ON;

    UPDATE dbo.WaterStation
       SET backoffstate = 0
         , backoff_daily_503_count = 0
         , backoff_weekly_503_count = 0
         , backoff_last_503_date = NULL
         , backoff_next_date = NULL
         , supported = 1
     WHERE country = @country
       AND mli = @station_mli;
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_water_station_503_summary_by_state' AND type = 'P')
    DROP PROCEDURE dbo.sp_water_station_503_summary_by_state
GO
/*
    Called by operations/reporting to reduce HTTP 503 backoff water stations by state and stage.
*/
CREATE PROCEDURE dbo.sp_water_station_503_summary_by_state
AS
BEGIN
    SET NOCOUNT ON;

    SELECT
          state
        , CASE backoffstate WHEN 1 THEN 'DAILY' WHEN 2 THEN 'WEEKLY' WHEN 3 THEN 'MONTHLY' ELSE 'NORMAL' END AS backoff_stage
        , COUNT_BIG(*) AS station_count
      FROM dbo.WaterStation
     WHERE backoffstate <> 0
     GROUP BY state, backoffstate
     ORDER BY state, backoff_stage;
END
GO

------------------------------------------------------------------------------
-- sp_upsert_page_count_daily: upsert daily page visit counters for the top 20 pages.
-- If the date already exists, add to existing counters; otherwise insert a new row.
-- Called by: FishTracker Models/PageCounter.cs (PageCounter.FlushToDatabase).
------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'sp_upsert_page_count_daily' AND type = 'P')
    DROP PROCEDURE dbo.sp_upsert_page_count_daily
GO
CREATE PROCEDURE dbo.sp_upsert_page_count_daily
      @page_count_date DATETIME2
    , @home            BIGINT = 0
    , @news            BIGINT = 0
    , @species         BIGINT = 0
    , @forecast        BIGINT = 0
    , @rivers          BIGINT = 0
    , @fishing_log     BIGINT = 0
    , @regulations     BIGINT = 0
    , @weather         BIGINT = 0
    , @map_pages       BIGINT = 0
    , @login           BIGINT = 0
    , @profile         BIGINT = 0
    , @register        BIGINT = 0
    , @watersheds      BIGINT = 0
    , @search          BIGINT = 0
    , @lake_editor     BIGINT = 0
    , @fish_editor     BIGINT = 0
    , @news_editor     BIGINT = 0
    , @water_stations  BIGINT = 0
    , @catch_memo      BIGINT = 0
    , @api_forecast    BIGINT = 0
AS
BEGIN
    SET NOCOUNT ON;

    -- Convert input datetime to UTC midnight (date only)
    DECLARE @date DATE = CAST(@page_count_date AS DATE);

    -- Upsert: update existing row or insert new one
    UPDATE dbo.PageCountDaily
    SET
        home            = home + @home,
        news            = news + @news,
        species         = species + @species,
        forecast        = forecast + @forecast,
        rivers          = rivers + @rivers,
        fishing_log     = fishing_log + @fishing_log,
        regulations     = regulations + @regulations,
        weather         = weather + @weather,
        map_pages       = map_pages + @map_pages,
        login           = login + @login,
        profile         = profile + @profile,
        register        = register + @register,
        watersheds      = watersheds + @watersheds,
        search          = search + @search,
        lake_editor     = lake_editor + @lake_editor,
        fish_editor     = fish_editor + @fish_editor,
        news_editor     = news_editor + @news_editor,
        water_stations  = water_stations + @water_stations,
        catch_memo      = catch_memo + @catch_memo,
        api_forecast    = api_forecast + @api_forecast
    WHERE page_count_date = @date;

    -- If no row was updated, insert a new one
    IF @@ROWCOUNT = 0
    BEGIN
        INSERT INTO dbo.PageCountDaily (
            page_count_date, home, news, species, forecast, rivers, fishing_log,
            regulations, weather, map_pages, login, profile, register, watersheds,
            search, lake_editor, fish_editor, news_editor, water_stations, catch_memo, api_forecast
        ) VALUES (
            @date, @home, @news, @species, @forecast, @rivers, @fishing_log,
            @regulations, @weather, @map_pages, @login, @profile, @register, @watersheds,
            @search, @lake_editor, @fish_editor, @news_editor, @water_stations, @catch_memo, @api_forecast
        );
    END
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- sp_user_api_key_issue : issue (or re-issue) the personal REST-API key of one user, for the
-- "API access" section of Account/Profile.aspx (fishfind-frontend, btnKeyIssue_Click).
-- At most ONE live key per user: any key the user already had is soft-deleted in the same
-- transaction, so re-issuing immediately revokes the previous one (fn_user_api_key_user stops
-- resolving it). Both GUIDs are v7, minted here by dbo.sp_NewGuidV7 - the caller never supplies
-- the secret. Returns one row shaped like dbo.fn_user_api_key_list plus a status column:
--   'issued'    - key created; the row carries it
--   'no_user'   - unknown or soft-deleted account
--   'suspended' - the account is suspended/banned
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_user_api_key_issue' AND type = 'P')
    DROP PROCEDURE dbo.sp_user_api_key_issue
GO
CREATE PROCEDURE dbo.sp_user_api_key_issue
    @userid UNIQUEIDENTIFIER
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE id = @userid AND deleted = 0)
    BEGIN
        SELECT 'no_user' AS status, CAST(NULL AS UNIQUEIDENTIFIER) AS key_id,
               CAST(NULL AS UNIQUEIDENTIFIER) AS api_key, CAST(NULL AS DATETIME2) AS created_utc,
               CAST(NULL AS DATETIME2) AS expires_utc, CAST(NULL AS DATETIME2) AS disabled_utc,
               CAST(0 AS BIT) AS is_disabled, CAST(0 AS BIT) AS is_expired;
        RETURN;
    END

    IF EXISTS (SELECT 1 FROM dbo.Users WHERE id = @userid AND ISNULL(suspended, 0) <> 0)
    BEGIN
        SELECT 'suspended' AS status, CAST(NULL AS UNIQUEIDENTIFIER) AS key_id,
               CAST(NULL AS UNIQUEIDENTIFIER) AS api_key, CAST(NULL AS DATETIME2) AS created_utc,
               CAST(NULL AS DATETIME2) AS expires_utc, CAST(NULL AS DATETIME2) AS disabled_utc,
               CAST(0 AS BIT) AS is_disabled, CAST(0 AS BIT) AS is_expired;
        RETURN;
    END

    DECLARE @id     UNIQUEIDENTIFIER;
    DECLARE @secret UNIQUEIDENTIFIER;
    EXEC dbo.sp_NewGuidV7 @id     OUTPUT;
    EXEC dbo.sp_NewGuidV7 @secret OUTPUT;

    DECLARE @now DATETIME2 = SYSUTCDATETIME();

    BEGIN TRAN;
        -- Revoke whatever the user held before: the old secret is kept on file (never re-issued)
        -- but stops authenticating the moment this commits.
        UPDATE dbo.user_api_key
            SET user_api_key_deleted = @now
            WHERE user_api_key_userid  = @userid
              AND user_api_key_deleted IS NULL;

        INSERT INTO dbo.user_api_key (user_api_key_id, user_api_key_userid, user_api_key_secret, user_api_key_created)
        VALUES (@id, @userid, @secret, @now);
    COMMIT;

    SELECT 'issued' AS status, k.key_id, k.api_key, k.created_utc, k.expires_utc,
           k.disabled_utc, k.is_disabled, k.is_expired
        FROM dbo.fn_user_api_key_list(@userid) k
        WHERE k.key_id = @id;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- sp_user_api_key_disable : turn one REST-API key off (@disabled = 1) or back on (@disabled = 0),
-- for Account/Profile.aspx btnKeyDisable_Click. A disabled key keeps its value but stops
-- authenticating (fn_user_api_key_user returns NULL for it) until it is enabled again.
-- Scoped by @userid as well as @key_id, so a tampered key id can only ever hit your own key.
-- Idempotent, and a deleted key can no longer be toggled.
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_user_api_key_disable' AND type = 'P')
    DROP PROCEDURE dbo.sp_user_api_key_disable
GO
CREATE PROCEDURE dbo.sp_user_api_key_disable
    @userid   UNIQUEIDENTIFIER,
    @key_id   UNIQUEIDENTIFIER,
    @disabled BIT
AS
BEGIN
    SET NOCOUNT ON;

    UPDATE dbo.user_api_key
        SET user_api_key_disabled = CASE WHEN @disabled = 1
                                         THEN ISNULL(user_api_key_disabled, SYSUTCDATETIME())
                                         ELSE NULL END
        WHERE user_api_key_id      = @key_id
          AND user_api_key_userid  = @userid
          AND user_api_key_deleted IS NULL;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- sp_user_api_key_delete : permanently revoke one REST-API key, for Account/Profile.aspx
-- btnKeyDelete_Click. Soft delete: the row is KEPT (history, and the secret must never be handed
-- out again) but fn_user_api_key_list stops returning it and fn_user_api_key_user stops resolving
-- it. Scoped by @userid, same reasoning as sp_user_api_key_disable. Idempotent.
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_user_api_key_delete' AND type = 'P')
    DROP PROCEDURE dbo.sp_user_api_key_delete
GO
CREATE PROCEDURE dbo.sp_user_api_key_delete
    @userid UNIQUEIDENTIFIER,
    @key_id UNIQUEIDENTIFIER
AS
BEGIN
    SET NOCOUNT ON;

    UPDATE dbo.user_api_key
        SET user_api_key_deleted = SYSUTCDATETIME()
        WHERE user_api_key_id      = @key_id
          AND user_api_key_userid  = @userid
          AND user_api_key_deleted IS NULL;
END
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
-- sp_user_mcp_key_issue : record a new MCP key for one user, for the "MCP" tab of Account/Profile.aspx
-- (fishfind-frontend, btnMcpCreate_Click). The PAGE generates the token and passes only its lower-case hex
-- SHA-256 (see dbo.user_mcp_key) -- this database never sees a usable key. One live key per user: a key
-- that is revoked or past user_mcp_key_expires no longer counts, so expiry frees the slot. Returns one row:
--   status     'issued' | 'no_user' (unknown or soft-deleted account) | 'suspended'
--              | 'limit' (a live key already exists) | 'bad_request' (hash not 64 lower-case hex, or empty label)
--              | 'duplicate' (hash already on file, revoked rows included)
--   key_id, label, created_utc - the new row when status = 'issued', else NULL.
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_user_mcp_key_issue' AND type = 'P')
    DROP PROCEDURE dbo.sp_user_mcp_key_issue
GO
CREATE PROCEDURE dbo.sp_user_mcp_key_issue
    @userid UNIQUEIDENTIFIER,
    @label  NVARCHAR(64),
    @sha256 VARCHAR(64)
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @status varchar(20) = NULL;
    SET @label = LTRIM(RTRIM(ISNULL(@label, N'')));

    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE id = @userid AND deleted = 0)
        SET @status = 'no_user';
    ELSE IF EXISTS (SELECT 1 FROM dbo.Users WHERE id = @userid AND ISNULL(suspended, 0) <> 0)
        SET @status = 'suspended';
    ELSE IF @label = N''
         OR @sha256 IS NULL OR LEN(@sha256) <> 64
         OR @sha256 COLLATE Latin1_General_BIN LIKE '%[^0-9a-f]%'
        SET @status = 'bad_request';

    IF @status IS NOT NULL
    BEGIN
        SELECT @status AS status, CAST(NULL AS UNIQUEIDENTIFIER) AS key_id,
               CAST(NULL AS NVARCHAR(64)) AS label, CAST(NULL AS DATETIME2) AS created_utc;
        RETURN;
    END

    DECLARE @id UNIQUEIDENTIFIER;
    EXEC dbo.sp_NewGuidV7 @id OUTPUT;

    BEGIN TRAN;
        -- The cap is checked under a range lock on this user's rows, so two simultaneous creates
        -- cannot both see none and both insert. Only this user's key range is held, never the table.
        IF EXISTS (SELECT 1 FROM dbo.user_mcp_key WITH (UPDLOCK, HOLDLOCK)
                WHERE user_mcp_key_userid = @userid AND user_mcp_key_revoked IS NULL
                  AND user_mcp_key_expires > SYSUTCDATETIME())
            SET @status = 'limit';
        ELSE IF EXISTS (SELECT 1 FROM dbo.user_mcp_key WHERE user_mcp_key_sha256 = @sha256)
            SET @status = 'duplicate';
        ELSE
        BEGIN
            INSERT INTO dbo.user_mcp_key (user_mcp_key_id, user_mcp_key_userid, user_mcp_key_sha256, user_mcp_key_label)
            VALUES (@id, @userid, @sha256, @label);
            SET @status = 'issued';
        END
    COMMIT;

    IF @status <> 'issued'
        SELECT @status AS status, CAST(NULL AS UNIQUEIDENTIFIER) AS key_id,
               CAST(NULL AS NVARCHAR(64)) AS label, CAST(NULL AS DATETIME2) AS created_utc;
    ELSE
        SELECT @status AS status, k.key_id, k.label, k.created_utc
            FROM dbo.fn_user_mcp_key_list(@userid) k
            WHERE k.key_id = @id;
END
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
-- sp_user_mcp_key_revoke : permanently revoke one MCP key, for Account/Profile.aspx (fishfind-frontend,
-- "MCP" tab: the Revoke button, and the clean-up when a new key could not be delivered to cproxy).
-- Scoped by @userid, so a user can only revoke their own key. The row is kept (history; its hash stays
-- unique). Returns one row: status 'revoked' | 'not_found' (no such live key of this user).
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_user_mcp_key_revoke' AND type = 'P')
    DROP PROCEDURE dbo.sp_user_mcp_key_revoke
GO
CREATE PROCEDURE dbo.sp_user_mcp_key_revoke
    @userid UNIQUEIDENTIFIER,
    @key_id UNIQUEIDENTIFIER
AS
BEGIN
    SET NOCOUNT ON;

    UPDATE dbo.user_mcp_key
        SET user_mcp_key_revoked = SYSUTCDATETIME()
        WHERE user_mcp_key_id      = @key_id
          AND user_mcp_key_userid  = @userid
          AND user_mcp_key_revoked IS NULL;

    SELECT CASE WHEN @@ROWCOUNT = 1 THEN 'revoked' ELSE 'not_found' END AS status;
END
GO

-- developer diagnostic: scans every int column for a value.
-- WARNING: it calls sp_makerow, which exists in NO database - not here and not on production -
-- so the proc cannot complete. Imported as-is so the scripts reproduce production faithfully;
-- the unqualified EXEC is caller-dependent, so it does not break the build.
IF EXISTS (SELECT * FROM sys.objects WHERE name = 'sp_searchint' AND type IN ('P'))
    DROP PROCEDURE dbo.[sp_searchint]
GO
CREATE procedure [dbo].[sp_searchint] @IntVariable int
AS
BEGIN
     SET NOCOUNT ON
     DECLARE @tbl table(table_name sysname, column_name sysname, cnt int, datatext nvarchar(max))
     DECLARE @value sysname, @table_name sysname, @column_name sysname
     DECLARE cFKey CURSOR LOCAL FOR select TABLE_NAME, COLUMN_NAME from INFORMATION_SCHEMA.COLUMNS  where DATA_TYPE in ('int', 'numeric')
     OPEN cFKey
     FETCH NEXT FROM cFKey INTO @table_name, @column_name
     WHILE @@FETCH_STATUS = 0
         BEGIN
            DECLARE @cnt int = 0;
            DECLARE @ParmDefinition nvarchar(64)= N'@value int, @cntout int OUTPUT';
            DECLARE @SQLString nvarchar(500) = 'select @cntout =count(*) from ' + @table_name + ' where ' + @column_name + ' = @value'
            EXECUTE sp_executesql @SQLString, @ParmDefinition, @value = @IntVariable, @cntout = @cnt OUTPUT
            IF @cnt > 0
            BEGIN
                declare @result nvarchar(max);
                exec sp_makerow @table_name, @column_name, @IntVariable, @result out
                INSERT INTO @tbl (table_name, column_name , cnt, datatext) values (@table_name, @column_name, @cnt, @result)
            END
	    FETCH NEXT FROM cFKey INTO @table_name, @column_name
        END
    Close cFKey
    DeAllocate cFKey
    select * FROM @tbl
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- Called by: dbo.sp_service_status_report only. Adds @requests to one 5-minute bucket of dbo.ServiceRequestCount and
--   deletes this service's buckets older than 31 days (the page shows at most 30), so the table stays at about
--   9,000 rows per service.
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.objects WHERE name = 'sp_service_request_count_add' AND type IN ('P'))
    DROP PROCEDURE dbo.sp_service_request_count_add
GO
CREATE PROCEDURE dbo.sp_service_request_count_add
    @serviceStatusId uniqueidentifier,
    @bucketUtc       datetime2(0),
    @requests        bigint
AS
BEGIN
    SET NOCOUNT ON;

    UPDATE dbo.ServiceRequestCount SET requests = requests + @requests
     WHERE serviceStatusId = @serviceStatusId AND bucketUtc = @bucketUtc;
    IF @@ROWCOUNT = 0
        INSERT INTO dbo.ServiceRequestCount (serviceStatusId, bucketUtc, requests) VALUES (@serviceStatusId, @bucketUtc, @requests);

    DELETE FROM dbo.ServiceRequestCount
     WHERE serviceStatusId = @serviceStatusId AND bucketUtc < DATEADD(day, -31, @bucketUtc);
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- Called by: efcs-backend adminservice ServiceStatusRepository.ReportAsync, once per status message taken off
--   fishfind.servicestatus.events. Upserts the (serviceName, machineName) row of dbo.ServiceStatus.
--
--   @event           'start' | 'heartbeat' | 'stop'
--   @processStartUtc when the reporting process started; a value later than the row's current start means
--                    the service restarted, and it becomes restartUtc
--   @sentUtc         when the service sent the message; a message older than the row's lastSeenUtc arrived
--                    out of order and is ignored, so a late heartbeat never revives a stopped service
--   @lastActionUtc / @lastAction  the newest item the service processed; kept only when newer than the row's
--   @requests        requests the process handled since it started (NULL from a service that does not count);
--                    its growth over the row's requestTotal goes into the current 5-minute bucket of
--                    dbo.ServiceRequestCount. A new process counts from zero. A stale message counts nothing,
--                    the next newer one carries the same total. Buckets older than 31 days are deleted here.
--
--   Returns one row: applied = 1 when the row changed, 0 when the message was stale.
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.objects WHERE name = 'sp_service_status_report' AND type IN ('P'))
    DROP PROCEDURE dbo.sp_service_status_report
GO
CREATE PROCEDURE dbo.sp_service_status_report
    @serviceName     varchar(64),
    @machineName     varchar(128),
    @event           varchar(16),
    @version         varchar(32),
    @processStartUtc datetime2(0),
    @sentUtc         datetime2(0),
    @lastActionUtc   datetime2(0) = NULL,
    @lastAction      nvarchar(256) = NULL,
    @requests        bigint = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF NULLIF(LTRIM(RTRIM(@serviceName)), '') IS NULL OR NULLIF(LTRIM(RTRIM(@machineName)), '') IS NULL
       OR @event NOT IN ('start','heartbeat','stop') OR @processStartUtc IS NULL OR @sentUtc IS NULL
    BEGIN
        RAISERROR('sp_service_status_report: service, machine, event, processStartUtc and sentUtc are required', 16, 1);
        RETURN;
    END

    SET @serviceName = LOWER(LTRIM(RTRIM(@serviceName)));
    SET @machineName = LOWER(LTRIM(RTRIM(@machineName)));
    IF @lastActionUtc IS NULL SET @lastAction = NULL;
    IF @requests < 0 SET @requests = NULL;

    DECLARE @now datetime2(0) = SYSUTCDATETIME();
    DECLARE @bucket datetime2(0) = DATEADD(minute, DATEDIFF(minute, '2000-01-01', @now) / 5 * 5, CAST('2000-01-01' AS datetime2(0)));
    DECLARE @id uniqueidentifier, @added bigint;
    DECLARE @old TABLE (id uniqueidentifier, processStartUtc datetime2(0), requestTotal bigint);

    UPDATE dbo.ServiceStatus
       SET version       = ISNULL(@version, version),
           restartUtc    = CASE WHEN @processStartUtc > ISNULL(restartUtc, startUtc) THEN @processStartUtc ELSE restartUtc END,
           lastSeenUtc   = @sentUtc,
           lastEvent     = @event,
           lastAction    = CASE WHEN @lastActionUtc >= ISNULL(lastActionUtc, '0001-01-01') THEN @lastAction ELSE lastAction END,
           lastActionUtc = CASE WHEN @lastActionUtc >= ISNULL(lastActionUtc, '0001-01-01') THEN @lastActionUtc ELSE lastActionUtc END,
           requestTotal  = CASE WHEN @requests IS NULL THEN requestTotal
                                WHEN @processStartUtc < ISNULL(restartUtc, startUtc) THEN requestTotal
                                ELSE @requests END,
           updatedUtc    = SYSUTCDATETIME()
    OUTPUT deleted.id, ISNULL(deleted.restartUtc, deleted.startUtc), deleted.requestTotal INTO @old
     WHERE serviceName = @serviceName AND machineName = @machineName
       AND lastSeenUtc <= @sentUtc;

    IF EXISTS (SELECT 1 FROM @old)
    BEGIN
        -- Same process: the growth of its total (a smaller total means its counter was reset). A later process
        -- start: everything it counted is new. An older process start (a straggler from before a restart): nothing.
        SELECT @id = id,
               @added = CASE WHEN @requests IS NULL OR @processStartUtc < processStartUtc THEN NULL
                             WHEN @processStartUtc = processStartUtc AND @requests >= requestTotal THEN @requests - requestTotal
                             ELSE @requests END
          FROM @old;
        IF @added > 0
            EXEC dbo.sp_service_request_count_add @id, @bucket, @added;
        SELECT applied = 1;
        RETURN;
    END

    IF EXISTS (SELECT 1 FROM dbo.ServiceStatus WHERE serviceName = @serviceName AND machineName = @machineName)
    BEGIN
        SELECT applied = 0;  -- stale: the row already holds a newer message
        RETURN;
    END

    INSERT INTO dbo.ServiceStatus (serviceName, machineName, version, startUtc, restartUtc, lastSeenUtc, lastEvent, lastActionUtc, lastAction, requestTotal)
    OUTPUT inserted.id, inserted.startUtc, NULL INTO @old
    VALUES (@serviceName, @machineName, @version, @processStartUtc, NULL, @sentUtc, @event, @lastActionUtc, @lastAction, @requests);
    SET @id = (SELECT id FROM @old);
    IF @requests > 0
        EXEC dbo.sp_service_request_count_add @id, @bucket, @requests;
    SELECT applied = 1;
END
GO
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- Called by: fishfind-frontend stats/Default.aspx (the Remove button). Drops the row of a service that was retired
--   or moved to another machine, so it stops showing as dead. A still-running service re-creates its row with
--   its next heartbeat.
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.objects WHERE name = 'sp_service_status_delete' AND type IN ('P'))
    DROP PROCEDURE dbo.sp_service_status_delete
GO
CREATE PROCEDURE dbo.sp_service_status_delete
    @id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DELETE FROM dbo.ServiceStatus WHERE id = @id;
    SELECT deleted = @@ROWCOUNT;
END
GO
------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_spot_relink' AND type = 'P')
    DROP PROCEDURE dbo.sp_spot_relink
GO
-- sp_spot_relink : repairs dbo.Spot.lake_Id, the water body a fishing spot belongs to.
--
-- The 376 Ontario spots were loaded in 2014 with the lake picked by NAME only, so a "Trout Lake" spot in Ontario
-- hung on whichever Trout Lake was found first (the one in the Northwest Territories): 230 of 321 rows were more
-- than 2 degrees from their lake and 50 pointed at a lake that no longer exists (found 2026-11-09 on the river viewer
-- map). Per spot, in km between the spot and the lake's dbo.vw_lake point:
--   next to its lake (<= 55 km), lake without coordinates, or already un-assigned -> left alone
--   otherwise: the NEAREST lake of the same name within 55 km of the spot          -> the spot moves to it
--   otherwise: the lake no longer exists, or is > 220 km away                      -> lake_Id = zero guid (unassigned)
--   otherwise (55..220 km, nothing better)                                          -> left alone
-- Un-assigned spots keep their coordinates; the zero guid is the column default, so nothing else changes.
-- A second run changes nothing. @apply = 0 only counts. Reusable after any later bulk spot import.
--
-- Called from: nothing in the application. Run by hand, and once from script20_Migration.sql (one-off).
-- Readers of the result: Resources/wfRiverViewer.aspx.cs GetFishPoints (via dbo.fn_lake_view_info 'fishspot').
-- Covered by UNIT_TESTS/unit_test@SpotRelink.sql.
CREATE PROCEDURE dbo.sp_spot_relink
    @apply      bit = 1,
    @relinked   int = NULL OUTPUT,   -- spots moved to another lake
    @unassigned int = NULL OUTPUT    -- spots set to the zero guid
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @near float = 55.0, @far float = 220.0
          , @zero uniqueidentifier = '00000000-0000-0000-0000-000000000000';

    CREATE TABLE #sp (spot_id uniqueidentifier NOT NULL PRIMARY KEY, new_lake uniqueidentifier NOT NULL);

    ;WITH s AS
    (
        SELECT sp.spot_id, sp.spot_lat, sp.spot_lon, sp.lake_Id, v.lake_name
             , CASE WHEN v.lat IS NULL OR v.lon IS NULL THEN NULL
                    ELSE 111.195 * SQRT( POWER(sp.spot_lat - v.lat, 2)
                                       + POWER((sp.spot_lon - v.lon) * COS(RADIANS(sp.spot_lat)), 2) ) END AS km
             , CASE WHEN EXISTS (SELECT 1 FROM dbo.lake l WHERE l.lake_id = sp.lake_Id) THEN 1 ELSE 0 END AS lake_exists
          FROM dbo.Spot sp
          LEFT JOIN dbo.vw_lake v ON v.lake_id = sp.lake_Id
         WHERE sp.spot_lat IS NOT NULL AND sp.spot_lon IS NOT NULL AND sp.lake_Id <> @zero
    )
    INSERT INTO #sp (spot_id, new_lake)
    SELECT s.spot_id
         , COALESCE(k.lake_id, @zero)
      FROM s
      OUTER APPLY
      (   SELECT TOP (1) c.lake_id
            FROM dbo.vw_lake c
           CROSS APPLY (SELECT 111.195 * SQRT( POWER(s.spot_lat - c.lat, 2)
                                             + POWER((s.spot_lon - c.lon) * COS(RADIANS(s.spot_lat)), 2) ) AS km) d
           WHERE s.lake_name IS NOT NULL
             AND c.lake_name = s.lake_name
             AND c.lake_id  <> s.lake_Id
             AND c.lat BETWEEN s.spot_lat - 0.6 AND s.spot_lat + 0.6
             AND c.lon BETWEEN s.spot_lon - 1.5 AND s.spot_lon + 1.5
             AND d.km <= @near
           ORDER BY d.km, c.lake_id
      ) k
     WHERE ( s.lake_exists = 0 OR s.km > @near )                          -- not next to its lake
       AND ( k.lake_id IS NOT NULL OR s.lake_exists = 0 OR s.km > @far );  -- and something to do about it

    SELECT @relinked   = COUNT(*) FROM #sp WHERE new_lake <> @zero;
    SELECT @unassigned = COUNT(*) FROM #sp WHERE new_lake  = @zero;

    IF @apply = 1
        UPDATE dbo.Spot SET lake_Id = t.new_lake        -- dbo.Spot named in full: an alias here is read as a missing object by the dependency tracker
          FROM dbo.Spot
          JOIN #sp t ON t.spot_id = dbo.Spot.spot_id;

    DROP TABLE #sp;
END
GO
------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_spot_upsert' AND type = 'P')
    DROP PROCEDURE dbo.sp_spot_upsert
GO
-- sp_spot_upsert : loads one dataset of fishing spots into dbo.Spot from a JSON array, one row per (@source, id).
-- Rows already there are updated in place when a value changed (spot_id and lake_Id are kept), new ones are inserted
-- with lake_Id = zero guid (link them with dbo.sp_spot_link_by_name). Rows without id or coordinates are skipped. Rows of
-- other sources and the 2014 rows (spot_source NULL) are never touched. A second run of the same JSON changes nothing.
--
-- JSON item: {"id","type","name","lat","lon","parking","owner","surface","access","fee","info_url","comment","verified",
-- "verified_by","stamp"}. parking / fee: Yes -> 1, No -> 0, anything else NULL. owner / surface / access: blank or Unknown ->
-- NULL. verified / stamp: yyyyMMdd or yyyyMMddHHmmss.
--
-- Called from: ontario_spots/Import-LioSpots.ps1 (LIO Fishing access points, @source = 'LIO-FAP'); nothing in the web app.
-- Readers of the result: Resources/wfRiverViewer.aspx.cs GetFishPoints (via dbo.fn_lake_view_info 'fishspot').
-- Covered by UNIT_TESTS/unit_test@SpotImport.sql.
CREATE PROCEDURE dbo.sp_spot_upsert
    @source   varchar(16),
    @json     nvarchar(max),
    @inserted int = NULL OUTPUT,
    @updated  int = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    IF NULLIF(LTRIM(RTRIM(@source)), '') IS NULL
    BEGIN
        RAISERROR ('sp_spot_upsert: @source is required', 16, 1);
        RETURN;
    END;

    SELECT x.id, x.lat, x.lon
         , NULLIF(LTRIM(RTRIM(x.name)), '')        AS name
         , NULLIF(LTRIM(RTRIM(x.type)), '')        AS type
         , CASE LOWER(LTRIM(RTRIM(x.parking))) WHEN 'yes' THEN CAST(1 AS bit) WHEN 'no' THEN CAST(0 AS bit) END AS parking
         , CASE WHEN LOWER(LTRIM(RTRIM(x.owner)))   IN ('', 'unknown') THEN NULL ELSE LTRIM(RTRIM(x.owner))   END AS owner
         , CASE WHEN LOWER(LTRIM(RTRIM(x.surface))) IN ('', 'unknown') THEN NULL ELSE LTRIM(RTRIM(x.surface)) END AS surface
         , CASE WHEN LOWER(LTRIM(RTRIM(x.access)))  IN ('', 'unknown') THEN NULL ELSE LTRIM(RTRIM(x.access))  END AS access
         , CASE LOWER(LTRIM(RTRIM(x.fee))) WHEN 'yes' THEN CAST(1 AS bit) WHEN 'no' THEN CAST(0 AS bit) END AS fee
         , NULLIF(LTRIM(RTRIM(x.info_url)), '')    AS info_url
         , NULLIF(LTRIM(RTRIM(x.comment)), '')     AS comment
         , TRY_CONVERT(date, NULLIF(LEFT(LTRIM(RTRIM(x.verified)), 8), ''), 112) AS verified
         , NULLIF(LTRIM(RTRIM(x.verified_by)), '') AS verified_by
         , CASE WHEN LEN(LTRIM(RTRIM(x.stamp))) >= 14
                THEN TRY_CONVERT(datetime2, LEFT(x.stamp, 8) + ' ' + SUBSTRING(x.stamp, 9, 2) + ':' + SUBSTRING(x.stamp, 11, 2) + ':' + SUBSTRING(x.stamp, 13, 2), 112)
                ELSE TRY_CONVERT(datetime2, NULLIF(LEFT(LTRIM(RTRIM(x.stamp)), 8), ''), 112) END AS stamp
         , ROW_NUMBER() OVER (PARTITION BY LTRIM(RTRIM(x.id)) ORDER BY (SELECT 1)) AS rn
      INTO #n
      FROM OPENJSON(@json) WITH
           ( id          varchar(32)   '$.id',        type     varchar(32)   '$.type',      name     nvarchar(128) '$.name'
           , lat         float         '$.lat',       lon      float         '$.lon'
           , parking     varchar(10)   '$.parking',   owner    varchar(16)   '$.owner',     surface  varchar(16)   '$.surface'
           , access      varchar(10)   '$.access',    fee      varchar(10)   '$.fee'
           , info_url    nvarchar(255) '$.info_url',  comment  nvarchar(255) '$.comment'
           , verified    varchar(20)   '$.verified',  verified_by nvarchar(64) '$.verified_by', stamp varchar(20) '$.stamp' ) x
     WHERE NULLIF(LTRIM(RTRIM(x.id)), '') IS NOT NULL AND x.lat IS NOT NULL AND x.lon IS NOT NULL;

    UPDATE #n SET id = LTRIM(RTRIM(id));
    DELETE FROM #n WHERE rn > 1;

    -- changed rows are updated in place; spot_id and lake_Id stay
    UPDATE dbo.Spot
       SET spot_lat = n.lat, spot_lon = n.lon, spot_name = n.name, spot_type = n.type, spot_parking = n.parking
         , spot_owner = n.owner, spot_surface = n.surface, spot_access = n.access, spot_fee = n.fee
         , spot_info_url = n.info_url, spot_comment = n.comment, spot_verified = n.verified, spot_verified_by = n.verified_by
         , spot_source_stamp = n.stamp
      FROM dbo.Spot
      JOIN #n n ON dbo.Spot.spot_source = @source AND dbo.Spot.spot_source_id = n.id
     WHERE EXISTS (SELECT dbo.Spot.spot_lat, dbo.Spot.spot_lon, dbo.Spot.spot_name, dbo.Spot.spot_type, dbo.Spot.spot_parking
                        , dbo.Spot.spot_owner, dbo.Spot.spot_surface, dbo.Spot.spot_access, dbo.Spot.spot_fee
                        , dbo.Spot.spot_info_url, dbo.Spot.spot_comment, dbo.Spot.spot_verified, dbo.Spot.spot_verified_by
                        , dbo.Spot.spot_source_stamp
                   EXCEPT
                   SELECT n.lat, n.lon, n.name, n.type, n.parking, n.owner, n.surface, n.access, n.fee
                        , n.info_url, n.comment, n.verified, n.verified_by, n.stamp);
    SET @updated = @@ROWCOUNT;

    INSERT INTO dbo.Spot (spot_lat, spot_lon, spot_name, spot_type, spot_parking, spot_owner, spot_surface, spot_access, spot_fee
                        , spot_info_url, spot_comment, spot_verified, spot_verified_by, spot_source, spot_source_id, spot_source_stamp)
    SELECT n.lat, n.lon, n.name, n.type, n.parking, n.owner, n.surface, n.access, n.fee
         , n.info_url, n.comment, n.verified, n.verified_by, @source, n.id, n.stamp
      FROM #n n
     WHERE NOT EXISTS (SELECT 1 FROM dbo.Spot s WHERE s.spot_source = @source AND s.spot_source_id = n.id);
    SET @inserted = @@ROWCOUNT;

    DROP TABLE #n;
END
GO
------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_spot_link_by_name' AND type = 'P')
    DROP PROCEDURE dbo.sp_spot_link_by_name
GO
-- sp_spot_link_by_name : gives an un-assigned spot (lake_Id = zero guid) the water body its NAME says. The spot's name must
-- contain the lake's name (>= 5 characters) and the lake's dbo.vw_lake point must lie within @max_km of the spot; with several
-- candidates the longest lake name wins, then the nearest ("Utsimp Lake North Access" -> "Utsimp Lake North", not "Utsimp Lake").
-- Only spots with a name and the zero guid are looked at, so a second run links nothing and the 2014 rows (no name) are never touched.
-- @source limits it to one dataset (NULL = all); @apply = 0 only counts. Spots that match nothing stay un-assigned, coordinates kept.
-- Why by name: envmap's Lake_Shape (then dbo.Lake_Shape) holds shapes for very few Ontario water bodies (2026-11-09: 17 of 2,430 LIO points within 600 m of one).
--
-- Called from: ontario_spots/Import-LioSpots.ps1 right after dbo.sp_spot_upsert; nothing in the web app.
-- Covered by UNIT_TESTS/unit_test@SpotImport.sql.
CREATE PROCEDURE dbo.sp_spot_link_by_name
    @source varchar(16) = NULL,
    @max_km float = 20.0,
    @apply  bit = 1,
    @linked int = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @zero uniqueidentifier = '00000000-0000-0000-0000-000000000000';

    SELECT spot_id, spot_lat, spot_lon, spot_name
      INTO #cand
      FROM dbo.Spot
     WHERE lake_Id = @zero AND spot_name IS NOT NULL AND spot_lat IS NOT NULL AND spot_lon IS NOT NULL
       AND (@source IS NULL OR spot_source = @source);

    CREATE TABLE #lnk (spot_id uniqueidentifier NOT NULL PRIMARY KEY, lake_id uniqueidentifier NOT NULL);

    IF EXISTS (SELECT 1 FROM #cand)
    BEGIN
        DECLARE @dlat float = @max_km / 111.195
              , @minlat float, @maxlat float, @minlon float, @maxlon float;
        SELECT @minlat = MIN(spot_lat), @maxlat = MAX(spot_lat), @minlon = MIN(spot_lon), @maxlon = MAX(spot_lon) FROM #cand;
        DECLARE @dlon float = @dlat / COS(RADIANS(CASE WHEN ABS(@minlat) > ABS(@maxlat) THEN ABS(@minlat) ELSE ABS(@maxlat) END));

        SELECT lake_id, lake_name, lat, lon
          INTO #lk
          FROM dbo.vw_lake
         WHERE lat IS NOT NULL AND lon IS NOT NULL AND LEN(lake_name) >= 5
           AND lat BETWEEN @minlat - @dlat AND @maxlat + @dlat
           AND lon BETWEEN @minlon - @dlon AND @maxlon + @dlon;

        INSERT INTO #lnk (spot_id, lake_id)
        SELECT c.spot_id, k.lake_id
          FROM #cand c
         CROSS APPLY (SELECT TOP (1) l.lake_id
                        FROM #lk l
                       WHERE CHARINDEX(l.lake_name, c.spot_name) > 0
                         AND l.lat BETWEEN c.spot_lat - @dlat AND c.spot_lat + @dlat
                         AND 111.195 * SQRT( POWER(c.spot_lat - l.lat, 2) + POWER((c.spot_lon - l.lon) * COS(RADIANS(c.spot_lat)), 2) ) <= @max_km
                       ORDER BY LEN(l.lake_name) DESC
                              , 111.195 * SQRT( POWER(c.spot_lat - l.lat, 2) + POWER((c.spot_lon - l.lon) * COS(RADIANS(c.spot_lat)), 2) )
                              , l.lake_id) k;
    END;

    SELECT @linked = COUNT(*) FROM #lnk;

    IF @apply = 1
        UPDATE dbo.Spot SET lake_Id = t.lake_id
          FROM dbo.Spot
          JOIN #lnk t ON t.spot_id = dbo.Spot.spot_id;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_user_type_set' AND type = 'P')
    DROP PROCEDURE dbo.sp_user_type_set
GO
-- sp_user_type_set : the one way to change dbo.Users.userType, a bitmask of dbo.UserType.bit (1 registered, 2 paid,
-- 4 scientist, 8 editor, 16 ai_agent, 32 admin). Called by Account/Profile.aspx (fishfind-frontend aspnet,
-- SaveUserType: an admin's "Account type" checkboxes). Keeps CH_Users_userType_admin true:
--   * the admin bit always brings paid + scientist + editor with it (added here, whatever the caller sent);
--   * admin sets access = 255, dropping admin turns 255 into 0, anything else leaves access as it is.
-- The UPDATE fires TR_Users_SyncOutbox, so cproxy's mirror learns the new mask on the next dispatch.
-- Refuses (severity 16): an empty mask or one with a bit dbo.UserType does not define, an unknown or deleted account,
-- and an admin taking admin off their own account (@changedBy = @userId) -- nobody could undo that from the page.
-- Returns one row: userType (the stored mask), access.
CREATE PROCEDURE dbo.sp_user_type_set
      @userId    uniqueidentifier
    , @userType  int
    , @changedBy uniqueidentifier = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @known int = (SELECT ISNULL(SUM(bit), 0) FROM dbo.UserType);
    IF @userType IS NULL OR @userType <= 0 OR (@userType & ~@known) <> 0
    BEGIN
        RAISERROR('Unknown user type.', 16, 1);
        RETURN;
    END
    IF (@userType & 32) = 32
        SET @userType = @userType | 14;   -- admin always has paid (2), scientist (4) and editor (8)
    DECLARE @current int = (SELECT userType FROM dbo.Users WHERE id = @userId AND deleted = 0);
    IF @current IS NULL
    BEGIN
        RAISERROR('Unknown account.', 16, 1);
        RETURN;
    END
    IF @changedBy = @userId AND (@current & 32) = 32 AND (@userType & 32) = 0
    BEGIN
        RAISERROR('An admin cannot remove admin from their own account.', 16, 1);
        RETURN;
    END
    IF @current <> @userType
        UPDATE dbo.Users
           SET userType = @userType
             , access   = CASE WHEN (@userType & 32) = 32 THEN 255 WHEN access = 255 THEN 0 ELSE access END
         WHERE id = @userId;
    SELECT userType, access FROM dbo.Users WHERE id = @userId;
END
GO

----------------------------------------------------------------------------------------------------------------------------
-- Schema [env] procedures: env_service's writes into SQL Server (see the [env] block in script01_createTable.sql).
----------------------------------------------------------------------------------------------------------------------------
IF OBJECT_ID('env.sp_push_station_state', 'P') IS NOT NULL
    DROP PROCEDURE env.sp_push_station_state
GO
-- Upserts env.StationState by sid from envdata's v_station_state, exactly as pushed (a NULL replaces a value: envdata
-- has already merged partial readings). Returns the rows written.
-- Called by: env_service (C#) HandOverJob, 1,000 rows per call.
CREATE PROCEDURE env.sp_push_station_state
    @rows env.StationStateRows READONLY
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE s
       SET s.mli = r.mli, s.ts = r.ts, s.discharge = r.discharge, s.turbidity = r.turbidity, s.oxygen = r.oxygen,
           s.ph = r.ph, s.elevation = r.elevation, s.flow_state = r.flow_state, s.q_ratio_1d = r.q_ratio_1d,
           s.q_ratio_2d = r.q_ratio_2d, s.q_ratio_3_7d = r.q_ratio_3_7d, s.q_median_30d = r.q_median_30d,
           s.days_since_peak = r.days_since_peak, s.flow_stamp = r.flow_stamp, s.pushed = SYSUTCDATETIME()
      FROM env.StationState s
      JOIN @rows r ON r.sid = s.sid;
    DECLARE @n int = @@ROWCOUNT;

    INSERT INTO env.StationState (sid, mli, ts, discharge, turbidity, oxygen, ph, elevation, flow_state, q_ratio_1d,
                                  q_ratio_2d, q_ratio_3_7d, q_median_30d, days_since_peak, flow_stamp)
    SELECT r.sid, r.mli, r.ts, r.discharge, r.turbidity, r.oxygen, r.ph, r.elevation, r.flow_state, r.q_ratio_1d,
           r.q_ratio_2d, r.q_ratio_3_7d, r.q_median_30d, r.days_since_peak, r.flow_stamp
      FROM @rows r
     WHERE NOT EXISTS (SELECT 1 FROM env.StationState s WHERE s.sid = r.sid);
    SET @n = @n + @@ROWCOUNT;
    SELECT @n AS rows_written;
END
GO

IF OBJECT_ID('env.sp_push_station_day', 'P') IS NOT NULL
    DROP PROCEDURE env.sp_push_station_day
GO
-- Upserts env.StationDay by (sid, dt) from envdata's v_station_day (3 days back .. 15 ahead), as pushed.
-- Returns the rows written. Called by: env_service (C#) HandOverJob, 1,000 rows per call.
CREATE PROCEDURE env.sp_push_station_day
    @rows env.StationDayRows READONLY
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE d
       SET d.tm_day = r.tm_day, d.tm_high = r.tm_high, d.tm_low = r.tm_low, d.pop = r.pop, d.weather_code = r.weather_code,
           d.pressure_mm = r.pressure_mm, d.pressure_state = r.pressure_state, d.front_dt = r.front_dt,
           d.swing_mm = r.swing_mm, d.strength = r.strength, d.season = r.season, d.pressure_weight = r.pressure_weight,
           d.pushed = SYSUTCDATETIME()
      FROM env.StationDay d
      JOIN @rows r ON r.sid = d.sid AND r.dt = d.dt;
    DECLARE @n int = @@ROWCOUNT;

    INSERT INTO env.StationDay (sid, dt, tm_day, tm_high, tm_low, pop, weather_code, pressure_mm, pressure_state,
                                front_dt, swing_mm, strength, season, pressure_weight)
    SELECT r.sid, r.dt, r.tm_day, r.tm_high, r.tm_low, r.pop, r.weather_code, r.pressure_mm, r.pressure_state,
           r.front_dt, r.swing_mm, r.strength, r.season, r.pressure_weight
      FROM @rows r
     WHERE NOT EXISTS (SELECT 1 FROM env.StationDay d WHERE d.sid = r.sid AND d.dt = r.dt);
    SET @n = @n + @@ROWCOUNT;
    SELECT @n AS rows_written;
END
GO

IF OBJECT_ID('env.sp_station_day_trim', 'P') IS NOT NULL
    DROP PROCEDURE env.sp_station_day_trim
GO
-- Deletes env.StationDay rows before @from (env_service passes today - 3, the start of the window it pushes).
-- Returns the rows deleted. Called by: env_service (C#) HandOverJob, after the push.
CREATE PROCEDURE env.sp_station_day_trim
    @from date
AS
BEGIN
    SET NOCOUNT ON;
    DELETE FROM env.StationDay WHERE dt < @from;
    SELECT @@ROWCOUNT AS rows_deleted;
END
GO

IF OBJECT_ID('env.sp_update_probability', 'P') IS NOT NULL
    DROP PROCEDURE env.sp_update_probability
GO
-- dbo.spTotalUpdateProbability on the env path: recomputes dbo.fish_location.today from env.fn_fish_location_today and
-- writes only the rows whose value changes. No fill step (env_service runs the flow / pressure fills in MySQL before it
-- pushes) and no oxygen UPDATE (the function ignores oxygen older than 7 days). Works only while env.Setting
-- probability_source = 'env': otherwise it returns -1 and writes nothing. One run at a time (applock, no wait: -2).
-- @stations_on_day_before: a JSON array of dbo.WaterStation.sid whose own date is still the day before the UTC date (the
-- evening in North America; env_service knows the time zones). They get the chance of that day, the others that of the
-- UTC date, so the website's forecast map and the app's list show the station's own today. NULL = every station on the
-- UTC date.
-- Returns (and SELECTs) the rows changed. Called by: env_service (C#) HandOverJob, after the pushes.
CREATE PROCEDURE env.sp_update_probability
    @stations_on_day_before nvarchar(max) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF env.fn_probability_source() <> 'env'
    BEGIN
        SELECT -1 AS rows_changed;
        RETURN -1;
    END

    DECLARE @lock int;
    EXEC @lock = sp_getapplock @Resource = 'env.sp_update_probability', @LockMode = 'Exclusive', @LockOwner = 'Session', @LockTimeout = 0;
    IF @lock < 0
    BEGIN
        SELECT -2 AS rows_changed;
        RETURN -2;
    END

    BEGIN TRY
        DECLARE @now datetime2 = SYSUTCDATETIME();
        DECLARE @day_before datetime2 = DATEADD(DAY, -1, @now);
        DECLARE @n int;
        DECLARE @day_before_station TABLE ( station_Id uniqueidentifier PRIMARY KEY );
        INSERT INTO @day_before_station (station_Id)
        SELECT w.id FROM dbo.WaterStation w WHERE w.sid IN (SELECT CAST(j.value AS int) FROM OPENJSON(@stations_on_day_before) j);

        -- RECOMPILE: with a plan that does not know the size of the list an update takes 40 s instead of 2
        UPDATE fl
           SET fl.today = x.newToday, fl.stamp = GETUTCDATE()
          FROM dbo.fish_location fl
          JOIN env.fn_fish_location_today(MONTH(@now), dbo.fn_moon_day(@now), CAST(@now AS date)) x
            ON x.station_Id = fl.station_Id AND x.fish_Id = fl.fish_Id
         WHERE (fl.today IS NULL OR fl.today <> x.newToday)
           AND NOT EXISTS (SELECT 1 FROM @day_before_station b WHERE b.station_Id = fl.station_Id)
        OPTION (RECOMPILE);
        SET @n = @@ROWCOUNT;

        UPDATE fl
           SET fl.today = x.newToday, fl.stamp = GETUTCDATE()
          FROM @day_before_station b
          JOIN dbo.fish_location fl ON fl.station_Id = b.station_Id
          JOIN env.fn_fish_location_today(MONTH(@day_before), dbo.fn_moon_day(@day_before), CAST(@day_before AS date)) x
            ON x.station_Id = fl.station_Id AND x.fish_Id = fl.fish_Id
         WHERE fl.today IS NULL OR fl.today <> x.newToday
        OPTION (RECOMPILE);
        SET @n += @@ROWCOUNT;
        EXEC sp_releaseapplock @Resource = 'env.sp_update_probability', @LockOwner = 'Session';
        SELECT @n AS rows_changed;
        RETURN @n;
    END TRY
    BEGIN CATCH
        EXEC sp_releaseapplock @Resource = 'env.sp_update_probability', @LockOwner = 'Session';
        THROW;
    END CATCH
END
GO

IF OBJECT_ID('env.sp_push_species', 'P') IS NOT NULL
    DROP PROCEDURE env.sp_push_species
GO
-- dbo.spPushSpeciesFromLakeToStation (lake species -> fish_location rows of the lake's stations) for env_service, run
-- before env.sp_update_probability. Works only while env.Setting probability_source = 'env' (else returns -1): until
-- then the Java weather service runs the species push. Returns 0 when it ran.
-- Called by: env_service (C#) HandOverJob.
CREATE PROCEDURE env.sp_push_species
AS
BEGIN
    SET NOCOUNT ON;
    IF env.fn_probability_source() <> 'env'
    BEGIN
        SELECT -1 AS result;
        RETURN -1;
    END
    EXEC dbo.spPushSpeciesFromLakeToStation;
    SELECT 0 AS result;
    RETURN 0;
END
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT 1 FROM sys.procedures WHERE name='sp_lake_description_save' AND schema_id=SCHEMA_ID('dbo'))
    DROP PROCEDURE dbo.sp_lake_description_save
GO
-- Caller: FishFind.Web.Features.Water.NativeLakeDescriptionCommands.SaveAsync.
-- Ports LakeEditor.SaveLakeGeneral/RunCoreCommand. Caller owns the Serializable transaction:
-- failed blocks roll back; a secondary-id collision reports a warning but keeps other edits.
CREATE PROCEDURE dbo.sp_lake_description_save
    @lake uniqueidentifier, @body nvarchar(max), @ok bit OUTPUT, @message nvarchar(255) OUTPUT,
    @stamp datetime2=NULL
AS
SET NOCOUNT ON;
SET @stamp=ISNULL(@stamp,GETDATE());
SET @ok=0;
SET @message=N'Failed to save Block1 ';
BEGIN TRY
    UPDATE l SET lake_name=j.LakeName,Alt_Name=j.AltName,native=j.Native,french_name=j.French,
        former_name=j.FormerName,spanish_name=j.SpanishName,original_name=j.OriginalName,
        source=j.Source,mouth=j.Mouth,link=j.Link,locType=j.Type,stamp=@stamp
    FROM dbo.lake l CROSS APPLY OPENJSON(@body) WITH (
        LakeName nvarchar(max),AltName nvarchar(max),Native nvarchar(max),French nvarchar(max),
        FormerName nvarchar(max),SpanishName nvarchar(max),OriginalName nvarchar(max),
        Source uniqueidentifier,Mouth uniqueidentifier,Link nvarchar(max),Type int) j
    WHERE l.lake_id=@lake;
    IF @@ROWCOUNT<>1 RETURN;
END TRY
BEGIN CATCH
    RETURN;
END CATCH;

SET @message=N'Failed to save Block1a ';
DECLARE @mlis nvarchar(max)=(SELECT MLI FROM OPENJSON(@body) WITH(MLI nvarchar(max))),@mli nvarchar(max),@comma int;
-- Trim the entire input once, like TextBox.Text.Trim().Split(','); do not trim each item.
SET @mlis=LTRIM(RTRIM(ISNULL(@mlis,N'')))+N',';
WHILE LEN(@mlis)>0
BEGIN
    SET @comma=CHARINDEX(N',',@mlis);
    IF @comma=0 BREAK;
    SET @mli=LEFT(@mlis,@comma-1);
    SET @mlis=SUBSTRING(@mlis,@comma+1,LEN(@mlis));
    IF DATALENGTH(@mli)>0
    BEGIN
        BEGIN TRY
            UPDATE dbo.WaterStation SET lakeId=@lake WHERE MLI=@mli;
            IF @@ROWCOUNT<>1 RETURN;
        END TRY
        BEGIN CATCH
            RETURN;
        END CATCH;
    END;
END;

SET @message=N'Failed to save Block2 ';
BEGIN TRY
    UPDATE l SET length=j.Length,depth=j.Depth,width=j.Width,volume=j.Volume,surface=j.Surface,
        shoreline=j.Shoreline,lake_road_access=j.access,isolated=j.Isolated,
        is_fishing_prohibited=j.Prohibited,reviewed=j.Reviewed,
        noFish=CASE WHEN EXISTS(SELECT 1 FROM dbo.lake_fish f WHERE f.lake_id=@lake) THEN 0 ELSE j.NoFish END
    FROM dbo.lake l CROSS APPLY OPENJSON(@body) WITH (
        Length int,Depth int,Width int,Volume int,Surface int,Shoreline int,access nvarchar(max),
        Isolated bit,Prohibited bit,Reviewed bit,NoFish bit) j WHERE l.lake_id=@lake;
    IF @@ROWCOUNT<>1 RETURN;
END TRY
BEGIN CATCH
    RETURN;
END CATCH;

SET @message=N'Failed to save the description.';
BEGIN TRY
    UPDATE l SET CGNDB=j.CGNDB,CGNDM=j.CGNDM,state_id=j.StateId,basin=j.Basin,
        drainage=j.Drainage,discharge=j.Discharge,watershield=j.Watershield,descript=j.Description,stamp=@stamp
    FROM dbo.lake l CROSS APPLY OPENJSON(@body) WITH (
        CGNDB nvarchar(max),CGNDM nvarchar(max),StateId nvarchar(max),Basin nvarchar(max),
        Drainage nvarchar(max),Discharge nvarchar(max),Watershield nvarchar(max),Description nvarchar(max)) j
    WHERE l.lake_id=@lake;
    IF @@ROWCOUNT<>1 RETURN;
END TRY
BEGIN CATCH
    RETURN;
END CATCH;

SET @message=NULL;
BEGIN TRY
    UPDATE dbo.lake SET secondary_id=(SELECT SecondaryGuid FROM OPENJSON(@body) WITH(SecondaryGuid uniqueidentifier))
    WHERE lake_id=@lake;
    IF @@ROWCOUNT<>1 SET @message=N'Sec. GUID was not saved: it is already used by another water body.';
END TRY
BEGIN CATCH
    SET @message=N'Sec. GUID was not saved: it is already used by another water body.';
END CATCH;
-- Keep the existing source/mouth finalization, including its error-row convention.
EXEC dbo.sp_save_lake @lake_id=@lake;
SET @ok=1;
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT 1 FROM sys.procedures WHERE name='sp_lake_fish_assign_name' AND schema_id=SCHEMA_ID('dbo'))
    DROP PROCEDURE dbo.sp_lake_fish_assign_name
GO
-- Caller: FishFind.Web native Resources/wbAddFish.aspx endpoint.
-- Preserve its Resolve/AddFish pair: ranked name lookup, ANY existing evidence, then spAddFish.
-- No request-wide transaction: earlier names stay committed when a later request operation fails.
CREATE PROCEDURE dbo.sp_lake_fish_assign_name
    @lake uniqueidentifier,@name nvarchar(256),@source nvarchar(512)
AS
SET NOCOUNT ON;
DECLARE @sid int,@fish uniqueidentifier,@fishName nvarchar(64),@existing int;
SELECT TOP 1 @sid=f.sid,@fish=f.fish_id,@fishName=s.fish_name,
    @existing=(SELECT COUNT(*) FROM dbo.lake_fish lf WHERE lf.lake_id=@lake AND lf.fish_id=f.fish_id)
FROM dbo.SearchFishList(@name) s JOIN dbo.fish f ON f.fish_id=s.fish_id ORDER BY s.irank ASC;
IF @sid IS NULL
BEGIN
    SELECT CAST(NULL AS varchar(36)) AS fish_id,CAST(NULL AS nvarchar(64)) AS fish_name,CAST('notfound' AS varchar(10)) AS status;
    RETURN;
END;
IF @existing=0
    EXEC dbo.spAddFish @lake,@sid,@source,0,0,N'wbAddFish';
-- As in the legacy handler, spAddFish's caught-error result is not a thrown error and the
-- attempted non-existing assignment is still reported added. Do not replace existing evidence.
SELECT CONVERT(varchar(36),@fish) AS fish_id,@fishName AS fish_name,
    CAST(CASE WHEN @existing>0 THEN 'exists' ELSE 'added' END AS varchar(10)) AS status;
GO

SET QUOTED_IDENTIFIER ON
GO
SET ANSI_NULLS ON
GO
-- Account portal contracts. Preserve inline ASPX SQL behavior; callers are the native
-- EmailSignIn, AccountProfile and confirmation repositories. Transactions belong to callers.
IF OBJECT_ID('dbo.sp_email_login_token_store','P') IS NOT NULL DROP PROCEDURE dbo.sp_email_login_token_store
GO
CREATE PROCEDURE dbo.sp_email_login_token_store @email varchar(255),@hash binary(32),@minutes int AS
BEGIN
 SET NOCOUNT ON;
 DELETE dbo.EmailLoginToken WHERE expiresUtc<DATEADD(day,-1,SYSUTCDATETIME());
 INSERT dbo.EmailLoginToken(email,tokenHash,expiresUtc) VALUES(@email,@hash,DATEADD(minute,@minutes,SYSUTCDATETIME()));
END
GO
IF OBJECT_ID('dbo.sp_email_login_token_claim','P') IS NOT NULL DROP PROCEDURE dbo.sp_email_login_token_claim
GO
CREATE PROCEDURE dbo.sp_email_login_token_claim @hash binary(32) AS
BEGIN
 SET NOCOUNT ON;
 UPDATE dbo.EmailLoginToken SET usedUtc=SYSUTCDATETIME() OUTPUT inserted.email
 WHERE tokenHash=@hash AND usedUtc IS NULL AND expiresUtc>SYSUTCDATETIME();
END
GO
IF OBJECT_ID('dbo.sp_email_change_token_store','P') IS NOT NULL DROP PROCEDURE dbo.sp_email_change_token_store
GO
CREATE PROCEDURE dbo.sp_email_change_token_store @id uniqueidentifier,@email varchar(128),@hash binary(32),@minutes int AS
BEGIN
 SET NOCOUNT ON;
 DELETE dbo.EmailChangeToken WHERE userId=@id OR expiresUtc<SYSUTCDATETIME();
 IF dbo.fn_user_is_deleted(@id)=1 RETURN; -- the e-mail of a deleted account stays erased
 INSERT dbo.EmailChangeToken(userId,newEmail,tokenHash,expiresUtc) VALUES(@id,@email,@hash,DATEADD(minute,@minutes,SYSUTCDATETIME()));
END
GO
IF OBJECT_ID('dbo.sp_account_email_confirm','P') IS NOT NULL DROP PROCEDURE dbo.sp_account_email_confirm
GO
CREATE PROCEDURE dbo.sp_account_email_confirm @hash binary(32) AS
BEGIN
 SET NOCOUNT ON;
 DECLARE @claim TABLE(id uniqueidentifier,email varchar(128));
 UPDATE dbo.EmailChangeToken SET usedUtc=SYSUTCDATETIME() OUTPUT inserted.userId,inserted.newEmail INTO @claim
 WHERE tokenHash=@hash AND usedUtc IS NULL AND expiresUtc>SYSUTCDATETIME();
 DECLARE @id uniqueidentifier,@email varchar(128); SELECT @id=id,@email=LTRIM(RTRIM(email)) FROM @claim;
 IF @id IS NULL BEGIN SELECT CAST('expired' AS varchar(32)) AS status,CAST(NULL AS varchar(128)) AS email;RETURN;END
 -- Legacy claims before checking uniqueness/bans. A refused confirmation is consumed too.
 IF EXISTS(SELECT 1 FROM dbo.Users WHERE email=@email AND id<>@id) BEGIN SELECT 'taken' AS status,@email AS email;RETURN;END
 IF EXISTS(SELECT 1 FROM dbo.BannedUser WHERE email=@email) BEGIN SELECT 'banned' AS status,@email AS email;RETURN;END
 UPDATE dbo.Users SET email=@email WHERE id=@id;
 SELECT 'ok' AS status,@email AS email;
END
GO
IF OBJECT_ID('dbo.sp_account_profile_save','P') IS NOT NULL DROP PROCEDURE dbo.sp_account_profile_save
GO
CREATE PROCEDURE dbo.sp_account_profile_save @actor uniqueidentifier,@id uniqueidentifier,@first nvarchar(64),@last nvarchar(64),@name varchar(64),@cell bigint,@country char(2) AS
BEGIN
 SET NOCOUNT ON;
 IF @actor IS NULL OR @actor='00000000-0000-0000-0000-000000000000' OR (@actor<>@id AND @actor NOT IN ('bb30165a-fd1a-4b54-b921-9334242c9bf6','ba497981-7f23-40a2-8b59-641dbe36f442'))
 BEGIN RAISERROR('You are not allowed to edit this account.',16,1);RETURN;END
 IF dbo.fn_user_is_deleted(@id)=1 BEGIN RAISERROR('This account is not active.',16,1);RETURN;END
 UPDATE dbo.Users SET firstName=@first,lastName=@last,userName=@name,cell=@cell,country=@country WHERE id=@id;
END
GO
IF OBJECT_ID('dbo.sp_account_profile_delete','P') IS NOT NULL DROP PROCEDURE dbo.sp_account_profile_delete
GO
CREATE PROCEDURE dbo.sp_account_profile_delete @actor uniqueidentifier,@id uniqueidentifier AS
BEGIN
 SET NOCOUNT ON;
 IF @actor IS NULL OR @actor='00000000-0000-0000-0000-000000000000' OR (@actor<>@id AND @actor NOT IN ('bb30165a-fd1a-4b54-b921-9334242c9bf6','ba497981-7f23-40a2-8b59-641dbe36f442'))
 BEGIN RAISERROR('You are not allowed to delete this account.',16,1);RETURN;END
 UPDATE dbo.Users SET deleted=1,deletedUtc=SYSUTCDATETIME() WHERE id=@id;
 DELETE dbo.UserExternalLogin WHERE userId=@id;
 DELETE dbo.EmailChangeToken WHERE userId=@id;
END
GO
IF OBJECT_ID('dbo.sp_account_profile_ban','P') IS NOT NULL DROP PROCEDURE dbo.sp_account_profile_ban
GO
CREATE PROCEDURE dbo.sp_account_profile_ban @actor uniqueidentifier,@id uniqueidentifier AS
BEGIN
 SET NOCOUNT ON;
 IF @actor IS NULL OR @actor NOT IN ('bb30165a-fd1a-4b54-b921-9334242c9bf6','ba497981-7f23-40a2-8b59-641dbe36f442') OR @actor=@id
 BEGIN RAISERROR('You are not allowed to ban this account.',16,1);RETURN;END
 INSERT dbo.BannedUser(userId,email,cell,bannedBy)
 SELECT id,email,cell,@actor FROM dbo.Users u WHERE id=@id AND NOT EXISTS(SELECT 1 FROM dbo.BannedUser b WHERE b.email=u.email);
 UPDATE dbo.Users SET suspended=1 WHERE id=@id;
END
GO
------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.procedures WHERE NAME = 'sp_spot_set_lake' AND type = 'P')
    DROP PROCEDURE dbo.sp_spot_set_lake
GO
-- sp_spot_set_lake : sets dbo.Spot.lake_Id of the spots of ONE dataset from a JSON array [{"id": <spot_source_id>, "lake_id": <guid>}],
-- for links worked out outside the database (the LIO fishing access points are matched to the NHN water-body polygons of the Ontario
-- work database by ontario_spots/Link-LioSpotsByShape.ps1; production has no such shapes, so the result travels as JSON).
-- Only spots with the given @source and a known id change; a lake that is not in dbo.Lake, a blank id and a malformed guid are
-- skipped. A second run with the same JSON changes nothing; a different lake for the same id corrects the link.
--
-- Called from: ontario_spots/Link-LioSpotsByShape.ps1; nothing in the web app.
-- Readers of the result: Resources/wfRiverViewer.aspx.cs GetFishPoints (via dbo.fn_lake_view_info 'fishspot').
-- Covered by UNIT_TESTS/unit_test@SpotSetLake.sql.
CREATE PROCEDURE dbo.sp_spot_set_lake
    @source  varchar(16),
    @json    nvarchar(max),
    @updated int = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    IF NULLIF(LTRIM(RTRIM(@source)), '') IS NULL
    BEGIN
        RAISERROR ('sp_spot_set_lake: @source is required', 16, 1);
        RETURN;
    END;

    SELECT LTRIM(RTRIM(x.id)) AS id, TRY_CONVERT(uniqueidentifier, x.lake_id) AS lake_id
         , ROW_NUMBER() OVER (PARTITION BY LTRIM(RTRIM(x.id)) ORDER BY (SELECT 1)) AS rn
      INTO #m
      FROM OPENJSON(@json) WITH (id varchar(32) '$.id', lake_id varchar(40) '$.lake_id') x
     WHERE NULLIF(LTRIM(RTRIM(x.id)), '') IS NOT NULL;

    DELETE FROM #m
     WHERE rn > 1 OR lake_id IS NULL OR lake_id = '00000000-0000-0000-0000-000000000000'
        OR NOT EXISTS (SELECT 1 FROM dbo.Lake l WHERE l.Lake_id = #m.lake_id);

    UPDATE dbo.Spot SET lake_Id = m.lake_id
      FROM dbo.Spot
      JOIN #m m ON dbo.Spot.spot_source = @source AND dbo.Spot.spot_source_id = m.id
     WHERE dbo.Spot.lake_Id <> m.lake_id;
    SET @updated = @@ROWCOUNT;

    DROP TABLE #m;
END
GO
-------------------------------------------------------------------------------------------------------------------------------------------------------------
--- Called by: efcs-backend adminservice (DatabaseSizeRepository.ReportAsync) and adminservice/tools/
---   Report-CtrlDatabaseSizes.ps1. Stores the newest size of one database. Only seeded (database, machine) rows
---   are updated; an older measurement never replaces a newer one. Returns applied = 1 when a row changed.
-------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.objects WHERE name = 'sp_database_size_report' AND type IN ('P'))
    DROP PROCEDURE dbo.sp_database_size_report
GO
CREATE PROCEDURE dbo.sp_database_size_report
    @databaseName varchar(64),
    @machineName  varchar(64),
    @sizeBytes    bigint,
    @measuredUtc  datetime2(0)
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.DatabaseSize
       SET sizeBytes = @sizeBytes, measuredUtc = @measuredUtc
     WHERE databaseName = @databaseName AND machineName = @machineName
       AND @sizeBytes >= 0
       AND (measuredUtc IS NULL OR measuredUtc <= @measuredUtc);
    SELECT applied = @@ROWCOUNT;
END
GO
