-- Stored procedures for the `news` table (mysql/script01_createTable.sql).
-- Called by FishTracker.MySqlNewsHelper (fishfind-frontend/aspnet/Models/MySqlNewsHelper.cs)
-- for News.aspx - see envfish-db/CLAUDE.md "Important": app code must never hit a table
-- directly, only via a view/function/procedure.
-- Idempotent (DROP PROCEDURE IF EXISTS + CREATE), mirroring the mssql/ convention.

DELIMITER //

-- Paginated news list for the "More news" grid. Deliberately excludes the photo BLOB
-- columns - gvNews never displays them, see News.aspx's GridView markup.
DROP PROCEDURE IF EXISTS sp_news_list_for_grid //
CREATE PROCEDURE sp_news_list_for_grid(
    IN p_country VARCHAR(2) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_search VARCHAR(255) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_offset INT,
    IN p_page_size INT
)
BEGIN
    DECLARE v_offset INT DEFAULT IF(p_offset < 0, 0, p_offset);
    DECLARE v_page_size INT DEFAULT IF(p_page_size < 1, 1, IF(p_page_size > 500, 500, p_page_size));
    DECLARE v_like VARCHAR(257) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT CONCAT('%', p_search, '%');

    SELECT news_id, news_title AS title, news_source AS source, stamp
    FROM news
    WHERE news_publish = 1
      AND (p_country IS NULL OR country = p_country OR country IS NULL)
      AND (p_search IS NULL
           OR news_title LIKE v_like
           OR news_paragraph0 LIKE v_like
           OR news_paragraph1 LIKE v_like
           OR news_paragraph2 LIKE v_like)
    ORDER BY stamp DESC, news_id DESC
    LIMIT v_offset, v_page_size;
END //

-- Existence-only lookup for the initial lead article: the newest published article that
-- has a photo, without transferring the photo bytes just to check they exist. Kept as the
-- same two-step shape as the original C# workaround (candidate ids ordered by stamp with
-- no reference to news_photo0, then a per-row point lookup) because combining an ORDER BY
-- with a news_photo0 reference in one query has been observed to abort the connection on
-- this server - see MySqlNewsHelper.cs's GetLatestNewsIdWithPhoto comment for the history.
DROP PROCEDURE IF EXISTS sp_news_latest_id_with_photo //
CREATE PROCEDURE sp_news_latest_id_with_photo(
    IN p_country VARCHAR(2) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_candidate_limit INT
)
BEGIN
    DECLARE v_limit INT DEFAULT IF(p_candidate_limit < 1, 1, IF(p_candidate_limit > 200, 200, p_candidate_limit));
    DECLARE v_done INT DEFAULT 0;
    DECLARE v_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_has_photo TINYINT(1);
    DECLARE v_result CHAR(36) DEFAULT NULL;
    DECLARE cur CURSOR FOR
        SELECT news_id FROM news
        WHERE news_publish = 1
          AND (p_country IS NULL OR country = p_country OR country IS NULL)
        ORDER BY news_stamp DESC
        LIMIT v_limit;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

    OPEN cur;
    read_loop: LOOP
        FETCH cur INTO v_id;
        IF v_done THEN
            LEAVE read_loop;
        END IF;

        SELECT (news_photo0 IS NOT NULL) INTO v_has_photo FROM news WHERE news_id = v_id;
        IF v_has_photo THEN
            SET v_result = v_id;
            LEAVE read_loop;
        END IF;
    END LOOP;
    CLOSE cur;

    SELECT v_result AS news_id;
END //

