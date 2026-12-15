@echo off
rem build.cmd: builds the geomap schema into an EXISTING database whose tablespace `geomap` exists (tablespace_local.sql).
rem Usage: build.cmd <host> <user> <database>. The mysql CLI prompts for the password (never pass it on the command line).
rem CTRL only, binary log off: geomap is not replicated (script0.sql).
call generate_db_script_ffi2.cmd
if errorlevel 1 exit /b 1
mysql --default-character-set=utf8mb4 --init-command="SET SESSION sql_log_bin = 0" -h %1 -u %2 -p %3 < ffi2.sql
if errorlevel 1 (
    echo ERROR: geomap build FAILED - ffi2.sql kept so the failing statement can be located.
    exit /b 1
)
if exist ffi2.sql del ffi2.sql > nul
