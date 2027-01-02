-------------------------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------------------------

IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_clean_river_name')
    DROP FUNCTION dbo.fn_clean_river_name
GO

IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_river_list' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_river_list
GO

/*
    Usage:
        SELECT dbo.fn_clean_river_name( N'Chumak Viteetshìk' )
*/

CREATE FUNCTION dbo.fn_clean_river_name( @full_river_name sysname )
RETURNS sysname
WITH SCHEMABINDING 
BEGIN
	DECLARE @result sysname = @full_river_name
	SELECT TOP 1 @result = CASE WHEN NULLIF(val, '') IS NULL THEN @full_river_name ELSE val END FROM 
		(
			SELECT DISTINCT z.val FROM 
			(
				SELECT DISTINCT val FROM 
				( 
					SELECT CAST(en AS sysname) As name FROM dbo.water_body 
					UNION ALL
					SELECT fr FROM dbo.water_body 
					UNION ALL
					SELECT gw FROM dbo.water_body WHERE gw IS NOT NULL
				) l CROSS APPLY 
					(SELECT TRIM(REPLACE(@full_river_name, l.name, N'')) )x(val)
			)z
		)y WHERE y.val <> @full_river_name
	RETURN @result
END
GO
----------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_fish_list_type' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_get_fish_list_type
GO
/*
    Used in Admin -> FishList
    select * from dbo.fn_get_fish_list_type( 1 ) ORDER BY fish_name ASC 
----------  get list of species for editing ----------------
*/
--  select * from dbo.fn_get_fish_list_type( 32 )   -- sport fishes
-- 1 - sport, 2 - commersial, 4 - invading
CREATE FUNCTION fn_get_fish_list_type( @fish_type int )
RETURNS TABLE
WITH SCHEMABINDING
RETURN
SELECT ROW_NUMBER() OVER (ORDER BY fish_name ASC) AS num, fish_name, fish_latin, fish_id FROM
(
      SELECT fish_name, fish_latin, fish_id, 0 AS line FROM dbo.fish
      UNION ALL
      SELECT fish_name, fish_latin, fish_id, 1 AS line FROM dbo.fish 
        WHERE @fish_type = @fish_type & fish_type
)a WHERE line = CASE WHEN @fish_type IS NULL OR 0 = @fish_type THEN 0 ELSE 1 END
GO
----------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_trial_location' AND xtype = 'IF')
    DROP function dbo.fn_get_trial_location
GO

CREATE function [dbo].fn_get_trial_location( @fishName  varchar(64), @lat float, @lon float )
  RETURNS  TABLE
  WITH SCHEMABINDING
AS
RETURN
    SELECT w.mli, w.county, w.state, w.country, w.LocName as location, w.sid, w.lat, w.lon, f.today 
      FROM dbo.vWaterStation w JOIN [dbo].[fish_location] f ON (f.station_Id = w.id  )
      WHERE ( w.lat between (@lat-1.0) AND (@lat+1.0) ) AND (w.lon between (@lon-1.0) AND (@lon+1.0) ) 
        AND EXISTS( SELECT fish_name FROM dbo.fish s WHERE fish_name = @fishName and f.fish_id = s.fish_id )
GO
-- select * from [dbo].fn_get_trial_location( 'Burbot', 43, -80 )
-------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetUserLocation' AND xtype = 'TF')
    DROP FUNCTION dbo.GetUserLocation
GO

create function dbo.GetUserLocation( @userId uniqueidentifier )
  RETURNS @TBL TABLE ( postal sysname, lat float, lon float, email sysname )
    AS
BEGIN
  DECLARE @postal sysname, @email sysname    
  SELECT TOP 1 @postal=postal, @email=email FROM users WHERE id=@userId
--  IF 0 > LEN(@postal)
--    RETURN;
  INSERT INTO @TBL   
  select TOP 1 @postal, lat, lon, @email from dbo.GetLatLonByPostal( @postal )
  RETURN;
END
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_fish_bylatlon' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_get_fish_bylatlon
GO

CREATE FUNCTION dbo.fn_get_fish_bylatlon( @lat real, @lon real, @dist real  )
  RETURNS TABLE 
RETURN
  SELECT DISTINCT fish_id, fish_name FROM 
  (
    SELECT fish_id, fish_name FROM dbo.vget_fish_list v
      WHERE EXISTS
        ( SELECT * FROM dbo.fish_location f JOIN WaterStation w ON (f.station_Id = w.id)
            WHERE f.fish_id = v.fish_id 
           AND ( w.lat between (@lat-@dist) AND (@lat+@dist) )
           AND ( w.lon between (@lon-@dist) AND (@lon+@dist) )
           AND w.country = 'US'
        )      
    UNION ALL
    SELECT s.fish_id, v.fish_name FROM dbo.vget_fish_list v RIGHT JOIN Fish_State s ON (v.fish_id = s.fish_id)
      WHERE EXISTS
        ( SELECT * FROM dbo.fish_location f JOIN WaterStation w ON (f.station_Id = w.id)
            WHERE f.fish_id = v.fish_id 
           AND ( w.lat between (@lat-@dist) AND (@lat+@dist) )
           AND ( w.lon between (@lon-@dist) AND (@lon+@dist) )
           AND w.country = 'CA'
        )     
   )ul 
GO
-- select * from dbo.fn_get_fish_bylatlon( 41, -83, 3 )    -- V5K 0A1
----------------------------------------------------------------------------------------------------------------------------

IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetLatLonByPostal' AND xtype = 'TF')
    DROP FUNCTION dbo.GetLatLonByPostal
GO

CREATE FUNCTION GetLatLonByPostal( @postal varchar(8) )
RETURNS @TBL TABLE (lat float, lon float )
AS
begin
  IF 1 = ISNUMERIC(@postal) AND (LEN(@postal) = 5 OR LEN(@postal) = 4)
  BEGIN
    insert into @TBL
      SELECT lat, lon FROM [USPost] where  zip= @postal 
  END
  ELSE
    insert into @TBL SELECT lat, lon  FROM CanPostLatLon  where postal=@postal
  return
end          
GO
-- SELECT TOP 1 lat, lon FROM dbo.GetLatLonByPostal( 'V2K1G7' )
-- SELECT TOP 1 lat, lon FROM dbo.GetLatLonByPostal( '98101' )
 
----------------------------------------------------------------------------------------------------------------------------

IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'CheckInterval' AND xtype = 'FN')
    DROP FUNCTION dbo.CheckInterval
GO

create function dbo.CheckInterval( @low float, @high float  )
RETURNS BIT
AS
BEGIN
  DECLARE @rst BIT
  SET @rst = 0;
  IF @low IS NOT NULL AND @high IS NOT NULL AND @high > @low 
    SET @rst = 1;
  RETURN @rst;        
END
GO
----------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetStation' AND xtype = 'TF')
    DROP FUNCTION dbo.GetStation
GO

create function dbo.GetStation( @lat float, @lon float, @dist float )
  RETURNS @TBL TABLE (mli varchar(32) NOT NULL PRIMARY KEY, lat float, lon float )
    AS
    begin
      insert into @TBL (mli, lat, lon)
         SELECT mli, lat, lon FROM vWaterStation w
              WHERE ( lat between (@lat-@dist) AND (@lat+@dist) ) AND (lon between (@lon-@dist) AND (@lon+@dist) ) 
                AND EXISTS ( select * from dbo.fish_location f WHERE f.station_Id = w.id )
  return
END      
GO
--  SELECT mli, lat, lon FROM dbo.GetStation( 40, -81, 3 ) 
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'Int2IP' AND xtype = 'FN')
    DROP function dbo.Int2IP
GO

CREATE function dbo.Int2IP
(@i bigint)
returns varchar(15)
WITH SCHEMABINDING
as
begin
  return        cast((@i/16777216)%256 as varchar(3)) 
    +'.'+cast((@i/65536)%256 as varchar(3))
    +'.'+cast((@i/256)%256 as varchar(3))
    +'.'+cast(@i%256 as varchar(3))
end
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'BinaryToIP' AND xtype = 'FN')
    DROP FUNCTION dbo.BinaryToIP
GO

CREATE  FUNCTION dbo.BinaryToIP
    (
    @binIP Binary(4)
    )
RETURNS varchar(15)
WITH SCHEMABINDING
AS
    BEGIN
        DECLARE @Tmp bigint
        SET @Tmp=@binIP
RETURN  LTRIM(STR((@Tmp & 0xff000000) /0x1000000))+'.'+
    LTRIM(STR((@Tmp & 0xff0000) /0x10000))+'.'+
    LTRIM(STR((@Tmp & 0xff00) /0x100))+'.'+
    LTRIM(STR((@Tmp & 0xff)))

    END
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'IpToBinary' AND xtype = 'FN')
    DROP FUNCTION dbo.IpToBinary
GO

CREATE  FUNCTION dbo.IpToBinary( @strIP varchar(15) )
  RETURNS Binary(4)
WITH SCHEMABINDING
AS
    BEGIN
        DECLARE @Tmp Binary(4)
        SET @Tmp=CAST(
        CAST(PARSENAME(@strIP,4) as bigint)*0x1000000
        +CAST(PARSENAME(@strIP,3) as bigint)*0x10000
        +CAST(PARSENAME(@strIP,2) as bigint)*0x100
        +CAST(PARSENAME(@strIP,1) as bigint)
        as binary(4))
        RETURN @Tmp
    END
GO
----------------------------------------------------------------------------------------------------------------------------------

IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetLocations' AND xtype = 'TF')
    DROP FUNCTION dbo.GetLocations
GO

IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetStation' AND xtype = 'TF')
    DROP FUNCTION dbo.GetStation
GO

IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetFisNamePlaceDescr' AND xtype = 'TF')
    DROP FUNCTION dbo.GetFisNamePlaceDescr
GO

IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_trial_fish_byzip' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_get_trial_fish_byzip
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_trial_fish_bylatlon' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_get_trial_fish_bylatlon
GO

--  SELECT * FROM dbo.fn_get_trial_fish_bylatlon( 43, -80  ) ORDER BY 2
-------------------------------------------------------------------------------------------------------

IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_trial_fish_bylatlon' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_get_trial_fish_bylatlon
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_latlon_byzip' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_get_latlon_byzip
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_trial_location' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_get_trial_location
GO

-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_trial_location' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_get_trial_location
GO

CREATE function dbo.fn_get_trial_location( @fishName  varchar(64), @lat float, @lon float )
  RETURNS  TABLE
  WITH SCHEMABINDING
AS
RETURN
    SELECT w.mli, w.county, w.state, w.country, w.LocName as location, w.sid, w.lat, w.lon, f.today 
      FROM dbo.vWaterStation w JOIN [dbo].[fish_location] f ON (f.station_Id = w.id  )
      WHERE ( w.lat between (@lat-1.0) AND (@lat+1.0) ) AND (w.lon between (@lon-1.0) AND (@lon+1.0) ) 
        AND EXISTS( SELECT fish_name FROM dbo.fish s WHERE fish_name = @fishName and f.fish_id = s.fish_id )
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_trial_fish_bylatlon' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_get_trial_fish_bylatlon
GO

CREATE FUNCTION dbo.fn_get_trial_fish_bylatlon( @lat real, @lon real )
  RETURNS TABLE 
WITH SCHEMABINDING
RETURN
    SELECT fish_id, fish_name FROM dbo.vget_trial_fish_list v
      WHERE EXISTS
        ( SELECT TOP 1 1 FROM  dbo.lake_fish  lf
            JOIN dbo.WaterStation w  ON (lf.lake_Id = w.lakeId)
            WHERE ( lf.fish_id = v.fish_Id)
           AND ( w.lat between (@lat-1) AND (@lat+1) )
           AND ( w.lon between (@lon-1) AND (@lon+1) )
        )        
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_trial_fish_byzip' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_get_trial_fish_byzip
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_trial_fish_bylatlon' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_get_trial_fish_bylatlon
GO

CREATE FUNCTION dbo.fn_get_trial_fish_bylatlon( @lat real, @lon real )
  RETURNS TABLE 
WITH SCHEMABINDING
RETURN
    SELECT fish_id, fish_name FROM dbo.vget_trial_fish_list v
      WHERE EXISTS
        ( SELECT TOP 1 1 FROM  dbo.lake_fish  lf
            JOIN dbo.WaterStation w  ON (lf.lake_Id = w.lakeId)
            WHERE ( lf.fish_id = v.fish_Id)
           AND ( w.lat between (@lat-1) AND (@lat+1) )
           AND ( w.lon between (@lon-1) AND (@lon+1) )
        )        
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_trial_fish_byzip' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_get_trial_fish_byzip
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_latlon_byzip' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_get_latlon_byzip
GO

CREATE FUNCTION dbo.fn_get_latlon_byzip( @zip varchar(6) )
RETURNS  TABLE 
WITH SCHEMABINDING
  RETURN
    SELECT lat, lon FROM 
    (
        SELECT lat, lon, 0 AS country FROM dbo.CanPostLatLon WHERE @zip = postal
        UNION ALL
        SELECT lat, lon, 1 AS country FROM dbo.USPost WHERE @zip = zip
     )a WHERE country = ISNUMERIC(@zip) 
GO
---------------------------------------------------------------------------------------------

IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetTrialFishByPostal' AND xtype = 'IF')
    DROP FUNCTION dbo.GetTrialFishByPostal
GO

CREATE FUNCTION dbo.GetTrialFishByPostal( @postal varchar(6) )
RETURNS  TABLE 
  RETURN
    SELECT fish_Id, fish_name, 0 AS country FROM dbo.fn_get_latlon_byzip(@postal) c 
      CROSS APPLY dbo.fn_get_trial_fish_bylatlon( c.lat, c.lon ) l 
GO
--  select * from dbo.GetTrialFishByPostal( 'N2M5L4' )
-------------------------------------------------------------------------------------------------------
CREATE FUNCTION dbo.fn_get_trial_fish_byzip( @postal varchar(6) )
RETURNS  TABLE 
WITH SCHEMABINDING
  RETURN
    SELECT fish_Id, fish_name, 0 AS country FROM dbo.fn_get_latlon_byzip( @postal) c 
      CROSS APPLY dbo.fn_get_trial_fish_bylatlon( c.lat, c.lon  ) l 
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_trial_fish_byzip' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_get_trial_fish_byzip
GO
--  SELECT * FROM dbo.fn_get_trial_fish_bylatlon( 43, -80  ) ORDER BY 2

CREATE FUNCTION dbo.fn_get_trial_fish_byzip( @postal varchar(6) )
RETURNS  TABLE 
WITH SCHEMABINDING
  RETURN
    SELECT fish_Id, fish_name, 0 AS country FROM dbo.fn_get_latlon_byzip(@postal) c 
      CROSS APPLY dbo.fn_get_trial_fish_bylatlon( c.lat, c.lon  ) l 
GO
----------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetFisNamePlaceDescr' AND xtype = 'TF')
    DROP FUNCTION dbo.GetFisNamePlaceDescr
GO

CREATE function dbo.GetFisNamePlaceDescr( @fishId uniqueidentifier, @placeId bigint  )
  RETURNS @TBL TABLE ( name sysname, place sysname )
WITH SCHEMABINDING
    AS
BEGIN
  DECLARE @place sysname, @desc sysname, @state sysname
  SELECT TOP 1 @place=locName FROM dbo.vWaterStation WHERE sid=@placeId
  INSERT INTO @TBL   
     SELECT TOP 1 fish_name, @place FROM dbo.fish WHERE fish_id=@fishId
  RETURN;
END
GO
----------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetStation' AND xtype = 'TF')
    DROP FUNCTION dbo.GetStation
GO

CREATE function dbo.GetStation( @lat float, @lon float, @dist float )
  RETURNS @TBL TABLE (mli varchar(32) NOT NULL PRIMARY KEY, lat float, lon float )
WITH SCHEMABINDING
    AS
    begin
      insert into @TBL (mli, lat, lon)
         SELECT mli, lat, lon FROM dbo.vWaterStation w
              WHERE ( lat between (@lat-@dist) AND (@lat+@dist) ) AND (lon between (@lon-@dist) AND (@lon+@dist) ) 
                AND EXISTS ( select TOP 1 1 from dbo.fish_location f WHERE f.station_Id = w.id )
  return
END      
GO
----------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetLocations' AND xtype = 'TF')
    DROP FUNCTION dbo.GetLocations
GO

CREATE function dbo.GetLocations( @fishName  varchar(64), @lat float, @lon float, @dist float )
  RETURNS @TBL TABLE ( mli varchar(32) primary key, county varchar(64), state char(2), country char(2)
                     , name varchar(64), sid int not null, lat float, lon float, today int)
WITH SCHEMABINDING
    AS
BEGIN
  DECLARE @fishId uniqueidentifier
  select @fishId = fish_Id FROM dbo.fish WHERE fish_name LIKE @fishName

  INSERT INTO @TBL
     SELECT w.mli, w.county, w.state, w.country, w.LocName as name, w.sid, w.lat, w.lon, f.today 
        FROM dbo.vWaterStation w, [dbo].[fish_location] f 
        WHERE ( w.lat between (@lat-@dist) AND (@lat+@dist) ) AND (w.lon between (@lon-@dist) AND (@lon+@dist) ) 
           AND f.station_Id = w.id AND @fishId=f.fish_Id 

   IF EXISTS( SELECT TOP 1 1 FROM @TBL WHERE country = 'CA' AND state = 'ON' )
     DELETE FROM @tbl WHERE country = 'CA' AND state = 'ON' 
       AND mli NOT IN (SELECT w.mli FROM dbo.WaterStation w, dbo.fish_location l 
         WHERE w.Id=l.station_Id AND l.fish_Id = @fishId 
         AND w.country = 'CA' AND w.state = 'ON')

    return
END
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_fish_bylatlon' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_get_fish_bylatlon
GO

CREATE FUNCTION dbo.fn_get_fish_bylatlon( @lat real, @lon real, @dist real  )
  RETURNS TABLE 
WITH SCHEMABINDING
RETURN
  SELECT DISTINCT fish_id, fish_name FROM 
  (
    SELECT fish_id, fish_name FROM dbo.vget_fish_list v
      WHERE EXISTS
        ( SELECT TOP 1 1 FROM dbo.fish_location f JOIN dbo.WaterStation w ON (f.station_Id = w.id)
            WHERE f.fish_id = v.fish_id 
           AND ( w.lat between (@lat-@dist) AND (@lat+@dist) )
           AND ( w.lon between (@lon-@dist) AND (@lon+@dist) )
           AND w.country = 'US'
        )      
    UNION ALL
    SELECT s.fish_id, v.fish_name FROM dbo.vget_fish_list v RIGHT JOIN dbo.Fish_State s ON (v.fish_id = s.fish_id)
      WHERE EXISTS
        ( SELECT TOP 1 1 FROM dbo.fish_location f JOIN dbo.WaterStation w ON (f.station_Id = w.id)
            WHERE f.fish_id = v.fish_id 
           AND ( w.lat between (@lat-@dist) AND (@lat+@dist) )
           AND ( w.lon between (@lon-@dist) AND (@lon+@dist) )
           AND w.country = 'CA'
        )     
   )ul 
GO
-- select * from dbo.fn_get_fish_bylatlon( 41, -83, 3 )    -- V5K 0A1
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_trial_fish_byzip' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_get_trial_fish_byzip
GO

create FUNCTION dbo.fn_get_trial_fish_byzip( @postal varchar(6) )
RETURNS  TABLE 
WITH SCHEMABINDING
  RETURN
    SELECT fish_Id, fish_name, 0 AS country FROM dbo.fn_get_latlon_byzip(@postal) c 
      CROSS APPLY dbo.fn_get_trial_fish_bylatlon( c.lat, c.lon  ) l 
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetTrialFishByPostal' AND xtype = 'IF')
    DROP FUNCTION dbo.GetTrialFishByPostal
GO

CREATE FUNCTION dbo.GetTrialFishByPostal( @postal varchar(6) )
RETURNS  TABLE 
  RETURN
    SELECT fish_Id, fish_name, 0 AS country FROM dbo.fn_get_latlon_byzip(@postal) c 
      CROSS APPLY dbo.fn_get_trial_fish_bylatlon( c.lat, c.lon ) l 
GO
--  select * from dbo.GetTrialFishByPostal( 'N2M5L4' )
---------------------------------------------------------------------------------------------
----------  get list of species for editing ----------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_fish_list_type' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_get_fish_list_type
GO

-- 1 - sport, 2 - commersial, 4 - invading
CREATE FUNCTION fn_get_fish_list_type( @fish_type int )
RETURNS TABLE
WITH SCHEMABINDING
RETURN
SELECT ROW_NUMBER() OVER (ORDER BY fish_name ASC) AS num, fish_name, fish_latin, fish_id FROM
(
  SELECT fish_name, fish_latin, fish_id, 0 AS line FROM dbo.fish
  UNION ALL
  SELECT fish_name, fish_latin, fish_id, 1 AS line FROM dbo.fish 
    WHERE @fish_type = @fish_type & fish_type
 )a WHERE line = CASE WHEN @fish_type IS NULL OR 0 = @fish_type THEN 0 ELSE 1 END
GO
--  select * from dbo.GetStationInfo( (select fish_ID from dbo.fish where fish_name='Brown Trout'), 264004)
GO
-- select * from dbo.WaterStation where country='CA' AND state='ON'
------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetLatLonByPostal' AND xtype = 'TF')
    DROP FUNCTION dbo.GetLatLonByPostal
GO

CREATE FUNCTION dbo.GetLatLonByPostal( @postal varchar(8) )
RETURNS @TBL TABLE (lat float, lon float )
WITH SCHEMABINDING
AS
begin
  IF 1 = ISNUMERIC(@postal) AND (LEN(@postal) = 5 OR LEN(@postal) = 4)
  BEGIN
    insert into @TBL
        SELECT lat, lon FROM dbo.USPost where  zip= @postal 
  END
  ELSE
    insert into @TBL SELECT lat, lon  
      FROM dbo.CanPostLatLon  where postal=@postal
  return
end          
GO
-- SELECT TOP 1 lat, lon FROM dbo.GetLatLonByPostal( 'V2K1G7' )
-- SELECT TOP 1 lat, lon FROM dbo.GetLatLonByPostal( '98101' )
----------------------------------------------------------------------------------------------------------------------------
 IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetUserLocation' AND xtype = 'TF')
    DROP FUNCTION dbo.GetUserLocation
GO
create function dbo.GetUserLocation( @userId uniqueidentifier )
  RETURNS @TBL TABLE ( postal sysname, lat float, lon float, email sysname )
WITH SCHEMABINDING
    AS
BEGIN
  DECLARE @postal sysname, @email sysname    
  SELECT TOP 1 @postal=postal, @email=email FROM dbo.users WHERE id=@userId
--  IF 0 > LEN(@postal)
--    RETURN;
  INSERT INTO @TBL   
  select TOP 1 @postal, lat, lon, @email from dbo.GetLatLonByPostal( @postal )
  RETURN;
END
GO
----------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'CheckInterval' AND xtype = 'FN')
    DROP FUNCTION dbo.CheckInterval
GO
create function dbo.CheckInterval( @low float, @high float  )
RETURNS BIT
WITH SCHEMABINDING
AS
BEGIN
  DECLARE @rst BIT
  SET @rst = 0;
  IF @low IS NOT NULL AND @high IS NOT NULL AND @high > @low 
    SET @rst = 1;
  RETURN @rst;        
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
-- SELECT dbo.fn_CvtHexToGuid( '  {5ae76765d05211d892e2080020a0f4c9 } ' )
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'NormalizeSearch' AND xtype = 'FN')
    DROP function dbo.NormalizeSearch
GO

IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_CvtHexToGuid' AND xtype = 'FN')
    DROP function dbo.fn_CvtHexToGuid
GO
/*
	convert string form of guid typed with spaces and figure brackets into guid
*/
CREATE function dbo.fn_CvtHexToGuid( @hex varchar(64)  )
RETURNS uniqueidentifier
WITH SCHEMABINDING
AS
BEGIN
    RETURN 
		( SELECT CAST(val AS uniqueidentifier) AS val
		  FROM  (SELECT LEFT(val, 8) + '-' + SUBSTRING(val, 9, 4) + '-' + SUBSTRING(val, 13, 4)  + '-' + SUBSTRING(val, 17, 4)+ '-' + SUBSTRING(val, 21, 12) AS val 
					FROM (SELECT UPPER(RTRIM(LTRIM(val))) AS val FROM (VALUES (REPLACE(REPLACE(@hex, '{', ''), '}', ''))) x(val) )y )z 
		   WHERE TRY_CONVERT(UNIQUEIDENTIFIER, val) IS NOT NULL
		)
END
GO
-------------------------------------------------------------------------------------------------------
-- SELECT dbo.NormalizeSearch( ' {5bcf4766-dc35-435c-97b1-733fd8675049} ' )
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'NormalizeSearch' AND xtype = 'FN')
    DROP function dbo.NormalizeSearch
GO

CREATE FUNCTION dbo.NormalizeSearch( @search nvarchar(255) )
RETURNS nvarchar(255)
WITH SCHEMABINDING
AS
BEGIN
    DECLARE @result nvarchar(255)

    set @result = LTRIM(RTRIM(@search))
    set @result  = replace( @result, char(13), ' ')
    set @result  = replace( @result, char(10), ' ')
    set @result  = replace( @result, ',', ' ')
    set @result  = replace( @result, ')', ' ')
    set @result  = replace( @result, '  ', ' ')
	set @result  = replace( @result, '{', '')
	set @result  = replace( @result, '}', '')
	SET @result = LTRIM(RTRIM(@result))

    -- set @search  = SELECT STUFF(@search,PATINDEX('%[A-Z0-9][A-Z0-9].[A-Z0-9][A-Z0-9].[A-Z0-9][A-Z0-9][A-Z0-9] %'COLLATE Cyrillic_General_BIN,@search),10,'');

    IF LEN(@result) = 32 AND ( @result LIKE '%[0-9]%' OR @result LIKE '%[abcdefABCDEF]%' )
    BEGIN
        SET @result = CAST(dbo.fn_CvtHexToGuid(@search) AS char(36))
    END
	IF @result = '.'
		SET @result = NULL
	RETURN NULLIF(@result, '')
END
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'SearchLakeList' AND xtype = 'TF')
    DROP function dbo.SearchLakeList
GO

IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'ProduceSearchVariant' AND xtype = 'TF')
    DROP function dbo.ProduceSearchVariant
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'ProduceWBVariant' AND xtype = 'TF')
    DROP function dbo.ProduceWBVariant
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetWaterType' AND xtype = 'FN')
    DROP function dbo.GetWaterType
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetValidPart' AND xtype = 'FN')
    DROP function dbo.GetValidPart
GO
-- Function: dbo.GetValidPart
-- Description: This function processes an input string of space-separated words to identify the most relevant water body name from a predefined list. 
--              The function considers both English and French synonyms for water body names and returns the English equivalent of the last valid name found in the input. 
--              If the last part is not a valid water body name, the function returns the first valid name instead.
-- 
-- Parameters:
--   @search_names (sysname): A space-separated string containing potential water body names to be evaluated.
-- 
-- Returns:
--   sysname: The English equivalent of the last valid water body name found in the input string, or the first valid name if the last one is invalid.
-- 
-- Logic:
--   1. Valid names are derived from the dbo.water_body table, considering both English and French synonyms.
--   2. The input string is split into individual words, each assigned a positional order.
--   3. Words are validated against the list of water body names, mapping French names to their English equivalents.
--   4. If the last valid name exists in the input string, it is returned; otherwise, the first valid name is returned.
-- 
-- Examples:
--   SELECT dbo.GetValidPart('first lake river'); -- Returns 'river'
--   SELECT dbo.GetValidPart('lake second Pond'); -- Returns 'Pond'
--   SELECT dbo.GetValidPart('Lac gold');         -- Returns 'Lake'
CREATE FUNCTION dbo.GetValidPart (
    @search_names sysname
)
RETURNS sysname
WITH SCHEMABINDING
AS
BEGIN
    DECLARE @result sysname;

    -- Define the list of valid names (English and French synonyms)
    WITH valid_parts AS (
        SELECT en AS part
        FROM dbo.water_body
        UNION
        SELECT fr AS part
        FROM dbo.water_body
    ),
    english_parts AS (
        SELECT en AS english_part, fr AS french_part
        FROM dbo.water_body
    ),
    -- Split search names into individual parts
    split_names AS (
        SELECT 
            @search_names AS name,
            value AS part,
            ROW_NUMBER() OVER (ORDER BY CHARINDEX(value, @search_names)) AS position
        FROM STRING_SPLIT(@search_names, ' ')
    ),
    -- Check which parts are valid and map to English equivalents
    valid_names AS (
        SELECT DISTINCT 
            s.name,
            s.part,
            s.position,
            ISNULL(ep.english_part, s.part) AS english_part,
            CASE WHEN s.part IN (SELECT part FROM valid_parts) THEN 1 ELSE 0 END AS is_valid
        FROM split_names s
        LEFT JOIN english_parts ep ON s.part = ep.french_part OR s.part = ep.english_part
    ),
    -- Identify the last valid part or the first valid part
    ranked_parts AS (
        SELECT 
            name,
            part,
            english_part,
            position,
            is_valid
        FROM valid_names
        WHERE is_valid = 1
    )
    -- Select the appropriate part
    SELECT TOP 1 @result = 
        CASE 
            WHEN EXISTS (SELECT 1 FROM ranked_parts WHERE position = (SELECT MAX(position) FROM ranked_parts)) THEN 
                (SELECT TOP 1 english_part FROM ranked_parts ORDER BY position DESC)
            ELSE 
                (SELECT TOP 1 english_part FROM ranked_parts ORDER BY position ASC)
        END
    FROM ranked_parts;

    RETURN @result;
END;
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'SearchLakeList' AND xtype = 'TF')
    DROP function dbo.SearchLakeList
GO

IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'ProduceSearchVariant' AND xtype = 'TF')
    DROP function dbo.ProduceSearchVariant
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetWaterType' AND xtype = 'FN')
    DROP function dbo.GetWaterType
GO
/*
    SELECT dbo.GetWaterType( 'Lake Huron' ), dbo.GetWaterType( 'Grand River' ), dbo.GetWaterType( 'Biver Creek' ), dbo.GetWaterType( 'Gold Pond' )
*/
CREATE FUNCTION dbo.GetWaterType( @search sysname )
RETURNS INT
WITH SCHEMABINDING
AS
BEGIN
    -- Return NULL if the input is NULL or an empty string
    IF NULLIF(@search, '') IS NULL
        RETURN NULL;

    -- Declare a variable to store the result
    DECLARE @result INT;

    -- Fetch the water type based on the valid part of the search
    SELECT TOP 1 @result = loctype 
    FROM dbo.water_body b
    WHERE dbo.GetValidPart(@search) = b.en;

    -- Return the result, or NULL if no match is found
    RETURN @result;
END;
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'ProduceSearchVariant' AND xtype = 'TF')
    DROP FUNCTION dbo.ProduceSearchVariant
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'ProduceWBVariant' AND xtype = 'TF')
    DROP FUNCTION dbo.ProduceWBVariant
GO
/*
    remove water body from name and produce all name variants
    select * FROM dbo.ProduceWBVariant( 'Naftel''s Creek' )
    select * FROM dbo.ProduceWBVariant( 'st. Peter' )
*/
CREATE FUNCTION dbo.ProduceWBVariant( @search sysname )
RETURNS @comb TABLE (
      line  sysname NOT NULL
    , irank int     DEFAULT 0
    , id    int     NOT NULL IDENTITY(1,1)
)
WITH SCHEMABINDING
AS
BEGIN
    IF NULLIF(LTRIM(RTRIM(@search)), N'') IS NULL
        RETURN

    DECLARE @mix TABLE ( line sysname, ln int IDENTITY(1,1) )

    INSERT INTO @mix (line)
        SELECT RTRIM(LTRIM([value]))
        FROM STRING_SPLIT(@search, N' ')
        WHERE NULLIF(RTRIM(LTRIM([value])), N'') IS NOT NULL

    DECLARE @cnt int = (SELECT MAX(ln) FROM @mix)

    -- find type of water body
    DECLARE @bodytype int = dbo.GetWaterType(@search)

    -- delete type of waterbody from name
    DELETE FROM @mix
    WHERE line IN (
            SELECT en FROM dbo.water_body WHERE en = dbo.GetValidPart(@search)
            UNION
            SELECT fr FROM dbo.water_body WHERE en = dbo.GetValidPart(@search)
        )

    SET @cnt = @cnt - 1

    -- make combinations (preserve earlier behavior)
    INSERT INTO @comb (line, irank)
        SELECT line, @cnt + 1
        FROM @mix

    IF @cnt = 2
    BEGIN
        INSERT INTO @comb (line, irank)
            SELECT m1.line + N' ' + m2.line, 2
            FROM @mix m1, @mix m2
            WHERE m1.line <> m2.line
    END
    ELSE IF @cnt = 3
    BEGIN
        INSERT INTO @comb (line, irank)
            SELECT m1.line + N' ' + m2.line + N' ' + m3.line, 2
            FROM @mix m1, @mix m2, @mix m3
            WHERE m1.line <> m2.line
              AND m1.line <> m3.line
              AND m2.line <> m3.line

        INSERT INTO @comb (line, irank)
            SELECT m1.line + N' ' + m2.line, 3
            FROM @mix m1, @mix m2, @mix m3
            WHERE m1.line <> m2.line
              AND m1.line <> m3.line
              AND m2.line <> m3.line
            UNION
            SELECT m2.line + N' ' + m3.line, 3
            FROM @mix m1, @mix m2, @mix m3
            WHERE m1.line <> m2.line
              AND m1.line <> m3.line
              AND m2.line <> m3.line
    END
    ELSE IF @cnt = 4
    BEGIN
        INSERT INTO @comb (line, irank)
            SELECT m1.line + N' ' + m2.line + N' ' + m3.line + N' ' + m4.line, 2
            FROM @mix m1, @mix m2, @mix m3, @mix m4
            WHERE m1.line <> m2.line
              AND m1.line <> m3.line
              AND m1.line <> m4.line
              AND m2.line <> m3.line
              AND m2.line <> m4.line
              AND m3.line <> m4.line
    END
    ELSE
    BEGIN
        INSERT INTO @comb (line, irank)
            SELECT line, 1
            FROM @mix
    END

    -- delete duplicates (keep lowest irank)
    DELETE x
    FROM (
        SELECT id,
               ROW_NUMBER() OVER (PARTITION BY line ORDER BY irank, id) AS rn
        FROM @comb
    ) x
    WHERE x.rn > 1

    ------------------------------------------------------------------
    -- add variant based on synonyms  (St. <-> Santa)
    ------------------------------------------------------------------
    DECLARE @expansions TABLE (line sysname NOT NULL, irank int NOT NULL)

    INSERT INTO @expansions (line, irank)
        SELECT DISTINCT REPLACE(c.line, N'St.', N'Santa'), c.irank + 1
        FROM @comb c
        WHERE (' ' + c.line + ' ') LIKE N'% St. %' OR c.line = N'St.'

    INSERT INTO @expansions (line, irank)
        SELECT DISTINCT REPLACE(c.line, N'Santa', N'St.'), c.irank + 1
        FROM @comb c
        WHERE (' ' + c.line + ' ') LIKE N'% Santa %' OR c.line = N'Santa'

    INSERT INTO @comb (line, irank)
        SELECT e.line, e.irank
        FROM @expansions e
        WHERE NOT EXISTS (SELECT 1 FROM @comb c WHERE c.line = e.line)

    ------------------------------------------------------------------
    -- add variant stripped of surrounding matching quotes ("x" or 'x')
    ------------------------------------------------------------------
    DECLARE @unquoted TABLE (line sysname NOT NULL, irank int NOT NULL)

    INSERT INTO @unquoted (line, irank)
        SELECT SUBSTRING(c.line, 2, LEN(c.line) - 2), c.irank + 1
        FROM @comb c
        WHERE LEN(c.line) >= 2
          AND (
                (LEFT(c.line, 1) = N'"'  AND RIGHT(c.line, 1) = N'"')
             OR (LEFT(c.line, 1) = N'''' AND RIGHT(c.line, 1) = N'''')
          )
          AND NULLIF(LTRIM(RTRIM(SUBSTRING(c.line, 2, LEN(c.line) - 2))), N'') IS NOT NULL

    INSERT INTO @comb (line, irank)
        SELECT u.line, u.irank
        FROM @unquoted u
        WHERE NOT EXISTS (SELECT 1 FROM @comb c WHERE c.line = u.line)

    ------------------------------------------------------------------
    -- add variant with apostrophe-s removed / collapsed
    --   Blackie's -> Blackies / Blackie
    ------------------------------------------------------------------
    DECLARE @sforms TABLE (line sysname NOT NULL, irank int NOT NULL)

    INSERT INTO @sforms (line, irank)
        SELECT REPLACE(c.line, N'''s', N's'), c.irank + 1
        FROM @comb c
        WHERE c.line LIKE N'%''s' OR c.line LIKE N'%''s %'

    INSERT INTO @sforms (line, irank)
        SELECT REPLACE(c.line, N'''s', N''), c.irank + 1
        FROM @comb c
        WHERE c.line LIKE N'%''s' OR c.line LIKE N'%''s %'

    INSERT INTO @comb (line, irank)
        SELECT s.line, s.irank
        FROM @sforms s
        WHERE NULLIF(LTRIM(RTRIM(s.line)), N'') IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM @comb c WHERE c.line = s.line)

    ------------------------------------------------------------------
    -- add variant without trailing exclamation mark
    ------------------------------------------------------------------
    DECLARE @bang TABLE (line sysname NOT NULL, irank int NOT NULL)

    INSERT INTO @bang (line, irank)
        SELECT REPLACE(c.line, N'!', N''), c.irank + 1
        FROM @comb c
        WHERE RIGHT(c.line, 1) = N'!'
          AND NULLIF(LTRIM(RTRIM(REPLACE(c.line, N'!', N''))), N'') IS NOT NULL

    INSERT INTO @comb (line, irank)
        SELECT b.line, b.irank
        FROM @bang b
        WHERE NOT EXISTS (SELECT 1 FROM @comb c WHERE c.line = b.line)

    ------------------------------------------------------------------
    -- restore @search without bodytype and mark it as irank 1
    ------------------------------------------------------------------
    DECLARE @srch sysname = N''
    SELECT @srch = CASE WHEN @srch = N'' THEN line ELSE @srch + N' ' + line END
    FROM @mix
    ORDER BY ln ASC

    IF @srch <> N''
        UPDATE @comb SET irank = 1 WHERE line = @srch

    -- final cleanup: remove any stray water-body-type words
    DELETE FROM @comb
    WHERE line IN (
          N'arm', N'creek', N'lake', N'stream', N'channel', N'pond', N'marsh'
        , N'backwater', N'canal', N'estuary', N'shore', N'drain', N'ditch'
        , N'wetland', N'reservoir', N'sea'
    )

    DELETE FROM @comb
    WHERE line IN (
          N'bras', N'ruisseau', N'lac', N'étang', N'marais', N'eau stagnante'
        , N'estuaire', N'rivage', N'fosse', N'réservoir', N'mer'
    )

    -- final dedupe again after all staged inserts
    DELETE x
    FROM (
        SELECT id,
               ROW_NUMBER() OVER (PARTITION BY line ORDER BY irank, id) AS rn
        FROM @comb
    ) x
    WHERE x.rn > 1

    RETURN
END
GO
-------------------------------------------------------------------------------------------------------
-- SELECT * FROM dbo.ProduceSearchVariant( ' Lake St. Francis ' )
-- SELECT * FROM dbo.ProduceSearchVariant( ' MOSQUITO CREEK' )
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'SearchLakeList' AND xtype = 'TF')
    DROP function dbo.SearchLakeList
GO

IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'ProduceSearchVariant' AND xtype = 'TF')
    DROP function dbo.ProduceSearchVariant
GO
/*
	make all possible combinations of names with using english or french names of water body
	SELECT * FROM dbo.ProduceSearchVariant( ' Lake St. Francis ' ) order by irank ASC
    SELECT * FROM dbo.ProduceSearchVariant(  N'North Sigma River' ) order by irank ASC
*/
CREATE FUNCTION dbo.ProduceSearchVariant( @search sysname )
RETURNS @result TABLE (
      line  sysname NOT NULL
    , irank int     NOT NULL
)
WITH SCHEMABINDING
AS
BEGIN
    IF NULLIF(LTRIM(RTRIM(@search)), N'') IS NULL
        RETURN

    DECLARE @trim sysname = LTRIM(RTRIM(@search))

    -- make combinations
    DECLARE @comb TABLE (
          line  sysname NOT NULL
        , irank int     DEFAULT 0
        , id    int     NOT NULL IDENTITY(1,1)
    )

    INSERT INTO @comb (line, irank)
        SELECT line, irank
        FROM dbo.ProduceWBVariant(@trim)

    IF EXISTS (SELECT 1 FROM @comb WHERE RIGHT(line, 1) = N'!')
        INSERT INTO @result (line, irank)
            SELECT REPLACE(@trim, N'!', N''), 1

    INSERT INTO @result (line, irank)
        VALUES (@trim, 0)

    ------------------------------------------------------------------
    -- prefix each @comb row with known modifiers, but stage first
    ------------------------------------------------------------------
    DECLARE @mods TABLE (val sysname NOT NULL PRIMARY KEY)
    INSERT INTO @mods (val)
    VALUES
          (N'Big'), (N'Small'), (N'Little')
        , (N'Left'), (N'La gauche')
        , (N'Right'), (N'Droite')
        , (N'Upper'), (N'Lower')
        , (N'North'), (N'Nord')
        , (N'South'), (N'Sud')
        , (N'West'), (N'Ouest')
        , (N'East'), (N'est')

    DECLARE @pref TABLE (line sysname NOT NULL, irank int NOT NULL)
    INSERT INTO @pref (line, irank)
        SELECT m.val + N' ' + c.line, c.irank + 1
        FROM @comb c
        CROSS JOIN @mods m
        WHERE c.line NOT LIKE (m.val + N' %')

    INSERT INTO @comb (line, irank)
        SELECT p.line, p.irank
        FROM @pref p
        WHERE NOT EXISTS (SELECT 1 FROM @comb c WHERE c.line = p.line)

    DECLARE @bodytype int = dbo.GetWaterType(@trim)
    DECLARE @body_en sysname = dbo.GetValidPart(@trim)
    DECLARE @body_fr sysname

    SELECT TOP 1 @body_fr = fr
    FROM dbo.water_body
    WHERE en = @body_en

    -- add all combinations of water body (historical behavior)
    IF @bodytype IS NOT NULL
    BEGIN
        DECLARE @prepare TABLE ( line sysname NOT NULL, irank int NOT NULL )

        ;WITH cte (val) AS
        (
            SELECT en FROM dbo.water_body WHERE locType = @bodytype
            UNION
            SELECT fr FROM dbo.water_body WHERE locType = @bodytype
        )
        INSERT INTO @prepare (line, irank)
            SELECT val + N' ' + c.line, c.irank
            FROM @comb c CROSS JOIN cte
            UNION
            SELECT c.line + N' ' + val, c.irank
            FROM @comb c CROSS JOIN cte

        INSERT INTO @result (line, irank)
            SELECT p.line, MIN(p.irank)
            FROM @prepare p
            WHERE NOT EXISTS (SELECT 1 FROM @result r WHERE r.line = p.line)
            GROUP BY p.line
    END
    ELSE
    BEGIN
        INSERT INTO @result (line, irank)
            SELECT DISTINCT c.line, 1
            FROM @comb c
            WHERE NOT EXISTS (SELECT 1 FROM @result r WHERE r.line = c.line)
    END

    ------------------------------------------------------------------
    -- targeted repair pass for the four known edge cases
    ------------------------------------------------------------------
    IF @body_en IS NOT NULL
    BEGIN
        DECLARE @core_alt sysname = NULL
        DECLARE @core_apos sysname = NULL
        DECLARE @core_unq sysname = NULL
        DECLARE @body_repair TABLE (line sysname NOT NULL, irank int NOT NULL)

        -- 1) St. <-> Santa repair, add canonical English-suffix form
        IF @trim LIKE N'%St.%' OR @trim LIKE N'%Santa%'
        BEGIN
            SELECT TOP 1 @core_alt =
                CASE
                    WHEN line LIKE N'%St.%'   THEN REPLACE(line, N'St.', N'Santa')
                    WHEN line LIKE N'%Santa%' THEN REPLACE(line, N'Santa', N'St.')
                    ELSE NULL
                END
            FROM dbo.ProduceWBVariant(@trim)
            WHERE line LIKE N'%St.%' OR line LIKE N'%Santa%'
            ORDER BY LEN(line) DESC, irank ASC

            IF NULLIF(@core_alt, N'') IS NOT NULL
            BEGIN
                INSERT INTO @body_repair (line, irank)
                VALUES (@core_alt + N' ' + @body_en, 1)
            END
        END

        -- 2) Apostrophe-s repair, add canonical French-prefix form
        IF @trim LIKE N'%''s%' OR @trim LIKE N'%''S%'
        BEGIN
            SELECT TOP 1 @core_apos = REPLACE(line, N'''s', N's')
            FROM dbo.ProduceWBVariant(@trim)
            WHERE line LIKE N'%''s%' OR line LIKE N'%''S%'
            ORDER BY LEN(line) DESC, irank ASC

            IF NULLIF(@core_apos, N'') IS NOT NULL AND @body_fr IS NOT NULL
            BEGIN
                INSERT INTO @body_repair (line, irank)
                VALUES (@body_fr + N' ' + @core_apos, 1)
            END
        END

        -- 3) Matching quote repair, add canonical English-suffix unquoted form
        IF LEFT(@trim, 1) IN (N'"', N'''')
        BEGIN
            SELECT TOP 1 @core_unq =
                CASE
                    WHEN LEN(line) >= 2
                     AND ((LEFT(line,1) = N'"' AND RIGHT(line,1) = N'"')
                       OR (LEFT(line,1) = N'''' AND RIGHT(line,1) = N''''))
                    THEN SUBSTRING(line, 2, LEN(line) - 2)
                    ELSE NULL
                END
            FROM dbo.ProduceWBVariant(@trim)
            WHERE LEN(line) >= 2
              AND ((LEFT(line,1) = N'"' AND RIGHT(line,1) = N'"')
                OR (LEFT(line,1) = N'''' AND RIGHT(line,1) = N''''))
            ORDER BY LEN(line) ASC, irank ASC

            IF NULLIF(@core_unq, N'') IS NOT NULL
            BEGIN
                INSERT INTO @body_repair (line, irank)
                VALUES (@core_unq + N' ' + @body_en, 1)
            END
        END

        INSERT INTO @result (line, irank)
            SELECT br.line, br.irank
            FROM @body_repair br
            WHERE NOT EXISTS (SELECT 1 FROM @result r WHERE r.line = br.line)
    END

    DELETE x
    FROM (
        SELECT line,
               ROW_NUMBER() OVER (PARTITION BY line ORDER BY irank, line) AS rn
        FROM @result
    ) x
    WHERE x.rn > 1

    RETURN
END
GO
-------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'SearchLakeList' AND xtype = 'TF')
    DROP function dbo.SearchLakeList
GO

-- select * from dbo.SearchLakeList( 'Tim Lake' )
-- select * from dbo.SearchLakeList( '0c5210db849c20c357f421ff96a2047b' )
CREATE FUNCTION dbo.SearchLakeList( @search sysname )
  RETURNS @rst TABLE ( num int NOT NULL identity primary key, lake_name nvarchar(64), irank int, alt_name nvarchar(64), lake_id uniqueidentifier, locType int
                     , country char(2), state char(2), county nvarchar(64)
                     , source_name nvarchar(64) , mouth_name nvarchar(64), [description] nvarchar(1024)
                     , source_lat float, source_lon float, source uniqueidentifier, mouth uniqueidentifier
                     , zone int, isWell bit, isFish bit, source_state char(2), mouth_state char(2)
                     , source_country char(2), mouth_country char(2), mouth_lat float, mouth_lon float
                     , source_loc nvarchar(2048), mouth_loc nvarchar(2048), CGNDB varchar(32), CGNDM varchar(32))
    AS
begin
    set @search = dbo.NormalizeSearch( @search ) -- remove garbige symbols from search string

    declare  @resultid TABLE ( lake_id uniqueidentifier not null, irank int )

	declare @comb TABLE( line sysname, irank int ); 
	INSERT INTO @comb SELECT line, irank FROM dbo.ProduceSearchVariant( @search )

	IF TRY_CONVERT(UNIQUEIDENTIFIER, dbo.fn_CvtHexToGuid( @search )) IS NOT NULL
		SET @search = dbo.fn_CvtHexToGuid( @search )

	-- a GUID matches the lake's own id OR its secondary_id (edited under GUID on Editor/LakeEditor.aspx)
	IF TRY_CONVERT(UNIQUEIDENTIFIER, @search ) IS NOT NULL
        insert into @resultid (lake_id, irank)
            SELECT @search, 0
            UNION
            SELECT lake_id, 0 FROM dbo.lake WHERE secondary_id = TRY_CONVERT(UNIQUEIDENTIFIER, @search)

    IF NOT EXISTS (SELECT * FROM @resultid)    
    BEGIN
        insert into @resultid (lake_id, irank)
           select DISTINCT lake_id, 0 from dbo.lake l where @search IN (CGNDB, CGNDM, state_id)

        IF NOT EXISTS (SELECT * FROM @resultid)    
        BEGIN
            insert into @resultid (lake_id, irank)
               select lake_id, irank from dbo.lake l WITH (INDEX (idx_Lake_alt_name)) JOIN @comb c ON c.line = alt_name

            insert into @resultid (lake_id, irank)
               select lake_id, irank from dbo.lake l WITH (INDEX (idx_Lake_name)) JOIN @comb c ON c.line = lake_name  

            insert into @resultid (lake_id, irank)
               select lake_id, irank from dbo.lake l WITH (INDEX (idx_Lake_french_name)) JOIN @comb c ON c.line = french_name

            insert into @resultid (lake_id, irank)
               select lake_id, irank from dbo.lake l WITH (INDEX (idx_Lake_native)) JOIN @comb c ON c.line = [native] 

            IF NOT EXISTS (SELECT * FROM @resultid)    
            BEGIN
                insert into @resultid (lake_id, irank)
                   select DISTINCT lake_id, 3 from dbo.lake l where lake_name like N'%' + @search + N'%'

                insert into @resultid (lake_id, irank)
                   select DISTINCT lake_id, 3 from dbo.lake l where alt_name like N'%' + @search + N'%' AND alt_name IS NOT NULL
            END
        END
    END
    delete x from (  select lake_id, rn=row_number() over (partition by lake_id order by irank)  from @resultid) x where rn > 1;

    INSERT INTO @rst SELECT lake_name, irank, alt_name, l.lake_id, locType
        , country, state, county, source_name, mouth_name
        , CASE WHEN county IS NULL THEN state ELSE county END AS [description]
        , lat, lon, null, null, zone, isWell, isFish
        , source_state, mouth_state, source_country, mouth_country
        , mouth_lat, mouth_lon, source_loc, mouth_loc, CGNDB, CGNDM
        FROM vw_lake l JOIN @resultid r ON  r.lake_id = l.lake_id
   RETURN
end
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'SearchFishList' AND xtype = 'TF')
    DROP function dbo.SearchFishList
GO

IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'FishSearchVariant' AND xtype = 'TF')
    DROP function dbo.FishSearchVariant
GO
/*
	make all possible combinations of names
	SELECT * FROM dbo.FishSearchVariant( 'Sucker, Longnose' ) order by irank ASC
	SELECT * FROM dbo.FishSearchVariant( 'Salmon' ) order by irank ASC
    SELECT * FROM dbo.FishSearchVariant( 'Northern Pike' ) order by irank ASC
*/
CREATE FUNCTION dbo.FishSearchVariant( @search nvarchar(255) )
RETURNS @result TABLE ( line sysname NOT NULL PRIMARY KEY, irank int ) 
WITH SCHEMABINDING
AS
BEGIN
	IF NULLIF(@search, '') IS NULL
		RETURN

    SET @search = REPLACE( @search, N',', N' ');
    SET @search = REPLACE( @search, N'  ', N' ');

    IF EXISTS (SELECT 1 FROM dbo.fish WHERE fish_name = @search)
    BEGIN
    	INSERT INTO @result SELECT fish_name, 0 FROM dbo.fish WHERE fish_name = @search
        RETURN
    END	
    IF EXISTS (SELECT 1 FROM dbo.fish WHERE fish_latin = @search)
    BEGIN
    	INSERT INTO @result SELECT fish_name, 0 FROM dbo.fish WHERE fish_name = @search
        RETURN
    END	

    DECLARE @mix   TABLE ( line sysname, ln int IDENTITY(1,1) )

    INSERT INTO @mix (line) 
        SELECT RTRIM(LTRIM([value])) AS name FROM STRING_SPLIT(@search,' ') WHERE NULLIF([value], '') IS NOT NULL

    UPDATE @mix SET line = LEFT(line, LEN(line)-1) WHERE RIGHT(line, 1) = ','  -- remove comma symbol
    
	DECLARE @cnt int = (SELECT MAX(ln) FROM @mix)

	-- make combinations
	DECLARE @comb TABLE ( line sysname NOT NULL, irank int DEFAULT 0, id int not null identity(1,1)) 

    INSERT INTO @comb  SELECT line, @cnt + 1 FROM @mix

	IF @cnt = 2
    BEGIN
		INSERT INTO @comb  SELECT m1.line + ' ' + m2.line as line, 2 FROM @mix m1, @mix m2 WHERE m1.line <> m2.line
        -- set comma after first word
		INSERT INTO @comb  SELECT m1.line + ', ' + m2.line as line, 2 FROM @mix m1, @mix m2 WHERE m1.line <> m2.line
    END ELSE
	IF @cnt > 2
    BEGIN
	    INSERT INTO @comb
		    SELECT m1.line + ' ' + m2.line + ' ' + m3.line as line, 2 FROM @mix m1, @mix m2 , @mix m3
			    WHERE m1.line <> m2.line AND m1.line <> m3.line AND m2.line <> m3.line

	    INSERT INTO @comb
		    SELECT m1.line + ', ' + m2.line + ' ' + m3.line as line, 2 FROM @mix m1, @mix m2 , @mix m3
			    WHERE m1.line <> m2.line AND m1.line <> m3.line AND m2.line <> m3.line
	    INSERT INTO @comb
		    SELECT m1.line + ' ' + m2.line as line, 3 FROM @mix m1, @mix m2 , @mix m3
			    WHERE m1.line <> m2.line AND m1.line <> m3.line AND m2.line <> m3.line
            UNION 
		    SELECT m2.line + ' ' + m3.line as line, 3 FROM @mix m1, @mix m2 , @mix m3
			    WHERE m1.line <> m2.line AND m1.line <> m3.line AND m2.line <> m3.line
            UNION 
		    SELECT m1.line + ', ' + m2.line as line, 3 FROM @mix m1, @mix m2 , @mix m3
			    WHERE m1.line <> m2.line AND m1.line <> m3.line AND m2.line <> m3.line
            UNION 
		    SELECT m2.line + ', ' + m3.line as line, 3 FROM @mix m1, @mix m2 , @mix m3
			    WHERE m1.line <> m2.line AND m1.line <> m3.line AND m2.line <> m3.line
    END
	ELSE 
		INSERT INTO @comb select line, 1 FROM @mix

    -- delete duplicats
    delete x from (  select line, rn=row_number() over (partition by line order by irank ASC)  from @comb) x where rn > 1;

	INSERT INTO @result SELECT @search, 0 WHERE NOT EXISTS (SELECT line FROM @result r WHERE r.line = @search)

    INSERT INTO @result SELECT DISTINCT line, irank FROM @comb c WHERE NOT EXISTS (SELECT line FROM @result r WHERE r.line = c.line)

	RETURN
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'SearchFishList' AND xtype = 'TF')
    DROP function dbo.SearchFishList
GO

-- search fish by any alternative name
-- select * from dbo.SearchFishList('rosefish ')    -- Bluegill
-- select * from dbo.SearchFishList('Northern Pike ')    -- Bluegill
CREATE FUNCTION dbo.SearchFishList( @search varchar(64) )
  RETURNS @rst TABLE ( num int identity, fish_name nvarchar(64), name nvarchar(64), fish_latin varchar(64), fish_id uniqueidentifier, irank int )
    AS
begin
    declare @origin varchar(64) = @search
    set @search = dbo.NormalizeSearch( @search ) -- remove garbige symbols from search string

    -- single result then return it
    if( 1 = (select count(*) from fish where fish_name LIKE @search OR fish_latin LIKE @search ) )
    begin
      insert into @rst select fish_name, fish_name, fish_latin, fish_id, 0 from fish  
        where @search = fish_name or @search = fish_latin OR @origin = fish_name or @origin = fish_latin
      update f set f.name = o.name from @rst f join vFishOK o on (f.fish_id=o.fish_id)
      RETURN
    end

    declare  @resultid TABLE ( fish_id uniqueidentifier not null primary key, irank int not null )
	declare @comb TABLE( line sysname, irank int not null); 
	INSERT INTO @comb SELECT DISTINCT line, 1 FROM dbo.FishSearchVariant( @search )

    delete x from (  select line, rn=row_number() over (partition by line order by irank)  from @comb) x where rn > 1;

    MERGE INTO @comb AS t
        USING (select @origin, 0) AS s(line, irank)  ON t.line = s.line
    WHEN MATCHED THEN 
        UPDATE SET irank = 0
    WHEN NOT MATCHED BY TARGET THEN  
        INSERT (line, irank) VALUES ( @origin, 0);

    insert into @resultid (fish_id, irank)
        select DISTINCT fish_id, c.irank from dbo.fish JOIN @comb c ON line like fish_name
            AND NOT EXISTS (SELECT * FROm @resultid t WHERE t.fish_id = fish_id)

    insert into @resultid (fish_id, irank)
		SELECT f.fish_id, MIN(c.irank + 1) AS RankValue FROM dbo.fish f
			CROSS APPLY STRING_SPLIT(f.alt_name, ';') x
			JOIN @comb c ON c.line LIKE x.value
		WHERE NOT EXISTS ( SELECT 1  FROM @resultid t WHERE t.fish_id = f.fish_id)
		GROUP BY f.fish_id;

    insert into @resultid (fish_id, irank)
        SELECT fish_id, irank FROM
        (
            SELECT fish_id, MIN(irank) AS irank FROM
            (
                SELECT DISTINCT fish_id, c.irank + 2 AS irank from dbo.fish JOIN @comb c ON fish_name like ('%' + line + '%')
            )x  GROUP BY fish_id
        )z WHERE NOT EXISTS (SELECT * FROM @resultid t WHERE t.fish_id = z.fish_id)

    insert into @rst select fish_name, fish_name, fish_latin, f.fish_id , irank
        from fish f JOIN @resultid r ON r.fish_id = f.fish_id
   RETURN
end
GO
--------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_fish_species_list_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_fish_species_list_json
GO
-- The Editor/FishList.aspx species grid (2026-12-19): dbo.fn_get_fish_list_type(@fish_type) -- NULL or 0 = every
-- species, else species whose fish_type holds the @fish_type bits -- in name order, with has_image (the species has
-- a picture in dbo.fish_image, the admin's "º" mark). Always an object with an array, never NULL.
--   {"items":[{"num":1,"fish_name":"...","fish_latin":"...","fish_id":"...","has_image":true}]}
-- Called by: docapi GET /api/v1/fish/list (JdbcFishQueryRepository.speciesList).
--   SELECT dbo.fn_fish_species_list_json(1)
CREATE FUNCTION dbo.fn_fish_species_list_json( @fish_type int )
RETURNS nvarchar(max)
AS
BEGIN
    DECLARE @items nvarchar(max) =
    (
        SELECT t.num, t.fish_name, t.fish_latin, t.fish_id
             , CAST(CASE WHEN EXISTS (SELECT 1 FROM dbo.fish_image i WHERE i.fish_id = t.fish_id) THEN 1 ELSE 0 END AS bit) AS has_image
          FROM dbo.fn_get_fish_list_type(@fish_type) t
         ORDER BY t.num
           FOR JSON PATH, INCLUDE_NULL_VALUES
    );
    RETURN N'{"items":' + ISNULL(@items, N'[]') + N'}';
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_fish_species_search_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_fish_species_search_json
GO
-- The Editor/FishList.aspx search box (2026-12-19): dbo.SearchFishList(@search) -- name, Latin name and alt_name
-- synonyms -- best match first, with has_image. Same item keys as dbo.fn_fish_species_list_json.
-- Called by: docapi GET /api/v1/fish/list/search (JdbcFishQueryRepository.speciesSearch).
--   SELECT dbo.fn_fish_species_search_json('pike')
CREATE FUNCTION dbo.fn_fish_species_search_json( @search varchar(64) )
RETURNS nvarchar(max)
AS
BEGIN
    DECLARE @items nvarchar(max) =
    (
        SELECT s.num, s.fish_name, s.fish_latin, s.fish_id
             , CAST(CASE WHEN EXISTS (SELECT 1 FROM dbo.fish_image i WHERE i.fish_id = s.fish_id) THEN 1 ELSE 0 END AS bit) AS has_image
          FROM dbo.SearchFishList(@search) s
         ORDER BY s.irank ASC, s.num ASC
           FOR JSON PATH, INCLUDE_NULL_VALUES
    );
    RETURN N'{"items":' + ISNULL(@items, N'[]') + N'}';
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_only_river_list' AND xtype = 'IF')
    DROP function dbo.fn_only_river_list
GO

--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_Parser' AND xtype = 'IF')
    DROP function dbo.fn_Parser
GO

-- Split a comma-separated list into (Id, Item) rows, each item trimmed.
-- Used by dbo.fn_first_item (immediately below), which is why it must be created first.
-- NOTE: like GetDatePeriod / fn_get_float_as_string, this has always existed on the live
-- database but was missing from the schema scripts, so fn_first_item could never run in a
-- freshly built database. Definition taken verbatim from production.
CREATE FUNCTION [dbo].[fn_Parser]( @String NVARCHAR(4000))
RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
(
    WITH Split( stpos, endpos )
    AS(
        SELECT 0          AS stpos, CHARINDEX(',', @String)              AS endpos
        UNION ALL
        SELECT endpos + 1 AS stpos, CHARINDEX(',', @String, endpos + 1 ) AS endpos
          FROM Split
          WHERE endpos > 0
    )
    SELECT ROW_NUMBER() OVER (ORDER BY (SELECT 1)) AS Id,
           LTRIM(RTRIM(SUBSTRING( @String, stpos, COALESCE(NULLIF(endpos, 0), LEN(@String) + 1) - stpos))) AS Item
      FROM Split
)
GO

--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_first_item' AND xtype = 'FN')
    DROP function dbo.fn_first_item
GO

-- return first item from list if it's a list or value as is
create FUNCTION dbo.fn_first_item( @list NVARCHAR(max))
RETURNS nvarchar(128)
--WITH SCHEMABINDING
AS
BEGIN
  DECLARE @result nvarchar(128) = ( SELECT TOP 1 item FROM dbo.fn_Parser(@list) );
  RETURN @result
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_river_list')
    DROP function dbo.fn_river_list
GO
/*
    Display list of rivers
    Used in FishTracker.Resources.Water.LoadRiver
-- DROP  FUNCTION dbo.fn_river_list
-- used in RiverList
-- SELECT * FROM dbo.fn_river_list( 'ON', 'CA', 2, N'R', 0, 1, 0)    ORDER BY lake_name ASC
-- SELECT * FROM dbo.fn_river_list( 'ON', 'CA', 2, N'$', 0, 0, 0) ORDER BY num ASC
-- SELECT * FROM dbo.fn_river_list( 'ON', 'CA', '2', N'E', 0, 0 ) ORDER BY lake_name ASC
     SELECT DISTINCT LEFT(lake_name, 1) FROM dbo.fn_river_list( 'ON', 'CA', 2, '$', 1, 0, 0) ORDER BY 1 ASC
     SELECT DISTINCT symbol FROM dbo.fn_river_list('ON', 'CA', 1, '$', 0, 0, 1)
-- SELECT * FROM lake where lake_name = 'Grand River'
-- SELECT * FROM lake where lake_name = 'Seguin River'
*/
CREATE FUNCTION dbo.fn_river_list( @state char(2), @country char(2), @river int, @section nchar, @monitor bit, @fish bit, @page int = 0 )
RETURNS TABLE
WITH SCHEMABINDING
RETURN
    -- 2026-12-17: pick the page's ids from dbo.lake + dbo.Tributaries first, then read dbo.vw_lake for those 25 only.
    -- It filtered the whole view (every lake, both Tributaries joins, the location functions) and numbered the rows
    -- ORDER BY (SELECT 1), so a page could repeat or skip rows; rows are numbered by name now. Same rows, same
    -- columns; itg = the total. A lake is in the view only with both its source (16) and mouth (32) rows, and is in
    -- @state when either of them is. Tests: unit_test@WaterList.sql TEST 8-9, unit_test@LakeCgndm.sql TEST 3.
    WITH ids AS
    (
        SELECT l.lake_id, l.lake_name
          FROM dbo.lake l
         WHERE l.locType = @river
           AND (   ISNULL(l.isFish, 0) = (CASE WHEN @fish = 1 THEN 1 ELSE 0 END)
                OR (@fish = 0 AND ISNULL(l.noFish, 0) = 1) )
           AND ISNULL(l.isWell, 0) = (CASE WHEN @monitor = 1 THEN 1 ELSE 0 END)
           AND (   l.symbol IN ('0','1','2','3','4','5','6','7','8','9')
                OR l.symbol = UPPER(@section)
                OR @section = '$' )
           AND EXISTS ( SELECT 1 FROM dbo.Tributaries s WHERE s.main_lake_id = l.lake_id AND s.side = 16 )
           AND EXISTS ( SELECT 1 FROM dbo.Tributaries m WHERE m.main_lake_id = l.lake_id AND m.side = 32 )
           AND EXISTS ( SELECT 1 FROM dbo.Tributaries t WHERE t.main_lake_id = l.lake_id AND t.side IN (16, 32) AND t.state = @state )
    ), numbered AS
    (
        SELECT lake_id, ROW_NUMBER() OVER (ORDER BY lake_name, lake_id) AS num, COUNT(*) OVER () AS cnt
          FROM ids
    ), pg AS
    (
        SELECT lake_id, num, cnt
          FROM numbered
         ORDER BY num ASC OFFSET @page * 25 ROWS FETCH NEXT 25 ROWS ONLY
    )
    SELECT p.num, l.lat, l.lon, l.lake_name, l.alt_Name, l.county, l.lake_id, l.state, l.country
         , left(COALESCE(l.source_loc, l.mouth_loc), 32) AS [description], l.zone
         , l.IsFish, l.isWell, l.source_name, l.mouth_name, l.source_lat, l.source_lon, l.mouth_lat, l.mouth_lon
         , l.source_loc, l.mouth_loc, l.CGNDB, l.CGNDM, COALESCE(l.source_loc, l.mouth_loc, l.CGNDB, l.CGNDM) AS guidloc
         , p.cnt AS itg, l.symbol AS sym, l.noFish, l.reviewed
      FROM pg p
      JOIN dbo.vw_lake l ON l.lake_id = p.lake_id
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_river_sym')
    DROP function dbo.fn_river_sym
GO
/*
    Display list of rivers
    Used in FishTracker.Resources.Water.LoadRiver
-- DROP  FUNCTION dbo.fn_river_list
-- used in RiverList
-- SELECT * FROM dbo.fn_river_list( 'ON', 'CA', 1, N'A', 0, 0, 2) ORDER BY lake_name ASC
-- SELECT * FROM dbo.fn_river_list( 'ON', 'CA', 2, N'$', 0, 0, 0) ORDER BY num ASC
-- SELECT * FROM dbo.fn_river_list( 'ON', 'CA', '2', N'E', 0, 0 ) ORDER BY lake_name ASC
   SELECT DISTINCT symbol FROM dbo.fn_river_sym('ON', 'CA', 1, '$', 0, 0)
-- SELECT * FROM lake where lake_name = 'Grand River'
*/
CREATE FUNCTION dbo.fn_river_sym( @state char(2), @country char(2), @river int, @section nchar, @monitor bit, @fish bit )
RETURNS TABLE
WITH SCHEMABINDING
RETURN
    -- 2026-12-17: dbo.lake + dbo.Tributaries instead of the whole dbo.vw_lake (same rows: a lake is in the view with
    -- both its source and mouth rows, in @state when either is). Test: unit_test@WaterList.sql TEST 1, TEST 9.
    SELECT l.symbol
      FROM dbo.lake l
     WHERE l.locType = @river
       AND ISNULL(l.isFish, 0) = (CASE WHEN @fish    = 1 THEN 1 ELSE 0 END)
       AND ISNULL(l.isWell, 0) = (CASE WHEN @monitor = 1 THEN 1 ELSE 0 END)
       AND (   l.symbol IN ('0','1','2','3','4','5','6','7','8','9')
            OR l.symbol = UPPER(@section)
            OR @section = '$' )
       AND EXISTS ( SELECT 1 FROM dbo.Tributaries s WHERE s.main_lake_id = l.lake_id AND s.side = 16 )
       AND EXISTS ( SELECT 1 FROM dbo.Tributaries m WHERE m.main_lake_id = l.lake_id AND m.side = 32 )
       AND EXISTS ( SELECT 1 FROM dbo.Tributaries t WHERE t.main_lake_id = l.lake_id AND t.side IN (16, 32) AND t.state = @state )

GO
--------------------------------------------------------------------------------------------------------------------------------------------------
-- Water list for Editor/WindshieldListCA.aspx, served by docapi (2026-12-17): the page no longer reads SQL Server;
-- it calls GET /api/v1/river/list* through cproxy, and docapi (WaterListController -> JdbcWaterListQueryRepository,
-- behind CachingWaterListQueryRepository) calls these functions only on a cache miss. Each wraps the object the
-- page used to query, so the rows are the same: no second copy of the list logic. Tests: unit_test@WaterList.sql.
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_water_list_letters_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_water_list_letters_json
GO
-- The A-Z bar: distinct first letters (dbo.lake.symbol) of the unfished, unmonitored water bodies of one type in a
-- state, as dbo.fn_river_sym(@state, @country, @locType, '$', 0, 0) returns them. Sorted. Always an array.
--   {"letters":["A","B",...]}
-- Called by: docapi GET /api/v1/river/list/letters (JdbcWaterListQueryRepository.letters).
--   SELECT dbo.fn_water_list_letters_json('CA', 'ON', 1)
CREATE FUNCTION dbo.fn_water_list_letters_json( @country char(2), @state char(2), @locType int )
RETURNS nvarchar(max)
WITH INLINE = OFF  -- inlined into the caller it took 25 s on production; on its own < 1 s
AS
BEGIN
    DECLARE @letters nvarchar(max) =
    (
        SELECT STRING_AGG(CAST(N'"' + STRING_ESCAPE(s.symbol, 'json') + N'"' AS nvarchar(max)), N',') WITHIN GROUP (ORDER BY s.symbol)
          FROM ( SELECT DISTINCT symbol FROM dbo.fn_river_sym(@state, @country, @locType, N'$', 0, 0) WHERE symbol IS NOT NULL ) s
    );
    RETURN N'{"letters":[' + ISNULL(@letters, N'') + N']}';
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_water_list_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_water_list_json
GO
-- One grid page: the rows of dbo.fn_river_list(@state, @country, @locType, @letter, 0, 0, @page) -- unfished,
-- unmonitored water bodies of one type in a state whose name starts with @letter ('$' = every letter; digits are
-- always included), 25 rows per page -- with the columns the page shows. Always an array, [] past the last row.
--   {"items":[{"num":1,"lake_name":"...","alt_name":null,"source_name":null,"mouth_name":"...","lake_id":"...",
--              "isFish":false,"isWell":false,"source_lat":45.5,"source_lon":-75.2,"mouth_lat":...,"mouth_lon":...,
--              "country":"CA","state":"ON","CGNDB":"...","CGNDM":null,"source_loc":"...","mouth_loc":"..."}]}
-- Called by: docapi GET /api/v1/river/list (JdbcWaterListQueryRepository.page).
--   SELECT dbo.fn_water_list_json('CA', 'ON', 1, N'A', 1)
CREATE FUNCTION dbo.fn_water_list_json( @country char(2), @state char(2), @locType int, @letter nchar(1), @page int )
RETURNS nvarchar(max)
WITH INLINE = OFF  -- inlined into the caller it took 25 s on production; on its own < 1 s
AS
BEGIN
    DECLARE @items nvarchar(max) =
    (
        SELECT num, lake_name, alt_Name AS alt_name, source_name, mouth_name, lake_id, IsFish AS isFish, isWell
             , source_lat, source_lon, mouth_lat, mouth_lon, country, state, CGNDB, CGNDM, source_loc, mouth_loc
          FROM dbo.fn_river_list(@state, @country, @locType, @letter, 0, 0, @page)
         ORDER BY num
           FOR JSON PATH, INCLUDE_NULL_VALUES
    );
    RETURN N'{"items":' + ISNULL(@items, N'[]') + N'}';
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_water_list_search_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_water_list_search_json
GO
-- The search box: dbo.SearchLakeList(@search) (name, alt name, French name, GUID, CGNDB/CGNDM/state id), best rank
-- first, numbered by name/country/state/position as the page did. Same item keys as dbo.fn_water_list_json.
-- Called by: docapi GET /api/v1/river/list/search (JdbcWaterListQueryRepository.search).
--   SELECT dbo.fn_water_list_search_json(N'Tim Lake')
CREATE FUNCTION dbo.fn_water_list_search_json( @search nvarchar(128) )
RETURNS nvarchar(max)
WITH INLINE = OFF  -- inlined into the caller it took 25 s on production; on its own < 1 s
AS
BEGIN
    DECLARE @items nvarchar(max) =
    (
        SELECT num, lake_name, alt_name, source_name, mouth_name, lake_id, isFish, isWell
             , source_lat, source_lon, mouth_lat, mouth_lon, country, state, CGNDB, CGNDM, source_loc, mouth_loc
          FROM ( SELECT ROW_NUMBER() OVER (ORDER BY lake_name, source_country, source_state, source_lat, source_lon) AS num
                      , irank, lake_name, alt_name, source_name, mouth_name, lake_id, isFish, isWell
                      , source_lat, source_lon, mouth_lat, mouth_lon, country, state, CGNDB, CGNDM, source_loc, mouth_loc
                   FROM dbo.SearchLakeList(@search) ) r
         ORDER BY irank ASC, num ASC
           FOR JSON PATH, INCLUDE_NULL_VALUES
    );
    RETURN N'{"items":' + ISNULL(@items, N'[]') + N'}';
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_water_list_near_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_water_list_near_json
GO
-- The "near" box: every water body whose source (else mouth) point lies within @radius_km of (@lat, @lon), nearest
-- first, with dist_km (haversine, earth radius 6371 km). Was an inline query on dbo.vw_lake in the page itself.
-- Same item keys as dbo.fn_water_list_json plus dist_km.
-- Speed (2026-12-17): the haversine over the whole of vw_lake took ~92 s on production (556K lakes), past cproxy's
-- 10 s. Candidates now come first from dbo.Tributaries through IDX_Tributaries_XY: a source (side 16) or mouth
-- (side 32) point inside the bounding box of the circle (degrees widened a little: 111 km per degree is under the
-- true value). Every point within the radius is inside that box, so the result is the same set.
-- Called by: docapi GET /api/v1/river/list/near (JdbcWaterListQueryRepository.near).
--   SELECT dbo.fn_water_list_near_json(52.6451, -90.3665, 20)
CREATE FUNCTION dbo.fn_water_list_near_json( @lat float, @lon float, @radius_km float )
RETURNS nvarchar(max)
WITH INLINE = OFF  -- inlined into the caller it took 25 s on production; on its own < 1 s
AS
BEGIN
    DECLARE @dlat float = @radius_km / 111.0 + 0.01;
    DECLARE @coslat float = COS(RADIANS(@lat));
    DECLARE @dlon float = CASE WHEN @coslat < 0.01 THEN 360.0 ELSE @radius_km / (111.0 * @coslat) + 0.01 END;
    DECLARE @ids TABLE ( lake_id uniqueidentifier NOT NULL PRIMARY KEY );

    INSERT INTO @ids ( lake_id )
        SELECT DISTINCT t.main_lake_id
          FROM dbo.Tributaries t
         WHERE t.side IN (16, 32)
           AND t.lat BETWEEN @lat - @dlat AND @lat + @dlat
           AND t.lon BETWEEN @lon - @dlon AND @lon + @dlon
           AND t.main_lake_id IS NOT NULL;

    DECLARE @items nvarchar(max) =
    (
        SELECT ROW_NUMBER() OVER (ORDER BY dist_km ASC) AS num
             , lake_name, alt_name, source_name, mouth_name, lake_id, isFish, isWell
             , source_lat, source_lon, mouth_lat, mouth_lon, country, state, CGNDB, CGNDM, source_loc, mouth_loc, dist_km
          FROM ( SELECT v.lake_name, v.alt_name, v.source_name, v.mouth_name, v.lake_id, v.isFish, v.isWell
                      , v.source_Lat AS source_lat, v.source_Lon AS source_lon, v.mouth_Lat AS mouth_lat, v.mouth_Lon AS mouth_lon
                      , v.country, v.state, v.CGNDB, v.CGNDM, v.source_loc, v.mouth_loc
                      , 6371.0 * 2.0 * ASIN(SQRT(
                            POWER(SIN(RADIANS((COALESCE(v.source_Lat, v.mouth_Lat) - @lat) / 2.0)), 2) +
                            COS(RADIANS(@lat)) * COS(RADIANS(COALESCE(v.source_Lat, v.mouth_Lat))) *
                            POWER(SIN(RADIANS((COALESCE(v.source_Lon, v.mouth_Lon) - @lon) / 2.0)), 2)
                        )) AS dist_km
                   FROM dbo.vw_lake v
                   JOIN @ids c ON c.lake_id = v.lake_id
                  WHERE COALESCE(v.source_Lat, v.mouth_Lat) IS NOT NULL
                    AND COALESCE(v.source_Lon, v.mouth_Lon) IS NOT NULL ) z
         WHERE dist_km <= @radius_km
         ORDER BY dist_km ASC
           FOR JSON PATH, INCLUDE_NULL_VALUES
    );
    RETURN N'{"items":' + ISNULL(@items, N'[]') + N'}';
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_last_edited_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_lake_last_edited_json
GO
-- The water body edited last (dbo.lake.stamp, set by TR_UPD_Lakes): {"lake_id":"..."}; NULL when there is none.
-- Called by: docapi GET /api/v1/river/list/latest (JdbcWaterListQueryRepository.lastEdited) for the admin
-- "last lake" link on Editor/WindshieldListCA.aspx.
--   SELECT dbo.fn_lake_last_edited_json()
CREATE FUNCTION dbo.fn_lake_last_edited_json()
RETURNS nvarchar(max)
AS
BEGIN
    RETURN ( SELECT TOP 1 lake_id FROM dbo.lake ORDER BY stamp DESC FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES );
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_river_unfished_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_river_unfished_json
GO

-- Next un-processed water body of a given type in a state: no fish assigned (isFish = 0) and not
-- flagged No Fish (noFish = 0). Duplicates the frontend Resources/wbUnFish.aspx JSON endpoint used by
-- the add-fish tooling, now served natively by docapi's RiverController
-- (GET /api/v1/river/unfished) via TDbInterface JdbcRiverQueryRepository.
-- @country is ECHOED only (the original filters by @state, not country). @river is a locType value
-- (2 = river, the page default). "throwing" = comma-joined codes of the lakes flagged "Throw"
-- (Tributaries.side = 2) for the found water body -- each lake's CGNDB, or its CGNDM when it has no CGNDB --
-- '' when found with none, null when not found.
-- Returns ONE JSON object (keys always present; nulls when not found):
--   { "found":true, "country":"CA","state":"NL","river":2,
--     "lake_id":"...","lake_name":"...","mouth_name":"...","CGNDB":"...","CGNDM":"...","throwing":"ABCDE,FGHIJ" }
-- select dbo.fn_river_unfished_json('CA','NL',2)
CREATE FUNCTION dbo.fn_river_unfished_json( @country char(2), @state char(2), @river int )
RETURNS nvarchar(max)
AS
BEGIN
    DECLARE @lake_id uniqueidentifier, @lake_name nvarchar(256), @mouth_name nvarchar(256), @cgndb varchar(64), @cgndm varchar(64);

    SELECT TOP 1
           @lake_id    = lake_id,
           @lake_name  = lake_name,
           @mouth_name = mouth_name,
           @cgndb      = CGNDB,
           @cgndm      = CGNDM
      FROM dbo.vw_lake
     WHERE @state IN (source_state, mouth_state)
       AND locType = @river
       AND ISNULL(isFish, 0) = 0
       AND ISNULL(noFish, 0) = 0
     ORDER BY lake_name;

    DECLARE @throwing nvarchar(max) = NULL;
    IF @lake_id IS NOT NULL
    BEGIN
        SELECT @throwing = STRING_AGG(c.code, ',') WITHIN GROUP (ORDER BY v.lake_name)
          FROM dbo.Tributaries t
          JOIN dbo.Lake v ON v.lake_id = t.lake_id
         CROSS APPLY (SELECT COALESCE(NULLIF(LTRIM(RTRIM(v.CGNDB)), ''), NULLIF(LTRIM(RTRIM(v.CGNDM)), '')) AS code) c
         WHERE t.main_lake_id = @lake_id
           AND t.side = 2
           AND c.code IS NOT NULL;
        SET @throwing = ISNULL(@throwing, N'');
    END

    RETURN (
        SELECT
            CASE WHEN @lake_id IS NULL THEN CAST(0 AS bit) ELSE CAST(1 AS bit) END AS found,
            @country    AS country,
            @state      AS state,
            @river      AS river,
            @lake_id    AS lake_id,
            @lake_name  AS lake_name,
            @mouth_name AS mouth_name,
            @cgndb      AS [CGNDB],
            @cgndm      AS [CGNDM],
            @throwing   AS throwing
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_river_search_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_river_search_json
GO

-- Water-body lookup and ranking by any combination of: part of a name, either GUID, either CGNDB code,
-- the provincial/state id, the MLI of a linked WaterStation, a country/state and a type. Called by docapi's
-- RiverController (GET /api/v1/river/search) and McpToolCatalog (search_water_bodies) via
-- JdbcRiverQueryRepository.search.
--   @name     - substring of lake_name, alt_name or french_name (case follows the column collation)
--   @guid     - matches lake_id OR secondary_id
--   @cgndb    - matches CGNDB OR CGNDM
--   @state_id - matches state_id exactly (the province's/state's own id, e.g. a BC GNIS id)
--   @mli      - WaterStation.MLI; matches the lake that station is linked to (WaterStation.lakeId)
--   @country/@state - ISO-2 codes, case-insensitive. A water body matches when its source (Tributaries
--              side 16) OR its mouth (side 32) is there -- the rule of fn_fish_water_bodies_json, without
--              its "a CGNDB code means Canada" clause (US water bodies carry GNIS ids in CGNDB).
--   @loc_type - locType bitmask (1 lake, 2 river, 4 stream, 64 creek, ...); shares any bit. NULL/0 = any.
--              A filter only: a type alone is not a search.
--   @sort     - 'name' (default): exact name, then name prefix, then the rest, by lake_name.
--              'length_desc' / 'length_asc' (lake.length, km), 'area_desc' (lake.surface, km2),
--              'depth_desc' (lake.depth, m): these EXCLUDE water bodies whose value is NULL or 0. lake.length
--              is whole km, so equal km are ordered by the river centre line (Lake.line_m, metres;
--              a water body without one comes last among its equals). Unknown -> 'name'.
--              (line_m, not shapes: those live on MySQL envmap; its lengths reach Lake by script, gen_line_m.py.)
--   @offset   - rows skipped (NULL / < 0 -> 0); @limit is clamped to 1..200 (NULL -> 50).
-- Every supplied criterion must match (AND); NULL/blank criteria are ignored. At least one of name, guid,
-- cgndb, state_id, mli, country, state is needed, else total 0. The most selective supplied key drives the
-- lookup (guid, then CGNDB, then state id, then MLI, then name, then region), so only a name-only search
-- scans dbo.lake and a region-only one reads the Tributaries index IDX_Tributaries_region.
-- Returns {"total":n,"limit":l,"offset":o,"items":[{ "lakeId","secondaryId","lakeName","altName","frenchName",
--          "locType","CGNDB","CGNDM","stateId","country","state","length","lengthM","area","depth",
--          "mli":["02HC024", ...] }]}; total counts every match. length km, lengthM the centre line in metres
--          (NULL when there is none), area km2, depth m. country/state reported source-first (vw_lake).
-- select dbo.fn_river_search_json(N'Humber', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, 10)
-- select dbo.fn_river_search_json(NULL, NULL, 'FEFUL', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL)
-- select dbo.fn_river_search_json(NULL, NULL, NULL, '39325', NULL, NULL, NULL, NULL, NULL, NULL, NULL)
-- select dbo.fn_river_search_json(NULL, NULL, NULL, NULL, NULL, 'US', 'ME', 2, 'length_desc', 0, 5)
CREATE FUNCTION dbo.fn_river_search_json( @name nvarchar(64), @guid uniqueidentifier, @cgndb varchar(16)
                                        , @state_id varchar(32), @mli varchar(64)
                                        , @country varchar(8), @state varchar(8), @loc_type int
                                        , @sort varchar(16), @offset int, @limit int )
RETURNS nvarchar(max)
AS
BEGIN
    SET @name     = NULLIF(LTRIM(RTRIM(@name)), N'');
    SET @cgndb    = NULLIF(UPPER(LTRIM(RTRIM(@cgndb))), '');
    SET @state_id = NULLIF(LTRIM(RTRIM(@state_id)), '');
    SET @mli      = NULLIF(LTRIM(RTRIM(@mli)), '');
    SET @country  = NULLIF(UPPER(LTRIM(RTRIM(@country))), '');
    SET @state    = NULLIF(UPPER(LTRIM(RTRIM(@state))), '');
    SET @loc_type = NULLIF(@loc_type, 0);
    SET @sort     = LOWER(LTRIM(RTRIM(@sort)));
    SET @sort     = CASE WHEN @sort IN ('length_desc', 'length_asc', 'area_desc', 'depth_desc') THEN @sort ELSE 'name' END;
    SET @offset   = CASE WHEN @offset IS NULL OR @offset < 0 THEN 0 ELSE @offset END;
    SET @limit    = CASE WHEN @limit IS NULL THEN 50 WHEN @limit < 1 THEN 1 WHEN @limit > 200 THEN 200 ELSE @limit END;

    DECLARE @cand TABLE ( lake_id uniqueidentifier NOT NULL PRIMARY KEY );

    IF @guid IS NOT NULL
        INSERT INTO @cand SELECT lake_id FROM dbo.lake WHERE lake_id = @guid
                          UNION
                          SELECT lake_id FROM dbo.lake WHERE secondary_id = @guid;
    ELSE IF @cgndb IS NOT NULL
        INSERT INTO @cand SELECT lake_id FROM dbo.lake WHERE CGNDB = @cgndb
                          UNION
                          SELECT lake_id FROM dbo.lake WHERE CGNDM = @cgndb;
    ELSE IF @state_id IS NOT NULL
        INSERT INTO @cand SELECT lake_id FROM dbo.lake WHERE state_id = @state_id;
    ELSE IF @mli IS NOT NULL
        INSERT INTO @cand SELECT DISTINCT lakeId FROM dbo.WaterStation WHERE MLI = @mli AND lakeId IS NOT NULL;
    ELSE IF @name IS NOT NULL
        INSERT INTO @cand
            SELECT lake_id FROM dbo.lake
             WHERE CHARINDEX(@name, lake_name) > 0 OR CHARINDEX(@name, alt_name) > 0 OR CHARINDEX(@name, french_name) > 0;
    ELSE IF @state IS NOT NULL
        -- Region only: the type and the measure filter here already, so a ranking stores only the rows that can
        -- rank. A state seeks IDX_Tributaries_region; the country (when given too) is re-checked below.
        INSERT INTO @cand
            SELECT DISTINCT t.Main_Lake_id
              FROM dbo.Tributaries t JOIN dbo.lake l ON l.lake_id = t.Main_Lake_id
             WHERE t.side IN (16, 32) AND t.State = @state
               AND (@loc_type IS NULL OR (l.locType & @loc_type) <> 0)
               AND (@sort = 'name' OR CASE @sort WHEN 'area_desc' THEN l.surface WHEN 'depth_desc' THEN l.depth
                                                 ELSE l.length END > 0);
    ELSE IF @country IS NOT NULL
        INSERT INTO @cand
            SELECT DISTINCT t.Main_Lake_id
              FROM dbo.Tributaries t JOIN dbo.lake l ON l.lake_id = t.Main_Lake_id
             WHERE t.side IN (16, 32) AND t.Country = @country
               AND (@loc_type IS NULL OR (l.locType & @loc_type) <> 0)
               AND (@sort = 'name' OR CASE @sort WHEN 'area_desc' THEN l.surface WHEN 'depth_desc' THEN l.depth
                                                 ELSE l.length END > 0);

    -- k1/k2: the sort keys, ascending. 'name': k1 = name rank. Measure sorts: k1 = the measure (negated for
    -- *_desc), k2 = the centre line in metres (length sorts only) breaking equal whole km.
    DECLARE @hit TABLE ( lake_id uniqueidentifier NOT NULL PRIMARY KEY, k1 float NOT NULL, k2 float NOT NULL
                       , lake_name nvarchar(64) NOT NULL );

    INSERT INTO @hit
        SELECT l.lake_id
             , CASE @sort WHEN 'length_desc' THEN -l.length WHEN 'length_asc' THEN l.length
                          WHEN 'area_desc'   THEN -l.surface WHEN 'depth_desc' THEN -l.depth
                          ELSE CASE WHEN @name IS NULL OR l.lake_name = @name THEN 0
                                    WHEN LEFT(l.lake_name, LEN(@name)) = @name THEN 1 ELSE 2 END END
             , CASE @sort WHEN 'length_desc' THEN ISNULL(-l.line_m, 0)       -- equal whole km: the centre line
                          WHEN 'length_asc'  THEN ISNULL(l.line_m, 1e15) ELSE 0 END
             , l.lake_name
          FROM @cand c JOIN dbo.lake l ON l.lake_id = c.lake_id
         WHERE (@guid  IS NULL OR @guid IN (l.lake_id, l.secondary_id))
           AND (@cgndb IS NULL OR @cgndb IN (l.CGNDB, l.CGNDM))
           AND (@state_id IS NULL OR l.state_id = @state_id)
           AND (@mli   IS NULL OR EXISTS (SELECT 1 FROM dbo.WaterStation w WHERE w.MLI = @mli AND w.lakeId = l.lake_id))
           AND (@name  IS NULL OR CHARINDEX(@name, l.lake_name) > 0 OR CHARINDEX(@name, l.alt_name) > 0 OR CHARINDEX(@name, l.french_name) > 0)
           AND (@country IS NULL OR EXISTS (SELECT 1 FROM dbo.Tributaries t
                                             WHERE t.Main_Lake_id = l.lake_id AND t.side IN (16, 32) AND t.Country = @country))
           AND (@state   IS NULL OR EXISTS (SELECT 1 FROM dbo.Tributaries t
                                             WHERE t.Main_Lake_id = l.lake_id AND t.side IN (16, 32) AND t.State = @state))
           AND (@loc_type IS NULL OR (l.locType & @loc_type) <> 0)
           AND (@sort = 'name' OR CASE @sort WHEN 'area_desc' THEN l.surface WHEN 'depth_desc' THEN l.depth
                                             ELSE l.length END > 0);

    RETURN (
        SELECT (SELECT COUNT(*) FROM @hit) AS total
             , @limit  AS [limit]
             , @offset AS [offset]
             , JSON_QUERY(ISNULL((
                   SELECT l.lake_id         AS lakeId
                        , l.secondary_id    AS secondaryId
                        , l.lake_name       AS lakeName
                        , l.alt_name        AS altName
                        , l.french_name     AS frenchName
                        , l.locType         AS locType
                        , RTRIM(l.CGNDB)    AS [CGNDB]
                        , RTRIM(l.CGNDM)    AS [CGNDM]
                        , l.state_id        AS stateId
                        , v.country         AS country
                        , v.state           AS state
                        , l.length          AS length
                        , CAST(ROUND(l.line_m, 0) AS int) AS lengthM
                        , l.surface         AS area
                        , l.depth           AS depth
                        , JSON_QUERY(ISNULL((SELECT N'[' + STRING_AGG(N'"' + STRING_ESCAPE(w.MLI, 'json') + N'"', N',') WITHIN GROUP (ORDER BY w.MLI) + N']'
                                               FROM dbo.WaterStation w WHERE w.lakeId = l.lake_id), N'[]')) AS mli
                     FROM ( SELECT h.lake_id, h.k1, h.k2, h.lake_name FROM @hit h
                             ORDER BY h.k1, h.k2, h.lake_name, h.lake_id
                            OFFSET @offset ROWS FETCH NEXT @limit ROWS ONLY ) p
                     JOIN dbo.lake l ON l.lake_id = p.lake_id
                     OUTER APPLY (SELECT TOP 1 vl.country, vl.state FROM dbo.vw_lake vl WHERE vl.lake_id = p.lake_id) v
                    ORDER BY p.k1, p.k2, p.lake_name, p.lake_id
                   FOR JSON PATH, INCLUDE_NULL_VALUES
               ), N'[]')) AS items
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
    );
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_fish_water_bodies_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_fish_water_bodies_json
GO

-- The water bodies where one fish species is recorded, each counted ONCE. Called by docapi's MCP tool
-- find_water_bodies_by_fish (McpToolCatalog) via JdbcFishQueryRepository.waterBodies.
--   @fish_id         - the species (dbo.fish.fish_id); NULL -> empty result
--   @country/@state  - ISO-2 codes, case-insensitive; NULL/blank = any. A water body matches when its source
--                      (Tributaries side 16) OR its mouth (side 32) is there, read through the two unique
--                      (Main_Lake_id, side) indexes rather than vw_lake. For 'CA' a Canadian CGNDB / CGNDM key
--                      (5 letters) also counts; US water bodies keep numeric GNIS ids in CGNDB, so those do not.
--                      The country/state REPORTED per item stay source-first (vw_lake's precedence).
--   @loc_type        - locType bitmask (1 lake, 2 river, 4 stream, 8 pond, 64 creek, 8192 reservoir, ...);
--                      a water body matches when it shares any bit. NULL/0 = any type.
--   @min_probability - 0..100 (NULL -> 0). lake_fish's key is (lake_Id, fish_Id, probability), so a water
--                      body can hold several rows for one species; its probability here is the HIGHEST,
--                      and the minimum is applied to that.
--   @limit           - items returned, clamped to 1..200 (NULL -> 50). `total` always counts every match.
-- Returns {"total":n,"limit":l,"items":[{ "lakeId","lakeName","altName","frenchName","locType","CGNDB","CGNDM",
--          "country","state","probability" }]}, highest probability first, then by name.
-- select dbo.fn_fish_water_bodies_json('2CFFB500-3E59-4120-9460-055856E9AC5C', 'CA', 'ON', 2, NULL, 20)
CREATE FUNCTION dbo.fn_fish_water_bodies_json( @fish_id uniqueidentifier, @country varchar(8), @state varchar(8)
                                             , @loc_type int, @min_probability int, @limit int )
RETURNS nvarchar(max)
AS
BEGIN
    SET @country = NULLIF(UPPER(LTRIM(RTRIM(@country))), '');
    SET @state   = NULLIF(UPPER(LTRIM(RTRIM(@state))), '');
    SET @loc_type = NULLIF(@loc_type, 0);
    SET @min_probability = CASE WHEN @min_probability IS NULL OR @min_probability < 0 THEN 0
                                WHEN @min_probability > 100 THEN 100 ELSE @min_probability END;
    SET @limit = CASE WHEN @limit IS NULL THEN 50 WHEN @limit < 1 THEN 1 WHEN @limit > 200 THEN 200 ELSE @limit END;

    DECLARE @hit TABLE ( lake_id uniqueidentifier NOT NULL PRIMARY KEY, probability int NOT NULL
                       , country char(2) NULL, state char(2) NULL );

    IF @fish_id IS NOT NULL
        INSERT INTO @hit (lake_id, probability, country, state)
        SELECT f.lake_Id, f.probability, loc.country, loc.state
          FROM ( SELECT lake_Id, MAX(probability) AS probability
                   FROM dbo.lake_fish
                  WHERE fish_Id = @fish_id
                  GROUP BY lake_Id ) f
          JOIN dbo.lake l ON l.lake_id = f.lake_Id
          OUTER APPLY ( SELECT COALESCE(RTRIM(s.Country), RTRIM(m.Country)) AS country
                             , COALESCE(RTRIM(s.State),   RTRIM(m.State))   AS state
                             , RTRIM(s.Country) AS src_country, RTRIM(m.Country) AS mouth_country
                             , RTRIM(s.State)   AS src_state,   RTRIM(m.State)   AS mouth_state
                          FROM (SELECT 1 AS one) x
                          LEFT JOIN dbo.Tributaries s ON s.Main_Lake_id = l.lake_id AND s.side = 16
                          LEFT JOIN dbo.Tributaries m ON m.Main_Lake_id = l.lake_id AND m.side = 32 ) loc
         WHERE f.probability >= @min_probability
           AND (@loc_type IS NULL OR (l.locType & @loc_type) <> 0)
           AND (@country  IS NULL OR @country IN (loc.src_country, loc.mouth_country)
                OR (@country = 'CA' AND (RTRIM(l.CGNDB) LIKE '[A-Z][A-Z][A-Z][A-Z][A-Z]' OR RTRIM(l.CGNDM) LIKE '[A-Z][A-Z][A-Z][A-Z][A-Z]')))
           AND (@state    IS NULL OR @state IN (loc.src_state, loc.mouth_state));

    RETURN (
        SELECT (SELECT COUNT(*) FROM @hit) AS total
             , @limit AS limit
             , JSON_QUERY(ISNULL((
                   SELECT TOP (@limit)
                          h.lake_id          AS lakeId
                        , l.lake_name        AS lakeName
                        , l.alt_name         AS altName
                        , l.french_name      AS frenchName
                        , l.locType          AS locType
                        , RTRIM(l.CGNDB)     AS [CGNDB]
                        , RTRIM(l.CGNDM)     AS [CGNDM]
                        , h.country          AS country
                        , h.state            AS state
                        , h.probability      AS probability
                     FROM @hit h
                     JOIN dbo.lake l ON l.lake_id = h.lake_id
                    ORDER BY h.probability DESC, l.lake_name, h.lake_id
                      FOR JSON PATH, INCLUDE_NULL_VALUES
               ), N'[]')) AS items
           FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
--     SELECT dbo.fn_fish_waters_near_json('2CFFB500-3E59-4120-9460-055856E9AC5C', 43.4643, -80.5204, 50, 50);   -- Walleye near Waterloo, ON
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_fish_waters_near_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_fish_waters_near_json
GO
-- fn_fish_waters_near_json : the water bodies where one fish species is recorded, within a radius of a point, nearest
-- first. Called by: efj-backend docapi JdbcFishQueryRepository.watersNear (GET /api/v1/fish/{guid}/near, the
-- envfish-droid "Best water for this fish near me" list, P3-04).
--   @fish_id   - the species (dbo.fish.fish_id); NULL -> NULL
--   @lat/@lon  - the point; outside -90..90 / -180..180 or NULL -> NULL
--   @radius_km - NULL -> 50, clamped to 1..200
--   @limit     - items returned, NULL -> 50, clamped to 1..100. `total` counts every water body in the radius.
-- Distance: great-circle km to the nearest of the water body's source (Tributaries side 16), mouth (side 32) and linked
-- water stations (dbo.WaterStation.lakeId: a station lies on its water body, so a long river that passes the point
-- counts there, not at its far ends as in dbo.fn_lakes_near_json); a water body with none of these points is left out. The points are found first in a
-- lat/lon box (IDX_Tributaries_DEF; WaterStation's ~12k rows scanned), then the species is checked on lake_fish's key, so the cost follows the box, not
-- the species' range. Probability = the water body's highest lake_fish row for the species (as fn_fish_water_bodies_json).
-- `sids` = the WaterStation sids linked to the water body (the forecast stations' `sid`), [] when none.
-- Returns {"fishId","lat","lon","radiusKm","limit","total","items":[{"lakeId","lakeName","altName","locType","country",
--          "state","probability","distanceKm","sids":[n]}]}, nearest first, then higher probability, then by name.
CREATE FUNCTION dbo.fn_fish_waters_near_json( @fish_id uniqueidentifier, @lat float, @lon float
                                            , @radius_km float, @limit int )
RETURNS nvarchar(max)
AS
BEGIN
    IF @fish_id IS NULL OR @lat IS NULL OR @lon IS NULL OR @lat < -90 OR @lat > 90 OR @lon < -180 OR @lon > 180
        RETURN NULL;
    SET @radius_km = CASE WHEN @radius_km IS NULL THEN 50 WHEN @radius_km < 1 THEN 1 WHEN @radius_km > 200 THEN 200
                          ELSE @radius_km END;
    SET @limit = CASE WHEN @limit IS NULL THEN 50 WHEN @limit < 1 THEN 1 WHEN @limit > 100 THEN 100 ELSE @limit END;

    DECLARE @p geography = geography::Point(@lat, @lon, 4326);
    DECLARE @dlat float = @radius_km / 111.0;
    DECLARE @coslat float = COS(RADIANS(@lat));
    DECLARE @dlon float = CASE WHEN @coslat < 0.01 THEN 180 ELSE @radius_km / (111.0 * @coslat) END;

    DECLARE @hit TABLE ( lake_id uniqueidentifier NOT NULL PRIMARY KEY, km float NOT NULL, probability int NOT NULL );

    -- 1. the source/mouth and linked-station points in the box whose water body holds the species (no geography yet)
    DECLARE @pt TABLE ( lake_id uniqueidentifier NOT NULL, lat float NOT NULL, lon float NOT NULL );
    INSERT INTO @pt (lake_id, lat, lon)
    SELECT t.Main_Lake_id, t.lat, t.lon
      FROM dbo.Tributaries t
     WHERE t.side IN (16, 32)
       AND t.lat BETWEEN @lat - @dlat AND @lat + @dlat
       AND t.lon BETWEEN @lon - @dlon AND @lon + @dlon
       AND t.lat BETWEEN -90 AND 90 AND t.lon BETWEEN -180 AND 180
       AND EXISTS (SELECT 1 FROM dbo.lake_fish lf WHERE lf.lake_Id = t.Main_Lake_id AND lf.fish_Id = @fish_id)
    UNION ALL
    -- a station linked to the water body lies on it: a long river passing the point counts there, not at its ends
    SELECT w.lakeId, w.lat, w.lon
      FROM dbo.WaterStation w
     WHERE w.lakeId IS NOT NULL
       AND w.lat BETWEEN @lat - @dlat AND @lat + @dlat
       AND w.lon BETWEEN @lon - @dlon AND @lon + @dlon
       AND w.lat BETWEEN -90 AND 90 AND w.lon BETWEEN -180 AND 180
       AND EXISTS (SELECT 1 FROM dbo.lake_fish lf WHERE lf.lake_Id = w.lakeId AND lf.fish_Id = @fish_id);

    -- 2. distance to the nearer end, then the radius; probability = the best row
    INSERT INTO @hit (lake_id, km, probability)
    SELECT d.lake_id, d.km
         , (SELECT MAX(lf.probability) FROM dbo.lake_fish lf WHERE lf.lake_Id = d.lake_id AND lf.fish_Id = @fish_id)
      FROM ( SELECT p.lake_id, MIN(@p.STDistance(geography::Point(p.lat, p.lon, 4326))) / 1000.0 AS km
               FROM @pt p GROUP BY p.lake_id ) d
     WHERE d.km <= @radius_km;

    DECLARE @top TABLE ( lake_id uniqueidentifier NOT NULL PRIMARY KEY, km float NOT NULL, probability int NOT NULL
                       , ord int NOT NULL );
    INSERT INTO @top (lake_id, km, probability, ord)
    SELECT TOP (@limit) h.lake_id, h.km, h.probability
         , ROW_NUMBER() OVER (ORDER BY h.km, h.probability DESC, l.lake_name, h.lake_id)
      FROM @hit h
      JOIN dbo.lake l ON l.lake_id = h.lake_id
     ORDER BY h.km, h.probability DESC, l.lake_name, h.lake_id;

    -- the linked stations in one pass (WaterStation has no lakeId index; one scan beats one per item)
    DECLARE @st TABLE ( lake_id uniqueidentifier NOT NULL, sid int NOT NULL, PRIMARY KEY (lake_id, sid) );
    INSERT INTO @st (lake_id, sid)
    SELECT DISTINCT w.lakeId, w.sid FROM dbo.WaterStation w JOIN @top t ON t.lake_id = w.lakeId;

    RETURN (
        SELECT @fish_id AS fishId
             , CAST(ROUND(@lat, 5) AS decimal(9, 5)) AS lat
             , CAST(ROUND(@lon, 5) AS decimal(10, 5)) AS lon
             , CAST(ROUND(@radius_km, 1) AS decimal(5, 1)) AS radiusKm
             , @limit AS limit
             , (SELECT COUNT(*) FROM @hit) AS total
             , JSON_QUERY(ISNULL((
                   SELECT t.lake_id                                   AS lakeId
                        , l.lake_name                                 AS lakeName
                        , CASE WHEN l.alt_name = l.lake_name THEN NULL ELSE l.alt_name END AS altName
                        , l.locType                                   AS locType
                        , loc.country                                 AS country
                        , loc.state                                   AS state
                        , t.probability                               AS probability
                        , CAST(ROUND(t.km, 1) AS decimal(9, 1))       AS distanceKm
                        , JSON_QUERY(ISNULL(( SELECT N'[' + STRING_AGG(CONVERT(nvarchar(12), w.sid), N',')
                                                            WITHIN GROUP (ORDER BY w.sid) + N']'
                                                FROM @st w WHERE w.lake_id = t.lake_id ), N'[]')) AS sids
                     FROM @top t
                     JOIN dbo.lake l ON l.lake_id = t.lake_id
                     OUTER APPLY ( SELECT COALESCE(RTRIM(s.Country), RTRIM(m.Country)) AS country
                                        , COALESCE(RTRIM(s.State),   RTRIM(m.State))   AS state
                                     FROM (SELECT 1 AS one) x
                                     LEFT JOIN dbo.Tributaries s ON s.Main_Lake_id = t.lake_id AND s.side = 16
                                     LEFT JOIN dbo.Tributaries m ON m.Main_Lake_id = t.lake_id AND m.side = 32 ) loc
                    ORDER BY t.ord
                      FOR JSON PATH, INCLUDE_NULL_VALUES
               ), N'[]')) AS items
           FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_canadian_ids_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_lake_canadian_ids_json
GO

-- Which of the given water bodies count as CANADIAN. The FishFind MCP server shows only these (docapi
-- McpToolCatalog via JdbcRiverQueryRepository.canadianIds). A water body is Canadian when it has a Canadian CGNDB or
-- CGNDM key (5 letters; US water bodies keep numeric GNIS ids in CGNDB), OR its source (Tributaries side 16) OR its
-- mouth (side 32) is in country 'CA' -- either end is enough, so a river rising in the US and ending in Canada counts.
--   @lake_ids - JSON array of lake_id GUID strings; NULL / not JSON / no valid GUIDs -> '[]'
-- Returns a JSON array of the qualifying lake_id strings, each once (order not guaranteed).
-- select dbo.fn_lake_canadian_ids_json(N'["4094E667-BBE3-11D8-92E2-080020A0F4C9"]')
CREATE FUNCTION dbo.fn_lake_canadian_ids_json( @lake_ids nvarchar(max) )
RETURNS nvarchar(max)
AS
BEGIN
    IF @lake_ids IS NULL OR ISJSON(@lake_ids) <> 1
        RETURN N'[]';

    RETURN ISNULL((
        SELECT N'[' + STRING_AGG(N'"' + CONVERT(nvarchar(36), l.lake_id) + N'"', N',') + N']'
          FROM ( SELECT DISTINCT TRY_CONVERT(uniqueidentifier, j.value) AS lake_id
                   FROM OPENJSON(@lake_ids) j ) x
          JOIN dbo.lake l ON l.lake_id = x.lake_id
         WHERE RTRIM(l.CGNDB) LIKE '[A-Z][A-Z][A-Z][A-Z][A-Z]'
            OR RTRIM(l.CGNDM) LIKE '[A-Z][A-Z][A-Z][A-Z][A-Z]'
            OR EXISTS ( SELECT 1 FROM dbo.Tributaries t
                         WHERE t.Main_Lake_id = l.lake_id AND t.side IN (16, 32) AND t.Country = 'CA' )
    ), N'[]');
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_river_viewer_otherfish' AND xtype = 'FN')    DROP function dbo.fn_river_viewer_otherfish
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_river_viewer_fish' AND xtype = 'IF')    DROP function dbo.fn_river_viewer_fish
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_river_fish' AND xtype = 'IF') DROP function dbo.fn_river_fish
GO
/*
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_river_viewer_fish' AND xtype = 'IF')    DROP function dbo.fn_river_viewer_fish
GO
*/
GO
/******
 * on page wfRiverViewer display list of fishes
 * depend on fn_river_viewer_otherfish
 *
 * INPUT PARAMETERS:
 *
 *    @@lake_id   uniqueidentifier  - a lake guid
 *    @length     INT               - minimal length of fish used for report
 *    @typeangler int               - type of angler. not used yet (reserved)
 *
 *  Usage: 
               SELECT * FROM dbo.fn_river_viewer_fish('AB45F146-1273-44D5-802F-D913EE0BB66F', 20, 0) ORDER BY today, fish_name DESC
 */
CREATE FUNCTION dbo.fn_river_viewer_fish( @guid varchar(64), @fish_max_length int = 20, @typeangler int = 0 )
RETURNS TABLE
WITH SCHEMABINDING
RETURN
  WITH cte AS
  (
    SELECT fish_name, today
         , fish_id
         , ROW_NUMBER() OVER (ORDER BY x.fish_id) AS id
         , x.lake_id
      FROM
   (
        SELECT DISTINCT f.fish_name, f.fish_id, l.lake_id
        , CASE WHEN loc.today < 30 THEN 'Low' WHEN loc.today > 75  THEN 'High' ELSE 'Normal' END AS today  
            FROM dbo.fish_location loc 
            JOIN dbo.WaterStation ws ON loc.station_Id = ws.id
            JOIN dbo.fish f          ON f.fish_id  = loc.fish_id
            JOIN dbo.fish_zoo z          ON f.fish_id  = z.fish_id
            JOIN dbo.lake l          ON l.lake_id  = ws.lakeid 
            WHERE l.lake_id = CAST(@guid AS uniqueidentifier) AND  z.fish_max_length > 20 
    )x
  ) SELECT id, fish_name, today, link, CASE WHEN link Is NULL THEN 'empty.gif' ELSE 'link.png' END pic
          , cte.lake_id, cte.fish_id
      FROM cte 
      CROSS APPLY (SELECT TOP 1 fish_id, link FROM dbo.lake_fish lf WHERE cte.fish_id = lake_id AND @guid= fish_id ORDER BY link)lf
      WHERE cte.fish_id = lf.fish_id
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_river_viewer_fish' AND xtype = 'FN')    DROP function dbo.fn_river_viewer_fish
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_river_viewer_otherfish' AND xtype = 'FN')    DROP function dbo.fn_river_viewer_otherfish
GO
/******
 * on page wfRiverViewer display list of other fishes not included to fn_river_viewer_fish
 * depend on fn_river_view
 *
 * INPUT PARAMETERS:
 *
 *    @@lake_id   uniqueidentifier  - a lake guid
 *    @typeangler int               - type of angler. not used yet (reserved)
 *
 *  Usage: 
               SELECT dbo.fn_river_viewer_otherfish('AB45F146-1273-44D5-802F-D913EE0BB66F', 0)
 */
CREATE FUNCTION dbo.fn_river_viewer_otherfish( @lake_id varchar(64), @typeangler int = 0 )
RETURNS nvarchar(2048)
WITH SCHEMABINDING
BEGIN
  DECLARE @result nvarchar(2048) = '';
  SELECT  @result = @result + '; ' + f.fish_name  FROM dbo.lake_fish l JOIN dbo.fish f ON l.fish_id = f.fish_id
    WHERE l.lake_id = @lake_id AND NOT EXISTS (SELECT fish_id FROM dbo.fn_river_viewer_fish( @lake_id, DEFAULT, @typeangler )x WHERE x.fish_id = l.fish_id)
    RETURN CASE WHEN NULLIF(@result, '') IS NULL THEN NULL ELSE  RIGHT(@result, LEN(@result)-1 ) END;
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
/*
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_river_viewer_otherfish' AND xtype = 'FN') DROP function dbo.fn_river_viewer_otherfish
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_river_viewer_fish' AND xtype = 'IF') DROP function dbo.fn_river_viewer_fish
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_river_fish' AND xtype = 'IF') DROP function dbo.fn_river_fish
GO
*/
--- returns firt fish from river having link
--    SELECT * FROM dbo.fn_river_fish('D07EFE63-BAF4-4DD1-9B1C-FE94C5860185', '1D55814F-8047-48A8-8915-F8823A2D20B6')
CREATE FUNCTION dbo.fn_river_fish( @fish_id uniqueidentifier, @lake_id uniqueidentifier )
RETURNS TABLE
WITH SCHEMABINDING
RETURN
   SELECT TOP 1 fish_id, link FROM dbo.lake_fish lf WHERE @lake_id = lake_id AND @fish_id  = fish_id ORDER BY link;
GO
----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_resource_state' AND xtype = 'IF')
    DROP function dbo.fn_resource_state
GO

-- used in RiverList in combobox
-- SELECT * FROM dbo.fn_resource_state( 'CA' )
create FUNCTION dbo.fn_resource_state( @country char(2) )
RETURNS TABLE WITH SCHEMABINDING
AS RETURN
   SELECT DISTINCT s.state AS Value FROM dbo.lake l 
        JOIN dbo.Tributaries m ON l.lake_id=m.lake_id AND l.lake_id=m.Main_Lake_id AND m.side IN (16,32)
        JOIN dbo.states s ON m.state = s.state
      WHERE m.country IS NOT NULL AND DATALENGTH(m.country) = 2 
        AND m.state IS NOT NULL AND DATALENGTH(m.country) = 2 AND @country = m.country
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_river_view_fishing' AND xtype = 'IF')
    DROP function dbo.fn_river_view_fishing
GO

--   required for wfRiverRegulations to dispay river/lake
--    select * from dbo.fn_river_view_fishing('a6c730df-2892-e811-9104-00155d007b12')
create FUNCTION dbo.fn_river_view_fishing( @lake_id uniqueidentifier )
RETURNS  TABLE
  WITH SCHEMABINDING
AS
  RETURN
    SELECT stateCountry, z.lake_id
         , CASE WHEN z.City IS NOT NULL AND DATALENGTH(z.City) > 0 THEN z.City + '&nbsp;twp.' ELSE '' END 
         + CASE WHEN z.County IS NOT NULL AND DATALENGTH(z.County) > 0 THEN ',&nbsp;' + ISNULL(z.County, '') ELSE '' END 
         + CASE WHEN z.Region IS NOT NULL AND DATALENGTH(z.Region) > 0 THEN ',&nbsp;' + ISNULL(z.Region, '') ELSE '' END 
         + CASE WHEN z.municipality IS NOT NULL AND DATALENGTH(z.municipality) > 0 THEN ',&nbsp;' + ISNULL(z.municipality, '') ELSE '' END 
         + CASE WHEN z.district IS NOT NULL AND DATALENGTH(z.district) > 0 THEN ', &nbsp;' + ISNULL(z.district, '') ELSE '' END 
         AS [description]
         , CASE WHEN z.link IS NULL THEN z.lake_name ELSE '<a href="' + z.link + '">' + z.lake_name + '</a>' END AS lake_name
         , z.alt_Name,  z.county,  z.state, z.country
         , CASE WHEN z.location IS NOT NULL THEN '<hr><table><tr><td>' + z.location + '</td></tr></table>' ELSE NULL END AS location
         , stateRules, stateName, stateParkRules, stateResidentFee, stateNonResidentFee

         , CASE WHEN z.regulations IS NOT NULL THEN '<tr><td><b>Exceptions to Regulations:</b></td><td><font color="red">' + z.regulations END + '</font>'
           + CASE WHEN z.link_reg IS NOT NULL THEN '&nbsp<a href="' + z.link_reg + '"><img src="/Images/link.png" /></a>' ELSE '' END
           + '</td></tr>' AS regulations
         , CASE WHEN z.zone IS NOT NULL THEN '<tr><td><b>Zone:</b></td><td>' + CAST(z.zone AS varchar(24)) + '</td></tr>' END AS zone 
      FROM
      (
        SELECT ('[' + t.state + '] ' + t.country) AS stateCountry
            ,  x.lake_id, lake_name,  alt_Name,  ISNULL(t.city, '') AS city
            , ISNULL(t.county, '') AS county
            , ISNULL(t.region, '') AS region
            , ISNULL(t.district, '') AS district, ISNULL(t.municipality, '') AS municipality
            , t.state, t.country
            , s.rules as stateRules, s.name as stateName
            , resident_fee as stateResidentFee, non_resident_fee as stateNonResidentFee, park_rules as stateParkRules
            , locType, t.[location]
            , link, watershield, t.zone, regulations, link_reg
            FROM dbo.lake x 
            JOIN dbo.Tributaries t ON x.lake_id=t.lake_id AND t.Main_Lake_id=x.lake_id
            JOIN dbo.states s ON t.state = s.state
            WHERE x.lake_id = @lake_id AND t.side=16
      )z 
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_river_view_regulations' AND xtype = 'IF')
    DROP function dbo.fn_river_view_regulations
GO
--   required for wfRiverRegulations to dispay river/lake
--    select * from dbo.fn_river_view_regulations('B74DCDFC-CC78-4464-BFB0-C64542A7DFF4')
create FUNCTION dbo.fn_river_view_regulations( @lake_id uniqueidentifier )
RETURNS  TABLE
  WITH SCHEMABINDING
AS
  RETURN
    SELECT stateCountry, z.lake_id
         , CASE WHEN z.City IS NOT NULL AND DATALENGTH(z.City) > 0 THEN z.City + '&nbsp;twp.' ELSE '' END 
         + CASE WHEN z.County IS NOT NULL AND DATALENGTH(z.County) > 0 THEN ',&nbsp;' + ISNULL(z.County, '') ELSE '' END 
          + CASE WHEN z.municipality IS NOT NULL AND DATALENGTH(z.municipality) > 0 THEN ',&nbsp;' + ISNULL(z.municipality, '') ELSE '' END 
         + CASE WHEN z.district IS NOT NULL AND DATALENGTH(z.district) > 0 THEN ', &nbsp;' + ISNULL(z.district, '') ELSE '' END 
         AS [description]
         , CASE WHEN z.link IS NULL THEN z.lake_name ELSE '<a href="' + z.link + '">' + z.lake_name + '</a>' END AS lake_name
         , z.alt_Name,  z.county,  z.state, z.country
         , CASE WHEN z.location IS NOT NULL THEN '<hr><table><tr><td>' + z.location + '</td></tr></table>' ELSE NULL END AS location
         , stateRules, stateName, stateParkRules, stateResidentFee, stateNonResidentFee

         , CASE WHEN z.regulations IS NOT NULL THEN '<tr><td><b>Exceptions to Regulations:</b></td><td><font color="red">' + z.regulations END + '</font>'
           + CASE WHEN z.link_reg IS NOT NULL THEN '&nbsp<a href="' + z.link_reg + '"><img src="/Images/link.png" /></a>' ELSE '' END
           + '</td></tr>' AS regulations
         , CASE WHEN z.zone IS NOT NULL THEN '<tr><td><b>Zone:</b></td><td>' + CAST(z.zone AS varchar(24)) + '</td></tr>' END AS zone 
         , CASE WHEN r.lake_id IS NOT NULL THEN 1 ELSE 0 END AS IsException
      FROM
      (
        SELECT ('[' + t.state + '] ' + t.country) AS stateCountry
            ,  x.lake_id, lake_name,  alt_Name,  ISNULL(t.city, '') AS city
            , ISNULL(t.county, '') AS county
            , ISNULL(t.region, '') AS region
            , ISNULL(t.district, '') AS district, ISNULL(t.municipality, '') AS municipality
            , t.state, t.country
            , s.rules as stateRules, s.name as stateName
            , resident_fee as stateResidentFee, non_resident_fee as stateNonResidentFee, park_rules as stateParkRules
            , x.locType, t.[location]
            , x.link, x.watershield, t.zone, regulations, link_reg
            FROM dbo.lake x 
                JOIN dbo.Tributaries t ON x.lake_id=t.lake_id AND x.lake_id=t.Main_Lake_id
                JOIN dbo.states s ON t.state = s.state
            WHERE x.lake_id = @lake_id AND t.side=16
      )z LEFT JOIN dbo.regulations r ON r.lake_id = z.lake_id
         LEFT JOIN dbo.fish f ON r.fish_id = f.fish_id
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_map_location_trial' AND xtype = 'IF')
    DROP function dbo.fn_map_location_trial
GO
/****** Called from FishTracker Forecast/Planning.aspx.cs (TUserList.LoadMapLocation) for a signed-out
-- (trial) visitor. @country is the USA/Canada radio; @state is the visitor's IP-geolocated province or
-- state, '' when unknown or when it lies in the other country.
-- A trial visitor sees the stations of their own province/state. Only when that is unknown does it
-- fall back to a 3-degree box around @lat/@lon -- and the box is held to @country as well, so a
-- Kitchener visitor with Canada selected no longer gets Pennsylvania pins.
-- SELECT * FROM [dbo].[fn_map_location_trial]( 'Walleye', 43.5, -80.5, 'CA', 'ON' )
-- SELECT * FROM [dbo].[fn_map_location_trial]( 'Walleye', 43.5, -80.5, 'CA', '' )
**/
CREATE function dbo.fn_map_location_trial( @fishName  varchar(64), @lat float, @lon float, @country char(2), @state char(2) )
  RETURNS  TABLE
AS
RETURN   --lat, lon, today, location, sid, country, state, county
    SELECT w.lat,  w.lon,  f.today, w.LocName as location, w.sid, w.country, w.state, w.county
      FROM dbo.vWaterStation w JOIN dbo.fish_location f ON (f.station_Id = w.id  )
      WHERE w.country = @country
        AND (   ( ISNULL(@state, '') <> '' AND w.state = @state )
             OR ( ISNULL(@state, '')  = ''
                  AND ( w.lat between (@lat-3.0) AND (@lat+3.0) ) AND (w.lon between (@lon-3.0) AND (@lon+3.0) ) ) )
        AND EXISTS( SELECT TOP 1 1 FROM dbo.fish s WHERE fish_name = @fishName and f.fish_id = s.fish_id )
		-- Same rule as dbo.fn_map_location: water AND weather AND fish. Kept in step deliberately --
		-- a trial user must not be shown pins a paying one would not get, or vice versa. Water and
		-- weather are env_service's (env.StationState / env.StationDay), UTC.
		AND EXISTS( SELECT 1 FROM env.StationState c
		             WHERE c.sid = w.sid
		               AND c.ts > DATEADD(DAY, -15, SYSUTCDATETIME())
		               AND ( c.discharge IS NOT NULL
		                  OR c.oxygen IS NOT NULL OR c.ph IS NOT NULL OR c.elevation IS NOT NULL ) )
		AND EXISTS( SELECT 1 FROM env.StationDay d
		             WHERE d.sid = w.sid AND d.dt >= CAST(SYSUTCDATETIME() AS date) )
		/*
     UNION ALL
    select  spot_lat, spot_lon, 0, '', b.spot_sid, 'CA', 'ON', ''        -- also display fish spots
      FROM dbo.Spot a 
         LEFT JOIN dbo.fish_spot b ON a.spot_id = b.spot_id
      WHERE ( spot_lat between (@lat-3.0) AND (@lat+3.0) ) AND (spot_lon between (@lon-3.0) AND (@lon+3.0) )
        AND EXISTS( SELECT TOP 1 1 FROM dbo.fish s WHERE fish_name = @fishName and b.fish_id = s.fish_id ) */
GO
------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_map_location' AND xtype = 'IF')
    DROP function dbo.fn_map_location
GO

/****** Called from FishTracker.Forecast.MapFrame.LoadMapLocation
-- SELECT * FROM [fn_map_location]( 'Bass, rock', 43, -80, 'CA', 0 )
**/
CREATE function [dbo].[fn_map_location]( @fishName  varchar(64), @lat float, @lon float, @country char(3), @dist float )
  RETURNS  TABLE
AS
RETURN   --lat, lon, today, location, sid, country, state, county
    SELECT  w.lat, w.lon, f.today, w.LocName AS location, w.sid, w.country, w.state, w.county 
        FROM dbo.vWaterStation w
        JOIN dbo.fish_location f ON ( f.station_Id = w.id )
        JOIN dbo.fish          s ON ( f.fish_Id    = s.fish_Id )
        WHERE s.fish_name = @fishName AND @country = w.country
		-- A pin must lead to a page with something on it: WATER and WEATHER and FISH, all three.
		-- FISH is the join above and is per species, so a station is only plotted for a fish
		-- actually recorded there.
		-- WATER was "EXISTS (SELECT 1 FROM dbo.WaterData WHERE mli = ...)", which only means a row
		-- EVER arrived. The ~127 US gauges that publish a row a day carrying no measurement at all
		-- satisfied that and got a pin over an empty water panel, so it now has to be a RECENT
		-- reading that actually carries a value.
		-- Water and weather are env_service's (env.StationState / env.StationDay), UTC.
		AND EXISTS( SELECT 1 FROM env.StationState c
		             WHERE c.sid = w.sid
		               AND c.ts > DATEADD(DAY, -15, SYSUTCDATETIME())
		               AND ( c.discharge IS NOT NULL
		                  OR c.oxygen IS NOT NULL OR c.ph IS NOT NULL OR c.elevation IS NOT NULL ) )
		-- WEATHER was not a condition at all, so a station with no forecast still got a pin.
		AND EXISTS( SELECT 1 FROM env.StationDay d
		             WHERE d.sid = w.sid AND d.dt >= CAST(SYSUTCDATETIME() AS date) )
		/*
     UNION ALL
    select  spot_lat, spot_lon, 0, '', a.spot_sid, 'CA', 'ON', ''                -- also display fish spots
        FROM dbo.Spot a 
            LEFT JOIN dbo.fish_spot b ON a.spot_id = b.spot_id
        WHERE  EXISTS( SELECT TOP 1 1 FROM dbo.fish s WHERE fish_name = @fishName and b.fish_id = s.fish_id ) 
           OR  EXISTS( SELECT TOP 1 1 FROM dbo.fish f 
                         JOIN [dbo].lake_fish fl ON ( fl.fish_Id = f.fish_Id )
                         JOIN [dbo].lake l       ON ( fl.fish_Id = f.fish_Id )
                         JOIN [dbo].spot s       ON (  l.lake_Id = s.lake_Id AND s.spot_id = b.spot_id )
                         WHERE fish_name = @fishName and b.fish_id = f.fish_id ) 
						 */
GO
------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_fish_image_handler' AND xtype = 'FN')
    DROP function dbo.fn_fish_image_handler
GO

-- used in ~/Editor/HandlerImage.ashx
-- SELECT dbo.fn_fish_image_handler( '7a7fa636-9957-4287-9892-e2d003a006c3', 7 )
CREATE FUNCTION dbo.fn_fish_image_handler( @fish_id uniqueidentifier, @image_id int )
RETURNS varbinary(max) WITH SCHEMABINDING
BEGIN
    RETURN
        (SELECT TOP 1 fish_image_pic FROM 
            (
                SELECT fish_image_pic FROM dbo.fish_image WHERE fish_image_id = @image_id AND fish_id = @fish_id
                UNION ALL
                SELECT TOP 1 fish_image_pic FROM dbo.fish_image f WHERE EXISTS 
                ( SELECT fish_image_id FROM  (SELECT MAX(fish_image_id) AS fish_image_id FROM dbo.fish_image WHERE fish_id = @fish_id)x WHERE x.fish_image_id = f.fish_image_id)
            )y
        );
END
GO
------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_fish_image_info' AND xtype = 'IF')
    DROP function dbo.fn_fish_image_info
GO
-- used to display info about image
-- SELECT * from dbo.fn_fish_image_info( 'C2E8C307-F470-458B-8CEE-000999277126', 7 )
CREATE FUNCTION dbo.fn_fish_image_info( @fish_id uniqueidentifier, @image_id int )
RETURNS  TABLE
  WITH SCHEMABINDING
AS
  RETURN
        (SELECT TOP 1 fish_image_gender, fish_image_juvenile, fish_image_source, fish_image_author, fish_image_link, fish_image_label, fish_image_location
                    , fish_image_lat, fish_image_lon, fish_image_tag, fish_image_stamp FROM
            (
                SELECT fish_image_gender, fish_image_juvenile, fish_image_source, fish_image_author, fish_image_link, fish_image_label, fish_image_location
                     , fish_image_lat, fish_image_lon, fish_image_tag, fish_image_stamp FROM dbo.fish_image WHERE fish_image_id = @image_id AND fish_id = @fish_id
                UNION ALL
                SELECT fish_image_gender, fish_image_juvenile, fish_image_source, fish_image_author, fish_image_link, fish_image_label, fish_image_location
                     , fish_image_lat, fish_image_lon, fish_image_tag, fish_image_stamp FROM dbo.fish_image f WHERE EXISTS
                ( SELECT fish_image_id FROM  (SELECT MAX(fish_image_id) AS fish_image_id FROM dbo.fish_image WHERE fish_id = @fish_id)x WHERE x.fish_image_id = f.fish_image_id)
            )y
        );
GO
------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_fish_image_gallery' AND xtype = 'IF')
    DROP function dbo.fn_fish_image_gallery
GO
-- Lists every image of a fish (id + gender/juvenile state) for the editor gallery.
-- Used by FishTracker.Editor.FishGeneral.BuildFishGallery (~/Editor/FishGeneral.aspx.cs)
-- to render the picture stack; the caller orders by fish_image_id DESC (newest first).
-- SELECT * FROM dbo.fn_fish_image_gallery( 'C2E8C307-F470-458B-8CEE-000999277126' )
CREATE FUNCTION dbo.fn_fish_image_gallery( @fish_id uniqueidentifier )
RETURNS  TABLE
  WITH SCHEMABINDING
AS
  RETURN
        (SELECT fish_image_id, fish_image_gender, fish_image_juvenile
         FROM dbo.fish_image
         WHERE fish_id = @fish_id);
GO
------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_fish_document' AND xtype = 'IF')
    DROP function dbo.fn_fish_document
GO
-- The single PDF document attached to a fish species (one row per fish, or empty when none).
-- Used by ~/Editor/FishEditor.aspx and ~/Resources/wfFishViewer.aspx to show a download link,
-- and by ~/Editor/HandlerImage.ashx (?fishdoc=) to stream the bytes. Callers that only need the
-- label/existence select those columns; the handler selects fish_document_pic (inline TVF, so the
-- blob is not materialized unless requested).
-- SELECT fish_document_id, fish_document_label, fish_document_stamp FROM dbo.fn_fish_document( '58FC0EFC-3728-4A7E-9622-43C9747078E8' )
CREATE FUNCTION dbo.fn_fish_document( @fish_id uniqueidentifier )
RETURNS  TABLE
  WITH SCHEMABINDING
AS
  RETURN
        (SELECT fish_document_id, fish_document_label, fish_document_stamp, fish_document_pic
         FROM dbo.fish_document
         WHERE fish_id = @fish_id);
GO
------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_fish_spawn' AND xtype = 'IF')
    DROP function dbo.fn_fish_spawn
GO
-- used to display info about image
-- SELECT * FROM dbo.fn_fish_spawn( '58FC0EFC-3728-4A7E-9622-43C9747078E8' )
CREATE FUNCTION dbo.fn_fish_spawn( @fish_id uniqueidentifier  )
RETURNS  TABLE
  WITH SCHEMABINDING
AS
  RETURN
    SELECT fish_spawn_stamp, fish_spawn_age_female, fish_spawn_age_male, fish_spawn_eggs_min, fish_spawn_eggs_max
         , fish_spawn_description, fish_spawn_location, reproductive_strategy FROM dbo.fish_spawn WHERE fish_Id = @fish_id
GO
------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_fish_list_json' AND xtype = 'FN')
    DROP function dbo.fn_fish_list_json
GO
-- The species catalogue as one JSON array, ordered by common name:
--   [{"name":"Atlantic Needlefish","latin":"Strongylura marina"}, ...]
-- Called by FishTracker.WebService.TFishService.Page_Load (~/WebService/Fish/Default.aspx),
-- the public read-only species endpoint. Returns '[]' (never NULL) when nothing matches, so
-- the caller can always write the result straight to the response body.
--
-- @water_type filters on dbo.fish.water_type, which is a BITMASK, not an enum
-- (1 Freshwater, 2 Saltwater, 4 Clear water, 8 Low velocity, 16 Moderate velocity,
--  32 High velocity, 64 Turbid, 128 Moderately Turbid, 256 Coldstream -- the same map
--  Resources/wfFishViewer.aspx.cs decodes for display). A row matches when it carries EVERY
-- requested bit, so @water_type = 1 returns freshwater species including those also tagged
-- Clear water (5), Low velocity (9) or Saltwater (3, the diadromous ones). Testing
-- water_type = 1 instead would drop 119 of the 756 freshwater species on the live database.
-- NULL (or 0) means no filter -- the whole catalogue. Species with no water_type recorded
-- never match a non-zero mask: unknown is not a claim of freshwater.
--
-- @search is a substring searched in BOTH the common and the latin name, so 'burbot' and
-- 'lota lota' both find Burbot. The database collation is CI, so matching is already
-- case-insensitive without a COLLATE clause. LIKE wildcards in the term are neutralized, so
-- a search for '%' looks for a literal percent sign rather than returning everything. An
-- exact match (on EITHER the common or the latin name) is ordered first, so a caller reading
-- element [0] of the array gets the species it named rather than the alphabetically-first
-- partial match -- this matters even when the query is itself a latin binomial, since a
-- compound name like "Esox lucius x E. masquinongy" (Tiger Muskellunge) is a substring match
-- for the exact query "Esox lucius" (Northern Pike) and would otherwise win the tie by sorting
-- first alphabetically. NULL or blank
-- means no search. A term longer than the columns (name 32, latin 64) simply matches nothing.
-- Both filters combine: they are ANDed.
--
-- SELECT dbo.fn_fish_list_json(NULL, NULL)       -- everything
-- SELECT dbo.fn_fish_list_json(1, NULL)          -- freshwater only
-- SELECT dbo.fn_fish_list_json(NULL, 'Burbot')   -- [{"name":"Burbot","latin":"Lota lota"}]
CREATE FUNCTION dbo.fn_fish_list_json( @water_type int, @search nvarchar(200) )
RETURNS NVARCHAR(MAX)
AS
BEGIN
    DECLARE @term nvarchar(400);

    -- a blank search is no search at all
    IF @search IS NOT NULL AND LTRIM(RTRIM(@search)) = N'' SET @search = NULL;
    SET @search = LTRIM(RTRIM(@search));

    -- neutralize LIKE metacharacters; the backslash must be doubled FIRST or it would
    -- re-escape the escapes added after it
    SET @term = REPLACE(REPLACE(REPLACE(REPLACE(
                    @search, N'\', N'\\'), N'%', N'\%'), N'_', N'\_'), N'[', N'\[');

    RETURN ISNULL(
    (
        SELECT f.fish_name  AS name,
               f.fish_latin AS latin
        FROM dbo.fish f
        WHERE ( @water_type IS NULL
                OR ( ISNULL(f.water_type, 0) & @water_type ) = @water_type )
          AND ( @search IS NULL
                OR f.fish_name  LIKE N'%' + @term + N'%' ESCAPE N'\'
                OR f.fish_latin LIKE N'%' + @term + N'%' ESCAPE N'\' )
        ORDER BY CASE WHEN @search IS NOT NULL
                           AND ( f.fish_name = @search OR f.fish_latin = @search ) THEN 0 ELSE 1 END,
                 f.fish_name
        FOR JSON PATH
    ), N'[]');
END
GO
------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_fish_latin_json' AND xtype = 'FN')
    DROP function dbo.fn_fish_latin_json
GO
-- Batch common-name -> latin-name lookup: one result per requested name, in the order asked.
-- Called by FishTracker.WebService.TFishService.Page_Load (~/WebService/Fish/?fishes=...),
-- which parses the query string and builds the array.
--
-- @names is a JSON ARRAY of names, e.g. N'["Walley","Burbot"]'. A JSON array rather than a
-- delimited string because 762 of the 1041 species names CONTAIN A COMMA ("Bass, Guadalupe",
-- "Dace, Longnose"), so comma-splitting would tear most of the catalogue in half. OPENJSON
-- also exposes the element index, which STRING_SPLIT does not guarantee, and the result has
-- to come back in the order it was asked for.
--
-- Returns [{"query":"Walley","name":"Walleye","latin":"Stizostedion vitreum"}, ...].
-- "query" echoes the requested name so a caller can map input to output; a name that resolves
-- to nothing comes back with name and latin null rather than being dropped, so the array is
-- always 1:1 with the request. Returns '[]' (never NULL) for an empty or non-array argument.
--
-- Matching is the same rule as fn_fish_list_json's @search -- substring of the common OR the
-- latin name, case-insensitive by collation, LIKE metacharacters neutralized -- with an exact
-- match on EITHER column winning over a substring-only match. So "Walley" resolves to
-- "Walleye", "Sturgeon" resolves to "Sturgeon" rather than "Chub, Sturgeon", and the exact
-- binomial "Esox lucius" resolves to Northern Pike rather than "Esox lucius x E. masquinongy"
-- (Tiger Muskellunge) -- checking fish_name alone for the tiebreak missed every case where the
-- query itself IS a latin name, since TOP 1 means the wrong species was returned outright, not
-- just mis-ordered. Only the single best match per requested name is returned; use
-- fn_fish_list_json's @search to see every candidate. A blank element matches nothing on
-- purpose: '%' + '' + '%' would otherwise
-- match every row and silently return an arbitrary species.
-- SELECT dbo.fn_fish_latin_json(N'["Walley","Burbot","no such fish"]')
CREATE FUNCTION dbo.fn_fish_latin_json( @names nvarchar(max) )
RETURNS NVARCHAR(MAX)
AS
BEGIN
    -- OPENJSON over a JSON *object* would yield property names, and CAST(key AS int) would
    -- fail, so anything that is not an array is refused up front
    IF ISJSON(@names) <> 1 OR LEFT(LTRIM(ISNULL(@names, N'')), 1) <> N'['
        RETURN N'[]';

    RETURN ISNULL(
    (
        SELECT q.value      AS [query],
               m.fish_name  AS name,
               m.fish_latin AS latin
        FROM OPENJSON(@names) q
        CROSS APPLY (SELECT LTRIM(RTRIM(ISNULL(q.value, N''))) AS raw) t
        CROSS APPLY (SELECT REPLACE(REPLACE(REPLACE(REPLACE(
                        t.raw, N'\', N'\\'), N'%', N'\%'), N'_', N'\_'), N'[', N'\[') AS term) e
        OUTER APPLY (
            SELECT TOP 1 f.fish_name, f.fish_latin
            FROM dbo.fish f
            WHERE t.raw <> N''
              AND ( f.fish_name  LIKE N'%' + e.term + N'%' ESCAPE N'\'
                 OR f.fish_latin LIKE N'%' + e.term + N'%' ESCAPE N'\' )
            ORDER BY CASE WHEN f.fish_name = t.raw OR f.fish_latin = t.raw THEN 0 ELSE 1 END, f.fish_name
        ) m
        ORDER BY CAST(q.[key] AS int)
        FOR JSON PATH, INCLUDE_NULL_VALUES
    ), N'[]');
END
GO
------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_fish_code_latin_json' AND xtype = 'FN')
    DROP function dbo.fn_fish_code_latin_json
GO
-- Regional fish CODE -> latin name, for one province/state.
-- Called by FishTracker.WebService.TFishService.Page_Load
-- (~/WebService/Fish/?province=AB&codes=BURB,WALL), which parses the query string.
--
-- Returns [{"code":"BURB","latin":"Lota lota"}, ...].
--
-- @state  is required (a regional code means nothing without its jurisdiction: dbo.fish_code's
--         key is country+state+code). NULL or blank returns '[]'.
-- @country is optional -- NULL means any. Only 'CA' exists today, but country is part of the
--         key, so leaving it out entirely would become ambiguous the moment US codes land.
-- @codes  is a JSON ARRAY of codes, e.g. N'["BURB","WALL"]'. NULL means "every code in that
--         province". A JSON array (not a delimited string) for the same reason as
--         fn_fish_latin_json: OPENJSON exposes the element index, which is what lets the answer
--         come back in the order it was asked.
--
-- "code" echoes the code that was ASKED FOR, trimmed, so a caller can map request to response.
-- Matching is exact (not a substring) and case-insensitive by collation, so the echo may differ
-- in case from the stored value.
--
-- ONE ELEMENT PER MATCH, not per requested code. Since 2026-08-18 UK_fish_code (state, code) allows
-- one species per code per province (BC 'RB' was both Rock Bass and Rainbow Trout before), so a
-- code normally yields one element; the join is still not TOP 1, so if codes are ever shared
-- across countries in one state each match comes back. A code that matches nothing still yields exactly one element, with latin null, so it
-- never silently disappears from the caller's list.
--
-- dbo.fish_code.code is char(8) (char(16) on CTRL/prod) and therefore BLANK-PADDED to that width.
-- It is RTRIMmed on the way out, or the document would carry "BURB            ".
--
-- SELECT dbo.fn_fish_code_latin_json('CA', 'AB', N'["BURB","WALL","nope"]')
-- SELECT dbo.fn_fish_code_latin_json(NULL, 'BC', NULL)   -- every code in BC
CREATE FUNCTION dbo.fn_fish_code_latin_json( @country char(2), @state char(2), @codes nvarchar(max) )
RETURNS NVARCHAR(MAX)
AS
BEGIN
    IF @state IS NULL OR LTRIM(RTRIM(@state)) = N''
        RETURN N'[]';

    -- no list supplied: publish the whole province, ordered by code
    IF @codes IS NULL
        RETURN ISNULL(
        (
            SELECT RTRIM(c.code) AS code,
                   f.fish_latin  AS latin
            FROM dbo.fish_code c
            JOIN dbo.fish f ON f.fish_id = c.fish_id
            WHERE c.state = @state
              AND ( @country IS NULL OR c.country = @country )
            ORDER BY RTRIM(c.code), f.fish_latin
            FOR JSON PATH
        ), N'[]');

    -- OPENJSON over a JSON object would yield property names and CAST(key AS int) would fail
    IF ISJSON(@codes) <> 1 OR LEFT(LTRIM(@codes), 1) <> N'['
        RETURN N'[]';

    RETURN ISNULL(
    (
        SELECT t.raw        AS code,
               m.fish_latin AS latin
        FROM OPENJSON(@codes) q
        CROSS APPLY (SELECT LTRIM(RTRIM(ISNULL(q.value, N''))) AS raw) t
        OUTER APPLY (
            SELECT f.fish_latin
            FROM dbo.fish_code c
            JOIN dbo.fish f ON f.fish_id = c.fish_id
            WHERE t.raw <> N''
              AND c.state = @state
              AND ( @country IS NULL OR c.country = @country )
              AND RTRIM(c.code) = t.raw
        ) m
        ORDER BY CAST(q.[key] AS int), m.fish_latin
        FOR JSON PATH, INCLUDE_NULL_VALUES
    ), N'[]');
END
GO
------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_map_fish_list_bylatlon' AND xtype = 'IF')
    DROP function dbo.fn_map_fish_list_bylatlon
GO
-- Called from  FishTracker.Forecast.MapFrame.LoadInitialFishes
-- SELECT * FROM dbo.fn_map_fish_list_bylatlon( 32, -117, 'US', 3   )
-- SELECT * FROM dbo.fn_map_fish_list_bylatlon( 50, -95, 'CA', 3   )
CREATE FUNCTION dbo.fn_map_fish_list_bylatlon( @lat real, @lon real, @country char(2), @dist real  )
  RETURNS TABLE 
WITH SCHEMABINDING
AS
RETURN
SELECT v.fish_id, v.fish_name FROM dbo.fish v
    LEFT JOIN dbo.fish_zoo z ON z.fish_id = v.fish_id
    WHERE ( v.fish_Type & 1 ) = 1 -- 1 - sport fish
--	AND v.habitat = 1             -- 1 - freshwater
    AND EXISTS         -- 1 - sport fish
    ( 
		SELECT TOP 1 1 FROM dbo.fish_location f 
			JOIN dbo.WaterStation w ON (f.station_Id = w.id)
			WHERE f.fish_id = v.fish_id AND w.country = @country
			AND ( w.lat between (@lat-@dist) AND (@lat+@dist) )
			AND ( w.lon between (@lon-@dist) AND (@lon+@dist) )
    ) AND z.fish_max_length > 25      
GO
---------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_map_fish_list_bylatlon_trial' AND xtype = 'IF')
    DROP function dbo.fn_map_fish_list_bylatlon_trial
GO
-- Called from  FishTracker.Forecast.MapFrame.LoadInitialFishes
-- SELECT * FROM dbo.fn_map_fish_list_bylatlon_trial( 32, -117, 'US'   )
-- SELECT * FROM dbo.fn_map_fish_list_bylatlon_trial( 50, -95, 'CA'   )
CREATE FUNCTION dbo.fn_map_fish_list_bylatlon_trial( @lat real, @lon real, @country char(2) )
  RETURNS TABLE 
WITH SCHEMABINDING
AS
RETURN
SELECT v.fish_id, v.fish_name FROM dbo.fish v
    LEFT JOIN dbo.fish_zoo z ON z.fish_id = v.fish_id
    WHERE ( v.fish_Type & 1 ) = 1 -- 1 - sport fish
  	AND ( ISNULL(v.water_type, 0) & 1 ) = 1   -- Freshwater is BIT 1 of a bitmask, not the
                                            -- whole value: a species tagged Freshwater +
                                            -- Clear water (5), + Low velocity (9) or
                                            -- + Saltwater (3, diadromous) carries the bit
                                            -- too. Testing = 1 dropped 6 of the 22
                                            -- eligible sport species on the live database.
                                            -- fish_Type above is already read as a mask.
    AND EXISTS
    ( 
		SELECT TOP 1 1 FROM dbo.fish_location f 
			JOIN dbo.WaterStation w ON (f.station_Id = w.id)
			WHERE f.fish_id = v.fish_id -- AND w.country = @country
 			AND ( w.lat between (@lat-5) AND (@lat+5) )
 			AND ( w.lon between (@lon-5) AND (@lon+5) )
    ) AND z.fish_max_length < 65
GO
---------------------------------------------------------------------------------------------------------------------------------------------
IF OBJECT_ID('dbo.fn_read_fish_edit_list') IS NOT NULL
    DROP function dbo.fn_read_fish_edit_list
GO
-- Habitat row of every fish species: the base (-1/-1) fish_Rule and its real_interval values.
-- Called from FishTracker.Editor.TFishEditor.LoadUnEditedFish (every fish)
--         and FishTracker.Resources.wfFishViewer.LoadHabitat (WHERE fish_id = @fish_id).
-- Inline on purpose: the multi-statement version built every fish into a table variable before the
-- viewer's filter applied, and wfFishViewer.LoadHabitat hit the 30 s command timeout on prod.
-- real_interval PK is (ri_parent_id, ri_type) and UK_fish_Rule allows one base rule per fish, so
-- each join below matches at most one row.
-- 1 - sport, 2 - Coarse, 4 - commersial, 8 - invading
-- select * from dbo.fn_read_fish_edit_list() where fish_id = '6b45fea3-5cbe-4982-89af-c241eb5c6a36'  ORDER BY fish_name ASC
CREATE FUNCTION [dbo].[fn_read_fish_edit_list]()
RETURNS TABLE
WITH SCHEMABINDING
AS
  RETURN
    SELECT f.fish_id, CAST(f.fish_name AS varchar(32)) AS fish_name, CAST(f.fish_latin AS varchar(64)) AS fish_latin
         , CAST(f.alt_Name AS varchar(255)) AS synonims
         , f.food_Type, f.water_type, r.feedsOver, r.habitat
         , tu.ri_min AS tuLD, tu.ri_low AS tuL, tu.ri_avg AS tuC, tu.ri_high AS tuH, tu.ri_max AS tuHD
         , tm.ri_min AS tmLD, tm.ri_low AS tmL, tm.ri_avg AS tmC, tm.ri_high AS tmH, tm.ri_max AS tmHD
         , ox.ri_min AS oxLD, ox.ri_low AS oxL, ox.ri_avg AS oxC, ox.ri_high AS oxH, ox.ri_max AS oxHD
         , ph.ri_min AS phLD, ph.ri_low AS phL, ph.ri_avg AS phC, ph.ri_high AS phH, ph.ri_max AS phHD
         , ve.ri_min AS veL, ve.ri_max AS veH
         , dp.ri_min AS depthMin, dp.ri_max AS depthMax
         , sa.ri_min AS saltL, sa.ri_max AS saltH
         , ni.ri_max AS NitrateH, ni.ri_min AS NitrateL, po.ri_max AS PhosphateH, po.ri_min AS PhosphateL
         , hd.ri_min AS HardnessL, hd.ri_max AS HardnessH
         , CAST(NULL AS int) AS periodStart, CAST(NULL AS int) AS periodEnd
         , CAST(r.editor AS varchar(128)) AS editor, r.locked
         , f.fish_Type, f.fish_ability, f.react_color, f.fish_home_range AS home_range
         , CAST(f.fish_distribution_area AS nvarchar(500)) AS distribution_area, f.stamp
      FROM dbo.fish f
      LEFT JOIN dbo.fish_Rule r      ON r.fish_Id = f.fish_id AND r.periodStart = -1 AND r.periodEnd = -1
      LEFT JOIN dbo.real_interval dp ON dp.ri_parent_id = r.id AND dp.ri_type = 3
      LEFT JOIN dbo.real_interval ph ON ph.ri_parent_id = r.id AND ph.ri_type = 9
      LEFT JOIN dbo.real_interval tm ON tm.ri_parent_id = r.id AND tm.ri_type = 17
      LEFT JOIN dbo.real_interval tu ON tu.ri_parent_id = r.id AND tu.ri_type = 25
      LEFT JOIN dbo.real_interval ox ON ox.ri_parent_id = r.id AND ox.ri_type = 33
      LEFT JOIN dbo.real_interval ve ON ve.ri_parent_id = r.id AND ve.ri_type = 41
      LEFT JOIN dbo.real_interval sa ON sa.ri_parent_id = r.id AND sa.ri_type = 49
      LEFT JOIN dbo.real_interval po ON po.ri_parent_id = r.id AND po.ri_type = 57
      LEFT JOIN dbo.real_interval ni ON ni.ri_parent_id = r.id AND ni.ri_type = 65
      LEFT JOIN dbo.real_interval hd ON hd.ri_parent_id = r.id AND hd.ri_type = 73
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_edit_fish_general' AND xtype = 'IF')
    DROP function dbo.fn_edit_fish_general
GO

-- Called from  FishTracker.Editor.FishGeneral.LoadGeneralFish  and  FishTracker.Resources.wfFishViewer.LoadGeneral
-- SELECT * FROM [dbo].fn_edit_fish_general('a85ebf22-4ab9-4a91-a14a-cef6c8e64d97')
-- Image id must match what the editor tabs (Habitat/Zoology) show: the current picture is
-- dbo.fish_zoo.fish_zoo_image, which sp_add_fish_image repoints on every upload. fish_image_stamp
-- is a USER-ENTERED date (not upload order), so it must NOT drive "which is the latest image";
-- fall back to the newest fish_image by identity (insert order) only when no fish_zoo_image is set.
CREATE FUNCTION [dbo].fn_edit_fish_general( @fish_id varchar(36) )
RETURNS TABLE
WITH SCHEMABINDING
AS
  RETURN
    SELECT TOP 1 f.fish_latin, f.fish_name, f.alt_name AS fish_alt_name, f.descrip AS fish_description, f.uses AS fish_uses
        , ISNULL(f.locked, CONVERT(bit, 0)) AS locked, f.stamp, (select userName from dbo.users where id=f.editor) AS editor
        , f.fish_distribution_area
        , img_id.fish_image_id, img.fish_image_gender, img.fish_image_juvenile
      FROM dbo.fish f
      CROSS APPLY (
          SELECT COALESCE(
              (SELECT TOP 1 fish_zoo_image FROM dbo.fish_zoo  WHERE fish_id = @fish_id AND fish_zoo_image IS NOT NULL),
              (SELECT TOP 1 fish_image_id  FROM dbo.fish_image WHERE fish_id = @fish_id ORDER BY fish_image_id DESC)
          ) AS fish_image_id
      ) img_id
      OUTER APPLY (
          SELECT TOP 1 fi.fish_image_gender, fi.fish_image_juvenile
          FROM dbo.fish_image fi WHERE fi.fish_image_id = img_id.fish_image_id
      ) img
      WHERE f.fish_id = @fish_id
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_cvt_date2bigint' AND xtype = 'FN')
    DROP function dbo.fn_cvt_date2bigint
GO

CREATE function dbo.fn_cvt_date2bigint(@dt datetime2)
returns bigint
WITH SCHEMABINDING
as
begin
    RETURN CAST(convert(varchar(8), @dt, 112) AS BIGINT)*10000 + DATEPART(hour,@dt)*100+DATEPART(minute,@dt)  
end
GO
----------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_getfirstmlifish' AND xtype = 'IF')
    DROP function dbo.fn_getfirstmlifish
GO

-- get fish for station science view related or any first
--     SELECT * FROM dbo.fn_getfirstmlifish('05ME009');
-- SELECT CAST(fish_id AS varchar(36)), fish_name, fish_latin FROM dbo.fn_getfirstmlifish('05MD011')
CREATE function dbo.fn_getfirstmlifish(@mli varchar(64))
  RETURNS TABLE 
WITH SCHEMABINDING
AS
RETURN
    WITH cte AS
    ( 
        SELECT TOP 1 fish_id, w.mli FROM dbo.lake_fish fl 
			JOIN dbo.lake l ON l.lake_id = fl.lake_id 
			JOIN dbo.WaterStation w ON w.lakeid = l.lake_id 
			WHERE w.mli = @mli
			ORDER BY fl.stamp DESC
    )
	SELECT fish_id, fish_name, fish_latin FROM dbo.fish WHERE fish_id IN (SELECT fish_id FROM cte)
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_EditLakeLink' AND xtype = 'IF')
    DROP function dbo.fn_EditLakeLink
GO

-- get fish for station science view related or any first
--     SELECT * FROM dbo.fn_EditLakeLink('45c0706e-d3aa-47eb-80b1-3f4712817916', 16);
CREATE function dbo.fn_EditLakeLink(@lake uniqueidentifier, @type int)
  RETURNS TABLE 
WITH SCHEMABINDING
AS
RETURN
SELECT TOP 1 lake_name, tname, lake_id, t_id, side, zone, country, county, state, city, elevation, location, descript, district, municipality, region, lat, lon 
FROM (
    SELECT 1 AS code, m.lake_name, l.lake_name AS tname, l.lake_id, m.lake_id AS t_id, t.side, t.zone, t.country, t.county, t.state, t.city, t.elevation, t.location, t.descript, t.district, t.municipality, t.region, t.lat, t.lon
        FROM dbo.lake l 
            JOIN dbo.Tributaries t ON l.lake_id = t.main_lake_id AND t.lake_id <> t.main_lake_id 
            JOIN dbo.lake m ON m.lake_id = t.lake_id 
        WHERE l.lake_id=@lake AND side = @type
    UNION 
    SELECT 2, l.lake_name, l.lake_name AS tname, l.lake_id, l.lake_id AS t_id, t.side, t.zone, t.country, t.county, t.state, t.city, t.elevation, t.location, t.descript, t.district, t.municipality, t.region, t.lat, t.lon
        FROM dbo.lake l 
            JOIN dbo.Tributaries t ON l.lake_id = t.main_lake_id AND t.lake_id = t.main_lake_id 
        WHERE l.lake_id=@lake AND side = @type
)x ORDER BY code
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_through_river' AND xtype = 'FN')
    DROP function dbo.fn_lake_through_river
GO

-- The single watercourse (river/stream/creek/canal, locType 2/4/64/128) that flows THROUGH the
-- given lake/pond/reservoir (locType 1/8/8192). "Through" is a Tributaries side=2 row with
-- Main_Lake_id = the watercourse and Lake_id = the lake. A watercourse passing through a lake is
-- the water entering and leaving it, so it IS that lake's source and mouth point.
-- Returns NULL when the water body has no through-watercourse, has more than one distinct
-- through-watercourse (ambiguous - the caller must not guess), or is not a lake/pond/reservoir.
-- Caller: FishTracker.Editor.EditLakeLink.ButtonSubmit_Click (auto-fill of an empty Source/Mouth point).
--     SELECT dbo.fn_lake_through_river('45c0706e-d3aa-47eb-80b1-3f4712817916');
CREATE function dbo.fn_lake_through_river(@lake uniqueidentifier)
RETURNS uniqueidentifier
WITH SCHEMABINDING
AS
BEGIN
    DECLARE @river uniqueidentifier =
    (
        SELECT CASE WHEN COUNT(DISTINCT t.Main_Lake_id) = 1
                    THEN CAST(MIN(CAST(t.Main_Lake_id AS varchar(36))) AS uniqueidentifier) END
        FROM dbo.Tributaries t
            JOIN dbo.Lake r ON r.lake_id = t.Main_Lake_id AND r.locType IN (2,4,64,128)
            JOIN dbo.Lake l ON l.lake_id = t.Lake_id      AND l.locType IN (1,8,8192)
        WHERE t.side = 2 AND t.Lake_id = @lake
    );
    RETURN @river;
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_river_through_lakes' AND xtype = 'IF')
    DROP function dbo.fn_river_through_lakes
GO

-- The lakes/ponds/reservoirs (locType 1/8/8192) that the given watercourse (river/stream/creek/
-- canal, locType 2/4/64/128) is recorded as flowing THROUGH — the reverse of fn_lake_through_river.
-- "Through" is a Tributaries side=2 row with Main_Lake_id = the watercourse, Lake_id = the lake.
-- Caller: FishTracker.Resources.wfRiverViewer.BuildThroughLakesNote (the "Lake through" line on the
-- river view's Course section).
--     SELECT * FROM dbo.fn_river_through_lakes('45c0706e-d3aa-47eb-80b1-3f4712817916');
CREATE function dbo.fn_river_through_lakes(@river uniqueidentifier)
  RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
    SELECT DISTINCT l.lake_id, l.lake_name
        FROM dbo.Tributaries t
            JOIN dbo.Lake r ON r.lake_id = t.Main_Lake_id AND r.locType IN (2,4,64,128)
            JOIN dbo.Lake l ON l.lake_id = t.Lake_id      AND l.locType IN (1,8,8192)
        WHERE t.side = 2 AND t.Main_Lake_id = @river
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_EditTributary' AND xtype = 'IF')
    DROP function dbo.fn_EditTributary
GO

-- get fish for station science view related or any first
--     SELECT * FROM dbo.fn_EditTributary('C0A2F9E8-1BC5-4431-9ED3-FAACF857E6EC');
CREATE function dbo.fn_EditTributary(@lake uniqueidentifier)
  RETURNS TABLE 
WITH SCHEMABINDING
AS
RETURN
SELECT ROW_NUMBER() OVER (ORDER BY  lake_name ASC) AS num, lake_name, Lake_id, side, country, state, zone, id, lat, lon
    FROM
    (
        SELECT v.lake_name, t.Lake_id, side, t.country, t.state, t.zone, t.id, t.lat, t.lon
            FROM dbo.Tributaries t
                JOIN dbo.Lake l ON l.lake_id = t.Main_Lake_id JOIN dbo.Lake v ON v.lake_id = t.Lake_id
                WHERE Main_Lake_id = @lake AND side NOT IN (16, 32) 
                   OR ( t.Lake_id = @lake AND t.side = 1) 
                   OR ( t.Lake_id = @lake AND t.side in (4,8))
    )x
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_SubTributary' AND xtype = 'IF')
    DROP function dbo.fn_SubTributary
GO

-- get fish for station science view related or any first
--     SELECT * FROM dbo.fn_SubTributary('C0A2F9E8-1BC5-4431-9ED3-FAACF857E6EC');
CREATE function dbo.fn_SubTributary(@lake uniqueidentifier)
  RETURNS TABLE 
WITH SCHEMABINDING
AS
RETURN
SELECT ROW_NUMBER() OVER (ORDER BY  lake_name ASC) AS num, lake_name, Lake_id, side, country, state, zone, id, lat, lon
    FROM
    (
        SELECT l.lake_name, l.Lake_id, side, t.country, t.state, t.zone, t.id, t.lat, t.lon
            FROM dbo.Tributaries t
                JOIN dbo.Lake l ON l.lake_id = t.main_Lake_id
                WHERE t.Lake_id = @lake AND side IN (16, 32, (16 | 1), (16 | 2), (32 | 1), (32 | 2))
    )x
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_EditLakeFish' AND xtype IN ('IF', 'TF'))
    DROP function dbo.fn_EditLakeFish
GO

-- get fish for station science view related or any first
--     SELECT * FROM dbo.fn_EditLakeFish('fc0d917b-d053-11d8-92e2-080020a0f4c9');
CREATE function dbo.fn_EditLakeFish(@lake uniqueidentifier)
RETURNS @TBL TABLE ( sid int not null primary key, fish_name sysname, fish_id uniqueidentifier, link nvarchar(2048), source_type int, type int )
WITH SCHEMABINDING
AS
BEGIN
    INSERT INTO @tbl
    SELECT t.sid, fish_name, t.fish_id, t.link, probability_source_type, null
        FROM dbo.lake_fish  t
        JOIN dbo.Lake l ON l.lake_id = t.Lake_id 
            JOIN dbo.fish v ON v.fish_id = t.fish_id
            JOIN dbo.fish_zoo z ON v.fish_id = z.fish_id
        WHERE t.Lake_id = @lake;
    -- select highest priority
    ;WITH cte AS 
    (
        SELECT fish_id, MAX(source_type) AS source_type FROM @tbl GROUP BY fish_id HAVING COUNT(*) > 1
    )
        DELETE FROM @tbl WHERE sid IN 
            ( SELECT MAX(sid) FROM ( SELECT t.sid, t.fish_id FROM cte JOIN @tbl t 
				ON t.fish_id = cte.fish_id AND t.source_type=cte.source_type )z GROUP BY fish_id HAVING COUNT(*) = 1 );
    -- remove duplicates with empty link
    ;WITH cte AS
    (
        SELECT fish_id FROM @tbl GROUP BY fish_id HAVING COUNT(*) > 1
    )
    DELETE FROM @tbl WHERE sid IN 
    ( SELECT t.sid FROM cte JOIN @tbl t ON t.fish_id = cte.fish_id WHERE link IS NULL );

    UPDATE t SET type = fish_type FROM @TBL t JOIN dbo.fish ON t.fish_id = fish.fish_id
    RETURN;        
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_GetCloseLake' AND xtype = 'IF')
    DROP function dbo.fn_GetCloseLake
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_GetLakeRegulations' AND xtype = 'IF')
    DROP function dbo.fn_GetLakeRegulations
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_GetAllLakeZones' AND xtype = 'IF')
    DROP function dbo.fn_GetAllLakeZones
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_GetAllLakeStates' AND xtype = 'IF')
    DROP function dbo.fn_GetAllLakeStates
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_ViewTributary' AND xtype = 'TF')
    DROP function dbo.fn_ViewTributary
GO
-- get fish for station science view related or any first
--     SELECT * FROM dbo.fn_ViewTributary('a6c730df-2892-e811-9104-00155d007b12', 0, 256);
--     SELECT * FROM dbo.fn_ViewTributary('00000000-0000-0000-0000-000000000000', 0, 256);
--     SELECT * FROM dbo.fn_ViewTributary('0c55ba0c-849c-20c3-9b46-02ad5bdf9847', 0, 256);
-- used in wfRiverViewer : LoadTributary(Guid lakeid)

CREATE function dbo.fn_ViewTributary( @lake uniqueidentifier, @istrial int, @rowcount int )
  RETURNS @TBL TABLE (num int not null, lake_name sysname, locType int, Lake_id uniqueidentifier, way varchar(36)
    , closest int, reviewed int
    , lat float, lon float, nrows int not null, source_district nvarchar(255), mouth_district nvarchar(255)
    , source_country char(2), mouth_country char(2), source_state nvarchar(64), mouth_state nvarchar(64), source_zone int, mouth_zone int)
WITH SCHEMABINDING
AS
BEGIN
	;WITH cte AS
	(
		SELECT ROW_NUMBER() OVER (ORDER BY  y.Lake_id ASC) AS num, y.Lake_id, y.side, y.coast, y.type, v.source_id, v.mouth_id  FROM
		(
			SELECT  Lake_id, side, NULL AS coast, 0 AS type FROM dbo.Tributaries t WHERE  t.Main_Lake_id = @lake 
			UNION ALL
			SELECT  Main_Lake_id, CASE WHEN side = 32 THEN 16 WHEN side=16 THEN 32 ELSE side END, coast, 1 AS type 
                FROM dbo.Tributaries t WHERE t.Lake_id = @lake 
		)y, dbo.vw_lake v WHERE v.lake_id = @lake
	)
    INSERT INTO @TBL
	SELECT num, lake_name, locType, Lake_id, way, 0 as closest, 0 as reviewed, lat, lon, nrows, source_district, mouth_district
	 , source_country, mouth_country, source_state, mouth_state, source_zone, mouth_zone FROM
	(
		SELECT num, m.lake_name, m.locType, m.Lake_id, way
		, CASE WHEN way = 'Outflow' THEN  m.source_lat ELSE m.mouth_lat END AS lat
		, CASE WHEN way = 'Outflow' THEN  m.source_lon ELSE m.mouth_lon END AS lon
		, COUNT(*) OVER () as nrows
		  , m.source_district, m.mouth_district, m.source_country, m.mouth_country, m.source_state, m.mouth_state, m.source_zone, m.mouth_zone
		FROM 
		(
			SELECT ROW_NUMBER() OVER (ORDER BY  lake_name ASC) AS num, lake_name, Lake_id, way
				FROM
				(
					SELECT DISTINCT t.Lake_id, lake_name
					, CASE WHEN side = 16 THEN CASE WHEN source_id <> t.Lake_id then 'Inflow' ELSE 'Source' END
						   WHEN side = 32 THEN CASE WHEN mouth_id  <> t.Lake_id then 'Outflow'ELSE 'Mouth' END
						   WHEN side = 16 AND coast = 'L'   then 'Left' 
						   WHEN side = 16 AND coast = 'R'   then 'Right' 
						   WHEN side = 1  then 'Linked'
						   WHEN  side = 4 then 'Inflow' 
						   WHEN  side = 8 then 'Outflow' 
						   WHEN  side = 2 then 'Throw' 
						   END as way 
					FROM 
					(
						SELECT num, Lake_id, side, coast, type, source_id, mouth_id FROM cte WHERE num IN
							(
							   SELECT num FROM cte
								EXCEPT
							   SELECT num FROM cte WHERE side IN (16, 32) AND lake_id IN ( SELECT lake_id FROM cte GROUP BY lake_id HAVING COUNT(*) = 3 )
							) AND Lake_id <> @lake
					)t
					 JOIN dbo.Lake l ON t.Lake_id = l.Lake_id  
					 WHERE t.Lake_id <> @lake
				)x WHERE way IS NOT NULL
		)y JOIN dbo.vw_lake m ON m.lake_id = y.lake_id
	)q  WHERE  @isTrial = 1 AND locType <> 64 AND nrows > 20 
        OR @isTrial = 1 AND nrows <= 20 
	    OR (@isTrial = 0)
    RETURN
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_EditLakeFish' AND xtype = 'TF')
    DROP function dbo.fn_EditLakeFish
GO

-- get fish for station science view related or any first
--     SELECT * FROM dbo.fn_EditLakeFish('fcdf62d3-f1b3-4715-bfca-78dcf0e3a4c5');
CREATE function dbo.fn_EditLakeFish(@lake uniqueidentifier)
RETURNS @TBL TABLE ( sid int not null primary key, fish_name sysname, fish_id uniqueidentifier, link nvarchar(2048), source_type int, status tinyint )
WITH SCHEMABINDING
AS
BEGIN
    INSERT INTO @tbl
    SELECT t.sid, fish_name, t.fish_id, t.link, probability_source_type, t.status
        FROM dbo.lake_fish  t
        JOIN dbo.Lake l ON l.lake_id = t.Lake_id 
            JOIN dbo.fish v ON v.fish_id = t.fish_id
            JOIN dbo.fish_zoo z ON v.fish_id = z.fish_id
        WHERE t.Lake_id = @lake;
    -- select highest priority
    ;WITH cte AS 
    (
        SELECT fish_id, MAX(source_type) AS source_type FROM @tbl GROUP BY fish_id HAVING COUNT(*) > 1
    )
        DELETE FROM @tbl WHERE sid IN 
            ( SELECT MAX(sid) FROM ( SELECT t.sid, t.fish_id FROM cte JOIN @tbl t ON t.fish_id = cte.fish_id AND t.source_type=cte.source_type )z GROUP BY fish_id HAVING COUNT(*) = 1 );
    -- remove duplicates with empty link
    ;WITH cte AS
    (
        SELECT fish_id FROM @tbl GROUP BY fish_id HAVING COUNT(*) > 1
    )
    DELETE FROM @tbl WHERE sid IN 
    ( SELECT t.sid FROM cte JOIN @tbl t ON t.fish_id = cte.fish_id WHERE link IS NULL );
    RETURN;        
END
GO

--------------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_fish' AND xtype = 'FN')
    DROP function dbo.fn_lake_fish
GO


/******
 * get fish data related to lake
 * used for fish editor at lake/river
 *
 * Author: K.T.
 * INPUT PARAMETERS:
 *
 *    @lake uniqueidentifier        -- lake id
 *
 *    Usage:    
                SELECT dbo.fn_lake_fish('d3ddad1e-d054-11d8-92e2-080020a0f4c9');
 */
CREATE  function dbo.fn_lake_fish(@lake uniqueidentifier)
RETURNS XML
WITH SCHEMABINDING
AS
BEGIN
    DECLARE @TBL TABLE (
      sid int not null primary key
    , fish_name sysname
    , fish_id uniqueidentifier
    , link nvarchar(2048)
    , source_type int
    , type int, last_catch date
    , status tinyint );

    INSERT INTO @tbl
    SELECT t.sid, fish_name, t.fish_id, t.link, probability_source_type, null, CAST(t.last_catch AS DATE), t.status
        FROM dbo.lake_fish  t
        JOIN dbo.Lake l ON l.lake_id = t.Lake_id 
            JOIN dbo.fish v ON v.fish_id = t.fish_id
            JOIN dbo.fish_zoo z ON v.fish_id = z.fish_id
        WHERE t.Lake_id = @lake;
    -- select highest priority
    ;WITH cte AS 
    (
        SELECT fish_id, MAX(source_type) AS source_type FROM @tbl GROUP BY fish_id HAVING COUNT(*) > 1
    )
        DELETE FROM @tbl WHERE sid IN 
            ( SELECT MAX(sid) FROM ( SELECT t.sid, t.fish_id FROM cte JOIN @tbl t 
				ON t.fish_id = cte.fish_id AND t.source_type=cte.source_type )z GROUP BY fish_id HAVING COUNT(*) = 1 );
    -- remove duplicates with empty link
    ;WITH cte AS
    (
        SELECT fish_id FROM @tbl GROUP BY fish_id HAVING COUNT(*) > 1
    )
    DELETE FROM @tbl WHERE sid IN 
    ( SELECT t.sid FROM cte JOIN @tbl t ON t.fish_id = cte.fish_id WHERE link IS NULL );

    UPDATE t SET type = fish_type FROM @TBL t JOIN dbo.fish ON t.fish_id = fish.fish_id

    DECLARE @result XML =
    (SELECT noFish, is_fishing_prohibited, isFish, fishing, lake_name, Lake_id, Reviewed, 
        (SELECT sid, fish_name, fish_id, link, source_type, type, last_catch, status FROM @TBL [fish] ORDER BY fish_name ASC FOR XML AUTO, TYPE)
        FROM dbo.lake WHERE lake_id = @lake FOR XML AUTO); 

    RETURN @result;        
END
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_EditLakeHelpList' AND xtype = 'IF')
    DROP function dbo.fn_EditLakeHelpList
GO

-- gives suggested fished for LakeFish Editor
-- SELECT * FROM dbo.fn_EditLakeHelpList( '0c49aa05-849c-20c3-ed12-b67a8b7cc629' )
CREATE function dbo.fn_EditLakeHelpList( @lake uniqueidentifier )
  RETURNS TABLE 
WITH SCHEMABINDING
AS
RETURN
SELECT sid, f.fish_id, fish_name, l.created FROM 
(
    SELECT fish_id, created FROM 
    ( 
        SELECT TOP 100 fish_id, MAX(created) AS created FROM dbo.lake_fish WHERE lake_id <> @lake 
		    GROUP BY fish_id ORDER BY created DESC 
    ) x 
	WHERE NOT EXISTS (SELECT 1 FROM dbo.lake_fish l WHERE l.lake_Id =  @lake AND l.fish_id = x.fish_id)
)l JOIN dbo.fish f ON l.fish_id = f.fish_id 
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_LocType' AND xtype = 'IF')
    DROP function dbo.fn_LocType
GO
/*
   display water types for river list for trial ar registred users
   -- gives suggested fished for LakeFish Editor
-- SELECT * FROM dbo.fn_LocType( 'CA', 0 )
*/
CREATE function dbo.fn_LocType( @country char(2), @trial bit )
  RETURNS TABLE 
WITH SCHEMABINDING
AS
RETURN
SELECT locType, CAST(COUNT(*) AS int) AS cnt FROM dbo.lake l where locType IN (1, 2 ) AND @trial = 1
	AND EXISTS (SELECT 1 FROM dbo.Tributaries t WHERE t.Main_Lake_id = l.lake_id AND country = @country) GROUP BY locType  
UNION ALL
SELECT locType, CAST(COUNT(*) AS int) AS cnt FROM  dbo.lake l where locType IN (1, 2, 4, 8, 32, 64, 128, 8192 ) AND @trial = 0
	AND EXISTS (SELECT 1 FROM dbo.Tributaries t WHERE t.Main_Lake_id = l.lake_id AND country = @country) GROUP BY locType  
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_ANSII2CODE' AND xtype = 'IF')
    DROP function dbo.fn_ANSII2CODE
GO
/*
	convert unicode symbols as list of codes
	Usage: SELECT * FROM dbo.fn_ANSII2CODE( N'preved medved')
	Execute result : as SELECT NCHAR(73)+NCHAR(110)+NCHAR(105)
*/
CREATE FUNCTION dbo.fn_ANSII2CODE( @value sysname )
RETURNS TABLE
AS
  RETURN 
	WITH cte AS
	( 
		select CAST(UNICODE(substring(a.b, v.number+1, 1)) AS varchar(16)) AS value from (select b FROM (VALUES (@value))x(b)) a 
			join master.dbo.spt_values v on v.number < len(a.b) where v.type = 'P'
	)
	SELECT 'NCHAR(' + (SELECT STRING_AGG(value, ')+NCHAR(') AS state_code FROM cte) + ')' AS value
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_GetCloseLake' AND xtype = 'IF')
    DROP function dbo.fn_GetCloseLake
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetCloseByLatLon' AND xtype = 'IF')
    DROP function dbo.GetCloseByLatLon
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetCloseByDistance' AND xtype = 'IF')
    DROP function dbo.GetCloseByDistance
GO
/*
    Get closetst lakes near point with a distance
    select top 15 lake_id, closest from dbo.GetCloseByDistance( 46.9187080460205, -82.2112350422363, 1)
 */
CREATE function GetCloseByDistance( @lat float, @lon float, @distance int)
  RETURNS TABLE 
WITH SCHEMABINDING
AS
RETURN
    select lake_id, main_lake_id, @distance as closest from dbo.Tributaries 
        where lat > 0 and lon < 0 
            and (lat > (@lat - (0.01 * @distance)) and lat < (@lat + (0.01 * @distance))) 
            and (lon < (@lon + (0.01 * @distance)) and lon > (@lon - (0.01 * @distance))) 
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_GetCloseLake' AND xtype = 'IF')
    DROP function dbo.fn_GetCloseLake
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetCloseByLatLon' AND xtype = 'IF')
    DROP function dbo.GetCloseByLatLon
GO
/*
    Get closetst lakes near point
    select top 15 lake_id, closest from dbo.GetCloseByLatLon( 46.9187080460205, -82.2112350422363 )
 */
CREATE function GetCloseByLatLon( @lat float, @lon float )
  RETURNS TABLE 
WITH SCHEMABINDING
AS
RETURN
    select TOP 15 lake_id, MIN(closest) as closest from 
    (
        select top 15 lake_id, closest from dbo.GetCloseByDistance( @lat, @lon, 1)
        union 
        select top 15 main_lake_id, closest from dbo.GetCloseByDistance( @lat, @lon, 1)
        union all
        select top 15 lake_id, closest from dbo.GetCloseByDistance( @lat, @lon, 5)
        union 
        select top 15 main_lake_id, closest from dbo.GetCloseByDistance( @lat, @lon, 5)
        union all
        select top 15 lake_id, closest from dbo.GetCloseByDistance( @lat, @lon, 10)
        union 
        select top 15 main_lake_id, closest from dbo.GetCloseByDistance( @lat, @lon, 10)
        union all
        select top 15 lake_id, closest from dbo.GetCloseByDistance( @lat, @lon, 20)
        union 
        select top 15 main_lake_id, closest from dbo.GetCloseByDistance( @lat, @lon, 20)
    )x  group by lake_id ORDER BY closest ASC

GO
--------------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_GetCloseLake' AND xtype = 'IF')
    DROP function dbo.fn_GetCloseLake
GO
/* 
 select * from dbo.fn_GetCloseLake( '0c5e1097-849c-20c3-04f0-7bdd1e0a5ee5' )
 Used in river view aspx page as close by rivers
 */
CREATE FUNCTION dbo.fn_GetCloseLake( @lakeId uniqueidentifier, @istrial int, @rowcount int )
  RETURNS TABLE 
WITH SCHEMABINDING
AS
RETURN
    SELECT num, lake_id, lake_name, lat, lon, closest, locType, reviewed FROM
	(
		SELECT TOP 256 ROW_NUMBER() OVER (ORDER BY closest ASC) AS num, v.lake_id, v.lake_name, lat, lon, y.closest, locType
		, CASE WHEN v.reviewed IS NULL OR v.reviewed = 0 THEN 0 ELSE 1 END AS reviewed 
		FROM
		(
			SELECT x.lake_id, MIN(x.closest) AS closest FROM dbo.fn_ViewTributary(@lakeId, @istrial, @rowcount) cross apply  dbo.GetCloseByLatLon( lat, lon ) x 
				WHERE NOT EXISTS ( SELECT 1 FROM dbo.fn_ViewTributary(@lakeId, @isTrial, @rowcount) z WHERE x.lake_id = z.lake_id )
				group by x.lake_id
		)y JOIN dbo.vw_lake v ON v.lake_id = y.lake_id
		WHERE v.lake_id <> @lakeId 
	)z WHERE num <  @rowcount
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_GetLakeRegulations' AND xtype = 'IF')
    DROP function dbo.fn_GetLakeRegulations
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_GetAllLakeStates' AND xtype = 'IF')
    DROP function dbo.fn_GetAllLakeStates
GO
/* 
 select * from dbo.fn_GetAllLakeStates( '0c369d7b-849c-20c3-6274-0fd28a9dbbf4' )
 select * FROM dbo.fn_ViewTributary('0c369d7b-849c-20c3-6274-0fd28a9dbbf4', 0)
 River may flow throw several states and counters, function retuns all of them
 */
CREATE FUNCTION dbo.fn_GetAllLakeStates( @lakeId uniqueidentifier )
  RETURNS TABLE 
WITH SCHEMABINDING
AS
RETURN
    WITH cte ( country, state ) AS
    (
        SELECT source_country, source_state FROM dbo.fn_ViewTributary(@lakeId, 0, 256)
        UNION
        SELECT mouth_country, mouth_state FROM dbo.fn_ViewTributary(@lakeId, 0, 256)
    )SELECT DISTINCT country, state FROM cte WHERE  country IS NOT NULL OR state  IS NOT NULL
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_GetLakeRegulations' AND xtype = 'IF')
    DROP function dbo.fn_GetLakeRegulations
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_GetAllLakeZones' AND xtype = 'IF')
    DROP function dbo.fn_GetAllLakeZones
GO
/* 
 select * from dbo.fn_GetAllLakeZones( '0c369d7b-849c-20c3-6274-0fd28a9dbbf4' )
 select * FROM dbo.fn_ViewTributary('0c369d7b-849c-20c3-6274-0fd28a9dbbf4', 0)
 River may flow throw several fishing zones: the zones of the water body's own source and mouth
 (Tributaries side 16/32 of this water body -- what /add-zone and set_water_body_zone write; fn_ViewTributary
 leaves the water body itself out, so before 2026-12-15 these were missing) plus the source/mouth zones of the
 water bodies linked to it (fn_ViewTributary).
 A zone number belongs to one province/state (Ontario FMZ 10 is not Quebec zone 10), so each zone comes with
 the country and state of the end it was read from; a regulation applies only when zone_id AND state match.
 Callers: fn_GetLakeRegulations, fn_lake_regulation_editor_rules, fn_lake_regulation_view_rules,
 fishfind-frontend Resources/wfRiverViewRegulations.aspx.cs (zone badge).
 */
CREATE FUNCTION dbo.fn_GetAllLakeZones( @lakeId uniqueidentifier )
  RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
    WITH cte ( zone_id, country, state ) AS
    (
        SELECT zone, Country, State FROM dbo.Tributaries WHERE Main_Lake_id = @lakeId AND side IN (16, 32)
        UNION
        SELECT source_zone, source_country, source_state FROM dbo.fn_ViewTributary(@lakeId, 0, 256)
        UNION
        SELECT mouth_zone, mouth_country, mouth_state FROM dbo.fn_ViewTributary(@lakeId, 0, 256)
    )SELECT DISTINCT zone_id, country, CAST(state AS char(2)) AS state FROM cte WHERE zone_id IS NOT NULL
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_GetLakeRegulations' AND xtype = 'IF')
    DROP function dbo.fn_GetLakeRegulations
GO
/*
 select * from dbo.fn_GetLakeRegulations( '0c369d7b-849c-20c3-6274-0fd28a9dbbf4' )
 Each River has list of EFFECTIVE (visible) regulations for the water body.

 Resolution (see aspnet/Editor/REGULATIONS.md):
   subject = (fish_id, regulations_part, resident_type)
   1) Collect candidates at 3 levels:
        level 1  lake-specific  (Lake_id = @lake_id)
        level 2  zone-wide      (Lake_id NULL, zone + state in the lake's zones) -- fish rules gated by lake_fish
        level 3  state fallback (Lake_id NULL, zone_id NULL, state in the lake's states)
   2) Specificity: per subject keep the most specific level present (lake < zone < state).
   3) Year version: per subject keep only the newest reg_year (older years stay in the table
      as history but are NOT effective). Split-season rows of the winning year all survive.
 */
CREATE FUNCTION dbo.fn_GetLakeRegulations( @lake_id uniqueidentifier )
  RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
    WITH candidates AS
    (
        -- level 1: lake-specific
        SELECT 1 AS level, r.regulations_id, r.regulations_part, r.state, r.zone_id, r.Lake_id, r.fish_id, r.chain, r.reg_year
             , r.regulations_date_start, r.regulations_start, r.regulations_date_end, r.regulations_end
             , r.regulations_sport, r.regulations_sport_text, r.regulations_consr, r.regulations_consr_text
             , r.possession_sport, r.possession_consr, r.min_length_cm, r.slot_min_cm, r.slot_max_cm
             , r.slot_over_limit, r.method_flags, r.resident_type, r.regulations_code, r.regulations_link, r.regulations_stamp, r.regulations_text
            FROM dbo.regulations r
            WHERE r.Lake_id = @lake_id
        UNION ALL
        -- level 2: zone-wide; a fish rule shows only if the fish is confirmed on this water body
        SELECT 2 AS level, r.regulations_id, r.regulations_part, r.state, r.zone_id, r.Lake_id, r.fish_id, r.chain, r.reg_year
             , r.regulations_date_start, r.regulations_start, r.regulations_date_end, r.regulations_end
             , r.regulations_sport, r.regulations_sport_text, r.regulations_consr, r.regulations_consr_text
             , r.possession_sport, r.possession_consr, r.min_length_cm, r.slot_min_cm, r.slot_max_cm
             , r.slot_over_limit, r.method_flags, r.resident_type, r.regulations_code, r.regulations_link, r.regulations_stamp, r.regulations_text
            FROM dbo.regulations r
            -- zone numbers are per province/state: the zone AND its state must both match
            WHERE EXISTS ( SELECT 1 FROM dbo.fn_GetAllLakeZones( @lake_id ) z WHERE z.zone_id = r.zone_id AND z.state = r.state )
              AND r.Lake_id IS NULL
              AND ( r.fish_id IS NULL
                    OR EXISTS ( SELECT 1 FROM dbo.lake_fish lf WHERE lf.lake_Id = @lake_id AND lf.fish_Id = r.fish_id ) )
        UNION ALL
        -- level 3: state fallback
        SELECT 3 AS level, r.regulations_id, r.regulations_part, r.state, r.zone_id, r.Lake_id, r.fish_id, r.chain, r.reg_year
             , r.regulations_date_start, r.regulations_start, r.regulations_date_end, r.regulations_end
             , r.regulations_sport, r.regulations_sport_text, r.regulations_consr, r.regulations_consr_text
             , r.possession_sport, r.possession_consr, r.min_length_cm, r.slot_min_cm, r.slot_max_cm
             , r.slot_over_limit, r.method_flags, r.resident_type, r.regulations_code, r.regulations_link, r.regulations_stamp, r.regulations_text
            FROM dbo.regulations r
            JOIN dbo.fn_GetAllLakeStates( @lake_id ) z ON r.state = z.state
            WHERE r.Lake_id IS NULL AND r.zone_id IS NULL
    ),
    -- keep, per subject, only rows at the most specific level present
    -- (SELECT * is disallowed under SCHEMABINDING, so columns are listed explicitly)
    best_level AS
    (
        SELECT c.level, c.regulations_id, c.regulations_part, c.state, c.zone_id, c.Lake_id, c.fish_id, c.chain, c.reg_year
             , c.regulations_date_start, c.regulations_start, c.regulations_date_end, c.regulations_end
             , c.regulations_sport, c.regulations_sport_text, c.regulations_consr, c.regulations_consr_text
             , c.possession_sport, c.possession_consr, c.min_length_cm, c.slot_min_cm, c.slot_max_cm
             , c.slot_over_limit, c.method_flags, c.resident_type, c.regulations_code, c.regulations_link, c.regulations_stamp, c.regulations_text
             , MIN(c.level) OVER ( PARTITION BY c.fish_id, c.regulations_part, c.resident_type ) AS lvl_keep
            FROM candidates c
    ),
    -- of those, keep only the newest year (older years remain in the table but are not effective)
    best_year AS
    (
        SELECT b.regulations_id, b.regulations_part, b.state, b.zone_id, b.Lake_id, b.fish_id, b.chain, b.reg_year
             , b.regulations_date_start, b.regulations_start, b.regulations_date_end, b.regulations_end
             , b.regulations_sport, b.regulations_sport_text, b.regulations_consr, b.regulations_consr_text
             , b.possession_sport, b.possession_consr, b.min_length_cm, b.slot_min_cm, b.slot_max_cm
             , b.slot_over_limit, b.method_flags, b.regulations_code, b.regulations_link, b.regulations_stamp, b.regulations_text
             , MAX(b.reg_year) OVER ( PARTITION BY b.fish_id, b.regulations_part, b.resident_type ) AS yr_keep
            FROM best_level b
            WHERE b.level = b.lvl_keep
    )
    SELECT regulations_id, regulations_part, state, zone_id, Lake_id, fish_id, chain, reg_year
         , regulations_date_start, regulations_start, regulations_date_end, regulations_end
         , regulations_sport, regulations_sport_text, regulations_consr, regulations_consr_text
         , possession_sport, possession_consr
         , min_length_cm, slot_min_cm, slot_max_cm, slot_over_limit, method_flags
         , regulations_code, regulations_link, regulations_stamp, regulations_text
        FROM best_year
        WHERE reg_year = yr_keep
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.types WHERE is_table_type = 1 AND name = 't_xmltype')
    DROP type t_xmltype
GO

CREATE TYPE t_xmltype AS TABLE (id int not null identity(1,1), name sysname UNIQUE, value varchar(255));
GO
-------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------- 
 IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_data2cdata' AND xtype = 'FN')
    DROP function dbo.fn_data2cdata ;
GO
/******
 * convert string to CDATA section
 *
 * INPUT PARAMETERS:
 *
 *    @root         sysname       -- node name
 *    @root         sysname       -- attribute name
 *    @root         sysname       -- attribute value
 *    @data         nvarchar(max) -- unicode data
 *
 *    Usage:    declare @v t_xmltype; insert into @v values ('name', 'test') ;
                SELECT dbo.fn_data2cdata(N'node', N'<test!>', @v) as val;
 */
CREATE function dbo.fn_data2cdata( @root sysname, @atrname sysname, @atrguid uniqueidentifier, @data nvarchar(max) )
RETURNS nvarchar(max)
AS
BEGIN
    DECLARE @rst nvarchar(max) = '';

    IF NULLIF(TRIM(@data), '') IS NOT NULL 
    BEGIN
        select @rst  = CAST(val As nvarchar(max)) from 
        (
            select * from 
            (
                SELECT 1 AS Tag, 0 AS Parent, null AS [Az-aZ!1], null AS [Az-aZ!2], null AS [Az-aZ!2!CDATA]
                UNION ALL
                SELECT 2, 1, null, null, @data
            ) t FOR XML EXPLICIT, BINARY BASE64
        )x(val);

        SET @rst = REPLACE( REPLACE( @rst, N'<Az-aZ/>', N''), N'<Az-aZ ',N'');
        SET @rst = REPLACE( @rst, N'<Az-aZ>', N'');
        SET @rst = REPLACE( @rst, N'CDATA="', N'<![CDATA[' );
        SET @rst = REPLACE( @rst, N'"/></Az-aZ>', N']]>');

        SET @rst = N'<' + @root + N' name="' + @atrname + N'"' 
        + CASE WHEN @atrguid IS NULL THEN N'' ELSE N' guid="' + CAST(@atrguid AS char(36)) + '"'  END
        + N'>' +  @rst + N'</' + @root + '>';
    END;

    RETURN @rst;
END
GO
 -- declare @v t_xmltype; insert into @v values ('name', 'test'), ('result', 'passed') ;
 -- SELECT dbo.fn_data2cdata(N'node', N'name', N'test', CAST(N'<test!>' AS varbinary(max))) as val;
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
 IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_xml_tributary' AND xtype = 'FN')
    DROP function dbo.fn_xml_tributary ;
GO
/*
SELECT * FROM dbo.fn_ViewTributary('0c417be9-849c-20c3-1acf-10a55233029a', 0)
SELECT dbo.fn_xml_tributary('fcb82e5c-9bc4-4179-a962-abf98c6c4fff', 1 )
SELECT doc FROM dbo.fn_lake_view_info('fcb82e5c-9bc4-4179-a962-abf98c6c4fff')
*/
CREATE function dbo.fn_xml_tributary(@lake_id uniqueidentifier, @header bit)
RETURNS nvarchar(max)
AS
BEGIN
    DECLARE @main nvarchar(max)
          , @source_district nvarchar(255)
          , @mouth_district nvarchar(255)
          , @lake_name nvarchar(128);

    ;WITH TributaryData AS
    (
        SELECT lake_id
             , way
             , FORMAT(CONVERT(float, lat), '0.############') AS lat  -- Convert to float before formatting
             , FORMAT(CONVERT(float, lon), '0.############') AS lon  -- Convert to float before formatting
             , source_country
             , mouth_country
             , REPLACE(lake_name, '''', '"') as lake_name
             , source_state
             , mouth_state
             , source_zone
             , mouth_zone
             , source_district
             , mouth_district
        FROM dbo.fn_ViewTributary(@lake_id, 0, 256)
    )
    SELECT @main = val, @source_district = source_district, @mouth_district = mouth_district
         , @lake_name = lake_name FROM
    (
        SELECT * FROM
        (
            SELECT lake_id, way, FORMAT(CONVERT(float, lat), '0.############') AS lat
                 , FORMAT(CONVERT(float, lon), '0.############') AS lon
                 , source_country, mouth_country, REPLACE(lake_name, '''', '"') as lake_name
                 , source_state, mouth_state, source_zone, mouth_zone
                 FROM TributaryData z
        ) t FOR XML RAW ('node')
    ) x(val), TributaryData y;

    RETURN CASE WHEN @header = 1 THEN '<?xml version="1.0"?><root>' ELSE '' END
        + COALESCE(@main, '')
        + dbo.fn_data2cdata(N'node', N'lake_name', null, @lake_name)
        + dbo.fn_data2cdata(N'node', N'source_district', null, @source_district)
        + dbo.fn_data2cdata(N'node', N'mouth_district', null, @mouth_district)
        + CASE WHEN @header = 1 THEN '</root>' ELSE '' END;
END;

GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
 IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_edit' AND xtype = 'FN')
    DROP function dbo.fn_lake_edit ;
GO
/******
 * get description data related to lake
 * used for lake editor
 *
 * INPUT PARAMETERS:
 *    @lake uniqueidentifier        -- lake id
 *
 *    Usage:    
                SELECT dbo.fn_lake_edit('982070AB-BBE4-11D8-92E2-080020A0F4C9')
                SELECT dbo.fn_lake_edit('29efd95b-c6be-11d8-92e2-080020a0f4c9');
                select * from lake where lake_id = '1EB8EABC-BE3C-11D8-92E2-080020A0F4C9'
                UPDATE lake SET isFish = 0 where lake_id = '1EB8EABC-BE3C-11D8-92E2-080020A0F4C9'
 */
CREATE function dbo.fn_lake_edit(@lake_id uniqueidentifier)
RETURNS nvarchar(max)
AS
BEGIN
    DECLARE @main nvarchar(max), @name sysname, @native nvarchar(255), @french_name nvarchar(255), @former_name nvarchar(255), @spanish_name nvarchar(255), @original_name nvarchar(255), @lake_road_access nvarchar(255)
        , @source_name nvarchar(255), @mouth_name nvarchar(255), @fish nvarchar(max), @descript nvarchar(max), @link nvarchar(2048)
        , @drainage nvarchar(128), @discharge nvarchar(128), @watershield nvarchar(128), @fishing nvarchar(max), @alt_name nvarchar(64)
        , @src_id uniqueidentifier, @mth_id uniqueidentifier
    ;WITH cte AS
    (
        SELECT l.lake_id, l.lake_name, l.alt_name, l.[native], l.french_name, l.former_name, l.spanish_name, l.original_name
        , l.stamp, l.locType, l.link, l.depth, l.width, l.length, l.volume
        -- is_fish is read live from lake_fish, NOT from the cached l.isFish flag: the editor uses it to
        -- enable/disable the No Fish checkbox, so it must match what the Fish tab actually holds even if
        -- the cached flag has drifted on a legacy row
        , CASE WHEN EXISTS (SELECT 1 FROM dbo.lake_fish lf WHERE lf.lake_id = l.lake_id) THEN 1 ELSE 0 END AS isFish
        , l.noFish, l.isolated, l.is_fishing_prohibited, l.sid, l.drainage, l.discharge, l.watershield, l.basin
        , l.surface, l.shoreline, l.lake_road_access, l.CGNDB, l.CGNDM, l.state_id, l.secondary_id, l.descript, l.fishing
        , w.source_name, w.mouth_name, w.source_state, w.source_country, l.source, l.mouth, l.reviewed
      FROM dbo.lake l JOIN dbo.vw_lake w ON l.lake_id=w.lake_id WHERE w.lake_id = @lake_id
    )
    SELECT @main = val, @name = lake_name, @native = [native], @french_name = french_name, @former_name = former_name, @spanish_name = spanish_name, @original_name = original_name, @descript = descript
         , @lake_road_access = lake_road_access, @source_name = source_name, @mouth_name = mouth_name, @link = link
         , @drainage = drainage, @discharge = discharge, @watershield = watershield, @fishing = fishing, @alt_name = alt_name
         , @src_id = source, @mth_id = mouth
         FROM
    (
        SELECT * FROM
        (
            SELECT lake_id, secondary_id, stamp, locType, depth, width, length, volume, surface, shoreline, CGNDB, CGNDM, state_id, source_state, source_country
                 , COALESCE(isfish, 0) AS is_fish, COALESCE(noFish, 0) AS no_fish, lake_road_access
                 , COALESCE(is_fishing_prohibited, 0) AS is_fishing_prohibited, COALESCE(reviewed, 0) AS reviewed
                 , isolated, link, basin, sid, drainage, discharge, watershield, fishing, source, mouth
                 FROM cte
        ) t FOR XML RAW ('lake')
    ) x(val), cte;

    SELECT  @fish = COALESCE(val, '') FROM
    ( 
        SELECT * FROM
        (
            SELECT l.fish_id, fish_name FROM lake_fish l JOIN fish f  ON l.fish_id = f.fish_id WHERE lake_id = @lake_id
        ) t FOR XML RAW ('fish')
    ) x(val)

    DECLARE @vals nvarchar(max) = (SELECT STRING_AGG(mli, ',') FROM WaterStation WHERE lakeid=@lake_id);
    IF @vals IS NULL
    BEGIN
        SET @vals = '';
    END
    RETURN '<?xml version="1.0"?><root>' + @main
        + dbo.fn_data2cdata(N'node', N'lake_name',        null,     @name )
        + dbo.fn_data2cdata(N'node', N'native',           null,     @native )
        + dbo.fn_data2cdata(N'node', N'french_name',      null,     @french_name )
        + dbo.fn_data2cdata(N'node', N'former_name',      null,     @former_name )
        + dbo.fn_data2cdata(N'node', N'spanish_name',     null,     @spanish_name )
        + dbo.fn_data2cdata(N'node', N'original_name',    null,     @original_name )
        + dbo.fn_data2cdata(N'node', N'lake_road_access', null,     @lake_road_access )
        + dbo.fn_data2cdata(N'node', N'source_name',      @src_id,  @source_name ) 
        + dbo.fn_data2cdata(N'node', N'mouth_name',       @mth_id,  @mouth_name )
        + dbo.fn_data2cdata(N'node', N'descript',         null,     @descript )    
        + dbo.fn_data2cdata(N'node', N'link',             null,     @link )
        + dbo.fn_data2cdata(N'node', N'drainage',         null,     @drainage )    
        + dbo.fn_data2cdata(N'node', N'discharge',        null,     @discharge )
        + dbo.fn_data2cdata(N'node', N'watershield',      null,     @watershield ) 
        + dbo.fn_data2cdata(N'node', N'fishing',          null,     @fishing )
        + dbo.fn_data2cdata(N'node',  N'alt_name',        null,     @alt_name )
        + N'<tributary>' + dbo.fn_xml_tributary(@lake_id , 0) + N'</tributary>'
        + N'<fish>' + @fish + N'</fish>'
        + CASE WHEN NULLIF(@vals, '') IS NULL THEN '' ELSE '<node name="MLI">' + @vals + '</node>' END
        + '</root>';
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
 IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_view_info' AND xtype = 'TF')
    DROP function dbo.fn_lake_view_info ;
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_laketypebyint' AND xtype = 'FN')
    DROP function dbo.fn_laketypebyint;
GO
--- SELECT dbo.fn_laketypebyint(2)

CREATE function dbo.fn_laketypebyint( @type int )
RETURNS varchar(32)
AS
BEGIN
  RETURN
  CASE WHEN @type = 1 THEN 'Lake'
  WHEN @type = 2     THEN 'River'
  WHEN @type = 4     THEN 'Stream'
  WHEN @type = 8     THEN 'Pond'
  WHEN @type = 64    THEN 'Creek'
  WHEN @type = 128   THEN 'Channel'
  WHEN @type = 8912  THEN 'Reservoir'
  WHEN @type = 16385 THEN 'Sea'
  END
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
 IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_view_info' AND xtype = 'TF')
    DROP function dbo.fn_lake_view_info ;
GO

/******
 * get description data related to lake
 * used for lake viewer
 *
 * INPUT PARAMETERS:
 *    @lake uniqueidentifier        -- lake id
 *
 *    Usage:    
                SELECT cast(doc AS xml), img FROM dbo.fn_lake_view_info('890c315e-ba2a-11d8-92e2-080020a0f4c9')
				SELECT cast(doc AS xml), img FROM dbo.fn_lake_view_info('2177FAC1-D376-429F-8AC2-DF4B0E555CA1')
				SELECT cast(doc AS xml), img FROM dbo.fn_lake_view_info('666a39da-ba2a-11d8-92e2-080020a0f4c9')
                SELECT cast(doc AS xml) as doc, img FROM dbo.fn_lake_view_info('22222222-2222-2222-2222-2222222222222')
                SELECT cast(doc AS xml), img FROM dbo.fn_lake_view_info('0CC463B6-849C-20C3-219D-AD76583F5015')
                SELECT * FROM dbo.fn_ViewTributary( 'fc0d917b-d053-11d8-92e2-080020a0f4c9', 0 )
                select * from lake where lake_id = '1EB8EABC-BE3C-11D8-92E2-080020A0F4C9'
                SELECT TOP 1 lake_image_pic FROM dbo.lake_image WHERE lake_image_ownerid = 'fc0d917b-d053-11d8-92e2-080020a0f4c9'

				SELECT * FROM dbo.vw_lake WHERE  lake_id = 'FC0D917B-D053-11D8-92E2-080020A0F4C9'
 */
CREATE function dbo.fn_lake_view_info(@lake_id uniqueidentifier)
  RETURNS @rst TABLE (doc nvarchar(max), img varbinary(max))
AS
BEGIN
    DECLARE @main nvarchar(max), @name sysname, @native nvarchar(255), @french_name nvarchar(255), @former_name nvarchar(255), @lake_road_access nvarchar(255)
        , @source_name nvarchar(255), @mouth_name nvarchar(255), @fish nvarchar(max), @descript nvarchar(max), @link nvarchar(2048)
        , @drainage nvarchar(128), @discharge nvarchar(128), @watershield nvarchar(128), @fishing nvarchar(max), @alt_name nvarchar(64)
        , @src_id uniqueidentifier, @mth_id uniqueidentifier, @science nvarchar(max), @lat float, @lon float
		, @surface int
    ;WITH cte AS
    (
        SELECT l.lake_id, l.lake_name, l.alt_name, l.[native], l.french_name, l.former_name
        , l.stamp, l.locType, l.link, l.depth, l.width, l.length, l.volume
        , l.isFish, l.noFish, l.isolated, l.is_fishing_prohibited, l.sid, l.drainage, l.discharge, l.watershield, l.basin
        , l.surface, l.shoreline
		, CASE WHEN l.lake_road_access LIKE w.source_district + N'%' THEN NULL ELSE l.lake_road_access END AS lake_road_access
		, l.CGNDB, l.CGNDM, l.descript, l.fishing
        , w.source_name, w.mouth_name, w.source_state, w.source_country, l.source, l.mouth, w.lat, w.lon
      FROM dbo.lake l JOIN dbo.vw_lake w ON l.lake_id=w.lake_id 
    )
    SELECT @main = val, @name = lake_name, @native = [native], @french_name = french_name, @former_name = former_name, @descript = descript
         , @lake_road_access = lake_road_access, @source_name = source_name, @mouth_name = mouth_name, @link = link
         , @drainage = drainage, @discharge = discharge, @watershield = watershield, @fishing = fishing, @alt_name = alt_name
         , @src_id = source, @mth_id = mouth, @lat = lat, @lon = lon , @surface = surface
         FROM
    (
        SELECT * FROM
        (
            SELECT lake_id, stamp, locType, depth, width, length, volume, surface, shoreline, CGNDB, CGNDM, source_state, source_country
                 , COALESCE(isfish, 0) AS is_fish, COALESCE(noFish, 0) AS no_fish, COALESCE(is_fishing_prohibited, 0) AS is_fishing_prohibited
                 , isolated, link, basin, sid, drainage, discharge, watershield, fishing, source, mouth
				 , dbo.fn_laketypebyint(locType) AS [type], lat, lon
                 FROM cte WHERE lake_id = @lake_id
        ) t FOR XML RAW ('lake')
    ) x(val), cte WHERE lake_id = @lake_id;
	-- fish node 
    SELECT  @fish = COALESCE(val, '') FROM
    ( 
        SELECT * FROM
        (
            SELECT l.fish_id, fish_name, l.link FROM lake_fish l JOIN fish f  ON l.fish_id = f.fish_id WHERE lake_id = @lake_id
        ) t FOR XML RAW ('fish')
    ) x(val)
	-- science data log
    SELECT  @science = COALESCE(val, '') FROM
    ( 
        SELECT * FROM
        (
			 SELECT max(CAST(c.ts AS DATE)) AS dt            -- the newest reading of its stations (env_service, UTC)
				FROM env.StationState c JOIN dbo.WaterStation ws ON c.sid = ws.sid
				WHERE ws.lakeid = @lake_id
		) t FOR XML RAW ('science')
    ) y(val)
	-- fish spots
	declare @fishspot nvarchar(max);

    SELECT  @fishspot = COALESCE(val, '') FROM
    ( 
        SELECT * FROM
        (
			 SELECT spot_lat, spot_lon 
				FROM Spot a JOIN lake d ON a.lake_id = d.lake_id 
				WHERE d.lake_id = @lake_id
		) t FOR XML RAW ('fishspot')
    ) y(val)

    DECLARE @vals nvarchar(max) = (SELECT STRING_AGG(mli, ',') FROM WaterStation WHERE lakeid=@lake_id);
    IF @vals IS NULL
    BEGIN
        SET @vals = '';
    END
    DECLARE @blob nvarchar(max) = '<?xml version="1.0"?><root>' + @main
        + dbo.fn_data2cdata(N'node', N'lake_name',        null,     @name )        
        + dbo.fn_data2cdata(N'node', N'native',           null,     @native )
        + dbo.fn_data2cdata(N'node', N'french_name',      null,     @french_name )
        + dbo.fn_data2cdata(N'node', N'former_name',      null,     @former_name )
        + dbo.fn_data2cdata(N'node', N'lake_road_access', null,     @lake_road_access )
        + dbo.fn_data2cdata(N'node', N'source_name',      @src_id,  @source_name ) 
        + dbo.fn_data2cdata(N'node', N'mouth_name',       @mth_id,  @mouth_name )
        + dbo.fn_data2cdata(N'node', N'descript',         null,     @descript )    
        + dbo.fn_data2cdata(N'node', N'link',             null,     @link )
        + dbo.fn_data2cdata(N'node', N'drainage',         null,     @drainage )    
        + dbo.fn_data2cdata(N'node', N'discharge',        null,     @discharge )
        + dbo.fn_data2cdata(N'node', N'watershield',      null,     @watershield ) 
        + dbo.fn_data2cdata(N'node', N'fishing',          null,     @fishing )
        + dbo.fn_data2cdata(N'node',  N'alt_name',        null,     @alt_name )
        + CASE WHEN NULLIF(@vals, '') IS NULL THEN '' ELSE '<node name="MLI">' + @vals + '</node>' END
        + N'<tributary>' + dbo.fn_xml_tributary(@lake_id , 0) + N'</tributary>'
        + N'<fish>' + @fish + N'</fish>'
		+ N'<science>' + @science + N'</science>'
		+ N'<fishspot>' + @fishspot + N'</fishspot>'
        + '</root>';
    INSERT INTO @rst 
        SELECT @blob, (SELECT TOP 1 lake_image_pic FROM dbo.lake_image WHERE lake_image_ownerid = @lake_id) AS lake_image_pic
    RETURN
END
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
 IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'UNIX_TIMESTAMP_TO_DATETIME' AND xtype = 'FN')
    DROP function dbo.UNIX_TIMESTAMP_TO_DATETIME ;
GO

-- Epoch seconds (as delivered by the OpenWeatherMap feed) -> datetime2.
-- NOTE: like GetDatePeriod / fn_get_float_as_string, this has always existed on the live
-- database but was missing from the schema scripts. Definition taken verbatim from production.
-- Its only caller, dbo.sp_weather_forecast16, was retired on 2026-08-11; the function is KEPT so
-- these scripts still reproduce production, and is covered by unit_test@SchemaReferences.sql.
CREATE FUNCTION dbo.UNIX_TIMESTAMP_TO_DATETIME (@timestamp integer)
RETURNS datetime2
AS
BEGIN
  DECLARE @return datetime
  SELECT @return = DATEADD(second, @timestamp,{d '1970-01-01'});
  RETURN @return
END
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
 IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_direction_by_degree' AND xtype = 'FN')
    DROP function dbo.fn_direction_by_degree ;
GO

-- Wind bearing in degrees -> 16-point compass abbreviation ('N', 'NNE', ... 'NNW').
-- The abbreviation is also the file name of the arrow glyph the site renders
-- (/Images/air/<DIR>.png), so it must stay in that vocabulary.
-- NOTE: like GetDatePeriod / fn_get_float_as_string, this has always existed on the live
-- database but was missing from the schema scripts. Definition taken verbatim from production.
-- Its only caller, dbo.sp_weather_forecast16, was retired on 2026-08-11; the function is KEPT so
-- these scripts still reproduce production, and is covered by unit_test@SchemaReferences.sql.
CREATE FUNCTION dbo.fn_direction_by_degree( @degree int)
RETURNS varchar(3)
AS
BEGIN
  DECLARE @direction varchar(3) = (
     SELECT CASE
		WHEN ( @degree  BETWEEN 348.75 AND 360 ) OR ( @degree BETWEEN 0 AND 11.25 ) THEN 'N'
		WHEN ( @degree  BETWEEN 11.25 AND 33.75 ) THEN 'NNE'
		WHEN ( @degree  BETWEEN 33.75 AND 56.25 ) THEN 'NE'
		WHEN ( @degree  BETWEEN 56.25 AND 78.75 ) THEN 'ENE'
		WHEN ( @degree  BETWEEN 78.75 AND 101.25 ) THEN 'E'
		WHEN ( @degree  BETWEEN 101.25 AND 123.75 ) THEN 'ESE'
		WHEN ( @degree  BETWEEN 123.75 AND 146.25 ) THEN 'SE'
		WHEN ( @degree  BETWEEN 146.25 AND 168.75 ) THEN 'SSE'
		WHEN ( @degree  BETWEEN 168.75 AND 191.25 ) THEN 'S'
		WHEN ( @degree  BETWEEN 191.25 AND 213.75) THEN 'SSW'
		WHEN ( @degree  BETWEEN 213.75 AND 236.25) THEN 'SW'
		WHEN ( @degree  BETWEEN 236.25 AND 258.75) THEN 'WSW'
		WHEN ( @degree  BETWEEN 258.75 AND 281.25) THEN 'W'
		WHEN ( @degree  BETWEEN 281.25 AND 303.75) THEN 'WNW'
		WHEN ( @degree  BETWEEN 303.75 AND 326.25) THEN 'NW'
		WHEN ( @degree  BETWEEN 326.25 AND 348.75) THEN 'NNW'
						 END )
  RETURN @direction
END
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
 IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_get_float_as_string' AND xtype = 'FN')
    DROP function dbo.fn_get_float_as_string ;
GO

-- One value of a Highcharts data series: a float rendered for direct concatenation into a JSON
-- array, with NULL becoming the literal null (a gap in the line) rather than collapsing the
-- whole concatenated document to NULL.
-- Used by dbo.fn_forecast_plot_json and dbo.spForecastPlot.
-- NOTE: like GetDatePeriod below, this has always existed on the live database but was missing
-- from the schema scripts.
CREATE FUNCTION fn_get_float_as_string( @val float )
RETURNS varchar(16)
AS
BEGIN
  RETURN  ISNULL(CAST(@val AS varchar(255)), 'null')
END
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
 IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'GetDatePeriod' AND xtype = 'IF')
    DROP function dbo.GetDatePeriod ;
GO

-- One row per calendar day from @start to @end inclusive.
-- Used by dbo.fn_forecast_plot_json and dbo.spForecastPlot to lay out the plot's date axis.
-- Recursive CTE, so the period must stay under the default MAXRECURSION of 100 days
-- (both callers ask for 22).
-- NOTE: this function has always existed on the live database but was missing from the schema
-- scripts, which is why fn_forecast_plot_json could not be exercised by a unit test until now.
CREATE FUNCTION GetDatePeriod( @start date, @end date )
RETURNS TABLE
AS
  RETURN
	with months (date)
	AS
	(
		SELECT @start
		UNION ALL
		SELECT DATEADD(day,1,date)
		from months
		where DATEADD(day,1,date)<=@end
	)
	select * from months;
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-- RETIRED 2026-08-19: twelve functions that existed ONLY on production - none of them appeared in
-- any scriptNN source, so a fresh build never had them and only production carried them.
--
-- Each was verified unreferenced three ways before removal:
--   * no row in sys.sql_expression_dependencies pointing at it;
--   * no other module's TEXT mentions it (so dynamic SQL is covered);
--   * no hit anywhere in the 8 repositories under c:\envoinxishfind - all file types, INCLUDING
--     the compiled bin\*.dll, searched in one pass. 103 of the 116 zero-dependency functions DID
--     turn up in that pass, which is the control proving the search works.
--
-- Not retirable and deliberately left in place: dbo.fn_diagramobjects, which SSMS installs into the
-- user database for database-diagram support (it reports is_ms_shipped = 0 only for that reason).
--
-- Their bodies were the only copies in existence, so each is preserved verbatim below the drop that
-- removes it. Uncomment to restore.
-----------------------------------------------------------------------------------------------------------------------------------------------
-- dbo.fn_device_reports - analytics helper
-- create function dbo.fn_device_reports( @p1 int, @p2 int, @p3 int)
-- RETURNS TABLE
-- WITH SCHEMABINDING
-- RETURN
-- SELECT  1 as col, 2 as num, 3 as val
-- union all
-- SELECT  4, 5, 6
 IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_device_reports' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_device_reports ;
GO

-- dbo.fn_device_category_reports - analytics helper
-- create function dbo.fn_device_category_reports( @p1 int, @p2 int, @p3 int, @p4 int)
-- RETURNS TABLE
-- WITH SCHEMABINDING
-- RETURN
-- SELECT  1 as col, 2 as num, 3 as val, 4 as [desc]
-- union all
-- SELECT  4, 5, 6, 7
 IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_device_category_reports' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_device_category_reports ;
GO

-- dbo.fn_get_forecast - superseded by fn_plot_weather / fn_forecast_plot_json
-- CREATE function dbo.fn_get_forecast( @mli varchar(64), @fish_id uniqueidentifier )
-- returns @tbl table ( rw smallint identity(1,1),  iday smallint, ihour smallint, stamp datetime
--                     , air float, wind_speed smallint, wind_direction smallint                                   -- weather data
--                     , win_icon varchar(12), moon_phase varchar(32)
--                     , pressure smallint, humidity smallint, precipitation smallint, pop smallint
--                     , discharge float, turbidity float, temperature float                                       -- water data
--                     , oxygen float, ph float, elevation float, velocity smallint
--                     , probablity smallint
--                     , primary key(iday, ihour) )
-- AS
-- BEGIN
--   declare @start datetime = CAST(CAST(dateadd(day, -14, getdate()) AS date) AS datetime)                        -- set date 2 week back as start date point
--                                                                                                                 -- generate a sequance: 2 week before today and 2 week after
--   insert into @tbl (iday, ihour, stamp, moon_phase, pop, probablity)
--     select TOP 672 datepart( day,  dateadd( hour, ROW_NUMBER() OVER (ORDER BY column_id), @start))
--          ,         datepart( hour, dateadd( hour, ROW_NUMBER() OVER (ORDER BY column_id), @start))
--          , dateadd( hour, ROW_NUMBER() OVER (ORDER BY column_id), @start)
--          , dbo.get_moon_phase(dateadd( hour, ROW_NUMBER() OVER (ORDER BY column_id), @start))
--          , 100, 100 from sys.columns
--   set @start  = DATEADD( hour, 1, @start )
--                                                                                                                  -- set current data from water wells
--   update t set t.air = w.air, t.wind_speed = w.wind, t.wind_direction = w.winddir, t.humidity = w.humidity       -- weather data
--              , t.pressure = w.pressure
--              , t.discharge = w.discharge, t.turbidity = w.turbidity                                              -- water data
--              , t.oxygen = w.oxygen, t.ph = w.ph, t.elevation = w.elevation
--              , t.temperature = w.temperature, t.velocity = w.velocity
--   from @tbl t
--     JOIN dbo.WaterData     w ON ( dbo.fn_floor_date2hour( w.stamp ) = t.stamp )
-- 	JOIN dbo.fish_location f ON ( f.[station_Id] = w.gid )
--     WHERE w.mli = @mli AND f.fish_Id = @fish_id
-- /*
--                                                                                                                  -- set start data if missed and applicable
--   update @tbl set oxygen    = (select top 1 oxygen    from @tbl where oxygen    is not null order by stamp asc) from @tbl where stamp  = @start and oxygen    is null
--   update @tbl set ph        = (select top 1 ph        from @tbl where ph        is not null order by stamp asc) from @tbl where stamp  = @start and ph        is null
--   update @tbl set turbidity = (select top 1 turbidity from @tbl where turbidity is not null order by stamp asc) from @tbl where stamp  = @start and turbidity is null
--   update @tbl set discharge = (select top 1 discharge from @tbl where discharge is not null order by stamp asc) from @tbl where stamp  = @start and discharge is null
--   update @tbl set elevation = (select top 1 elevation from @tbl where elevation is not null order by stamp asc) from @tbl where stamp  = @start and elevation is null
--   update @tbl set velocity  = (select top 1 velocity  from @tbl where velocity  is not null order by stamp asc) from @tbl where stamp  = @start and velocity  is null
-- */
--   return
-- END
 IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_get_forecast' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_get_forecast ;
GO

-- dbo.fn_get_trial_fish_byuser - siblings fn_get_fish_byuser and fn_get_trial_fish_byzip ARE used; only this variant was orphaned
-- CREATE FUNCTION [dbo].fn_get_trial_fish_byuser( @guidUser uniqueidentifier )
-- RETURNS  TABLE
-- AS
--   RETURN
-- 	SELECT fish_Id, fish_name FROM (
-- 	  select  c.lat, c.lon  from Users u CROSS APPLY dbo.fn_get_latlon_byzip(u.postal) c
-- 		where id = @guidUser
-- 	)a CROSS APPLY dbo.fn_get_trial_fish_bylatlon( a.lat, a.lon  )
 IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_get_trial_fish_byuser' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_get_trial_fish_byuser ;
GO

-- dbo.fn_ParserFish - read dbo.vFishOK; nothing read it
-- create FUNCTION dbo.fn_ParserFish( @String NVARCHAR(4000))
-- RETURNS TABLE
-- AS
-- RETURN
--   select f.*   from dbo.fn_Parser( @String ) l,  vFishOK f WHERE  l.Item like f.name
 IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_ParserFish' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_ParserFish ;
GO

-- dbo.GetFishList
-- CREATE FUNCTION GetFishList()
-- RETURNS @TBL TABLE ( fish_id uniqueidentifier, fish_name varchar(32), fish_latin varchar(64), synonims  varchar(255)
--          , link nvarchar(255), water_type int, feedsOver int , habitat int, tuL float, tuH float
--          , tmL float, tmH float, oxL float, oxH float, phL float, phH float, depthMin float, depthMax float
--          , food varchar(max), [length] float, periodStart int , periodEnd int
--          , fish_Type int )
-- AS
-- begin
--   -- get non-spawn period
--   INSERT INTO @TBL (fish_id, fish_name, fish_latin, synonims, link, water_type, feedsOver, habitat, food, [length], fish_Type)
--    SELECT fish_id, fish_name, fish_latin, synonims, link, water_type, feedsOver, habitat, food, [length], fish_Type FROM fish
--
--   update t SET t.depthMin = c.depthMin, t.depthMax = c.depthMax, t.oxL=c.oxL, t.oxH=c.oxH, t.tuL=c.tuL, t.tuH=c.tuH
--      , t.phL=c.phL, t.phH=c.phH, t.tmL=c.tmL, t.tmH=c.tmH
--      FROM @TBL t, dbo.fish_Rule c WHERE t.fish_id=c.fish_id AND -1 = c.periodStart AND -1 = c.periodEnd
--   return
-- end
 IF EXISTS (SELECT * FROM sys.objects WHERE name = 'GetFishList' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.GetFishList ;
GO

-- dbo.fn_GetLakeNameFromDescrition - note the misspelling in the original name
-- CREATE function [dbo].[fn_GetLakeNameFromDescrition]( @name sysname )
-- returns sysname
-- WITH SCHEMABINDING
-- as
-- begin
--   declare @result sysname = '', @pos int = 0
--   set @pos = CHARINDEX(' near', @name)
--   if 0 < @pos
--     set @result = rtrim(SUBSTRING( @name, 0, @pos) )
--   set @pos = CHARINDEX(' at', @name)
--   if 0 < @pos
--     set @result = rtrim(SUBSTRING( @name, 0, @pos) )
--   set @pos = CHARINDEX(' below', @name)
--   if 0 < @pos
--     set @result = rtrim(SUBSTRING( @name, 0, @pos) )
--   set @pos = CHARINDEX(' above', @name)
--   if 0 < @pos
--     set @result = rtrim(SUBSTRING( @name, 0, @pos) )
--   set @pos = CHARINDEX(' in ', @name)
--   if 0 < @pos
--     set @result = rtrim(SUBSTRING( @name, 0, @pos) )
--   return @result
-- end
 IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_GetLakeNameFromDescrition' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_GetLakeNameFromDescrition ;
GO

-- dbo.fn_river_xy
-- /******
--  * required for wfRiverViewer to extract coordinates for river and map
--  *
--  * INPUT PARAMETERS:
--  *
--  *    @@lake_id   uniqueidentifier  - a lake guid
--  *
--  */
-- -- SELECT * FROM fn_river_xy( '9c537dd1-fc59-489e-a7a1-018b2921f19f' )
-- create FUNCTION fn_river_xy( @lake_id uniqueidentifier )
-- RETURNS @result TABLE (lake_id uniqueidentifier, source_Lat float, source_Lon float, mouth_Lat float, mouth_Lon float, isRealSrc bit, isRealMth bit, isLake bit, istate int)
--   WITH SCHEMABINDING
-- AS
-- BEGIN
--     DECLARE @source uniqueidentifier, @mouth uniqueidentifier;
--     DECLARE @sourceLat float, @sourceLon float, @mouthLat float, @mouthLon float;
--     DECLARE @isLake bit = 0;  -- 0 is  river bydefault
--     DECLARE @isRealSrc bit = 0, @isRealMth bit = 0;
--     DECLARE @state char(2) = 'ON', @istate int = 1;
--     SELECT @sourceLat = s.Lat, @sourceLon = s.Lon, @mouthLat = m.Lat, @mouthLon = m.Lon
--          , @source = s.lake_id, @mouth = m.lake_id, @isLake = (CASE WHEN locType IN (1, 8, 512, 8192) THEN 1 ELSE 0 END)
--          , @isRealSrc = ( CASE WHEN s.Lat Is NOT NULL AND s.Lon IS NOT NULL THEN 1 ELSE 0 END)
--          , @isRealMth = ( CASE WHEN m.Lat Is NOT NULL AND m.Lon IS NOT NULL THEN 1 ELSE 0 END)
--          , @state = s.state
--         FROM dbo.lake l
--              JOIN dbo.Tributaries s ON s.main_lake_id = l.lake_id AND s.side = 16 AND s.lake_id = l.lake_id
--              JOIN dbo.Tributaries m ON m.main_lake_id = l.lake_id AND m.side = 32 AND m.lake_id = l.lake_id
--         WHERE @lake_id = l.lake_id;
--     IF @isLake IS NOT NULL --- check the lakeid if real
--     BEGIN
--         IF @isLake = 0  -- only for river
--         BEGIN
--             IF @sourceLat IS NULL OR  @sourceLon IS NULL
--             BEGIN
--                 IF @source IS NOT NULL
--                 BEGIN
--                     SELECT @sourceLat = s.Lat, @sourceLon = s.Lon
--                         ,  @isRealSrc = ( CASE WHEN s.Lat Is NOT NULL AND s.Lon IS NOT NULL THEN 1 ELSE 0 END)
--                         FROM dbo.lake l
--                             JOIN dbo.Tributaries s ON s.main_lake_id = l.lake_id AND s.side = 16  AND s.lake_id = l.lake_id
--                         WHERE @lake_id = l.lake_id;
--                 END
--             END
--             IF @mouthLat IS NULL OR  @mouthLon IS NULL
--             BEGIN
--                 IF @mouth IS NOT NULL
--                 BEGIN
--                     SELECT @mouthLat = m.Lat, @mouthLon = m.Lon
--                         ,  @isRealMth = ( CASE WHEN m.Lat Is NOT NULL AND m.Lon IS NOT NULL THEN 1 ELSE 0 END)
--                         FROM dbo.lake l
--                             JOIN dbo.Tributaries m ON m.main_lake_id = l.lake_id AND m.side = 32 AND m.lake_id = l.lake_id
--                         WHERE @lake_id = l.lake_id;
--                 END
--             END
--         END ELSE -- for lake  @isLake = 1
--         BEGIN
--             IF @sourceLat IS NULL OR  @sourceLon IS NULL
--             BEGIN
--                 IF @source IS NOT NULL
--                 BEGIN
--                     SELECT @sourceLat = s.Lat, @sourceLon = s.Lon
--                         ,  @isRealSrc = ( CASE WHEN s.Lat Is NOT NULL AND s.Lon IS NOT NULL THEN 1 ELSE 0 END)
--                         FROM dbo.lake l
--                             JOIN dbo.Tributaries s ON s.main_lake_id = l.lake_id AND s.side = 16  AND s.lake_id = l.lake_id
--                         WHERE @lake_id = l.lake_id;
--                 END
--             END
--             IF @mouthLat IS NULL OR  @mouthLon IS NULL
--             BEGIN
--                 IF @mouth IS NOT NULL
--                 BEGIN
--                     SELECT @mouthLat = m.Lat, @mouthLon = m.Lon
--                         ,  @isRealMth = ( CASE WHEN m.Lat Is NOT NULL AND m.Lon IS NOT NULL THEN 1 ELSE 0 END)
--                         FROM dbo.lake l
--                             JOIN dbo.Tributaries m ON m.main_lake_id = l.lake_id AND m.side = 32  AND m.lake_id = l.lake_id
--                         WHERE @lake_id = l.lake_id;
--                 END
--             END
--         END
--     END
--     -- if no data then take it from province coordinates
--     IF ( @sourceLat IS NULL OR  @sourceLon IS NULL ) AND ( @mouthLat IS NULL OR  @mouthLon IS NULL ) AND @isLake = 0 -- for river
--     BEGIN
--         SELECT @sourceLat = lat - 0.5, @sourceLon = lon - 0.5, @mouthLat = lat + 0.5, @mouthLon = lon + 0.5
--             FROM dbo.states s WHERE [state] = @state;
--         SET @istate = 2;
--     END
--     IF ( @sourceLat IS NULL OR  @sourceLon IS NULL ) AND @isLake = 1 -- for lake
--     BEGIN
--         SELECT @sourceLat = lat, @sourceLon = lon FROM dbo.states s WHERE [state] = @state;
--         SET @istate = @istate | 4;
--     END
--     IF ( @mouthLat IS NULL OR  @mouthLon IS NULL ) AND @isLake = 0
--     BEGIN
--         SELECT @mouthLat = @sourceLat - 0.5, @mouthLon = @sourceLon + 5;
--         SET @istate = @istate | 8;
--     END
--     IF ( @sourceLat IS NULL OR  @sourceLon IS NULL ) AND @isLake = 0
--     BEGIN
--         SELECT @sourceLat = @mouthLat + 0.5, @sourceLon = @mouthLon - 0.5;
--         SET @istate = @istate | 16;
--     END
--     IF @isRealSrc = 1 AND @isLake = 1 -- for lake
--     BEGIN
--         SELECT @mouthLat = @sourceLat + 0.25, @mouthLon = @sourceLon - 0.25
--         SET @istate = @istate | 32;
--     END
--
--     INSERT INTO @result (lake_id, source_Lat, source_Lon, mouth_Lat, mouth_Lon, isRealSrc, isRealMth, isLake, istate) VALUES
--         (@lake_id, @sourceLat, @sourceLon, @mouthLat, @mouthLon, @isRealSrc, @isRealMth, @isLake, @istate);
--
--     RETURN
-- END
 IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_river_xy' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_river_xy ;
GO

-- dbo.fn_open_weather_icon2internal - OpenWeatherMap icon mapping; that collection path is legacy
-- CREATE FUNCTION dbo.fn_open_weather_icon2internal( @icon varchar(8) )
-- RETURNS  varchar(8)
-- AS
-- BEGIN
-- 	RETURN   ( SELECT ( CASE WHEN @icon IS NULL OR @icon = 'CLR' THEN 'clear'
-- 	                         WHEN @icon = 'BKN' THEN 'clear'
-- 	                         WHEN @icon = 'FEW' THEN 'clear'
-- 	                         WHEN @icon = 'OVC' THEN 'clear'
-- 	                         WHEN @icon = 'SCT' THEN 'clear'
-- 	                         WHEN @icon = 'VV' THEN 'clear'
-- 	                    ELSE @icon END ) AS icon )
-- END
 IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_open_weather_icon2internal' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_open_weather_icon2internal ;
GO

-- dbo.get_moon_age - moon phase is computed in C# (Forecast/TMoonData.cs), not in the database
-- create function dbo.get_moon_age(@dt datetime)
-- returns tinyint
-- as
-- begin
-- declare @m int = MONTH(@dt)
-- declare @d int = DAY(@dt)
-- declare @r int = YEAR(@dt) %100
-- declare @r1 float = @r % 19
-- declare @r2 int, @m3 float, @r4 int, @m2 int, @r3 int, @r5 float, @moonage float
-- 	if @r1 > 9
-- 	   set @r2 = @r1 - 19
-- 	else
-- 		set @r2 = @r1;
-- 	if @m <3
-- 	   set @m2 = @m + 2
-- 	else
-- 		set @m2 = @m;
-- 	set @r3 = ((@r2 * 11) % 30) + @m2 + @d
-- 	set @r4 =
-- 		case
-- 			when YEAR(@dt) < 2000 then
-- 				@r3 -4
-- 			else
-- 				@r3 - 8.3
-- 		end
-- 	set @r5 = FLOOR(@r4+ 0.5)%30
-- 	set @moonAge =
-- 		case
-- 			when @r5 < 0 then
-- 				@r5+30
-- 			else @r5
-- 		end
--
--   return cast(@moonAge as tinyint)
-- end
 IF EXISTS (SELECT * FROM sys.objects WHERE name = 'get_moon_age' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.get_moon_age ;
GO

-- dbo.fn_splitter - string helper
-- CREATE FUNCTION [dbo].[fn_splitter]( @String NVARCHAR(4000) )
-- RETURNS TABLE
-- WITH SCHEMABINDING
-- AS
-- RETURN
-- (
--     WITH Split( stpos, endpos )
--     AS(
--         SELECT 0          AS stpos, CHARINDEX(';', @String)              AS endpos
--         UNION ALL
--         SELECT endpos + 1 AS stpos, CHARINDEX(';', @String, endpos + 1 ) AS endpos
--           FROM Split
--           WHERE endpos > 0
--     )
--     SELECT ROW_NUMBER() OVER (ORDER BY (SELECT 1)) AS Id,
--            LTRIM(RTRIM(SUBSTRING( @String, stpos, COALESCE(NULLIF(endpos, 0), LEN(@String) + 1) - stpos))) AS Item
--       FROM Split
-- )
 IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_splitter' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_splitter ;
GO

-- dbo.uniParser - string helper
-- CREATE FUNCTION dbo.uniParser( @String NVARCHAR(4000), @ch nchar)
-- RETURNS TABLE
-- WITH SCHEMABINDING
-- AS
-- RETURN
-- (
--     WITH Split( stpos, endpos )
--     AS(
--         SELECT 0          AS stpos, CHARINDEX(@ch, @String)              AS endpos
--         UNION ALL
--         SELECT endpos + 1 AS stpos, CHARINDEX(@ch, @String, endpos + 1 ) AS endpos
--           FROM Split
--           WHERE endpos > 0
--     )
--     SELECT ROW_NUMBER() OVER (ORDER BY (SELECT 1)) AS Id,
--            LTRIM(RTRIM(SUBSTRING( @String, stpos, COALESCE(NULLIF(endpos, 0), LEN(@String) + 1) - stpos))) AS Item
--       FROM Split
-- )
 IF EXISTS (SELECT * FROM sys.objects WHERE name = 'uniParser' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.uniParser ;
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-- dbo.fn_forecast_plot RETIRED (2026-08-11).
-- The pre-JSON ancestor of dbo.fn_forecast_plot_json below: it returned the plot's series as
-- (id, line, type) ROWS for the caller to stitch together. Production-only - it was never in these
-- scripts - and orphaned: nothing in the database references it (checked against every module's
-- text, so dynamic SQL is covered too), and nothing in any repository does either. Its own header
-- named FishTracker.Forecast.Plot.GetJsonPlot as the caller; that method still exists
-- (Forecast/Plot.aspx.cs) but has been calling fn_forecast_plot_json since 2026-08-04.
-- Unlike fn_web_service_plot_json it was not broken - it resolved and ran - so this is a removal of
-- dead code, not a fix.
--
-- Its body was the ONLY copy in existence, so it is preserved verbatim below rather than destroyed:
-- restore by uncommenting if the row-wise form is ever wanted again.
--
-- -- provide values for FishTracker.Forecast.Plot.GetJsonPlot
-- -- select * from  dbo.fn_forecast_plot (142266, '4db64c3d-95cc-4e19-85be-c2a46582f813' )
-- CREATE FUNCTION dbo.fn_forecast_plot( @sid int, @fish_guid varchar(255) )
-- RETURNS @result TABLE (id int not null identity primary key, line varchar(255), type int not null)
-- AS
-- BEGIN
--   DECLARE @rst TABLE (dt date, tm float , lvl float , prc float , dis float , tu float);
--   DECLARE @TemperatureList varchar(255) = '';
--   DECLARE @WaterLevelList  varchar(255) = '';
--   DECLARE @DischargeList  varchar(255) = '';
--   DECLARE @Precipitation  varchar(255) = '';
--   DECLARE @Turbidity  varchar(255) = '';
--   DECLARE @DatesList  varchar(255) = '';
--   DECLARE @country char(2) = 'US';
--   DECLARE @start date = DATEADD( DAY, -10, GETDATE());
--   DECLARE @end date = DATEADD( DAY,  12, GETDATE());
--   DECLARE @mli varchar(64), @WaterStation uniqueidentifier
--   SELECT TOP 1 @mli = MLI, @WaterStation = id, @country = country FROM WaterStation WITH (NOLOCK) WHERE sid = @sid;
--   INSERT INTO @rst (dt) SELECT * from dbo.GetDatePeriod( @start, @end );
--   DECLARE @fishName sysname = (SELECT fish_name FROM fish WHERE fish_id = @fish_guid);
--   -- convert C to F if US
--   UPDATE @rst SET tm = CASE WHEN 'US' = @country THEN ( tm * 2 ) + 30 ELSE tm END FROM @rst;
--
--   UPDATE t SET t.tm  = ( CASE WHEN f.dt = CAST(getutcdate() AS DATE) THEN f.air_temperature ELSE f.tmDay END )
--     , t.prc = NULLIF(f.rain_today, 0.0)
--     FROM @rst t JOIN weather_Forecast f WITH (NOLOCK) ON (CAST(f.dt AS DATE) = t.dt)
--     WHERE f.mli = @mli;
--   UPDATE t SET t.lvl = elevation, t.dis = discharge, t.tu = turbidity
--     FROM @rst t JOIN WaterData f WITH (NOLOCK)
-- 	ON CAST(CAST(f.stamp AS DATE) AS varchar(10)) = CAST(CAST(t.dt AS DATE) AS varchar(10))
--     WHERE f.mli = @mli and ( elevation is not null OR discharge is not null);
--
--   SELECT @DatesList =  @DatesList + ''',''' + LEFT(DATENAME(dw, dt), 3) + ' ' + CAST(DATEPART(DAY, dt) AS varchar(255) ) + '' FROM @rst ORDER BY dt ASC
--   SET @DatesList = RIGHT(@DatesList, LEN(@DatesList)-2) + ''''
--
--   SELECT @WaterLevelList =  @WaterLevelList + ',' + dbo.fn_get_float_as_string(lvl) + '' FROM @rst ORDER BY dt ASC
--   SET @WaterLevelList = RIGHT(@WaterLevelList, LEN(@WaterLevelList)-1)
--
--   SELECT @DischargeList =  @DischargeList + ',' + dbo.fn_get_float_as_string(dis) + '' FROM @rst ORDER BY dt ASC
--   SET @DischargeList = RIGHT(@DischargeList, LEN(@DischargeList)-1)
--
--   SELECT @Precipitation =  @Precipitation + ',' + dbo.fn_get_float_as_string(prc) + '' FROM @rst ORDER BY dt ASC
--   SET @Precipitation = RIGHT(@Precipitation, LEN(@Precipitation)-1)
--
--   SELECT @TemperatureList =  @TemperatureList + ',' + dbo.fn_get_float_as_string(tm) + '' FROM @rst ORDER BY dt ASC
--   SET @TemperatureList = RIGHT(@TemperatureList, LEN(@TemperatureList)-1)
--
--   SELECT @Turbidity =  @Turbidity + ',' + dbo.fn_get_float_as_string(tu) + '' FROM @rst ORDER BY dt ASC
--   SET @Turbidity = RIGHT(@Turbidity, LEN(@Turbidity)-1)
--
--   DECLARE @placeDesc varchar(max) = (SELECT TOP 1 locDesc FROM WaterStation WITH (NOLOCK) WHERE id = @waterStation);
--   IF @placeDesc IS NULL SET @placeDesc = 'unknown'
--
--   INSERT INTO  @result (line, type) VALUES ( @placeDesc, 1 );
--   INSERT INTO  @result (line, type) VALUES ( COALESCE(@fishName, ''), 2 );
--   INSERT INTO  @result (line, type) VALUES ( @country, 3 );
--   INSERT INTO  @result (line, type) VALUES ( @DatesList, 10 );
--   INSERT INTO  @result (line, type) VALUES ( @WaterLevelList, 11 );
--   INSERT INTO  @result (line, type) VALUES ( @DischargeList, 12 );
--   INSERT INTO  @result (line, type) VALUES ( @Precipitation, 13 );
--   INSERT INTO  @result (line, type) VALUES ( @TemperatureList, 14 );
--   INSERT INTO  @result (line, type) VALUES ( @Turbidity, 15 );
--
--   RETURN
-- end;
--
 IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_forecast_plot' AND xtype = 'TF')
    DROP function dbo.fn_forecast_plot ;
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-- dbo.fn_web_service_plot_json / dbo.fn_web_service_plot_json2 RETIRED (2026-08-11).
-- Both were 2015 objects that lived only on production - they were never in these scripts.
-- fn_web_service_plot_json concatenated the `line` column of dbo.fn_web_service_plot, a function
-- that exists in no database: calling it on production raised
--     Invalid object name 'dbo.fn_web_service_plot'.
-- That table-valued function was renamed dbo.fn_forecast_plot in 2020 and the wrapper was never
-- updated. Repointing it would revive nothing: no caller in the database or in any repository, and
-- the live JSON endpoint (Forecast/Plot.aspx.cs, WebService/Plot/Default.aspx.cs) calls
-- dbo.fn_forecast_plot_json below, which is self-contained.
-- fn_web_service_plot_json2 was scaffolding - it returned a hard-coded jQuery-callback test string.
-- The DROPs are here so an existing database sheds them; a fresh build never had them.
--
-- NOTE dbo.fn_forecast_plot (the 2020 rename) is also production-only and now has no caller either,
-- but unlike these two it resolves and is not broken, so it was deliberately left in place.
 IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_web_service_plot_json' AND xtype = 'FN')
    DROP function dbo.fn_web_service_plot_json ;
GO
 IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_web_service_plot_json2' AND xtype = 'FN')
    DROP function dbo.fn_web_service_plot_json2 ;
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_state' AND xtype = 'IF')
    DROP function dbo.fn_lake_state;
GO
/*
--- SELECT * FROM dbo.fn_lake_state('0C21DC6B-849C-20C3-CAF9-000CDAA217E3', 3)
--   select * from Lake_State where lake_id = '743a5733-bf0d-11d8-92e2-080020a0f4c9'
*/
CREATE function dbo.fn_lake_state( @lake_id uniqueidentifier,  @month int )
RETURNS  TABLE
  WITH SCHEMABINDING
AS
  RETURN
	SELECT TOP 1 lake_id, lake_name, pH, phosphorus, TDS, Conductivity, Alkalinity, Hardness, Sodium, Chloride
		, Bicarbonate, transparency, oxygen, Salinity, clarity, velocity, water_degree, air_degree, cold_cool, flow_stand
		, Stamp FROM
	(
		SELECT l.lake_id, lake_name, s.Stamp
			 , s.pH, s.phosphorus, TDS, Conductivity, Alkalinity, Hardness, Sodium, Chloride, Bicarbonate
			 , transparency, oxygen, Salinity, clarity, s.velocity, water_degree, air_degree, cold_cool, flow_stand, [month]
			   FROM dbo.Lake_State s JOIN dbo.lake l ON l.lake_id = s.lake_id
			   WHERE l.lake_id = @lake_id AND s.[month] = @month
		UNION ALL  
		SELECT TOP 1 l.lake_id, lake_name, s.Stamp
			 , s.pH, s.phosphorus, TDS, Conductivity, Alkalinity, Hardness, Sodium, Chloride, Bicarbonate
			 , transparency, oxygen, Salinity, clarity, s.velocity, water_degree, air_degree, cold_cool, flow_stand, [month]
			   FROM dbo.Lake_State s JOIN dbo.lake l ON l.lake_id = s.lake_id
			   WHERE l.lake_id = @lake_id ORDER BY stamp DESC
    )x
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
/*
    Calculates the current UTC-day page count from dbo.SessionHandler for the specified client IP address (IPv4 and/or IPv6) and host,
    excluding rows marked as banned, and returns the aggregated counterPage value as an integer.
*/
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_SessionHandlerTodayConsumedPages' AND xtype = 'FN')
    DROP function dbo.fn_SessionHandlerTodayConsumedPages;
GO

CREATE FUNCTION dbo.fn_SessionHandlerTodayConsumedPages (@ip4 VARCHAR(45), @host VARCHAR(255) )
    RETURNS INT
    WITH SCHEMABINDING
    AS
    BEGIN
        DECLARE @result INT;

        SELECT @result = ISNULL(SUM(ISNULL(counterPage, 0)), 0)
        FROM dbo.SessionHandler
        WHERE activityDate = CAST(GETUTCDATE() AS date)
          AND host = @host
          AND baned = 0
          AND ip4 = @ip4
          AND ip4 <> '';   -- required: without it the filtered indexes on ip4 cannot be used (see IsIpBanned)

        RETURN ISNULL(@result, 0);
    END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'IsIpBanned' AND xtype = 'FN')
    DROP function dbo.IsIpBanned
GO
/*
    SELECT TOP 1 id FROM SessionHandler WHERE baned = 1 AND (ip4 = '99.250.66.125')

    Called by dbo.IsIpBlocked, which FishTracker Global.asax.cs calls per request
    (Global.IsRequestIpBlocked, from Global.EnforceBannedIpRequestBlock) to refuse a banned caller
    with an opaque 404.

    A ban EXPIRES. Until 2026-08-04 this matched any baned = 1 row for the IP regardless of age, so
    one bad day blocked an address for ever: ~10.5k addresses were still blocked, some for tripping
    a daily page quota months earlier, and the developer loopback address was permanently locked out
    of the local site. Only rows whose activity day falls inside the retention window count now, so
    an IP that stops misbehaving is released automatically while a persistent abuser — which keeps
    earning fresh daily rows — stays blocked continuously.

    Window is tunable without a redeploy via global_configuration('ip_ban_window_days');
    defaults to 30 days when the row is missing or unparsable, and 0 means "today's bans only".
    activityDate is PERSISTED and covered by IX_SessionHandler_Baned_Ip4, so the predicate stays a
    single index seek. Dates are UTC to match DF_SessionHandler_startSess and spRegisterPageHit.

    "ip4 <> ''" is NOT redundant. That index is filtered on it, and SQL Server uses a filtered index only
    when the query itself states the filter; the RETURN above does not count. Without it (until 2026-12-22)
    each check scanned all 570k rows and deadlocked with the inserts of new visitors.

    FORCESEEK names the seek because production's statistics on this table cannot be relied on: on
    2026-12-22 they were from May (9,859 rows), the optimizer expected 167,011 rows for one IP and still
    chose the scan. If the index is renamed or its key changes, change it here and in dbo.spPersistIpBan.
    Also called by docapi JdbcIpBlockRepository (GET /api/v1/ip-block).
*/
CREATE FUNCTION dbo.IsIpBanned( @ip4 VARCHAR(45) )
RETURNS BIT
AS
BEGIN
    DECLARE @result BIT = 0;

    IF (@ip4 IS NULL OR @ip4 = '')
        RETURN 0;

    DECLARE @windowDays INT =
        ISNULL(TRY_CONVERT(INT, (SELECT config_value FROM dbo.global_configuration
                                  WHERE config_attribute = 'ip_ban_window_days')), 30);

    IF (@windowDays < 0)
        SET @windowDays = 0;

    IF EXISTS (
        SELECT 1 FROM dbo.SessionHandler WITH (FORCESEEK (IX_SessionHandler_Baned_Ip4 (baned, ip4)))
         WHERE baned = 1
           AND ip4 = @ip4
           AND ip4 <> ''
           AND activityDate >= DATEADD(day, -@windowDays, CAST(GETUTCDATE() AS date))
    )
        SET @result = 1;

    RETURN @result;
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_Ipv4ToBigint' AND xtype = 'FN')
    DROP function dbo.fn_Ipv4ToBigint
GO
/*
    Converts a dotted-quad IPv4 string ('a.b.c.d') to its 32-bit numeric value as a BIGINT
    (a*2^24 + b*2^16 + c*2^8 + d). Returns NULL for anything that is not a valid IPv4 address
    (NULL/empty, IPv6, wrong octet count, non-numeric or out-of-range octets). Used to range-match
    a caller IP against dbo.CloudProviderIpRange. PARSENAME splits on '.' and yields NULL unless
    there are exactly four parts, which also rejects 5+ part strings.
*/
CREATE FUNCTION dbo.fn_Ipv4ToBigint( @ip4 VARCHAR(45) )
RETURNS BIGINT
AS
BEGIN
    IF (@ip4 IS NULL OR @ip4 = '')
        RETURN NULL;

    DECLARE @o1 INT = TRY_CONVERT(INT, PARSENAME(@ip4, 4));
    DECLARE @o2 INT = TRY_CONVERT(INT, PARSENAME(@ip4, 3));
    DECLARE @o3 INT = TRY_CONVERT(INT, PARSENAME(@ip4, 2));
    DECLARE @o4 INT = TRY_CONVERT(INT, PARSENAME(@ip4, 1));

    IF (@o1 IS NULL OR @o2 IS NULL OR @o3 IS NULL OR @o4 IS NULL)
        RETURN NULL;
    IF (@o1 NOT BETWEEN 0 AND 255 OR @o2 NOT BETWEEN 0 AND 255
        OR @o3 NOT BETWEEN 0 AND 255 OR @o4 NOT BETWEEN 0 AND 255)
        RETURN NULL;

    RETURN CAST(@o1 AS BIGINT) * 16777216 + @o2 * 65536 + @o3 * 256 + @o4;
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'IsCloudProviderIp' AND xtype = 'FN')
    DROP function dbo.IsCloudProviderIp
GO
/*
    Returns 1 when @ip4 falls inside any datacenter / cloud-provider range in dbo.CloudProviderIpRange
    (AWS, GCP, Azure, Oracle, DigitalOcean, Alibaba, ...), otherwise 0. Because the stored ranges are
    disjoint, the single range that could contain @n is the one with the greatest ipStart <= @n; one
    index seek (IX_CPIR_ipStart) finds it and we confirm @n <= ipEnd. NULL/invalid IPs return 0.

    Used by Global.asax.cs (via dbo.IsIpBlocked) to refuse requests from hosting networks.
*/
CREATE FUNCTION dbo.IsCloudProviderIp( @ip4 VARCHAR(45) )
RETURNS BIT
AS
BEGIN
    DECLARE @n BIGINT = dbo.fn_Ipv4ToBigint(@ip4);

    IF (@n IS NULL)
        RETURN 0;

    DECLARE @ipEnd BIGINT;

    -- disabled = 0 only: a manually disabled range is excluded from blocking. Ranges are disjoint,
    -- so if the one range that could contain @n is disabled, no other (lower) enabled range covers it.
    SELECT TOP 1 @ipEnd = ipEnd
    FROM dbo.CloudProviderIpRange
    WHERE ipStart <= @n
      AND disabled = 0
    ORDER BY ipStart DESC;

    IF (@ipEnd IS NOT NULL AND @ipEnd >= @n)
        RETURN 1;

    RETURN 0;
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'IsIpBlocked' AND xtype = 'FN')
    DROP function dbo.IsIpBlocked
GO
/*
    Single entry point used by Global.asax.cs BeginRequest to decide whether to refuse a request:
    returns 1 if the IP is explicitly banned in SessionHandler (manual / rate-limit ban) OR it belongs
    to a known cloud / datacenter provider range. Keeping both checks behind one scalar means one DB
    round-trip per request. NULL/invalid/empty IPs return 0.
*/
CREATE FUNCTION dbo.IsIpBlocked( @ip4 VARCHAR(45) )
RETURNS BIT
AS
BEGIN
    IF (dbo.IsIpBanned(@ip4) = 1)
        RETURN 1;
    IF (dbo.IsCloudProviderIp(@ip4) = 1)
        RETURN 1;

    RETURN 0;
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_catch_memo_list' AND xtype = 'IF')
    DROP function dbo.fn_catch_memo_list
GO
--    @viewer_id NULL  => guest (coordinates are returned as NULL).
--    Private memos are returned only to their author and to admins.
--    can_edit reflects author + 60-day lock (admins always 1).
--    catch_memo_user_name is NULL when the account's user name is an e-mail address (sign-up without a display name).
--    catch_memo_angler: who caught it when not the author (set by docapi's MCP add_catch_log).
--    Called by: FishTracker wfRiverViewFishing.aspx.cs (Catch Log cards), aspcore WaterRepository.
CREATE OR ALTER FUNCTION dbo.fn_catch_memo_list
(
    @lake_id   UNIQUEIDENTIFIER,
    @viewer_id UNIQUEIDENTIFIER,
    @is_admin  BIT
)
RETURNS TABLE
AS
RETURN
(
    SELECT
        m.catch_memo_id,
        m.catch_memo_lake_id,
        m.catch_memo_userid,
        m.catch_memo_fish_id,
        COALESCE(NULLIF(m.catch_memo_species, N''), f.fish_name) AS catch_memo_species,
        m.catch_memo_angler,
        f.fish_latin AS catch_memo_fish_latin,
        m.catch_memo_title,
        m.catch_memo_text,
        CASE WHEN @viewer_id IS NULL THEN NULL ELSE m.catch_memo_lat END AS catch_memo_lat,
        CASE WHEN @viewer_id IS NULL THEN NULL ELSE m.catch_memo_lon END AS catch_memo_lon,
        m.catch_memo_method,
        m.catch_memo_tackle,
        m.catch_memo_lure,
        m.catch_memo_catch_date,
        m.catch_memo_weight,
        m.catch_memo_weight_unit,
        m.catch_memo_length,
        m.catch_memo_length_unit,
        m.catch_memo_released,
        m.catch_memo_private,
        m.catch_memo_weather_temp,
        m.catch_memo_weather_pressure,
        m.catch_memo_weather_text,
        m.catch_memo_weather_icon,
        m.catch_memo_water_temp,
        m.catch_memo_created,
        m.catch_memo_updated,
        CASE WHEN u.userName LIKE '%@%' THEN NULL ELSE u.userName END AS catch_memo_user_name,
        (SELECT COUNT(*)        FROM dbo.catch_memo_photo p WHERE p.catch_memo_photo_memoid = m.catch_memo_id) AS photo_count,
        CAST(CASE
            WHEN @is_admin = 1 THEN 1
            WHEN @viewer_id IS NOT NULL AND m.catch_memo_userid = @viewer_id
                 AND DATEDIFF(DAY, m.catch_memo_created, SYSUTCDATETIME()) <= 60 THEN 1
            ELSE 0
        END AS BIT) AS can_edit,
        -- Personal best: this catch's weight (normalized to kg) equals the author's max for this
        -- species (by fish_id) across all their catches. Ties are all flagged; free-text species
        -- (no fish_id) and weightless catches never qualify.
        CAST(CASE
            WHEN m.catch_memo_fish_id IS NOT NULL AND m.catch_memo_weight IS NOT NULL
                 AND pb.best_weight_kg IS NOT NULL
                 AND ( CASE WHEN m.catch_memo_weight_unit = 'lb' THEN m.catch_memo_weight * 0.45359237 ELSE m.catch_memo_weight END )
                     = pb.best_weight_kg
            THEN 1 ELSE 0
        END AS BIT) AS catch_memo_is_pb,
        COALESCE(lf.status, 0) AS catch_memo_fish_status
    FROM dbo.catch_memo m
    LEFT JOIN dbo.fish  f ON f.fish_id = m.catch_memo_fish_id
    LEFT JOIN dbo.Users u ON u.id      = m.catch_memo_userid
    LEFT JOIN dbo.lake_fish lf ON lf.lake_Id = m.catch_memo_lake_id AND lf.fish_Id = m.catch_memo_fish_id
    OUTER APPLY (
        SELECT MAX(CASE WHEN m2.catch_memo_weight_unit = 'lb' THEN m2.catch_memo_weight * 0.45359237 ELSE m2.catch_memo_weight END) AS best_weight_kg
        FROM dbo.catch_memo m2
        WHERE m2.catch_memo_userid  = m.catch_memo_userid
          AND m2.catch_memo_fish_id = m.catch_memo_fish_id
          AND m2.catch_memo_weight IS NOT NULL
    ) pb
    WHERE m.catch_memo_lake_id = @lake_id
      AND ( @is_admin = 1
            OR ( @viewer_id IS NOT NULL AND m.catch_memo_userid = @viewer_id )
            -- Everyone else (guests + other logged-in users) sees a memo only when it is
            -- public AND "complete". An incomplete draft -- no catch date AND no visible
            -- (non-hidden) photo -- stays visible to its author and admins only, so a bare
            -- stub that a registered user started but never filled in never shows publicly.
            OR ( m.catch_memo_private = 0
                 AND ( m.catch_memo_catch_date IS NOT NULL
                       OR EXISTS ( SELECT 1 FROM dbo.catch_memo_photo p
                                   WHERE p.catch_memo_photo_memoid = m.catch_memo_id
                                     AND p.catch_memo_photo_hidden  = 0 ) ) ) )
);
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
-- fn_catch_memo_json : complete JSON export of a single catch memo, for the admin-only
-- "Download JSON" link on the Fishing page. Includes every memo column, the resolved fish
-- name/latin, the author's display name, the selected photos (metadata + the image bytes as
-- base64 -- FOR JSON base64-encodes varbinary automatically) and ALL comments. Returns a single
-- JSON object, or NULL when the memo id does not exist. No visibility filtering here: the caller
-- (the web page / endpoint) is responsible for restricting this to admins.
--
-- @top_photos controls how many photos are embedded (they dominate the payload size):
--     NULL (default) -> ALL photos, including hidden ones (full export).
--     0              -> NO photos (metadata/comments only).
--     1              -> the single best photo: most-liked, ties broken by first-added
--                       (ord, then upload time); if none are liked this is just the first-added.
--     n (> 1)        -> the top n photos by that same "best" ranking, if that many exist.
-- For any positive @top_photos only NON-hidden photos are eligible (matching the public gallery);
-- NULL still returns everything so an admin can audit hidden/removed photos.
-- Called by: FishTracker wfCatchMemoJson.aspx.cs (admin export); docapi JdbcCatchLogCommandRepository reads a
-- memo back with @top_photos = 0 after the MCP add_catch_log / add_catch_log_photo write it, and (.find) reads the
-- stored memo that update_catch_log changes.
CREATE OR ALTER FUNCTION dbo.fn_catch_memo_json (@memo_id UNIQUEIDENTIFIER, @top_photos INT = NULL)
RETURNS NVARCHAR(MAX)
AS
BEGIN
    RETURN
    (
        SELECT
            m.catch_memo_id,
            m.catch_memo_lake_id,
            m.catch_memo_userid,
            u.userName   AS catch_memo_user_name,
            m.catch_memo_fish_id,
            f.fish_name  AS catch_memo_fish_name,
            f.fish_latin AS catch_memo_fish_latin,
            m.catch_memo_species,
            m.catch_memo_angler,
            m.catch_memo_title,
            m.catch_memo_text,
            m.catch_memo_lat,
            m.catch_memo_lon,
            m.catch_memo_method,
            m.catch_memo_tackle,
            m.catch_memo_lure,
            m.catch_memo_catch_date,
            m.catch_memo_weight,
            m.catch_memo_weight_unit,
            m.catch_memo_length,
            m.catch_memo_length_unit,
            m.catch_memo_released,
            m.catch_memo_private,
            m.catch_memo_weather_temp,
            m.catch_memo_weather_pressure,
            m.catch_memo_weather_text,
            m.catch_memo_weather_icon,
            m.catch_memo_water_temp,
            m.catch_memo_created,
            m.catch_memo_updated,
            m.catch_memo_cloned_from,
            (
                SELECT
                    p.catch_memo_photo_id,
                    p.catch_memo_photo_label,
                    p.catch_memo_photo_description,
                    p.catch_memo_photo_author,
                    p.catch_memo_photo_ord,
                    p.catch_memo_photo_stamp,
                    p.catch_memo_photo_hidden,
                    DATALENGTH(p.catch_memo_photo_pic) AS catch_memo_photo_bytes,
                    p.catch_memo_photo_pic
                FROM dbo.catch_memo_photo p
                WHERE p.catch_memo_photo_memoid = m.catch_memo_id
                  AND (
                        @top_photos IS NULL                 -- all photos (incl. hidden)
                        OR (
                            @top_photos > 0                 -- top-n by "best" ranking, visible only
                            AND p.catch_memo_photo_hidden = 0
                            AND p.catch_memo_photo_id IN (
                                SELECT TOP (COALESCE(@top_photos, 0)) p2.catch_memo_photo_id
                                FROM dbo.catch_memo_photo p2
                                WHERE p2.catch_memo_photo_memoid = m.catch_memo_id
                                  AND p2.catch_memo_photo_hidden = 0
                                ORDER BY ( SELECT COUNT(*) FROM dbo.catch_memo_photo_like l
                                           WHERE l.catch_memo_photo_like_photoid = p2.catch_memo_photo_id ) DESC,
                                         p2.catch_memo_photo_ord  ASC,
                                         p2.catch_memo_photo_stamp ASC
                            )
                        )
                      )                                     -- @top_photos = 0 (or negative) -> no rows
                ORDER BY p.catch_memo_photo_ord, p.catch_memo_photo_stamp
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ) AS photos,
            (
                SELECT
                    c.catch_memo_comment_id,
                    c.catch_memo_comment_userid,
                    cu.userName AS catch_memo_comment_user_name,
                    c.catch_memo_comment_text,
                    c.catch_memo_comment_created,
                    c.catch_memo_comment_deleted
                FROM dbo.catch_memo_comment c
                LEFT JOIN dbo.Users cu ON cu.id = c.catch_memo_comment_userid
                WHERE c.catch_memo_comment_memoid = m.catch_memo_id
                ORDER BY c.catch_memo_comment_created
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ) AS comments
        FROM dbo.catch_memo m
        LEFT JOIN dbo.fish  f ON f.fish_id = m.catch_memo_fish_id
        LEFT JOIN dbo.Users u ON u.id      = m.catch_memo_userid
        WHERE m.catch_memo_id = @memo_id
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_catch_log_write_state' AND xtype = 'IF')
    DROP function dbo.fn_catch_log_write_state
GO
-- What a catch-log write must check first, in one row, because dbo.sp_add_catch_memo and
-- dbo.sp_add_catch_memo_photo skip silently: a memo for a missing water body would still be inserted (no
-- foreign key), and a fourth photo is simply not stored. Any argument may be NULL (its flag is then 0).
--   lake_exists    @lake_id is a dbo.lake row
--   fish_exists    @fish_id is a dbo.fish row
--   memo_exists    @memo_id is a dbo.catch_memo row
--   visible_photos non-hidden photos on @memo_id (sp_add_catch_memo_photo allows 3)
-- Called by: docapi JdbcCatchLogCommandRepository (fishExists, photoCount, add, addPhoto) for the MCP tools
-- add_catch_log / add_catch_log_photo.
CREATE OR ALTER FUNCTION dbo.fn_catch_log_write_state
(
    @lake_id UNIQUEIDENTIFIER,
    @fish_id UNIQUEIDENTIFIER,
    @memo_id UNIQUEIDENTIFIER
)
RETURNS TABLE
AS
RETURN
(
    SELECT
        CAST(CASE WHEN EXISTS (SELECT 1 FROM dbo.lake l WHERE l.lake_id = @lake_id) THEN 1 ELSE 0 END AS BIT) AS lake_exists,
        CAST(CASE WHEN EXISTS (SELECT 1 FROM dbo.fish f WHERE f.fish_id = @fish_id) THEN 1 ELSE 0 END AS BIT) AS fish_exists,
        CAST(CASE WHEN EXISTS (SELECT 1 FROM dbo.catch_memo m WHERE m.catch_memo_id = @memo_id) THEN 1 ELSE 0 END AS BIT) AS memo_exists,
        (SELECT COUNT(*) FROM dbo.catch_memo_photo p
          WHERE p.catch_memo_photo_memoid = @memo_id AND p.catch_memo_photo_hidden = 0) AS visible_photos
);
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_catch_memo_mine_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_catch_memo_mine_json
GO
-- fn_catch_memo_mine_json : one account's own catch logs on every water body, newest catch first (the
-- catch date, else when it was logged), at most @limit (1..200, default 50). Private ones included: the
-- caller is their author. Each has its water body's name and place, the weather snapshot, can_edit (the
-- portal's 60-day lock) and its visible photo ids. Returns a JSON array, '[]' when there are none.
-- Called by: docapi CatchLogController GET /api/v1/catch/mine (envfish-droid's catch log), the account from
-- cproxy's X-Fish-User.
CREATE OR ALTER FUNCTION dbo.fn_catch_memo_mine_json (@userid UNIQUEIDENTIFIER, @limit INT = 50)
RETURNS NVARCHAR(MAX)
AS
BEGIN
    DECLARE @top INT = CASE WHEN @limit IS NULL OR @limit < 1 THEN 50 WHEN @limit > 200 THEN 200 ELSE @limit END;
    RETURN COALESCE((
        SELECT TOP (@top)
               m.catch_memo_id                                          AS catchLogId
             , m.catch_memo_lake_id                                     AS lakeId
             , v.lake_name                                              AS lakeName
             , v.state                                                  AS state
             , v.country                                                AS country
             , m.catch_memo_fish_id                                     AS fishId
             , COALESCE(NULLIF(m.catch_memo_species, N''), f.fish_name) AS species
             , m.catch_memo_angler                                      AS angler
             , m.catch_memo_title                                       AS title
             , m.catch_memo_text                                        AS [text]
             , m.catch_memo_lat                                         AS lat
             , m.catch_memo_lon                                         AS lon
             , m.catch_memo_method                                      AS method
             , m.catch_memo_tackle                                      AS tackle
             , m.catch_memo_lure                                        AS lure
             , m.catch_memo_catch_date                                  AS catchDate
             , m.catch_memo_weight                                      AS weight
             , m.catch_memo_weight_unit                                 AS weightUnit
             , m.catch_memo_length                                      AS [length]
             , m.catch_memo_length_unit                                 AS lengthUnit
             , m.catch_memo_released                                    AS released
             , m.catch_memo_private                                     AS [private]
             , m.catch_memo_weather_temp                                AS [weather.temp]
             , m.catch_memo_weather_pressure                            AS [weather.pressure]
             , m.catch_memo_weather_text                                AS [weather.text]
             , m.catch_memo_weather_icon                                AS [weather.icon]
             , m.catch_memo_water_temp                                  AS [weather.water]
             , m.catch_memo_created                                     AS created
             , m.catch_memo_updated                                     AS updated
             , CAST(CASE WHEN DATEDIFF(DAY, m.catch_memo_created, SYSUTCDATETIME()) <= 60 THEN 1 ELSE 0 END AS BIT) AS canEdit
             , JSON_QUERY(COALESCE((
                   SELECT p.catch_memo_photo_id          AS photoId
                        , p.catch_memo_photo_ord         AS ord
                        , p.catch_memo_photo_description AS [description]
                        , p.catch_memo_photo_author      AS author
                     FROM dbo.catch_memo_photo p
                    WHERE p.catch_memo_photo_memoid = m.catch_memo_id
                      AND p.catch_memo_photo_hidden = 0
                    ORDER BY p.catch_memo_photo_ord, p.catch_memo_photo_stamp
                      FOR JSON PATH), N'[]'))                           AS photos
          FROM dbo.catch_memo m
          LEFT JOIN dbo.vw_lake v ON v.lake_id = m.catch_memo_lake_id
          LEFT JOIN dbo.fish    f ON f.fish_id = m.catch_memo_fish_id
         WHERE m.catch_memo_userid = @userid
         ORDER BY COALESCE(m.catch_memo_catch_date, m.catch_memo_created) DESC, m.catch_memo_created DESC
           FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]');
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_user_spot_list_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_user_spot_list_json
GO
-- fn_user_spot_list_json : @userid's saved spots, newest first, with the water body's name and place when the spot is
-- on one. Returns a JSON array, '[]' when there are none.
-- Called by: docapi SpotController GET /api/v1/spot/mine (envfish-droid saved spots).
CREATE OR ALTER FUNCTION dbo.fn_user_spot_list_json (@userid UNIQUEIDENTIFIER)
RETURNS NVARCHAR(MAX)
AS
BEGIN
    RETURN COALESCE((
        SELECT s.user_spot_id      AS spotId
             , s.user_spot_name    AS name
             , s.user_spot_lat     AS lat
             , s.user_spot_lon     AS lon
             , s.user_spot_note    AS note
             , s.user_spot_lake_id AS lakeId
             , v.lake_name         AS lakeName
             , v.state             AS state
             , v.country           AS country
             , s.user_spot_created AS created
             , s.user_spot_updated AS updated
          FROM dbo.user_spot s
          LEFT JOIN dbo.vw_lake v ON v.lake_id = s.user_spot_lake_id
         WHERE s.user_spot_userid = @userid
         ORDER BY s.user_spot_created DESC
           FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]');
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_user_follow_list_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_user_follow_list_json
GO
-- fn_user_follow_list_json : what @userid follows, newest first: {"waters":[{lakeId, lakeName, locType, state,
-- country, since}], "fish":[{fishId, fishName, latin, since}]}. A target deleted since is left out. Empty arrays when
-- there are none.
-- Called by: docapi FollowController GET /api/v1/follow/mine (envfish-droid Me tab "Following").
CREATE OR ALTER FUNCTION dbo.fn_user_follow_list_json (@userid UNIQUEIDENTIFIER)
RETURNS NVARCHAR(MAX)
AS
BEGIN
    RETURN (
        SELECT JSON_QUERY(COALESCE((
                   SELECT v.lake_id AS lakeId, v.lake_name AS lakeName, v.locType AS locType, v.state AS state,
                          v.country AS country, f.user_follow_created AS since
                     FROM dbo.user_follow f
                     JOIN dbo.vw_lake v ON v.lake_id = f.user_follow_target
                    WHERE f.user_follow_userid = @userid AND f.user_follow_kind = 1
                    ORDER BY f.user_follow_created DESC
                      FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]')) AS waters
             , JSON_QUERY(COALESCE((
                   SELECT x.fish_id AS fishId, x.fish_name AS fishName, x.fish_latin AS latin,
                          f.user_follow_created AS since
                     FROM dbo.user_follow f
                     JOIN dbo.fish x ON x.fish_id = f.user_follow_target
                    WHERE f.user_follow_userid = @userid AND f.user_follow_kind = 2
                    ORDER BY f.user_follow_created DESC
                      FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]')) AS fish
           FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_push_device_any' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_push_device_any
GO
-- fn_push_device_any : 1 when at least one phone gets push alerts, else 0. The news sweep asks this first and reads no
-- news while it is 0.
-- Called by: docapi PushDeliveryRepository (PushNotifier, every 5 minutes).
CREATE OR ALTER FUNCTION dbo.fn_push_device_any ()
RETURNS BIT
AS
BEGIN
    RETURN CASE WHEN EXISTS (SELECT 1 FROM dbo.push_device) THEN 1 ELSE 0 END;
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_comment_list_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_lake_comment_list_json
GO
-- fn_lake_comment_list_json : the comments on water body @lake, newest first, at most @limit (1-100, else 50):
-- {"guid", "lakeName", "total", "comments":[{commentId, author, mine, created, text}]}. Deleted comments are left out
-- (and not counted in total). author is the account's userName, or null when that is an e-mail address (early Google
-- sign-ins stored the e-mail there) or the account is gone; mine = written by @viewer (NULL for nobody); created is
-- UTC ISO-8601 with Z; ids are lower-case. NULL when @lake is not a water body.
-- Called by: docapi RiverCommentController GET /api/v1/river/comments/{guid} (envfish-droid water-body "Comments").
CREATE OR ALTER FUNCTION dbo.fn_lake_comment_list_json (@lake UNIQUEIDENTIFIER, @viewer UNIQUEIDENTIFIER, @limit INT)
RETURNS NVARCHAR(MAX)
AS
BEGIN
    DECLARE @n INT = CASE WHEN @limit IS NULL OR @limit < 1 OR @limit > 100 THEN 50 ELSE @limit END;
    RETURN (
        SELECT LOWER(CONVERT(char(36), l.lake_id)) AS guid, l.lake_name AS lakeName,
               (SELECT COUNT(*) FROM dbo.lake_comment c
                 WHERE c.lake_comment_lakeid = l.lake_id AND c.lake_comment_deleted = 0) AS total,
               JSON_QUERY(COALESCE((
                   SELECT TOP (@n) LOWER(CONVERT(char(36), c.lake_comment_id)) AS commentId,
                          CASE WHEN u.userName LIKE '%@%' THEN NULL ELSE NULLIF(LTRIM(RTRIM(u.userName)), '') END AS author,
                          CAST(CASE WHEN c.lake_comment_userid = @viewer THEN 1 ELSE 0 END AS bit) AS mine,
                          CONVERT(varchar(19), c.lake_comment_created, 126) + 'Z' AS created,
                          c.lake_comment_text AS [text]
                     FROM dbo.lake_comment c
                     LEFT JOIN dbo.Users u ON u.id = c.lake_comment_userid
                    WHERE c.lake_comment_lakeid = l.lake_id AND c.lake_comment_deleted = 0
                    ORDER BY c.lake_comment_created DESC, c.lake_comment_id DESC
                      FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]')) AS comments
          FROM dbo.lake l
         WHERE l.lake_id = @lake
           FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES);
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_account_deletion_list' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_account_deletion_list
GO
-- fn_account_deletion_list : the deletion requests an admin still has to complete (envfish-droid P4-04), with the date
-- each is due (30 days after it was asked) and how much public content the account has.
-- Called by: FishTracker Editor/Moderation.aspx.
CREATE OR ALTER FUNCTION dbo.fn_account_deletion_list ()
RETURNS TABLE
AS
RETURN
(
    SELECT d.account_deletion_userid AS userid, u.userName, u.email, d.account_deletion_source AS source,
           d.account_deletion_requested AS requested, DATEADD(DAY, 30, d.account_deletion_requested) AS due,
           (SELECT COUNT(*) FROM dbo.catch_memo m WHERE m.catch_memo_userid = d.account_deletion_userid) AS catches,
           (SELECT COUNT(*) FROM dbo.catch_memo m
             WHERE m.catch_memo_userid = d.account_deletion_userid AND m.catch_memo_private = 0
               AND (m.catch_memo_catch_date IS NOT NULL
                    OR EXISTS (SELECT 1 FROM dbo.catch_memo_photo p
                                WHERE p.catch_memo_photo_memoid = m.catch_memo_id AND p.catch_memo_photo_hidden = 0))) AS sharedCatches,
           (SELECT COUNT(*) FROM dbo.lake_comment c
             WHERE c.lake_comment_userid = d.account_deletion_userid AND c.lake_comment_deleted = 0)
         + (SELECT COUNT(*) FROM dbo.catch_memo_comment c
             WHERE c.catch_memo_comment_userid = d.account_deletion_userid AND c.catch_memo_comment_deleted = 0) AS comments
      FROM dbo.account_deletion d
      JOIN dbo.Users u ON u.id = d.account_deletion_userid
     WHERE d.account_deletion_completed IS NULL
);
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_content_report_queue' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_content_report_queue
GO
-- fn_content_report_queue : the reported comments and catch logs waiting for an admin (envfish-droid P4-04), one row
-- per item: how many accounts reported it, their reasons, and the item itself. kind 1 water-body comment, 2 catch log,
-- 3 an angler (P4-07): target and authorId are the account, body the posts they were reported from, one per line, and
-- comments / sharedCatches count what the account shows in public (NULL for the other kinds). STRING_AGG and not FOR XML:
-- one control character in a reason or a comment makes FOR XML fail, and with it the whole queue.
-- Called by: FishTracker Editor/Moderation.aspx.
CREATE OR ALTER FUNCTION dbo.fn_content_report_queue ()
RETURNS TABLE
AS
RETURN
(
    SELECT q.kind, q.target, q.reports, q.firstReported,
           (SELECT STRING_AGG(CAST(r.content_report_reason AS nvarchar(max)), N'; ') WITHIN GROUP (ORDER BY r.content_report_created)
              FROM dbo.content_report r
             WHERE r.content_report_kind = q.kind AND r.content_report_target = q.target
               AND r.content_report_status = 0 AND r.content_report_reason IS NOT NULL) AS reasons,
           CASE q.kind
                WHEN 1 THEN CAST(c.lake_comment_text AS nvarchar(max))
                WHEN 3 THEN (SELECT STRING_AGG(COALESCE(N'Comment: ' + CAST(ic.lake_comment_text AS nvarchar(max)),
                                                        CASE WHEN im.catch_memo_id IS NOT NULL THEN N'Catch log: ' END + COALESCE(NULLIF(im.catch_memo_species, N''), jf.fish_name, N'no species')
                                                          + COALESCE(N' | ' + NULLIF(im.catch_memo_title, N''), N'')),
                                               NCHAR(10)) WITHIN GROUP (ORDER BY i.reported)
                               FROM (SELECT r.content_report_item AS item, MIN(r.content_report_created) AS reported
                                       FROM dbo.content_report r
                                      WHERE r.content_report_kind = 3 AND r.content_report_target = q.target AND r.content_report_status = 0
                                      GROUP BY r.content_report_item) i
                               LEFT JOIN dbo.lake_comment ic ON ic.lake_comment_id = i.item
                               LEFT JOIN dbo.catch_memo im   ON im.catch_memo_id = i.item
                               LEFT JOIN dbo.fish jf         ON jf.fish_id = im.catch_memo_fish_id)
                ELSE STUFF(COALESCE(N' | ' + NULLIF(COALESCE(NULLIF(m.catch_memo_species, N''), f.fish_name), N''), N'')
                         + COALESCE(N' | ' + NULLIF(m.catch_memo_angler, N''), N'')
                         + COALESCE(N' | ' + NULLIF(m.catch_memo_title, N''), N'')
                         + COALESCE(N' | ' + NULLIF(CAST(m.catch_memo_text AS nvarchar(max)), N''), N''), 1, 3, N'') END AS body,
           CAST(u.userName AS nvarchar(64)) AS author,
           CASE q.kind WHEN 3 THEN q.target ELSE COALESCE(c.lake_comment_userid, m.catch_memo_userid) END AS authorId,
           l.lake_id AS lakeId, l.lake_name AS lakeName,
           (SELECT COUNT(*) FROM dbo.catch_memo_photo p WHERE p.catch_memo_photo_memoid = m.catch_memo_id AND p.catch_memo_photo_hidden = 0) AS photos,
           CASE WHEN q.kind = 3 THEN (SELECT COUNT(*) FROM dbo.lake_comment n
                                       WHERE n.lake_comment_userid = q.target AND n.lake_comment_deleted = 0) END AS comments,
           CASE WHEN q.kind = 3 THEN (SELECT COUNT(*) FROM dbo.catch_memo n
                                       WHERE n.catch_memo_userid = q.target AND n.catch_memo_private = 0
                                         AND (n.catch_memo_catch_date IS NOT NULL
                                              OR EXISTS (SELECT 1 FROM dbo.catch_memo_photo p
                                                          WHERE p.catch_memo_photo_memoid = n.catch_memo_id AND p.catch_memo_photo_hidden = 0))) END AS sharedCatches
      FROM (SELECT content_report_kind AS kind, content_report_target AS target,
                   COUNT(DISTINCT content_report_userid) AS reports, MIN(content_report_created) AS firstReported
              FROM dbo.content_report
             WHERE content_report_status = 0
             GROUP BY content_report_kind, content_report_target) q
      LEFT JOIN dbo.lake_comment c ON q.kind = 1 AND c.lake_comment_id = q.target
      LEFT JOIN dbo.catch_memo m   ON q.kind = 2 AND m.catch_memo_id = q.target
      LEFT JOIN dbo.fish f         ON f.fish_id = m.catch_memo_fish_id
      LEFT JOIN dbo.Users u        ON u.id = CASE q.kind WHEN 3 THEN q.target ELSE COALESCE(c.lake_comment_userid, m.catch_memo_userid) END
      LEFT JOIN dbo.lake l         ON l.lake_id = COALESCE(c.lake_comment_lakeid, m.catch_memo_lake_id)
);
GO
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_user_is_deleted' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_user_is_deleted
GO
-- fn_user_is_deleted : 1 when account @userid is deleted (dbo.Users.deleted = 1), else 0, also for an unknown or NULL id.
-- A sign-in cookie or token stays valid after the account is deleted, so every procedure through which a user saves
-- something asks this first. Called by: sp_add_catch_memo(_photo, _comment), sp_clone_catch_memo, sp_user_spot_save,
-- sp_user_follow_set, sp_toggle_catch_memo_photo_like, sp_content_report_add, sp_lake_comment_add,
-- sp_send_user_message, sp_block_user_sender, sp_add_catch_pending_fish, sp_email_change_token_store,
-- sp_account_profile_save, fn_catch_memo_get.
CREATE FUNCTION dbo.fn_user_is_deleted(@userid UNIQUEIDENTIFIER)
RETURNS BIT
AS
BEGIN
    RETURN CASE WHEN EXISTS (SELECT 1 FROM dbo.Users WHERE id = @userid AND deleted = 1) THEN 1 ELSE 0 END;
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_catch_memo_get' AND xtype = 'IF')
    DROP function dbo.fn_catch_memo_get
GO
-- 5. fn_catch_memo_get : single memo for the edit form -----------------------
-- Called by: FishTracker wfCatchMemoEdit.aspx.cs, aspcore CatchMemoEditorRepository. Returns catch_memo_angler
-- for display; the editors do not change it (sp_add_catch_memo keeps it when @angler is NULL).
CREATE OR ALTER FUNCTION dbo.fn_catch_memo_get
(
    @memo_id   UNIQUEIDENTIFIER,
    @viewer_id UNIQUEIDENTIFIER,
    @is_admin  BIT
)
RETURNS TABLE
AS
RETURN
(
    SELECT
        m.catch_memo_id,
        m.catch_memo_lake_id,
        m.catch_memo_userid,
        m.catch_memo_fish_id,
        m.catch_memo_species,
        m.catch_memo_angler,
        m.catch_memo_title,
        m.catch_memo_text,
        m.catch_memo_lat,
        m.catch_memo_lon,
        m.catch_memo_method,
        m.catch_memo_tackle,
        m.catch_memo_lure,
        m.catch_memo_catch_date,
        m.catch_memo_weight,
        m.catch_memo_weight_unit,
        m.catch_memo_length,
        m.catch_memo_length_unit,
        m.catch_memo_released,
        m.catch_memo_private,
        m.catch_memo_weather_temp,
        m.catch_memo_weather_pressure,
        m.catch_memo_weather_text,
        m.catch_memo_weather_icon,
        m.catch_memo_water_temp,
        m.catch_memo_created,
        m.catch_memo_updated,
        CAST(CASE
            WHEN @is_admin = 1 THEN 1
            WHEN @viewer_id IS NOT NULL AND m.catch_memo_userid = @viewer_id AND dbo.fn_user_is_deleted(@viewer_id) = 0
                 AND DATEDIFF(DAY, m.catch_memo_created, SYSUTCDATETIME()) <= 60 THEN 1
            ELSE 0
        END AS BIT) AS can_edit
    FROM dbo.catch_memo m
    WHERE m.catch_memo_id = @memo_id
);
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_catch_memo_pending_clone_id' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_catch_memo_pending_clone_id
GO
-- fn_catch_memo_pending_clone_id : the id of this user's unfinished clone, if any. A clone (see
-- sp_clone_catch_memo -- catch_memo_cloned_from IS NOT NULL) is "unfinished" until it has a
-- species (catalog fish_id or free-text species) AND at least one non-hidden photo -- until then,
-- the user may not start cloning another memo (wfCatchMemoEdit.aspx.cs enforces this both when
-- rendering the "Clone" link and again here before creating a new clone).
CREATE FUNCTION dbo.fn_catch_memo_pending_clone_id(@userid UNIQUEIDENTIFIER)
RETURNS UNIQUEIDENTIFIER
AS
BEGIN
    DECLARE @id UNIQUEIDENTIFIER;
    SELECT TOP 1 @id = m.catch_memo_id
    FROM dbo.catch_memo m
    WHERE m.catch_memo_userid = @userid
      AND m.catch_memo_cloned_from IS NOT NULL
      AND (
            (m.catch_memo_fish_id IS NULL AND (m.catch_memo_species IS NULL OR LTRIM(RTRIM(m.catch_memo_species)) = N''))
         OR NOT EXISTS (SELECT 1 FROM dbo.catch_memo_photo p
                         WHERE p.catch_memo_photo_memoid = m.catch_memo_id AND p.catch_memo_photo_hidden = 0)
          );
    RETURN @id;
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------

-- 6. fn_catch_memo_photo_handler : raw bytes for HandlerImage.ashx -----------
CREATE OR ALTER FUNCTION dbo.fn_catch_memo_photo_handler
(
    @memo_id  UNIQUEIDENTIFIER,
    @photo_id UNIQUEIDENTIFIER
)
RETURNS VARBINARY(MAX)
AS
BEGIN
    DECLARE @pic VARBINARY(MAX);
    SELECT TOP 1 @pic = catch_memo_photo_pic
    FROM dbo.catch_memo_photo
    WHERE catch_memo_photo_memoid = @memo_id
      AND catch_memo_photo_id     = @photo_id
      AND catch_memo_photo_hidden = 0;
    RETURN @pic;
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_catch_memo_photo_list' AND xtype = 'IF')
    DROP function dbo.fn_catch_memo_photo_list
GO
-- fn_catch_memo_photo_list : photo ids for one memo (gallery). Hidden photos (soft-deleted by a
-- non-admin via sp_del_catch_memo_photo) are excluded -- only a physical delete (admin) removes
-- a row outright.
CREATE OR ALTER FUNCTION dbo.fn_catch_memo_photo_list (@memo_id UNIQUEIDENTIFIER)
RETURNS TABLE
AS
RETURN
(
    SELECT catch_memo_photo_id, catch_memo_photo_label, catch_memo_photo_ord,
           catch_memo_photo_description, catch_memo_photo_author, catch_memo_photo_stamp
    FROM dbo.catch_memo_photo
    WHERE catch_memo_photo_memoid = @memo_id
      AND catch_memo_photo_hidden = 0
);
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_catch_memo_photo_gallery' AND xtype = 'IF')
    DROP function dbo.fn_catch_memo_photo_gallery
GO
-- fn_catch_memo_photo_gallery : the gallery for one memo, with per-photo "like" data. This is the
-- like-aware successor to fn_catch_memo_photo_list (kept for backward compat during rollout):
--   * like_count   -- total likes on the photo.
--   * viewer_liked -- 1 when @viewer_id (the logged-in user) has liked it; always 0 for guests.
--   * GUEST RULE: a guest (@viewer_id IS NULL) receives only the single "best" photo -- the
--     most-liked one (ties broken by ord, then upload time). A logged-in user gets every
--     non-hidden photo. (Only logged-in users may like; guests just see the best shot + its count.)
CREATE OR ALTER FUNCTION dbo.fn_catch_memo_photo_gallery
(
    @memo_id   UNIQUEIDENTIFIER,
    @viewer_id UNIQUEIDENTIFIER
)
RETURNS TABLE
AS
RETURN
(
    WITH base AS (
        SELECT
            p.catch_memo_photo_id,
            p.catch_memo_photo_label,
            p.catch_memo_photo_ord,
            p.catch_memo_photo_description,
            p.catch_memo_photo_author,
            p.catch_memo_photo_stamp,
            ( SELECT COUNT(*) FROM dbo.catch_memo_photo_like l
              WHERE l.catch_memo_photo_like_photoid = p.catch_memo_photo_id ) AS like_count,
            CAST(CASE WHEN @viewer_id IS NOT NULL AND EXISTS (
                        SELECT 1 FROM dbo.catch_memo_photo_like l2
                        WHERE l2.catch_memo_photo_like_photoid = p.catch_memo_photo_id
                          AND l2.catch_memo_photo_like_userid  = @viewer_id )
                      THEN 1 ELSE 0 END AS BIT) AS viewer_liked,
            ROW_NUMBER() OVER (
                ORDER BY ( SELECT COUNT(*) FROM dbo.catch_memo_photo_like l3
                           WHERE l3.catch_memo_photo_like_photoid = p.catch_memo_photo_id ) DESC,
                         p.catch_memo_photo_ord ASC,
                         p.catch_memo_photo_stamp ASC ) AS rn
        FROM dbo.catch_memo_photo p
        WHERE p.catch_memo_photo_memoid = @memo_id
          AND p.catch_memo_photo_hidden = 0
    )
    SELECT catch_memo_photo_id, catch_memo_photo_label, catch_memo_photo_ord,
           catch_memo_photo_description, catch_memo_photo_author, catch_memo_photo_stamp,
           like_count, viewer_liked
    FROM base
    WHERE @viewer_id IS NOT NULL   -- logged-in: all non-hidden photos
       OR rn = 1                   -- guest: only the single best photo
);
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_catch_memo_comment_list' AND xtype = 'IF')
    DROP function dbo.fn_catch_memo_comment_list
GO
-- fn_catch_memo_comment_list : the discussion thread for one memo (oldest-first is applied by the
-- caller's ORDER BY). Returns each comment with its author's display name. Visible to everyone,
-- including guests -- posting is gated, reading is not. The name is NULL when it is an e-mail address.
CREATE OR ALTER FUNCTION dbo.fn_catch_memo_comment_list (@memo_id UNIQUEIDENTIFIER)
RETURNS TABLE
AS
RETURN
(
    SELECT
        c.catch_memo_comment_id,
        c.catch_memo_comment_memoid,
        c.catch_memo_comment_userid,
        c.catch_memo_comment_text,
        c.catch_memo_comment_created,
        c.catch_memo_comment_deleted,
        CASE WHEN u.userName LIKE '%@%' THEN NULL ELSE u.userName END AS catch_memo_comment_user_name
    FROM dbo.catch_memo_comment c
    LEFT JOIN dbo.Users u ON u.id = c.catch_memo_comment_userid
    WHERE c.catch_memo_comment_memoid = @memo_id
);
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_default_latest_catch_json' AND xtype = 'FN')
    DROP function dbo.fn_default_latest_catch_json
GO
-- fn_default_latest_catch_json : a cut-down sibling of fn_catch_memo_json -- same single-JSON-object
-- shape, but for the "Latest Catch" card on Default.aspx (replaces the old "Recently Edited" /
-- "Latest Waters" cards there) instead of the admin "Download JSON" export: just the fields the
-- compact homepage card needs (note, display date, water body, one photo). The photo is referenced by
-- catch_memo_photo_id, which Default.aspx shows through ~/Editor/HandlerImage.ashx?catchphoto=<id>
-- (cacheable by the browser). catch_memo_photo_pic (base64 via FOR JSON) is filled ONLY when the chosen
-- photo has no id, as a fallback the page renders as a data: URI; otherwise it is present as null.
-- 2026-12-17: the bytes used to be embedded always -- ~313K chars (~626 KB NVARCHAR) per home page
-- view that the page then threw away, 0.5-3 s on the wire to WinHost. See unit_test@DefaultLatestCatch.sql.
-- Applies the same public/complete visibility rule as the guest branch of fn_catch_memo_list -- a
-- private memo, or an incomplete draft (no catch date AND no visible photo), is never returned --
-- plus a non-empty-note requirement on top. catch_memo_photo_id/_pic are the memo's single "best"
-- photo (most-liked, ties broken by upload order -- same ranking as fn_catch_memo_photo_gallery's
-- guest branch), or both NULL when the memo has no non-hidden photo. Returns NULL when no memo
-- qualifies.
-- Called by: FishTracker Default.aspx.cs (LoadLatestCatch).
--     SELECT dbo.fn_default_latest_catch_json();
CREATE OR ALTER FUNCTION dbo.fn_default_latest_catch_json()
RETURNS NVARCHAR(MAX)
AS
BEGIN
    RETURN
    (
        SELECT TOP 1
            m.catch_memo_id,
            m.catch_memo_lake_id,
            l.lake_name,
            m.catch_memo_text,
            COALESCE(CAST(m.catch_memo_catch_date AS DATE), CAST(m.catch_memo_created AS DATE)) AS catch_memo_display_date,
            best.catch_memo_photo_id,
            CASE WHEN best.catch_memo_photo_id IS NULL THEN best.catch_memo_photo_pic END AS catch_memo_photo_pic
        FROM dbo.catch_memo m
        LEFT JOIN dbo.Lake l ON l.Lake_id = m.catch_memo_lake_id
        OUTER APPLY (
            SELECT TOP 1 p.catch_memo_photo_id, p.catch_memo_photo_pic
            FROM dbo.catch_memo_photo p
            WHERE p.catch_memo_photo_memoid = m.catch_memo_id
              AND p.catch_memo_photo_hidden = 0
            ORDER BY ( SELECT COUNT(*) FROM dbo.catch_memo_photo_like l2
                       WHERE l2.catch_memo_photo_like_photoid = p.catch_memo_photo_id ) DESC,
                     p.catch_memo_photo_ord ASC,
                     p.catch_memo_photo_stamp ASC
        ) best
        WHERE m.catch_memo_private = 0
          AND m.catch_memo_text IS NOT NULL AND LTRIM(RTRIM(m.catch_memo_text)) <> N''
          AND ( m.catch_memo_catch_date IS NOT NULL
                OR EXISTS ( SELECT 1 FROM dbo.catch_memo_photo p2
                            WHERE p2.catch_memo_photo_memoid = m.catch_memo_id
                              AND p2.catch_memo_photo_hidden  = 0 ) )
        ORDER BY COALESCE(m.catch_memo_catch_date, m.catch_memo_created) DESC
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
-- ============================================================================================
-- Per-tab "Save JSON" export for the Editor/LakeEditor.aspx tab family. One dbo.fn_lake_<tab>_json
-- scalar function per tab, each returning that tab's page as a single self-contained JSON object
-- (binary — photos, maps, tributary pics — embedded base64 via FOR JSON), complete enough to refill
-- the page. All are anchored on dbo.lake so an unknown lake id returns NULL (same contract as
-- dbo.fn_news_json). Served by Editor/HandlerImage.ashx?lakejson=<guid>&tab=<name>, admin-gated there;
-- the handler whitelists <name> and maps it to the matching function (no dynamic SQL).
--   description -> LakeEditor.aspx   stats -> LakeState.aspx      maps -> LakeMap.aspx
--   source/mouth -> EditLakeLink.aspx (Type 16/32)               tributary -> EditTributary.aspx
--   fishing -> EditLakeFish.aspx     regulation -> LakeRegulation.aspx   view -> Resources/wfRiverViewer.aspx
-- ============================================================================================
--     SELECT dbo.fn_lake_description_json('a55caadf-2892-e811-9104-00155d007b12');
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_description_json' AND xtype = 'FN')
    DROP function dbo.fn_lake_description_json
GO
-- fn_lake_description_json : the Description tab (LakeEditor.aspx) — every editable field PLUS the
-- photo gallery, each picture's bytes embedded as base64.
-- Unlike dbo.fn_lake_edit (which INNER JOINs vw_lake and so only sees lakes that have their
-- source/mouth Tributaries placeholders) this LEFT JOINs vw_lake: the core fields always come back
-- from dbo.lake, and source_name/mouth_name are simply null when vw_lake has no row.
CREATE FUNCTION dbo.fn_lake_description_json( @lake_id uniqueidentifier )
RETURNS NVARCHAR(MAX)
AS
BEGIN
    DECLARE @mli nvarchar(max) =
        (SELECT STRING_AGG(CONVERT(nvarchar(50), mli), ',') FROM dbo.WaterStation WHERE lakeid = @lake_id);
    RETURN
    (
        SELECT TOP 1
            CONVERT(varchar(36), l.lake_id)          AS guid,
            CONVERT(varchar(36), l.secondary_id)     AS secondaryGuid,
            l.lake_name                              AS lakeName,
            l.alt_name                               AS altName,
            l.[native]                               AS nativeName,
            l.french_name                            AS french,
            w.source_name                            AS source,
            CONVERT(varchar(36), l.source)           AS sourceId,
            w.mouth_name                             AS mouth,
            CONVERT(varchar(36), l.mouth)            AS mouthId,
            l.link                                   AS link,
            l.locType                                AS type,
            l.length                                 AS length_km,
            l.width                                  AS width_km,
            l.shoreline                              AS shoreline_km,
            l.depth                                  AS maxDepth_m,
            l.volume                                 AS volume_km3,
            l.surface                                AS surface_km2,
            l.discharge                              AS discharge_m3s,
            l.basin                                  AS basin_km2,
            l.watershield                            AS watershield_km2,
            l.drainage                               AS drainage,
            l.CGNDB                                  AS cgndb,
            l.CGNDM                                  AS cgndm,
            l.state_id                               AS stateId,
            l.lake_road_access                       AS roadAccess,
            @mli                                     AS mli,
            CAST(COALESCE(l.is_fishing_prohibited, 0) AS bit) AS fishingProhibited,
            CAST(COALESCE(l.isolated, 0) AS bit)     AS isolated,
            CAST(COALESCE(l.noFish, 0) AS bit)       AS noFish,
            CAST(CASE WHEN EXISTS (SELECT 1 FROM dbo.lake_fish lf WHERE lf.lake_id = l.lake_id)
                      THEN 1 ELSE 0 END AS bit)      AS isFish,
            CAST(COALESCE(l.reviewed, 0) AS bit)     AS reviewed,
            l.descript                               AS description,
            CONVERT(varchar(19), l.stamp, 126)       AS stamp,
            -- photo gallery: metadata + the picture bytes base64-embedded; always an array (never null)
            JSON_QUERY(ISNULL((
                SELECT
                    i.lake_image_id                              AS id,
                    i.lake_image_source                          AS source,
                    i.lake_image_author                          AS author,
                    i.lake_image_link                            AS link,
                    i.lake_image_label                           AS label,
                    i.lake_image_lat                             AS lat,
                    i.lake_image_lon                             AS lon,
                    i.lake_image_type                            AS type,
                    CONVERT(varchar(10), i.lake_image_stamp, 23) AS date,
                    i.lake_image_pic                             AS pic
                FROM dbo.lake_image i
                WHERE i.lake_image_ownerid = l.lake_id
                ORDER BY i.lake_image_stamp
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]'))                                AS images
        FROM dbo.lake l
        LEFT JOIN dbo.vw_lake w ON w.lake_id = l.lake_id
        WHERE l.lake_id = @lake_id
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
--     SELECT dbo.fn_lake_stats_json('a55caadf-2892-e811-9104-00155d007b12');
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_stats_json' AND xtype = 'FN')
    DROP function dbo.fn_lake_stats_json
GO
-- fn_lake_stats_json : the Stats tab (LakeState.aspx) — the per-month water-state rows. Always emits
-- ALL 12 months (Jan..Dec) so the export can rebuild every month the page edits; a month with a
-- Lake_State row carries its data and hasData=1, a month without one is a placeholder (null
-- measurements, hasData=0). cold_cool/flow_stand are emitted raw (null when unset) rather than
-- defaulted to 0, so an empty placeholder month is not misreported as "cold"/"flow".
CREATE FUNCTION dbo.fn_lake_stats_json( @lake_id uniqueidentifier )
RETURNS NVARCHAR(MAX)
AS
BEGIN
    RETURN
    (
        SELECT TOP 1
            CONVERT(varchar(36), l.lake_id) AS guid,
            l.lake_name                     AS lakeName,
            JSON_QUERY(ISNULL((
                SELECT
                    m.mo           AS [month],
                    s.PH           AS ph,
                    s.Phosphorus   AS phosphorus,
                    s.TDS          AS tds,
                    s.Conductivity AS conductivity,
                    s.Alkalinity   AS alkalinity,
                    s.Hardness     AS hardness,
                    s.Sodium       AS sodium,
                    s.Chloride     AS chloride,
                    s.Bicarbonate  AS bicarbonate,
                    s.Transparency AS transparency,
                    s.Oxygen       AS oxygen,
                    s.Salinity     AS salinity,
                    s.clarity      AS clarity,
                    s.velocity     AS velocity,
                    s.water_degree AS waterDegree,
                    s.air_degree   AS airDegree,
                    CAST(s.cold_cool  AS bit)              AS coldCool,
                    CAST(s.flow_stand AS bit)              AS flowStand,
                    CONVERT(varchar(19), s.stamp, 126)     AS stamp,
                    CAST(CASE WHEN s.Lake_id IS NULL THEN 0 ELSE 1 END AS bit) AS hasData
                FROM (VALUES (1),(2),(3),(4),(5),(6),(7),(8),(9),(10),(11),(12)) m(mo)
                LEFT JOIN dbo.Lake_State s ON s.Lake_id = l.lake_id AND s.[month] = m.mo
                ORDER BY m.mo
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS states
        FROM dbo.lake l
        WHERE l.lake_id = @lake_id
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-- Called by: docapi RegulationController (GET /api/v1/region/regulation/{country} and
--   /api/v1/region/regulation/{country}/{state}) via JdbcRegulationQueryRepository -- the region-scope
--   counterpart of fn_lake_regulation_json above. Returns province/state-wide rules when @state is
--   given, or whole-country rules (state IS NULL) when it's omitted -- these are two DIFFERENT,
--   non-overlapping sets of rows, not a country roll-up of every province's rules. Zone- and
--   water-body-scoped rows (zone_id / Lake_id set) are never returned here.
--     SELECT dbo.fn_region_regulation_json('CA', 'ON');  -- province/state-wide
--     SELECT dbo.fn_region_regulation_json('US', NULL);  -- whole-country
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_region_regulation_json' AND xtype = 'FN')
    DROP function dbo.fn_region_regulation_json
GO
CREATE FUNCTION dbo.fn_region_regulation_json( @country char(2), @state char(2) = NULL )
RETURNS NVARCHAR(MAX)
AS
BEGIN
    RETURN
    (
        SELECT
            @country AS country,
            @state   AS state,
            JSON_QUERY(ISNULL((
                SELECT
                    CONVERT(varchar(36), r.regulations_id)          AS id,
                    r.regulations_part                              AS part,
                    r.resident_type                                 AS residentType,
                    CONVERT(varchar(36), r.fish_id)                 AS fishId,
                    CONVERT(varchar(36), r.chain)                   AS chain,
                    r.reg_year                                      AS regYear,
                    CONVERT(varchar(10), r.regulations_date_start, 23) AS dateStart,
                    r.regulations_start                             AS startText,
                    CONVERT(varchar(10), r.regulations_date_end, 23)   AS dateEnd,
                    r.regulations_end                               AS endText,
                    r.regulations_sport                             AS sport,
                    r.regulations_sport_text                        AS sportText,
                    r.regulations_consr                             AS consr,
                    r.regulations_consr_text                        AS consrText,
                    r.possession_sport                              AS possessionSport,
                    r.possession_consr                              AS possessionConsr,
                    r.min_length_cm                                 AS minLengthCm,
                    r.slot_min_cm                                   AS slotMinCm,
                    r.slot_max_cm                                   AS slotMaxCm,
                    r.slot_over_limit                                AS slotOverLimit,
                    r.method_flags                                  AS methodFlags,
                    r.day_flags                                     AS dayFlags,
                    r.regulations_code                              AS code,
                    r.regulations_link                              AS link,
                    r.regulations_text                              AS ruleText,
                    CONVERT(varchar(19), r.regulations_stamp, 126)  AS stamp
                FROM dbo.regulations r
                WHERE r.country = @country
                  AND ((@state IS NULL AND r.state IS NULL) OR r.state = @state)
                  AND r.zone_id IS NULL AND r.Lake_id IS NULL
                ORDER BY r.reg_year DESC, r.regulations_part
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS regulations
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
--     SELECT dbo.fn_lake_source_json('a55caadf-2892-e811-9104-00155d007b12');
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_source_json' AND xtype = 'FN')
    DROP function dbo.fn_lake_source_json
GO
-- fn_lake_source_json : the Source tab (EditLakeLink.aspx?Type=16) — the source link row(s)
-- (dbo.Tributaries side = 16) with the linked point's name and its location fields.
CREATE FUNCTION dbo.fn_lake_source_json( @lake_id uniqueidentifier )
RETURNS NVARCHAR(MAX)
AS
BEGIN
    RETURN
    (
        SELECT TOP 1
            CONVERT(varchar(36), l.lake_id) AS guid,
            l.lake_name                     AS lakeName,
            JSON_QUERY(ISNULL((
                SELECT
                    t.id                                        AS id,
                    CONVERT(varchar(36), t.Lake_id)             AS pointId,
                    p.lake_name                                 AS pointName,
                    t.lat                                       AS lat,
                    t.lon                                       AS lon,
                    t.elevation                                 AS elevation,
                    t.Country                                   AS country,
                    t.State                                     AS state,
                    t.county                                    AS county,
                    t.city                                      AS city,
                    t.district                                  AS district,
                    t.municipality                              AS municipality,
                    t.region                                    AS region,
                    t.zone                                      AS zone,
                    t.coast                                     AS coast,
                    t.location                                  AS location,
                    t.descript                                  AS description,
                    CONVERT(varchar(19), t.Tributaries_stamp, 126) AS stamp,
                    t.pic                                       AS pic
                FROM dbo.Tributaries t
                LEFT JOIN dbo.lake p ON p.lake_id = t.Lake_id
                WHERE t.Main_Lake_id = l.lake_id AND t.side = 16
                ORDER BY t.id
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS sources
        FROM dbo.lake l
        WHERE l.lake_id = @lake_id
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
--     SELECT dbo.fn_lake_mouth_json('a55caadf-2892-e811-9104-00155d007b12');
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_mouth_json' AND xtype = 'FN')
    DROP function dbo.fn_lake_mouth_json
GO
-- fn_lake_mouth_json : the Mouth tab (EditLakeLink.aspx?Type=32) — the mouth link row(s)
-- (dbo.Tributaries side = 32), same shape as fn_lake_source_json.
CREATE FUNCTION dbo.fn_lake_mouth_json( @lake_id uniqueidentifier )
RETURNS NVARCHAR(MAX)
AS
BEGIN
    RETURN
    (
        SELECT TOP 1
            CONVERT(varchar(36), l.lake_id) AS guid,
            l.lake_name                     AS lakeName,
            JSON_QUERY(ISNULL((
                SELECT
                    t.id                                        AS id,
                    CONVERT(varchar(36), t.Lake_id)             AS pointId,
                    p.lake_name                                 AS pointName,
                    t.lat                                       AS lat,
                    t.lon                                       AS lon,
                    t.elevation                                 AS elevation,
                    t.Country                                   AS country,
                    t.State                                     AS state,
                    t.county                                    AS county,
                    t.city                                      AS city,
                    t.district                                  AS district,
                    t.municipality                              AS municipality,
                    t.region                                    AS region,
                    t.zone                                      AS zone,
                    t.coast                                     AS coast,
                    t.location                                  AS location,
                    t.descript                                  AS description,
                    CONVERT(varchar(19), t.Tributaries_stamp, 126) AS stamp,
                    t.pic                                       AS pic
                FROM dbo.Tributaries t
                LEFT JOIN dbo.lake p ON p.lake_id = t.Lake_id
                WHERE t.Main_Lake_id = l.lake_id AND t.side = 32
                ORDER BY t.id
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS mouths
        FROM dbo.lake l
        WHERE l.lake_id = @lake_id
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
--     SELECT dbo.fn_lake_tributary_json('a55caadf-2892-e811-9104-00155d007b12');
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_tributary_json' AND xtype = 'FN')
    DROP function dbo.fn_lake_tributary_json
GO
-- fn_lake_tributary_json : the Tributary tab (EditTributary.aspx) — every dbo.Tributaries row for the
-- water body (all sides), each with the linked point's name and flow side.
CREATE FUNCTION dbo.fn_lake_tributary_json( @lake_id uniqueidentifier )
RETURNS NVARCHAR(MAX)
AS
BEGIN
    RETURN
    (
        SELECT TOP 1
            CONVERT(varchar(36), l.lake_id) AS guid,
            l.lake_name                     AS lakeName,
            JSON_QUERY(ISNULL((
                SELECT
                    t.id                                        AS id,
                    t.side                                      AS side,
                    CONVERT(varchar(36), t.Lake_id)             AS pointId,
                    p.lake_name                                 AS pointName,
                    t.lat                                       AS lat,
                    t.lon                                       AS lon,
                    t.elevation                                 AS elevation,
                    t.coast                                     AS coast,
                    t.Country                                   AS country,
                    t.State                                     AS state,
                    t.county                                    AS county,
                    t.city                                      AS city,
                    t.district                                  AS district,
                    t.municipality                              AS municipality,
                    t.region                                    AS region,
                    t.zone                                      AS zone,
                    t.location                                  AS location,
                    t.descript                                  AS description,
                    CONVERT(varchar(19), t.Tributaries_stamp, 126) AS stamp
                FROM dbo.Tributaries t
                LEFT JOIN dbo.lake p ON p.lake_id = t.Lake_id
                WHERE t.Main_Lake_id = l.lake_id
                ORDER BY t.side, t.id
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS tributaries
        FROM dbo.lake l
        WHERE l.lake_id = @lake_id
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
--     SELECT dbo.fn_lake_inflows_json('4094E667-BBE3-11D8-92E2-080020A0F4C9', 50);
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_inflows_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_lake_inflows_json
GO
-- fn_lake_inflows_json : the water bodies that flow INTO one water body -- the reverse of its own link rows,
-- which fn_lake_tributary_json returns. Called by docapi's RiverController (GET /api/v1/river/tributaries/{guid})
-- and the MCP tool get_water_body_tributaries (McpToolCatalog), both via JdbcRiverQueryRepository.tributaries.
-- An inflow is recorded one of two ways, and each water body is listed once:
--   link 'mouth'  - its mouth (Tributaries side 32) is this water body, read through dbo.fn_SubTributary
--   link 'inflow' - this water body holds a side-4 row for it (how sp_add_tributary records an inflow
--                   on a lake/pond/reservoir); used only when there is no mouth row
-- lat/lon/country/state are those of the junction row. @limit is clamped to 1..200 (NULL -> 50); `total`
-- counts every inflow. Returns NULL for an unknown water body, else
--   {"guid","lakeName","total","limit","tributaries":[{ "lakeId","lakeName","altName","frenchName","locType",
--    "CGNDB","CGNDM","link","lat","lon","country","state" }]}, by name.
CREATE FUNCTION dbo.fn_lake_inflows_json( @lake_id uniqueidentifier, @limit int )
RETURNS nvarchar(max)
AS
BEGIN
    SET @limit = CASE WHEN @limit IS NULL THEN 50 WHEN @limit < 1 THEN 1 WHEN @limit > 200 THEN 200 ELSE @limit END;

    IF NOT EXISTS (SELECT 1 FROM dbo.lake WHERE lake_id = @lake_id)
        RETURN NULL;

    DECLARE @hit TABLE ( lake_id uniqueidentifier NOT NULL PRIMARY KEY, link varchar(8) NOT NULL
                       , lat float NULL, lon float NULL, country char(2) NULL, state char(2) NULL );

    INSERT INTO @hit (lake_id, link, lat, lon, country, state)
        SELECT x.lake_id, 'mouth', x.lat, x.lon, x.country, x.state
          FROM ( SELECT s.Lake_id AS lake_id, s.lat, s.lon, RTRIM(s.country) AS country, RTRIM(s.state) AS state
                      , ROW_NUMBER() OVER (PARTITION BY s.Lake_id ORDER BY s.side, s.id) AS rn
                   FROM dbo.fn_SubTributary(@lake_id) s
                  WHERE (s.side & 32) <> 0 AND s.Lake_id <> @lake_id ) x
         WHERE x.rn = 1;

    INSERT INTO @hit (lake_id, link, lat, lon, country, state)
        SELECT x.lake_id, 'inflow', x.lat, x.lon, x.country, x.state
          FROM ( SELECT t.Lake_id AS lake_id, t.lat, t.lon, RTRIM(t.Country) AS country, RTRIM(t.State) AS state
                      , ROW_NUMBER() OVER (PARTITION BY t.Lake_id ORDER BY t.id) AS rn
                   FROM dbo.Tributaries t
                  WHERE t.Main_Lake_id = @lake_id AND t.side = 4 AND t.Lake_id <> @lake_id ) x
         WHERE x.rn = 1
           AND NOT EXISTS (SELECT 1 FROM @hit h WHERE h.lake_id = x.lake_id);

    RETURN (
        SELECT CONVERT(varchar(36), l.lake_id) AS guid
             , l.lake_name                     AS lakeName
             , (SELECT COUNT(*) FROM @hit h JOIN dbo.lake i ON i.lake_id = h.lake_id) AS total
             , @limit                          AS limit
             , JSON_QUERY(ISNULL((
                   SELECT TOP (@limit)
                          h.lake_id          AS lakeId
                        , i.lake_name        AS lakeName
                        , i.alt_name         AS altName
                        , i.french_name      AS frenchName
                        , i.locType          AS locType
                        , RTRIM(i.CGNDB)     AS [CGNDB]
                        , RTRIM(i.CGNDM)     AS [CGNDM]
                        , h.link             AS link
                        , h.lat              AS lat
                        , h.lon              AS lon
                        , h.country          AS country
                        , h.state            AS state
                     FROM @hit h
                     JOIN dbo.lake i ON i.lake_id = h.lake_id
                    ORDER BY i.lake_name, h.lake_id
                      FOR JSON PATH, INCLUDE_NULL_VALUES
               ), N'[]')) AS tributaries
          FROM dbo.lake l
         WHERE l.lake_id = @lake_id
           FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
--     SELECT dbo.fn_lake_names_json(N'["eba567df-2892-e811-9104-00155d007b12"]');
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_names_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_lake_names_json
GO
-- fn_lake_names_json : name and type of the water bodies in a list, for map layers that come from MySQL envmap, which
-- has no lake table. One call per answer, however many water bodies it holds (a map box: up to 2000).
-- Caller: docapi JdbcLakeNameRepository (GET /api/v1/map/shapes, GET /api/v1/river/barriers/{guid}).
-- @lake_ids: a JSON array of GUID strings. Returns [{"lakeId","lakeName","locType"}], each water body once; entries
-- that are not GUIDs or not in dbo.lake are left out; [] for NULL, text that is not JSON, or no match.
CREATE FUNCTION dbo.fn_lake_names_json( @lake_ids nvarchar(max) )
RETURNS nvarchar(max)
AS
BEGIN
    IF ISNULL(ISJSON(@lake_ids), 0) <> 1
        RETURN N'[]';

    RETURN ISNULL((
        SELECT CONVERT(varchar(36), l.lake_id) AS lakeId
             , l.lake_name                     AS lakeName
             , l.locType                       AS locType
          FROM dbo.lake l
         WHERE l.lake_id IN (SELECT TRY_CONVERT(uniqueidentifier, j.[value]) FROM OPENJSON(@lake_ids) j)
         ORDER BY l.lake_id
           FOR JSON PATH, INCLUDE_NULL_VALUES
    ), N'[]');
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_dam_map' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_lake_dam_map            -- replaced by fn_lake_barrier_map (dams + waterfalls)
GO
-- fn_lake_barrier_map removed (group D, 2026-12-07): dams, waterfalls and shapes live on MySQL envmap only, and their
-- symbol angle (bar_deg) is computed by mysql/envmap/load/barrier_angle.py, a port of this function.
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_barrier_map' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_lake_barrier_map
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
--     SELECT dbo.fn_lake_fishing_json('a55caadf-2892-e811-9104-00155d007b12');
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_fishing_json' AND xtype = 'FN')
    DROP function dbo.fn_lake_fishing_json
GO
-- fn_lake_fishing_json : the Fishing tab (EditLakeFish.aspx) — the species assigned to the water body
-- (dbo.lake_fish) with each fish's name and per-water-body flags.
CREATE FUNCTION dbo.fn_lake_fishing_json( @lake_id uniqueidentifier )
RETURNS NVARCHAR(MAX)
AS
BEGIN
    RETURN
    (
        SELECT TOP 1
            CONVERT(varchar(36), l.lake_id) AS guid,
            l.lake_name                     AS lakeName,
            JSON_QUERY(ISNULL((
                SELECT
                    CONVERT(varchar(36), lf.fish_id)            AS fishId,
                    f.fish_name                                 AS fishName,
                    lf.probability                              AS probability,
                    lf.probability_source_type                  AS probabilitySourceType,
                    lf.status                                   AS status,
                    lf.spawn                                    AS spawn,
                    lf.tributaries                              AS tributaries,
                    lf.forbidden                                AS forbidden,
                    lf.Distribution                             AS distribution,
                    lf.note                                     AS note,
                    lf.method                                   AS method,
                    lf.link                                     AS link,
                    CONVERT(varchar(19), lf.last_catch, 126)    AS lastCatch,
                    CONVERT(varchar(19), lf.stamp, 126)         AS stamp
                FROM dbo.lake_fish lf
                LEFT JOIN dbo.fish f ON f.fish_id = lf.fish_id
                WHERE lf.lake_id = l.lake_id
                ORDER BY f.fish_name
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS fish
        FROM dbo.lake l
        WHERE l.lake_id = @lake_id
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
--     SELECT dbo.fn_lake_regulation_json('a55caadf-2892-e811-9104-00155d007b12');
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_regulation_json' AND xtype = 'FN')
    DROP function dbo.fn_lake_regulation_json
GO
-- fn_lake_regulation_json : the Regulation tab (LakeRegulation.aspx) — the regulation rows tied to
-- this specific water body (dbo.regulations WHERE Lake_id = @lake). Zone-wide rules (Lake_id NULL) are
-- not this water body's own rows and are excluded.
CREATE FUNCTION dbo.fn_lake_regulation_json( @lake_id uniqueidentifier )
RETURNS NVARCHAR(MAX)
AS
BEGIN
    RETURN
    (
        SELECT TOP 1
            CONVERT(varchar(36), l.lake_id) AS guid,
            l.lake_name                     AS lakeName,
            JSON_QUERY(ISNULL((
                SELECT
                    CONVERT(varchar(36), r.regulations_id)          AS id,
                    r.regulations_part                              AS part,
                    r.resident_type                                 AS residentType,
                    r.country                                       AS country,
                    r.state                                         AS state,
                    r.zone_id                                       AS zoneId,
                    CONVERT(varchar(36), r.fish_id)                 AS fishId,
                    CONVERT(varchar(36), r.chain)                   AS chain,
                    r.reg_year                                      AS regYear,
                    CONVERT(varchar(10), r.regulations_date_start, 23) AS dateStart,
                    r.regulations_start                             AS startText,
                    CONVERT(varchar(10), r.regulations_date_end, 23)   AS dateEnd,
                    r.regulations_end                               AS endText,
                    r.regulations_sport                             AS sport,
                    r.regulations_sport_text                        AS sportText,
                    r.regulations_consr                             AS consr,
                    r.regulations_consr_text                        AS consrText,
                    r.possession_sport                              AS possessionSport,
                    r.possession_consr                              AS possessionConsr,
                    r.min_length_cm                                 AS minLengthCm,
                    r.slot_min_cm                                   AS slotMinCm,
                    r.slot_max_cm                                   AS slotMaxCm,
                    r.slot_over_limit                               AS slotOverLimit,
                    r.method_flags                                  AS methodFlags,
                    r.day_flags                                     AS dayFlags,
                    r.regulations_code                              AS code,
                    r.regulations_link                              AS link,
                    r.regulations_text                              AS ruleText,
                    CONVERT(varchar(19), r.regulations_stamp, 126)  AS stamp
                FROM dbo.regulations r
                WHERE r.Lake_id = l.lake_id
                ORDER BY r.reg_year DESC, r.regulations_part
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS regulations
        FROM dbo.lake l
        WHERE l.lake_id = @lake_id
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_viewer_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_lake_viewer_json
GO
-- fn_lake_viewer_json : everything one view of Resources/wfRiverViewer.aspx (the public General tab) reads, as one
-- document (2026-12-19), so the page takes it from docapi and runs no SQL Server query itself. Each member is one of
-- the page's old reads, under the SQL column names it used:
--   info            fn_lake_view_info's XML document, as text (the page parses it as before)
--   lake            the dbo.vw_lake row: source_*/mouth_* (id, name, country, state, district, region, municipality,
--                   county, city, elevation, zone, lat, lon, location, description) and descript
--   has_regulations the Regulations tab has rules (dbo.fn_lake_regulation_view_rules, as ResDbLayer.HasRegulations)
--   through_river   {lake_id, lake_name} of dbo.fn_lake_through_river (a lake's single through-watercourse), or null
--   through_lakes   [{lake_id, lake_name}] of dbo.fn_river_through_lakes, by name
--   catches         [{catch_memo_id, catch_memo_fish_id, catch_memo_lat, catch_memo_lon, catch_memo_title,
--                   catch_memo_species}] of dbo.fn_catch_memo_list(@lake, @viewer, @admin) with a position (the
--                   function hides positions from guests and other anglers' private memos)
--   stations        [{sid, mli, lat, lon, locName}] of dbo.fn_lake_water_stations
--   images          [{lake_image_id, lake_image_source, lake_image_author, lake_image_link}] in stamp order (the newer photo first on the same stamp, as the page showed them), no bytes
--                   (dbo.fn_lake_image_pic serves one)
--   own_regulations the water body's own rules (Lake_id = @lake), newest reg_year first; the decimal sizes as text
--                   ("35.0") and the dates as yyyy-mm-dd, as the page printed them
--   tributaries     dbo.fn_ViewTributary(@lake, @istrial, n) by lake_name, with num (the page splits by num % 2)
--   close_by        dbo.fn_GetCloseLake(@lake, @istrial, n) by lake_name, with num
--   fish            dbo.fn_EditLakeFish(@lake) in sid order with the hover card of each species: the best
--                   dbo.SearchFishList match for its name (preview_fish_id) and that species' dbo.fn_edit_fish_general
--                   name, Latin name, description and picture (preview_*)
-- n is 256 for an admin, 13 otherwise (the page's rowcount). NULL when the water body is not in dbo.vw_lake.
-- Called by: docapi GET /api/v1/river/viewer/{guid} (JdbcRiverQueryRepository.viewer).
--     SELECT dbo.fn_lake_viewer_json('0c61747e-849c-20c3-5ba4-2c626455a57a', 1, NULL, 0);
CREATE FUNCTION dbo.fn_lake_viewer_json( @lake uniqueidentifier, @istrial int, @viewer uniqueidentifier, @admin bit )
RETURNS nvarchar(max)
AS
BEGIN
    IF NOT EXISTS (SELECT 1 FROM dbo.vw_lake WHERE lake_id = @lake)
        RETURN NULL;

    DECLARE @rowcount int = CASE WHEN @admin = 1 THEN 256 ELSE 13 END;
    DECLARE @trial int = CASE WHEN @istrial = 0 THEN 0 ELSE 1 END;
    DECLARE @thru uniqueidentifier = dbo.fn_lake_through_river(@lake);

    RETURN
    (
        SELECT
            (SELECT TOP 1 doc FROM dbo.fn_lake_view_info(@lake)) AS info,
            JSON_QUERY((
                SELECT TOP 1
                    v.source_id, v.source_name, v.source_country, v.source_state, v.source_district, v.source_region,
                    v.source_municipality, v.source_county, v.source_city, v.source_Elevation AS source_elevation,
                    v.source_zone, v.source_Lat AS source_lat, v.source_Lon AS source_lon, v.source_location,
                    v.source_description,
                    v.mouth_id, v.mouth_name, v.mouth_country, v.mouth_state, v.mouth_district, v.mouth_region,
                    v.mouth_municipality, v.mouth_county, v.mouth_city, v.mouth_Elevation AS mouth_elevation,
                    v.mouth_zone, v.mouth_Lat AS mouth_lat, v.mouth_Lon AS mouth_lon, v.mouth_location,
                    v.mouth_description,
                    v.descript
                FROM dbo.vw_lake v
                WHERE v.lake_id = @lake
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
            )) AS lake,
            CAST(CASE WHEN EXISTS (SELECT 1 FROM dbo.fn_lake_regulation_view_rules(@lake)) THEN 1 ELSE 0 END AS bit) AS has_regulations,
            JSON_QUERY((
                SELECT TOP 1 v.lake_id, v.lake_name
                FROM dbo.vw_lake v
                WHERE v.lake_id = @thru
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
            )) AS through_river,
            JSON_QUERY(ISNULL((
                SELECT t.lake_id, t.lake_name
                FROM dbo.fn_river_through_lakes(@lake) t
                ORDER BY t.lake_name
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS through_lakes,
            JSON_QUERY(ISNULL((
                SELECT m.catch_memo_id, m.catch_memo_fish_id, m.catch_memo_lat, m.catch_memo_lon, m.catch_memo_title,
                       m.catch_memo_species
                FROM dbo.fn_catch_memo_list(@lake, @viewer, @admin) m
                WHERE m.catch_memo_lat IS NOT NULL AND m.catch_memo_lon IS NOT NULL
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS catches,
            JSON_QUERY(ISNULL((
                SELECT s.sid, s.mli, s.lat, s.lon, s.locName
                FROM dbo.fn_lake_water_stations(@lake) s
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS stations,
            JSON_QUERY(ISNULL((
                SELECT i.lake_image_id, i.lake_image_source, i.lake_image_author, i.lake_image_link
                FROM dbo.lake_image i
                WHERE i.lake_image_ownerid = @lake
                ORDER BY i.lake_image_stamp, i.lake_image_id DESC
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS images,
            JSON_QUERY(ISNULL((
                SELECT r.fish_id, f.fish_name, r.country, r.state, r.reg_year, r.regulations_part, r.resident_type,
                       r.regulations_text, r.regulations_sport, r.regulations_consr, r.possession_sport, r.possession_consr,
                       CONVERT(varchar(12), r.min_length_cm) AS min_length_cm,
                       CONVERT(varchar(12), r.slot_min_cm)   AS slot_min_cm,
                       CONVERT(varchar(12), r.slot_max_cm)   AS slot_max_cm,
                       r.slot_over_limit, r.method_flags, r.regulations_code,
                       CONVERT(char(10), r.regulations_date_start, 23) AS regulations_date_start, r.regulations_start,
                       CONVERT(char(10), r.regulations_date_end, 23)   AS regulations_date_end,   r.regulations_end
                FROM dbo.regulations r
                LEFT JOIN dbo.fish f ON f.fish_id = r.fish_id
                WHERE r.Lake_id = @lake
                ORDER BY r.reg_year DESC, f.fish_name, r.id
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS own_regulations,
            JSON_QUERY(ISNULL((
                SELECT t.num, t.Lake_id AS lake_id, t.lake_name, t.locType, t.way, t.closest, t.lat, t.lon
                FROM dbo.fn_ViewTributary(@lake, @trial, @rowcount) t
                ORDER BY t.lake_name, t.num
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS tributaries,
            JSON_QUERY(ISNULL((
                SELECT c.num, c.lake_id, c.lake_name, c.locType, c.closest, c.lat, c.lon
                FROM dbo.fn_GetCloseLake(@lake, @trial, @rowcount) c
                ORDER BY c.lake_name, c.num
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS close_by,
            JSON_QUERY(ISNULL((
                SELECT e.fish_name, e.fish_id, e.link, e.status,
                       p.fish_id               AS preview_fish_id,
                       g.fish_name             AS preview_fish_name,
                       g.fish_latin            AS preview_fish_latin,
                       g.fish_description      AS preview_fish_description,
                       g.fish_image_id         AS preview_fish_image_id,
                       g.fish_image_gender     AS preview_fish_image_gender,
                       g.fish_image_juvenile   AS preview_fish_image_juvenile
                FROM dbo.fn_EditLakeFish(@lake) e
                OUTER APPLY (SELECT TOP 1 CAST(s.fish_id AS varchar(36)) AS fish_id
                               FROM dbo.SearchFishList(LTRIM(RTRIM(e.fish_name))) s
                              ORDER BY s.irank ASC) p
                OUTER APPLY dbo.fn_edit_fish_general(p.fish_id) g
                ORDER BY e.sid
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS fish
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_image_pic' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_lake_image_pic
GO
-- fn_lake_image_pic : one lake photo's bytes by its lake_image_id (2026-12-19), the picture behind each entry of
-- dbo.fn_lake_viewer_json's images; NULL for an unknown id. Photos are public, as Editor/HandlerImage.ashx?lakeimg=
-- always served them.
-- Called by: docapi GET /api/v1/river/photo/{imageId} (JdbcRiverQueryRepository.lakePhoto).
--     SELECT dbo.fn_lake_image_pic(1);
CREATE FUNCTION dbo.fn_lake_image_pic( @image_id int )
RETURNS varbinary(max)
AS
BEGIN
    RETURN (SELECT TOP 1 lake_image_pic FROM dbo.lake_image WHERE lake_image_id = @image_id);
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_fish_viewer_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_fish_viewer_json
GO
-- fn_fish_viewer_json : everything one view of Resources/wfFishViewer.aspx (the public species page) reads, as one
-- document (2026-12-19), so the page takes it from docapi and runs no SQL Server query itself. Each member is one of
-- the page's old reads, under the SQL column names it used:
--   general       the dbo.fn_edit_fish_general row: name, Latin name, description, uses, distribution area and the
--                 default picture (fish_image_id with its gender/juvenile state)
--   images        [{fish_image_id, fish_image_gender, fish_image_juvenile}] of dbo.fn_fish_image_gallery, newest id
--                 first, no bytes (dbo.fn_fish_image_handler serves one)
--   has_document  the species has a PDF (dbo.fn_fish_document), no bytes
--   habitat       the dbo.fn_read_fish_edit_list row: water_type, habitat, feedsOver, fish_Type, fish_ability and the
--                 temperature / pH / depth / hardness ranges
--   zoo           the first dbo.vw_read_fish_zoo row: sizes, longevity, colours and the morphology texts
--   spawn         the first dbo.vw_read_fish_spawn row (a seasonal rule): months, habitat, spawnsOver, temperature and
--                 depth
--   spawn_detail  the dbo.fn_fish_spawn row: spawning ages, egg counts, description and location
--   food          the dbo.vw_editor_fish_food row: food habitat, insects, animals, crustaceans and the note
-- A member is null when its source has no row. NULL when the fish is not in dbo.fish.
-- Called by: docapi GET /api/v1/fish/viewer/{guid} (JdbcFishQueryRepository.viewer).
--     SELECT dbo.fn_fish_viewer_json('5f151b6f-afcf-45a7-926f-b9b96435e8e6');
CREATE FUNCTION dbo.fn_fish_viewer_json( @fish uniqueidentifier )
RETURNS nvarchar(max)
AS
BEGIN
    IF NOT EXISTS (SELECT 1 FROM dbo.vw_editor_fish_food WHERE fish_id = @fish)
        RETURN NULL;

    DECLARE @fish_text varchar(36) = CAST(@fish AS varchar(36));

    RETURN
    (
        SELECT
            JSON_QUERY((
                SELECT TOP 1 g.fish_name, g.fish_latin, g.fish_description, g.fish_uses, g.fish_distribution_area,
                       g.fish_image_id, g.fish_image_gender, g.fish_image_juvenile
                FROM dbo.fn_edit_fish_general(@fish_text) g
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
            )) AS general,
            JSON_QUERY(ISNULL((
                SELECT i.fish_image_id, i.fish_image_gender, i.fish_image_juvenile
                FROM dbo.fn_fish_image_gallery(@fish) i
                ORDER BY i.fish_image_id DESC
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS images,
            CAST(CASE WHEN EXISTS (SELECT 1 FROM dbo.fn_fish_document(@fish)) THEN 1 ELSE 0 END AS bit) AS has_document,
            JSON_QUERY((
                SELECT TOP 1 h.water_type, h.habitat, h.feedsOver, h.fish_Type, h.fish_ability,
                       h.tmL, h.tmH, h.phL, h.phH, h.depthMin, h.depthMax, h.HardnessL, h.HardnessH
                FROM dbo.fn_read_fish_edit_list() h
                WHERE h.fish_id = @fish
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
            )) AS habitat,
            JSON_QUERY((
                SELECT TOP 1 z.fish_max_length, z.fish_max_weight, z.fish_avg_length, z.fish_avg_weight, z.Longevity,
                       z.natural_color, z.body, z.fin, z.shape, z.Counts, z.external_morphology, z.internal_morphology
                FROM dbo.vw_read_fish_zoo z
                WHERE z.fish_id = @fish
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
            )) AS zoo,
            JSON_QUERY((
                SELECT TOP 1 s.periodStart, s.periodEnd, s.habitat, s.spawnsOver, s.tmL, s.tmH,
                       s.fish_spawnDepth_min, s.fish_spawnDepth_max
                FROM dbo.vw_read_fish_spawn s
                WHERE s.fish_id = @fish
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
            )) AS spawn,
            JSON_QUERY((
                SELECT TOP 1 d.fish_spawn_age_male, d.fish_spawn_age_female, d.fish_spawn_eggs_min, d.fish_spawn_eggs_max,
                       d.fish_spawn_description, d.fish_spawn_location
                FROM dbo.fn_fish_spawn(@fish) d
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
            )) AS spawn_detail,
            JSON_QUERY((
                SELECT TOP 1 f.food_habitat, f.terrestrial_insects, f.terrestrial_animals, f.crustaceans, f.node_food_habitat
                FROM dbo.vw_editor_fish_food f
                WHERE f.fish_id = @fish
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
            )) AS food
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_fishing_viewer_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_lake_fishing_viewer_json
GO
-- fn_lake_fishing_viewer_json : everything one view of Resources/wfRiverViewFishing.aspx (the public Fishing tab and
-- its Catch Log) reads for one viewer, as one document (2026-12-19), so the page takes it from docapi and runs no SQL
-- Server query itself. Each member is one of the page's old reads, under the SQL column names it used:
--   river            the dbo.fn_river_view_fishing row (stateCountry, description, lake_name, location, stateName,
--                    stateRules, stateParkRules, stateResidentFee, stateNonResidentFee, regulations, zone), or null
--   has_regulations  the Regulations tab has rules (dbo.fn_lake_regulation_view_rules, as ResDbLayer.HasRegulations)
--   pending_clone_id dbo.fn_catch_memo_pending_clone_id(@viewer); null for a guest
--   memos            dbo.fn_catch_memo_list(@lake, @viewer, @admin), newest catch first (the created date when there is
--                    no catch date), each with
--                      photos   dbo.fn_catch_memo_photo_gallery(memo, @viewer) by ord, then upload time; no bytes
--                               (dbo.fn_catch_memo_photo_handler serves one)
--                      comments dbo.fn_catch_memo_comment_list(memo), oldest first
--                      preview_fish_name/_latin/_description/_image_id/_image_gender/_image_juvenile: the species'
--                               dbo.fn_edit_fish_general row (its hover card), null for a free-text species
-- The visibility rules stay in those functions: a guest gets no positions, no private memos and one photo per memo.
-- Not the admin "Save JSON" export dbo.fn_lake_fishing_view_json (every memo, photos as base64, no viewer).
-- NULL when the water body is not in dbo.lake.
-- Called by: docapi GET /api/v1/river/fishing/{guid} (JdbcRiverQueryRepository.fishing).
--     SELECT dbo.fn_lake_fishing_viewer_json('0c61747e-849c-20c3-5ba4-2c626455a57a', NULL, 0);
CREATE FUNCTION dbo.fn_lake_fishing_viewer_json( @lake uniqueidentifier, @viewer uniqueidentifier, @admin bit )
RETURNS nvarchar(max)
AS
BEGIN
    IF NOT EXISTS (SELECT 1 FROM dbo.lake WHERE lake_id = @lake)
        RETURN NULL;

    RETURN
    (
        SELECT
            JSON_QUERY((
                SELECT TOP 1 r.stateCountry, r.[description], r.lake_name, r.location, r.stateName, r.stateRules,
                       r.stateParkRules, r.stateResidentFee, r.stateNonResidentFee, r.regulations, r.zone
                FROM dbo.fn_river_view_fishing(@lake) r
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
            )) AS river,
            CAST(CASE WHEN EXISTS (SELECT 1 FROM dbo.fn_lake_regulation_view_rules(@lake)) THEN 1 ELSE 0 END AS bit) AS has_regulations,
            CASE WHEN @viewer IS NULL THEN NULL ELSE dbo.fn_catch_memo_pending_clone_id(@viewer) END AS pending_clone_id,
            JSON_QUERY(ISNULL((
                SELECT m.catch_memo_id, m.catch_memo_userid, m.catch_memo_fish_id, m.catch_memo_user_name,
                       m.catch_memo_angler, m.catch_memo_title, m.catch_memo_species, m.catch_memo_fish_latin,
                       m.catch_memo_text, m.catch_memo_method, m.catch_memo_tackle, m.catch_memo_lure,
                       m.catch_memo_catch_date, m.catch_memo_lat, m.catch_memo_lon,
                       m.catch_memo_weight, m.catch_memo_weight_unit, m.catch_memo_length, m.catch_memo_length_unit,
                       m.catch_memo_released, m.catch_memo_private, m.can_edit, m.catch_memo_is_pb,
                       m.catch_memo_weather_temp, m.catch_memo_weather_pressure, m.catch_memo_weather_text,
                       m.catch_memo_water_temp, m.catch_memo_fish_status,
                       g.fish_name           AS preview_fish_name,
                       g.fish_latin          AS preview_fish_latin,
                       g.fish_description    AS preview_fish_description,
                       g.fish_image_id       AS preview_fish_image_id,
                       g.fish_image_gender   AS preview_fish_image_gender,
                       g.fish_image_juvenile AS preview_fish_image_juvenile,
                       JSON_QUERY(ISNULL((
                           SELECT p.catch_memo_photo_id, p.catch_memo_photo_description, p.catch_memo_photo_author,
                                  p.like_count, p.viewer_liked
                           FROM dbo.fn_catch_memo_photo_gallery(m.catch_memo_id, @viewer) p
                           ORDER BY p.catch_memo_photo_ord, p.catch_memo_photo_stamp
                           FOR JSON PATH, INCLUDE_NULL_VALUES
                       ), N'[]')) AS photos,
                       JSON_QUERY(ISNULL((
                           SELECT c.catch_memo_comment_id, c.catch_memo_comment_userid, c.catch_memo_comment_user_name,
                                  c.catch_memo_comment_text, c.catch_memo_comment_created, c.catch_memo_comment_deleted
                           FROM dbo.fn_catch_memo_comment_list(m.catch_memo_id) c
                           ORDER BY c.catch_memo_comment_created, c.catch_memo_comment_id
                           FOR JSON PATH, INCLUDE_NULL_VALUES
                       ), N'[]')) AS comments
                FROM dbo.fn_catch_memo_list(@lake, @viewer, @admin) m
                OUTER APPLY dbo.fn_edit_fish_general(CAST(m.catch_memo_fish_id AS varchar(36))) g
                ORDER BY COALESCE(m.catch_memo_catch_date, m.catch_memo_created) DESC, m.catch_memo_created DESC,
                         m.catch_memo_id
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS memos
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
--     SELECT dbo.fn_lake_view_json('a55caadf-2892-e811-9104-00155d007b12');
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_view_json' AND xtype = 'FN')
    DROP function dbo.fn_lake_view_json
GO
-- fn_lake_view_json : the View tab (Resources/wfRiverViewer.aspx, public read-only) — the composed
-- river-view data: the vw_lake row (source/mouth detail + resolved location) plus the assigned fish,
-- and the photo gallery (base64). Waterfalls and dams are not here: they live in MySQL envmap, and docapi
-- (1.47.0) and the portals' "Save JSON" add them from there. mouthRoad is the nearest named road to the mouth
-- (dbo.Tributaries.road of the side-32 row, NRN / TIGER within 10 km; null when none). Anchored on dbo.lake, so vw_lake columns are null for a
-- water body lacking its source/mouth Tributaries placeholders, but the core still exports.
-- Callers: fishfind-frontend Editor/HandlerImage.ashx (?lakejson=<guid>&tab=view, the admin "Save JSON"
-- export); docapi JdbcRiverQueryRepository.description (GET /api/v1/river/description/{guid}, MCP tool
-- get_water_body).
CREATE FUNCTION dbo.fn_lake_view_json( @lake_id uniqueidentifier )
RETURNS NVARCHAR(MAX)
AS
BEGIN
    RETURN
    (
        SELECT TOP 1
            CONVERT(varchar(36), l.lake_id) AS guid,
            l.lake_name                     AS lakeName,
            v.alt_name                      AS altName,
            v.native_name                   AS nativeName,
            v.french_name                   AS french,
            l.locType                       AS type,
            l.descript                      AS description,
            l.link                          AS link,
            l.CGNDB                         AS cgndb,
            l.CGNDM                         AS cgndm,
            l.state_id                      AS stateId,
            l.basin                         AS basin,
            l.watershield                   AS watershield,
            l.drainage                      AS drainage,
            l.discharge                     AS discharge,
            l.length                        AS length_km,
            l.width                         AS width_km,
            l.depth                         AS maxDepth_m,
            l.volume                        AS volume_km3,
            l.surface                       AS surface_km2,
            l.shoreline                     AS shoreline_km,
            v.source_name                   AS sourceName,
            CONVERT(varchar(36), v.source_id) AS sourceId,
            v.source_Lat                    AS sourceLat,
            v.source_Lon                    AS sourceLon,
            v.source_Elevation              AS sourceElevation,
            v.source_state                  AS sourceState,
            v.source_country                AS sourceCountry,
            v.source_location               AS sourceLocation,
            v.mouth_name                    AS mouthName,
            CONVERT(varchar(36), v.mouth_id) AS mouthId,
            v.mouth_Lat                     AS mouthLat,
            v.mouth_Lon                     AS mouthLon,
            v.mouth_Elevation               AS mouthElevation,
            v.mouth_state                   AS mouthState,
            v.mouth_country                 AS mouthCountry,
            v.mouth_location                AS mouthLocation,
            mt.road                         AS mouthRoad,
            v.lat                           AS lat,
            v.lon                           AS lon,
            v.city                          AS city,
            v.county                        AS county,
            v.state                         AS state,
            v.country                       AS country,
            v.region                        AS region,
            v.district                      AS district,
            v.municipality                  AS municipality,
            v.zone                          AS zone,
            v.location                      AS location,
            JSON_QUERY(ISNULL((
                SELECT
                    CONVERT(varchar(36), lf.fish_id) AS fishId,
                    f.fish_name                      AS fishName,
                    lf.status                        AS status
                FROM dbo.lake_fish lf
                LEFT JOIN dbo.fish f ON f.fish_id = lf.fish_id
                WHERE lf.lake_id = l.lake_id
                ORDER BY f.fish_name
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS fish,
            JSON_QUERY(ISNULL((
                SELECT
                    i.lake_image_id                              AS id,
                    i.lake_image_source                          AS source,
                    i.lake_image_author                          AS author,
                    i.lake_image_link                            AS link,
                    CONVERT(varchar(10), i.lake_image_stamp, 23) AS date,
                    i.lake_image_pic                             AS pic
                FROM dbo.lake_image i
                WHERE i.lake_image_ownerid = l.lake_id
                ORDER BY i.lake_image_stamp
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS images
        FROM dbo.lake l
        LEFT JOIN dbo.vw_lake v ON v.lake_id = l.lake_id
        LEFT JOIN dbo.Tributaries mt ON mt.Main_Lake_id = l.lake_id AND mt.side = 32
        WHERE l.lake_id = @lake_id
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
--     SELECT dbo.fn_lakes_near_json(N'["0c44dfc7-849c-20c3-9db6-f2c06fc97a1f"]', 43.45, -80.49, 100);   -- Laurel Creek, ~3 km
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lakes_near_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_lakes_near_json
GO
-- fn_lakes_near_json : which of a list of water bodies lie within @radius_km of a point, nearest first.
-- Called by: efj-backend docapi JdbcRiverQueryRepository.lakesNear (GET /api/v1/news/near: the water bodies that
-- news stories are tagged with, for the envfish-droid News tab's Local filter).
-- @lakes: a JSON array of lake_id GUID strings (any case); entries that are not a GUID or not a water body are ignored.
-- Distance: great-circle km from the point to the nearer of the water body's source and mouth (dbo.vw_lake); a water
-- body with neither point is left out. NULL for a bad point or radius (latitude outside -90..90, longitude outside
-- -180..180, radius NULL or <= 0).
-- Returns [{"lakeId","lakeName","state","country","distanceKm"}] (distanceKm to 0.1 km), or [] when none is near.
CREATE FUNCTION dbo.fn_lakes_near_json( @lakes nvarchar(max), @lat float, @lon float, @radius_km float )
RETURNS nvarchar(max)
AS
BEGIN
    IF @lat IS NULL OR @lon IS NULL OR @lat < -90 OR @lat > 90 OR @lon < -180 OR @lon > 180
       OR @radius_km IS NULL OR @radius_km <= 0 OR ISJSON(@lakes) <> 1
        RETURN NULL;

    DECLARE @p geography = geography::Point(@lat, @lon, 4326);

    RETURN ISNULL((
        SELECT CONVERT(varchar(36), v.lake_id)            AS lakeId
             , v.lake_name                                AS lakeName
             , v.state                                    AS state
             , v.country                                  AS country
             , CAST(ROUND(d.km, 1) AS decimal(9, 1))      AS distanceKm
          FROM (SELECT DISTINCT TRY_CONVERT(uniqueidentifier, j.[value]) AS id
                  FROM OPENJSON(@lakes) j) ids
          JOIN dbo.vw_lake v ON v.lake_id = ids.id
         CROSS APPLY (SELECT CASE WHEN v.source_Lat BETWEEN -90 AND 90 AND v.source_Lon BETWEEN -180 AND 180
                                  THEN @p.STDistance(geography::Point(v.source_Lat, v.source_Lon, 4326)) END AS s
                           , CASE WHEN v.mouth_Lat BETWEEN -90 AND 90 AND v.mouth_Lon BETWEEN -180 AND 180
                                  THEN @p.STDistance(geography::Point(v.mouth_Lat, v.mouth_Lon, 4326)) END AS m) g
         CROSS APPLY (SELECT (CASE WHEN g.s IS NULL OR g.m < g.s THEN g.m ELSE g.s END) / 1000.0 AS km) d
         WHERE ids.id IS NOT NULL
           AND d.km IS NOT NULL
           AND d.km <= @radius_km
         ORDER BY d.km, v.lake_name
           FOR JSON PATH, INCLUDE_NULL_VALUES
    ), N'[]');
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
--     SELECT dbo.fn_lake_fishing_view_json('0d012b12-849c-20c3-8532-2f7a21cfcc58');
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_fishing_view_json' AND xtype = 'FN')
    DROP function dbo.fn_lake_fishing_view_json
GO
-- fn_lake_fishing_view_json : the Fishing tab (Resources/wfRiverViewFishing.aspx) — the fishing
-- rules/license/fees (dbo.fn_river_view_fishing), the assigned species, and the FULL Catch Log:
-- every catch memo rendered exactly like the admin per-memo export dbo.fn_catch_memo_json (photos
-- embedded base64, comments), aggregated newest-first. Reuses fn_catch_memo_json (STRING_AGG of the
-- per-memo objects) so the memo shape stays single-sourced. NOTE: the full catch log with base64
-- photos can be a large payload — that is deliberate (self-contained round-trip).
CREATE FUNCTION dbo.fn_lake_fishing_view_json( @lake_id uniqueidentifier )
RETURNS NVARCHAR(MAX)
AS
BEGIN
    RETURN
    (
        SELECT TOP 1
            CONVERT(varchar(36), l.lake_id) AS guid,
            l.lake_name                     AS lakeName,
            JSON_QUERY(rv.j) AS fishing,
            JSON_QUERY(ISNULL((
                SELECT
                    CONVERT(varchar(36), lf.fish_id) AS fishId,
                    f.fish_name                      AS fishName,
                    lf.status                        AS status
                FROM dbo.lake_fish lf
                LEFT JOIN dbo.fish f ON f.fish_id = lf.fish_id
                WHERE lf.lake_id = l.lake_id
                ORDER BY f.fish_name
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS species,
            JSON_QUERY(ISNULL((
                SELECT N'[' + STRING_AGG(CONVERT(nvarchar(max), dbo.fn_catch_memo_json(m.catch_memo_id, NULL)), N',')
                             WITHIN GROUP (ORDER BY m.catch_memo_created DESC) + N']'
                FROM dbo.catch_memo m
                WHERE m.catch_memo_lake_id = l.lake_id
            ), N'[]')) AS catchLog
        FROM dbo.lake l
        -- OUTER APPLY: fn_river_view_fishing is a TVF with a correlated argument (l.lake_id).
        OUTER APPLY (
            SELECT TOP 1 * FROM dbo.fn_river_view_fishing(l.lake_id)
            FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
        ) rv(j)
        WHERE l.lake_id = @lake_id
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_user_message_inbox' AND xtype = 'IF')
    DROP function dbo.fn_user_message_inbox
GO
-- fn_user_message_inbox : the messages RECEIVED by @userid, with the sender's display name and
-- whether @userid has already blocked that sender (so the UI can show Block vs Unblock). The caller
-- orders newest-first.
CREATE OR ALTER FUNCTION dbo.fn_user_message_inbox (@userid UNIQUEIDENTIFIER)
RETURNS TABLE
AS
RETURN
(
    SELECT
        m.user_message_id,
        m.user_message_from,
        m.user_message_to,
        m.user_message_text,
        m.user_message_created,
        m.user_message_read,
        u.userName AS user_message_from_name,
        CAST(CASE WHEN b.user_message_block_blockedid IS NOT NULL THEN 1 ELSE 0 END AS BIT) AS sender_blocked
    FROM dbo.user_message m
    LEFT JOIN dbo.Users u ON u.id = m.user_message_from
    LEFT JOIN dbo.user_message_block b
           ON b.user_message_block_userid = @userid
          AND b.user_message_block_blockedid = m.user_message_from
    WHERE m.user_message_to = @userid
);
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
-- fn_user_message_unread_count : how many unread messages @userid has (for a badge / heading).
CREATE OR ALTER FUNCTION dbo.fn_user_message_unread_count (@userid UNIQUEIDENTIFIER)
RETURNS INT
AS
BEGIN
    RETURN (SELECT COUNT(*) FROM dbo.user_message
            WHERE user_message_to = @userid AND user_message_read = 0);
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
-- fn_user_is_send_banned : 1 when @userid holds an account-level send ban (the >50 anti-spam ban).
CREATE OR ALTER FUNCTION dbo.fn_user_is_send_banned (@userid UNIQUEIDENTIFIER)
RETURNS BIT
AS
BEGIN
    RETURN CASE WHEN EXISTS (SELECT 1 FROM dbo.user_send_ban WHERE user_send_ban_userid = @userid)
                THEN 1 ELSE 0 END;
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_fish_list' AND xtype = 'IF')
    DROP function dbo.fn_lake_fish_list
GO
-- fn_lake_fish_list : the species assigned to a water body (catch-memo dropdown)
CREATE OR ALTER FUNCTION dbo.fn_lake_fish_list (@lake_id UNIQUEIDENTIFIER)
RETURNS TABLE
AS
RETURN
(
    SELECT f.fish_id, f.fish_name
    FROM dbo.lake_fish lf
    JOIN dbo.fish f ON f.fish_id = lf.fish_id
    WHERE lf.lake_Id = @lake_id
);
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_catch_pending_fish_list' AND xtype = 'IF')
    DROP function dbo.fn_catch_pending_fish_list
GO
-- fn_catch_pending_fish_list : still-pending species suggestions for a water body
CREATE OR ALTER FUNCTION dbo.fn_catch_pending_fish_list (@lake_id UNIQUEIDENTIFIER)
RETURNS TABLE
AS
RETURN
(
    SELECT catch_pending_fish_id, catch_pending_fish_name,
           catch_pending_fish_userid, catch_pending_fish_created
    FROM dbo.catch_pending_fish
    WHERE catch_pending_fish_lake_id = @lake_id
      AND catch_pending_fish_status  = 0
);
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------

IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_water_stations' AND xtype = 'IF')
    DROP function dbo.fn_lake_water_stations
GO
-- fn_lake_water_stations : monitoring stations attached to a water body, keyed by
-- WaterStation.lakeId. One water body may carry several stations. Used to draw the 'X'
-- station markers on the river-viewer map.
-- Called by: FishTracker Resources/wfRiverViewer.aspx.cs (GetWaterStationPoints).
--     SELECT * FROM dbo.fn_lake_water_stations('c21a89df-2892-e811-9104-00155d007b12');
CREATE FUNCTION dbo.fn_lake_water_stations (@lake_id UNIQUEIDENTIFIER)
RETURNS TABLE
AS
RETURN
(
    SELECT sid, mli, lat, lon, locName
    FROM dbo.vWaterStation
    WHERE lakeId = @lake_id
);
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-- RETIRED 2026-08-19 - dbo.fn_DefaultLastLake, dropped from production.
-- It read dbo.vw_NewID (also retired). Its only mention anywhere was inside a comment in
-- dbo.vDefaultLastLake, whose own header read "-- not used". Definition remains in git history.
-----------------------------------------------------------------------------------------------------------------------------------------------
 IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_DefaultLastLake' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_DefaultLastLake ;
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------

-- fn_map_fish_list_bystate / _trial : the region's top-15 most-caught freshwater species, ranked,
-- for the Forecast/Planning.aspx "Select desire fish" combobox (FillFishListByState in
-- Forecast/Planning.aspx.cs). Plain filtered reads of dbo.fish_region_top - no lat/lon/proximity
-- join (an earlier design intersected the region list against dbo.fn_map_fish_list_bylatlon, which
-- cut most regions down to a handful of species wherever nearby station coverage was thin; dropped
-- once "every region must offer its 15" became the requirement). Both variants additionally filter
-- to the freshwater bit of dbo.fish.water_type - trial and registered see the same list here, since
-- the source data is already freshwater-only by curation (see script09_fish_data.sql), but the
-- runtime check is kept as a safety net against a future non-freshwater row being added.
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_map_fish_list_bystate' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_map_fish_list_bystate
GO
CREATE FUNCTION dbo.fn_map_fish_list_bystate( @country char(2), @state char(2) )
  RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
SELECT t.top_rank, t.fish_id, t.fish_name
    FROM dbo.fish_region_top t
    JOIN dbo.fish f ON f.fish_id = t.fish_id
    WHERE t.country = @country
      AND t.state   = @state
      AND t.fish_id IS NOT NULL
      AND ( ISNULL(f.water_type, 0) & 1 ) = 1
GO

IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_map_fish_list_bystate_trial' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_map_fish_list_bystate_trial
GO
CREATE FUNCTION dbo.fn_map_fish_list_bystate_trial( @country char(2), @state char(2) )
  RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
SELECT t.top_rank, t.fish_id, t.fish_name
    FROM dbo.fish_region_top t
    JOIN dbo.fish f ON f.fish_id = t.fish_id
    WHERE t.country = @country
      AND t.state   = @state
      AND t.fish_id IS NOT NULL
      AND ( ISNULL(f.water_type, 0) & 1 ) = 1
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------

-- fn_map_fish_list_nearest_station : sport species (max length > 10 cm) recorded at the single
-- WaterStation closest to a coordinate, for registered users' "other species nearby" addition to
-- the Forecast/Planning.aspx fish combobox (AppendNearestStationSpecies in Planning.aspx.cs, which
-- takes up to 10 of these not already in the region's top-15). "Closest" is the nearest station by
-- squared lat/lon distance - a planar approximation, adequate at map scale and consistent with the
-- box-based proximity already used elsewhere in this schema (no true single-nearest-station lookup
-- existed for fish species before this).
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_map_fish_list_nearest_station' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_map_fish_list_nearest_station
GO
CREATE FUNCTION dbo.fn_map_fish_list_nearest_station( @lat real, @lon real, @country char(2) )
  RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
SELECT v.fish_id, v.fish_name
    FROM dbo.fish v
    JOIN dbo.fish_zoo z ON z.fish_id = v.fish_id
    JOIN dbo.fish_location f ON f.fish_id = v.fish_id
    JOIN dbo.WaterStation w ON w.id = f.station_Id
    WHERE w.id = (
        SELECT TOP 1 w2.id
            FROM dbo.WaterStation w2
            WHERE w2.country = @country
            ORDER BY ( POWER(w2.lat - @lat, 2) + POWER(w2.lon - @lon, 2) ) ASC
        )
      AND ( v.fish_Type & 1 ) = 1     -- sport fish
      AND z.fish_max_length > 10      -- cm
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
-- fn_user_api_key_list : the live (not deleted) REST-API keys of one user, newest first.
-- Called by Account/Profile.aspx (fishfind-frontend, LoadApiKey) to render the "API access"
-- section - the key itself, when it was issued, when it expires, and whether it is currently
-- disabled or already past its expiry. Deleted keys are history and are never returned;
-- sp_user_api_key_issue keeps at most one live key per user, so this normally yields 0 or 1 row.
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_user_api_key_list' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_user_api_key_list
GO
CREATE FUNCTION dbo.fn_user_api_key_list( @userid uniqueidentifier )
  RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
SELECT k.user_api_key_id                                                AS key_id,
       k.user_api_key_secret                                            AS api_key,
       k.user_api_key_created                                           AS created_utc,
       k.user_api_key_expires_utc                                       AS expires_utc,
       k.user_api_key_disabled                                          AS disabled_utc,
       CAST(CASE WHEN k.user_api_key_disabled IS NULL THEN 0 ELSE 1 END AS BIT) AS is_disabled,
       CAST(CASE WHEN k.user_api_key_expires_utc <= SYSUTCDATETIME() THEN 1 ELSE 0 END AS BIT) AS is_expired
    FROM dbo.user_api_key k
    WHERE k.user_api_key_userid  = @userid
      AND k.user_api_key_deleted IS NULL
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
-- fn_user_api_key_user : resolve a REST-API key to its owner - the single authentication entry
-- point for any service that accepts a Fish Find API key. Returns Users.id, or NULL when the key
-- is unknown OR has been revoked in any way, so a key the user disabled or deleted on
-- Account/Profile.aspx stops authenticating from that moment on:
--   - key disabled (user_api_key_disabled set)  -> NULL
--   - key deleted / replaced (user_api_key_deleted set, e.g. by re-issuing) -> NULL
--   - key past its 90-day expiry (user_api_key_expires_utc, PERSISTED off user_api_key_created) -> NULL
--   - owner soft-deleted or suspended/banned    -> NULL
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_user_api_key_user' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_user_api_key_user
GO
CREATE FUNCTION dbo.fn_user_api_key_user( @api_key uniqueidentifier )
  RETURNS uniqueidentifier
WITH SCHEMABINDING
AS
BEGIN
    DECLARE @userid uniqueidentifier;

    SELECT @userid = u.id
        FROM dbo.user_api_key k
        JOIN dbo.Users u ON u.id = k.user_api_key_userid
        WHERE k.user_api_key_secret   = @api_key
          AND k.user_api_key_deleted  IS NULL
          AND k.user_api_key_disabled IS NULL
          AND k.user_api_key_expires_utc > SYSUTCDATETIME()
          AND u.deleted = 0
          AND ISNULL(u.suspended, 0) = 0;

    RETURN @userid;
END
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------------------------------------
-- fn_user_mcp_key_list : the live (not revoked, not expired) MCP keys of one user, newest first by created_utc.
-- Called by Account/Profile.aspx (fishfind-frontend, "MCP" tab, LoadMcpKeys) to list the user's keys
-- with a Revoke button each, and by dbo.sp_user_mcp_key_issue for its per-user cap. Never returns the
-- hash: the page has no use for it, and nothing that lists keys should be able to leak one.
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_user_mcp_key_list' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_user_mcp_key_list
GO
CREATE FUNCTION dbo.fn_user_mcp_key_list( @userid uniqueidentifier )
  RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
SELECT k.user_mcp_key_id      AS key_id,
       k.user_mcp_key_label   AS label,
       k.user_mcp_key_created AS created_utc,
       k.user_mcp_key_expires AS expires_utc
    FROM dbo.user_mcp_key k
    WHERE k.user_mcp_key_userid  = @userid
      AND k.user_mcp_key_revoked IS NULL
      AND k.user_mcp_key_expires > SYSUTCDATETIME()
GO

-----------------------------------------------------------------------------------------------------------------------------------------------
-- RECOVERED FROM PRODUCTION 2026-08-19 - these objects existed on the live database but were
-- missing from every scriptNN source, so a freshly built database did not have them at all.
-- Same class of gap as GetDatePeriod / fn_get_float_as_string (2026-08-05). Definitions are
-- verbatim from production; they were NOT re-applied there.
-----------------------------------------------------------------------------------------------------------------------------------------------

IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_floor_date2hour' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.[fn_floor_date2hour]
GO
CREATE function dbo.fn_floor_date2hour( @dt datetime )
returns datetime
WITH SCHEMABINDING
as
begin
  declare @rst datetime
  set @dt = case when datepart( minute, @dt) > 30 then dateadd(hh, 1, @dt) else @dt end
  declare @hr int = datepart( hour, @dt)
  set @rst = dateadd( hour, @hr, cast( cast(@dt as date) as datetime))
  return @rst
end
GO

IF EXISTS (SELECT * FROM sys.objects WHERE name = 'get_moon_phase' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.[get_moon_phase]
GO
CREATE function dbo.get_moon_phase(@dt datetime)
returns varchar(32)
as
begin
declare @m int = MONTH(@dt)
declare @d int = DAY(@dt)
declare @r int = YEAR(@dt) %100
declare @r1 float = @r % 19
declare @r2 int, @m3 float, @r4 int, @m2 int, @r3 int, @r5 float, @moonage float, @moonphase varchar(32)
	if @r1 > 9
	   set @r2 = @r1 - 19
	else
		set @r2 = @r1;
	if @m <3
	   set @m2 = @m + 2
	else
		set @m2 = @m;
	set @r3 = ((@r2 * 11) % 30) + @m2 + @d
	set @r4 =
		case
			when YEAR(@dt) < 2000 then
				@r3 -4
			else
				@r3 - 8.3
		end
	set @r5 = FLOOR(@r4+ 0.5)%30
	set @moonAge =
		case
			when @r5 < 0 then
				@r5+30
			else @r5
		end

	set @moonPhase =
		case
			when @moonAge < 1 then
				'New Moon'
			when @moonAge < 6 then
				'Waxing Crescent'
			when @moonAge < 9 then
				'First Quarter'
			when @moonAge < 16 then
				'Full Moon'
			when @moonAge < 20 then
				'Waning Gibbous'
			when @moonAge < 23 then
				'Last Quarter'
			when @moonAge < 25 then
				'Waning Crescent'
			when @moonAge < 29 then
				'Waning Crescent'
			when @moonAge < 30 then
				'New Moon'
		end

	return @moonPhase
end
GO

-- reads dbo.CanPostLatLon and dbo.USPost
IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_map_LatLon_ByPostal' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.[fn_map_LatLon_ByPostal]
GO
-- Called from  FishTracker.Forecast.MapFrame.GetUserData
-- SELECT TOP 1 lat, lon FROM dbo.[fn_map_user_location]( 'BB30165A-FD1A-4B54-B921-9334242C9BF6' )
CREATE FUNCTION [dbo].[fn_map_LatLon_ByPostal]( @postal varchar(8) )
RETURNS  TABLE
WITH SCHEMABINDING
AS
  RETURN
     SELECT lat, lon FROM dbo.USPost where  zip = @postal
	   AND 1 = ISNUMERIC(@postal) AND (LEN(@postal) = 5 OR LEN(@postal) = 4)
	UNION ALL
	  SELECT lat, lon FROM dbo.CanPostLatLon
	    WHERE postal=@postal AND 0 = ISNUMERIC(@postal)
GO

-- MUST come after fn_map_LatLon_ByPostal above - it calls it
IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_map_user_location' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.[fn_map_user_location]
GO
-- Called from  FishTracker.Forecast.MapFrame.GetUserData
-- SELECT TOP 1 lat, lon FROM dbo.[fn_map_user_location]( 'BB30165A-FD1A-4B54-B921-9334242C9BF6' )
CREATE  function [dbo].[fn_map_user_location]( @userId uniqueidentifier )
  RETURNS  TABLE
  WITH SCHEMABINDING
AS
RETURN
  select TOP 1 postal, lat, lon, email FROM dbo.users u
    CROSS APPLY dbo.fn_map_LatLon_ByPostal( u.postal ) f
    WHERE u.id = @userId
GO

-- reads Users + fn_get_fish_bylatlon / fn_get_trial_fish_bylatlon / fn_get_latlon_byzip
IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_get_fish_byuser' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.[fn_get_fish_byuser]
GO
CREATE FUNCTION [dbo].fn_get_fish_byuser( @guidUser uniqueidentifier )
RETURNS  TABLE
AS
  RETURN
    SELECT fish_Id, fish_name FROM
    (
		SELECT fish_Id, fish_name, code = 0 FROM (
		  select  c.lat, c.lon  from Users u CROSS APPLY dbo.fn_get_latlon_byzip(u.postal) c
			where id = @guidUser
		)a CROSS APPLY dbo.fn_get_fish_bylatlon( a.lat, a.lon, 3  )
		UNION ALL
		SELECT fish_Id, fish_name, code = 1 FROM (
		  select  c.lat, c.lon  from dbo.fn_get_latlon_byzip('N2M5L4') c
		)a CROSS APPLY dbo.fn_get_trial_fish_bylatlon( a.lat, a.lon  )
	)p WHERE code = (CASE WHEN '00000000-0000-0000-0000-000000000000' = @guidUser THEN 1 ELSE 0 END );
GO
------------------------------------------------------------------------------------------------------------------------------------------------
-- Called by: fishfind-frontend stats/Default.aspx (FishTracker.Stats.ServiceStatusPage). Lists dbo.ServiceStatus
--   with the live state derived here, not stored: 'dead' when the service said 'stop' or has sent nothing for
--   @deadAfterSeconds (a crashed or partitioned process just goes quiet), otherwise 'alive'.
--   upSeconds is the time since the latest process start, for an alive service only (NULL when dead).
--   requestsHour / requestsDay / requestsMonth: requests handled in the last 60 minutes / 24 hours / 30 days, from
--   the 5-minute buckets of dbo.ServiceRequestCount (so each window is accurate to one bucket); NULL for a service
--   that has never sent a request total.
------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_service_status_list' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_service_status_list
GO
CREATE FUNCTION dbo.fn_service_status_list( @deadAfterSeconds int )
RETURNS TABLE
AS
RETURN
    SELECT s.id, s.serviceName, s.machineName, x.state, s.startUtc, s.restartUtc,
           upSeconds = CASE WHEN x.state = 'alive'
                            THEN DATEDIFF(second, ISNULL(s.restartUtc, s.startUtc), SYSUTCDATETIME()) END,
           s.lastSeenUtc, s.lastEvent, s.lastActionUtc, s.lastAction, s.version,
           requestsHour  = CASE WHEN s.requestTotal IS NOT NULL THEN ISNULL(r.requestsHour, 0) END,
           requestsDay   = CASE WHEN s.requestTotal IS NOT NULL THEN ISNULL(r.requestsDay, 0) END,
           requestsMonth = CASE WHEN s.requestTotal IS NOT NULL THEN ISNULL(r.requestsMonth, 0) END
      FROM dbo.ServiceStatus s
     CROSS APPLY (SELECT state = CASE WHEN s.lastEvent = 'stop'
                                        OR s.lastSeenUtc < DATEADD(second, -@deadAfterSeconds, SYSUTCDATETIME())
                                      THEN 'dead' ELSE 'alive' END) x
     OUTER APPLY (SELECT requestsHour  = SUM(CASE WHEN c.bucketUtc > DATEADD(minute, -60, SYSUTCDATETIME()) THEN c.requests ELSE 0 END),
                         requestsDay   = SUM(CASE WHEN c.bucketUtc > DATEADD(hour, -24, SYSUTCDATETIME()) THEN c.requests ELSE 0 END),
                         requestsMonth = SUM(c.requests)
                    FROM dbo.ServiceRequestCount c
                   WHERE c.serviceStatusId = s.id AND c.bucketUtc > DATEADD(day, -30, SYSUTCDATETIME())) r;
GO
--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_fish_info_json' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_fish_info_json
GO
IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_fish_rule_conditions_json' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_fish_rule_conditions_json
GO
IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_bitmask_labels_json' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_bitmask_labels_json
GO

-- The labels of the bits set in @bits, as a JSON array in key order; '[]' when none or NULL.
-- @labels is a JSON object {"<bit value>":"<label>"}. A label is listed when ALL bits of its key are set,
-- the rule FishTracker.Resources.wfFishViewer.DecodeBitmask uses: the editor stores some composite values
-- (Ocean = 16385, Caddisflies = 16394), and this keeps the MCP answer identical to the viewer page.
-- Called by dbo.fn_fish_info_json and dbo.fn_fish_rule_conditions_json.
-- SELECT dbo.fn_bitmask_labels_json(5, N'{"1":"Sport","2":"Commercial","4":"Invading","8":"Aquarium"}')
CREATE FUNCTION dbo.fn_bitmask_labels_json( @bits int, @labels nvarchar(max) )
RETURNS nvarchar(max)
AS
BEGIN
    RETURN ISNULL(( SELECT '[' + STRING_AGG('"' + STRING_ESCAPE(l.[value], 'json') + '"', ',')
                               WITHIN GROUP (ORDER BY TRY_CONVERT(int, l.[key])) + ']'
                      FROM OPENJSON(@labels) l
                     WHERE @bits & TRY_CONVERT(int, l.[key]) = TRY_CONVERT(int, l.[key]) AND TRY_CONVERT(int, l.[key]) > 0 ), '[]');
END
GO

-- The water-condition intervals of one dbo.fish_Rule row as a JSON object, one key per measure that has a value:
-- {"temperature":{"min","low","avg","high","max"}, ...}, values as decimal(18,2), empty measures left out.
-- dbo.real_interval.ri_type is the measure's base code plus @offset: the habitat rule (periodStart = -1) uses
-- base + 1 (see dbo.fn_read_fish_edit_list), spawn rules use the base (see dbo.vw_read_fish_spawn).
-- Called by dbo.fn_fish_info_json.
CREATE FUNCTION dbo.fn_fish_rule_conditions_json( @rule_id uniqueidentifier, @offset tinyint )
RETURNS nvarchar(max)
AS
BEGIN
    RETURN ISNULL(( SELECT '{' + STRING_AGG('"' + m.name + '":' + v.js, ',') WITHIN GROUP (ORDER BY m.base) + '}'
                      FROM ( VALUES (2, 'depth'), (8, 'ph'), (16, 'temperature'), (24, 'turbidity'), (32, 'oxygen')
                                  , (40, 'velocity'), (48, 'salinity'), (56, 'phosphate'), (64, 'nitrate'), (72, 'hardness') ) m(base, name)
                      JOIN dbo.real_interval ri ON ri.ri_parent_id = @rule_id AND ri.ri_type = m.base + @offset
                     CROSS APPLY ( SELECT CAST(ri.ri_min AS decimal(18,2)) AS [min], CAST(ri.ri_low AS decimal(18,2)) AS low, CAST(ri.ri_avg AS decimal(18,2)) AS [avg]
                                        , CAST(ri.ri_high AS decimal(18,2)) AS high, CAST(ri.ri_max AS decimal(18,2)) AS [max]
                                   FOR JSON PATH, WITHOUT_ARRAY_WRAPPER ) v(js)
                     WHERE COALESCE(ri.ri_min, ri.ri_low, ri.ri_avg, ri.ri_high, ri.ri_max) IS NOT NULL ), '{}');
END
GO

-- Everything known about one fish species, WITHOUT images: no dbo.fish.img, no dbo.fish_image row, no
-- fish_zoo_image id, no document bytes (dbo.fish_document gives its label only). NULL for an unknown/NULL fish.
-- Called by docapi's MCP tool get_fish (McpToolCatalog) via JdbcFishQueryRepository.info.
-- Sections follow FishTracker.Resources.wfFishViewer (General, Habitat, Zoology, Spawn, Food), with the
-- viewer's bitmask labels; then regional codes, top-species ranks, the monthly catch index (baseline month
-- 100) and 28-day lunar catch probability (1 = new moon, 14 = full), predators / prey, record catches and
-- documents. Units are in the key names (cm, kg, years; record catches lb and in); temperature C, depth m, hardness dH.
-- moonSensitive / migrates are dbo.fish.fish_moon_sensitive / fish_migrate_pattern; `abilities` is the
-- fish_ability bitmask the editor sets.
-- SELECT dbo.fn_fish_info_json('2CFFB500-3E59-4120-9460-055856E9AC5C')
CREATE FUNCTION dbo.fn_fish_info_json( @fish_id uniqueidentifier )
RETURNS nvarchar(max)
AS
BEGIN
    IF @fish_id IS NULL OR NOT EXISTS (SELECT 1 FROM dbo.fish WHERE fish_id = @fish_id)
        RETURN NULL;

    DECLARE @waterType   nvarchar(400) = N'{"1":"Freshwater","2":"Saltwater","4":"Clear water","8":"Low velocity","16":"Moderate velocity","32":"High velocity","64":"Turbid waters","128":"Moderately Turbid waters","256":"Coldstream"}';
    DECLARE @habitat     nvarchar(400) = N'{"1":"Lake","2":"River","4":"Stream","8":"Pond","16":"Backwater","32":"Creek","64":"Canal","128":"Estuary","256":"Reservoir","16385":"Ocean","1024":"Drain","2048":"Ditch","4096":"Swamp"}';
    DECLARE @bottom      nvarchar(400) = N'{"1":"Rock","2":"Gravel","4":"Sand","8":"Mud","16":"Grass","32":"Rubble","64":"Boulder","128":"Silt","256":"Cobble","1024":"LimeStone","2048":"Clay"}';
    DECLARE @fishType    nvarchar(400) = N'{"1":"Sport","2":"Commercial","4":"Invading","8":"Aquarium"}';
    DECLARE @ability     nvarchar(400) = N'{"1":"Moon Sensitive","2":"Migration Pattern"}';
    DECLARE @color       nvarchar(400) = N'{"1":"white","2":"yellow","4":"beige","8":"purple","16":"peach","32":"blue","64":"green","128":"black"}';
    DECLARE @spawnHab    nvarchar(400) = N'{"1":"Lake","2":"River","4":"Stream","8":"Pond","16":"Marsh","32":"Backwater","64":"Creek","128":"Canal","256":"Estuary","512":"Shore","2048":"Ocean","8192":"Reservoir"}';
    DECLARE @foodHabit   nvarchar(400) = N'{"1":"Bottom Feeder","2":"Predator","4":"Fish Eggs","8":"Kannibal"}';
    DECLARE @foodType    nvarchar(400) = N'{"1":"Aquatic Insects","2":"Terrestrial Insects","4":"Fish eggs","8":"Crustaceans","16":"Small Fish","32":"Terrestrial Animals","64":"Cannibals"}';
    DECLARE @insects     nvarchar(600) = N'{"1":"Silverfish","2":"Dragonflies","4":"Crickets","8":"Earwigs","16":"Cicadas","32":"True Bugs","64":"Lacewings","128":"Beetles","256":"Butterflies","512":"Flies","1024":"Sawflies","2048":"Corixidae","4096":"Mayfly","8192":"Nymphs","16394":"Caddisflies","32768":"Stoneflies"}';
    DECLARE @crustaceans nvarchar(600) = N'{"1":"Crabs","2":"Lobsters","4":"Crayfish","8":"Shrimp","16":"Krill","32":"Barnacles","64":"Larvae","128":"Woodlice","256":"Sandhoppers","512":"Amphipods","1024":"Conchostraca","2048":"Clam","4096":"Plankton","8192":"Salamander"}';
    DECLARE @animals     nvarchar(400) = N'{"1":"Birds","2":"Snakes","4":"Snails","8":"Slugs","16":"Leeches","32":"Worms","64":"Frogs","128":"Bats","256":"Mammal","512":"Mouse","1024":"Turtle"}';

    RETURN (
    SELECT f.fish_id AS fishId, f.fish_name AS [name], f.fish_latin AS latin, NULLIF(f.alt_Name, '') AS altNames
         , fam.Family_name AS [family.name], NULLIF(fam.link, '') AS [family.link], NULLIF(fam.descr, '') AS [family.description]
         , NULLIF(f.descrip, '') AS [description], NULLIF(f.uses, '') AS uses, NULLIF(f.fish_distribution_area, '') AS distributionArea, NULLIF(f.aep, '') AS aepCode
         , CAST(f.fish_home_range AS decimal(18,2)) AS homeRange
         , f.fish_moon_sensitive AS moonSensitive, f.fish_migrate_pattern AS migrates
         , JSON_QUERY(dbo.fn_bitmask_labels_json(f.fish_Type, @fishType))     AS types
         , JSON_QUERY(dbo.fn_bitmask_labels_json(f.water_type, @waterType))   AS waterTypes
         , JSON_QUERY(dbo.fn_bitmask_labels_json(f.fish_ability, @ability))   AS abilities
         , JSON_QUERY(dbo.fn_bitmask_labels_json(hr.habitat, @habitat))       AS [habitat.waterBodies]
         , JSON_QUERY(dbo.fn_bitmask_labels_json(hr.feedsOver, @bottom))      AS [habitat.feedsOver]
         , JSON_QUERY(dbo.fn_fish_rule_conditions_json(hr.id, 1))             AS [habitat.conditions]
         , CAST(z.fish_max_length AS decimal(18,2)) AS [zoology.maxLengthCm], CAST(z.fish_avg_length AS decimal(18,2)) AS [zoology.avgLengthCm]
         , CAST(z.fish_max_weight AS decimal(18,2)) AS [zoology.maxWeightKg], CAST(z.fish_avg_weight AS decimal(18,2)) AS [zoology.avgWeightKg]
         , z.Longevity AS [zoology.longevityYears]
         , JSON_QUERY(dbo.fn_bitmask_labels_json(z.natural_color, @color))    AS [zoology.colors]
         , NULLIF(z.coloration, '') AS [zoology.coloration], NULLIF(z.shape, '') AS [zoology.shape], NULLIF(z.body, '') AS [zoology.body], NULLIF(z.fin, '') AS [zoology.fin]
         , NULLIF(z.Counts, '') AS [zoology.counts], NULLIF(z.external_morphology, '') AS [zoology.externalMorphology]
         , NULLIF(z.internal_morphology, '') AS [zoology.internalMorphology], NULLIF(z.link, '') AS [zoology.link]
         , sp.fish_spawn_age_female AS [spawn.maturityAgeFemaleYears], sp.fish_spawn_age_male AS [spawn.maturityAgeMaleYears]
         , sp.fish_spawn_eggs_min AS [spawn.eggsMin], sp.fish_spawn_eggs_max AS [spawn.eggsMax]
         , NULLIF(sp.reproductive_strategy, '') AS [spawn.reproductiveStrategy], NULLIF(sp.fish_spawn_description, '') AS [spawn.description]
         , NULLIF(sp.fish_spawn_location, '') AS [spawn.location]
         , JSON_QUERY(ISNULL(( SELECT r.periodStart AS monthStart, r.periodEnd AS monthEnd, r.hatch_egg_month AS hatchEggMonth
                                    , JSON_QUERY(dbo.fn_bitmask_labels_json(r.habitat, @spawnHab)) AS habitat
                                    , JSON_QUERY(dbo.fn_bitmask_labels_json(r.spawnsOver, @bottom)) AS spawnsOver
                                    , JSON_QUERY(dbo.fn_fish_rule_conditions_json(r.id, 0)) AS conditions
                                 FROM dbo.fish_Rule r
                                WHERE r.fish_Id = f.fish_id AND r.periodStart <> -1 AND r.periodEnd <> -1
                                ORDER BY r.periodStart, r.periodEnd
                                  FOR JSON PATH ), '[]'))                     AS [spawn.periods]
         , JSON_QUERY(dbo.fn_bitmask_labels_json(f.food_habitat, @foodHabit))        AS [food.habits]
         , JSON_QUERY(dbo.fn_bitmask_labels_json(f.food_Type, @foodType))            AS [food.types]
         , JSON_QUERY(dbo.fn_bitmask_labels_json(f.terrestrial_insects, @insects))   AS [food.insects]
         , JSON_QUERY(dbo.fn_bitmask_labels_json(f.crustaceans, @crustaceans))       AS [food.crustaceans]
         , JSON_QUERY(dbo.fn_bitmask_labels_json(f.terrestrial_animals, @animals))   AS [food.animals]
         , NULLIF(f.node_food_habitat, '') AS [food.note]
         , JSON_QUERY(ISNULL(( SELECT c.country, c.state, RTRIM(c.code) AS code FROM dbo.fish_code c
                                WHERE c.fish_id = f.fish_id ORDER BY c.country, c.state, c.code FOR JSON PATH ), '[]')) AS codes
         , JSON_QUERY(ISNULL(( SELECT t.country, t.state, t.top_rank AS [rank], t.common_name AS commonName FROM dbo.fish_region_top t
                                WHERE t.fish_id = f.fish_id ORDER BY t.country, t.state FOR JSON PATH ), '[]')) AS topRanks
         , JSON_QUERY(ISNULL(( SELECT p.[month], p.probability AS [index] FROM dbo.fish_catch_probability p
                                WHERE p.fish_id = f.fish_id ORDER BY p.[month] FOR JSON PATH ), '[]')) AS catchByMonth
         , JSON_QUERY(ISNULL(( SELECT p.[day], p.probability FROM dbo.fish_lunar_catch_probability p
                                WHERE p.fish_id = f.fish_id ORDER BY p.[day] FOR JSON PATH ), '[]')) AS catchByMoonDay
         , JSON_QUERY(ISNULL(( SELECT pf.fish_id AS fishId, pf.fish_name AS [name], p.age_year AS ageYear
                                 FROM dbo.fish_predator p JOIN dbo.fish pf ON pf.fish_id = p.predator_id
                                WHERE p.fish_id = f.fish_id ORDER BY pf.fish_name FOR JSON PATH ), '[]')) AS predators
         , JSON_QUERY(ISNULL(( SELECT pf.fish_id AS fishId, pf.fish_name AS [name], p.age_year AS ageYear
                                 FROM dbo.fish_predator p JOIN dbo.fish pf ON pf.fish_id = p.fish_id
                                WHERE p.predator_id = f.fish_id ORDER BY pf.fish_name FOR JSON PATH ), '[]')) AS prey
         , JSON_QUERY(ISNULL(( SELECT CONVERT(char(10), r.stamp, 23) AS [date], r.lake_id AS lakeId, l.lake_name AS lakeName
                                    , NULLIF(r.angler, '') AS angler, CAST(r.weight AS decimal(18,2)) AS weightLb, CAST(r.[length] AS decimal(18,2)) AS lengthIn, CAST(r.Girth AS decimal(18,2)) AS girthIn, NULLIF(r.lure, '') AS lure, NULLIF(r.link, '') AS link
                                 FROM dbo.fish_record r LEFT JOIN dbo.Lake l ON l.Lake_id = r.lake_id
                                WHERE r.fish_id = f.fish_id ORDER BY r.weight DESC, r.stamp FOR JSON PATH ), '[]')) AS records
         , JSON_QUERY(ISNULL(( SELECT d.fish_document_label AS label, d.fish_document_stamp AS stamp FROM dbo.fish_document d
                                WHERE d.fish_id = f.fish_id ORDER BY d.fish_document_id FOR JSON PATH ), '[]')) AS documents
         , f.created, f.stamp
      FROM dbo.fish f
      LEFT JOIN dbo.fish_family fam ON fam.Family_id = f.family_Id
      OUTER APPLY ( SELECT TOP 1 r.id, r.habitat, r.feedsOver FROM dbo.fish_Rule r
                     WHERE r.fish_Id = f.fish_id AND r.periodStart = -1 AND r.periodEnd = -1 ) hr
      OUTER APPLY ( SELECT TOP 1 * FROM dbo.fish_zoo WHERE fish_id = f.fish_id ) z
      OUTER APPLY ( SELECT TOP 1 * FROM dbo.fish_spawn WHERE fish_id = f.fish_id ) sp
     WHERE f.fish_id = @fish_id
       FOR JSON PATH, WITHOUT_ARRAY_WRAPPER );
END
GO
IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_habitat_koef' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_habitat_koef
GO
IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_moon_day' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_moon_day
GO

-- The day of the 28-day lunar curve (dbo.fish_lunar_catch_probability.day) for a UTC time: 1 = new moon,
-- 14 = full moon, 28 = the day before the next new moon. Moon age is measured from the new moon of
-- 2000-01-06 18:14 UTC with a 29.530588853-day synodic month (the calculation Forecast/TMoonData.MoonAge makes);
-- the waxing half maps to days 1..14, the waning half to 14..28.
-- Called by dbo.spTotalUpdateProbability.
-- SELECT dbo.fn_moon_day(SYSUTCDATETIME())
CREATE FUNCTION dbo.fn_moon_day( @dt datetime2 )
RETURNS tinyint
AS
BEGIN
    DECLARE @synodic float = 29.530588853;
    DECLARE @half float = @synodic / 2;
    DECLARE @age float = DATEDIFF_BIG(SECOND, CONVERT(datetime2, '2000-01-06T18:14:00'), @dt) / 86400.0;
    SET @age = @age - @synodic * FLOOR(@age / @synodic);
    DECLARE @day int = CASE WHEN @age < @half THEN 1 + ROUND(@age * 13 / @half, 0)
                            ELSE 14 + ROUND((@age - @half) * 14 / @half, 0) END;
    RETURN CASE WHEN @day > 28 THEN 28 WHEN @day < 1 THEN 1 ELSE @day END;
END
GO

-- How well a water reading suits a fish, 0..1, from its habitat interval (dbo.real_interval min / low / avg / high /
-- max): 0 outside min..max, 0.80 at min or max, 0.90 at low or high, 1 at avg, linear in between. 1 when the
-- reading or the min / max is unknown. Used for dissolved oxygen (ri_type 33).
-- Called by dbo.fn_fish_location_today.
CREATE FUNCTION dbo.fn_habitat_koef( @v float, @mn float, @lo float, @av float, @hi float, @mx float )
RETURNS TABLE
AS
RETURN
    SELECT CAST(
        CASE
            WHEN @v IS NULL OR @mn IS NULL OR @mx IS NULL THEN 1.00
            WHEN @v < @mn OR @v > @mx THEN 0.00
            WHEN @v >= @mn AND @v < ISNULL(@lo, @av) THEN
                0.80 + (0.10 * (@v - @mn) / NULLIF(ISNULL(@lo, @av) - @mn, 0))
            WHEN @v >= ISNULL(@lo, @av) AND @v < @av THEN
                0.90 + (0.10 * (@v - ISNULL(@lo, @av)) / NULLIF(@av - ISNULL(@lo, @av), 0))
            WHEN @v = @av THEN 1.00
            WHEN @v > @av AND @v <= ISNULL(@hi, @av) THEN
                1.00 - (0.10 * (@v - @av) / NULLIF(ISNULL(@hi, @av) - @av, 0))
            WHEN @v > ISNULL(@hi, @av) AND @v <= @mx THEN
                0.90 - (0.10 * (@v - ISNULL(@hi, @av)) / NULLIF(@mx - ISNULL(@hi, @av), 0))
            ELSE 1.00
        END AS decimal(5,2)) AS koef
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- fn_user_type_list : every account-type bit (dbo.UserType) in display order: bit, code, name, sort.
-- Called by Account/Profile.aspx (fishfind-frontend aspnet, BindUserTypes: the "Account type" checkboxes).
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_user_type_list' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_user_type_list
GO
CREATE FUNCTION dbo.fn_user_type_list()
RETURNS TABLE
AS
RETURN
    SELECT bit, code, name, sort FROM dbo.UserType
GO

------------------------------------------------------------------------------------------------------------------------------------------------------------
------------------------------------------------------------------------------------------------------------------------------------------------------------
-- fn_user_type_get : one live account's type mask, and the codes / labels of its bits in display order
-- (codes 'admin,registered,paid,scientist,editor', names 'Admin, Registered user, ...'). No row for an unknown or
-- deleted account. Called by Account/MobileSession.ashx (fishfind-frontend aspnet, user.type / user.types in the app's
-- sign-in answer) and Account/Profile.aspx (BindUserTypes, the boxes ticked).
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_user_type_get' AND xtype = 'IF')
    DROP FUNCTION dbo.fn_user_type_get
GO
CREATE FUNCTION dbo.fn_user_type_get( @userId uniqueidentifier )
RETURNS TABLE
AS
RETURN
    SELECT u.userType AS mask
         , (SELECT STRING_AGG(t.code, ',') WITHIN GROUP (ORDER BY t.sort)
              FROM dbo.UserType t WHERE (u.userType & t.bit) <> 0) AS codes
         , (SELECT STRING_AGG(t.name, N', ') WITHIN GROUP (ORDER BY t.sort)
              FROM dbo.UserType t WHERE (u.userType & t.bit) <> 0) AS names
    FROM dbo.Users u
    WHERE u.id = @userId AND u.deleted = 0
GO

--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.objects WHERE object_id = OBJECT_ID('env.fn_station_list') AND type IN ('FN','IF','TF'))
    DROP FUNCTION env.fn_station_list
GO
-- The station master for env_service's hourly mirror into MySQL envdata (sp_station_mirror): every dbo.WaterStation
-- with a coordinate and a country, plus hasFish = its water body has >= 1 species in dbo.lake_fish (the weather
-- collection criterion). The full list every time (~11,700 rows): hasFish changes without a WaterStation stamp, so an
-- incremental "since" would miss it. NULL locName -> ''. Column names are the mirror's JSON names.
-- Called by: env_service (C#) StationMirrorJob.
-- SELECT * FROM env.fn_station_list()
CREATE FUNCTION env.fn_station_list()
RETURNS TABLE
AS
RETURN
    SELECT w.sid, w.MLI AS mli, w.id, RTRIM(w.country) AS country, NULLIF(RTRIM(w.state), '') AS state, w.lat, w.lon,
           w.tz, w.locType, ISNULL(w.locName, '') AS locName, w.lakeId, w.lakeName, w.elevation, w.agency,
           CAST(CASE WHEN EXISTS (SELECT 1 FROM dbo.lake_fish f WHERE f.lake_Id = w.lakeId) THEN 1 ELSE 0 END AS bit) AS hasFish,
           w.supported, w.stamp
      FROM dbo.WaterStation w
     WHERE w.lat IS NOT NULL AND w.lon IS NOT NULL AND w.country IS NOT NULL
GO

--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.objects WHERE object_id = OBJECT_ID('env.fn_probability_source') AND type IN ('FN','IF','TF'))
    DROP FUNCTION env.fn_probability_source
GO
-- Which path writes dbo.fish_location.today: 'env' when env.Setting says so, else 'legacy' (also when the row is missing).
-- Called by: dbo.spTotalUpdateProbability, env.sp_update_probability, env.sp_push_species.
CREATE FUNCTION env.fn_probability_source()
RETURNS varchar(16)
AS
BEGIN
    RETURN CASE WHEN EXISTS (SELECT 1 FROM env.Setting WHERE name = 'probability_source' AND value = 'env')
                THEN 'env' ELSE 'legacy' END;
END
GO

--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.objects WHERE object_id = OBJECT_ID('env.fn_fish_location_today') AND type IN ('FN','IF','TF'))
    DROP FUNCTION env.fn_fish_location_today
GO
-- dbo.fn_fish_location_today on the env path: the same columns and the same factors (month, lunar, oxygen, flow,
-- pressure; clamped 0..100), with the water state read from env.StationState (by WaterStation.sid) instead of
-- CurrentWaterState and the weather-front state from env.StationDay instead of StationPressureDay. Both are pushed by
-- env_service from MySQL envdata. Oxygen older than 7 days does not count (dbo.spTotalUpdateProbability clears it with an
-- UPDATE on the legacy path); a flow state counts while its flow_stamp is under 2 days old, a pressure state while its
-- row was pushed in the last 2 days, as on the legacy path. Keep the two functions in step until step 8 drops the legacy one.
-- Called by: env.sp_update_probability, env.fn_probability_diff.
CREATE FUNCTION env.fn_fish_location_today( @month tinyint, @moon_day tinyint, @day date )
RETURNS TABLE
AS
RETURN
    WITH habitat AS
    (
        SELECT r.fish_Id, ri.ri_type, ri.ri_min, ri.ri_low, ri.ri_avg, ri.ri_high, ri.ri_max
          FROM dbo.fish_Rule r
          JOIN dbo.real_interval ri ON ri.ri_parent_id = r.id AND ri.ri_type = 33
         WHERE r.periodStart = -1 AND r.periodEnd = -1
    )
    SELECT fl.id, fl.station_Id, fl.fish_Id, fl.probability, fl.today
         , m.f AS monthFactor, l.f AS lunarFactor
         , ISNULL(o.koef, 1.00) AS oxygenFactor
         , CAST(CASE WHEN x.v > 100 THEN 100 WHEN x.v < 0 THEN 0 ELSE x.v END AS int) AS newToday
         , fw.factor AS flowFactor, fw.flow_state AS flowState
         , pw.factor AS pressureFactor, ps.state AS pressureState
      FROM dbo.fish_location fl
      LEFT JOIN dbo.WaterStation ws ON ws.id = fl.station_Id
      LEFT JOIN env.StationState ss ON ss.sid = ws.sid
      LEFT JOIN dbo.fish fsh ON fsh.fish_id = fl.fish_Id
     CROSS APPLY ( SELECT CASE WHEN ss.ts > DATEADD(DAY, -7, SYSUTCDATETIME()) THEN ss.oxygen END AS oxygen ) ox
     CROSS APPLY ( SELECT ISNULL(MAX(CASE WHEN p.[month] = @month THEN p.probability END) * 1.0
                                 / NULLIF(MAX(p.probability), 0), 1.0) AS f
                     FROM dbo.fish_catch_probability p WHERE p.fish_id = fl.fish_Id ) m
     CROSS APPLY ( SELECT CASE WHEN fsh.fish_moon_sensitive = 1
                               THEN ISNULL(MAX(CASE WHEN p.[day] = @moon_day THEN p.probability END) * 1.0
                                           / NULLIF(MAX(p.probability), 0), 1.0)
                               ELSE 1.0 END AS f
                     FROM dbo.fish_lunar_catch_probability p WHERE p.fish_id = fl.fish_Id ) l
     OUTER APPLY ( SELECT TOP 1 k.koef FROM habitat h
                    CROSS APPLY dbo.fn_habitat_koef(ox.oxygen, h.ri_min, h.ri_low, h.ri_avg, h.ri_high, h.ri_max) k
                    WHERE h.fish_Id = fl.fish_Id AND h.ri_type = 33 ) o
     CROSS APPLY ( SELECT CASE WHEN ss.flow_stamp > DATEADD(DAY, -2, SYSUTCDATETIME()) THEN ss.flow_state END AS flow_state ) fs
     OUTER APPLY ( SELECT fr.factor, fr.spawn_only FROM dbo.flow_response fr
                    WHERE fr.flow_group = fsh.fish_flow_group AND fr.flow_state = fs.flow_state ) fr
     CROSS APPLY ( SELECT fs.flow_state
                        , CAST(CASE WHEN fr.factor IS NULL THEN 1.00
                                    WHEN fr.spawn_only = 1 AND NOT EXISTS (
                                         SELECT 1 FROM dbo.fish_Rule r WHERE r.fish_Id = fl.fish_Id AND r.periodStart > 0 AND r.periodEnd > 0
                                            AND (    (r.periodStart <= r.periodEnd AND @month BETWEEN r.periodStart AND r.periodEnd)
                                                  OR (r.periodStart >  r.periodEnd AND (@month >= r.periodStart OR @month <= r.periodEnd)) ) )
                                         THEN 1.00
                                    ELSE fr.factor END AS decimal(4,2)) AS factor ) fw
     OUTER APPLY ( SELECT sd.pressure_state AS state, sd.pressure_weight AS weight FROM env.StationDay sd
                    WHERE sd.sid = ws.sid AND sd.dt = @day AND sd.pushed > DATEADD(DAY, -2, SYSUTCDATETIME()) ) ps
     OUTER APPLY ( SELECT pr.factor FROM dbo.pressure_response pr
                    WHERE pr.pressure_group = fsh.fish_pressure_group AND pr.pressure_state = ps.state ) prr
     CROSS APPLY ( SELECT CAST(1.00 + (ISNULL(prr.factor, 1.00) - 1.00) * ISNULL(ps.weight, 0.00) AS decimal(4,2)) AS factor ) pw
     CROSS APPLY ( SELECT ROUND(ISNULL(fl.probability, 100) * m.f * l.f * ISNULL(o.koef, 1.00) * fw.factor * pw.factor, 0) AS v ) x
GO

--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.objects WHERE object_id = OBJECT_ID('env.fn_map_location') AND type IN ('FN','IF','TF'))
    DROP FUNCTION env.fn_map_location
GO
-- dbo.fn_map_location on the env path (env_service plan step 6b): a fish's stations with today's score, where a pin
-- needs WATER (a reading with a value in the last 15 days: env.StationState) and WEATHER (a forecast day from today
-- on: env.StationDay) and FISH (dbo.fish_location). Same columns and rules as the dbo function, UTC instead of the
-- server clock. @lat, @lon, @dist are unused, as in the dbo function (kept for the same signature).
-- Called by: env.fn_forecast_stations_json.
CREATE FUNCTION env.fn_map_location( @fishName varchar(64), @lat float, @lon float, @country char(3), @dist float )
RETURNS TABLE
AS
RETURN
    -- dbo.fn_map_location reads env.StationState / env.StationDay itself (plan step 7): one implementation.
    SELECT lat, lon, today, location, sid, country, state, county
      FROM dbo.fn_map_location(@fishName, @lat, @lon, @country, @dist)
GO

--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.objects WHERE object_id = OBJECT_ID('env.fn_forecast_stations_json') AND type IN ('FN','IF','TF'))
    DROP FUNCTION env.fn_forecast_stations_json
GO
-- dbo.fn_forecast_stations_json on env.fn_map_location (env_service plan step 6b): the same document, the same rules.
-- Called by: env_service GET /api/v1/env/forecast/stations (docapi /forecast/stations from step 6c).
CREATE FUNCTION env.fn_forecast_stations_json( @fish_id uniqueidentifier, @lat float, @lon float
                                             , @radius_km float, @country char(2), @limit int )
RETURNS nvarchar(max)
AS
BEGIN
    DECLARE @fishName varchar(64) = (SELECT TOP 1 fish_name FROM dbo.fish WHERE fish_id = @fish_id);
    IF @fishName IS NULL OR @lat IS NULL OR @lon IS NULL
        RETURN NULL;

    SET @radius_km = CASE WHEN @radius_km IS NULL THEN 100 WHEN @radius_km < 1 THEN 1 WHEN @radius_km > 500 THEN 500 ELSE @radius_km END;
    SET @limit = CASE WHEN @limit IS NULL THEN 50 WHEN @limit < 1 THEN 1 WHEN @limit > 200 THEN 200 ELSE @limit END;
    SET @country = NULLIF(UPPER(LTRIM(RTRIM(@country))), '');

    DECLARE @near TABLE ( sid int PRIMARY KEY, name nvarchar(255), lat float, lon float, country char(2)
                        , state nvarchar(16), county nvarchar(255), today int, km decimal(7,1) );

    INSERT INTO @near (sid, name, lat, lon, country, state, county, today, km)
    SELECT m.sid, m.location, m.lat, m.lon, m.country, m.state, m.county, m.today, d.km
      FROM ( SELECT * FROM env.fn_map_location(@fishName, @lat, @lon, 'CA', 0) WHERE ISNULL(@country, 'CA') = 'CA'
             UNION ALL
             SELECT * FROM env.fn_map_location(@fishName, @lat, @lon, 'US', 0) WHERE ISNULL(@country, 'US') = 'US' ) m
     CROSS APPLY ( SELECT CAST(6371.0 * 2 * ASIN(SQRT( POWER(SIN(RADIANS(m.lat - @lat) / 2), 2)
                        + COS(RADIANS(@lat)) * COS(RADIANS(m.lat)) * POWER(SIN(RADIANS(m.lon - @lon) / 2), 2) )) AS decimal(7,1)) AS km ) d
     WHERE m.lat BETWEEN @lat - @radius_km / 111.0 AND @lat + @radius_km / 111.0
       AND d.km <= @radius_km;

    RETURN (
    SELECT @fish_id AS fishId, @fishName AS fish, CAST(@lat AS decimal(9,5)) AS lat, CAST(@lon AS decimal(9,5)) AS lon
         , CAST(@radius_km AS int) AS radiusKm, @country AS country
         , @limit AS limit, (SELECT COUNT(*) FROM @near) AS total
         , JSON_QUERY(ISNULL(( SELECT TOP (@limit) n.sid, n.name, CAST(n.lat AS decimal(9,5)) AS lat, CAST(n.lon AS decimal(9,5)) AS lon, n.country, n.state, n.county
                                    , n.today, n.today / 10 - 1 AS marker, n.km AS distanceKm
                                 FROM @near n ORDER BY n.km, n.sid FOR JSON PATH, INCLUDE_NULL_VALUES ), '[]')) AS stations
       FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES );
END
GO

--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.objects WHERE object_id = OBJECT_ID('env.fn_station_chance_json') AND type IN ('FN','IF','TF'))
    DROP FUNCTION env.fn_station_chance_json
GO
-- A fish's chance at the listed stations at the UTC time @at, by the same rule as week[] of env.fn_fish_reasoning_json
-- (month, moon day and date of @at). dbo.fish_location.today holds the chance of the UTC date only, which in the evening
-- in North America is tomorrow's; env_service asks here for the stations whose own date is still the day before.
-- @sids: a JSON array of dbo.WaterStation.sid. Returns [{"sid":..,"today":..}] by sid; a station without the fish is
-- left out. Reads only: the stored score, which the website map shows, stays as it is.
-- Called by: env_service ForecastService.StationsAsync (GET /api/v1/env/forecast/stations).
-- SELECT env.fn_station_chance_json('2cffb500-3e59-4120-9460-055856e9ac5c', DATEADD(DAY, -1, SYSUTCDATETIME()), N'[263862,263855]')
CREATE FUNCTION env.fn_station_chance_json( @fish_id uniqueidentifier, @at datetime2, @sids nvarchar(max) )
RETURNS nvarchar(max)
AS
BEGIN
    DECLARE @station TABLE ( id uniqueidentifier PRIMARY KEY, sid int NOT NULL );
    INSERT INTO @station (id, sid)
    SELECT w.id, w.sid FROM dbo.WaterStation w WHERE w.sid IN (SELECT CAST(j.value AS int) FROM OPENJSON(@sids) j);

    DECLARE @month tinyint = MONTH(@at), @moon_day tinyint = dbo.fn_moon_day(@at), @day date = CAST(@at AS date);

    RETURN ISNULL(( SELECT s.sid, x.newToday AS today
                      FROM @station s
                      JOIN env.fn_fish_location_today(@month, @moon_day, @day) x ON x.station_Id = s.id AND x.fish_Id = @fish_id
                     ORDER BY s.sid FOR JSON PATH ), '[]');
END
GO

--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.objects WHERE object_id = OBJECT_ID('env.fn_fish_reasoning_json') AND type IN ('FN','IF','TF'))
    DROP FUNCTION env.fn_fish_reasoning_json
GO
-- dbo.fn_fish_reasoning_json on the env path (env_service plan step 6b). The same document, except:
--   * the water state and flow come from env.StationState, the pressure picture from env.StationDay, the score from
--     env.fn_fish_location_today (what writes fish_location.today since the step 5 cut-over);
--   * pressure in mm Hg (plan decision 2): pressure.mm (was .hpa), pressure.swingMm (was .swingHpa), pressure.change1d
--     = today's mm minus yesterday's, pressure.series[].mm (was .hpa);
--   * no "weather" block and no week[].weather: env.StationDay carries no conditions, rain or wind. env_service adds
--     both from MySQL envdata (v_weather_day). water.velocity is gone (nothing collects it).
-- NULL for an unknown station, or a fish not listed at that station (dbo.fish_location).
-- Called by: env_service GET /api/v1/env/forecast/reasoning/{sid} and /forecast/plot/{sid} (its week).
CREATE FUNCTION env.fn_fish_reasoning_json( @sid int, @fish_id uniqueidentifier, @at datetime2 )
RETURNS nvarchar(max)
AS
BEGIN
    DECLARE @station uniqueidentifier = (SELECT TOP 1 id FROM dbo.WaterStation WHERE sid = @sid);
    IF @station IS NULL OR @fish_id IS NULL
       OR NOT EXISTS (SELECT 1 FROM dbo.fish_location WHERE station_Id = @station AND fish_Id = @fish_id)
        RETURN NULL;

    DECLARE @day0 date = CAST(@at AS date);
    DECLARE @month tinyint = MONTH(@at);
    DECLARE @moon_day tinyint = dbo.fn_moon_day(@at);

    RETURN (
    SELECT ws.sid, COALESCE(NULLIF(ws.locName, ''), NULLIF(ws.locDesc, ''), 'station ' + ws.mli) AS station, ISNULL(l.lake_name, ws.lakeName) AS lakeName, ws.lakeId
         , RTRIM(ws.country) AS country, ws.state
         , f.fish_id AS fishId, f.fish_name AS fish
         , f.fish_moon_sensitive AS moonSensitive, f.fish_migrate_pattern AS migrates
         , t.probability AS base, t.newToday AS today
         , CAST(t.monthFactor AS decimal(6,3))       AS [factors.month]
         , CAST(t.lunarFactor AS decimal(6,3))       AS [factors.lunar]
         , CAST(t.oxygenFactor AS decimal(6,3))      AS [factors.oxygen]
         , CAST(t.flowFactor AS decimal(6,3))        AS [factors.flow]
         , CAST(t.pressureFactor AS decimal(6,3))    AS [factors.pressure]
         , @moon_day AS [moon.day]
         , (SELECT p.probability FROM dbo.fish_lunar_catch_probability p WHERE p.fish_id = f.fish_id AND p.[day] = @moon_day) AS [moon.value]
         , (SELECT MAX(p.probability) FROM dbo.fish_lunar_catch_probability p WHERE p.fish_id = f.fish_id) AS [moon.peak]
         , @month AS [month.month]
         , (SELECT p.probability FROM dbo.fish_catch_probability p WHERE p.fish_id = f.fish_id AND p.[month] = @month) AS [month.index]
         , (SELECT MAX(p.probability) FROM dbo.fish_catch_probability p WHERE p.fish_id = f.fish_id) AS [month.peak]
         , (SELECT TOP 1 p.[month] FROM dbo.fish_catch_probability p WHERE p.fish_id = f.fish_id ORDER BY p.probability DESC, p.[month]) AS [month.peakMonth]
         , JSON_QUERY(ISNULL(( SELECT r.periodStart AS monthStart, r.periodEnd AS monthEnd FROM dbo.fish_Rule r
                                WHERE r.fish_Id = f.fish_id AND r.periodStart > 0 AND r.periodEnd > 0
                                ORDER BY r.periodStart FOR JSON PATH ), '[]')) AS spawn
         , CAST(CASE WHEN EXISTS ( SELECT 1 FROM dbo.fish_Rule r WHERE r.fish_Id = f.fish_id AND r.periodStart > 0 AND r.periodEnd > 0
                                     AND (    (r.periodStart <= r.periodEnd AND @month BETWEEN r.periodStart AND r.periodEnd)
                                           OR (r.periodStart >  r.periodEnd AND (@month >= r.periodStart OR @month <= r.periodEnd)) ) )
                     THEN 1 ELSE 0 END AS bit) AS inSpawnSeason
         , es.ts AS [water.stamp]
         , CAST(es.oxygen AS decimal(9,2)) AS [water.oxygen]
         , CAST(es.discharge AS decimal(12,3)) AS [water.discharge], CAST(es.turbidity AS decimal(9,2)) AS [water.turbidity]
         , CAST(es.ph AS decimal(5,2)) AS [water.ph]
         , t.flowState AS [flow.state], f.fish_flow_group AS [flow.group]
         , (SELECT fr.note FROM dbo.flow_response fr WHERE fr.flow_group = f.fish_flow_group AND fr.flow_state = t.flowState) AS [flow.note]
         , (SELECT fr.spawn_only FROM dbo.flow_response fr WHERE fr.flow_group = f.fish_flow_group AND fr.flow_state = t.flowState) AS [flow.spawnOnly]
         , CAST(es.q_ratio_1d AS decimal(9,3)) AS [flow.ratio1d], CAST(es.q_ratio_2d AS decimal(9,3)) AS [flow.ratio2d]
         , CAST(es.q_ratio_3_7d AS decimal(9,3)) AS [flow.ratio3to7d], es.days_since_peak AS [flow.daysSincePeak]
         , es.flow_stamp AS [flow.stamp]
         , t.pressureState AS [pressure.state], f.fish_pressure_group AS [pressure.group]
         , (SELECT pr.note FROM dbo.pressure_response pr WHERE pr.pressure_group = f.fish_pressure_group AND pr.pressure_state = t.pressureState) AS [pressure.note]
         , sd.pressure_mm AS [pressure.mm], CAST(sd.pressure_mm - sy.pressure_mm AS decimal(5,1)) AS [pressure.change1d]
         , sd.front_dt AS [pressure.frontDate]
         , sd.swing_mm AS [pressure.swingMm], sd.strength AS [pressure.strength], sd.season AS [pressure.season]
         , sd.pressure_weight AS [pressure.weight], sd.pushed AS [pressure.stamp]
         , JSON_QUERY(ISNULL(( SELECT CONVERT(char(10), s3.dt, 23) AS [date], s3.pressure_mm AS mm, s3.pressure_state AS state
                                 FROM env.StationDay s3
                                WHERE s3.sid = ws.sid AND s3.dt BETWEEN DATEADD(DAY, -3, @day0) AND DATEADD(DAY, 3, @day0)
                                ORDER BY s3.dt FOR JSON PATH ), '[]')) AS [pressure.series]
         , JSON_QUERY(( SELECT CAST(ri.ri_min AS decimal(9,2)) AS [min], CAST(ri.ri_low AS decimal(9,2)) AS low
                             , CAST(ri.ri_avg AS decimal(9,2)) AS [avg], CAST(ri.ri_high AS decimal(9,2)) AS high
                             , CAST(ri.ri_max AS decimal(9,2)) AS [max]
                          FROM dbo.fish_Rule r JOIN dbo.real_interval ri ON ri.ri_parent_id = r.id AND ri.ri_type = 33
                         WHERE r.fish_Id = f.fish_id AND r.periodStart = -1 AND r.periodEnd = -1
                           FOR JSON PATH, WITHOUT_ARRAY_WRAPPER )) AS [ranges.oxygen]
         , JSON_QUERY(( SELECT CONVERT(char(10), d.dt, 23) AS [date], d.md AS moonDay
                             , CAST(w.monthFactor AS decimal(6,3)) AS monthFactor, CAST(w.lunarFactor AS decimal(6,3)) AS lunarFactor
                             , CAST(w.oxygenFactor AS decimal(6,3)) AS oxygenFactor, CAST(w.flowFactor AS decimal(6,3)) AS flowFactor
                             , CAST(w.pressureFactor AS decimal(6,3)) AS pressureFactor, w.pressureState
                             , w.newToday AS probability
                          FROM ( VALUES (0), (1), (2), (3), (4), (5), (6) ) n(i)
                         CROSS APPLY ( SELECT DATEADD(DAY, n.i, @day0) AS dt ) d0
                         CROSS APPLY ( SELECT d0.dt, dbo.fn_moon_day(DATEADD(DAY, n.i, @at)) AS md ) d
                         CROSS APPLY ( SELECT x.* FROM env.fn_fish_location_today(MONTH(d.dt), d.md, d.dt) x
                                        WHERE x.station_Id = @station AND x.fish_Id = @fish_id ) w
                         ORDER BY n.i FOR JSON PATH )) AS week
      FROM dbo.WaterStation ws
      JOIN dbo.fish f ON f.fish_id = @fish_id
      LEFT JOIN dbo.Lake l ON l.Lake_id = ws.lakeId
      LEFT JOIN env.StationState es ON es.sid = ws.sid
      LEFT JOIN env.StationDay sd ON sd.sid = ws.sid AND sd.dt = @day0
      LEFT JOIN env.StationDay sy ON sy.sid = ws.sid AND sy.dt = DATEADD(DAY, -1, @day0)
     CROSS APPLY ( SELECT TOP 1 x.* FROM env.fn_fish_location_today(@month, @moon_day, @day0) x
                    WHERE x.station_Id = @station AND x.fish_Id = @fish_id ) t
     WHERE ws.id = @station
       FOR JSON PATH, WITHOUT_ARRAY_WRAPPER );
END
GO

--------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.objects WHERE object_id = OBJECT_ID('env.fn_forecast_plot_meta_json') AND type IN ('FN','IF','TF'))
    DROP FUNCTION env.fn_forecast_plot_meta_json
GO
-- The SQL Server half of the forecast plot (dbo.fn_forecast_plot_json's names and links); env_service adds the series
-- and the calendar from MySQL envdata and the 7-day score from env.fn_fish_reasoning_json (env_service plan step 6b).
-- {sid, place, fish, country, state, lakeid, lakename}: place = the station's description ('unknown' when it has none),
-- country trimmed, lakeid lower-case (null when the station has no water body), lakename null when that lake row is missing.
-- NULL for an unknown station, or a fish not listed at that station (the map never links such a pair).
-- Called by: env_service GET /api/v1/env/forecast/plot/{sid}.
CREATE FUNCTION env.fn_forecast_plot_meta_json( @sid int, @fish_id uniqueidentifier )
RETURNS nvarchar(max)
AS
BEGIN
    DECLARE @station uniqueidentifier = (SELECT TOP 1 id FROM dbo.WaterStation WHERE sid = @sid);
    IF @station IS NULL OR @fish_id IS NULL
       OR NOT EXISTS (SELECT 1 FROM dbo.fish_location WHERE station_Id = @station AND fish_Id = @fish_id)
        RETURN NULL;
    RETURN (
    SELECT TOP 1 ws.sid
         , ISNULL(REPLACE(ws.locDesc, '"', ''''), 'unknown') AS place
         , (SELECT fish_name FROM dbo.fish WHERE fish_id = @fish_id) AS fish
         , RTRIM(ws.country) AS country, ws.[state] AS state
         , LOWER(CONVERT(varchar(36), ws.lakeid)) AS lakeid
         , REPLACE(l.lake_name, '"', '''') AS lakename
      FROM dbo.WaterStation ws
      LEFT JOIN dbo.lake l ON l.lake_id = ws.lakeid
     WHERE ws.id = @station
       FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES );
END
GO
-- Caller: sp_lake_regulation_editor_load, FishFind.Web LakeRegulationEditorRepository.
-- Mirrors legacy LoadLakeFishIds / LoadZoneFishIds, including cross-end zone matches.
IF OBJECT_ID(N'dbo.fn_regulation_editor_fish') IS NOT NULL
    DROP FUNCTION dbo.fn_regulation_editor_fish
GO
-- @zone=1: species of every water body whose source or mouth lies in one of this water body's source/mouth
-- zones of the SAME province/state (zone numbers repeat across provinces). Also called by
-- fishfind-frontend Editor/LakeRegulation.aspx.cs LoadZoneFishIds.
CREATE FUNCTION dbo.fn_regulation_editor_fish(@lake uniqueidentifier, @zone bit)
RETURNS TABLE
AS RETURN
    WITH z (zone, state) AS
    (
        SELECT source_zone, source_state FROM dbo.vw_lake WHERE lake_id=@lake AND source_zone IS NOT NULL
        UNION
        SELECT mouth_zone, mouth_state FROM dbo.vw_lake WHERE lake_id=@lake AND mouth_zone IS NOT NULL
    )
    SELECT DISTINCT p.fish_id
    FROM dbo.lake_fish p
    WHERE (@zone=0 AND p.lake_id=@lake)
       OR (@zone=1 AND EXISTS
          (SELECT 1 FROM dbo.vw_lake v JOIN z
               ON (v.source_zone=z.zone AND v.source_state=z.state)
               OR (v.mouth_zone=z.zone AND v.mouth_state=z.state)
           WHERE v.lake_id=p.lake_id))
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-- fn_lake_regulation_editor_rules : every rule the regulation editor lists for a water body --
--   its own rules (Lake_id = @lake),
--   zone rules of its zones: the source/mouth zones (fn_GetAllLakeZones), the zones stored on Tributaries rows of
--   this water body, and @extra_zone (the zone a rule was just saved for, in this water body's province) --
--   a zone rule matches only when the zone number AND the province/state match,
--   province/state-wide rules of its source province/state; none when it has no province/state,
--   country-wide rules (Lake_id, zone_id and state all NULL) of its country (source country, else mouth country).
-- reg_level: 1 water body, 2 zone, 3 province/state, 4 country (the pages group rules by it).
-- Historical years are included; the editor greys superseded ones. fish_name is NULL for a rule with no species.
-- Callers: sp_lake_regulation_editor_load (FishFind.Web NativeLakeRegulationEditorRepository),
--   FishFind.Web Features/Water/LakeRegulationEditor.cs, fishfind-frontend Editor/LakeRegulation.aspx.cs LoadRegList.
IF OBJECT_ID(N'dbo.fn_lake_regulation_editor_rules') IS NOT NULL
    DROP FUNCTION dbo.fn_lake_regulation_editor_rules
GO
CREATE FUNCTION dbo.fn_lake_regulation_editor_rules(@lake uniqueidentifier, @extra_zone int)
RETURNS TABLE
AS RETURN
    WITH st (state, country) AS
    (
        SELECT TOP 1 CAST(NULLIF(source_state,'') AS char(2)),
               CAST(COALESCE(NULLIF(source_country,''), NULLIF(mouth_country,'')) AS char(2))
        FROM dbo.vw_lake WHERE lake_id=@lake
    ),
    zones (zone_id, state) AS
    (
        SELECT zone_id, state FROM dbo.fn_GetAllLakeZones(@lake)
        UNION
        SELECT zone, State FROM dbo.Tributaries WHERE lake_id=@lake AND zone IS NOT NULL
        UNION
        SELECT @extra_zone, state FROM st WHERE @extra_zone IS NOT NULL
    )
    SELECT r.id, r.country, r.state, r.zone_id, r.Lake_id, r.fish_id, f.fish_name, r.reg_year, r.regulations_part
         , r.resident_type, r.regulations_date_start, r.regulations_start, r.regulations_date_end, r.regulations_end
         , r.day_flags, r.regulations_sport, r.regulations_consr, r.possession_sport, r.possession_consr
         , r.min_length_cm, r.slot_min_cm, r.slot_max_cm, r.slot_over_limit, r.method_flags, r.regulations_code
         , r.regulations_link, r.regulations_text
         , CAST(CASE WHEN r.Lake_id IS NOT NULL THEN 1 WHEN r.zone_id IS NOT NULL THEN 2
                     WHEN r.state IS NOT NULL THEN 3 ELSE 4 END AS tinyint) AS reg_level
    FROM dbo.regulations r
    LEFT JOIN dbo.fish f ON f.fish_id=r.fish_id
    WHERE r.Lake_id=@lake
       OR (r.Lake_id IS NULL AND r.zone_id IS NOT NULL
           AND EXISTS (SELECT 1 FROM zones z WHERE z.zone_id=r.zone_id AND z.state=r.state))
       OR (r.Lake_id IS NULL AND r.zone_id IS NULL AND r.state=(SELECT state FROM st))
       OR (r.Lake_id IS NULL AND r.zone_id IS NULL AND r.state IS NULL AND r.country=(SELECT country FROM st))
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-- fn_lake_regulation_view_rules : the rules the public regulation pages show for a water body --
--   its own rules,
--   zone rules of its source/mouth zones (fn_GetAllLakeZones; zone number AND province/state must match),
--   province/state-wide rules of its source province/state (none when it has none),
--   country-wide rules (Lake_id, zone_id and state all NULL) of its country (source country, else mouth country),
--   where zone, province and country rules about a species show only if that species is on this water body (lake_fish).
-- reg_level: 1 water body, 2 zone, 3 province/state, 4 country (the pages group rules by it).
-- All years are returned; the pages keep the newest year per rule.
-- Callers: fishfind-frontend Resources/wfRiverViewRegulations.aspx.cs LoadRegulations,
--   Resources/ResDbLayer.cs HasRegulations, FishFind.Web Features/Water/WaterRepository.cs.
IF OBJECT_ID(N'dbo.fn_lake_regulation_view_rules') IS NOT NULL
    DROP FUNCTION dbo.fn_lake_regulation_view_rules
GO
CREATE FUNCTION dbo.fn_lake_regulation_view_rules(@lake uniqueidentifier)
RETURNS TABLE
AS RETURN
    WITH st (state, country) AS
    (
        SELECT TOP 1 CAST(NULLIF(source_state,'') AS char(2)),
               CAST(COALESCE(NULLIF(source_country,''), NULLIF(mouth_country,'')) AS char(2))
        FROM dbo.vw_lake WHERE lake_id=@lake
    )
    SELECT r.id, r.country, r.state, r.zone_id, r.Lake_id, r.fish_id, f.fish_name, r.reg_year, r.regulations_part
         , r.resident_type, r.regulations_date_start, r.regulations_start, r.regulations_date_end, r.regulations_end
         , r.day_flags, r.regulations_sport, r.regulations_consr, r.possession_sport, r.possession_consr
         , r.min_length_cm, r.slot_min_cm, r.slot_max_cm, r.slot_over_limit, r.method_flags, r.regulations_code
         , r.regulations_link, r.regulations_text
         , CAST(CASE WHEN r.Lake_id IS NOT NULL THEN 1 WHEN r.zone_id IS NOT NULL THEN 2
                     WHEN r.state IS NOT NULL THEN 3 ELSE 4 END AS tinyint) AS reg_level
    FROM dbo.regulations r
    LEFT JOIN dbo.fish f ON f.fish_id=r.fish_id
    WHERE r.Lake_id=@lake
       OR (r.Lake_id IS NULL
           AND (r.fish_id IS NULL OR EXISTS (SELECT 1 FROM dbo.lake_fish lf WHERE lf.lake_id=@lake AND lf.fish_id=r.fish_id))
           AND (   (r.zone_id IS NOT NULL
                    AND EXISTS (SELECT 1 FROM dbo.fn_GetAllLakeZones(@lake) z WHERE z.zone_id=r.zone_id AND z.state=r.state))
                OR (r.zone_id IS NULL AND r.state=(SELECT state FROM st))
                OR (r.zone_id IS NULL AND r.state IS NULL AND r.country=(SELECT country FROM st))))
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
-- fn_lake_regulation_all_json : every rule that applies to a water body, in the row format of fn_lake_regulation_json
--   (same fields, same names) plus level: 1 the water body's own rule, 2 its zone's, 3 its province / state's, 4 its
--   country's. Which rules apply is dbo.fn_lake_regulation_view_rules, as on the public Regulations tab: zone, province
--   and country rules about a species only when that species is on the water body (lake_fish).
--   Newest year first, then the closest level. All years are returned. NULL when the water body is not in dbo.lake.
-- Called by: docapi GET /api/v1/river/regulation/{guid}/all (JdbcRegulationQueryRepository.allForLake).
--     SELECT dbo.fn_lake_regulation_all_json('a55caadf-2892-e811-9104-00155d007b12');
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_regulation_all_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_lake_regulation_all_json
GO
CREATE FUNCTION dbo.fn_lake_regulation_all_json( @lake_id uniqueidentifier )
RETURNS NVARCHAR(MAX)
AS
BEGIN
    -- The matching rules first: joining dbo.regulations straight to the view function is several times slower.
    DECLARE @rules TABLE (id int NOT NULL PRIMARY KEY, reg_level tinyint NOT NULL);
    INSERT INTO @rules (id, reg_level) SELECT id, reg_level FROM dbo.fn_lake_regulation_view_rules(@lake_id);

    RETURN
    (
        SELECT TOP 1
            CONVERT(varchar(36), l.lake_id) AS guid,
            l.lake_name                     AS lakeName,
            JSON_QUERY(ISNULL((
                SELECT
                    v.reg_level                                     AS [level],
                    CONVERT(varchar(36), r.regulations_id)          AS id,
                    r.regulations_part                              AS part,
                    r.resident_type                                 AS residentType,
                    r.country                                       AS country,
                    r.state                                         AS state,
                    r.zone_id                                       AS zoneId,
                    CONVERT(varchar(36), r.fish_id)                 AS fishId,
                    CONVERT(varchar(36), r.chain)                   AS chain,
                    r.reg_year                                      AS regYear,
                    CONVERT(varchar(10), r.regulations_date_start, 23) AS dateStart,
                    r.regulations_start                             AS startText,
                    CONVERT(varchar(10), r.regulations_date_end, 23)   AS dateEnd,
                    r.regulations_end                               AS endText,
                    r.regulations_sport                             AS sport,
                    r.regulations_sport_text                        AS sportText,
                    r.regulations_consr                             AS consr,
                    r.regulations_consr_text                        AS consrText,
                    r.possession_sport                              AS possessionSport,
                    r.possession_consr                              AS possessionConsr,
                    r.min_length_cm                                 AS minLengthCm,
                    r.slot_min_cm                                   AS slotMinCm,
                    r.slot_max_cm                                   AS slotMaxCm,
                    r.slot_over_limit                               AS slotOverLimit,
                    r.method_flags                                  AS methodFlags,
                    r.day_flags                                     AS dayFlags,
                    r.regulations_code                              AS code,
                    r.regulations_link                              AS link,
                    r.regulations_text                              AS ruleText,
                    CONVERT(varchar(19), r.regulations_stamp, 126)  AS stamp
                FROM @rules v
                JOIN dbo.regulations r ON r.id = v.id
                ORDER BY r.reg_year DESC, v.reg_level, r.regulations_part, r.id
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS regulations
        FROM dbo.lake l
        WHERE l.lake_id = @lake_id
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO
-----------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sysobjects WHERE NAME = 'fn_lake_regulations_viewer_json' AND xtype = 'FN')
    DROP FUNCTION dbo.fn_lake_regulations_viewer_json
GO
-- fn_lake_regulations_viewer_json : everything one view of Resources/wfRiverViewRegulations.aspx (the public Regulations
-- tab) reads, as one document (2026-12-19), so the page takes it from docapi and runs no SQL Server query itself. The
-- same for every viewer. Each member is one of the page's old reads, under the SQL column names it used:
--   river      the dbo.fn_river_view_regulations row (description, stateCountry, lake_name, zone, location, stateName,
--              stateRules, stateParkRules, stateResidentFee, stateNonResidentFee, regulations, IsException), or null
--              when the water body has no source (side 16) row with a known province/state
--   header     only when river is null: the page's fallback header, dbo.vw_lake + dbo.states (lake_name, st,
--              lake_country, stateName, country, rules, resident_fee, non_resident_fee, park_rules); no 'ON' fallback
--   first_zone only when river is null: the first dbo.fn_GetAllLakeZones zone (the zone badge)
--   rules      dbo.fn_lake_regulation_view_rules, newest year first, then species (the page keeps the newest year
--              per rule and groups them by reg_level)
-- NULL when the water body is not in dbo.lake.
-- Called by: docapi GET /api/v1/river/regulations/{guid} (JdbcRiverQueryRepository.regulations).
--     SELECT dbo.fn_lake_regulations_viewer_json('0c61747e-849c-20c3-5ba4-2c626455a57a');
CREATE FUNCTION dbo.fn_lake_regulations_viewer_json( @lake uniqueidentifier )
RETURNS nvarchar(max)
AS
BEGIN
    IF NOT EXISTS (SELECT 1 FROM dbo.lake WHERE lake_id = @lake)
        RETURN NULL;

    DECLARE @river nvarchar(max) =
    (
        SELECT TOP 1 r.[description], r.stateCountry, r.lake_name, r.zone, r.location, r.stateName, r.stateRules,
               r.stateParkRules, r.stateResidentFee, r.stateNonResidentFee, r.regulations, r.IsException
        FROM dbo.fn_river_view_regulations(@lake) r
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );

    RETURN
    (
        SELECT
            JSON_QUERY(@river) AS river,
            JSON_QUERY(CASE WHEN @river IS NULL THEN (
                SELECT TOP 1 l.lake_name, NULLIF(l.source_state, '') AS st, NULLIF(l.source_country, '') AS lake_country,
                       s.name AS stateName, s.country, s.rules, s.resident_fee, s.non_resident_fee, s.park_rules
                FROM dbo.vw_lake l
                LEFT JOIN dbo.states s ON s.state = NULLIF(l.source_state, '')
                                      AND s.country = ISNULL(NULLIF(l.source_country, ''), s.country)
                WHERE l.lake_id = @lake
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
            ) END) AS header,
            CASE WHEN @river IS NULL
                 THEN (SELECT TOP 1 z.zone_id FROM dbo.fn_GetAllLakeZones(@lake) z ORDER BY z.zone_id) END AS first_zone,
            JSON_QUERY(ISNULL((
                SELECT r.id, r.country, r.state, r.zone_id, r.Lake_id, r.fish_id, r.fish_name, r.reg_year,
                       r.regulations_part, r.resident_type, r.regulations_date_start, r.regulations_start,
                       r.regulations_date_end, r.regulations_end, r.regulations_sport, r.regulations_consr,
                       r.possession_sport, r.possession_consr, r.min_length_cm, r.regulations_code, r.method_flags,
                       r.regulations_text, r.regulations_link, r.reg_level
                FROM dbo.fn_lake_regulation_view_rules(@lake) r
                ORDER BY r.reg_year DESC, r.fish_name, r.id
                FOR JSON PATH, INCLUDE_NULL_VALUES
            ), N'[]')) AS rules
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES
    );
END
GO

SET QUOTED_IDENTIFIER ON
GO
SET ANSI_NULLS ON
GO
-- Account portal contracts. Callers: Core EmailSignIn, AccountProfile, ConfirmEmail,
-- local registration and MobileSession/gateway credential services. No table access in web code.
IF OBJECT_ID('dbo.fn_account_profile','IF') IS NOT NULL DROP FUNCTION dbo.fn_account_profile
GO
CREATE FUNCTION dbo.fn_account_profile(@id uniqueidentifier) RETURNS TABLE AS RETURN
 SELECT id,userName,firstName,lastName,email,cell,country,postal,authType,deleted,suspended,stamp
 FROM dbo.Users WHERE id=@id;
GO
IF OBJECT_ID('dbo.fn_account_id_by_email','IF') IS NOT NULL DROP FUNCTION dbo.fn_account_id_by_email
GO
CREATE FUNCTION dbo.fn_account_id_by_email(@email varchar(255)) RETURNS TABLE AS RETURN
 SELECT id,email,deleted,stamp FROM dbo.Users WHERE email=@email;
GO
IF OBJECT_ID('dbo.fn_account_profile_validation','IF') IS NOT NULL DROP FUNCTION dbo.fn_account_profile_validation
GO
CREATE FUNCTION dbo.fn_account_profile_validation(@id uniqueidentifier,@email varchar(128),@cell bigint) RETURNS TABLE AS RETURN
 SELECT CONVERT(bit,CASE WHEN EXISTS(SELECT 1 FROM dbo.Users WHERE email=@email AND id<>@id) THEN 1 ELSE 0 END) AS email_taken,
 CONVERT(bit,CASE WHEN EXISTS(SELECT 1 FROM dbo.BannedUser WHERE email=@email) THEN 1 ELSE 0 END) AS email_banned,
 CONVERT(bit,CASE WHEN EXISTS(SELECT 1 FROM dbo.BannedUser WHERE cell=@cell) THEN 1 ELSE 0 END) AS cell_banned;
GO
IF OBJECT_ID('dbo.fn_email_login_token_age','FN') IS NOT NULL DROP FUNCTION dbo.fn_email_login_token_age
GO
CREATE FUNCTION dbo.fn_email_login_token_age(@email varchar(255)) RETURNS int AS
BEGIN
 RETURN (SELECT ISNULL(DATEDIFF(second,MAX(createdUtc),SYSUTCDATETIME()),999999) FROM dbo.EmailLoginToken WHERE email=@email);
END
GO
IF OBJECT_ID('dbo.fn_account_gateway_credential','IF') IS NOT NULL DROP FUNCTION dbo.fn_account_gateway_credential
GO
CREATE FUNCTION dbo.fn_account_gateway_credential(@id uniqueidentifier,@stamp date) RETURNS TABLE AS RETURN
 SELECT d.guid AS day_guid,u.prime AS user_prime,p.prime AS day_prime
 FROM dbo.day_keys d
 LEFT JOIN dbo.Users u ON u.id=@id AND u.prime<>0
 LEFT JOIN dbo.Users_Prime p ON p.user_id=u.id AND p.prime<>0 AND p.day_year=CASE WHEN DATEPART(dayofyear,@stamp)>365 THEN 365 ELSE DATEPART(dayofyear,@stamp) END
 WHERE d.stamp=@stamp;
GO
------------------------------------------------------------------------------
-- FishFind.PortalServices.SqlPortalFooterCounter.ReadAsync; original Site.Master
-- VisitCounterQuery/ReadSingleString behavior. Read only; no counter increment.
IF OBJECT_ID(N'dbo.fn_portal_footer_counter', N'FN') IS NOT NULL
    DROP FUNCTION dbo.fn_portal_footer_counter
GO
CREATE FUNCTION dbo.fn_portal_footer_counter()
RETURNS nvarchar(max)
AS
BEGIN
    RETURN ISNULL((SELECT config_value FROM dbo.global_configuration
                   WHERE config_attribute = 'counter'), N'');
END
GO
-------------------------------------------------------------------------------------------------------------------------------------------------
---  Called by: fishfind-frontend stats/Default.aspx (tab "Databases and sizes").
-------------------------------------------------------------------------------------------------------------------------------------------------
IF EXISTS (SELECT * FROM sys.objects WHERE name = 'fn_database_size_list' AND type IN ('FN','IF','TF'))
    DROP FUNCTION dbo.fn_database_size_list
GO
CREATE FUNCTION dbo.fn_database_size_list()
RETURNS TABLE
AS
RETURN
    SELECT databaseName, machineName, engine, usedBy, sortOrder, sizeBytes, measuredUtc
      FROM dbo.DatabaseSize
GO
