# Akoma Fitness Studio – Database and Data-Access Layer

A PostgreSQL database and a plain-Java JDBC data-access layer for Akoma Fitness Studio. It replaces the spreadsheets the studio uses
today. Built for the *Database Fundamentals* applied lab. The official business questions are in
[`BUSINESS_QUESTIONS.md`](BUSINESS_QUESTIONS.md); the lab brief itself is not copied into this repository.
**Start with the one-page design summary** at the top of [`docs/DESIGN_RATIONALE.md`](docs/DESIGN_RATIONALE.md).

---

## 1. Project overview

**The business.** Akoma Fitness Studio runs scheduled classes (yoga, spin, strength, pilates and so on), each led by one trainer.
Members join on one of a few membership plans and book a place in a class.

**The problem with the spreadsheets.** The studio's records are three CSV exports (`data/`). The investigation (Phases 3–4) found
these problems:

- **A class was booked past its capacity.** Strength on 2025-02-07 had 9 bookings for 8 places, and nothing stopped it.
- **A plan change overwrote the old plan.** The bookings export only ever shows the member's *current* plan, so nobody could say which
  plan a member was on when a past charge was made.
- **The same fact was repeated in many rows.** Member, class and trainer details were copied into every booking row, up to 95 times,
  so copies could disagree.
- **Nobody could say who changed what, or when.** There was no record of who made a booking, changed a price or moved a member to
  another plan, so a disputed charge could not be reconstructed.
- **The owner's questions could not be answered reliably:** how full each class was, which trainers are the most booked, and which
  members have quietly stopped coming.

**What the database does.** It answers the five business questions. It refuses an overbooked class in the database itself, so no client
can bypass the rule. It never loses history. And it records who changed a booking, price, plan period or session, and when.

## 2. Key features

Every feature below is implemented and has tests. Evidence: the saved local logs summarised in
[`VERIFICATION_REPORT.md`](docs/process/VERIFICATION_REPORT.md), except for the 2026-12-12 review fixes (rooms, plan to book, no
overlapping bookings, member delete, the Q2 rule), whose evidence is the CI run on PostgreSQL 17 and the saved local full regression
`db/tests/results/system_attendance_2026-12-12_1522.txt` (section 11).

