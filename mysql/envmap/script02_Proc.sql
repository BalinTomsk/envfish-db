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
--   (NULL). Caller: load/load_envmap.sh after a bulk load into an empty database, by hand if the cache is ever found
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

DELIMITER ;
