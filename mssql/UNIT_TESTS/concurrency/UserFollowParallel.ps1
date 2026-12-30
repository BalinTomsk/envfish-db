<#
  Concurrency test for dbo.sp_user_follow_set. Needs PowerShell 7.

  unit_test@UserFollow.sql proves the rules in one session; this proves them with many. Tests 1-4 hold a table lock on
  dbo.lake / dbo.fish until every caller waits for it: the procedure has then looked for the follow and has not added it
  yet, so all callers are inside the race at once, every round.
    1  the same water body, at the same instant
    2  the same fish
    3  the same water body, each call inside the caller's own transaction with XACT_ABORT ON
    4  the same water body as the account's 500th follow: every caller is told it is followed, none that the limit is reached
    5  no lock, -Seconds long: few accounts and targets followed and unfollowed at random, some in a transaction
  Each fails on any error (a duplicate key, a deadlock victim), on a wrong result and on a wrong number of rows.

  Run it ONLY against a throwaway database built from the scriptNN files: it leaves its rows there.
      pwsh -File UserFollowParallel.ps1 -Database <temp db>
  Exit code 0 = passed, 1 = failed, 2 = refused or failed to run.
#>
param(
    [Parameter(Mandatory)][string]$Database,
    [string]$Server = 'localhost',
    [int]$Callers = 12,
    [int]$Rounds = 5,
    [int]$Seconds = 15
)
$ErrorActionPreference = 'Stop'
if ($Server -notin 'localhost', '.', '127.0.0.1', '(local)') { Write-Host 'Refused: local server only.'; exit 2 }
if ($Database -in 'envionx', 'master', 'msdb', 'model', 'tempdb') { Write-Host "Refused: $Database is not a throwaway database."; exit 2 }
Add-Type -AssemblyName System.Data
$app = "UserFollowParallel$PID"
$cs = "Data Source=$Server;Initial Catalog=$Database;Integrated Security=True;TrustServerCertificate=True;Pooling=False;Application Name=$app"

$call = 'SET NOCOUNT ON; DECLARE @r int; EXEC dbo.sp_user_follow_set @userid = @u, @kind = @k, @target = @t, @follow = @f, @result = @r OUTPUT; '
$plain = $call + 'SELECT @r;'
$inTran = 'SET XACT_ABORT ON; BEGIN TRANSACTION; ' + $call + 'COMMIT TRANSACTION; SELECT @r;'

function Invoke-Sql($con, $sql, $p = @{}) {
    $k = $con.CreateCommand(); $k.CommandText = $sql; $k.CommandTimeout = 60
    foreach ($n in $p.Keys) { [void]$k.Parameters.AddWithValue($n, $p[$n]) }
    $k.ExecuteScalar()
}

