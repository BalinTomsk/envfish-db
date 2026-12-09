-- ADMIN_WRITE_fish_gulf_species.sql -- 13 Gulf of America sport fish missing from dbo.fish (needed by the
-- Alabama 2026 regulations, 220-3-.30). Fixed fish_id GUIDs so CTRL and production get the same ids.
-- Inserts only species whose Latin name AND common name are both absent; never updates an existing row.
-- Run: sqlcmd ... -v COMMIT=0 (dry run) | COMMIT=1
-- fish_Type: 1 sport, 2 commercial (3 = both); water_type 2 = saltwater.
SET NOCOUNT ON; SET XACT_ABORT ON;
GO
DECLARE @fam TABLE (fam varchar(64) COLLATE DATABASE_DEFAULT PRIMARY KEY);
INSERT @fam VALUES ('Scombridae'),('Serranidae'),('Carangidae'),('Balistidae'),('Lutjanidae');
IF EXISTS (SELECT 1 FROM @fam f WHERE NOT EXISTS (SELECT 1 FROM dbo.fish_family x WHERE x.Family_name = f.fam))
    THROW 50001, 'a fish_family row is missing - stop', 1;
GO
BEGIN TRAN;
DECLARE @n TABLE (fish_id uniqueidentifier, fish_name varchar(32) COLLATE DATABASE_DEFAULT,
                  fish_latin varchar(64) COLLATE DATABASE_DEFAULT, fam varchar(64) COLLATE DATABASE_DEFAULT,
                  fish_Type int, alt_name nvarchar(400));
INSERT @n VALUES
 ('F9BA6B93-4482-4198-BFB9-CF58CF44B668','King mackerel','Scomberomorus cavalla','Scombridae',3,N'kingfish;king'),
 ('27CA9524-EB6D-4842-85E2-88DDEDC93C56','Spanish mackerel','Scomberomorus maculatus','Scombridae',3,N'Atlantic Spanish mackerel'),
 ('8768FEE3-EAF4-4B7A-82B6-0126291A3A06','Bigeye tuna','Thunnus obesus','Scombridae',3,N'ahi'),
 ('5BCBDFA3-D9A5-46E1-8EC9-41E7C1BA2DA6','Gag grouper','Mycteroperca microlepis','Serranidae',3,N'gag;gray grouper'),
 ('6FF2D5C9-318D-48EA-AC20-EF876E836F02','Red grouper','Epinephelus morio','Serranidae',3,NULL),
 ('28B0B4C9-ED8E-4916-84BC-85B5C91DB8E4','Black grouper','Mycteroperca bonaci','Serranidae',3,NULL),
 ('9386167B-76E8-49CD-A3E8-89B6D4F9C9A6','Yellowfin grouper','Mycteroperca venenosa','Serranidae',1,NULL),
 ('E20DBC3E-E328-4234-91B6-7DBB66F3B9A8','Greater amberjack','Seriola dumerili','Carangidae',3,N'amberjack;AJ'),
 ('FEE4209D-E846-4221-A42F-C23CADE44456','Lesser amberjack','Seriola fasciata','Carangidae',1,NULL),
 ('D941330E-B92F-48A9-ABC0-0D5B56F79540','Banded rudderfish','Seriola zonata','Carangidae',1,N'rudderfish'),
 ('F50D2B12-26F1-4F8D-8C6F-EF06243C984D','Gray triggerfish','Balistes capriscus','Balistidae',3,N'grey triggerfish'),
 ('8F86DF21-C9EE-428B-848F-D401A89BAD19','Lane snapper','Lutjanus synagris','Lutjanidae',3,NULL),
 ('9E0C3EF7-4A38-4E45-A7A1-A543B323DF56','Gray snapper','Lutjanus griseus','Lutjanidae',3,N'mangrove snapper;black snapper');
INSERT INTO dbo.fish (fish_id, fish_name, fish_latin, alt_name, family_Id, fish_Type, water_type, fish_moon_sensitive, fish_migrate_pattern, created, stamp)
SELECT n.fish_id, n.fish_name, n.fish_latin, n.alt_name, ff.family_Id, n.fish_Type, 2, 0, 0, GETUTCDATE(), GETUTCDATE()
FROM @n n JOIN dbo.fish_family ff ON ff.Family_name = n.fam
WHERE NOT EXISTS (SELECT 1 FROM dbo.fish f WHERE f.fish_latin = n.fish_latin OR f.fish_name = n.fish_name OR f.fish_id = n.fish_id);
PRINT 'inserted ' + CAST(@@ROWCOUNT AS varchar(10));
SELECT n.fish_name, CASE WHEN f.fish_id = n.fish_id THEN 'ok' WHEN f.fish_id IS NULL THEN 'MISSING' ELSE 'other id' END AS state
FROM @n n LEFT JOIN dbo.fish f ON f.fish_latin = n.fish_latin ORDER BY n.fish_name;
IF '$(COMMIT)' = '1' BEGIN COMMIT; PRINT 'COMMITTED'; END ELSE BEGIN ROLLBACK; PRINT 'ROLLED BACK (dry run)'; END
GO
