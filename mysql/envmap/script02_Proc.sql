-- envmap/script02_Proc.sql: procedures and triggers of envmap. Idempotent: each object drops itself first.
-- No procedure here starts, commits or rolls back a transaction, so a caller (or a unit test) can wrap it.

DELIMITER //

-- ------------------------------------------------------------------------------------------------------------
-- Triggers keeping the Lake_Shape_index cache in step with Lake_Shape (see its header in script01_createTable.sql).
-- They fire for LOAD DATA too, so a load fills the cache as it goes; TRUNCATE does not fire them - after a
-- TRUNCATE TABLE Lake_Shape, run CALL sp_lake_shape_index_fill(NULL).
-- ------------------------------------------------------------------------------------------------------------
DROP TRIGGER IF EXISTS TR_Lake_Shape_index_ins //
CREATE TRIGGER TR_Lake_Shape_index_ins AFTER INSERT ON Lake_Shape FOR EACH ROW
BEGIN
    INSERT INTO Lake_Shape_index (lake_id, Lake_Shape_id, Lake_Shape_type, len_m, env)
    VALUES (NEW.lake_id, NEW.Lake_Shape_id, NEW.Lake_Shape_type, COALESCE(fn_shape_length_m(NEW.Lake_Shape_shape), 0),
            ST_Envelope(ST_SRID(NEW.Lake_Shape_shape, 0)))
    ON DUPLICATE KEY UPDATE Lake_Shape_type = VALUES(Lake_Shape_type), len_m = VALUES(len_m), env = VALUES(env);
END //

DROP TRIGGER IF EXISTS TR_Lake_Shape_index_upd //
CREATE TRIGGER TR_Lake_Shape_index_upd AFTER UPDATE ON Lake_Shape FOR EACH ROW
BEGIN
    DELETE FROM Lake_Shape_index WHERE lake_id = OLD.lake_id AND Lake_Shape_id = OLD.Lake_Shape_id;
    INSERT INTO Lake_Shape_index (lake_id, Lake_Shape_id, Lake_Shape_type, len_m, env)
    VALUES (NEW.lake_id, NEW.Lake_Shape_id, NEW.Lake_Shape_type, COALESCE(fn_shape_length_m(NEW.Lake_Shape_shape), 0),
            ST_Envelope(ST_SRID(NEW.Lake_Shape_shape, 0)));
END //

DROP TRIGGER IF EXISTS TR_Lake_Shape_index_del //
CREATE TRIGGER TR_Lake_Shape_index_del AFTER DELETE ON Lake_Shape FOR EACH ROW
BEGIN
    DELETE FROM Lake_Shape_index WHERE lake_id = OLD.lake_id AND Lake_Shape_id = OLD.Lake_Shape_id;
END //

-- ------------------------------------------------------------------------------------------------------------
-- sp_lake_shape_index_fill: rebuilds Lake_Shape_index from Lake_Shape - for one water body (p_lake_id), or for all
--   (NULL). Caller: after a bulk load into an empty database (formerly load/load_envmap.sh), by hand if the cache is ever found
--   out of step (drift check: SELECT COUNT(*) FROM Lake_Shape vs Lake_Shape_index), and unit_test@EnvmapRead.sql.
--   DELETE + INSERT (not TRUNCATE) so a caller's transaction can roll it back.
-- ------------------------------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_lake_shape_index_fill //
CREATE PROCEDURE sp_lake_shape_index_fill(IN p_lake_id CHAR(36) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci)
BEGIN
    DELETE FROM Lake_Shape_index WHERE p_lake_id IS NULL OR lake_id = p_lake_id;
    INSERT INTO Lake_Shape_index (lake_id, Lake_Shape_id, Lake_Shape_type, len_m, env)
    SELECT lake_id, Lake_Shape_id, Lake_Shape_type, COALESCE(fn_shape_length_m(Lake_Shape_shape), 0),
           ST_Envelope(ST_SRID(Lake_Shape_shape, 0))
      FROM Lake_Shape
     WHERE p_lake_id IS NULL OR lake_id = p_lake_id;
END //