# one round: every caller stops behind the table lock, then all go on together
function Invoke-Round($kind, $sql, $filled) {
    $user = [guid]::NewGuid(); $table = @{ 1 = 'dbo.lake'; 2 = 'dbo.fish' }[$kind]
    $target = if ($kind -eq 1) { [guid]::NewGuid() } else { Invoke-Sql $main 'SELECT TOP 1 fish_id FROM dbo.fish' }
    if ($kind -eq 1) { [void](Invoke-Sql $main "INSERT INTO dbo.lake (lake_id, lake_name, locType) VALUES (@t, N'UF Parallel', 1)" @{ '@t' = $target }) }
    if ($filled) {
        [void](Invoke-Sql $main 'INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target)
            SELECT TOP (@n) @u, 1, NEWID() FROM sys.all_columns' @{ '@n' = $filled; '@u' = $user })
    }
    $lock = $main.BeginTransaction()
    $k = $main.CreateCommand(); $k.Transaction = $lock; $k.CommandText = "SELECT TOP 1 1 FROM $table WITH (TABLOCKX, HOLDLOCK)"; [void]$k.ExecuteScalar()
    $open = foreach ($i in 1..$Callers) {
        $c = [System.Data.SqlClient.SqlConnection]::new($cs); $c.Open()
        $q = $c.CreateCommand(); $q.CommandText = $sql; $q.CommandTimeout = 60
        [void]$q.Parameters.AddWithValue('@u', $user); [void]$q.Parameters.AddWithValue('@k', $kind)
        [void]$q.Parameters.AddWithValue('@t', $target); [void]$q.Parameters.AddWithValue('@f', $true)
        [pscustomobject]@{ Con = $c; Task = $q.ExecuteScalarAsync() }
    }
    $end = [DateTime]::UtcNow.AddSeconds(20)
    do {
        Start-Sleep -Milliseconds 20
        $waiting = Invoke-Sql $watch "SELECT COUNT(*) FROM sys.dm_exec_requests r JOIN sys.dm_exec_sessions s ON s.session_id = r.session_id
            WHERE s.program_name = @app AND r.blocking_session_id <> 0" @{ '@app' = $app }
    } until ($waiting -eq $Callers -or [DateTime]::UtcNow -gt $end)
    $lock.Commit()
    $bad = @(foreach ($o in $open) {
        try { $r = $o.Task.GetAwaiter().GetResult(); if ($r -ne 1) { "result $r" } }
        catch { $e = $_.Exception; while ($e -and $e -isnot [System.Data.SqlClient.SqlException]) { $e = $e.InnerException }; "error $($e ? $e.Number : $_)" }
        $o.Con.Close()
    })
    if ($waiting -ne $Callers) { $bad += "only $waiting of $Callers callers were in the race" }
    $rows = Invoke-Sql $main 'SELECT COUNT(*) FROM dbo.user_follow WHERE user_follow_userid = @u AND user_follow_target = @t' @{ '@u' = $user; '@t' = $target }
    if ($rows -ne 1) { $bad += "$rows rows" }
    $bad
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
    Write-Result 1 @(1..$Rounds | ForEach-Object { Invoke-Round 1 $plain 0 }) 'same water body followed in parallel, one row'
    Write-Result 2 @(1..$Rounds | ForEach-Object { Invoke-Round 2 $plain 0 }) 'same fish followed in parallel, one row'
    Write-Result 3 @(1..$Rounds | ForEach-Object { Invoke-Round 1 $inTran 0 }) 'same follow inside the callers'' transactions, one row'
    Write-Result 4 @(1..$Rounds | ForEach-Object { Invoke-Round 1 $plain 499 }) 'same 500th follow in parallel, all told followed'

    # 5: neighbouring keys, follow and unfollow mixed
    $users = 1..3 | ForEach-Object { [guid]::NewGuid() }
    $lakes = 1..4 | ForEach-Object { [guid]::NewGuid() }
    $lakes | ForEach-Object { [void](Invoke-Sql $main "INSERT INTO dbo.lake (lake_id, lake_name, locType) VALUES (@t, N'UF Parallel', 1)" @{ '@t' = $_ }) }
    $mixed = 1..$Callers | ForEach-Object -ThrottleLimit $Callers -Parallel {
        $rnd = [Random]::new(7919 * $_); $users = $using:users; $lakes = $using:lakes
        $con = [System.Data.SqlClient.SqlConnection]::new($using:cs); $con.Open()
        $end = [DateTime]::UtcNow.AddSeconds($using:Seconds)
        while ([DateTime]::UtcNow -lt $end) {
            $follow = [bool]$rnd.Next(2)
            $k = $con.CreateCommand(); $k.CommandTimeout = 60; $k.CommandText = $rnd.Next(4) ? $using:plain : $using:inTran
            [void]$k.Parameters.AddWithValue('@u', $users[$rnd.Next($users.Count)]); [void]$k.Parameters.AddWithValue('@k', 1)
            [void]$k.Parameters.AddWithValue('@t', $lakes[$rnd.Next($lakes.Count)]); [void]$k.Parameters.AddWithValue('@f', $follow)
            try { $r = $k.ExecuteScalar(); if ($r -ne [int]$follow) { "result $r" } else { 'ok' } }
            catch {
                $e = $_.Exception; while ($e -and $e -isnot [System.Data.SqlClient.SqlException]) { $e = $e.InnerException }
                "error $($e ? $e.Number : $_)"
                if ($con.State -ne 'Open') { $con = [System.Data.SqlClient.SqlConnection]::new($using:cs); $con.Open() }
            }
        }
        $con.Close()
    }
    Write-Host "mixed calls: $($mixed.Count)"
    Write-Result 5 @($mixed | Where-Object { $_ -ne 'ok' }) 'follow and unfollow mixed, no error, no deadlock'
} catch { Write-Host "Failed to run: $_"; exit 2 }
finally { if ($main) { $main.Close() }; if ($watch) { $watch.Close() } }
exit [int]($failed -gt 0)
