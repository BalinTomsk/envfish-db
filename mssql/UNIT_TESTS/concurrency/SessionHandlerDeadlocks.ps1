<#
  Concurrency test for dbo.SessionHandler (the ip-block deadlocks of 2026-12). Needs PowerShell 7.

  unit_test@SessionHandlerSeek.sql proves the plans in one session; this proves the effect with many. It runs, at the
  same time and each on its own connection, what production runs at the same time:
    ban     SELECT dbo.IsIpBlocked(ip)                docapi JdbcIpBlockRepository, FishTracker Global.asax.cs
    visit   dbo.spSaveSession                         a new visitor's session row (fires trg_UpdateGlobalConfig)
    hit     dbo.fn_SessionHandlerTodayConsumedPages + dbo.spRegisterPageHit    the daily page limit
    persist dbo.spPersistIpBan                        a ban
  and counts the deadlock victims (error 1205; the procedures return it as a row instead of raising it).

  Run it ONLY against a throwaway database built from the scriptNN files: it fills dbo.SessionHandler with -Rows rows
  and leaves them there.
      pwsh -File SessionHandlerDeadlocks.ps1 -Database <temp db>
  Exit code 0 = no deadlock, 1 = at least one, 2 = refused or failed to run.
#>
param(
    [Parameter(Mandatory)][string]$Database,
    [string]$Server = 'localhost',
    [int]$Rows = 569000,      # production had 569,751 on 2026-12-22; the scans are what a small table hides
    [int]$Seconds = 20
)
$ErrorActionPreference = 'Stop'
if ($Server -notin 'localhost', '.', '127.0.0.1', '(local)') { Write-Host 'Refused: local server only.'; exit 2 }
if ($Database -in 'envionx', 'master', 'msdb', 'model', 'tempdb') { Write-Host "Refused: $Database is not a throwaway database."; exit 2 }
Add-Type -AssemblyName System.Data
$cs = "Data Source=$Server;Initial Catalog=$Database;Integrated Security=True;TrustServerCertificate=True;Pooling=False;Application Name=SessionHandlerDeadlocks"

$fill = @'
SET NOCOUNT ON;
DECLARE @need int = @rows - (SELECT COUNT(*) FROM dbo.SessionHandler);
IF @need > 0
BEGIN
    EXEC('DISABLE TRIGGER ALL ON dbo.SessionHandler');
    WITH n AS (SELECT TOP (@need) ROW_NUMBER() OVER (ORDER BY (SELECT 1)) r
                 FROM sys.all_columns a CROSS JOIN sys.all_columns b)
    INSERT dbo.SessionHandler (id, ip4, startSess, userAgent, host, startPage, counterPage, baned)
    SELECT NEWID(), CONCAT('10.', (r / 65536) % 256, '.', (r / 256) % 256, '.', r % 256),
           DATEADD(day, -(r % 52), GETUTCDATE()), REPLICATE('Mozilla/5.0 test agent ', 5),
           CASE WHEN r % 3 = 0 THEN 'missing-page' ELSE 'page-limit' END, '/Default.aspx', 1 + r % 5,
           CASE WHEN r % 20000 = 0 THEN 1 ELSE 0 END
      FROM n;
    EXEC('ENABLE TRIGGER ALL ON dbo.SessionHandler');
END
'@
try {
    $c = [System.Data.SqlClient.SqlConnection]::new($cs); $c.Open()
    $k = $c.CreateCommand(); $k.CommandTimeout = 300; $k.CommandText = $fill
    [void]$k.Parameters.AddWithValue('@rows', $Rows); [void]$k.ExecuteNonQuery(); $c.Close()
} catch { Write-Host "Failed to prepare: $_"; exit 2 }