-- Single news article's display fields, including its lead photo (news_photo0 only -
-- News.aspx never displays news_photo1/news_photo2).
DROP PROCEDURE IF EXISTS sp_news_get_by_id //
CREATE PROCEDURE sp_news_get_by_id(
    IN p_news_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    SELECT news_id, news_title, news_author, news_author_link,
           news_source, news_source_link, news_stamp,
           news_paragraph0, news_paragraph1,
           news_photo0, news_photo_author0,
           country, fish1_id, fish2_id, fish3_id
    FROM news
    WHERE news_id = p_news_id AND news_publish = 1
    LIMIT 1;
END //

-- Total count of published news articles matching the grid's filters, for pagination.
DROP PROCEDURE IF EXISTS sp_news_count //
CREATE PROCEDURE sp_news_count(
    IN p_country VARCHAR(2) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_search VARCHAR(255) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_like VARCHAR(257) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT CONCAT('%', p_search, '%');

    SELECT COUNT(*) AS total
    FROM news
    WHERE news_publish = 1
      AND (p_country IS NULL OR country = p_country OR country IS NULL)
      AND (p_search IS NULL
           OR news_title LIKE v_like
           OR news_paragraph0 LIKE v_like
           OR news_paragraph1 LIKE v_like
           OR news_paragraph2 LIKE v_like);
END //

-- ============================================================================================
-- docapi's news endpoints (com.fishfind.docapi.repo.MySqlNewsDocumentRepository /
-- MySqlNewsQueryRepository / MySqlNewsWriteRepository, "jdbc" profile). EVERY one of them is
-- answered here: the reads GET /api/v1/news/{id}, /news/list, /news/default, /news/search and
-- /news/export/{id} (2026-09-17), and since docapi 1.16.0 (2026-09-18) the writes too --
-- POST /api/v1/news, PUT /api/v1/news/{id} and POST /news/import, via sp_news_doc_insert /
-- sp_news_doc_update at the end of this file. docapi no longer holds any code that can reach
-- SQL Server's dbo.news. fish1_id/fish2_id/fish3_id/lake_id are echoed as raw GUID strings
-- (unresolved) throughout, because this single-table database has no `lake`/`fish` tables to
-- resolve lake_name / fish names against. All three return one JSON string per row (JSON_OBJECT), the same
-- convention as the SQL Server fn_news_doc / fn_default_news_json functions, so the Java layer
-- (which just parses whatever comes back) needs no per-backend special-casing. fish1_id/fish2_id/
-- fish3_id/lake_id are echoed as raw GUID strings (unresolved) for the same single-table-DB reason.
-- ============================================================================================

-- The unparameterized parts of these three procedures live in views (mysql/script01_createView.sql:
-- v_news_list_rows, the v_news_default_* chain) so mysql/UNIT_TESTS/unit_test@NewsMySQL.sql can
-- assert on the SAME query the procedures run using plain SQL -- MySQL has no way to capture a
-- stored procedure's result set from calling SQL (INSERT INTO t CALL proc() is a syntax error, and
-- there is no cursor-over-CALL support), so a result-set-returning procedure is otherwise
-- untestable via a PASS/FAIL SELECT. **A view cannot reference a session variable** (ERROR 1351),
-- so the genuinely parameterized logic -- sp_news_doc_get's id lookup and sp_news_list_json's
-- per-country CA padding -- necessarily stays inline below. See script01_createView.sql's header.