| Feature | How it works | Where |
|---|---|---|
| Member and membership management | Members, plans, dated prices and membership periods. A member with history is anonymised, never deleted; a member created by mistake (no history at all) may be deleted | `db/schema/04`–`07`, `16` |
| Scheduled classes, in person and virtual | One `class_session` table with a `delivery_mode`. Join details are required exactly when a class is virtual | `db/schema/08`–`09` |
| Booking management with capacity enforcement | A trigger locks the session row, then counts bookings, so two people cannot take the last place at the same time (error `AK001`) | `db/schema/10`, `13` |
| No double-booked trainers or rooms | Exclusion constraints stop a trainer leading two overlapping sessions (both delivery modes), and a room holding two overlapping in-person sessions. A new in-person session must name a room (`AK014`); only the 21 migrated sessions have none | `db/schema/08a`, `09` |
| Booking rules | A member needs a plan on the booking day (`AK012`) and cannot hold two overlapping classes (`AK013`), also when a class is moved | `db/schema/13` |
| Membership history | Plan periods `[start, end)`. Which plan a member was on, on any date, is one lookup | `db/schema/07`, `16` |
| Booking history | Bookings are cancelled, never deleted. The database stamps who booked and cancelled, and when | `db/schema/10`, `13`, `16` |
| Price history | A price change is a new dated row. Prices cannot be edited or back-dated | `db/schema/06`, `16` |
| Audit | An append-only audit log on 13 tables (10 core + room + 2 attendance). Every change needs an identifiable staff or member actor (`AK008`) | `db/schema/11`, `15`, `17` |
| Private member notes | Notes are kept in a separate `akoma_private` schema that the application login cannot read | `db/schema/12`, `18` |
| Business reporting | SQL answers to the five official questions | `sql/business_queries.sql` |
| Java JDBC data access | Full create, read, update and delete for `Member` and `ClassSession` (see the CRUD table in section 8). Parameterised SQL only, try-with-resources, and a runnable demo | `java/` |
| **Improvement beyond the brief: attendance tracking** | Check-ins, a register that is closed after each class, a derived no-show, and two attendance reports | `db/schema/20_attendance.sql`, `sql/attendance_report.sql`, [§10](#10-improvement-beyond-the-brief-attendance-tracking) |

## 3. Technology stack

| Component | Version | Source of the version |
|---|---|---|
| PostgreSQL | **17** (supported baseline: the version the brief names, run by CI on every push and pull request). Also verified locally on 18.7; SQL only on 16.15 | `.github/workflows/ci.yml`; logs in `db/tests/results/` |
| PostgreSQL extension | `btree_gist` (ships with the standard installers) | `db/schema/01_extensions_and_schemas.sql` |
| Java | Compiled with `--release 21`, so it needs Java 21 or later. Run and tested on OpenJDK 25 | `java/pom.xml`, `java/README.md` |
| JDBC driver | `org.postgresql:postgresql` **42.7.15** (runtime scope) | `java/pom.xml` |
| Build tool | Apache Maven. 3.10.1 is the version reported in `java/README.md` | `java/README.md` |
| Test framework | JUnit Jupiter, BOM **6.1.3** | `java/pom.xml` |
| Maven plugins | compiler 3.15.0, surefire 3.5.5, exec 3.6.3 | `java/pom.xml` |
| Test runners | Windows PowerShell scripts that drive `psql` and Maven; a bash runner; GitHub Actions on PostgreSQL 17 | `db/tests/**/*.ps1`, `db/tests/system/run_presubmission.sh`, `.github/workflows/ci.yml` |

**Supported baseline: PostgreSQL 17**, the version the brief names. CI builds, seeds and runs every SQL suite and all Java tests
on a `postgres:17` container for every push and pull request (`.github/workflows/ci.yml`).

Also verified, with limits:

- **PostgreSQL 18.7** (local): build, seed, every SQL suite and all Java tests, in the saved logs in `db/tests/results/`. The latest,
  `system_attendance_2026-12-12_1522.txt`, includes the 2026-12-12 review fixes (section 11); see section 10 for its one step that does not pass.
- **PostgreSQL 16.15**: schema, seed and SQL suites only, no Java tests (`presubmission_*` logs, also before the review fixes).
  The RESTRICT tests accept either error code (23001 on 18, 23503 on 16).

The schema itself needs 15+ (`security_invoker` views). Versions other than 17 are not part of the supported baseline.

## 4. Project structure

```
.
├── README.md                         this file: overview, setup, how to run and test
├── BUSINESS_QUESTIONS.md             the official questions and the capacity rule (from the lab)
├── MODEL.md                          data model: entities, relationships, history, capacity, notes, ambiguity log (§13)
├── .github/workflows/ci.yml          CI: build, seed, SQL suites and Java tests on PostgreSQL 17
├── docs/
│   ├── DESIGN_RATIONALE.md           design decisions: entities, keys, 3NF, history, capacity, virtual classes, notes
│   ├── JDBC_ARCHITECTURE.md          how the Java data-access layer is built and why
│   ├── SQL_QUERIES.md                how each of the five business queries is answered
│   ├── TESTING.md                    testing summary: scope, status, defects, how to re-run
│   ├── IMPROVEMENT.md                the improvement beyond the brief (attendance tracking)
│   ├── ASSUMPTIONS_AND_DECISIONS.md  ambiguity and assumptions index, open questions, model changes
│   ├── GLOSSARY.md                   what the internal codes (AMB-, D-, C-, AK0xx ...) mean
│   ├── process/                      phase-by-phase working reports (requirements, investigation, implementation, verification)
│   └── history/                      superseded working documents (the first pre-submission audit)
├── erd/                              conceptual and logical ERDs (draw.io source, SVG, PNG)
├── data/                             the original CSV exports, unchanged (the seed reads them)
├── db/
│   ├── README.md                     database setup details, rules for applications, error codes
│   ├── schema/                       DDL, run in order by 00_build_all.sql (01–20)
│   ├── seed/                         seed scripts, run by run_seed.sql in one transaction
│   ├── dev_changes/                  one-off fixes for a database built before them (not needed for a fresh build)
│   └── tests/                        verification suites, PowerShell runners, saved results
├── sql/
│   ├── business_queries.sql          answers to the five business questions (Q1–Q5)
│   ├── attendance_report.sql         the two attendance reports (the improvement)
│   ├── tests/                        edge-case tests for the business queries
│   └── results/                      saved query output
├── java/                             Maven project: JDBC data-access layer, demo, tests (see java/README.md)
└── investigation/sql/                read-only profiling queries used on the raw CSVs (Phase 3)
```

**The schema in one paragraph.** `akoma` holds 13 tables (14 with `akoma_private.member_note`):

- **People:** `staff` and `trainer` (a trainer is a kind of staff member), and `member`.
- **Plans:** `membership_plan`, `plan_price` and `membership_period`.
- **Classes and bookings:** `class_type`, `room`, `class_session` and `booking`.
- **Audit:** `audit_log`.
- **Attendance (the improvement):** `attendance` and `session_register`.

`akoma_private.member_note` holds the free-form notes. Server roles `akoma_admin`, `akoma_app_role` and `akoma_notes_role` give each user
only the access it needs.

## 5. Prerequisites

- **PostgreSQL 17** (the supported baseline; 18.7 also verified, 16.15 for SQL only, see section 3) with `psql` on your PATH. On Windows, `psql` is in
  `C:\Program Files\PostgreSQL\<version>\bin`. Setup needs a superuser such as `postgres`.
- **Java 21 or later** and **Maven**, for the Java layer.
- **Windows PowerShell**, only for the automated test runners. The `psql` and `mvn` commands below also work in any shell.
- **Run every command from the repository root**, except Maven commands, which run from `java/`. The seed reads `data/*.csv` by
  relative path.

## 6. Installation and setup

The commands below are for PowerShell. To avoid typing the password for every command, set it for the current window only:
`$env:PGPASSWORD = Read-Host "postgres password" -MaskInput` (PowerShell 7).

**1. Get the repository**

```powershell
git clone https://github.com/Emmanuel-Asanga/db-fundamentals-a-akoma-fitness-studio.git
cd db-fundamentals-a-akoma-fitness-studio
```

**2. Create the database and build the schema.** This runs scripts 01–20 in order, each in its own transaction.

```powershell
psql -U postgres -c "CREATE DATABASE akoma;"
psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f db/schema/00_build_all.sql
```

**3. Load the seed data.** First do a dry run, which loads everything, runs checks C1–C12 and then rolls it all back. Commit only when
every check shows PASS.

```powershell
psql -U postgres -d akoma -v fixtures=true -f db/seed/run_seed.sql                  # dry run
psql -U postgres -d akoma -v commit=true -v fixtures=true -f db/seed/run_seed.sql   # for real
```

- `fixtures=true` adds two rows labelled **TEST FIXTURE**: a session nobody booked and a member who never booked. The "include rows
  with no activity" questions need them, and so does the Java demo.
- The seed refuses CSV booking 94 (it would overfill the class) and booking 95 (a duplicate). Both are kept in the `legacy` schema as
  evidence. See `MODEL.md` AMB-03 and AMB-04.
- History can never be deleted, so seeded rows can't be removed either. To start again, run `DROP DATABASE akoma;`. This permanently
  deletes everything in `akoma`.

**4. Create the login for the Java application.** The scripts create no logins and no passwords, so no secret is ever in the repository.

```powershell
psql -U postgres -d akoma
```
```sql
CREATE ROLE akoma_java LOGIN;
\password akoma_java
GRANT akoma_app_role TO akoma_java;     -- SELECT/INSERT/UPDATE; DELETE only for a session or member created by mistake; staff read-only; no member notes
```

**5. Configure the Java settings.** `.env` is ignored by git, and only `.env.example` is committed.

```powershell
cd java
Copy-Item .env.example .env
notepad .env
```

| Key | Value |
|---|---|
| `AKOMA_DB_URL` | `jdbc:postgresql://localhost:5432/akoma` |
| `AKOMA_DB_USER` / `AKOMA_DB_PASSWORD` | the `akoma_java` login (never `postgres`) |
| `AKOMA_DEMO_ACTOR_STAFF_ID` | an active staff member, e.g. front desk: `SELECT staff_id, full_name, role FROM akoma.staff;` |
| `AKOMA_DEMO_TRAINER_ID` | an active trainer: `SELECT trainer_id FROM akoma.trainer WHERE is_active;` |
| `AKOMA_DEMO_CLASS_TYPE_ID` | the `TEST FIXTURE - empty session` class type: `SELECT class_type_id, name FROM akoma.class_type;` |

These ids differ between database builds, so check them against your own database rather than copying the values in `.env.example`.
An environment variable with the same name overrides `.env`.

**6. Build and check the connection**

```powershell
mvn -q compile exec:java "-Dexec.mainClass=com.akoma.fitness.demo.ConnectionCheck"
```

Expected output ends with `RESULT: CONNECTION OK` and also shows `Can DELETE booking: false` (bookings are history and are never deleted).

## 7. Running the SQL business queries

The five queries are in [`sql/business_queries.sql`](sql/business_queries.sql). Each starts with a one-line note on what it does.
Following the lab's instructions, "today" is fixed at **2025-02-28**, so "last month" means February 2025. Times are read in the
studio's time zone, Africa/Accra.

```powershell
psql -U postgres -d akoma -f sql/business_queries.sql
```

| # | Question | Notes |
|---|---|---|
| Q1 | How full was each class last month? | Includes unbooked and studio-cancelled sessions |
| Q2 | Which trainers are the most booked? | Counts only classes that went ahead (a class the studio cancelled is not credited). Trainers with no bookings rank last, at 0 |
| Q3 | Which members have quietly stopped coming? | Includes members who never booked. Excludes anonymised members and members with a later booking already made |
| Q4 | Kwame Owusu's booking history, for a disputed charge | Includes cancelled bookings, and the plan he was on when each booking was made |
| Q5 | Which plan was Yaa Boateng on, on 2025-02-01? | Returns one row; the plan is empty if no period covers that date |

Saved output: `sql/results/business_queries_fresh_build_2026-12-12.txt` (the committed queries on a fresh build; all five answers equal `MODEL.md` §14). Edge cases:
`sql/results/edge_cases_fresh_build_2026-12-12.txt`. How each query works: [`docs/SQL_QUERIES.md`](docs/SQL_QUERIES.md).
Phase 7 report with expected answers: [`BUSINESS_QUERIES.md`](docs/process/BUSINESS_QUERIES.md).

**Edge-case tests.** These need a superuser. Each scenario runs inside a transaction that is rolled back, so nothing is kept.

```powershell
psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f sql/tests/business_queries_edge_cases.sql
```

**Attendance reports (the improvement).** By default they cover the last 30 days. You can pass a period instead:

```powershell
psql -U postgres -d akoma -f sql/attendance_report.sql
psql -U postgres -d akoma -v att_from=2026-12-01 -v att_to=2027-01-01 -f sql/attendance_report.sql
```

## 8. Running the Java demo

Complete setup steps 4–6 first. Then, from `java/`:

```powershell
mvn -q compile exec:java
```

`DaoDemo` runs create → read → update → read → delete for one member and two class sessions. Each step is a committed transaction. It
then prints the audit trail, showing who made each change and when. It ends with `RESULT: DEMO COMPLETED - all checks passed`, or exits
with code 1 if any check fails.

**CRUD for the two entities**

| | `Member` (`MemberDao`) | `ClassSession` (`ClassSessionDao`) |
|---|---|---|
| Create | `create` | `create` |
| Read | `findById`, `findByEmail` | `findById`, `findStartingBetween` |
| Update | `update` | `update` (trainer, time, capacity, delivery mode) |
| Delete | `delete`: a **real SQL DELETE** for a member created by mistake (no booking, plan period, note or recorded action). The database audits it | `delete`: a **real SQL DELETE** for a session created by mistake (scheduled, not started, never booked). The database audits it |
| Delete of history | `anonymise`: a member with history is kept, and name, email and phone are erased. The database refuses a `delete` of such a member with AK009 | `cancel`: a session that is already history (booked, started or cancelled) is kept and marked cancelled. The database refuses a `delete` of such a session with AK009 |

Why two kinds of delete: the brief requires that a member's booking history can always be reconstructed. A booked or past session, and
a member who has booked or held a plan, is part of that history, so deleting it would break Q1–Q4 and the dispute trail. A session
nobody booked that has not happened yet, or a member entered by mistake who has done nothing yet, is not history, so it is really
deleted. The database decides which case applies (`trg_class_session_delete_rules`, `trg_member_delete_rules`). A member who asks to
be forgotten is anonymised, not deleted, because their bookings must still count in past reports.

Each demo run permanently leaves one anonymised member and one cancelled session on the TEST FIXTURE class type, a year ahead, plus their
audit rows. The second session it creates is genuinely deleted; only its audit rows remain. No seeded business row is changed.
A long-used `akoma` can also hold rows added after the seed by earlier development runs. The read-only check A1 lists them (the counts
from the latest run are in [`docs/TESTING.md`](docs/TESTING.md) §9). A fresh build has none of them.
Design: [`docs/JDBC_ARCHITECTURE.md`](docs/JDBC_ARCHITECTURE.md).

## 9. Testing

| What | Command (from the repository root unless stated) | Uses |
|---|---|---|
| Java Phase 8 tests (58 DAO and transaction tests) | `mvn test "-Dtest=JdbcMemberDaoIntegrationTest,JdbcClassSessionDaoIntegrationTest,TransactionRunnerIntegrationTest"` (from `java/`) | The database in `.env`. Each test rolls back, so it is safe on `akoma`. Plain `mvn test` is safe there too: it runs these 58 and reports the 42 Phase 9 tests as skipped |
| All 100 Java tests (adds the 42 Phase 9 verification tests) | `powershell -ExecutionPolicy Bypass -File db\tests\system\run_activity6.ps1` | Throw-away `akoma_verify`. The Phase 9 tests commit rows on purpose, and history can never be deleted, so they run only in `akoma_verify`: plain `mvn test` runs all 100 there and skips the 42 (with the reason) anywhere else; the script's `mvn -Pverification test` fails instead of skipping if the database is wrong |
| Phase 6 database suite: structure, rules, two-connection capacity race, history, audit, privileges, index plans | `powershell -ExecutionPolicy Bypass -File db\tests\run_verification.ps1` | Throw-away `akoma_verify`, then read-only checks on `akoma` |
| Phase 9 suites, one per area (schema integrity, capacity and concurrency, history and audit, queries, Java, resources, integration, defect retests) | `powershell -ExecutionPolicy Bypass -File db\tests\system\run_activity<N>.ps1` (N = 2–9) | Throw-away `akoma_verify`. `akoma` is only read |
| Attendance tests plus full regression of all the above | `powershell -ExecutionPolicy Bypass -File db\tests\system\run_attendance.ps1` | Throw-away `akoma_verify`. `akoma` is only read |

The runners only ever create and drop `akoma_verify`. They never change `akoma`. Each run writes a timestamped log to
`db/tests/results/`.

**Where the evidence is.** Summary: [`docs/TESTING.md`](docs/TESTING.md). Full record: [`VERIFICATION_REPORT.md`](docs/process/VERIFICATION_REPORT.md), which covers 52 requirements, each with a status
(PASS / FAIL / BLOCKED / NOT TESTED / NEEDS REVIEW) and the log that proves it. All 52 PASS in the saved local logs (PostgreSQL 18.7);
VR-52 (merge into `main`) was first closed with pull requests #1–#5. Later work was merged afterwards (pull requests #6–#8, then the
2026-12-12 review fixes). Those review fixes are not among the 52 requirements: their
evidence is the CI run on PostgreSQL 17 and the saved local full regression `db/tests/results/system_attendance_2026-12-12_1522.txt` (PostgreSQL 18.7). The report also covers the five defects found in Phase 9 and how each was fixed and retested. The
pre-submission fixes (D-01 to D-14) are listed in [`docs/TESTING.md`](docs/TESTING.md) §9, and the consistency-audit fixes (C-01 to C-19) in §10.

