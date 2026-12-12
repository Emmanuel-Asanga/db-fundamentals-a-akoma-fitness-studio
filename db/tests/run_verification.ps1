# =====================================================================
# run_verification.ps1 - Activity 8 final verification.
#   1. (re)creates a THROW-AWAY database akoma_verify   <- only this one is
#      dropped; the real database "akoma" is never modified
#   2. builds the schema from db/schema/00_build_all.sql (proves the scripts
#      alone are complete) and loads the seed (checks C1-C12)
#   3. runs the verification suite + the two-connection race
#   4. drops akoma_verify
#   5. read-only checks on the real database akoma
# Everything is written to db/tests/results/verification_<timestamp>.txt
# Run from the repository root:
#   powershell -ExecutionPolicy Bypass -File db\tests\run_verification.ps1 [-SkipIndexTest]
# =====================================================================
param([string]$Psql, [switch]$SkipIndexTest)
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..\..')
$VerifyDb = 'akoma_verify'          # the ONLY database this script drops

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

New-Item -ItemType Directory -Force 'db\tests\results' | Out-Null
$Log = "db\tests\results\verification_$(Get-Date -Format 'yyyy-MM-dd_HHmm').txt"
$Results = New-Object System.Collections.Generic.List[object]

function Write-Log([string[]]$Lines) {
    $Lines | ForEach-Object { Write-Host $_ }
    $Lines | Out-File -FilePath $Log -Append -Encoding utf8
}

# Runs psql directly (no cmd.exe) and records PASS/FAIL by psql's exit code.
# psql writes NOTICE/ERROR lines to stderr; "2>&1" merges them into the output.
# Windows PowerShell wraps each stderr line in an ErrorRecord, so error-action
# is relaxed inside this function and each record is turned back into text.
function Invoke-Step([string]$Name, [string]$Db, [string[]]$PsqlArgs) {
    Write-Log @('', "================ $Name  [database: $Db] ================")
    $ErrorActionPreference = 'Continue'
    $out = & $Psql -X -U postgres -d $Db -v ON_ERROR_STOP=1 @PsqlArgs 2>&1 | ForEach-Object {
        if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" }
    }
    $code = $LASTEXITCODE
    if ($out) { Write-Log $out }
    $status = if ($code -eq 0) { 'PASS' } else { 'FAIL' }
    $Results.Add([pscustomobject]@{ Step = $Name; Database = $Db; Result = $status })
    return ($code -eq 0)
}

Write-Log @("Akoma Fitness Studio - Phase 6 verification", "Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')", "psql: $Psql")

# ---- 1. fresh verification database ----
Invoke-Step 'Drop old verification DB (if any)' 'postgres' @('-c', "DROP DATABASE IF EXISTS $VerifyDb") | Out-Null
Invoke-Step 'Create verification DB'            'postgres' @('-c', "CREATE DATABASE $VerifyDb") | Out-Null

# ---- 2. build + seed ----
$built = Invoke-Step 'Build schema (00_build_all.sql)' $VerifyDb @('-f', 'db/schema/00_build_all.sql')
if ($built) {
    Invoke-Step 'Seed + checks C1-C12 (run_seed.sql)' $VerifyDb @('-v', 'commit=true', '-v', 'fixtures=true', '-f', 'db/seed/run_seed.sql') | Out-Null

    # ---- 3. suite ----
    Invoke-Step 'S1-S8 catalogue'                          $VerifyDb @('-f', 'db/tests/verify/01_catalogue.sql') | Out-Null
    Invoke-Step 'V1, K01-K33, R1-R11 constraints and keys' $VerifyDb @('-f', 'db/tests/verify/02_constraints_and_keys.sql') | Out-Null
    Invoke-Step 'R1-R12 booking and capacity rules'        $VerifyDb @('-f', 'db/tests/13_booking_rules_checks.sql') | Out-Null
    Invoke-Step 'S0, H1-H13, U1-U7, PV1-PV6 history, audit, privileges' $VerifyDb @('-f', 'db/tests/18_history_audit_privileges_checks.sql') | Out-Null

    # two-connection race for the last place
    if (Invoke-Step 'Race: setup (capacity 1)' $VerifyDb @('-f', 'db/tests/13_concurrency_setup.sql')) {
        $jobA = Start-Job -ScriptBlock {
            param($dir, $pw, $exe, $db)
            Set-Location $dir; $env:PGPASSWORD = $pw; $ErrorActionPreference = 'Continue'
            & $exe -X -U postgres -d $db -f db/tests/13_concurrency_auto_a.sql 2>&1 | ForEach-Object {
                if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" }
            }
        } -ArgumentList (Get-Location).Path, $env:PGPASSWORD, $Psql, $VerifyDb
        Start-Sleep -Seconds 2
        $sw = [Diagnostics.Stopwatch]::StartNew()
        Invoke-Step 'Race: connection B (must wait, then AK001)' $VerifyDb @('-f', 'db/tests/13_concurrency_window_b.sql') | Out-Null
        $sw.Stop()
        Write-Log @('', '---------------- output of connection A ----------------')
        Write-Log (Receive-Job $jobA -Wait)
        Remove-Job $jobA
        $waited = [math]::Round($sw.Elapsed.TotalSeconds, 1)
        $waitOk = $waited -ge 4
        Write-Log @("Connection B total run time: $waited s (expected >= 4 s: it had to wait for A's lock)")
        $Results.Add([pscustomobject]@{ Step = "Race: B waited for the lock ($waited s)"; Database = $VerifyDb; Result = $(if ($waitOk) { 'PASS' } else { 'FAIL' }) })
        Invoke-Step 'Race: result (exactly 1 booking)' $VerifyDb @('-f', 'db/tests/verify/03_race_result.sql') | Out-Null
    }

    if (-not $SkipIndexTest) {
        Invoke-Step 'Index plans with/without (19_index_checks.sql)' $VerifyDb @('-f', 'db/tests/19_index_checks.sql') | Out-Null
    }
}

# ---- 4. remove the throw-away database ----
Invoke-Step 'Drop verification DB' 'postgres' @('-c', "DROP DATABASE IF EXISTS $VerifyDb") | Out-Null

# ---- 5. real database, read only ----
Invoke-Step 'A1-A4 real database (READ ONLY)' 'akoma' @('-f', 'db/tests/verify/90_akoma_readonly.sql') | Out-Null

# ---- summary ----
Write-Log @('', '================ SUMMARY ================')
Write-Log ($Results | Format-Table -AutoSize | Out-String -Width 200).Split("`n")
$failed = @($Results | Where-Object { $_.Result -ne 'PASS' }).Count
Write-Log @("Steps: $($Results.Count)   Failed: $failed", "Finished: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')", "Log: $Log")
