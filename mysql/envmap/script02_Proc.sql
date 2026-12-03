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

DELIMITER ;
