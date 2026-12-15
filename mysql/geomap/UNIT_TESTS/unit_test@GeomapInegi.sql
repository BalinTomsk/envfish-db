-- MySQL geomap unit tests: INEGI Red Hidrográfica 1:50 000 ed. 2.0 tables inegi_* (Mexico; script01_createTable.sql, 2026-12-15).
-- One PROCEDURE per test, own handler, own transaction, ROLLBACK.
SET NAMES utf8mb4;

DELIMITER //

-- ----------------------------------------------------------------
-- TEST 1: every inegi_* table is in the general tablespace `geomap`
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_01 //
CREATE PROCEDURE test_01()
BEGIN
    DECLARE v_n INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION SELECT 'TEST 1 FAIL: unexpected SQL error' AS message;
    SELECT COUNT(*) INTO v_n FROM information_schema.innodb_tables t
      JOIN information_schema.innodb_tablespaces s ON s.space = t.space
     WHERE s.name = 'geomap'
       AND LOWER(t.name) IN (LOWER(CONCAT(DATABASE(), '/inegi_subbasin')), LOWER(CONCAT(DATABASE(), '/inegi_flowline')),
                             LOWER(CONCAT(DATABASE(), '/inegi_drain_point')), LOWER(CONCAT(DATABASE(), '/inegi_waterbody')),
                             LOWER(CONCAT(DATABASE(), '/inegi_place_name')));
    SELECT IF(v_n = 5, 'TEST 1 PASS: all 5 inegi tables are in tablespace geomap',
                       'TEST 1 FAIL: an inegi table is missing or outside geomap') AS message;
END //

