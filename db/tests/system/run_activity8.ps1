# =====================================================================
# Phase 9 - Activity 8 - integration and edge cases
#   1. (re)creates the THROW-AWAY database akoma_verify, builds and seeds it
#   2. E-D01 schema drift: fingerprints (READ ONLY) of the REAL database akoma
#      and of the fresh build are written to db/tests/results and compared
#   3. N-01..N-10, E-01..E-08: member-notes privacy and remaining edge cases
#      (08_notes_and_edges.sql, in akoma_verify)
#   4. I-01..I-06: Java -> DAO -> JDBC -> PostgreSQL integration tests
#      (SystemIntegrationTest) against akoma_verify, via environment variables
#   5. drops akoma_verify
# The real akoma is only READ (fingerprint, read-only session); nothing in it changes.
# Output: db/tests/results/system_activity8_<timestamp>.txt (+ 2 fingerprint files)
# Run from the repository root (type the postgres password, do not paste it):
#   powershell -ExecutionPolicy Bypass -File db\tests\system\run_activity8.ps1   [-KeepDb] [-RealDb akoma]
# =====================================================================
param([string]$Psql, [switch]$KeepDb, [string]$RealDb = 'akoma')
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
$Log = Join-Path (Get-Location).Path "db\tests\results\system_activity8_$(Get-Date -Format 'yyyy-MM-dd_HHmm').txt"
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
Write-Log @('Akoma Fitness Studio - Phase 9 Activity 8 (integration and edge cases)',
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
         (Invoke-Step 'Seed + checks C1-C12 (run_seed.sql)' $VerifyDb @('-v', 'commit=true', '-v', 'fixtures=true', '-f', 'db/seed/run_seed.sql'))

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

if ($ready) {
    # ---------- 2. schema drift: real database vs fresh build (both READ ONLY) ----------
    $stamp = Get-Date -Format 'yyyy-MM-dd_HHmm'
    $fpFresh = Join-Path (Get-Location).Path "db\tests\results\system_activity8_fingerprint_fresh_build_$stamp.txt"
    $fpReal  = Join-Path (Get-Location).Path "db\tests\results\system_activity8_fingerprint_$($RealDb)_$stamp.txt"
    $ErrorActionPreference = 'Continue'
    $fresh = @(& $Psql -X -U postgres -d $VerifyDb -At -f 'db/tests/system/08_fingerprint.sql' 2>&1 | ConvertTo-Text)
    $codeFresh = $LASTEXITCODE
    $real  = @(& $Psql -X -U postgres -d $RealDb   -At -f 'db/tests/system/08_fingerprint.sql' 2>&1 | ConvertTo-Text)
    $codeReal = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    [IO.File]::WriteAllLines($fpFresh, [string[]]$fresh)
    [IO.File]::WriteAllLines($fpReal,  [string[]]$real)
    if ($codeFresh -ne 0 -or $codeReal -ne 0) {
        Add-Check "E-D01 schema of real '$RealDb' = fresh build (BLOCKED: fingerprint could not run)" $false (@("exit codes: fresh $codeFresh, real $codeReal") + ($real | Select-Object -First 5))
    } else {
        $diff = @(Compare-Object -ReferenceObject $fresh -DifferenceObject $real)
        $detail = @("fingerprint lines: fresh build $($fresh.Count), $RealDb $($real.Count); differences: $($diff.Count)",
                    "files: $fpFresh", "       $fpReal")
        $detail += ($diff | ForEach-Object { $(if ($_.SideIndicator -eq '<=') { '  only in fresh build : ' } else { "  only in $RealDb : " }) + $_.InputObject })
        Add-Check "E-D01 schema of real '$RealDb' = fresh build from db/schema (columns, constraints, indexes, triggers, function bodies, grants)" ($diff.Count -eq 0) $detail
    }

    # ---------- 3a. notes privacy and edge cases (SQL) ----------
    Invoke-Step 'N-01..N-10 notes privacy, E-01..E-08 edge cases (08_notes_and_edges.sql)' $VerifyDb @('-f', 'db/tests/system/08_notes_and_edges.sql') | Out-Null

    # ---------- 3. environment for Java: URL from your .env, database switched to akoma_verify ----------
    $baseUrl = $env:AKOMA_DB_URL
    if (-not $baseUrl -and (Test-Path 'java\.env')) {
        $line = Get-Content 'java\.env' | Where-Object { $_ -match '^\s*AKOMA_DB_URL\s*=' } | Select-Object -First 1
        if ($line) { $baseUrl = ($line -split '=', 2)[1].Trim().Trim('"', "'") }
    }
    $verifyUrl = if ($baseUrl) { $baseUrl -replace '/[^/?]+(?=\?|$)', "/$VerifyDb" } else { $null }
    $q = "SELECT (SELECT staff_id FROM akoma.staff WHERE role = 'front_desk' AND is_active ORDER BY staff_id LIMIT 1) || ' ' ||" +
         " (SELECT t.trainer_id FROM akoma.trainer t JOIN akoma.staff s ON s.staff_id = t.trainer_id WHERE s.full_name = 'Comfort A.') || ' ' ||" +
         " (SELECT class_type_id FROM akoma.class_type WHERE name = 'TEST FIXTURE - empty session')"
    $ids = ((& $Psql -X -U postgres -d $VerifyDb -At -c $q 2>&1 | ConvertTo-Text | Select-Object -First 1) -split ' ')
    if (-not $verifyUrl -or $ids.Count -ne 3) {
        Add-Check 'Java environment for akoma_verify' $false @("AKOMA_DB_URL from java/.env: '$baseUrl'; ids: '$($ids -join ' ')'",
            'Cannot continue: java/.env must contain AKOMA_DB_URL, AKOMA_DB_USER, AKOMA_DB_PASSWORD (see OBS-03).')
    } else {
        $env:AKOMA_DB_URL = $verifyUrl
        $env:AKOMA_DEMO_ACTOR_STAFF_ID = $ids[0]; $env:AKOMA_DEMO_TRAINER_ID = $ids[1]; $env:AKOMA_DEMO_CLASS_TYPE_ID = $ids[2]
        Add-Check 'Java environment for akoma_verify' $true @("AKOMA_DB_URL=$verifyUrl  (user and password still come from java/.env; never printed)",
            "AKOMA_DEMO_ACTOR_STAFF_ID=$($ids[0])  AKOMA_DEMO_TRAINER_ID=$($ids[1])  AKOMA_DEMO_CLASS_TYPE_ID=$($ids[2])")

        $mvn = (Get-Command mvn -ErrorAction SilentlyContinue).Source
        if (-not $mvn) { Add-Check 'Maven found' $false @('mvn not on PATH') }
        else {
            Push-Location java
            try {
                # ---------- 4. all tests ----------
                if (Test-Path 'target\surefire-reports') { Remove-Item 'target\surefire-reports' -Recurse -Force }
                Invoke-Native 'mvn test - integration tests (SystemIntegrationTest)' $mvn @('-B', 'test', '-Dtest=SystemIntegrationTest', '-Dsurefire.failIfNoSpecifiedTests=false', '-Dmaven.test.redirectTestOutputToFile=true') $null | Out-Null
                $rows = @()
                foreach ($f in Get-ChildItem 'target\surefire-reports\TEST-*.xml' -ErrorAction SilentlyContinue) {
                    [xml]$x = Get-Content $f.FullName -Raw
                    foreach ($tc in $x.testsuite.testcase) {
                        $fail = if ($tc.failure) { $tc.failure } elseif ($tc.error) { $tc.error } else { $null }
                        $msg = if ($fail) { ("" + $fail.message) -replace '\s+', ' ' } else { '' }
                        if ($msg.Length -gt 150) { $msg = $msg.Substring(0, 150) }
                        $rows += [pscustomobject]@{ Class = ($tc.classname -replace '^.*\.', ''); Test = $tc.name;
                                                     Result = $(if ($fail) { 'FAIL' } elseif ($tc.skipped) { 'SKIP' } else { 'PASS' }); Message = $msg }
                    }
                }
                Write-Log @('', '================ Per-test results (from target/surefire-reports) ================')
                Write-Log ($rows | Sort-Object Class, Test | Format-Table -AutoSize -Wrap | Out-String -Width 260).Split("`n")
                $byClass = $rows | Group-Object Class | ForEach-Object { "$($_.Name): $(@($_.Group | Where-Object Result -eq 'PASS').Count) PASS / $(@($_.Group | Where-Object Result -eq 'FAIL').Count) FAIL" }
                Write-Log (@('Totals per class:') + $byClass + @("ALL: $($rows.Count) tests, $(@($rows | Where-Object Result -eq 'PASS').Count) PASS, $(@($rows | Where-Object Result -eq 'FAIL').Count) FAIL"))

                Write-Log @('', '================ Lines printed by the tests ================')
                Write-Log (Get-ChildItem 'target\surefire-reports\*-output.txt' -ErrorAction SilentlyContinue | ForEach-Object { Get-Content $_.FullName } | Where-Object { $_ -match '^\[(I-|R|REVIEW)' })
            } finally { Pop-Location }
        }
        Remove-Item Env:AKOMA_DB_URL, Env:AKOMA_DEMO_ACTOR_STAFF_ID, Env:AKOMA_DEMO_TRAINER_ID, Env:AKOMA_DEMO_CLASS_TYPE_ID -ErrorAction SilentlyContinue

        # ---------- 4. after the JVM has exited: nothing left behind on the server ----------
        Start-Sleep -Seconds 2
        $left  = (& $Psql -X -U postgres -d $VerifyDb -At -c "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND application_name IN ('akoma-dal','p9-observer','p9-holder','p9-locker')" 2>&1 | ConvertTo-Text | Select-Object -First 1)
        $locks = (& $Psql -X -U postgres -d $VerifyDb -At -c "SELECT count(*) FROM pg_locks l JOIN pg_stat_activity a USING (pid) WHERE a.application_name IN ('akoma-dal','p9-observer','p9-holder','p9-locker')" 2>&1 | ConvertTo-Text | Select-Object -First 1)
        Add-Check 'R-X01 after the JVM exited: application sessions left on the server' ($left -eq '0') @("sessions: $left (expected 0)")
        Add-Check 'R-X02 after the JVM exited: locks held by application sessions' ($locks -eq '0') @("locks: $locks (expected 0)")
    }
}

if (-not $KeepDb) { Invoke-Step 'Drop verification DB' 'postgres' @('-c', "DROP DATABASE IF EXISTS $VerifyDb") | Out-Null }

Write-Log @('', '================ SUMMARY ================')
Write-Log ($Results | Format-Table -AutoSize | Out-String -Width 200).Split("`n")
$failed = @($Results | Where-Object { $_.Result -ne 'PASS' }).Count
Write-Log @("Steps: $($Results.Count)   Not passed: $failed",
            'Predicted: E-D01 PASS or a listed difference to review; SQL step 15 PASS + 3 REVIEW; Java 6/6 PASS.',
            "Finished: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')", "Log: $Log")