**On Linux, macOS or Git Bash** (no PowerShell): `PGUSER=postgres bash db/tests/system/run_presubmission.sh` builds, seeds and runs every
SQL suite, including `11_consistency_retests.sql`, `12_review_fixes_tests.sql` and `15_privacy_fixes_tests.sql`, runs the
two-connection race tests `13_trainer_deactivation_race.sh` and `14_room_deactivation_race.sh`, and rehearses the change scripts 006
to 013 (each must give a database identical to a fresh build). It does not run the Java tests. CI runs it and the Java tests on
PostgreSQL 17 for every push and pull request, and a third job, `clean-machine`, follows sections 6–9 on a fresh Windows runner.

**Read-only checks on the real `akoma`.** Check A1 in `run_verification.ps1` used to compare total row counts with the Phase 6 seed,
so it failed once the Java demo had added rows (OBS-20, a tooling problem). It now counts only the rows the seed loaded, and reports
the rows added since. It passes on a used `akoma`.

## 10. Improvement beyond the brief: attendance tracking

**The problem it solves.** The owner wants to know which members have *quietly stopped coming*, but the brief's data can only answer
that from **bookings**, and a booking is not a visit. A member who books every week and never turns up looks healthy on a bookings-only
report. And every no-show in a **full** class holds a place that another member was turned away from.

