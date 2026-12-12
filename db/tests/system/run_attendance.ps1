# =====================================================================
# Improvement beyond the brief - attendance tracking: tests, change-script
# rehearsal and full regression
#   A. fresh build (with db/schema/20_attendance.sql) + seed, then
#      10_attendance_tests.sql (rules, controls, outcomes, reports) and the
#      Activity 9 defect retests; prints sql/attendance_report.sql on the seed
#   B. rehearsal of db/dev_changes/004_attendance_tracking.sql: build the
#      schema of the last commit (git HEAD, without attendance), seed it, apply
#      004 -> fingerprint must equal the fresh build (A); a second run must be
#      refused; the attendance tests must pass on the migrated database
#   C. regression: the Phase 6 suite and the runners of Activities 2-8
# Only akoma_verify is created and dropped. The real akoma is only READ (Phase 6
# read-only checks, Activity 8 fingerprint). This script does NOT apply 004 to it.
# Output: db/tests/results/system_attendance_<timestamp>.txt (+ one log per suite)
# Run from the repository root (type the postgres password once):
#   powershell -ExecutionPolicy Bypass -File db\tests\system\run_attendance.ps1   [-SkipRegression]
# =====================================================================
param([string]$Psql, [switch]$SkipRegression)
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
# absolute path: the script runs Maven from java\ (Push-Location)
$Log = Join-Path (Get-Location).Path "db\tests\results\system_attendance_$(Get-Date -Format 'yyyy-MM-dd_HHmm').txt"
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
Write-Log @('Akoma Fitness Studio - Attendance improvement (tests, change-script rehearsal, full regression)',
            "Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')", "psql: $Psql",
            "Git commit: $(git rev-parse --short HEAD 2>$null)  branch: $(git rev-parse --abbrev-ref HEAD 2>$null)")

if (-not (Invoke-Step 'Connection check + server version' 'postgres' @('-Atc', 'SELECT version()'))) {
    Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
    Write-Log @('', 'STOPPED: cannot connect as postgres - nothing was executed.', "Log: $Log")
    exit 1
}
function Invoke-Native([string]$Name, [string]$Exe, [string[]]$NativeArgs, [string]$ExpectText) {
    Write-Log @('', "================ $Name ================")
    $ErrorActionPreference = 'Continue'
    $out = & $Exe @NativeArgs 2>&1 | ConvertTo-Text
    $code = $LASTEXITCODE
    if ($out) { Write-Log $out }
    $ok = ($code -eq 0)
    if ($ExpectText) { $ok = $ok -and (($out -join "`n") -match [regex]::Escape($ExpectText)) }
    $Results.Add([pscustomobject]@{ Step = $Name; Database = $VerifyDb; Result = $(if ($ok) { 'PASS' } else { 'FAIL' }); ExitCode = $code })
    return $ok
}
function Add-Check([string]$Name, [bool]$Ok, [string[]]$Detail) {
    Write-Log (@('', "================ $Name -> $(if ($Ok) { 'PASS' } else { 'FAIL' }) ================") + $Detail)
    $Results.Add([pscustomobject]@{ Step = $Name; Database = '-'; Result = $(if ($Ok) { 'PASS' } else { 'FAIL' }); ExitCode = 0 })
}


function New-VerifyDb {
    Invoke-Step 'Drop old verification DB (if any)' 'postgres' @('-c', "DROP DATABASE IF EXISTS $VerifyDb") | Out-Null
    Invoke-Step 'Create verification DB'            'postgres' @('-c', "CREATE DATABASE $VerifyDb") | Out-Null
}
function Get-Fingerprint([string]$Db) {
    $ErrorActionPreference = 'Continue'
    $fp = @(& $Psql -X -U postgres -d $Db -At -f 'db/tests/system/08_fingerprint.sql' 2>&1 | ConvertTo-Text)
    return ,$fp
}