$roles = @('ban') * 6 + @('visit') * 3 + @('hit') * 4 + @('persist')
$i = 0
$work = $roles | ForEach-Object { [pscustomobject]@{ Role = $_; No = $i++ } }
$result = $work | ForEach-Object -ThrottleLimit $roles.Count -Parallel {
    $role = $_.Role; $rnd = [Random]::new(7919 * ($_.No + 1))
    $sql = @{
        ban     = 'SELECT CAST(dbo.IsIpBlocked(@ip) AS int)'
        visit   = "DECLARE @s uniqueidentifier; EXEC dbo.spSaveSession @ip, 'test agent', 'ut', '/News.aspx', '', @s OUT"
        hit     = "DECLARE @n int = dbo.fn_SessionHandlerTodayConsumedPages(@ip, 'page-limit'), @g uniqueidentifier = NEWID();
                   EXEC dbo.spRegisterPageHit 1, N'test agent', N'page-limit', @ip, N'/News.aspx', 0, @g"
        persist = "DECLARE @g uniqueidentifier = NEWID(); EXEC dbo.spPersistIpBan 5, N'test agent', N'page-limit', @ip, N'/News.aspx', 1, @g"
    }[$role]
    $calls = 0; $dead = 0; $other = 0; $first = ''; $ms = [System.Collections.Generic.List[double]]::new()
    $con = [System.Data.SqlClient.SqlConnection]::new($using:cs); $con.Open()
    $end = [DateTime]::UtcNow.AddSeconds($using:Seconds)
    while ([DateTime]::UtcNow -lt $end) {
        $cmd = $con.CreateCommand(); $cmd.CommandText = $sql; $cmd.CommandTimeout = 60
        # ban/hit/persist: a few hundred addresses, so rows are really shared; visit: always a new visitor
        $ip = if ($role -eq 'visit') { "172.$($rnd.Next(16,32)).$($rnd.Next(256)).$($rnd.Next(256))" } else { "10.0.$($rnd.Next(2)).$($rnd.Next(256))" }
        $p = $cmd.Parameters.Add('@ip', [System.Data.SqlDbType]::VarChar, 45); $p.Value = $ip
        $calls++; $sw = [Diagnostics.Stopwatch]::StartNew(); $err = 0; $msg = ''
        try {
            $r = $null; $r = $cmd.ExecuteReader()
            do { while ($r.Read()) { if ($r.GetName(0) -eq 'ErrorNumber') { $err = $r.GetInt32(0); $msg = $r['ErrorMessage'] } } } while ($r.NextResult())
        } catch {
            $e = $_.Exception; while ($e -and $e -isnot [System.Data.SqlClient.SqlException]) { $e = $e.InnerException }
            $err = if ($e) { $e.Number } else { -1 }; $msg = "$_"
            if ($con.State -ne 'Open') { $con = [System.Data.SqlClient.SqlConnection]::new($using:cs); $con.Open() }
        }
        if ($r) { $r.Dispose() }
        $ms.Add($sw.Elapsed.TotalMilliseconds)
        if ($err -eq 1205) { $dead++; if (!$first) { $first = $msg } }
        elseif ($err -notin 0, 2601, 2627) { $other++; if (!$first) { $first = $msg } }   # duplicate key: an address already seen today
    }
    $con.Close()
    [pscustomobject]@{ Role = $role; Calls = $calls; Deadlocks = $dead; OtherErrors = $other; Ms = $ms; First = $first }
}
$result | Group-Object Role | ForEach-Object {
    $all = @($_.Group.Ms | ForEach-Object { $_ } | Sort-Object)
    [pscustomobject]@{
        Role = $_.Name; Calls = ($_.Group | Measure-Object Calls -Sum).Sum
        Deadlocks = ($_.Group | Measure-Object Deadlocks -Sum).Sum; OtherErrors = ($_.Group | Measure-Object OtherErrors -Sum).Sum
        MedianMs = [Math]::Round($all[[int]($all.Count / 2)], 1); P99Ms = [Math]::Round($all[[int](($all.Count - 1) * 0.99)], 1)
    }
} | Format-Table -AutoSize | Out-String | Write-Host
$result.First | Where-Object { $_ } | ForEach-Object { $_ -replace 'Process ID \d+', 'Process ID n' } | Sort-Object -Unique | ForEach-Object { Write-Host "  $_" }
$bad = ($result | Measure-Object Deadlocks -Sum).Sum + ($result | Measure-Object OtherErrors -Sum).Sum
if ($bad) { Write-Host "TEST 1 FAIL: $bad deadlock victims or other errors"; exit 1 }
Write-Host 'TEST 1 PASS: no deadlocks'; exit 0
