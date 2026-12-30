<#
  Concurrency test for the news alerts (envfish-droid P2-16). Needs PowerShell 7.

  unit_test@PushDelivery.sql proves the rules in one session; this proves them with many. At the same time, each on its
  own connection:
    sweep    dbo.sp_push_delivery_claim, then dbo.sp_push_delivery_result    docapi PushNotifier (normally only one)
    phone    dbo.sp_push_device_set / sp_push_device_remove                  phones registered, moved and removed
    follow   dbo.sp_user_follow_set                                          follows added and removed
    delete   dbo.sp_account_deletion_request                                 accounts deleted
  It fails on a deadlock victim or other error, on a story claimed twice for an account, on more than 5 stories for an
  account, and on an account with a steady phone and follow that did not get its 5.

  Run it ONLY against a throwaway database built from the scriptNN files: it leaves its rows there.
      pwsh -File PushDeliveryParallel.ps1 -Database <temp db>
  Exit code 0 = passed, 1 = failed, 2 = refused or failed to run. Do not run it across 00:00 UTC (the daily limit).
#>
param(
    [Parameter(Mandatory)][string]$Database,
    [string]$Server = 'localhost',
    [int]$Accounts = 600,
    [int]$Seconds = 15
)
$ErrorActionPreference = 'Stop'
if ($Server -notin 'localhost', '.', '127.0.0.1', '(local)') { Write-Host 'Refused: local server only.'; exit 2 }
if ($Database -in 'envionx', 'master', 'msdb', 'model', 'tempdb') { Write-Host "Refused: $Database is not a throwaway database."; exit 2 }
Add-Type -AssemblyName System.Data
$cs = "Data Source=$Server;Initial Catalog=$Database;Integrated Security=True;TrustServerCertificate=True;Pooling=False;Application Name=PushDeliveryParallel"

# accounts 1..n: a phone and a follow of one lake; every 2nd account also changes phones and follows during the run,
# every 10th is deleted. 7 stories name the lake, so each steady account is due 5.
$fill = @'
SET NOCOUNT ON;
DELETE FROM dbo.push_delivery; DELETE FROM dbo.push_device;
DECLARE @lake uniqueidentifier = NEWID(), @other uniqueidentifier = NEWID(), @old datetime2 = DATEADD(DAY, -10, SYSUTCDATETIME());
INSERT INTO dbo.lake (lake_id, lake_name, locType) VALUES (@lake, N'PP Lake', 1), (@other, N'PP Other', 1);
DECLARE @u TABLE (id uniqueidentifier, n int);
INSERT INTO @u SELECT NEWID(), n FROM (SELECT TOP (@n) ROW_NUMBER() OVER (ORDER BY (SELECT 1)) n FROM sys.all_columns a CROSS JOIN sys.all_columns b) x;
INSERT INTO dbo.Users (id, userName, psw, firstName, lastName, email, question, answer, authType, deleted)
SELECT id, 'pp_angler', 0x00, N'F', N'L', CONCAT('pp_', id, '@test'), N'q', 0x00, N'OAuth', 0 FROM @u;
INSERT INTO dbo.user_follow (user_follow_userid, user_follow_kind, user_follow_target, user_follow_created) SELECT id, 1, @lake, @old FROM @u;
INSERT INTO dbo.push_device (push_device_hash, push_device_userid, push_device_token, push_device_created)
SELECT HASHBYTES('SHA2_256', t), id, t, @old FROM @u CROSS APPLY (SELECT CONVERT(varchar(4096), CONCAT('pp:', id, REPLICATE('a', 120))) t) x;
SELECT id, n, @lake AS lake, @other AS other FROM @u ORDER BY n;
'@
try {
    $c = [System.Data.SqlClient.SqlConnection]::new($cs); $c.Open()
    $k = $c.CreateCommand(); $k.CommandTimeout = 120; $k.CommandText = $fill; [void]$k.Parameters.AddWithValue('@n', $Accounts)
    $t = [System.Data.DataTable]::new(); $t.Load($k.ExecuteReader()); $c.Close()
} catch { Write-Host "Failed to prepare: $_"; exit 2 }
$lake = "$($t.Rows[0].lake)"; $other = "$($t.Rows[0].other)"
$steady = @($t.Rows | Where-Object { $_.n % 2 -eq 1 } | ForEach-Object { "$($_.id)" })
$changing = @($t.Rows | Where-Object { $_.n % 2 -eq 0 -and $_.n % 10 } | ForEach-Object { "$($_.id)" })
$doomed = @($t.Rows | Where-Object { $_.n % 10 -eq 0 } | ForEach-Object { "$($_.id)" })
$stories = @(1..7 | ForEach-Object { @{ newsId = [guid]::NewGuid(); created = [DateTime]::UtcNow.AddMinutes(-$_).ToString('yyyy-MM-ddTHH:mm:ss.fffZ'); lakeId = $lake; fishIds = @() } }) | ConvertTo-Json -Depth 3