-- ------------------------------------------------------------------------------------------------------------
-- sp_merge_lakes: envmap's half of a water-body merge (MSSQL dbo.sp_MergeLakes merges p_from into p_to). Since group D
--   (2026-12-07) envmap is the only home of shapes, dams, waterfalls and map files, so the merge has to happen here too.
--   Lake_Shape      a type (NULL counts as a type) the survivor already has: each of the merged row's shapes of that
--                   type is united (ST_Union, geodesic on SRID 4326) into the survivor's first shape of the type (lowest
--                   id, stamp now) and deleted. Types the survivor lacks move, every shape, stamp kept. These are the rules
--                   of the former sp_MergeLakes step 6.
--   lake_dam, lake_waterfall   move, stamp now. bar_deg is kept: it is recomputed when the barriers are next loaded.
--   lake_map        a file the survivor already has (same hash) is dropped, the others move (UK_lake_map).
--   lake_doc        same rule as lake_map (UK_lake_doc).
--   lake_depth      the contours linked to p_from move (fn_lake_depth_geojson hides a contour linked to another id).
--   Re-running it finds nothing to do. Ids are compared lower-case. p_from = p_to or a NULL id is refused (45000).
--   p_result: {"shapesUnited", "shapesMoved", "dams", "waterfalls", "mapsMoved", "mapsDropped", "docsMoved",
--             "docsDropped", "depths"}.
--   Callers: the merge run's generated MySQL script (us_import), the merge_table catch-up for merges made in the
--   production editor. Tests: unit_test@EnvmapWrite.sql 8-9, 14.
-- ------------------------------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_merge_lakes //
CREATE PROCEDURE sp_merge_lakes(
    IN  p_from   CHAR(36) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_to     CHAR(36) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    OUT p_result JSON)
