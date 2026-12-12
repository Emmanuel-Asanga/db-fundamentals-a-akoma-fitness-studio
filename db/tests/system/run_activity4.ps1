# =====================================================================
# Phase 9 - Activity 4 - historical data and audit
#   1. (re)creates the THROW-AWAY database akoma_verify, builds and seeds it
#      (the real database "akoma" is never opened)
#   2. runs db/tests/system/04_history_audit.sql (membership, booking and
#      price history; audit who / what / when; privileges of the app role)
#   3. drops akoma_verify
# Output: db/tests/results/system_activity4_<timestamp>.txt (UTF-8)
# Run from the repository root (type the password, do not paste it):
#   powershell -ExecutionPolicy Bypass -File db\tests\system\run_activity4.ps1   [-KeepDb]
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
$Log = "db\tests\results\system_activity4_$(Get-Date -Format 'yyyy-MM-dd_HHmm').txt"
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
Write-Log @('Akoma Fitness Studio - Phase 9 Activity 4 (historical data and audit)',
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
    Invoke-Step 'HIS-01..HIS-10 history and audit (04_history_audit.sql)' $VerifyDb @('-f', 'db/tests/system/04_history_audit.sql') | Out-Null
}

if (-not $KeepDb) { Invoke-Step 'Drop verification DB' 'postgres' @('-c', "DROP DATABASE IF EXISTS $VerifyDb") | Out-Null }

Write-Log @('', '================ SUMMARY ================')
Write-Log ($Results | Format-Table -AutoSize | Out-String -Width 200).Split("`n")
$failed = @($Results | Where-Object { $_.Result -ne 'PASS' }).Count
Write-Log @("Steps: $($Results.Count)   Not passed: $failed",
            'A FAIL on the test step means at least one result row says FAIL - read the results table, not just this line.',
            "Finished: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')", "Log: $Log")
