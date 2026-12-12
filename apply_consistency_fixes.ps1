# =====================================================================
# apply_consistency_fixes.ps1  - one-off, run from the repository root:
#   powershell -ExecutionPolicy Bypass -File .\apply_consistency_fixes.ps1
# 1. fetches branch fix/consistency-audit from consistency-audit.bundle and checks it out
# 2. backs up the akoma database (pg_dump), then applies db/dev_changes/007
# 3. runs the full regression db\tests\system\run_attendance.ps1 and, only if
#    it passes, commits the new result logs on fix/consistency-audit
# Stops at the first failure. Nothing is pushed. Delete this file afterwards.
# =====================================================================
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
function Fail($msg) { Write-Host "STOPPED: $msg" -ForegroundColor Red; exit 1 }
function Ok($msg)   { Write-Host "OK: $msg" -ForegroundColor Green }

# ---------- PostgreSQL tools (same search as the project's runners) ----------
$bin = $null
$cmd = Get-Command psql -ErrorAction SilentlyContinue
if ($cmd) { $bin = Split-Path $cmd.Source }
if (-not $bin) {
    $found = Get-ChildItem 'C:\Program Files\PostgreSQL\*\bin\psql.exe' -ErrorAction SilentlyContinue |
             Sort-Object FullName -Descending | Select-Object -First 1
    if ($found) { $bin = Split-Path $found.FullName }
}
if (-not $bin) { Fail 'psql.exe not found (add PostgreSQL bin to PATH)' }
$psql = Join-Path $bin 'psql.exe'; $pgdump = Join-Path $bin 'pg_dump.exe'

# ---------- 1. branch from the bundle ----------
if (-not (Test-Path .\consistency-audit.bundle)) { Fail 'consistency-audit.bundle is not in the repository root' }
$dirty = git status --porcelain --untracked-files=no
if ($dirty) { git status --short; Fail 'the working tree has uncommitted changes to tracked files; commit or stash them first' }
git bundle verify .\consistency-audit.bundle | Out-Null
if ($LASTEXITCODE -ne 0) { Fail 'bundle verification failed (commit 1501acd must exist locally)' }
git fetch .\consistency-audit.bundle fix/consistency-audit:fix/consistency-audit
if ($LASTEXITCODE -ne 0) { Fail 'git fetch from the bundle failed' }
git checkout fix/consistency-audit
if ($LASTEXITCODE -ne 0) { Fail 'git checkout fix/consistency-audit failed' }
Remove-Item .\consistency-audit.bundle
Ok "on branch $(git branch --show-current) at $(git rev-parse --short HEAD)"

# ---------- 2. backup, then 007 ----------
if (-not $env:PGPASSWORD) {
    $sec = Read-Host 'postgres password' -AsSecureString
    $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
}
$backup = Join-Path $env:USERPROFILE ("akoma_backup_{0}.dump" -f (Get-Date -Format 'yyyyMMdd_HHmm'))
& $pgdump -U postgres -h localhost -Fc -f $backup akoma
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $backup)) { Fail 'pg_dump of akoma failed; 007 was NOT applied' }
Ok "backup written to $backup  (restore: pg_restore -U postgres -d akoma --clean $backup)"
& $psql -U postgres -h localhost -d akoma -v ON_ERROR_STOP=1 -f db/dev_changes/007_consistency_fixes.sql
if ($LASTEXITCODE -ne 0) { Fail '007 failed; it runs in one transaction, so akoma is unchanged' }
Ok '007 applied to akoma'

# ---------- 3. full regression ----------
$before = @(Get-ChildItem db\tests\results\*.txt | ForEach-Object Name)
powershell -ExecutionPolicy Bypass -File db\tests\system\run_attendance.ps1
$code = $LASTEXITCODE
$new = @(Get-ChildItem db\tests\results\*.txt | Where-Object { $before -notcontains $_.Name })
$main = $new | Where-Object Name -like 'system_attendance_*' | Select-Object -First 1
if (-not $main) { Fail 'no new system_attendance_*.txt log was written' }
$summary = Select-String -Path $main.FullName -Pattern 'Steps: \d+\s+Not passed: (\d+)' | Select-Object -Last 1
if (-not $summary) { Fail "could not read the summary of $($main.Name)" }
$notPassed = [int]$summary.Matches[0].Groups[1].Value
Write-Host $summary.Line
if ($notPassed -ne 0) { Fail "$notPassed step(s) not passed - read $($main.Name). Nothing committed." }
Ok "full regression: 0 not passed ($($main.Name))"

git add -- ($new | ForEach-Object { 'db/tests/results/' + $_.Name })
git commit -m "test(verification): PostgreSQL 18 regression after 007 (consistency audit) - $($main.Name), 0 not passed"
if ($LASTEXITCODE -ne 0) { Fail 'git commit of the result logs failed' }
Ok "committed $($new.Count) log file(s). Nothing was pushed. You can now delete apply_consistency_fixes.ps1."