**What it adds.** Staff check members in. After the class starts, the trainer closes the register, and from then on a booking with no
check-in is a **no-show**. Two reports, `attendance_by_member(from, to)` and `attendance_by_class(from, to)`, flag members who book but
don't come and count the places lost to no-shows in full classes. Run them with `sql/attendance_report.sql`.

**The key design choice.** Attendance is a **separate table**, not a new booking status. The capacity rule counts `booked` bookings, so an
"attended" status would free the place and let a full class be overbooked. A missing check-in only counts once the register is closed, so
the 93 migrated bookings, which have no attendance data, are *not recorded* rather than no-shows. No-show is calculated, never stored.

**Status.** Implemented and live in `akoma`. 49 / 49 attendance tests pass on a fresh build and on a database migrated with
`db/dev_changes/004` (rehearsal log `system_attendance_2026-12-12_0002.txt`, 0 fingerprint differences). Latest full regression on
PostgreSQL 18: `system_attendance_2026-12-12_1522.txt`, 25 steps, 24 passed; the one not passed is Activity 8's comparison of the real `akoma` with a fresh
build, because `akoma` has not had change scripts 008–010 applied (`docs/TESTING.md` §8); on PostgreSQL 16: `presubmission_*` logs (§9). The
older log `..._0021.txt` (3 "not passed", none a product defect) is explained in [`docs/TESTING.md`](docs/TESTING.md) §8.

