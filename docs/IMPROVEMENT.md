# Improvement beyond the brief: attendance tracking

The brief asks for "one improvement beyond what the brief asked for, implemented and justified in terms of the value it adds for the
business". This document gives that justification, and the evidence that the improvement is **implemented, tested and live**, not just
planned.

| | |
|---|---|
| **Improvement** | Attendance tracking: check-ins, a register closed after each class, a derived no-show outcome, and two attendance reports |
| **Status** | **Implemented and live.** Built into the schema (`db/schema/20_attendance.sql`). Applied to the real `akoma` with a rehearsed change script. Verified: the real `akoma` equals a fresh build, 386 of 386 schema-fingerprint lines (`db/tests/results/system_activity8_2026-12-12_0026.txt`) |
| **Commits** | `ff9578a` (implementation and tests), `139254a` (documentation and ERDs) on `java/data-access` |
| **Model** | `MODEL.md` §16, ambiguity entries AMB-41 to AMB-44. Both ERDs show `ATTENDANCE` and `SESSION_REGISTER` |

---

## 1. The original problem

The owner's third question is **"which members have quietly stopped coming?"** The brief's data can only answer it from **bookings**,
and a booking is not a visit:

- **A member who books every week and never turns up looks perfectly healthy.** BQ3 doesn't list them, so the studio never notices
  them drifting away. The bookings-based answer has a blind spot exactly where the owner is worried.
- **A no-show in a full class wastes a place.** That place could have gone to a member who was turned away. The owner said a class must
  never be booked past capacity, so places are scarce by design, and a no-show defeats the reason for guarding them.
- **A booking dispute** ("I was there", or "I never came") has no evidence either way.

`MODEL.md` noted this gap early on (decision D-B: "bookings only; attendance out of scope") and named attendance as the candidate
improvement.

## 2. Why this improvement was chosen

Other candidates were considered (`process/VERIFICATION_REPORT.md` §12.1, A-3):

| Candidate | Why it was not chosen as *the* improvement |
|---|---|
| Indexes with measured query plans (`19_indexes.sql`) | Already built and useful. But at the studio's size (about 100 bookings) the benefit to the owner is not visible. It is a technical quality, not new business value |
| The audit log with its privacy rules | The brief already requires "who changed it and when", so it is part of meeting the brief, not going beyond it |
| The Phase 9 accountability rules (no system identity, no former staff) | Defect fixes. They make existing requirements hold, rather than adding something new |
| **Attendance tracking** | **Chosen.** It answers the owner's own question better ("stopped *coming*", not "stopped *booking*"). It puts a number on the cost of no-shows in full classes, and gives dispute evidence. It builds directly on the capacity rule and the history design |

## 3. What it adds

- **Check-in.** Staff check members in at the door, or the trainer does for a virtual class.
- **Closing the register.** After the class has started, the trainer closes its register. From then on, a member with a booking but no
  valid check-in is a **no-show**.
- **The outcome of every booking**, read from the view `akoma.v_booking_attendance`. It is always one of: `attended`, `no-show`,
  `upcoming`, `not recorded`, `cancelled booking` or `class cancelled`.
- **Two reports**, which answer the owner's questions directly:
  - `akoma.attendance_by_member(from, to)` covers **every active member**, even those with no bookings in the period. For each, it
    shows classes recorded, attended, no-shows, no-show rate, last attended, and a follow-up flag: *booked but never came*, *frequent
    no-shows*, *attending* or *nothing recorded*.
  - `akoma.attendance_by_class(from, to)` covers **every scheduled class**, even empty ones. For each, it shows booked, attended,
    no-shows, whether the register is closed, and **places lost to no-shows in full classes**.

Run both with `sql/attendance_report.sql`, which covers the last 30 days by default, or pass `-v att_from=… -v att_to=…`.

## 4. Key design decisions

**A separate table, not a new booking status.** The capacity rule counts bookings whose status is `booked`. If checking in changed the
status to `attended`, the member's place would stop counting, and a full class could then be booked past capacity, the one thing the
owner said must never happen. So `attendance` is its own table, with at most one check-in per booking. Bookings and the capacity rule
are untouched, and a checked-in member keeps their place (test AX-01).

