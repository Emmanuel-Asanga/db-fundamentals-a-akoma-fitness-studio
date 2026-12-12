#!/usr/bin/env bash
# =====================================================================
# Pre-submission cross-check (D-01..D-14) for any PostgreSQL >= 16, run
# with bash (Linux, macOS, Git Bash). Windows users: the PowerShell
# runners (run_attendance.ps1 etc.) remain the main evidence on PG 18.
#   1. fresh build + seed (C1-C12) in a throw-away database akoma_verify
#   2. every SQL suite: Phase 6 (verify/01, 02, 13_, 18_), Phase 9
#      (02, 03, 04, 08, 09, 10, 11, 12), each on a fresh copy of the seeded build
#   3. the official business queries
#   4. db/dev_changes/006 rehearsed on a build of the PREVIOUS schema
#      (git HEAD) -> fingerprint must equal the fresh build; 2nd run refused
#   5. db/dev_changes/007 rehearsed on a build of the schema at a git ref
#      (REHEARSE_007_FROM, default 1501acd) -> fingerprint equal; 2nd run refused
#   6. db/dev_changes/008 (grading-review fixes) rehearsed the same way on the
#      schema at REHEARSE_008_FROM (default 35cf794), then 12_ on the result
#   009 (trainer race lock, OBS-22) is applied after 008 in steps 5 and 6 and
#   must be refused before 008 and on a second run; the two-connection race
#   test 13_trainer_deactivation_race.sh runs on the fresh build (step 2)
#   and on the migrated database (step 6)
#   010 (room race lock, OBS-22 for rooms) is applied after 009 in steps 5
#   and 6 and must be refused before 009 and on a second run;
#   14_room_deactivation_race.sh runs in the same two places as 13_
#   011 (anonymising erases notes) follows 010 in the same way; the suite
#   15_privacy_fixes_tests.sql runs on the fresh build and the migrated one
#   012 (audit_log.session_login) follows 011 in the same way; on the
#   migrated database the audit rows written before 012 must keep NULL
#   013 (legacy names/e-mails blanked) follows 012; in step 6 the legacy copy
#   is first reloaded from data/*.csv (as a database seeded before 013 holds
#   it), then 013 must blank it and a second run must change nothing
#   014 (rooms required, staff own login) must be refused while the legacy
#   copy still holds names (before 013), then follows 013, changes no
#   existing session, and is refused on a second run
# Only akoma_verify, akoma_ps_tpl and akoma_ps_head are created and dropped.
# Usage (repository root):  PGUSER=postgres bash db/tests/system/run_presubmission.sh
# Output: db/tests/results/presubmission_<timestamp>.txt
# =====================================================================
set -u
cd "$(dirname "$0")/../../.."
LOG="db/tests/results/presubmission_$(date -u +%Y-%m-%d_%H%M).txt"
P="psql -X -v ON_ERROR_STOP=1 -P pager=off"
FAILS=0
say() { echo "$@" | tee -a "$LOG"; }
step() {  # step NAME DB ARGS...
  local name=$1 db=$2; shift 2
  local out rc; out=$($P -d "$db" "$@" 2>&1); rc=$?
  local pass fail; pass=$(grep -cE '^ *[A-Z][A-Za-z0-9.-]* *\|[^|]*\| *PASS *\||NOTICE:  PASS' <<<"$out"); fail=$(grep -cE '^ *[A-Z][A-Za-z0-9.-]* *\|[^|]*\| *FAIL *\||FAIL [A-Z]' <<<"$out")
  { echo; echo "================ $name [rc=$rc, PASS rows=$pass, FAIL rows=$fail] ================"; echo "$out"; } >> "$LOG"
  printf '%-62s rc=%s  PASS=%-4s FAIL=%s\n' "$name" "$rc" "$pass" "$fail" | tee -a "$LOG.summary"
  [ "$rc" -ne 0 ] && FAILS=$((FAILS+1))
  return $rc
}
fresh() {  # copy the seeded template into akoma_verify (database settings are not copied, so set the time zone again)
  $P -d postgres -qc "DROP DATABASE IF EXISTS akoma_verify" -c "CREATE DATABASE akoma_verify TEMPLATE akoma_ps_tpl" \
     -c "ALTER DATABASE akoma_verify SET timezone TO 'Africa/Accra'" >/dev/null 2>&1
}
: > "$LOG"; : > "$LOG.summary"
say "Akoma Fitness Studio - pre-submission cross-check"
say "Started: $(date -u '+%Y-%m-%d %H:%M:%S UTC')   git: $(git rev-parse --short HEAD 2>/dev/null) (+ uncommitted changes: $(git status --porcelain 2>/dev/null | grep -vc '^??'))"
say "Server: $($P -d postgres -Atc 'SELECT version()')"