**Full justification:** [`docs/IMPROVEMENT.md`](docs/IMPROVEMENT.md). It covers the problem, why this was chosen over other candidates,
the rules, the files changed, the tests, the business value and the trade-offs.

## 11. Known limitations

**Not implemented**

- **The 21 migrated sessions have no room.** The CSVs record none, and no room is invented for them. Since the evaluation of
  2026-12-12 every new scheduled in-person session must name an active room (`AK014`, also when a session is changed to in person
  or its room is taken away), so the "no double-booked room" rule covers all new classes. Only the legacy import (an administrator
  acting as the system identity) may still create a session without one.
- **On the shared application login, the audit trusts the application to name the right person.** The database records *who*
  changed a row from `akoma.set_actor_staff(id)`, and each audit row also records the database login (`audit_log.session_login`).
  A staff member who has their own login (`staff.db_login`, set by an administrator) can act only as themself under it, even through
  `set_config`. The shared application login belongs to nobody, so on it the application still names the person at the desk: it
  cannot create or promote staff (D-03), but it can name any active staff member. Per-person logins for everyone, with no shared
  login, would remove that trust. See `docs/DESIGN_RATIONALE.md`, "Trust boundary", and §9.5.
- **Erasure reaches everything in the database, but not the input files.** `anonymise()` removes a member's name, e-mail and phone
  from `akoma.member`, the audit log never held them, and since 2026-12-12 the database deletes the member's notes in the same
  transaction and the admin-only raw CSV copy (`legacy`) holds no names, e-mails, phones or notes after the import. The lab's input
  files in `data/` are kept unchanged in the repository and still hold them, and so would any backup. See
  `docs/DESIGN_RATIONALE.md` §9.4 and §9.5.
