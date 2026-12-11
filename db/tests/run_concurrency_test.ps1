# =====================================================================
# run_concurrency_test.ps1 - automated "two people, last place" race.
#   1. cleanup + setup  : fresh test session tomorrow, capacity 1, 2 members
#   2. connection A     : background job; books the last place, holds it
#                         UNCOMMITTED for 8 s, then commits
#   3. connection B     : starts 2 s later; must WAIT for A's lock, then be
#                         refused with AK001 (session full)
#   4. cleanup          : removes ONLY the CONCURRENCY TEST rows
# Run from the repository root:
#   powershell -ExecutionPolicy Bypass -File db\tests\run_concurrency_test.ps1
# The password is asked once and kept only in this process's environment.
# =====================================================================
param([string]$Psql)   # optional: full path to psql.exe
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..\..')

# Locate psql.exe: -Psql argument, then PATH/alias, then the standard
# Windows install folders (highest PostgreSQL version first).
if (-not $Psql) {
    $cmd = Get-Command psql -ErrorAction SilentlyContinue
    if ($cmd) {
        if ($cmd.CommandType -eq 'Alias') { $Psql = $cmd.Definition } else { $Psql = $cmd.Source }
    }
}
if (-not $Psql) {
    $Psql = Get-ChildItem 'C:\Program Files\PostgreSQL\*\bin\psql.exe' -ErrorAction SilentlyContinue |
            Sort-Object { [int]($_.Directory.Parent.Name -replace '\D', '') } -Descending |
            Select-Object -First 1 -ExpandProperty FullName
}
if (-not $Psql -or -not (Test-Path $Psql)) {
    throw "psql.exe not found. Run: (Get-Command psql).Source  in your normal window and pass it with -Psql '<path>'"
}
Write-Host "Using psql: $Psql" -ForegroundColor DarkGray

if (-not $env:PGPASSWORD) {
    $secure = Read-Host 'Password for user postgres' -AsSecureString
    $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
        [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure))
}

Write-Host "`n===== 1. CLEANUP + SETUP =====" -ForegroundColor Cyan
& $Psql -U postgres -d akoma -f db\tests\13_concurrency_cleanup.sql
& $Psql -U postgres -d akoma -f db\tests\13_concurrency_setup.sql

Write-Host "`n===== 2. CONNECTION A (background) =====" -ForegroundColor Cyan
$root = (Get-Location).Path
$jobA = Start-Job -ScriptBlock {
    param($dir, $pw, $exe)
    Set-Location $dir
    $env:PGPASSWORD = $pw
    & $exe -U postgres -d akoma -f db\tests\13_concurrency_auto_a.sql 2>&1
} -ArgumentList $root, $env:PGPASSWORD, $Psql

Start-Sleep -Seconds 2

Write-Host "`n===== 3. CONNECTION B (should wait ~6 s, then AK001) =====" -ForegroundColor Cyan
& $Psql -U postgres -d akoma -f db\tests\13_concurrency_window_b.sql

Write-Host "`n===== OUTPUT OF CONNECTION A =====" -ForegroundColor Cyan
Receive-Job $jobA -Wait
Remove-Job $jobA

Write-Host "`n===== 4. CLEANUP =====" -ForegroundColor Cyan
& $Psql -U postgres -d akoma -f db\tests\13_concurrency_cleanup.sql
