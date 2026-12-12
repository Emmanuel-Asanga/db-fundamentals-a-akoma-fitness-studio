#!/usr/bin/env bash
# =====================================================================
# 14_room_deactivation_race.sh  (OBS-22 for rooms; evaluation issue 7)
# Two-connection race between the two room-availability rules
# (16_history_rules.sql, AMB-01):
#   (1) trg_class_session_room_available - a scheduled session is never given
#       an INACTIVE room (AK010)
#   (2) trg_room_deactivation_guard      - a room with future scheduled
#       sessions cannot be deactivated (AK010)
# The business rule both protect: never an INACTIVE room with a FUTURE
# SCHEDULED session. Same method as 13_trainer_deactivation_race.sh:
# two independent psql sessions, A (deactivates the room) and B (schedules a
# session in it), fed statement by statement, so the interleaving is fixed:
#   R7r-1 deactivate first: A updates (uncommitted) -> B inserts -> A commits -> B commits
#   R7r-2 schedule first:   B inserts (uncommitted) -> A updates -> B commits -> A commits
# Finished or waiting for a lock is read from pg_stat_activity, never guessed.
#
# Usage (superuser, throw-away database only; never akoma):
#   PGHOST=localhost PGUSER=postgres bash db/tests/system/14_room_deactivation_race.sh <throwaway_db>
# Each scenario creates its own room and trainer ("RACE ..."), so nothing
# existing is changed. Exit code 0 = both orders kept the rule, the first
# operation committed and the second was refused with AK010.
# =====================================================================
set -u

DB="${1:?usage: $0 <throwaway database>}"
if [ "$DB" = "akoma" ]; then
    echo "Refusing to run against akoma: this test commits rows. Use a throw-away database." >&2
    exit 2
fi

OUT="$(mktemp -d)"
FAILS=0

q() { psql -X -q -At -v ON_ERROR_STOP=1 -d "$DB" -c "$1"; }

ACTOR=$(q "SELECT staff_id FROM akoma.staff WHERE role = 'owner' AND is_active ORDER BY staff_id LIMIT 1")
CTYPE=$(q "SELECT class_type_id FROM akoma.class_type WHERE name = 'TEST FIXTURE - empty session'")
[ -n "$ACTOR" ] && [ -n "$CTYPE" ] || { echo "Missing owner staff row or TEST FIXTURE class type: is $DB a seeded build?" >&2; exit 2; }

# A new active trainer, committed, with no sessions.
new_trainer() {
    q "BEGIN;
       SELECT akoma.set_actor_staff($ACTOR);
       WITH s AS (INSERT INTO akoma.staff (full_name, role) VALUES ('RACE trainer $1 ' || clock_timestamp(), 'general') RETURNING staff_id)
       INSERT INTO akoma.trainer (trainer_id) SELECT staff_id FROM s RETURNING trainer_id;
       COMMIT;" | grep -E '^[0-9]+$'
}

# A new active room, committed, with no sessions.
new_room() {
    q "BEGIN; SELECT akoma.set_actor_staff($ACTOR);
       INSERT INTO akoma.room (name) VALUES ('RACE room $1 ' || clock_timestamp()) RETURNING room_id;
       COMMIT;" | grep -E '^[0-9]+$'
}

# "<state>|<Lock or empty>|<first 30 chars of the last query>" of the session with this application_name.
# (An idle session waits on the client, wait_event_type 'Client'; only a lock wait matters here.)
state_of() {
    q "SELECT coalesce((SELECT state || '|' || CASE WHEN wait_event_type = 'Lock' THEN 'Lock' ELSE '' END || '|' || left(query, 30)
                        FROM pg_stat_activity WHERE application_name = '$1' AND datname = current_database()), 'gone')"
}

# Waits (up to 20 s) until the session's state matches the regex; prints the state.
wait_for() {
    local s
    for _ in $(seq 1 200); do
        s=$(state_of "$1")
        if [[ "$s" =~ $2 ]]; then echo "$s"; return 0; fi
        sleep 0.1
    done
    echo "TIMEOUT($s)"
    return 1
}

# Finished = idle in a transaction (possibly aborted) with this statement as the last query.
done_re() { echo "^idle in transaction[^|]*\\|\\|$1"; }
BLOCKED_RE='^active\|Lock\|'

open_session() {   # $1 = fd number, $2 = application_name
    eval "exec $1> >(PGAPPNAME=$2 psql -X -d \"$DB\" > \"$OUT/$2.out\" 2>&1)"
    echo '\set VERBOSITY verbose' >&"$1"
}