- **Charges and payments are out of scope** (AMB-16). A disputed charge is investigated from the booking history and the plan and price
  on that date.
- **The Java layer covers two entities only**, as the brief requires: `Member` and `ClassSession`. Bookings, plans and attendance are
  used through SQL.

**Decisions still waiting for the owner.** These are implemented with the provisional choice shown in `MODEL.md` §13:

- AMB-08: the time zone (Africa/Accra assumed).
- AMB-24: how wide the audit scope should be.
- AMB-25: who may read member notes, and for how long they are kept.
- AMB-27: whether a phone number is required.

**Not tested, or only partly tested** (`docs/process/VERIFICATION_REPORT.md` §12.2)

- The real `akoma` does not have the grading-review fixes of 2026-12-12 yet: change scripts 008–014 have not been applied to it.
  The fixes themselves pass on fresh builds (`presubmission_2026-12-12_1818.txt`, `system_attendance_2026-12-12_1845.txt`; CI on
  PostgreSQL 17, runs 49014203902 and 49014420670, `docs/TESTING.md` §11).
  Applying them is the database owner's step: `db/tests/verify/92_dev_changes_status.sql` (read-only) lists which of 008–014 a database
  has and prints the command for each missing one; on 2026-12-12 it showed 008–013 missing in `akoma` (before 014 existed). Details in `docs/TESTING.md` §11.
