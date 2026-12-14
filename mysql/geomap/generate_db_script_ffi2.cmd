rem Concatenates the geomap/ scriptNN_*.sql sources into ffi2.sql (same convention as ../envmap/generate_db_script_ffi2.cmd):
rem add new scriptNN files here, in dependency order. tablespace_local.sql is NOT part of it: it runs once, before the build.
copy /B /Y "script0.sql"+"script01_createTable.sql" "ffi2.sql"
