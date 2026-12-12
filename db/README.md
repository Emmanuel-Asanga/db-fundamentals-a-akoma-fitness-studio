# Akoma Fitness Studio - Database (Phase 6)

PostgreSQL implementation of the data model in [`../MODEL.md`](../MODEL.md).
Design decisions, evidence and deviations: [`../IMPLEMENTATION_NOTES.md`](../docs/process/IMPLEMENTATION_NOTES.md).
Phase 6 verification result: [`tests/results/verification_2026-12-11_1713.txt`](tests/results/verification_2026-12-11_1713.txt) (15/15 PASS).
Later verification (Phase 9 and the attendance improvement): [`../docs/TESTING.md`](../docs/TESTING.md) and [`../VERIFICATION_REPORT.md`](../docs/process/VERIFICATION_REPORT.md).

## 1. Requirements

- PostgreSQL 16 or later (built and verified on **PostgreSQL 18**; schema, seed and SQL suites also run on 16.15). The `btree_gist` extension ships with the standard installers.
- `psql` (included with PostgreSQL). On Windows it is in `C:\Program Files\PostgreSQL\<version>\bin`.
- A superuser (e.g. `postgres`) for setup: the scripts create server roles and the seed acts as the *Legacy import* identity,
  which only an administrator may do.
- Run every command **from the repository root** (the seed reads `data/*.csv` by relative path).

To avoid typing the password for every command, set it for the current PowerShell window only (never in a file):

```powershell
$env:PGPASSWORD = Read-Host "postgres password" -MaskInput      # PowerShell 7
# Windows PowerShell 5.1: run the commands and type the password when asked
```

## 2. Set up from scratch

```powershell
# 1. Create the database
psql -U postgres -c "CREATE DATABASE akoma;"

# 2. Build the schema (20 scripts, each in its own transaction)
psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f db/schema/00_build_all.sql

# 3. Seed - DRY RUN first: loads, runs checks C1-C12, then rolls everything back
psql -U postgres -d akoma -v fixtures=true -f db/seed/run_seed.sql

# 4. Seed - for real (only after the dry run shows all PASS)
psql -U postgres -d akoma -v commit=true -v fixtures=true -f db/seed/run_seed.sql
```

- `fixtures=true` also loads two rows labelled **TEST FIXTURE** (a session nobody booked, a member who never booked) so the
  "no activity" business questions have something to show. Leave it out for CSV data only.
- **Seeded rows cannot be deleted afterwards** (history is never deleted). To start again, drop and recreate the whole database:
  `psql -U postgres -c "DROP DATABASE akoma;"` - this permanently removes **everything** in `akoma`.

### Login for the Java application

The scripts create permission groups but no login users or passwords (no secrets in the repository). Create the login once,
typing the password interactively:

```powershell
psql -U postgres -d akoma
```
```sql
CREATE ROLE akoma_java LOGIN;
\password akoma_java
GRANT akoma_app_role TO akoma_java;
-- only for staff who may read health notes:
-- GRANT akoma_notes_role TO <login>;
```

## 3. Verify

```powershell
powershell -ExecutionPolicy Bypass -File db\tests\run_verification.ps1     # about 1-2 minutes
powershell -ExecutionPolicy Bypass -File db\tests\run_verification.ps1 -SkipIndexTest   # faster
```

Builds a **throw-away** database `akoma_verify` from these scripts, seeds it, runs the full suite (structure, valid/invalid
rows, referential actions, capacity, a real two-connection race for the last place, history, audit, privileges, index plans),
drops it, then runs **read-only** checks on `akoma`. Output: `db/tests/results/verification_<timestamp>.txt`.
Check A1 on `akoma` counts the rows the seed loaded (12 members, 21 sessions, 93 bookings), so rows added later by the Java demo no
longer make it fail (OBS-20, fixed before submission). The full current suite is `db/tests/system/run_attendance.ps1` (see `../docs/TESTING.md`).
`akoma_verify` is the only database the script drops.