$P -d postgres -qc "DROP DATABASE IF EXISTS akoma_ps_tpl" -c "CREATE DATABASE akoma_ps_tpl" >/dev/null 2>&1
step "1 Build schema (00_build_all.sql)" akoma_ps_tpl -q -f db/schema/00_build_all.sql || { say "STOP: build failed"; exit 1; }
step "1 Seed + checks C1-C12 (run_seed.sql, fixtures)" akoma_ps_tpl -v commit=true -v fixtures=true -f db/seed/run_seed.sql || { say "STOP: seed failed"; exit 1; }

for f in db/tests/verify/01_catalogue.sql db/tests/verify/02_constraints_and_keys.sql db/tests/13_booking_rules_checks.sql \
         db/tests/18_history_audit_privileges_checks.sql \
         db/tests/system/02_schema_integrity.sql db/tests/system/03_capacity_sequential.sql db/tests/system/04_history_audit.sql \
         db/tests/system/08_notes_and_edges.sql db/tests/system/09_defect_retests.sql db/tests/system/10_attendance_tests.sql \
         db/tests/system/11_consistency_retests.sql db/tests/system/12_review_fixes_tests.sql \
         db/tests/system/15_privacy_fixes_tests.sql; do
  fresh; step "2 $f" akoma_verify -f "$f"
done
race() {  # race LABEL [SCRIPT]: a two-connection race test (default 13_ trainer) on akoma_verify; its output goes to the log
  local out; if out=$(bash "${2:-db/tests/system/13_trainer_deactivation_race.sh}" akoma_verify 2>&1); then say "$1 -> PASS"; else say "$1 -> FAIL Race: an order broke the rule (see log)"; FAILS=$((FAILS+1)); fi
  echo "$out" >> "$LOG"
}
fresh; race "2 db/tests/system/13_trainer_deactivation_race.sh (two connections, both orders)"
fresh; race "2 db/tests/system/14_room_deactivation_race.sh (two connections, both orders)" db/tests/system/14_room_deactivation_race.sh
fresh; step "3 Official sql/business_queries.sql" akoma_verify -f sql/business_queries.sql

# 4. rehearsal of 006 on the previous schema (git HEAD)
if git cat-file -e HEAD:db/schema/00_build_all.sql 2>/dev/null && ! git show HEAD:db/schema/16_history_rules.sql | grep -q trg_class_session_delete_rules; then
  tmp=$(mktemp -d); for f in $(git ls-tree --name-only HEAD db/schema/); do git show "HEAD:$f" > "$tmp/$(basename "$f")"; done
  $P -d postgres -qc "DROP DATABASE IF EXISTS akoma_ps_head" -c "CREATE DATABASE akoma_ps_head" >/dev/null 2>&1
  step "4 Build PREVIOUS schema (git HEAD)" akoma_ps_head -q -f "$tmp/00_build_all.sql"
  step "4 Seed it (seed scripts of this checkout)" akoma_ps_head -q -v commit=true -v fixtures=true -f db/seed/run_seed.sql
  step "4 Apply db/dev_changes/006_pre_submission_fixes.sql" akoma_ps_head -q -f db/dev_changes/006_pre_submission_fixes.sql
  if $P -d akoma_ps_head -q -f db/dev_changes/006_pre_submission_fixes.sql >/dev/null 2>&1; then say "4 Second run of 006 -> FAIL (accepted)"; FAILS=$((FAILS+1)); else say "4 Second run of 006 -> refused as designed (PASS)"; fi
  fresh
  d=$(diff <($P -d akoma_ps_head -At -f db/tests/system/08_fingerprint.sql) <($P -d akoma_verify -At -f db/tests/system/08_fingerprint.sql) | grep '^[<>]')
  n=$(grep -c . <<<"$d"); say "4 Fingerprint migrated vs fresh build: $n difference(s) $([ "$n" -eq 0 ] && echo PASS || echo FAIL)"; [ -n "$d" ] && say "$d"
  [ "$n" -ne 0 ] && FAILS=$((FAILS+1))
  $P -d postgres -qc "DROP DATABASE IF EXISTS akoma_ps_head" >/dev/null 2>&1; rm -rf "$tmp"