**A missing check-in counts only once the register is closed.** The studio's history has no attendance data at all. If "no check-in"
alone meant "no-show", every one of the 93 migrated bookings would wrongly mark a member as a no-show, and so would every class where
staff forgot to take attendance. A class produces no-shows only after its register is closed. Everything else is reported as *not
recorded* (AX-02: all 93 migrated bookings are "not recorded").

**No-show is calculated, never stored.** It is derived from three facts: an active booking, a closed register, and no valid check-in. A
stored no-show flag would be a second copy of those facts and could disagree with them (3NF). In `attendance`, every column depends on
the check-in itself, and the member and session are reached through the booking, not copied.

**Mistakes are voided, not erased.** A check-in is never edited or deleted. An owner or manager **voids** it with a reason, and the row,
its void and both audit entries stay as history. This is the same principle as the rest of the schema.

## 5. How it is implemented

### 5.1 Data

| Table | Key | Columns | Relationship |
|---|---|---|---|
| `akoma.attendance` | `booking_id` (PK and FK) | `checked_in_at`, `checked_in_by_staff_id`, `voided_at`, `voided_by_staff_id`, `void_reason` | Booking 1 to 0..1 |
| `akoma.session_register` | `session_id` (PK and FK) | `closed_at`, `closed_by_staff_id` | Session 1 to 0..1 |

Using the parent's key as the primary key makes "at most one check-in per booking" and "a register is closed once" true by
construction. The CHECK `ck_attendance_void_consistent` makes the three void columns all set or all empty, and a void reason cannot be
blank.

### 5.2 Rules, all enforced by the database (new error code `AK011`)

| Rule | Mechanism |
|---|---|
| Check-in only from **30 minutes before the start until the end** of the class | `trg_attendance_rules` |
| Only for an **active booking** in a **scheduled** class. No check-in after the register is closed | `trg_attendance_rules` |
| The **database** sets `checked_in_at` and `closed_at` | Triggers. Only the legacy import may supply historical times |
| Only an **owner or manager** may void a check-in, and only with a reason. A void is final | `trg_attendance_void` |
| A register can only be closed **after the class has started**, and only once. It is never reopened | `trg_session_register_rules`, primary key |
| A **checked-in booking cannot be cancelled**, and a class with check-ins or a closed register cannot be cancelled | `trg_attendance_guard` on `booking` and `class_session` |
| Check-ins and registers are **never deleted** | `trg_attendance_no_delete`, `trg_session_register_no_delete` (AK009) |
| Every check-in, void and closing names an **active, accountable** staff member, and is **audited** | `trg_actor_accountable`, `trg_audit_attendance`, `trg_audit_session_register` |
| The application may insert check-ins and registers, and update **only the void columns** | Column-level `GRANT` in `20_attendance.sql` |

### 5.3 Files changed

| File | Change |
|---|---|
| `db/schema/20_attendance.sql` (new) | Tables, triggers, view, the two report functions, privileges |
| `db/schema/00_build_all.sql` | Runs script 20 |
| `db/schema/11_audit_log.sql`, `17_audit.sql` | `attendance` and `session_register` added to the audited tables |
| `db/dev_changes/004_attendance_tracking.sql` (new) | Change script for an existing database: one transaction, refuses a second run, refuses to run before `003` |
| `sql/attendance_report.sql` (new) | Runs the two reports for a period |
| `db/tests/system/10_attendance_tests.sql`, `run_attendance.ps1` (new) | Tests and runner |
| `db/tests/system/02_schema_integrity.sql`, `db/tests/verify/01_catalogue.sql` | Expected counts updated: 13 tables, 26 FKs, 43 triggers |
| `MODEL.md` §16, AMB-41 to AMB-44, both ERDs, `README.md`, `db/README.md` | Documentation |

**What did not change:** the `booking` table, the capacity rule, BQ1–BQ5 and the Java DAOs.

## 6. How it was tested

`db/tests/system/10_attendance_tests.sql`, run by `run_attendance.ps1` on a fresh `akoma_verify`:

| Group | Tests | What they prove |
|---|---|---|
| **AT-01…25:** rules | 35 checks | Each refusal has a **control** that must succeed under the same conditions: the window (29 minutes before is accepted, 2 hours before and after the end are refused), cancelled bookings and classes, double check-in, the actor rules (system identity, former staff), edit and delete refused, voiding by desk refused and by manager accepted, closing too early, twice or on a cancelled class, a late arrival after closing, cancelling a checked-in booking, and the legacy import of historical attendance |
| **AO-01…04:** outcomes | 4 | A full started class with attended, no-show, voided and late-arrival members. An upcoming class. A cancelled class and a past class with no register ("not recorded") |
| **AR-01…07:** reports | 7 | **Exact** values from both reports: places lost in a full class, the follow-up flags, and members and classes with **no** activity still listed |
| **AX-01…03:** nothing else changed | 3 | A checked-in member still holds their place (4 of 4). All 93 migrated bookings are "not recorded". The booking rules are unchanged |

**Results** (PostgreSQL 18.7, `process/VERIFICATION_REPORT.md` §11A–§11B):
- **49 / 49 PASS** on a fresh build, and **49 / 49** again on a database migrated with `004`.
- **Mutation check (scratch PostgreSQL 16 run only, so a prediction, not evidence):** each of the 7 rule triggers was disabled in
  turn, and every one made at least one test fail. This was not repeated on PostgreSQL 18.
- **The change script `004` was rehearsed** on the previous commit's schema: 384 of 384 fingerprint lines identical to a fresh build,
  and a second run was refused. It was then applied to the real `akoma`, after a backup.
- **Full regression:** Activities 2–8, the Activity 9 defect retests and the Java tests still pass (now 100 / 100,
  locally on PostgreSQL 18.7 on 2026-12-12). **Latest full regression:** `system_attendance_2026-12-12_0710.txt`, 23 steps, 0 not passed
  (PostgreSQL 18); the 49 attendance tests also pass on PostgreSQL 16.15 (`presubmission_*` logs).
- **History – the earlier log `system_attendance_2026-12-12_0021.txt`:** it ends "Not passed: 3", and none of the three is in the
  attendance code. Two (B-2, B-3) are the rehearsal repeated after `004` had been committed, so there was nothing left to rehearse
  (TD-03; the runner now reports SKIPPED). One is the Phase 6 suite's A1 row-count check on the used `akoma` (OBS-20). The valid
  rehearsal is `system_attendance_2026-12-12_0002.txt`. Details: `docs/TESTING.md` §8.

## 7. Business value

| For the owner | How |
|---|---|
| **A true answer to "who has stopped coming?"** | `attendance_by_member` flags members who keep booking but don't come. That is a group the bookings-based BQ3 cannot see |
| **Places lost to no-shows, in numbers** | `attendance_by_class` counts no-shows in **full** classes, which are places another member could have had. That supports decisions such as a no-show policy or a waiting list |
| **Evidence in disputes** | "I was there" or "I didn't come" can now be checked against a check-in time set by the database, the staff member who recorded it, and any void with its reason |
| **No new risk to the core promise** | Capacity and booking history are untouched, and nobody is labelled a no-show without evidence |

## 8. Trade-offs and limitations

- **Attendance history starts on the day this goes live.** All earlier classes stay *not recorded*, so the reports only become
  meaningful as registers are closed. On the current seed data every class is "not recorded". The reports' values are proven with test
  data (AR-01…07), not with real attendance. In return, nobody is ever labelled a no-show without evidence.
- **It depends on staff closing registers.** A forgotten register means that class shows *not recorded*, never false no-shows. That is
  safe, but incomplete.
- **No user interface or Java DAO.** Check-ins and register closing are done in SQL (`db/README.md` §4). The comment in
  `20_attendance.sql` says the Java layer "can call" the reports, but no Java code does yet. A small `AttendanceDao` would be the next
  step.
- **The "frequent no-shows" threshold is an assumption.** No-shows ≥ 50 % of recorded classes was chosen as a reasonable default, not
  set by the owner. It is one line in `attendance_by_member` to change.
- **A checked-in booking cannot be cancelled.** This is deliberate, so a member cannot "cancel" a class they attended. But a genuine
  mistake must first be voided by a manager.
- **The check-in window (30 minutes before to the end) is fixed** in the trigger. Changing it means changing the schema.