BEGIN
    DECLARE v_id INT DEFAULT 0;
    DECLARE v_next INT;
    DECLARE v_keep INT;
    DECLARE v_g GEOMETRY;
    DECLARE v_united INT DEFAULT 0;
    DECLARE v_moved INT DEFAULT 0;
    DECLARE v_dams INT DEFAULT 0;
    DECLARE v_falls INT DEFAULT 0;
    DECLARE v_maps INT DEFAULT 0;
    DECLARE v_dropped INT DEFAULT 0;
    DECLARE v_docs INT DEFAULT 0;
    DECLARE v_docs_dropped INT DEFAULT 0;
    DECLARE v_depths INT DEFAULT 0;
    SET p_result = NULL;
    IF p_from IS NULL OR p_to IS NULL OR LOWER(p_from) = LOWER(p_to) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'sp_merge_lakes: two different water-body ids are required';
    END IF;
    SET p_from = LOWER(p_from), p_to = LOWER(p_to);

    -- shapes of a type the survivor has, one at a time, lowest id first (the survivor's types do not change here)
    unite: LOOP
        SET v_next = NULL;
        SELECT MIN(f.Lake_Shape_id) INTO v_next
          FROM Lake_Shape f
         WHERE f.lake_id = p_from AND f.Lake_Shape_id > v_id
           AND EXISTS (SELECT 1 FROM Lake_Shape k WHERE k.lake_id = p_to
                                                    AND COALESCE(k.Lake_Shape_type, -1) = COALESCE(f.Lake_Shape_type, -1));
        IF v_next IS NULL THEN
            LEAVE unite;
        END IF;
        SET v_id = v_next;
        SELECT f.Lake_Shape_shape,
               (SELECT MIN(k.Lake_Shape_id) FROM Lake_Shape k
                 WHERE k.lake_id = p_to AND COALESCE(k.Lake_Shape_type, -1) = COALESCE(f.Lake_Shape_type, -1))
          INTO v_g, v_keep
          FROM Lake_Shape f WHERE f.Lake_Shape_id = v_id;
        UPDATE Lake_Shape SET Lake_Shape_shape = ST_Union(Lake_Shape_shape, v_g), Lake_Shape_stamp = UTC_TIMESTAMP(6)
         WHERE Lake_Shape_id = v_keep;
        DELETE FROM Lake_Shape WHERE Lake_Shape_id = v_id;
        SET v_united = v_united + 1;
    END LOOP;
    UPDATE Lake_Shape SET lake_id = p_to WHERE lake_id = p_from;
    SET v_moved = ROW_COUNT();

    UPDATE lake_dam SET lake_id = p_to, lake_dam_stamp = UTC_TIMESTAMP(6) WHERE lake_id = p_from;
    SET v_dams = ROW_COUNT();
    UPDATE lake_waterfall SET lake_id = p_to, lake_waterfall_stamp = UTC_TIMESTAMP(6) WHERE lake_id = p_from;
    SET v_falls = ROW_COUNT();

    DELETE m FROM lake_map m
      JOIN lake_map k ON k.lake_map_ownerid = p_to AND k.lake_map_hash = m.lake_map_hash
     WHERE m.lake_map_ownerid = p_from;
    SET v_dropped = ROW_COUNT();
    UPDATE lake_map SET lake_map_ownerid = p_to WHERE lake_map_ownerid = p_from;
    SET v_maps = ROW_COUNT();

    DELETE d FROM lake_doc d
      JOIN lake_doc k ON k.lake_id = p_to AND k.lake_doc_hash = d.lake_doc_hash
     WHERE d.lake_id = p_from;
    SET v_docs_dropped = ROW_COUNT();
    UPDATE lake_doc SET lake_id = p_to WHERE lake_id = p_from;
    SET v_docs = ROW_COUNT();

    UPDATE lake_depth SET lake_id = p_to WHERE lake_id = p_from;
    SET v_depths = ROW_COUNT();

    SET p_result = JSON_OBJECT('shapesUnited', v_united, 'shapesMoved', v_moved, 'dams', v_dams, 'waterfalls', v_falls,
                               'mapsMoved', v_maps, 'mapsDropped', v_dropped,
                               'docsMoved', v_docs, 'docsDropped', v_docs_dropped, 'depths', v_depths);
END //

-- ------------------------------------------------------------------------------------------------------------
-- lake_map writes (the Editor "Maps" tab, LakeMap.aspx). Since 2026-12-03 envmap is the MASTER of lake_map: the map
-- service writes it through these three procedures only (callers: efcs-backend/service/envmap, EnvmapStore; docapi
-- reaches the service). MSSQL dbo.lake_map is no longer written by the new path.
-- Results come back through OUT parameters; the service reads them as session variables
-- (CALL sp_...(..., @id, @status); SELECT @id, @status), as csnews-env does.
-- Dedup rule of MSSQL sp_add_lake_map: one row per (owner, hash), hash = SHA1(file bytes + link text). The rows copied
-- from MSSQL keep the MSSQL hash (link text as UTF-16), so a link added again here is not matched with its old copy.
-- p_status values: 'created', 'existing' (same file/link already on this water body; p_map_id = that row),
--                  'updated', 'deleted', 'not_found' (no such id on this water body), 'duplicate' (an update would
--                  make the row equal to another row of the same water body; nothing written).
-- ------------------------------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_lake_map_insert //
CREATE PROCEDURE sp_lake_map_insert(
    IN  p_owner    CHAR(36) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_pic      LONGBLOB,
    IN  p_type     INT,
    IN  p_kind     INT,
    IN  p_source   VARCHAR(255),
    IN  p_author   VARCHAR(255),
    IN  p_link     VARCHAR(256),
    IN  p_label    VARCHAR(256),
    IN  p_location VARCHAR(256),
    IN  p_lat      DOUBLE,
    IN  p_lon      DOUBLE,
    IN  p_tag      VARCHAR(256),
    IN  p_stamp    DATETIME(6),
    OUT p_map_id   INT,
    OUT p_status   VARCHAR(16))
BEGIN
    DECLARE v_hash VARBINARY(256);
    SET p_map_id = NULL, p_status = NULL;
    IF p_owner IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'sp_lake_map_insert: owner is required';
    END IF;
    SET v_hash = UNHEX(SHA1(CONCAT(COALESCE(p_pic, _binary''), CAST(COALESCE(p_link, '') AS BINARY))));

    SELECT lake_map_id INTO p_map_id FROM lake_map
     WHERE lake_map_ownerid = LOWER(p_owner) AND lake_map_hash = v_hash LIMIT 1;
    IF p_map_id IS NOT NULL THEN
        SET p_status = 'existing';
    ELSE
        INSERT INTO lake_map (lake_map_ownerid, lake_map_pic, lake_map_source, lake_map_author, lake_map_link,
                              lake_map_label, lake_map_location, lake_map_lat, lake_map_lon, lake_map_type,
                              lake_map_kind, lake_map_tag, lake_map_hash, lake_map_stamp)
        VALUES (LOWER(p_owner), COALESCE(p_pic, _binary''), COALESCE(p_source, ''), COALESCE(p_author, ''),
                COALESCE(p_link, ''), p_label, p_location, p_lat, p_lon, p_type, p_kind, p_tag, v_hash,
                COALESCE(p_stamp, UTC_TIMESTAMP(6)));
        SET p_map_id = LAST_INSERT_ID(), p_status = 'created';
    END IF;
END //

-- sp_lake_map_update: replaces the metadata of one row of the water body p_owner. p_pic NULL keeps the stored bytes;
--   otherwise the bytes are replaced. The hash is computed again from the (new or kept) bytes and the new link.
DROP PROCEDURE IF EXISTS sp_lake_map_update //
CREATE PROCEDURE sp_lake_map_update(
    IN  p_owner    CHAR(36) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_map_id   INT,
    IN  p_pic      LONGBLOB,
    IN  p_type     INT,
    IN  p_kind     INT,
    IN  p_source   VARCHAR(255),
    IN  p_author   VARCHAR(255),
    IN  p_link     VARCHAR(256),
    IN  p_label    VARCHAR(256),
    IN  p_location VARCHAR(256),
    IN  p_lat      DOUBLE,
    IN  p_lon      DOUBLE,
    IN  p_tag      VARCHAR(256),
    IN  p_stamp    DATETIME(6),
    OUT p_status   VARCHAR(16))
BEGIN
    DECLARE v_pic LONGBLOB DEFAULT NULL;
    DECLARE v_found INT DEFAULT 0;
    DECLARE v_hash VARBINARY(256);
    SET p_status = NULL;

    SELECT 1, lake_map_pic INTO v_found, v_pic FROM lake_map
     WHERE lake_map_id = p_map_id AND lake_map_ownerid = LOWER(p_owner) LIMIT 1 FOR UPDATE;
    IF v_found = 0 THEN
        SET p_status = 'not_found';
    ELSE
        SET v_pic = COALESCE(p_pic, v_pic);
        SET v_hash = UNHEX(SHA1(CONCAT(v_pic, CAST(COALESCE(p_link, '') AS BINARY))));
        IF EXISTS (SELECT 1 FROM lake_map WHERE lake_map_ownerid = LOWER(p_owner) AND lake_map_hash = v_hash
                                            AND lake_map_id <> p_map_id) THEN
            SET p_status = 'duplicate';
        ELSE
            UPDATE lake_map
               SET lake_map_pic = v_pic, lake_map_source = COALESCE(p_source, ''), lake_map_author = COALESCE(p_author, ''),
                   lake_map_link = COALESCE(p_link, ''), lake_map_label = p_label, lake_map_location = p_location,
                   lake_map_lat = p_lat, lake_map_lon = p_lon, lake_map_type = p_type, lake_map_kind = p_kind,
                   lake_map_tag = p_tag, lake_map_hash = v_hash,
                   lake_map_stamp = COALESCE(p_stamp, lake_map_stamp)
             WHERE lake_map_id = p_map_id;
            SET p_status = 'updated';
        END IF;
    END IF;
END //

-- sp_lake_map_delete: deletes one row, only when it belongs to the water body p_owner.
DROP PROCEDURE IF EXISTS sp_lake_map_delete //
CREATE PROCEDURE sp_lake_map_delete(
    IN  p_owner  CHAR(36) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_map_id INT,
    OUT p_status VARCHAR(16))
BEGIN
    DELETE FROM lake_map WHERE lake_map_id = p_map_id AND lake_map_ownerid = LOWER(p_owner);
    SET p_status = IF(ROW_COUNT() > 0, 'deleted', 'not_found');
END //

-- ------------------------------------------------------------------------------------------------------------
-- lake_doc writes (documents of a water body, 2026-12-07). The envmap service is the only caller
-- (efcs-backend/service/envmap, LakeDocumentController; docapi reaches the service). Results come back through OUT
-- parameters, read as session variables like the lake_map procedures.
-- Dedup rule: one row per (lake_id, hash), hash = SHA1(file bytes).
-- p_status values: 'created', 'existing' (the same bytes are already a document of this water body; p_doc_id = that
--                  row, nothing written), 'deleted', 'not_found' (no such id on this water body).
-- ------------------------------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_lake_doc_insert //
CREATE PROCEDURE sp_lake_doc_insert(
    IN  p_lake     CHAR(36) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_file     LONGBLOB,
    IN  p_name     VARCHAR(255),
    IN  p_title    VARCHAR(255),
    IN  p_source   VARCHAR(255),
    IN  p_author   VARCHAR(255),
    IN  p_stamp    DATETIME(6),
    OUT p_doc_id   INT,
    OUT p_status   VARCHAR(16))
BEGIN
    DECLARE v_hash BINARY(20);
    SET p_doc_id = NULL, p_status = NULL;
    IF p_lake IS NULL OR p_file IS NULL OR LENGTH(p_file) = 0 OR NULLIF(TRIM(p_name), '') IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'sp_lake_doc_insert: water body, file bytes and file name are required';
    END IF;
    SET v_hash = UNHEX(SHA1(p_file));

    SELECT lake_doc_id INTO p_doc_id FROM lake_doc
     WHERE lake_id = LOWER(p_lake) AND lake_doc_hash = v_hash LIMIT 1;
    IF p_doc_id IS NOT NULL THEN
        SET p_status = 'existing';
    ELSE
        INSERT INTO lake_doc (lake_id, lake_doc_file, lake_doc_size, lake_doc_name, lake_doc_title, lake_doc_source,
                              lake_doc_author, lake_doc_hash, lake_doc_stamp)
        VALUES (LOWER(p_lake), p_file, LENGTH(p_file), TRIM(p_name), p_title, p_source, p_author, v_hash,
                COALESCE(p_stamp, UTC_TIMESTAMP(6)));
        SET p_doc_id = LAST_INSERT_ID(), p_status = 'created';
    END IF;
END //

-- sp_lake_doc_delete: deletes one document, only when it belongs to the water body p_lake.
DROP PROCEDURE IF EXISTS sp_lake_doc_delete //
CREATE PROCEDURE sp_lake_doc_delete(
    IN  p_lake   CHAR(36) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_doc_id INT,
    OUT p_status VARCHAR(16))
BEGIN
    DELETE FROM lake_doc WHERE lake_doc_id = p_doc_id AND lake_id = LOWER(p_lake);
    SET p_status = IF(ROW_COUNT() > 0, 'deleted', 'not_found');
END //

-- ------------------------------------------------------------------------------------------------------------
-- sp_regulation_zone_insert: adds the shape of one regulation zone. country / state are stored upper case, name and
-- source trimmed ('' = NULL). p_status: 'created' (p_zone_id = new id), 'duplicate' (the zone of this country and
-- state is already stored: p_zone_id = its id, nothing written) or 'invalid_shape' (p_zone_id NULL).
-- Caller: envmap service MySqlEnvmapStore.InsertRegulationZoneAsync (RegulationZoneController.CreateZone).
-- ------------------------------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_regulation_zone_insert //
CREATE PROCEDURE sp_regulation_zone_insert(
    IN  p_country   CHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_state     VARCHAR(3) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_zone      INT,
    IN  p_name      VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_source    VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_geojson   LONGTEXT,
    OUT p_zone_id   INT,
    OUT p_status    VARCHAR(16))
BEGIN
    DECLARE v_shape GEOMETRY DEFAULT NULL;
    SET p_zone_id = NULL, p_status = NULL;
    IF NULLIF(TRIM(p_country), '') IS NULL OR NULLIF(TRIM(p_state), '') IS NULL OR p_zone IS NULL
       OR p_geojson IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'sp_regulation_zone_insert: country, state, zone and shape are required';
    END IF;

    SELECT regulation_zone_id INTO p_zone_id FROM regulation_zone
     WHERE regulation_zone_country = UPPER(TRIM(p_country)) AND regulation_zone_state = UPPER(TRIM(p_state))
       AND regulation_zone_zone = p_zone
     LIMIT 1;
    IF p_zone_id IS NOT NULL THEN
        SET p_status = 'duplicate';
    ELSE
        SET v_shape = fn_regulation_zone_shape(p_geojson);
        IF v_shape IS NULL THEN
            SET p_status = 'invalid_shape';
        ELSE
            INSERT INTO regulation_zone (regulation_zone_country, regulation_zone_state, regulation_zone_zone,
                                         regulation_zone_name, regulation_zone_source, regulation_zone_shape)
            VALUES (UPPER(TRIM(p_country)), UPPER(TRIM(p_state)), p_zone, NULLIF(TRIM(p_name), ''),
                    NULLIF(TRIM(p_source), ''), v_shape);
            SET p_zone_id = LAST_INSERT_ID(), p_status = 'created';
        END IF;
    END IF;
END //

-- ------------------------------------------------------------------------------------------------------------
-- sp_regulation_zone_update: changes one regulation zone. A NULL argument keeps the stored value; for name and source
-- '' clears it. A new shape replaces the stored one and sets the stamp to now. p_status: 'updated', 'not_found',
-- 'duplicate' (the new country / state / zone is another row's) or 'invalid_shape'; nothing is written unless
-- 'updated'. Caller: envmap service MySqlEnvmapStore.UpdateRegulationZoneAsync (RegulationZoneController.UpdateZone).
-- ------------------------------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_regulation_zone_update //
CREATE PROCEDURE sp_regulation_zone_update(
    IN  p_zone_id   INT,
    IN  p_country   CHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_state     VARCHAR(3) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_zone      INT,
    IN  p_name      VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_source    VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_geojson   LONGTEXT,
    OUT p_status    VARCHAR(16))
proc_body: BEGIN
    DECLARE v_country CHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_state VARCHAR(3) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_zone INT;
    DECLARE v_shape GEOMETRY DEFAULT NULL;
    SET p_status = NULL;

    SELECT regulation_zone_country, regulation_zone_state, regulation_zone_zone INTO v_country, v_state, v_zone
      FROM regulation_zone WHERE regulation_zone_id = p_zone_id;
    IF v_country IS NULL THEN
        SET p_status = 'not_found';
        LEAVE proc_body;
    END IF;
    SET v_country = COALESCE(UPPER(NULLIF(TRIM(p_country), '')), v_country),
        v_state = COALESCE(UPPER(NULLIF(TRIM(p_state), '')), v_state),
        v_zone = COALESCE(p_zone, v_zone);
    IF EXISTS (SELECT 1 FROM regulation_zone
                WHERE regulation_zone_country = v_country AND regulation_zone_state = v_state
                  AND regulation_zone_zone = v_zone AND regulation_zone_id <> p_zone_id) THEN
        SET p_status = 'duplicate';
        LEAVE proc_body;
    END IF;
    IF p_geojson IS NOT NULL THEN
        SET v_shape = fn_regulation_zone_shape(p_geojson);
        IF v_shape IS NULL THEN
            SET p_status = 'invalid_shape';
            LEAVE proc_body;
        END IF;
    END IF;

    UPDATE regulation_zone
       SET regulation_zone_country = v_country,
           regulation_zone_state = v_state,
           regulation_zone_zone = v_zone,
           regulation_zone_name = IF(p_name IS NULL, regulation_zone_name, NULLIF(TRIM(p_name), '')),
           regulation_zone_source = IF(p_source IS NULL, regulation_zone_source, NULLIF(TRIM(p_source), '')),
           regulation_zone_shape = COALESCE(v_shape, regulation_zone_shape),
           regulation_zone_stamp = IF(v_shape IS NULL, regulation_zone_stamp, UTC_TIMESTAMP(6))
     WHERE regulation_zone_id = p_zone_id;
    SET p_status = 'updated';
END //

-- ------------------------------------------------------------------------------------------------------------
-- sp_regulation_zone_delete: deletes one regulation zone. p_status: 'deleted' or 'not_found'.
-- Caller: envmap service MySqlEnvmapStore.DeleteRegulationZoneAsync (RegulationZoneController.DeleteZone).
-- ------------------------------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_regulation_zone_delete //
CREATE PROCEDURE sp_regulation_zone_delete(
    IN  p_zone_id INT,
    OUT p_status  VARCHAR(16))
BEGIN
    DELETE FROM regulation_zone WHERE regulation_zone_id = p_zone_id;
    SET p_status = IF(ROW_COUNT() > 0, 'deleted', 'not_found');
END //

-- ------------------------------------------------------------------------------------------------------------
-- sp_map_zone_insert: adds the shape of one administrative area. p_status: 'created' (p_zone_id = new id),
-- 'duplicate' (the same level / country / state / region / county / municipality is stored: p_zone_id = its id, nothing
-- written), 'invalid_level' (unknown level, or names that do not fit it) or 'invalid_shape' (p_zone_id NULL).
-- Caller: envmap service MySqlEnvmapStore.InsertMapZoneAsync (MapZoneController.CreateZone).
-- ------------------------------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_map_zone_insert //
CREATE PROCEDURE sp_map_zone_insert(
    IN  p_level        VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_country      CHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_state        VARCHAR(3) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_region       VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_county       VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_municipality VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_code         VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_name         VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_source       VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_geojson      LONGTEXT,
    OUT p_zone_id      INT,
    OUT p_status       VARCHAR(16))
proc_body: BEGIN
    DECLARE v_level VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT LOWER(TRIM(p_level));
    DECLARE v_country CHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT UPPER(NULLIF(TRIM(p_country), ''));
    DECLARE v_state VARCHAR(3) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT UPPER(NULLIF(TRIM(p_state), ''));
    DECLARE v_region VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULLIF(TRIM(p_region), '');
    DECLARE v_county VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULLIF(TRIM(p_county), '');
    DECLARE v_muni VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULLIF(TRIM(p_municipality), '');
    DECLARE v_shape GEOMETRY DEFAULT NULL;
    SET p_zone_id = NULL, p_status = NULL;
    IF v_country IS NULL OR p_geojson IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'sp_map_zone_insert: level, country and shape are required';
    END IF;
    IF NOT ((v_level = 'country' AND v_state IS NULL AND v_region IS NULL AND v_county IS NULL AND v_muni IS NULL)
         OR (v_level = 'state' AND v_state IS NOT NULL AND v_region IS NULL AND v_county IS NULL AND v_muni IS NULL)
         OR (v_level = 'region' AND v_state IS NOT NULL AND v_region IS NOT NULL AND v_county IS NULL
             AND v_muni IS NULL)
         OR (v_level = 'county' AND v_state IS NOT NULL AND v_region IS NULL AND v_county IS NOT NULL
             AND v_muni IS NULL)
         OR (v_level = 'municipality' AND v_state IS NOT NULL AND v_region IS NULL AND v_muni IS NOT NULL)) OR v_level IS NULL THEN
        SET p_status = 'invalid_level';
        LEAVE proc_body;
    END IF;

    SELECT map_zone_id INTO p_zone_id FROM map_zone
     WHERE map_zone_key = CONCAT_WS('|', v_level, v_country, COALESCE(v_state, ''), COALESCE(v_region, ''),
                                    COALESCE(v_county, ''), COALESCE(v_muni, ''))
     LIMIT 1;
    IF p_zone_id IS NOT NULL THEN
        SET p_status = 'duplicate';
        LEAVE proc_body;
    END IF;
    SET v_shape = fn_regulation_zone_shape(p_geojson);
    IF v_shape IS NULL THEN
        SET p_status = 'invalid_shape';
        LEAVE proc_body;
    END IF;
    INSERT INTO map_zone (map_zone_level, map_zone_country, map_zone_state, map_zone_region, map_zone_county,
                          map_zone_municipality, map_zone_code, map_zone_name, map_zone_source, map_zone_shape)
    VALUES (v_level, v_country, v_state, v_region, v_county, v_muni, NULLIF(TRIM(p_code), ''), NULLIF(TRIM(p_name), ''),
            NULLIF(TRIM(p_source), ''), v_shape);
    SET p_zone_id = LAST_INSERT_ID(), p_status = 'created';
END //

-- ------------------------------------------------------------------------------------------------------------
-- sp_map_zone_update: changes one administrative area. A NULL argument keeps the stored value; for state, region,
-- county, municipality, code, name and source '' clears it (so a level change can drop a name). A new shape replaces the
-- stored one and sets the stamp to now. p_status: 'updated', 'not_found', 'duplicate' (the new key is another row's),
-- 'invalid_level' or 'invalid_shape'; nothing is written unless 'updated'.
-- Caller: envmap service MySqlEnvmapStore.UpdateMapZoneAsync (MapZoneController.UpdateZone).
-- ------------------------------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_map_zone_update //
CREATE PROCEDURE sp_map_zone_update(
    IN  p_zone_id      INT,
    IN  p_level        VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_country      CHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_state        VARCHAR(3) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_region       VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_county       VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_municipality VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_code         VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_name         VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_source       VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
    IN  p_geojson      LONGTEXT,
    OUT p_status       VARCHAR(16))
proc_body: BEGIN
    DECLARE v_found INT DEFAULT 0;
    DECLARE v_level VARCHAR(12) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_country CHAR(2) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_state VARCHAR(3) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_region VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_county VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_muni VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
    DECLARE v_shape GEOMETRY DEFAULT NULL;
    SET p_status = NULL;

    SELECT 1, map_zone_level, map_zone_country, map_zone_state, map_zone_region, map_zone_county, map_zone_municipality
      INTO v_found, v_level, v_country, v_state, v_region, v_county, v_muni
      FROM map_zone WHERE map_zone_id = p_zone_id;
    IF v_found = 0 THEN
        SET p_status = 'not_found';
        LEAVE proc_body;
    END IF;
    SET v_level = COALESCE(LOWER(NULLIF(TRIM(p_level), '')), v_level),
        v_country = COALESCE(UPPER(NULLIF(TRIM(p_country), '')), v_country),
        v_state = IF(p_state IS NULL, v_state, UPPER(NULLIF(TRIM(p_state), ''))),
        v_region = IF(p_region IS NULL, v_region, NULLIF(TRIM(p_region), '')),
        v_county = IF(p_county IS NULL, v_county, NULLIF(TRIM(p_county), '')),
        v_muni = IF(p_municipality IS NULL, v_muni, NULLIF(TRIM(p_municipality), ''));
    IF NOT ((v_level = 'country' AND v_state IS NULL AND v_region IS NULL AND v_county IS NULL AND v_muni IS NULL)
         OR (v_level = 'state' AND v_state IS NOT NULL AND v_region IS NULL AND v_county IS NULL AND v_muni IS NULL)
         OR (v_level = 'region' AND v_state IS NOT NULL AND v_region IS NOT NULL AND v_county IS NULL
             AND v_muni IS NULL)
         OR (v_level = 'county' AND v_state IS NOT NULL AND v_region IS NULL AND v_county IS NOT NULL
             AND v_muni IS NULL)
         OR (v_level = 'municipality' AND v_state IS NOT NULL AND v_region IS NULL AND v_muni IS NOT NULL)) THEN
        SET p_status = 'invalid_level';
        LEAVE proc_body;
    END IF;
    IF EXISTS (SELECT 1 FROM map_zone
                WHERE map_zone_key = CONCAT_WS('|', v_level, v_country, COALESCE(v_state, ''),
                                               COALESCE(v_region, ''), COALESCE(v_county, ''), COALESCE(v_muni, ''))
                  AND map_zone_id <> p_zone_id) THEN
        SET p_status = 'duplicate';
        LEAVE proc_body;
    END IF;
    IF p_geojson IS NOT NULL THEN
        SET v_shape = fn_regulation_zone_shape(p_geojson);
        IF v_shape IS NULL THEN
            SET p_status = 'invalid_shape';
            LEAVE proc_body;
        END IF;
    END IF;

    UPDATE map_zone
       SET map_zone_level = v_level,
           map_zone_country = v_country,
           map_zone_state = v_state,
           map_zone_region = v_region,
           map_zone_county = v_county,
           map_zone_municipality = v_muni,
           map_zone_code = IF(p_code IS NULL, map_zone_code, NULLIF(TRIM(p_code), '')),
           map_zone_name = IF(p_name IS NULL, map_zone_name, NULLIF(TRIM(p_name), '')),
           map_zone_source = IF(p_source IS NULL, map_zone_source, NULLIF(TRIM(p_source), '')),
           map_zone_shape = COALESCE(v_shape, map_zone_shape),
           map_zone_stamp = IF(v_shape IS NULL, map_zone_stamp, UTC_TIMESTAMP(6))
     WHERE map_zone_id = p_zone_id;
    SET p_status = 'updated';
END //

-- ------------------------------------------------------------------------------------------------------------
-- sp_map_zone_delete: deletes one administrative area. p_status: 'deleted' or 'not_found'.
-- Caller: envmap service MySqlEnvmapStore.DeleteMapZoneAsync (MapZoneController.DeleteZone).
-- ------------------------------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_map_zone_delete //
CREATE PROCEDURE sp_map_zone_delete(
    IN  p_zone_id INT,
    OUT p_status  VARCHAR(16))
BEGIN
    DELETE FROM map_zone WHERE map_zone_id = p_zone_id;
    SET p_status = IF(ROW_COUNT() > 0, 'deleted', 'not_found');
END //

DELIMITER ;