else
  say "4 Rehearsal of 006 SKIPPED: git HEAD already contains it (nothing to rehearse)"
fi
# 5. rehearsal of 007 on the schema as it was before it (consistency audit)
REF=${REHEARSE_007_FROM:-1501acd}
if [ -f db/dev_changes/007_consistency_fixes.sql ] && git cat-file -e "$REF:db/schema/00_build_all.sql" 2>/dev/null \
   && ! git show "$REF:db/schema/16_history_rules.sql" | grep -q 'rescheduled into the future'; then
  tmp=$(mktemp -d); for f in $(git ls-tree --name-only "$REF" db/schema/); do git show "$REF:$f" > "$tmp/$(basename "$f")"; done
  $P -d postgres -qc "DROP DATABASE IF EXISTS akoma_ps_head" -c "CREATE DATABASE akoma_ps_head" >/dev/null 2>&1
  step "5 Build schema at $REF (before 007)" akoma_ps_head -q -f "$tmp/00_build_all.sql"
  step "5 Seed it (seed scripts of this checkout)" akoma_ps_head -q -v commit=true -v fixtures=true -f db/seed/run_seed.sql
  step "5 Apply db/dev_changes/007_consistency_fixes.sql" akoma_ps_head -q -f db/dev_changes/007_consistency_fixes.sql
  if $P -d akoma_ps_head -q -f db/dev_changes/007_consistency_fixes.sql >/dev/null 2>&1; then say "5 Second run of 007 -> FAIL (accepted)"; FAILS=$((FAILS+1)); else say "5 Second run of 007 -> refused as designed (PASS)"; fi
  # a database this old also needs every later change script before it can equal a fresh build
  [ -f db/dev_changes/008_review_fixes.sql ] && step "5 Then apply db/dev_changes/008_review_fixes.sql" akoma_ps_head -q -f db/dev_changes/008_review_fixes.sql
  [ -f db/dev_changes/009_trainer_race_lock.sql ] && step "5 Then apply db/dev_changes/009_trainer_race_lock.sql" akoma_ps_head -q -f db/dev_changes/009_trainer_race_lock.sql
  [ -f db/dev_changes/010_room_race_lock.sql ] && step "5 Then apply db/dev_changes/010_room_race_lock.sql" akoma_ps_head -q -f db/dev_changes/010_room_race_lock.sql
  [ -f db/dev_changes/011_anonymise_erases_notes.sql ] && step "5 Then apply db/dev_changes/011_anonymise_erases_notes.sql" akoma_ps_head -q -f db/dev_changes/011_anonymise_erases_notes.sql
  [ -f db/dev_changes/012_audit_session_login.sql ] && step "5 Then apply db/dev_changes/012_audit_session_login.sql" akoma_ps_head -q -f db/dev_changes/012_audit_session_login.sql
  [ -f db/dev_changes/013_redact_legacy_names_emails.sql ] && step "5 Then apply db/dev_changes/013_redact_legacy_names_emails.sql" akoma_ps_head -q -f db/dev_changes/013_redact_legacy_names_emails.sql
  [ -f db/dev_changes/014_rooms_required_staff_login.sql ] && step "5 Then apply db/dev_changes/014_rooms_required_staff_login.sql" akoma_ps_head -q -f db/dev_changes/014_rooms_required_staff_login.sql
  fresh
  d=$(diff <($P -d akoma_ps_head -At -f db/tests/system/08_fingerprint.sql) <($P -d akoma_verify -At -f db/tests/system/08_fingerprint.sql) | grep '^[<>]')
  n=$(grep -c . <<<"$d"); say "5 Fingerprint migrated vs fresh build: $n difference(s) $([ "$n" -eq 0 ] && echo PASS || echo FAIL)"; [ -n "$d" ] && say "$d"
  [ "$n" -ne 0 ] && FAILS=$((FAILS+1))
  # the harness runs only in a database named akoma_verify: rename the migrated copy
  $P -d postgres -qc "DROP DATABASE IF EXISTS akoma_verify" -c "ALTER DATABASE akoma_ps_head RENAME TO akoma_verify" >/dev/null 2>&1
  step "5 11_consistency_retests.sql on the MIGRATED database" akoma_verify -f db/tests/system/11_consistency_retests.sql
  $P -d postgres -qc "DROP DATABASE IF EXISTS akoma_ps_head" >/dev/null 2>&1; rm -rf "$tmp"