## 4. Using the database from an application

| Rule | What the application must do |
|---|---|
| Every change needs an identifiable actor (AUD-08) | Use a transaction (autocommit **off**) and first call `SELECT akoma.set_actor_staff(:staff_id)` or `SELECT akoma.set_actor_member(:member_id)`. The setting ends with the transaction. |
| Isolation level | READ COMMITTED (default) or SERIALIZABLE. REPEATABLE READ is refused for bookings (AK005). |
| Nothing that is history is deleted | Cancel bookings and sessions, anonymise members, close plan periods, add new prices. The app role's only DELETE is on `class_session`, and the database allows it only for a session created by mistake (scheduled, not started, never booked; AK009 otherwise). Staff and trainers are read-only for the app: an admin manages them. |
| Booking time | Set by the database (`booked_at = now()`); a value sent by the client is replaced. |
| Cancellation time | Also set by the database (`cancelled_at = now()`, Phase 9). A booking is always created as `booked` and cancelled later; inserting an already-cancelled booking is refused (AK003). Only the legacy import keeps historical times. |
| Who is named on a row | `booked_by` / `cancelled_by` / `created_by` / `recorded_by` / `written_by` must be an **active** staff member, and never the system identity unless you are an administrator (AK008, Phase 9). |
| Own logins (evaluation, 2026-12-12) | An administrator may give a staff member their own database login (`staff.db_login`). A session under that login can act only as that staff member and never as a member (AK008), also if the setting is written with `set_config`. The shared application login belongs to nobody and still names the person at the desk. |
| Attendance (improvement, `20_attendance.sql`) | Check in: `INSERT INTO akoma.attendance (booking_id, checked_in_by_staff_id)` from 30 min before the start until the end. Close the register after the start: `INSERT INTO akoma.session_register (session_id, closed_by_staff_id)`; from then on a missing check-in is a no-show. A mistaken check-in is never edited: an owner/manager sets `voided_by_staff_id` and `void_reason`. Read outcomes from `akoma.v_booking_attendance`; reports: `akoma.attendance_by_member(from, to)`, `akoma.attendance_by_class(from, to)` or `sql/attendance_report.sql`. Existing databases: `db/dev_changes/004_attendance_tracking.sql` |
| Trainers | A scheduled session needs an active trainer; a trainer who still leads future scheduled sessions cannot be deactivated (AK010, Phase 9). |
| Rooms (2026-12-12) | A new scheduled in-person session, or one changed to in person, must name an active `room_id` (AK014; evaluation of the fixes); taking the room away is refused too. A virtual session may not have one. Sessions migrated without a room keep none (only the legacy import may still create them). A room never holds two overlapping scheduled sessions (`ex_class_session_room_no_overlap`, 23P01). Inactive rooms cannot be used, and a room with future sessions cannot be deactivated (AK010). |
| Booking needs a plan (2026-12-12) | Record the member's plan (`membership_period`) before booking; a booking is refused if no period covers the booking day in studio time (AK012). PAY_AS_YOU_GO covers drop-ins. |
| No overlapping bookings (2026-12-12) | A member cannot hold active bookings for two scheduled classes whose times overlap (AK013). Rescheduling a class into such a clash is refused too. |
| Plan change | One transaction: `UPDATE ... SET end_date = D` on the open period, then `INSERT` the new period starting `D`. |

Error codes raised by the business rules (catch them by SQLSTATE, e.g. `SQLException.getSQLState()` in Java):