-- ----------------------------------------------------------------
-- TEST 2: flow lines connect end point -> start point; the next line downstream is found by its start point
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_02 //
CREATE PROCEDURE test_02()
BEGIN
    DECLARE v_dn BIGINT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 2 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO inegi_flowline (id, cve_subc, stream_order, inegi_flowline_shape) VALUES
      (14033337, 'RH32Ba', 1, ST_GeomFromText('LINESTRING(-89.70 20.50, -89.65 20.55)', 4326, 'axis-order=long-lat')),
      (14033338, 'RH32Ba', 2, ST_GeomFromText('LINESTRING(-89.65 20.55, -89.60 20.60)', 4326, 'axis-order=long-lat'));
    SELECT d.id INTO v_dn FROM inegi_flowline u JOIN inegi_flowline d
        ON ST_Equals(d.inegi_flowline_start, ST_EndPoint(u.inegi_flowline_shape))
     WHERE u.id = 14033337;
    SELECT IF(v_dn = 14033338, 'TEST 2 PASS: end point of a line finds the line downstream',
                               'TEST 2 FAIL: downstream walk by end point wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 3: one water body cut by two sub-basins is kept once per sub-basin (PK cve_subc + idbd)
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_03 //
CREATE PROCEDURE test_03()
BEGIN
    DECLARE v_n INT;
    DECLARE v_dup INT DEFAULT 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 3 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO inegi_waterbody (cve_subc, idbd, fc, condicion, inegi_waterbody_shape) VALUES
      ('RH32Aa', 73717, 6292, 'CUERPO DE AGUA PERENNE',
       ST_GeomFromText('POLYGON((-89.7 20.5, -89.6 20.5, -89.6 20.6, -89.7 20.5))', 4326, 'axis-order=long-lat')),
      ('RH32Ba', 73717, 6292, 'CUERPO DE AGUA PERENNE',
       ST_GeomFromText('POLYGON((-89.6 20.5, -89.5 20.5, -89.5 20.6, -89.6 20.5))', 4326, 'axis-order=long-lat'));
    BEGIN
        DECLARE CONTINUE HANDLER FOR 1062 SET v_dup = 1;
        INSERT INTO inegi_waterbody (cve_subc, idbd, inegi_waterbody_shape) VALUES
          ('RH32Ba', 73717, ST_GeomFromText('POLYGON((-89.6 20.5, -89.5 20.5, -89.5 20.6, -89.6 20.5))', 4326, 'axis-order=long-lat'));
    END;
    SELECT COUNT(*) INTO v_n FROM inegi_waterbody WHERE idbd = 73717;
    SELECT IF(v_n = 2 AND v_dup = 1, 'TEST 3 PASS: same idbd kept per sub-basin, repeat refused',
                                     'TEST 3 FAIL: inegi_waterbody key wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 4: a drainage point groups its flow lines by (cve_subc, id_drena)
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_04 //
CREATE PROCEDURE test_04()
BEGIN
    DECLARE v_n INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 4 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO inegi_drain_point (cve_subc, id_drena, id, condicion, num_lines, inegi_drain_point_shape)
    VALUES ('RH32Ba', 354, 41289, 'SUELOS PERMEABLES', 2, ST_GeomFromText('POINT(-89.60 20.60)', 4326, 'axis-order=long-lat'));
    INSERT INTO inegi_flowline (id, cve_subc, id_drena, inegi_flowline_shape) VALUES
      (91, 'RH32Ba', 354, ST_GeomFromText('LINESTRING(-89.70 20.50, -89.65 20.55)', 4326, 'axis-order=long-lat')),
      (92, 'RH32Ba', 354, ST_GeomFromText('LINESTRING(-89.65 20.55, -89.60 20.60)', 4326, 'axis-order=long-lat')),
      (93, 'RH32Aa', 354, ST_GeomFromText('LINESTRING(-89.90 20.50, -89.85 20.55)', 4326, 'axis-order=long-lat'));
    SELECT COUNT(*) INTO v_n FROM inegi_drain_point p
      JOIN inegi_flowline f ON f.cve_subc = p.cve_subc AND f.id_drena = p.id_drena
     WHERE p.cve_subc = 'RH32Ba' AND p.id_drena = 354;
    SELECT IF(v_n = 2, 'TEST 4 PASS: drainage point finds its 2 lines, not the other subbasin',
                       'TEST 4 FAIL: drain point to flowline join wrong') AS message;
    ROLLBACK;
END //

-- ----------------------------------------------------------------
-- TEST 5: a place name keeps its accents and finds the sub-basin it lies in
-- ----------------------------------------------------------------
DROP PROCEDURE IF EXISTS test_05 //
CREATE PROCEDURE test_05()
BEGIN
    DECLARE v_sub VARCHAR(7);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; SELECT 'TEST 5 FAIL: unexpected SQL error' AS message; END;
    START TRANSACTION;
    INSERT INTO inegi_subbasin (cve_subc, cve_rh, rh_name, subbasin_name, inegi_subbasin_shape)
    VALUES ('RH32Ba', 'RH32', 'YUCATÁN NORTE (YUCATÁN)', 'Mérida',
            ST_GeomFromText('POLYGON((-90.5 19.7, -87.5 19.7, -87.5 21.6, -90.5 21.6, -90.5 19.7))', 4326, 'axis-order=long-lat'));
    INSERT INTO inegi_place_name (identifica, cve_subc, termino, nombre, nom_mun, inegi_place_name_shape)
    VALUES ('790999', 'RH32Ba', 'CENOTE', 'X''KEKÉN', 'CALKINÍ', ST_GeomFromText('POINT(-89.9 20.4)', 4326, 'axis-order=long-lat'));
    SELECT s.cve_subc INTO v_sub FROM inegi_place_name p
      JOIN inegi_subbasin s ON ST_Contains(s.inegi_subbasin_shape, p.inegi_place_name_shape)
     WHERE p.identifica = '790999' AND p.nombre = 'X''KEKÉN' AND p.nom_mun = 'CALKINÍ';
    SELECT IF(v_sub = 'RH32Ba', 'TEST 5 PASS: accented name kept, point falls in its sub-basin',
                                'TEST 5 FAIL: place name text or sub-basin lookup wrong') AS message;
    ROLLBACK;
END //

DELIMITER ;

CALL test_01();
CALL test_02();
CALL test_03();
CALL test_04();
CALL test_05();

DROP PROCEDURE IF EXISTS test_01;
DROP PROCEDURE IF EXISTS test_02;
DROP PROCEDURE IF EXISTS test_03;
DROP PROCEDURE IF EXISTS test_04;
DROP PROCEDURE IF EXISTS test_05;
