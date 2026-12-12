#!/usr/bin/env bash
# =====================================================================
# 13_trainer_deactivation_race.sh  (OBS-22; evaluation issue 7)
# Two-connection race between the two trainer-availability rules
# (16_history_rules.sql, DEF-01):
#   (1) trg_class_session_trainer_available - a scheduled session needs an
#       active trainer (AK010)
#   (2) trg_trainer_deactivation_guard      - a trainer who leads future
#       scheduled sessions cannot be deactivated (AK010)
# The business rule both protect: never an INACTIVE trainer with a FUTURE
# SCHEDULED session.
#
# Two independent psql sessions, A (deactivates) and B (schedules), each fed
# statement by statement through a pipe, so the interleaving is fixed:
#   R7-1 deactivate first: A updates (uncommitted) -> B inserts -> A commits -> B commits
#   R7-2 schedule first:   B inserts (uncommitted) -> A updates -> B commits -> A commits
# Whether a statement has finished or is waiting for a lock is read from
# pg_stat_activity (state, wait_event_type, last query), never guessed from a
# fixed sleep. A blocked statement is allowed to finish when the other side
# commits; that is the intended outcome of a correct lock.
#
# Usage (superuser, throw-away database only; never akoma):
#   PGHOST=localhost PGUSER=postgres bash db/tests/system/13_trainer_deactivation_race.sh <throwaway_db>
# Each scenario creates its own trainer ("RACE trainer ..."), so nothing
# existing is changed. Exit code 0 = both orders kept the rule.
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
# An in-person session must name an active room (AMB-01, AK014): one committed room of this run's own,
# used on a different day by each race, so only the trainer rule is being raced here.
ROOM=$(q "BEGIN; SELECT akoma.set_actor_staff($ACTOR);
          INSERT INTO akoma.room (name) VALUES ('RACE room ' || clock_timestamp()) RETURNING room_id; COMMIT;" | grep -E '^[0-9]+$')
[ -n "$ROOM" ] || { echo "Could not create the race room in $DB" >&2; exit 2; }

# A new active trainer, committed, with no sessions.
new_trainer() {
    q "BEGIN;
       SELECT akoma.set_actor_staff($ACTOR);
       WITH s AS (INSERT INTO akoma.staff (full_name, role) VALUES ('RACE trainer $1 ' || clock_timestamp(), 'general') RETURNING staff_id)
       INSERT INTO akoma.trainer (trainer_id) SELECT staff_id FROM s RETURNING trainer_id;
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

verdict() {   # $1 = test id, $2 = trainer id, $3 = description, $4 = B observation
    local active n
    active=$(q "SELECT is_active FROM akoma.trainer WHERE trainer_id = $2")
    n=$(q "SELECT count(*) FROM akoma.class_session WHERE trainer_id = $2 AND status = 'scheduled' AND starts_at > now()")
    local a_err b_err
    a_err=$(grep -m1 -oE 'ERROR: +[0-9A-Z]{5}: .{0,90}' "$OUT/$5.out" || true)
    b_err=$(grep -m1 -oE 'ERROR: +[0-9A-Z]{5}: .{0,90}' "$OUT/$6.out" || true)
    echo "  lock wait     : $4"
    echo "  A (deactivate): ${a_err:-committed}"
    echo "  B (schedule)  : ${b_err:-committed}"
    echo "  final state   : trainer active = $active, future scheduled sessions = $n"
    # $7 = which side must be refused (A or B); the other side must commit.
    local refused kept
    if [ "$7" = "A" ]; then refused=$a_err; kept=$b_err; else refused=$b_err; kept=$a_err; fi
    if [ "$active" = "f" ] && [ "$n" -gt 0 ]; then
        echo "  $1 FAIL  $3: inactive trainer $2 leads $n future scheduled session(s)"
        FAILS=$((FAILS + 1))
    elif [[ "$refused" != *"AK010:"* ]] || [ -n "$kept" ]; then
        echo "  $1 FAIL  $3: rule kept, but expected the first operation to commit and side $7 to be refused with AK010"
        FAILS=$((FAILS + 1))
    else
        echo "  $1 PASS  $3: rule kept; first operation committed, side $7 refused with AK010"
    fi
}

INSERT_SQL() { echo "INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id) VALUES ($CTYPE, $1, date_trunc('hour', now()) + interval '$2 days', date_trunc('hour', now()) + interval '$2 days 1 hour', 5, 'in_person', $ACTOR, $ROOM);"; }
UPDATE_SQL() { echo "UPDATE akoma.trainer SET is_active = false WHERE trainer_id = $1;"; }

echo "13_trainer_deactivation_race on $DB ($(q "SELECT current_setting('server_version')")) at $(date '+%Y-%m-%d %H:%M:%S')"

# ---------------- R7-1: deactivate first ----------------
T1=$(new_trainer r71)
A=race_a_$$_1; B=race_b_$$_1
open_session 3 "$A"; open_session 4 "$B"
echo "BEGIN; SELECT akoma.set_actor_staff($ACTOR);" >&3
echo "BEGIN; SELECT akoma.set_actor_staff($ACTOR);" >&4
wait_for "$A" "$(done_re SELECT)" >/dev/null; wait_for "$B" "$(done_re SELECT)" >/dev/null
UPDATE_SQL "$T1" >&3
s=$(wait_for "$A" "$(done_re UPDATE)")
echo "R7-1 deactivate first (trainer $T1)"
echo "  step 1 A update, not committed: $s"
INSERT_SQL "$T1" 4000 >&4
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
verdict R7-1 "$T1" "deactivate first" "$obs" "$A" "$B" B

# ---------------- R7-2: schedule first ----------------
T2=$(new_trainer r72)
A=race_a_$$_2; B=race_b_$$_2
open_session 3 "$A"; open_session 4 "$B"
echo "BEGIN; SELECT akoma.set_actor_staff($ACTOR);" >&3
echo "BEGIN; SELECT akoma.set_actor_staff($ACTOR);" >&4
wait_for "$A" "$(done_re SELECT)" >/dev/null; wait_for "$B" "$(done_re SELECT)" >/dev/null
INSERT_SQL "$T2" 4001 >&4
s=$(wait_for "$B" "$(done_re INSERT)")
echo "R7-2 schedule first (trainer $T2)"
echo "  step 1 B insert, not committed: $s"
UPDATE_SQL "$T2" >&3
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
verdict R7-2 "$T2" "schedule first" "$obs" "$A" "$B" A

echo "RESULT: $FAILS of 2 orders broke the rule"
rm -rf "$OUT"
[ "$FAILS" -eq 0 ]
