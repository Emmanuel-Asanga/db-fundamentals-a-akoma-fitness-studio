# =====================================================================
# Phase 9 - Activity 3 - class capacity and concurrency
#   1. (re)creates the THROW-AWAY database akoma_verify, builds and seeds it
#      (the real database "akoma" is never opened)
#   2. Part A: 03_capacity_sequential.sql   - rules, one connection at a time
#   3. Part B: 03_concurrency_setup.sql, then for each scenario CC-1..CC-6:
#        a controller connection closes an advisory-lock barrier,
#        N racer connections (separate psql processes) queue on it,
#        the controller opens it -> all racers start at the same instant
#      then 03_concurrency_result.sql judges the final database state
#   4. drops akoma_verify
# Output: db/tests/results/system_activity3_<timestamp>.txt (UTF-8)
# Run from the repository root (type the password, do not paste it):
#   powershell -ExecutionPolicy Bypass -File db\tests\system\run_activity3.ps1   [-KeepDb]
# =====================================================================
param([string]$Psql, [switch]$KeepDb)
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..\..\..')
$VerifyDb = 'akoma_verify'

if (-not $Psql) {
    $cmd = Get-Command psql -ErrorAction SilentlyContinue
    if ($cmd) { if ($cmd.CommandType -eq 'Alias') { $Psql = $cmd.Definition } else { $Psql = $cmd.Source } }
}
if (-not $Psql) {
    $Psql = Get-ChildItem 'C:\Program Files\PostgreSQL\*\bin\psql.exe' -ErrorAction SilentlyContinue |
            Sort-Object { [int]($_.Directory.Parent.Name -replace '\D', '') } -Descending |
            Select-Object -First 1 -ExpandProperty FullName
}
if (-not $Psql -or -not (Test-Path $Psql)) { throw "psql.exe not found; pass -Psql '<path>'" }

if (-not $env:PGPASSWORD) {
    $secure = Read-Host 'Password for user postgres' -AsSecureString
    $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
        [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure))
}
if ([string]::IsNullOrEmpty($env:PGPASSWORD)) {
    Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
    throw 'No password received (empty input). Re-run and TYPE the postgres password - pasting into the hidden prompt can fail.'
}

New-Item -ItemType Directory -Force 'db\tests\results' | Out-Null
$Log = "db\tests\results\system_activity3_$(Get-Date -Format 'yyyy-MM-dd_HHmm').txt"
$Results = New-Object System.Collections.Generic.List[object]