else
  say "5 Rehearsal of 007 SKIPPED: $REF already contains it, or 007 is missing"
fi
# 6. rehearsal of 008 on the schema as it was before the grading-review fixes
REF8=${REHEARSE_008_FROM:-35cf794}
if [ -f db/dev_changes/008_review_fixes.sql ] && git cat-file -e "$REF8:db/schema/00_build_all.sql" 2>/dev/null \
   && ! git cat-file -e "$REF8:db/schema/08a_room.sql" 2>/dev/null; then
  tmp=$(mktemp -d); for f in $(git ls-tree --name-only "$REF8" db/schema/); do git show "$REF8:$f" > "$tmp/$(basename "$f")"; done
  $P -d postgres -qc "DROP DATABASE IF EXISTS akoma_ps_head" -c "CREATE DATABASE akoma_ps_head" >/dev/null 2>&1
  step "6 Build schema at $REF8 (before 008)" akoma_ps_head -q -f "$tmp/00_build_all.sql"
  step "6 Seed it (seed scripts of this checkout)" akoma_ps_head -q -v commit=true -v fixtures=true -f db/seed/run_seed.sql
  if [ -f db/dev_changes/009_trainer_race_lock.sql ]; then
    if $P -d akoma_ps_head -q -f db/dev_changes/009_trainer_race_lock.sql >/dev/null 2>&1; then say "6 009 before 008 -> FAIL (accepted)"; FAILS=$((FAILS+1)); else say "6 009 before 008 -> refused as designed (PASS)"; fi
  fi
  step "6 Apply db/dev_changes/008_review_fixes.sql" akoma_ps_head -q -f db/dev_changes/008_review_fixes.sql
  if $P -d akoma_ps_head -q -f db/dev_changes/008_review_fixes.sql >/dev/null 2>&1; then say "6 Second run of 008 -> FAIL (accepted)"; FAILS=$((FAILS+1)); else say "6 Second run of 008 -> refused as designed (PASS)"; fi
  if [ -f db/dev_changes/010_room_race_lock.sql ]; then
    if $P -d akoma_ps_head -q -f db/dev_changes/010_room_race_lock.sql >/dev/null 2>&1; then say "6 010 before 009 -> FAIL (accepted)"; FAILS=$((FAILS+1)); else say "6 010 before 009 -> refused as designed (PASS)"; fi
  fi
  if [ -f db/dev_changes/009_trainer_race_lock.sql ]; then
    step "6 Then apply db/dev_changes/009_trainer_race_lock.sql" akoma_ps_head -q -f db/dev_changes/009_trainer_race_lock.sql
    if $P -d akoma_ps_head -q -f db/dev_changes/009_trainer_race_lock.sql >/dev/null 2>&1; then say "6 Second run of 009 -> FAIL (accepted)"; FAILS=$((FAILS+1)); else say "6 Second run of 009 -> refused as designed (PASS)"; fi
  fi
  if [ -f db/dev_changes/011_anonymise_erases_notes.sql ]; then
    if $P -d akoma_ps_head -q -f db/dev_changes/011_anonymise_erases_notes.sql >/dev/null 2>&1; then say "6 011 before 010 -> FAIL (accepted)"; FAILS=$((FAILS+1)); else say "6 011 before 010 -> refused as designed (PASS)"; fi
  fi
  if [ -f db/dev_changes/012_audit_session_login.sql ]; then
    if $P -d akoma_ps_head -q -f db/dev_changes/012_audit_session_login.sql >/dev/null 2>&1; then say "6 012 before 011 -> FAIL (accepted)"; FAILS=$((FAILS+1)); else say "6 012 before 011 -> refused as designed (PASS)"; fi
  fi
  if [ -f db/dev_changes/013_redact_legacy_names_emails.sql ]; then
    if $P -d akoma_ps_head -q -f db/dev_changes/013_redact_legacy_names_emails.sql >/dev/null 2>&1; then say "6 013 before 012 -> FAIL (accepted)"; FAILS=$((FAILS+1)); else say "6 013 before 012 -> refused as designed (PASS)"; fi
  fi
  if [ -f db/dev_changes/010_room_race_lock.sql ]; then
    step "6 Then apply db/dev_changes/010_room_race_lock.sql" akoma_ps_head -q -f db/dev_changes/010_room_race_lock.sql
    if $P -d akoma_ps_head -q -f db/dev_changes/010_room_race_lock.sql >/dev/null 2>&1; then say "6 Second run of 010 -> FAIL (accepted)"; FAILS=$((FAILS+1)); else say "6 Second run of 010 -> refused as designed (PASS)"; fi
  fi
  if [ -f db/dev_changes/011_anonymise_erases_notes.sql ]; then
    step "6 Then apply db/dev_changes/011_anonymise_erases_notes.sql" akoma_ps_head -q -f db/dev_changes/011_anonymise_erases_notes.sql
    if $P -d akoma_ps_head -q -f db/dev_changes/011_anonymise_erases_notes.sql >/dev/null 2>&1; then say "6 Second run of 011 -> FAIL (accepted)"; FAILS=$((FAILS+1)); else say "6 Second run of 011 -> refused as designed (PASS)"; fi
  fi
  if [ -f db/dev_changes/012_audit_session_login.sql ]; then
    step "6 Then apply db/dev_changes/012_audit_session_login.sql" akoma_ps_head -q -f db/dev_changes/012_audit_session_login.sql
    if $P -d akoma_ps_head -q -f db/dev_changes/012_audit_session_login.sql >/dev/null 2>&1; then say "6 Second run of 012 -> FAIL (accepted)"; FAILS=$((FAILS+1)); else say "6 Second run of 012 -> refused as designed (PASS)"; fi
    # rows written before 012 must stay NULL (unknown), not take the login that ran the migration
    r=$($P -d akoma_ps_head -At -c "SELECT count(*) FILTER (WHERE session_login IS NULL) || ' ' || count(*) FILTER (WHERE session_login IS NOT NULL) FROM akoma.audit_log" 2>&1)
    if [ "${r%% *}" -gt 0 ] 2>/dev/null && [ "${r##* }" = "0" ]; then say "6 Audit rows written before 012: ${r%% *} NULL, 0 stamped (PASS)"; else say "6 Audit rows written before 012: '$r' (expected >0 NULL, 0 stamped) FAIL"; FAILS=$((FAILS+1)); fi
  fi
  if [ -f db/dev_changes/013_redact_legacy_names_emails.sql ]; then
    # put back the legacy copy as a database seeded before 013 holds it: raw CSV rows, notes and phones blanked (D-04)
    lg="SELECT (SELECT count(*) FROM legacy.class_bookings WHERE member_name IS NOT NULL OR member_email IS NOT NULL) || ' ' || (SELECT count(member_email) FROM legacy.plan_changes) || ' ' || (SELECT count(*) FROM legacy.class_bookings) || ' ' || (SELECT count(*) FROM legacy.plan_changes)"
    $P -d akoma_ps_head -q -c "TRUNCATE legacy.class_bookings, legacy.plan_changes" \
       -c "\copy legacy.class_bookings FROM 'data/class_bookings.csv' WITH (FORMAT csv, HEADER true)" \
       -c "\copy legacy.plan_changes FROM 'data/plan_changes.csv' WITH (FORMAT csv, HEADER true)" \
       -c "UPDATE legacy.class_bookings SET member_notes = NULL, member_phone = NULL" >/dev/null 2>&1
    say "6 Legacy copy before 013 (rows with name/e-mail, plan-change e-mails, rows, plan-change rows): $($P -d akoma_ps_head -At -c "$lg" 2>&1)"
    if [ -f db/dev_changes/014_rooms_required_staff_login.sql ]; then
      if $P -d akoma_ps_head -q -f db/dev_changes/014_rooms_required_staff_login.sql >/dev/null 2>&1; then say "6 014 before 013 -> FAIL (accepted)"; FAILS=$((FAILS+1)); else say "6 014 before 013 -> refused as designed (PASS)"; fi
    fi
    step "6 Then apply db/dev_changes/013_redact_legacy_names_emails.sql" akoma_ps_head -q -f db/dev_changes/013_redact_legacy_names_emails.sql
    r=$($P -d akoma_ps_head -At -c "$lg" 2>&1)
    if [ "$r" = "0 0 95 3" ]; then say "6 Legacy copy after 013: $r -> no names or e-mails, rows kept (PASS)"; else say "6 Legacy copy after 013: '$r' (expected '0 0 95 3') FAIL"; FAILS=$((FAILS+1)); fi
    o=$($P -d akoma_ps_head -v ON_ERROR_STOP=1 -f db/dev_changes/013_redact_legacy_names_emails.sql 2>&1)
    if [ $? -eq 0 ] && [ "$(grep -c '^UPDATE 0$' <<<"$o")" -eq 2 ]; then say "6 Second run of 013 -> 0 rows changed, as designed (PASS)"; else say "6 Second run of 013 -> FAIL: $o"; FAILS=$((FAILS+1)); fi
  fi
  if [ -f db/dev_changes/014_rooms_required_staff_login.sql ]; then
    # 014 invents no room: the sessions that had none keep none, and nothing else changes
    rq="SELECT count(*) FILTER (WHERE room_id IS NULL) || ' ' || count(*) || ' ' || md5(string_agg(session_id || ':' || coalesce(room_id::text, '-') || ':' || delivery_mode || ':' || status, ',' ORDER BY session_id)) FROM akoma.class_session"
    r0=$($P -d akoma_ps_head -At -c "$rq" 2>&1)
    step "6 Then apply db/dev_changes/014_rooms_required_staff_login.sql" akoma_ps_head -q -f db/dev_changes/014_rooms_required_staff_login.sql
    if $P -d akoma_ps_head -q -f db/dev_changes/014_rooms_required_staff_login.sql >/dev/null 2>&1; then say "6 Second run of 014 -> FAIL (accepted)"; FAILS=$((FAILS+1)); else say "6 Second run of 014 -> refused as designed (PASS)"; fi
    r1=$($P -d akoma_ps_head -At -c "$rq" 2>&1)
    if [ "$r0" = "$r1" ] && [ "${r0%% *}" -gt 0 ] 2>/dev/null; then say "6 Sessions after 014: ${r0%% *} without a room kept, none changed (PASS)"; else say "6 Sessions after 014: before '$r0', after '$r1' FAIL"; FAILS=$((FAILS+1)); fi
  fi
  fresh
  d=$(diff <($P -d akoma_ps_head -At -f db/tests/system/08_fingerprint.sql) <($P -d akoma_verify -At -f db/tests/system/08_fingerprint.sql) | grep '^[<>]')
  n=$(grep -c . <<<"$d"); say "6 Fingerprint migrated vs fresh build: $n difference(s) $([ "$n" -eq 0 ] && echo PASS || echo FAIL)"; [ -n "$d" ] && say "$d"
  [ "$n" -ne 0 ] && FAILS=$((FAILS+1))
  $P -d postgres -qc "DROP DATABASE IF EXISTS akoma_verify" -c "ALTER DATABASE akoma_ps_head RENAME TO akoma_verify" >/dev/null 2>&1
  step "6 12_review_fixes_tests.sql on the MIGRATED database" akoma_verify -f db/tests/system/12_review_fixes_tests.sql
  step "6 15_privacy_fixes_tests.sql on the MIGRATED database" akoma_verify -f db/tests/system/15_privacy_fixes_tests.sql
  race "6 13_trainer_deactivation_race.sh on the MIGRATED database"
  race "6 14_room_deactivation_race.sh on the MIGRATED database" db/tests/system/14_room_deactivation_race.sh
  $P -d postgres -qc "DROP DATABASE IF EXISTS akoma_ps_head" >/dev/null 2>&1; rm -rf "$tmp"
else
  say "6 Rehearsal of 008 SKIPPED: $REF8 already contains it, or 008 is missing"
fi
$P -d postgres -qc "DROP DATABASE IF EXISTS akoma_verify" -c "DROP DATABASE IF EXISTS akoma_ps_tpl" >/dev/null 2>&1
say ""; say "================ SUMMARY ================"; cat "$LOG.summary" >> "$LOG"; cat "$LOG.summary"; rm -f "$LOG.summary"
say "Steps not passed: $FAILS"; say "Finished: $(date -u '+%Y-%m-%d %H:%M:%S UTC')"; say "Log: $LOG"
exit $FAILS