# ======================= A. retests on a fresh corrected build =======================
Write-Log @('', '#################### PART A - attendance tests on a fresh build ####################')
New-VerifyDb
$freshFp = @()
if ((Invoke-Step 'A Build schema incl. 20_attendance.sql (00_build_all.sql)' $VerifyDb @('-f', 'db/schema/00_build_all.sql')) -and
    (Invoke-Step 'A Seed + checks C1-C12 (run_seed.sql)' $VerifyDb @('-v', 'commit=true', '-v', 'fixtures=true', '-f', 'db/seed/run_seed.sql'))) {
    $freshFp = Get-Fingerprint $VerifyDb
    Write-Log @("fresh-build fingerprint: $($freshFp.Count) lines")
    Invoke-Step 'A Attendance report on the seed, February 2025 (sql/attendance_report.sql)' $VerifyDb @('-v', 'att_from=2025-02-01', '-v', 'att_to=2025-03-01', '-f', 'sql/attendance_report.sql') | Out-Null
    Invoke-Step 'A AT/AO/AR/AX attendance tests (10_attendance_tests.sql)' $VerifyDb @('-f', 'db/tests/system/10_attendance_tests.sql') | Out-Null
    Invoke-Step 'A Attendance report after the tests, around today (sql/attendance_report.sql)' $VerifyDb @('-v', "att_from=$((Get-Date).AddDays(-1).ToString('yyyy-MM-dd'))", '-v', "att_to=$((Get-Date).AddDays(2).ToString('yyyy-MM-dd'))", '-f', 'sql/attendance_report.sql') | Out-Null
    Invoke-Step 'A Activity 9 defect retests still pass (09_defect_retests.sql)' $VerifyDb @('-f', 'db/tests/system/09_defect_retests.sql') | Out-Null
    Invoke-Step 'A Consistency-audit retests (11_consistency_retests.sql)' $VerifyDb @('-f', 'db/tests/system/11_consistency_retests.sql') | Out-Null
    Invoke-Step 'A Review fixes: rooms, booking rules, member delete, Q2 (12_review_fixes_tests.sql)' $VerifyDb @('-f', 'db/tests/system/12_review_fixes_tests.sql') | Out-Null
    Invoke-Step 'A Privacy and audit fixes: erasure, audit login (15_privacy_fixes_tests.sql)' $VerifyDb @('-f', 'db/tests/system/15_privacy_fixes_tests.sql') | Out-Null
}

