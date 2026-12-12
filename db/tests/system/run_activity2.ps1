# =====================================================================
# Phase 9 - Activity 2 - schema integrity
#   1. (re)creates the THROW-AWAY database akoma_verify (the only database
#      this script creates or drops; the real database "akoma" is not used)
#   2. builds it with db/schema/00_build_all.sql and seeds it (checks C1-C11)
#   3. RE-EXECUTES the Phase 6 catalogue and constraint suites (S1-S8, V1,
#      K01-K33, R1-R11) - prior evidence is re-verified, not trusted
#   4. runs the new Phase 9 suite db/tests/system/02_schema_integrity.sql
#   5. drops akoma_verify
# Output: db/tests/results/system_activity2_<timestamp>.txt (UTF-8)
# Run from the repository root:
#   powershell -ExecutionPolicy Bypass -File db\tests\system\run_activity2.ps1
#   (add -KeepDb to keep akoma_verify for inspection afterwards)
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
# An empty password makes every psql call fail with "fe_sendauth: no password supplied".
# Pasting into the hidden prompt can silently deliver nothing on Windows: type it instead.
if ([string]::IsNullOrEmpty($env:PGPASSWORD)) {
    Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
    throw 'No password received (empty input). Re-run and TYPE the postgres password - pasting into the hidden prompt can fail.'
}

New-Item -ItemType Directory -Force 'db\tests\results' | Out-Null
$Log = "db\tests\results\system_activity2_$(Get-Date -Format 'yyyy-MM-dd_HHmm').txt"
$Results = New-Object System.Collections.Generic.List[object]

function Write-Log([string[]]$Lines) {
    $Lines | ForEach-Object { Write-Host $_ }
    $Lines | Out-File -FilePath $Log -Append -Encoding utf8
}

# psql writes NOTICE/ERROR to stderr; PowerShell wraps those lines as
# ErrorRecords, so they are turned back into plain text (no NativeCommandError noise).
function Invoke-Step([string]$Name, [string]$Db, [string[]]$PsqlArgs) {
    Write-Log @('', "================ $Name  [database: $Db] ================")
    $ErrorActionPreference = 'Continue'
    $out = & $Psql -X -U postgres -d $Db -v ON_ERROR_STOP=1 @PsqlArgs 2>&1 | ForEach-Object {
        if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" }
    }
    $code = $LASTEXITCODE
    if ($out) { Write-Log $out }
    $status = if ($code -eq 0) { 'PASS' } else { 'FAIL' }
    $Results.Add([pscustomobject]@{ Step = $Name; Database = $Db; Result = $status; ExitCode = $code })
    return ($code -eq 0)
}

Write-Log @('Akoma Fitness Studio - Phase 9 Activity 2 (schema integrity)',
            "Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')", "psql: $Psql",
            "Git commit: $(git rev-parse --short HEAD 2>$null)  branch: $(git rev-parse --abbrev-ref HEAD 2>$null)")

# Pre-check: stop BEFORE touching anything if psql cannot connect (Phase 9 run 1 lesson).
if (-not (Invoke-Step 'Connection check + server version' 'postgres' @('-Atc', 'SELECT version()'))) {
    Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
    Write-Log @('', 'STOPPED: cannot connect as postgres - nothing was executed. Check the password / that PostgreSQL is running, then re-run.', "Log: $Log")
    exit 1
}
Invoke-Step 'Drop old verification DB (if any)' 'postgres' @('-c', "DROP DATABASE IF EXISTS $VerifyDb") | Out-Null
Invoke-Step 'Create verification DB'            'postgres' @('-c', "CREATE DATABASE $VerifyDb") | Out-Null

if (Invoke-Step 'DB-01 Build schema (00_build_all.sql)' $VerifyDb @('-f', 'db/schema/00_build_all.sql')) {
    if (Invoke-Step 'DB-01 Seed + checks C1-C11 (run_seed.sql)' $VerifyDb @('-v', 'commit=true', '-v', 'fixtures=true', '-f', 'db/seed/run_seed.sql')) {
        Invoke-Step 'Re-run Phase 6 S1-S8 catalogue'                     $VerifyDb @('-f', 'db/tests/verify/01_catalogue.sql') | Out-Null
        Invoke-Step 'Re-run Phase 6 V1, K01-K33, R1-R11'                 $VerifyDb @('-f', 'db/tests/verify/02_constraints_and_keys.sql') | Out-Null
        Invoke-Step 'Phase 9 DB-02..DB-11 (02_schema_integrity.sql)'     $VerifyDb @('-P', 'pager=off', '-f', 'db/tests/system/02_schema_integrity.sql') | Out-Null
    }
}

if (-not $KeepDb) {
    Invoke-Step 'Drop verification DB' 'postgres' @('-c', "DROP DATABASE IF EXISTS $VerifyDb") | Out-Null
}

Write-Log @('', '================ SUMMARY ================')
Write-Log ($Results | Format-Table -AutoSize | Out-String -Width 200).Split("`n")
$failed = @($Results | Where-Object { $_.Result -ne 'PASS' }).Count
Write-Log @("Steps: $($Results.Count)   Failed: $failed",
            'A FAIL on the Phase 9 step means at least one test row says FAIL - read the results table, not just this line.',
            "Finished: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')", "Log: $Log")