verdict() {   # $1 = test id, $2 = room id, $3 = description, $4 = B observation
    local active n
    active=$(q "SELECT is_active FROM akoma.room WHERE room_id = $2")
    n=$(q "SELECT count(*) FROM akoma.class_session WHERE room_id = $2 AND status = 'scheduled' AND starts_at > now()")
    local a_err b_err
    a_err=$(grep -m1 -oE 'ERROR: +[0-9A-Z]{5}: .{0,90}' "$OUT/$5.out" || true)
    b_err=$(grep -m1 -oE 'ERROR: +[0-9A-Z]{5}: .{0,90}' "$OUT/$6.out" || true)
    echo "  lock wait     : $4"
    echo "  A (deactivate): ${a_err:-committed}"
    echo "  B (schedule)  : ${b_err:-committed}"
    echo "  final state   : room active = $active, future scheduled sessions = $n"
    # $7 = which side must be refused (A or B); the other side must commit.
    local refused kept
    if [ "$7" = "A" ]; then refused=$a_err; kept=$b_err; else refused=$b_err; kept=$a_err; fi
    if [ "$active" = "f" ] && [ "$n" -gt 0 ]; then
        echo "  $1 FAIL  $3: inactive room $2 holds $n future scheduled session(s)"
        FAILS=$((FAILS + 1))
    elif [[ "$refused" != *"AK010:"* ]] || [ -n "$kept" ]; then
        echo "  $1 FAIL  $3: rule kept, but expected the first operation to commit and side $7 to be refused with AK010"
        FAILS=$((FAILS + 1))
    else
        echo "  $1 PASS  $3: rule kept; first operation committed, side $7 refused with AK010"
    fi
}

# $1 = trainer (new per scenario, so the trainer rules never interfere), $2 = days ahead, $3 = room
INSERT_SQL() { echo "INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id) VALUES ($CTYPE, $1, date_trunc('hour', now()) + interval '$2 days', date_trunc('hour', now()) + interval '$2 days 1 hour', 5, 'in_person', $ACTOR, $3);"; }
UPDATE_SQL() { echo "UPDATE akoma.room SET is_active = false WHERE room_id = $1;"; }

echo "14_room_deactivation_race on $DB ($(q "SELECT current_setting('server_version')")) at $(date '+%Y-%m-%d %H:%M:%S')"

# ---------------- R7r-1: deactivate first ----------------
T1=$(new_trainer r7r1); R1=$(new_room r7r1)
A=roomrace_a_$$_1; B=roomrace_b_$$_1
open_session 3 "$A"; open_session 4 "$B"
echo "BEGIN; SELECT akoma.set_actor_staff($ACTOR);" >&3
echo "BEGIN; SELECT akoma.set_actor_staff($ACTOR);" >&4
wait_for "$A" "$(done_re SELECT)" >/dev/null; wait_for "$B" "$(done_re SELECT)" >/dev/null
UPDATE_SQL "$R1" >&3
s=$(wait_for "$A" "$(done_re UPDATE)")
echo "R7r-1 deactivate first (room $R1)"
echo "  step 1 A update, not committed: $s"
INSERT_SQL "$T1" 4300 "$R1" >&4
s=$(wait_for "$B" "$(done_re INSERT)|$BLOCKED_RE")
case "$s" in active*) obs="B insert WAITED for A's lock";; *) obs="B insert did NOT wait";; esac
echo "  step 2 B insert: $s"
echo "COMMIT;" >&3
wait_for "$A" "$(done_re COMMIT)|^idle\|\|COMMIT" >/dev/null
wait_for "$B" "$(done_re INSERT)" >/dev/null
echo "COMMIT;" >&4
wait_for "$B" "^idle\|\|(COMMIT|ROLLBACK)" >/dev/null
exec 3>&- 4>&-
wait_for "$A" "^gone$" >/dev/null; wait_for "$B" "^gone$" >/dev/null
verdict R7r-1 "$R1" "deactivate first" "$obs" "$A" "$B" B

# ---------------- R7r-2: schedule first ----------------
T2=$(new_trainer r7r2); R2=$(new_room r7r2)
A=roomrace_a_$$_2; B=roomrace_b_$$_2
open_session 3 "$A"; open_session 4 "$B"
echo "BEGIN; SELECT akoma.set_actor_staff($ACTOR);" >&3
echo "BEGIN; SELECT akoma.set_actor_staff($ACTOR);" >&4
wait_for "$A" "$(done_re SELECT)" >/dev/null; wait_for "$B" "$(done_re SELECT)" >/dev/null
INSERT_SQL "$T2" 4301 "$R2" >&4
s=$(wait_for "$B" "$(done_re INSERT)")
echo "R7r-2 schedule first (room $R2)"
echo "  step 1 B insert, not committed: $s"
UPDATE_SQL "$R2" >&3
s=$(wait_for "$A" "$(done_re UPDATE)|$BLOCKED_RE")
case "$s" in active*) obs="A update WAITED for B's lock";; *) obs="A update did NOT wait";; esac
echo "  step 2 A update: $s"
echo "COMMIT;" >&4
wait_for "$B" "^idle\|\|(COMMIT|ROLLBACK)" >/dev/null
wait_for "$A" "$(done_re UPDATE)" >/dev/null
echo "COMMIT;" >&3
wait_for "$A" "^idle\|\|(COMMIT|ROLLBACK)" >/dev/null
exec 3>&- 4>&-
wait_for "$A" "^gone$" >/dev/null; wait_for "$B" "^gone$" >/dev/null
verdict R7r-2 "$R2" "schedule first" "$obs" "$A" "$B" A

echo "RESULT: $FAILS of 2 orders broke the rule"
rm -rf "$OUT"
[ "$FAILS" -eq 0 ]