-- sp_news_doc_get : one published article as a JSON document, addressed by news_id.
-- Mirrors dbo.fn_news_doc's shape (mssql/script02_Funct.sql) minus lake_name/fishes (no lake/fish
-- tables here). NULL/absent 'doc' column ⇒ the caller (MySqlNewsDocumentRepository) reports 404,
-- same contract as fn_news_doc. Only PUBLISHED news is returned -- a public endpoint must never
-- leak a draft. Single-row lookup by primary key, so reading news_photo0 here is safe (see the
-- at-scale warning on sp_news_list_json below).
DROP PROCEDURE IF EXISTS sp_news_doc_get //
CREATE PROCEDURE sp_news_doc_get(
    IN p_news_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    SELECT JSON_OBJECT(
        'news_id', news_id,
        'date', DATE_FORMAT(news_stamp, '%Y-%m-%d'),
        'country', country,
        'flag', IF(country IS NULL OR country = '', 'empty.gif', CONCAT(country, '.png')),
        'title', news_title,
        'author', news_author,
        'author_link', news_author_link,
        'source', news_source,
        'source_link', news_source_link,
        'video_link', news_video_link,
        'credit', news_photo_author0,
        'photo_alt', news_photo_alt0,
        'paragraph0', news_paragraph0,
        'paragraph1', news_paragraph1,
        'paragraph2', news_paragraph2,
        'lake_id', lake_id,
        'fish1_id', fish1_id,
        'fish2_id', fish2_id,
        'fish3_id', fish3_id,
        'photo', IF(LENGTH(news_photo0) > 100, TO_BASE64(news_photo0), NULL)
    ) AS doc
    FROM news
    WHERE news_id = p_news_id AND news_publish = 1
    LIMIT 1;
END //

-- sp_news_doc_export : one article as the interchange document behind the admin "Save JSON" export
-- (News.aspx) and "Import from JSON" (Editor/AddNews.aspx). A field-for-field port of SQL Server's
-- dbo.fn_news_json (mssql/script02_Funct.sql) -- the same 24 keys under the same camelCase names,
-- every one of them always present, null included: FOR JSON's INCLUDE_NULL_VALUES and JSON_OBJECT
-- already agree on that, so no NULL handling is needed to match. An unknown id returns no row at
-- all, which MySqlNewsQueryRepository maps to the same 404 fn_news_json's NULL scalar produced.
--
-- DELIBERATELY NOT FILTERED BY news_publish, unlike sp_news_doc_get above. fn_news_json has no such
-- filter and this is an admin-only round trip: a draft must be exportable, or the export cannot
-- reproduce the one state AddNews.aspx leaves a row in before Submit. Every other read in this file
-- is a public endpoint and must never leak a draft; this one is not reachable without the portal's
-- admin gate plus the gateway's day-key (cproxy 0.15.0 lists /news/export in CPROXY_DAYKEY_PATHS).
--
-- TO_BASE64 IS WRAPPED IN REPLACE FOR A REASON: MySQL's TO_BASE64 breaks its output with a newline
-- every 76 characters, while SQL Server's FOR JSON emits varbinary as one unbroken base64 run
-- (confirmed on mysql:8.0 2026-09-17 -- a 120-byte blob came back 162 chars with the first newline
-- at position 77, and 160 chars once stripped). Both consumers tolerate the whitespace -- .NET's
-- Convert.FromBase64String skips it and a JSON string escapes it harmlessly as \n -- but the whole
-- point of this procedure is to be indistinguishable from fn_news_json on the wire, and an extra
-- 1.3% on the largest document this database serves is worth nothing. sp_news_doc_get's bare
-- TO_BASE64 is NOT a precedent to copy here: its 'photo' is read only by .NET and is never compared
-- against a SQL Server document.
--
-- KEY ORDER DIFFERS FROM fn_news_json AND CANNOT BE MADE TO MATCH: MySQL stores a JSON object's
-- keys sorted by length then bytes, so 'date' leads and 'photoAuthor2' trails no matter how they
-- are written below. They are nevertheless written in fn_news_json's declared order, because that
-- is the order to diff against when checking this port. Nothing reads the document positionally --
-- AddNews.aspx's importer pulls every field by name (JStr(d, "authorLink") and friends) -- so this
-- is cosmetic in the downloaded .json file and nowhere else.
--
-- Single-row lookup by primary key, so reading all THREE LONGBLOB photo columns here is safe: that
-- is the one access pattern the live Winhost host does not hang on (see sp_news_list_json's warning
-- below for what happens otherwise). This is the only query in this file that touches news_photo1
-- or news_photo2; never widen it past `WHERE news_id = ? LIMIT 1`. The document it assembles is the
-- largest single response this database serves -- three base64 photos inside one JSON value -- so
-- its ceiling is the server's max_allowed_packet, not anything this procedure controls.
DROP PROCEDURE IF EXISTS sp_news_doc_export //
CREATE PROCEDURE sp_news_doc_export(
    IN p_news_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    SELECT JSON_OBJECT(
        'title',        news_title,
        'author',       news_author,
        'authorLink',   news_author_link,
        'source',       news_source,
        'sourceLink',   news_source_link,
        'videoLink',    news_video_link,
        'paragraph0',   news_paragraph0,
        'paragraph1',   news_paragraph1,
        'paragraph2',   news_paragraph2,
        'country',      country,
        'date',         DATE_FORMAT(news_stamp, '%Y-%m-%d'),
        'lakeId',       lake_id,
        'fish1Id',      fish1_id,
        'fish2Id',      fish2_id,
        'fish3Id',      fish3_id,
        'photo0',       REPLACE(TO_BASE64(news_photo0), '\n', ''),
        'photoAuthor0', news_photo_author0,
        'photoAlt0',    news_photo_alt0,
        'photo1',       REPLACE(TO_BASE64(news_photo1), '\n', ''),
        'photoAuthor1', news_photo_author1,
        'photoAlt1',    news_photo_alt1,
        'photo2',       REPLACE(TO_BASE64(news_photo2), '\n', ''),
        'photoAuthor2', news_photo_author2,
        'photoAlt2',    news_photo_alt2
    ) AS doc
    FROM news
    WHERE news_id = p_news_id
    LIMIT 1;
END //

-- sp_news_list_json : the paged "latest news" list, mirroring dbo.fn_news_list's contract exactly
-- (same column names/shape docapi's JdbcNewsQueryRepository/MySqlNewsQueryRepository already map),
-- including the non-CA-country-padded-with-CA-news-to-100 behaviour.
--   p_country : NULL/'' -> all countries; ISO-2 code -> that country, padded with the latest CA
--               news (block_ord = 1) when it has fewer than 100 published items of its own.
--   p_offset  : rows to skip (clamped >= 0).  p_limit : page size (clamped 1..200).
--   p_sort    : the ORDER, chosen by docapi from the caller's role (cproxy's verified X-Fish-Role):
--               'edited' -> most recently EDITED first (v_news_list_rows.last_edit) -- admin only;
--               anything else / NULL -> newest article DATE first (news_stamp) -- registered users
--               and guests. Both break ties on id DESC so the order is total and pages never overlap.
--               The padding block is ordered the same way. The guest cap (first 100 rows) is NOT applied
--               here: cproxy and docapi enforce it.
-- has_photo reads the maintained `news.has_photo0` flag column (script01_createTable.sql), NEVER
-- `news_photo0` (the LONGBLOB) or `LENGTH(news_photo0)` directly -- this is the one query here that
-- scans every published row, and on the live Winhost host ANY reference to news_photo0/1/2 in a
-- query whose plan must materialize multiple rows (a temp table, a window function) hangs
-- indefinitely, even a bare `IS NOT NULL` with no LENGTH computation (confirmed live 2026-08-31:
-- reproduced identically across an INSERT-INTO-temp-table rewrite AND a temp-table-free window-
-- function rewrite; isolated column-by-column via SHOW FULL PROCESSLIST, State=executing, no lock
-- wait -- ruling out a lock/contention explanation). A single-row lookup by primary key is
-- unaffected, which is why sp_news_doc_get and sp_news_default's final per-item join can still read
-- news_photo0 directly. See envfish-db/CLAUDE.md "Cached flags on news" for the full writeup --
-- same rationale as dbo.lake.isFish. Trade-off: has_photo0 tracks `news_photo0 IS NOT NULL`, not
-- fn_news_list's stricter ">100 byte real image" rule, so a 1-byte placeholder blob (if one exists)
-- would show has_photo=true here -- acceptable for a list view's photo *indicator* icon.
DROP PROCEDURE IF EXISTS sp_news_list_json //
CREATE PROCEDURE sp_news_list_json(
    IN p_country VARCHAR(2) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_offset INT,
    IN p_limit INT,
    IN p_sort VARCHAR(8) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_offset INT DEFAULT IF(p_offset < 0, 0, p_offset);
    DECLARE v_limit INT DEFAULT IF(p_limit < 1, 25, IF(p_limit > 200, 200, p_limit));
    DECLARE v_country VARCHAR(2) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULLIF(p_country, '');
    DECLARE v_edited TINYINT(1) DEFAULT IF(LOWER(IFNULL(p_sort, '')) = 'edited', 1, 0);
    DECLARE v_own_count INT DEFAULT 0;
    DECLARE v_pad_limit INT DEFAULT 0;

    IF v_country IS NOT NULL AND v_country <> 'CA' THEN
        SELECT COUNT(*) INTO v_own_count FROM v_news_list_rows WHERE country = v_country;
        SET v_pad_limit = GREATEST(100 - v_own_count, 0);
    END IF;

    -- Row source is v_news_list_rows (the shared per-row projection); the country filter, the CA
    -- padding block, and the rn/total window functions are applied here because they depend on the
    -- caller's parameters, which a view cannot take.
    SELECT rn, news_id, title, source, stamp, flag, has_photo, block_ord, total
    FROM (
        SELECT
            -- sort_key is the caller's chosen key (see p_sort): the last EDIT for an admin, the
            -- article's own DATE (news_stamp) for everyone else. Newest first within each block.
            ROW_NUMBER() OVER (ORDER BY block_ord ASC, sort_key DESC, id DESC) AS rn,
            COUNT(*) OVER () AS total,
            news_id, title, source, stamp, flag, has_photo, block_ord
        FROM (
            -- PRIMARY block: the requested country, or every country when blank.
            SELECT id, news_id, title, source, IF(v_edited = 1, last_edit, news_stamp) AS sort_key,
                   stamp, flag, has_photo, 0 AS block_ord
            FROM v_news_list_rows
            WHERE v_country IS NULL OR country = v_country
            UNION ALL
            -- PADDING block: latest CA news topping the list up to 100, only for a non-CA country
            -- short of 100 of its own.
            SELECT id, news_id, title, source, sort_key, stamp, flag, has_photo, 1 AS block_ord
            FROM (
                SELECT id, news_id, title, source, IF(v_edited = 1, last_edit, news_stamp) AS sort_key,
                       stamp, flag, has_photo,
                       ROW_NUMBER() OVER (ORDER BY IF(v_edited = 1, last_edit, news_stamp) DESC, id DESC) AS pad_rn
                FROM v_news_list_rows
                WHERE v_country IS NOT NULL AND v_country <> 'CA' AND country = 'CA'
            ) pad
            WHERE pad.pad_rn <= v_pad_limit
        ) combined
    ) ranked
    ORDER BY rn
    LIMIT v_offset, v_limit;
END //

-- sp_news_default : the assembled home page (mirrors dbo.fn_default_news_ids + dbo.fn_default_news_json
-- together, since MySQL procedures return result sets directly rather than composing via a second
-- function call). Selection algorithm matches dbo.vDefaultNews (mssql/script01_createView.sql):
--   nn=1 top 2 CA articles with a photo, nn=2 top 2 overall articles with a photo (excluding nn=1),
--   nn=3 top 3 CA (excluding above), nn=4 top 3 US (excluding above), nn=5 top 3 other countries
--   (excluding above); dedup by MIN(nn), top 5 by that order. Each group is its own VIEW (not a temp
--   table -- views have no "insert into X select ... from (subquery on X)" restriction, so unlike
--   the original implementation each group view can reference the ones before it directly).
-- Unlike fn_default_news_json's two distinct shapes (full lead doc vs compact right-column doc),
-- every item here uses ONE shape (the sp_news_doc_get fields plus 'snippet', the right column's
-- one-line teaser; no lake/fish name resolution -- same single-table-DB reason as sp_news_doc_get,
-- so the mentioned lake_id/fish1..3_id come back as bare guids and the CALLER resolves the names if
-- it wants them. A SQL Server lookup for that briefly existed (dbo.fn_news_ref_names_json, docapi
-- 1.8.0-1.8.1) and was dropped on 2026-09-03: it made the news read span both databases, which the
-- move to MySQL existed to avoid) with 'with_photo' marking the top 2 by FINAL
-- DISPLAY RANK (rn <= 2, a ROW_NUMBER() OVER (ORDER BY ord ASC, news_stamp DESC) computed after
-- dedup, in v_news_default_ranked) -- not the raw dedup group number, since groups 1 and 2 can each
-- contribute 2 rows and "group number <= 2" would wrongly mark all 4 of those as leads. Only the
-- leads carry the base64 'photo'. docapi's MySqlNewsQueryRepository.defaultNews() just parses each
-- row into the "items" array, so it doesn't care which shape a given item uses.
DROP PROCEDURE IF EXISTS sp_news_default //
CREATE PROCEDURE sp_news_default()
BEGIN
    SELECT doc FROM v_news_default_doc ORDER BY rn LIMIT 5;
END //

-- ============================================================================================
-- docapi ADMIN WRITE endpoints (com.fishfind.docapi.repo.MySqlNewsAdminCommandRepository,
-- "jdbc" profile) -- POST /api/v1/news/admin/draft, PATCH /api/v1/news/admin/{id},
-- PATCH /api/v1/news/admin/{id}/photo/{index}. These back fishfind-frontend's
-- Editor/AddNews.aspx admin authoring page (migrated off SQL Server's dbo.news 2026-09-14 -- see
-- fishfind-frontend/Editor/CLAUDE.md -- because that table is being dropped).
--
-- WARNING: portos CANNOT apply this section of the script. It holds SELECT, DELETE, DROP,
-- REFERENCES, INDEX, ALTER, LOCK TABLES, EXECUTE, SHOW VIEW, ALTER ROUTINE, TRIGGER on
-- mysql_111487_envfish -- no INSERT, no UPDATE, no CREATE ROUTINE (confirmed twice, from two
-- different hosts, trying to CREATE VIEW -- see FIX_missing_v_news_default_doc.sql for the exact
-- error and grant list). These three procedures must therefore be created via the Winhost control
-- panel's own DB tool (or by a differently-privileged account), same route as that view fix. Once
-- created that way, portos's blanket EXECUTE privilege is enough to CALL them: a stored routine
-- runs under its DEFINER's rights by default, so the INSERT/UPDATE inside happens under whichever
-- account ran this script, not under portos -- portos itself never needs the missing grants.
-- These were applied from a one-off control-panel script (ADMIN_WRITE_news_procs.sql), deleted
-- once applied. To re-apply, paste this section into the control panel -- it is idempotent.
-- ============================================================================================

-- sp_news_admin_draft_create : mirrors Editor/AddNews.aspx.cs's old Page_Load exactly -- purge
-- every unpublished draft (only one admin is ever meant to be composing at a time; this is the
-- SQL-Server page's own pre-existing behaviour, not a new rule introduced here), then insert a
-- fresh one under a server-generated id with the same placeholder values the C# page used to
-- write itself. OUT p_news_id is the new draft's id.
DROP PROCEDURE IF EXISTS sp_news_admin_draft_create //
CREATE PROCEDURE sp_news_admin_draft_create(
    OUT p_news_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DELETE FROM news WHERE news_publish <> 1;

    SET p_news_id = UUID();

    INSERT INTO news (news_id, news_title, news_author, news_publish, news_stamp, edit_stamp)
    VALUES (p_news_id, 'title', 'Vantus', 0, NOW(6), NOW(6));
END //

-- sp_news_admin_publish : the article's editable fields, upserted by news_id and marked
-- published. Existence is checked explicitly with a SELECT COUNT(*) first, then either a plain
-- UPDATE or a plain INSERT runs -- the same pattern sp_news_admin_photo_update below already uses,
-- and for the SAME two reasons:
--   1. MySQL's ROW_COUNT() after a plain UPDATE counts CHANGED rows, not matched ones (unlike SQL
--      Server's @@ROWCOUNT), so a resubmit whose values are byte-identical to what's already stored
--      would read as "0 rows affected" and wrongly be treated as "no such draft".
--   2. An earlier version used INSERT ... ON DUPLICATE KEY UPDATE instead, and it silently
--      corrupted has_photo0/1/2 on every publish (confirmed live 2026-09-15: an article whose photo
--      was uploaded before Submit came out of publish with has_photo0=0 despite a real photo in
--      news_photo0, hiding it from News.aspx's "first article with a photo" default-lead pick).
--      Root cause: neither news_photo0/1/2 nor has_photo0/1/2 are in this procedure's column list
--      (photos are sp_news_admin_photo_update's job), and for INSERT ... ON DUPLICATE KEY UPDATE,
--      MySQL fires the table's BEFORE INSERT trigger first, as if a fresh row were being inserted --
--      TR_news_has_photo0_ins then computed has_photo0 from NEW.news_photo0, which for a column
--      absent from the INSERT list reads as NULL at that point, regardless of what the row already
--      had stored. Only after that does MySQL redirect to the UPDATE half on the duplicate key, by
--      which point the wrong has_photo0 had already stuck. A plain UPDATE never goes through this
--      INSERT-first path at all, so it cannot re-trigger this: unlisted columns are simply never
--      touched, has_photo0 included.
-- Still mirrors the intent of ButtonSubmitAddNews_Click's original UPDATE-then-INSERT-fallback
-- recovery (the draft row can be gone if a second AddNews tab's Page_Load purged it first -- see
-- the 2026-07-07 fix note in Editor/CLAUDE.md): an unknown news_id here INSERTs a fresh row instead
-- of silently doing nothing. Returns one row (news_id, action) where action is 'inserted' for a
-- brand new row or 'updated' for an existing one (including a no-op resubmit).
DROP PROCEDURE IF EXISTS sp_news_admin_publish //
CREATE PROCEDURE sp_news_admin_publish(
    IN p_news_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_title VARCHAR(128) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_author VARCHAR(500) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_source VARCHAR(255) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_source_link VARCHAR(1024) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_author_link VARCHAR(1024) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_stamp DATETIME(6),
    IN p_video_link VARCHAR(255) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_paragraph0 LONGTEXT CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_paragraph1 LONGTEXT CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_paragraph2 LONGTEXT CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_country CHAR(2) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_lake_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_fish1_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_fish2_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_fish3_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_exists INT DEFAULT 0;

    SELECT COUNT(*) INTO v_exists FROM news WHERE news_id = p_news_id;

    IF v_exists = 1 THEN
        UPDATE news SET
            news_title = p_title,
            news_author = p_author,
            news_source = p_source,
            news_source_link = p_source_link,
            news_author_link = p_author_link,
            news_stamp = p_stamp,
            news_publish = 1,
            news_video_link = p_video_link,
            news_paragraph0 = p_paragraph0,
            news_paragraph1 = p_paragraph1,
            news_paragraph2 = p_paragraph2,
            country = p_country,
            lake_id = p_lake_id,
            fish1_id = p_fish1_id,
            fish2_id = p_fish2_id,
            fish3_id = p_fish3_id,
            edit_stamp = NOW(6)
        WHERE news_id = p_news_id;

        SELECT p_news_id AS news_id, 'updated' AS action;
    ELSE
        INSERT INTO news (
            news_id, news_title, news_author, news_source, news_source_link, news_author_link,
            news_stamp, news_publish, news_video_link, news_paragraph0, news_paragraph1,
            news_paragraph2, country, lake_id, fish1_id, fish2_id, fish3_id, edit_stamp
        ) VALUES (
            p_news_id, p_title, p_author, p_source, p_source_link, p_author_link,
            p_stamp, 1, p_video_link, p_paragraph0, p_paragraph1,
            p_paragraph2, p_country, p_lake_id, p_fish1_id, p_fish2_id, p_fish3_id, NOW(6)
        );

        SELECT p_news_id AS news_id, 'inserted' AS action;
    END IF;
END //

-- sp_news_admin_photo_update : one paragraph-photo slot (0/1/2) on an existing draft/article.
-- p_photo is required; p_author/p_alt are optional -- NULL leaves that column unchanged
-- (COALESCE), matching GetPicture/ImportPhoto (bytes only) vs btnBriefUpload_Click (bytes +
-- author + alt) writing the same three columns with different completeness today.
--
-- Existence is checked explicitly with a single-row SELECT COUNT(*) BEFORE the UPDATE, rather
-- than trusting the UPDATE's own ROW_COUNT(), for the same MySQL "changed rows, not matched rows"
-- reason sp_news_admin_publish documents above: re-saving byte-identical photo bytes would
-- otherwise read as "no such news_id" and wrongly be reported 404. Both lookups are single-row by
-- primary key, which is the one access pattern that is safe against news_photo0/1/2 on this host
-- -- see envfish-db/CLAUDE.md "news_photo0/1/2 are dangerous at scale"; never widen either
-- statement into a scan.
--
-- Returns one row (found, updated): found = whether news_id exists at all; updated = whether a
-- column was actually written (false when found but p_index is outside 0..2). The caller maps
-- found=0 to 404 and found=1,updated=0 to 400.
DROP PROCEDURE IF EXISTS sp_news_admin_photo_update //
CREATE PROCEDURE sp_news_admin_photo_update(
    IN p_news_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_index TINYINT,
    IN p_photo LONGBLOB,
    IN p_author VARCHAR(64) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_alt VARCHAR(128) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_exists INT DEFAULT 0;

    SELECT COUNT(*) INTO v_exists FROM news WHERE news_id = p_news_id;

    IF v_exists = 1 AND p_index = 0 THEN
        UPDATE news SET
            news_photo0 = p_photo,
            news_photo_author0 = COALESCE(p_author, news_photo_author0),
            news_photo_alt0 = COALESCE(p_alt, news_photo_alt0),
            edit_stamp = NOW(6)
        WHERE news_id = p_news_id;
    ELSEIF v_exists = 1 AND p_index = 1 THEN
        UPDATE news SET
            news_photo1 = p_photo,
            news_photo_author1 = COALESCE(p_author, news_photo_author1),
            news_photo_alt1 = COALESCE(p_alt, news_photo_alt1),
            edit_stamp = NOW(6)
        WHERE news_id = p_news_id;
    ELSEIF v_exists = 1 AND p_index = 2 THEN
        UPDATE news SET
            news_photo2 = p_photo,
            news_photo_author2 = COALESCE(p_author, news_photo_author2),
            news_photo_alt2 = COALESCE(p_alt, news_photo_alt2),
            edit_stamp = NOW(6)
        WHERE news_id = p_news_id;
    END IF;

    SELECT v_exists AS found, (v_exists = 1 AND p_index BETWEEN 0 AND 2) AS updated;
END //

-- ============================================================================================
-- docapi's document WRITE endpoints (MySqlNewsWriteRepository, docapi 1.16.0, 2026-09-18):
--   POST /api/v1/news          -> sp_news_doc_insert   (was SQL Server dbo.sp_news_doc_add)
--   POST /api/v1/news/import   -> sp_news_doc_insert   (was SQL Server dbo.sp_news_import)
--   PUT  /api/v1/news/{id}     -> sp_news_doc_update   (was SQL Server dbo.sp_news_doc_update)
-- These were the last three docapi paths that touched SQL Server's dbo.news. With them here,
-- NewsController deals with MySQL only, for reads and writes alike.
--
-- TYPED PARAMETERS, NOT A JSON BLOB. The SQL Server procedures took the whole request document
-- and pulled fields out with OPENJSON. These take one parameter per column instead: docapi parses
-- the body (NewsWriteParser), validates it -- blank title, over-long fields, bad base64 all become a
-- 400 before any database call -- and decodes the base64 photos to bytes. That keeps a client error
-- out of the shared sqlBreaker, and it is the convention sp_news_admin_publish above already set.
--
-- Semantics are otherwise the SQL Server ones, deliberately and field for field:
--   * insert: a NEW id (UUID(), the same generator sp_news_admin_draft_create uses), always
--     published, a missing stamp means "now". Covers both add (one photo slot) and import (three).
--   * update: a full replace of every text field -- a field absent from the PUT body is set NULL,
--     as dbo.sp_news_doc_update did -- EXCEPT: a missing stamp keeps the stored one, a missing
--     photo0 keeps the stored bytes, and the publish flag is never touched (a PUT to a draft leaves
--     it a draft). Only slot 0 is writable here; slots 1/2 are untouched, as before.
--   * lake_id / fishN_id arrive already validated as GUIDs or NULL (TRY_CONVERT's rule: an
--     invalid tag is dropped, not stored).
--
-- ONE DIFFERENCE, NOT CHOSEN: SQL Server's dbo.news had a UNIQUE news_title, so importing an
-- existing title raised a duplicate-key error. This table has no such constraint (see
-- script01_createTable.sql), and sp_news_admin_publish does not enforce one either -- a duplicate
-- title is accepted here exactly as it is from Editor/AddNews.aspx.
--
-- Title is re-checked with SIGNAL as defence in depth only; docapi rejects a blank title with a 400
-- before it ever calls either procedure.
--
-- Both are single-row statements keyed by primary key, which is the one access pattern that is safe
-- against news_photo0/1/2 on the live Winhost host (see sp_news_list_json's warning above). The
-- has_photo0 flag needs no handling here: TR_news_has_photo0_ins/upd re-derive it on every write.
-- ============================================================================================

-- sp_news_doc_insert : one new PUBLISHED article; returns its news_id as a single-row result.
DROP PROCEDURE IF EXISTS sp_news_doc_insert //
CREATE PROCEDURE sp_news_doc_insert(
    IN p_title VARCHAR(128) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_author VARCHAR(500) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_author_link VARCHAR(1024) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_source VARCHAR(255) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_source_link VARCHAR(1024) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_video_link VARCHAR(255) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_paragraph0 LONGTEXT CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_paragraph1 LONGTEXT CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_paragraph2 LONGTEXT CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_country CHAR(2) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_stamp DATETIME(6),
    IN p_lake_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_fish1_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_fish2_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_fish3_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_photo0 LONGBLOB,
    IN p_photo_author0 VARCHAR(64) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_photo_alt0 VARCHAR(128) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_photo1 LONGBLOB,
    IN p_photo_author1 VARCHAR(64) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_photo_alt1 VARCHAR(128) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_photo2 LONGBLOB,
    IN p_photo_author2 VARCHAR(64) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_photo_alt2 VARCHAR(128) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci;

    IF p_title IS NULL OR TRIM(p_title) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'sp_news_doc_insert: a non-empty title is required';
    END IF;

    SET v_id = UUID();

    INSERT INTO news (
        news_id, news_title, news_author, news_author_link, news_source, news_source_link,
        news_video_link, news_paragraph0, news_paragraph1, news_paragraph2, country,
        news_stamp, news_publish, lake_id, fish1_id, fish2_id, fish3_id,
        news_photo0, news_photo_author0, news_photo_alt0,
        news_photo1, news_photo_author1, news_photo_alt1,
        news_photo2, news_photo_author2, news_photo_alt2, edit_stamp
    ) VALUES (
        v_id, p_title, p_author, p_author_link, p_source, p_source_link,
        p_video_link, p_paragraph0, p_paragraph1, p_paragraph2, p_country,
        COALESCE(p_stamp, NOW(6)), 1, p_lake_id, p_fish1_id, p_fish2_id, p_fish3_id,
        p_photo0, p_photo_author0, p_photo_alt0,
        p_photo1, p_photo_author1, p_photo_alt1,
        p_photo2, p_photo_author2, p_photo_alt2, NOW(6)
    );

    SELECT v_id AS news_id;
END //

-- sp_news_doc_update : full replace of one article's text fields plus photo slot 0; returns one row
-- (found). found = 0 means no such news_id -- docapi maps that to 404. Existence is checked with an
-- explicit single-row SELECT COUNT(*) first, not ROW_COUNT(), for the reason sp_news_admin_publish
-- documents: MySQL's ROW_COUNT() counts CHANGED rows, so a byte-identical PUT would read as "not
-- found".
DROP PROCEDURE IF EXISTS sp_news_doc_update //
CREATE PROCEDURE sp_news_doc_update(
    IN p_news_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_title VARCHAR(128) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_author VARCHAR(500) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_author_link VARCHAR(1024) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_source VARCHAR(255) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_source_link VARCHAR(1024) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_video_link VARCHAR(255) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_paragraph0 LONGTEXT CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_paragraph1 LONGTEXT CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_paragraph2 LONGTEXT CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_country CHAR(2) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_stamp DATETIME(6),
    IN p_lake_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_fish1_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_fish2_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_fish3_id CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_photo0 LONGBLOB,
    IN p_photo_author0 VARCHAR(64) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_photo_alt0 VARCHAR(128) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_exists INT DEFAULT 0;

    IF p_title IS NULL OR TRIM(p_title) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'sp_news_doc_update: a non-empty title is required';
    END IF;

    SELECT COUNT(*) INTO v_exists FROM news WHERE news_id = p_news_id;

    IF v_exists = 1 THEN
        UPDATE news SET
            news_title         = p_title,
            news_author        = p_author,
            news_author_link   = p_author_link,
            news_source        = p_source,
            news_source_link   = p_source_link,
            news_video_link    = p_video_link,
            news_paragraph0    = p_paragraph0,
            news_paragraph1    = p_paragraph1,
            news_paragraph2    = p_paragraph2,
            country            = p_country,
            news_stamp         = COALESCE(p_stamp, news_stamp),
            lake_id            = p_lake_id,
            fish1_id           = p_fish1_id,
            fish2_id           = p_fish2_id,
            fish3_id           = p_fish3_id,
            news_photo0        = COALESCE(p_photo0, news_photo0),
            news_photo_author0 = p_photo_author0,
            news_photo_alt0    = p_photo_alt0,
            edit_stamp         = NOW(6)
        WHERE news_id = p_news_id;
    END IF;

    SELECT v_exists AS found;
END //

-- sp_MergeLakes(merged lake, survivor): the news half of MSSQL dbo.sp_MergeLakes -- same name, same arguments in the
-- same order. After `exec dbo.sp_MergeLakes @fromLake, @toLake` in SQL Server, run
-- `CALL sp_MergeLakes('<fromLake>', '<toLake>')` here: every article on the merged water body moves to the survivor.
-- Not an edit: news_stamp, stamp and edit_stamp stay (edit_stamp orders the admin list). Row by row by primary key
-- (the BEFORE UPDATE trigger reads news_photo0 per row; see "news_photo0 ... dangerous at scale"). GUIDs compare
-- case-insensitively (utf8mb4_unicode_ci). A NULL id or the same id twice is SQLSTATE 45000; a re-run moves nothing.
-- Result: one row, moved = articles moved.
-- Called by: hand (Winhost control panel) right after a lake merge in SQL Server (envfish-db docs/water-bodies.md).
DROP PROCEDURE IF EXISTS sp_MergeLakes //
CREATE PROCEDURE sp_MergeLakes(
    IN p_from_lake CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_to_lake   CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_done  INT DEFAULT 0;
    DECLARE v_id    CHAR(36) CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_moved INT DEFAULT 0;
    DECLARE c_news CURSOR FOR SELECT news_id FROM news WHERE lake_id = p_from_lake;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

    IF p_from_lake IS NULL OR p_to_lake IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'sp_MergeLakes: both water-body ids are required';
    END IF;
    IF p_from_lake = p_to_lake THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'sp_MergeLakes: a water body cannot be merged into itself';
    END IF;

    OPEN c_news;
    move_loop: LOOP
        FETCH c_news INTO v_id;
        IF v_done = 1 THEN
            LEAVE move_loop;
        END IF;
        UPDATE news SET lake_id = LOWER(p_to_lake) WHERE news_id = v_id;
        SET v_moved = v_moved + ROW_COUNT();
    END LOOP;
    CLOSE c_news;

    SELECT v_moved AS moved;
END //

DELIMITER ;
