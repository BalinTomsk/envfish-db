<#
  Concurrency test for dbo.sp_account_deletion_request. Needs PowerShell 7.

  unit_test@AccountDeletion.sql proves the rules in one session; this proves them with many. Tests 1-2 hold a table lock
  on dbo.Users until every caller waits for it: the procedure has then found no waiting request and has not added one yet,
  so all callers are inside the race at once, every round.
    1  the same account asks at the same instant: every caller is told it is queued, one request, account disabled
    2  the same, each call inside the caller's own transaction with XACT_ABORT ON
    3  no lock: requests, phone registrations (sp_push_device_set) and an admin's sp_account_deletion_complete at once:
       no error, no deadlock, one request, no phone left behind

  Run it ONLY against a throwaway database built from the scriptNN files: it leaves its rows there.
      pwsh -File AccountDeletionParallel.ps1 -Database <temp db>
  Exit code 0 = passed, 1 = failed, 2 = refused or failed to run.
#>
param(
    [Parameter(Mandatory)][string]$Database,
    [string]$Server = 'localhost',
    [int]$Callers = 12,
    [int]$Rounds = 5,
    [int]$MixedRounds = 100
)
$ErrorActionPreference = 'Stop'
if ($Server -notin 'localhost', '.', '127.0.0.1', '(local)') { Write-Host 'Refused: local server only.'; exit 2 }
if ($Database -in 'envionx', 'master', 'msdb', 'model', 'tempdb') { Write-Host "Refused: $Database is not a throwaway database."; exit 2 }
Add-Type -AssemblyName System.Data
$app = "AccountDeletionParallel$PID"
$cs = "Data Source=$Server;Initial Catalog=$Database;Integrated Security=True;TrustServerCertificate=True;Pooling=False;Application Name=$app"

$ask = "EXEC dbo.sp_account_deletion_request @userid = @u, @source = 'app', @result = @r OUTPUT; "
$plain = "SET NOCOUNT ON; DECLARE @r int; $ask SELECT @r;"
$inTran = "SET NOCOUNT ON; SET XACT_ABORT ON; DECLARE @r int; BEGIN TRANSACTION; $ask COMMIT TRANSACTION; SELECT @r;"
$phone = "SET NOCOUNT ON; DECLARE @r int, @t varchar(max) = CONCAT('ad:', NEWID(), REPLICATE('a', 120)); EXEC dbo.sp_push_device_set @userid = @u, @token = @t, @result = @r OUTPUT; SELECT @r;"
$erase = 'SET NOCOUNT ON; DECLARE @r int; EXEC dbo.sp_account_deletion_complete @actor = @a, @userid = @u, @result = @r OUTPUT; SELECT @r;'

function Invoke-Sql($con, $sql, $p = @{}) {
    $k = $con.CreateCommand(); $k.CommandText = $sql; $k.CommandTimeout = 60
    foreach ($n in $p.Keys) { [void]$k.Parameters.AddWithValue($n, $p[$n]) }
    $k.ExecuteScalar()
}
function New-User($access) {
    $id = [guid]::NewGuid()
    [void](Invoke-Sql $main "INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted, access, userType)
        VALUES (@u, 'ad_angler', 0x00, N'F', N'L', CONCAT('ad_', @u, '@test'), N'q', 0x00, N'OAuth', 0, @x, @t)" @{ '@u' = $id; '@x' = $access; '@t' = $(if ($access -eq 255) { 47 } else { 1 }) })
    $id
}
function Start-Call($con, $sql, $user) {
    $q = $con.CreateCommand(); $q.CommandText = $sql; $q.CommandTimeout = 60
    [void]$q.Parameters.AddWithValue('@u', $user); [void]$q.Parameters.AddWithValue('@a', $admin)
    $q.ExecuteScalarAsync()
}
function Get-Answer($task) {
    try { "result $($task.GetAwaiter().GetResult())" }
    catch { $e = $_.Exception; while ($e -and $e -isnot [System.Data.SqlClient.SqlException]) { $e = $e.InnerException }; "error $($e ? $e.Number : $_)" }
}
function Test-State($user) {
    $s = Invoke-Sql $main "SELECT CONCAT((SELECT COUNT(*) FROM dbo.account_deletion WHERE account_deletion_userid = @u), ' request, ',
        (SELECT COUNT(*) FROM dbo.Users WHERE id = @u AND deleted = 0), ' live, ', (SELECT COUNT(*) FROM dbo.push_device WHERE push_device_userid = @u), ' phones')" @{ '@u' = $user }
    if ($s -ne '1 request, 0 live, 0 phones') { "left $s" }
}

