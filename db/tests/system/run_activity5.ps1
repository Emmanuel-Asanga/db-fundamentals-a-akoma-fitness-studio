# =====================================================================
# Phase 9 - Activity 5 - the five official business queries
#   1. (re)creates the THROW-AWAY database akoma_verify, builds and seeds it
#      (the real database "akoma" is never opened)
#   2. runs sql/business_queries.sql exactly as delivered (log only)
#   3. checks each query carries its one-line note ("-- Qn: ...")
#   4. extracts the 5 statements from that file and captures each result as
#      a table p9q.q<n>_<run>, for 10 runs (defaults, 2 extra client time
#      zones, Q4/Q5 parameter variations)
#   5. loads edge-case data (real triggers, nothing switched off) and
#      captures 3 more runs
#   6. 05_queries_verdicts.sql compares everything with an independent
#      answer from the raw CSV files and with hand-worked edge expectations
#   7. drops akoma_verify
# Output: db/tests/results/system_activity5_<timestamp>.txt (UTF-8)
# Run from the repository root (type the password, do not paste it):
#   powershell -ExecutionPolicy Bypass -File db\tests\system\run_activity5.ps1   [-KeepDb]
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
$Log = "db\tests\results\system_activity5_$(Get-Date -Format 'yyyy-MM-dd_HHmm').txt"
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
Write-Log @('Akoma Fitness Studio - Phase 9 Activity 5 (business queries)',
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
    $qfile = 'sql\business_queries.sql'
    $raw = [IO.File]::ReadAllText((Resolve-Path $qfile).Path)

    # 2. the delivered file, unchanged, with its own defaults (evidence that it runs as handed in)
    Invoke-Step 'Official sql/business_queries.sql run unchanged (defaults)' $VerifyDb @('-f', 'sql/business_queries.sql') | Out-Null

    # 3. one-line note per query (NFR-12 / RR-02)
    Write-Log @('', '================ BQ-08 one-line note per query ================')
    $noteLines = [regex]::Matches($raw, '(?m)^-- Q[1-5]: .+$') | ForEach-Object { $_.Value.TrimEnd("`r") }
    Write-Log $noteLines
    $noteIds = @($noteLines | ForEach-Object { $_.Substring(4, 1) } | Sort-Object -Unique) -join ','
    $notesOk = ($noteIds -eq '1,2,3,4,5')
    Write-Log @("Queries with a one-line note: $noteIds (expected 1,2,3,4,5) -> $(if ($notesOk) { 'PASS' } else { 'FAIL' })")
    $Results.Add([pscustomobject]@{ Step = 'BQ-08 one-line note per query'; Database = '-'; Result = $(if ($notesOk) { 'PASS' } else { 'FAIL' }); ExitCode = 0 })

    # 4. extract the 5 statements: drop comment lines and psql meta-commands, split on ';'
    $kept  = ($raw -split "`r?`n") | Where-Object { $_ -notmatch '^\s*--' -and $_ -notmatch '^\s*\\' }
    $stmts = @((($kept -join "`n") -split ';') | Where-Object { $_.Trim() -ne '' })
    Write-Log @('', "================ Extraction: $($stmts.Count) statements found in $qfile (expected 5) ================")
    if ($stmts.Count -ne 5) {
        $Results.Add([pscustomobject]@{ Step = 'Extract 5 statements'; Database = '-'; Result = 'FAIL'; ExitCode = $stmts.Count })
    } else {
        $sb = New-Object System.Text.StringBuilder
        [void]$sb.Append("-- GENERATED by run_activity5.ps1 from $qfile - do not edit`nCREATE SCHEMA IF NOT EXISTS p9q;`nSET TIME ZONE :'tz';`n")
        for ($i = 1; $i -le 5; $i++) {
            [void]$sb.Append("DROP TABLE IF EXISTS p9q.q$($i)_:run;`nCREATE TABLE p9q.q$($i)_:run AS SELECT row_number() OVER () AS rn, x.* FROM (`n$($stmts[$i-1])`n) AS x;`n")
        }
        $gen = 'db\tests\system\_generated_q_capture.sql'
        [IO.File]::WriteAllText((Join-Path (Get-Location).Path $gen), $sb.ToString())   # UTF-8 without BOM
        $Results.Add([pscustomobject]@{ Step = 'Extract 5 statements'; Database = '-'; Result = 'PASS'; ExitCode = 0 })

        $K = 'kwame.o@example.com'; $Y = 'yaa.b@example.com'; $A = 'Africa/Accra'
        $runs = @(
            @('base',  $A, $K, $Y, '2025-02-01'), @('tzE', 'Pacific/Kiritimati', $K, $Y, '2025-02-01'), @('tzW', 'Pacific/Pago_Pago', $K, $Y, '2025-02-01'),
            @('yaa13', $A, $K, $Y, '2025-02-13'), @('yaa14', $A, $K, $Y, '2025-02-14'), @('kw09', $A, $K, $K, '2025-02-09'), @('kw10', $A, $K, $K, '2025-02-10'),
            @('pre',   $A, $K, $Y, '2025-01-19'), @('nomem', $A, 'nobody@example.com', 'nobody@example.com', '2025-02-01'),
            @('upper', $A, 'KWAME.O@Example.COM', 'YAA.B@Example.COM', '2025-02-01'))
        $edgeRuns = @(@('edge', $A, $K, $Y, '2025-02-01'), @('edgeE', 'Pacific/Kiritimati', $K, $Y, '2025-02-01'), @('edgeW', 'Pacific/Pago_Pago', $K, $Y, '2025-02-01'))
        function Invoke-Capture($r) {
            Invoke-Step "Capture run '$($r[0])' (tz $($r[1]); Q4 $($r[2]); Q5 $($r[3]) on $($r[4]))" $VerifyDb @(
                '-q', '-v', "run=$($r[0])", '-v', "tz=$($r[1])", '-v', "member_email=$($r[2])", '-v', "q5_member_email=$($r[3])", '-v', "q5_on_date=$($r[4])", '-f', $gen) | Out-Null
        }
        foreach ($r in $runs) { Invoke-Capture $r }
        if (Invoke-Step 'Edge-case data (05_queries_edge_setup.sql, triggers ON)' $VerifyDb @('-f', 'db/tests/system/05_queries_edge_setup.sql')) {
            foreach ($r in $edgeRuns) { Invoke-Capture $r }
        }
        Invoke-Step 'BQ-00..BQ-07 verdicts (05_queries_verdicts.sql)' $VerifyDb @('-f', 'db/tests/system/05_queries_verdicts.sql') | Out-Null
    }
}

if (-not $KeepDb) { Invoke-Step 'Drop verification DB' 'postgres' @('-c', "DROP DATABASE IF EXISTS $VerifyDb") | Out-Null }

Write-Log @('', '================ SUMMARY ================')
Write-Log ($Results | Format-Table -AutoSize | Out-String -Width 200).Split("`n")
$failed = @($Results | Where-Object { $_.Result -ne 'PASS' }).Count
Write-Log @("Steps: $($Results.Count)   Not passed: $failed",
            'A FAIL on the test step means at least one result row says FAIL - read the results table, not just this line.',
            "Finished: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')", "Log: $Log")