function Write-Log([string[]]$Lines) {
    $Lines | ForEach-Object { Write-Host $_ }
    $Lines | Out-File -FilePath $Log -Append -Encoding utf8
}
function ConvertTo-Text { process { if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" } } }

function Invoke-Step([string]$Name, [string]$Db, [string[]]$PsqlArgs) {
    Write-Log @('', "================ $Name  [database: $Db] ================")
    $ErrorActionPreference = 'Continue'
    $out = & $Psql -X -U postgres -d $Db -v ON_ERROR_STOP=1 -P pager=off @PsqlArgs 2>&1 | ConvertTo-Text
    $code = $LASTEXITCODE
    if ($out) { Write-Log $out }
    $status = if ($code -eq 0) { 'PASS' } else { 'FAIL' }
    $Results.Add([pscustomobject]@{ Step = $Name; Database = $Db; Result = $status; ExitCode = $code })
    return ($code -eq 0)
}
function Get-Scalar([string]$Sql) {
    $ErrorActionPreference = 'Continue'
    (& $Psql -X -U postgres -d $VerifyDb -At -c $Sql 2>&1 | ConvertTo-Text | Select-Object -First 1)
}
# One psql process as a background job (a separate database connection)
$JobScript = {
    param($dir, $pw, $exe, $db, [string[]]$a)
    Set-Location $dir; $env:PGPASSWORD = $pw; $ErrorActionPreference = 'Continue'
    & $exe -X -U postgres -d $db -P pager=off @a 2>&1 | ForEach-Object {
        if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" } }
}

Write-Log @('Akoma Fitness Studio - Phase 9 Activity 3 (capacity and concurrency)',
            "Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')", "psql: $Psql",
            "Git commit: $(git rev-parse --short HEAD 2>$null)  branch: $(git rev-parse --abbrev-ref HEAD 2>$null)")

if (-not (Invoke-Step 'Connection check + server version' 'postgres' @('-Atc', 'SELECT version()'))) {
    Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
    Write-Log @('', 'STOPPED: cannot connect as postgres - nothing was executed.', "Log: $Log")
    exit 1
}
Invoke-Step 'Drop old verification DB (if any)' 'postgres' @('-c', "DROP DATABASE IF EXISTS $VerifyDb") | Out-Null
Invoke-Step 'Create verification DB'            'postgres' @('-c', "CREATE DATABASE $VerifyDb") | Out-Null

$ready = (Invoke-Step 'Build schema (00_build_all.sql)' $VerifyDb @('-f', 'db/schema/00_build_all.sql')) -and
         (Invoke-Step 'Seed + checks C1-C11 (run_seed.sql)' $VerifyDb @('-v', 'commit=true', '-v', 'fixtures=true', '-f', 'db/seed/run_seed.sql'))

if ($ready) {
    # ---------------- Part A ----------------
    Invoke-Step 'Part A - capacity rules, sequential (CAP-01..CAP-08)' $VerifyDb @('-f', 'db/tests/system/03_capacity_sequential.sql') | Out-Null

    # ---------------- Part B ----------------
    if (Invoke-Step 'Part B - concurrency setup' $VerifyDb @('-f', 'db/tests/system/03_concurrency_setup.sql')) {
        $scenarios = (& $Psql -X -U postgres -d $VerifyDb -At -F '|' -c "SELECT test_id, name, array_length(modes,1), lock_key, iso, hold_s FROM p9cc.scenario ORDER BY test_id" 2>&1 | ConvertTo-Text) |
                     Where-Object { $_ -match '\|' }
        foreach ($line in $scenarios) {
            $f = $line.Split('|'); $tid = $f[0]; $name = $f[1]; $n = [int]$f[2]; $key = $f[3]; $iso = $f[4]; $hold = $f[5]
            Write-Log @('', "================ Race $tid $name : $n connections, $iso, hold $hold s ================")
            $here = (Get-Location).Path
            $ctl = Start-Job -ScriptBlock $JobScript -ArgumentList $here, $env:PGPASSWORD, $Psql, $VerifyDb,
                     @('-v', "test_id=$tid", '-v', "lock_key=$key", '-v', "racers=$n", '-v', 'ON_ERROR_STOP=1', '-f', 'db/tests/system/03_controller.sql')
            # wait until the controller really holds the barrier, otherwise racers could slip through
            $deadline = (Get-Date).AddSeconds(30); $held = $false
            while ((Get-Date) -lt $deadline) {
                if ((Get-Scalar "SELECT count(*) FROM pg_locks WHERE locktype='advisory' AND granted AND mode='ExclusiveLock' AND objid=$key") -eq '1') { $held = $true; break }
                Start-Sleep -Milliseconds 200
            }
            if (-not $held) {
                Write-Log @("Barrier for $tid never closed - scenario NOT run")
                Write-Log (Receive-Job $ctl -Wait); Remove-Job $ctl
                $Results.Add([pscustomobject]@{ Step = "Race $tid barrier"; Database = $VerifyDb; Result = 'FAIL'; ExitCode = -1 })
                continue
            }
            $racers = @()
            for ($i = 1; $i -le $n; $i++) {
                $racers += Start-Job -ScriptBlock $JobScript -ArgumentList $here, $env:PGPASSWORD, $Psql, $VerifyDb,
                           @('-v', "test_id=$tid", '-v', "racer=$i", '-v', "lock_key=$key", '-v', "iso=$iso", '-v', "hold=$hold", '-f', 'db/tests/system/03_racer.sql')
            }
            Wait-Job -Job (@($ctl) + $racers) -Timeout 180 | Out-Null
            Write-Log @('--- controller ---'); Write-Log (Receive-Job $ctl)
            $i = 0
            foreach ($j in $racers) { $i++; Write-Log @("--- racer $i ---"); Write-Log (Receive-Job $j | Where-Object { $_ -match 'racer|ERROR|could not|WARNING' }) }
            $stuck = @((@($ctl) + $racers) | Where-Object { $_.State -eq 'Running' }).Count
            Remove-Job -Job (@($ctl) + $racers) -Force
            $Results.Add([pscustomobject]@{ Step = "Race $tid $name ($n connections)"; Database = $VerifyDb;
                                            Result = $(if ($stuck -eq 0) { 'RAN' } else { 'TIMEOUT' }); ExitCode = $stuck })
        }
        Invoke-Step 'Part B - verdicts (CC-1..CC-6, CC-G)' $VerifyDb @('-f', 'db/tests/system/03_concurrency_result.sql') | Out-Null
    }
}

if (-not $KeepDb) { Invoke-Step 'Drop verification DB' 'postgres' @('-c', "DROP DATABASE IF EXISTS $VerifyDb") | Out-Null }

Write-Log @('', '================ SUMMARY ================')
Write-Log ($Results | Format-Table -AutoSize | Out-String -Width 200).Split("`n")
$failed = @($Results | Where-Object { $_.Result -notin @('PASS', 'RAN') }).Count
Write-Log @("Steps: $($Results.Count)   Not passed: $failed",
            'Race steps say RAN (not PASS): their verdicts are in the "Part B - verdicts" step.',
            "Finished: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')", "Log: $Log")