# ======================= B. change-script rehearsal =======================
Write-Log @('', '#################### PART B - rehearsal of db/dev_changes/004 on a build WITHOUT attendance (git HEAD) ####################')
$headDir = Join-Path ([IO.Path]::GetTempPath()) ('akoma_head_schema_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $headDir | Out-Null
$headCommit = (git rev-parse --short HEAD 2>$null)
$files = @(git ls-tree --name-only HEAD db/schema/ 2>$null)
foreach ($f in $files) {
    $text = (git show "HEAD:$f" 2>$null) -join "`n"
    [IO.File]::WriteAllText((Join-Path $headDir (Split-Path $f -Leaf)), $text + "`n")
}
Write-Log @("Schema without attendance exported from git HEAD $($headCommit): $($files.Count) files -> $headDir")
New-VerifyDb
if ((Invoke-Step "B Build schema of HEAD $headCommit (no attendance)" $VerifyDb @('-f', (Join-Path $headDir '00_build_all.sql'))) -and
    (Invoke-Step 'B Seed + checks C1-C12 (run_seed.sql)' $VerifyDb @('-v', 'commit=true', '-v', 'fixtures=true', '-f', 'db/seed/run_seed.sql'))) {
  $headHas = (& $Psql -X -U postgres -d $VerifyDb -Atc "SELECT to_regclass('akoma.attendance') IS NOT NULL" 2>$null)
  if ($headHas -eq 't') {
    # TD-03: once 004 is committed, git HEAD already contains attendance - a rehearsal of 004 on HEAD is meaningless.
    Write-Log @('', '================ B rehearsal -> SKIPPED ================',
                "git HEAD $headCommit already contains attendance (004 is committed), so there is nothing to rehearse.",
                'The rehearsal evidence is the run made before the commit (system_attendance_2026-12-12_0002.txt: B-1..B-5 PASS, 0 differences).')
    $Results.Add([pscustomobject]@{ Step = 'B rehearsal of 004 (not applicable: HEAD already contains it)'; Database = '-'; Result = 'SKIPPED'; ExitCode = 0 })
  } elseif ($freshFp.Count -eq 0) {
    Add-Check 'B rehearsal (BLOCKED: no fresh-build fingerprint from part A)' $false @('see part A')
  } else {
    $before = Get-Fingerprint $VerifyDb
    $diffBefore = @(Compare-Object -ReferenceObject $freshFp -DifferenceObject $before)
    Add-Check 'B-1 HEAD build differs from the build with attendance (the rehearsal is meaningful)' ($diffBefore.Count -gt 0) @("differing fingerprint lines before the change script: $($diffBefore.Count)")
    Invoke-Step 'B-2 apply db/dev_changes/004_attendance_tracking.sql' $VerifyDb @('-f', 'db/dev_changes/004_attendance_tracking.sql') | Out-Null
    $after = Get-Fingerprint $VerifyDb
    $diffAfter = @(Compare-Object -ReferenceObject $freshFp -DifferenceObject $after)
    $detail = @("fingerprint lines: fresh build $($freshFp.Count), migrated $($after.Count); differences: $($diffAfter.Count)")
    $detail += ($diffAfter | ForEach-Object { $(if ($_.SideIndicator -eq '<=') { '  only in fresh build : ' } else { '  only in migrated    : ' }) + $_.InputObject })
    Add-Check 'B-3 migrated database = fresh build with attendance (fingerprint)' (($diffAfter.Count -eq 0) -and ($freshFp.Count -gt 0)) $detail
    Write-Log @('', '================ B-4 apply the change script a SECOND time (must be refused, nothing changed) ================')
    $ErrorActionPreference = 'Continue'
    $second = @(& $Psql -X -U postgres -d $VerifyDb -v ON_ERROR_STOP=1 -f 'db/dev_changes/004_attendance_tracking.sql' 2>&1 | ConvertTo-Text)
    $code2 = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    Write-Log $second
    $same = @(Compare-Object -ReferenceObject $after -DifferenceObject (Get-Fingerprint $VerifyDb)).Count -eq 0
    Add-Check 'B-4 second run refused and schema unchanged' (($code2 -ne 0) -and (($second -join ' ') -match 'already been applied') -and $same) @("exit code $code2; schema unchanged: $same")
    Invoke-Step 'B-5 attendance tests on the MIGRATED database' $VerifyDb @('-f', 'db/tests/system/10_attendance_tests.sql') | Out-Null
  }
}
Remove-Item -Recurse -Force $headDir -ErrorAction SilentlyContinue
Invoke-Step 'Drop verification DB' 'postgres' @('-c', "DROP DATABASE IF EXISTS $VerifyDb") | Out-Null

# ======================= C. regression: every earlier suite =======================
$suites = @(
    @('C Phase 6 suite (run_verification.ps1)',            'db\tests\run_verification.ps1'),
    @('C Activity 2 schema integrity',                     'db\tests\system\run_activity2.ps1'),
    @('C Activity 3 capacity and concurrency',             'db\tests\system\run_activity3.ps1'),
    @('C Activity 4 history and audit',                    'db\tests\system\run_activity4.ps1'),
    @('C Activity 5 business queries',                     'db\tests\system\run_activity5.ps1'),
    @('C Activity 6 Java JDBC CRUD',                       'db\tests\system\run_activity6.ps1'),
    @('C Activity 7 resource management',                  'db\tests\system\run_activity7.ps1'),
    @('C Activity 8 integration and edge cases',           'db\tests\system\run_activity8.ps1'))
if ($SkipRegression) {
    Write-Log @('', 'PART C skipped (-SkipRegression).')
} else {
    Write-Log @('', '#################### PART C - regression: every earlier suite, unchanged runners ####################')
    $ps = (Get-Process -Id $PID).Path
    foreach ($s in $suites) {
        Write-Log @('', "================ $($s[0])  [$($s[1])] ================")
        $ErrorActionPreference = 'Continue'
        $out = @(& $ps -NoProfile -ExecutionPolicy Bypass -File $s[1] 2>&1 | ConvertTo-Text)
        $code = $LASTEXITCODE
        $ErrorActionPreference = 'Stop'
        $sum  = @($out | Where-Object { $_ -match '^(Steps: |Log: )' })
        $nonPass = @($out | Where-Object { $_ -match '\s(FAIL|BLOCKED)\s+\d+\s*$' })
        Write-Log ($sum + ($nonPass | ForEach-Object { '  not passed: ' + $_.Trim() }))
        $line = ($sum | Where-Object { $_ -match '^Steps: ' } | Select-Object -Last 1)
        $ok = $false
        if ($line -match '(Not passed|Failed): (\d+)') { $ok = ([int]$Matches[2] -eq 0) }
        $Results.Add([pscustomobject]@{ Step = $s[0]; Database = 'own log'; Result = $(if ($ok) { 'PASS' } elseif ($line) { 'FAIL' } else { 'BLOCKED' }); ExitCode = $code })
    }
}

Write-Log @('', '================ SUMMARY ================')
Write-Log ($Results | Format-Table -AutoSize | Out-String -Width 220).Split("`n")
$failed = @($Results | Where-Object { $_.Result -notin @('PASS', 'SKIPPED') }).Count
Write-Log @("Steps: $($Results.Count)   Not passed: $failed",
            'Predicted: every step PASS once db/dev_changes/006 and 007 have been applied to the real akoma. Before 007, "C Activity 8"',
            '           (E-D01) lists the new trg_class_session_rules body and the class_session comment as differences. Read each suite''s own log.',
            "Finished: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')", "Log: $Log")
Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