- Setting up on a clean machine. Sections 6–9 were followed from a fresh clone on this machine, with throw-away database names
  (`docs/TESTING.md` §11). The CI job `clean-machine` repeats them on a fresh Windows runner with a new PostgreSQL 17 cluster, and
  passed on 2026-12-12 (runs 49005916910, 49014203902 and 49014420670, `docs/TESTING.md` §7). The runner image already has Maven and the PostgreSQL binaries, so
  installing those tools is not tested.
- Load at realistic volumes. Query plans at volume exist (`19_index_checks.sql`; the five business queries at about 175,000 bookings in
  `20_business_query_plans.sql`, `docs/TESTING.md` §11), but there is no load test with concurrent users.
- Lock and statement timeouts outside the Java layer. Java connections give up a lock wait after 5 s (`lock_timeout`, 55P03) and
  cancel any statement after 30 s (`statement_timeout`), set in `ConnectionFactory` and tested by R-D04 (locally on PostgreSQL 18.7,
  2026-12-12). Other clients, such as `psql`, set no timeout, so a lock they hold still blocks bookings for that class until released.
- Retrying a SERIALIZABLE transaction that fails. It is safe, because no overbooking happens, but the Java layer does not retry. The
  caller sees an error.
- Running the Java layer in a time zone other than UTC+0.
- Races between deactivating a **trainer** or a **room** and scheduling a session for it. On 2026-12-12 two-connection tests showed
  that both could commit, in either order. Both are fixed with advisory locks (`db/dev_changes/009_trainer_race_lock.sql`,
  `010_room_race_lock.sql`) and tested by `13_trainer_deactivation_race.sh` and `14_room_deactivation_race.sh` (locally on
  PostgreSQL 18.7, and in CI on PostgreSQL 17, run 49005916910). Not tested: one transaction that deactivates a trainer **and** a room while another schedules
  a session using both. The locks are taken in different orders there, so PostgreSQL could end one of them with a deadlock error
  (40P01); the rule would still hold.