$i = 0
$work = (@('sweep') * 4 + @('phone') * 4 + @('follow') * 3 + @('delete')) | ForEach-Object { [pscustomobject]@{ Role = $_; No = $i++ } }
$result = $work | ForEach-Object -ThrottleLimit $work.Count -Parallel {
    $role = $_.Role; $rnd = [Random]::new(7919 * ($_.No + 1)); $changing = $using:changing; $doomed = $using:doomed
    $calls = 0; $bad = 0; $first = ''; $claimed = [System.Collections.Generic.List[string]]::new()
    $con = [System.Data.SqlClient.SqlConnection]::new($using:cs); $con.Open()
    $run = {
        param($sql, $p)
        $cmd = $con.CreateCommand(); $cmd.CommandText = $sql; $cmd.CommandTimeout = 60
        foreach ($n in $p.Keys) { [void]$cmd.Parameters.AddWithValue($n, $p[$n]) }
        $d = [System.Data.DataTable]::new(); $r = $cmd.ExecuteReader(); $d.Load($r); $r.Dispose(); , $d
    }
    $end = [DateTime]::UtcNow.AddSeconds($using:Seconds)
    while ([DateTime]::UtcNow -lt $end) {
        $calls++
        try {
            $u = $changing[$rnd.Next($changing.Count)]
            switch ($role) {
                'sweep' {
                    $d = & $run 'EXEC dbo.sp_push_delivery_claim @stories = @s, @max = 50' @{ '@s' = $using:stories }
                    foreach ($g in ($d.Rows | Group-Object { "$($_.newsId)|$($_.userId)" })) {
                        $id = $g.Name.Split('|'); $claimed.Add($g.Name)
                        [void](& $run 'EXEC dbo.sp_push_delivery_result @news = @n, @userid = @u, @outcome = 1' @{ '@n' = [guid]$id[0]; '@u' = [guid]$id[1] })
                    }
                    if (!$d.Rows.Count) { Start-Sleep -Milliseconds 20 }
                }
                'phone' {
                    $token = "pp:$($changing[$rnd.Next($changing.Count)])" + 'a' * 120
                    $sql = if ($rnd.Next(3)) { 'EXEC dbo.sp_push_device_set @userid = @u, @token = @t' } else { 'EXEC dbo.sp_push_device_remove @userid = @u, @token = @t' }
                    [void](& $run $sql @{ '@u' = [guid]$u; '@t' = $token })
                }
                'follow' {
                    $target = if ($rnd.Next(2)) { $using:lake } else { $using:other }
                    [void](& $run 'EXEC dbo.sp_user_follow_set @userid = @u, @kind = 1, @target = @l, @follow = @f' @{ '@u' = [guid]$u; '@l' = [guid]$target; '@f' = [bool]$rnd.Next(2) })
                }
                'delete' {
                    if ($calls -le $doomed.Count) { [void](& $run "EXEC dbo.sp_account_deletion_request @userid = @u, @source = 'app'" @{ '@u' = [guid]$doomed[$calls - 1] }) }
                    Start-Sleep -Milliseconds 30
                }
            }
        } catch {
            $e = $_.Exception; while ($e -and $e -isnot [System.Data.SqlClient.SqlException]) { $e = $e.InnerException }
            # the same follow added twice at the same moment: one of the two gets a duplicate key, which is not tested here
            if ($role -eq 'follow' -and $e.Number -eq 2627) { continue }
            $bad++; if (!$first) { $first = "$role`: $($_.Exception.InnerException ?? $_.Exception)".Split("`n")[0] }
            if ($con.State -ne 'Open') { $con = [System.Data.SqlClient.SqlConnection]::new($using:cs); $con.Open() }
        }
    }
    $con.Close()
    [pscustomobject]@{ Role = $role; Calls = $calls; Errors = $bad; First = $first; Claimed = $claimed }
}
$result | Group-Object Role | ForEach-Object {
    [pscustomobject]@{ Role = $_.Name; Calls = ($_.Group | Measure-Object Calls -Sum).Sum; Errors = ($_.Group | Measure-Object Errors -Sum).Sum }
} | Format-Table -AutoSize | Out-String | Write-Host
$result.First | Where-Object { $_ } | Sort-Object -Unique | ForEach-Object { Write-Host "  $_" }
$all = @($result.Claimed | Where-Object { $_ })
$errors = ($result | Measure-Object Errors -Sum).Sum
$twice = $all.Count - @($all | Sort-Object -Unique).Count
$per = @{}; foreach ($x in $all) { $per[$x.Split('|')[1]]++ }
$over = @($per.Values | Where-Object { $_ -gt 5 }).Count
$short = @($steady | Where-Object { $per[$_.ToLower()] -ne 5 }).Count
Write-Host "claimed $($all.Count): twice $twice, accounts over 5: $over, steady accounts without their 5: $short of $($steady.Count)"
if ($errors -or $twice -or $over -or $short) { Write-Host 'TEST 1 FAIL: parallel news alerts'; exit 1 }
Write-Host 'TEST 1 PASS: parallel sweeps send each story once, no deadlocks'; exit 0