| SQLSTATE | Meaning |
|---|---|
| `AK001` | Session full |
| `AK002` | Session cancelled or already started; cancellation after start |
| `AK003` | Booking moved, edited or revived; cancelled session changed |
| `AK004` | Capacity lowered below active bookings |
| `AK005` | Unsafe isolation level (REPEATABLE READ) |
| `AK006` | History change refused (plan period, anonymised member, note edit) |
| `AK007` | Price edited or back-dated |
| `AK008` | No identifiable actor / not allowed to act as, or name, the system identity / names an inactive staff member / a staff member's own login acting as someone else |
| `AK009` | Delete of history refused; audit log change refused |
| `AK010` | Trainer or room not available: an inactive trainer or room on a scheduled session, or deactivating a trainer or room that has future scheduled sessions |
| `AK011` | Attendance rule (improvement): check-in outside the window (30 min before start → end), for a cancelled booking or class, after the register closed; void by non-manager; register closed before the start; cancelling a checked-in booking or a class with check-ins |
| `AK012` | Booking refused: the member has no membership plan on the booking day |
| `AK013` | Booking or reschedule refused: the member would hold two overlapping classes |
| `AK014` | An in-person session must name a room (new, changed to in person, or its room taken away) |

Standard codes you will also see: `23505` unique, `23514` check, `23503` foreign key, `23P01` overlap (exclusion),
`23001` RESTRICT, `42501` permission denied.

## 5. Files and run order

```
db/
  schema/                     run in this order (00_build_all.sql does it)
    00_build_all.sql          runs 01-20
    01_extensions_and_schemas btree_gist; schemas akoma, akoma_private; database time zone Africa/Accra
    02_staff .. 12_member_note  the 12 core tables of the model (08a_room included): keys, FKs (RESTRICT), CHECK/UNIQUE/EXCLUDE rules
    13_booking_rules          triggers: capacity (lock session + count), booking/cancellation window, one-way status
    14_roles                  akoma_admin, akoma_app_role, akoma_notes_role (server-wide, created if missing)
    15_actor_context          set_actor_staff / set_actor_member; legacy-import check
    16_history_rules          never delete history; period end set once; no back-dated prices; final states
    17_audit                  audit trigger on 11 tables (the 10 core ones + room; +2 in 20_attendance = 13); audit log append-only; bootstraps the "Legacy import" row
    18_privileges             least privilege for the roles
    19_indexes                4 indexes justified by queries (Activity 6)
    20_attendance             improvement: attendance + session_register tables, rules (AK011), view, two report functions
  seed/
    run_seed.sql              one transaction; dry run by default; -v commit=true / -v fixtures=true
    01..06                    staging (raw CSV as text), reference data, members + plan history, sessions,
                              bookings (each offered to the DB, outcome logged), notes
    90_test_fixtures.sql      optional labelled TEST rows
    99_seed_checks.sql        C1-C11 assertions; failure = nothing committed (C12 is in 99b_redact_legacy_personal_data.sql)
  tests/
    run_verification.ps1      final suite (section 3)
    verify/                   01 catalogue, 02 constraints and keys, 03 race result, 90 read-only checks on akoma
    13_*, 18_*, 19_*          rule, history/audit/privilege and index tests (used by the suite)
    03_* .. 12_*, 13_concurrency_*.sql, run_concurrency_test.ps1
                              per-stage tests kept as evidence of each build step; some no longer run against
                              the finished schema by design (see notes sec. 5.4); the race now runs inside
                              run_verification.ps1
    results/                  saved verification output
  dev_changes/                one-off changes for databases built BEFORE them (001-014, run in order); NOT needed for a fresh build
```

## 6. Troubleshooting

| Message | Cause / fix |
|---|---|
| `psql is not recognized` | Add PostgreSQL's `bin` folder to PATH, or use the full path to `psql.exe` |
| `fe_sendauth: no password supplied` | The password prompt was left empty; nothing ran - run the command again |
| `schema "legacy" already exists` | The seed is already loaded (protects against a double load) |
| `AK008 No identifiable actor` | Call `akoma.set_actor_staff(...)` in the same transaction first |
| `running scripts is disabled on this system` | Use `powershell -ExecutionPolicy Bypass -File ...` (affects only that run) |
