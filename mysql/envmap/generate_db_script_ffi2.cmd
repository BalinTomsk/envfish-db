rem Concatenates the envmap/ scriptNN_*.sql sources into ffi2.sql (same convention as ../envdata/generate_db_script_ffi2.cmd):
rem add new scriptNN files here, in dependency order. /B = binary copy, so a stray 0x1A byte never truncates a file.
rem tablespace_*.sql are NOT part of it: they run once per server, before the build.
copy /B /Y "script0.sql"+"script01_createTable.sql"+"script02_Funct.sql"+"script02_Proc.sql" "ffi2.sql"