**Fixed reporting dates.** Q1–Q3 use the lab's reference date, 2025-02-28. To run them for another period, edit the dates in the file.

## 12. Further documentation

| Topic | Document |
|---|---|
| Design decisions and why | [`docs/DESIGN_RATIONALE.md`](docs/DESIGN_RATIONALE.md) |
| Improvement beyond the brief (attendance) | [`docs/IMPROVEMENT.md`](docs/IMPROVEMENT.md) |
| Assumptions, open questions, reviewer feedback, model changes | [`docs/ASSUMPTIONS_AND_DECISIONS.md`](docs/ASSUMPTIONS_AND_DECISIONS.md) |
| Data model, ERDs, ambiguity log | [`MODEL.md`](MODEL.md), [`erd/`](erd) |
| Database setup details, rules for applications, error codes `AK001`–`AK014` | [`db/README.md`](db/README.md) |
| Schema implementation notes and deviations from the model | [`IMPLEMENTATION_NOTES.md`](docs/process/IMPLEMENTATION_NOTES.md) |
| SQL business queries: how each is answered | [`docs/SQL_QUERIES.md`](docs/SQL_QUERIES.md) |
| SQL business queries: Phase 7 report and results | [`BUSINESS_QUERIES.md`](docs/process/BUSINESS_QUERIES.md) |
| Java JDBC layer: design | [`docs/JDBC_ARCHITECTURE.md`](docs/JDBC_ARCHITECTURE.md) |
| Java JDBC layer: setup, run, evidence | [`java/README.md`](java/README.md) |
| Testing summary: scope, status, defects | [`docs/TESTING.md`](docs/TESTING.md) |
| Known flaws in the commit history (not rewritten) | [`docs/history/commit_history_notes.md`](docs/history/commit_history_notes.md) |
| Verification and testing evidence (full record) | [`VERIFICATION_REPORT.md`](docs/process/VERIFICATION_REPORT.md) |
| Internal codes (AMB-, D-, C-, DEF-, AK0xx ...) in plain words | [`docs/GLOSSARY.md`](docs/GLOSSARY.md) |
| Earlier phases (all phase reports: [`docs/process/`](docs/process)) | [`REQUIREMENTS.md`](docs/process/REQUIREMENTS.md), [`RECONNAISSANCE.md`](docs/process/RECONNAISSANCE.md), [`BASELINE_INVESTIGATION.md`](docs/process/BASELINE_INVESTIGATION.md), [`ROOT_CAUSE_AND_BUSINESS_RULES.md`](docs/process/ROOT_CAUSE_AND_BUSINESS_RULES.md) |