# one round: every caller stops behind the table lock, then all go on together
function Invoke-Round($sql) {
    $user = New-User 0
    $lock = $main.BeginTransaction()
    $k = $main.CreateCommand(); $k.Transaction = $lock; $k.CommandText = 'SELECT TOP 1 1 FROM dbo.Users WITH (TABLOCKX, HOLDLOCK)'; [void]$k.ExecuteScalar()
    $tasks = foreach ($c in $pool) { Start-Call $c $sql $user }
    $end = [DateTime]::UtcNow.AddSeconds(20)
    do {
        Start-Sleep -Milliseconds 20
        $waiting = Invoke-Sql $watch "SELECT COUNT(*) FROM sys.dm_exec_requests r JOIN sys.dm_exec_sessions s ON s.session_id = r.session_id
            WHERE s.program_name = @app AND r.blocking_session_id <> 0" @{ '@app' = $app }
    } until ($waiting -eq $Callers -or [DateTime]::UtcNow -gt $end)
    $lock.Commit()
    foreach ($t in $tasks) { $r = Get-Answer $t; if ($r -ne 'result 1') { $r } }
    if ($waiting -ne $Callers) { "only $waiting of $Callers callers were in the race" }
    Test-State $user
}

$failed = 0
function Write-Result($n, $bad, $text) {
    if ($bad) {
        $script:failed++
        Write-Host "TEST $n FAIL: $text"
        $bad | Group-Object | Sort-Object Count -Descending | Select-Object -First 5 | ForEach-Object { Write-Host "  $($_.Count) x $($_.Name)" }
    } else { Write-Host "TEST $n PASS: $text" }
}

try {
    $main = [System.Data.SqlClient.SqlConnection]::new($cs); $main.Open()
    $watch = [System.Data.SqlClient.SqlConnection]::new($cs); $watch.Open()
    $pool = 1..$Callers | ForEach-Object { $c = [System.Data.SqlClient.SqlConnection]::new($cs); $c.Open(); $c }
    $admin = New-User 255
    Write-Result 1 @(1..$Rounds | ForEach-Object { Invoke-Round $plain }) 'same deletion request in parallel, all told queued'
    Write-Result 2 @(1..$Rounds | ForEach-Object { Invoke-Round $inTran }) 'same request inside the callers'' transactions'

    # 3: who comes first is open, so -3 (already erased, or no longer live) is a right answer too
    $seen = @{}
    $bad = @(foreach ($n in 1..$MixedRounds) {
        $user = New-User 0
        $tasks = for ($i = 0; $i -lt $Callers; $i++) { Start-Call $pool[$i] @($plain, $phone, $inTran, $erase)[($i + $n) % 4] $user }
        foreach ($t in $tasks) { $r = Get-Answer $t; $seen[$r]++; if ($r -notin 'result 1', 'result 0', 'result -2', 'result -3') { $r } }
        Test-State $user
    })
    Write-Host "mixed answers: $(($seen.Keys | Sort-Object | ForEach-Object { "$_ x $($seen[$_])" }) -join ', ')"
    Write-Result 3 $bad 'requests, phones and erasing mixed, no error, no deadlock'
} catch { Write-Host "Failed to run: $_"; exit 2 }
finally { @($pool) + $main + $watch | Where-Object { $_ } | ForEach-Object { $_.Close() } }
exit [int]($failed -gt 0)
