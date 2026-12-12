# Testing and verification – summary

This is the short guide to how the Akoma system was tested, and what the evidence shows. The full record is
[`VERIFICATION_REPORT.md`](../VERIFICATION_REPORT.md): test designs, predictions made before each run, every result, and every defect
with its investigation. Each section below links to the relevant part. All results come from saved logs in
[`db/tests/results/`](../db/tests/results/). Nothing here is claimed without a log.

---

## 1. Scope and environment

**What was tested.** Everything in the brief:
- the schema and its constraints;
- the capacity rule under real concurrency;
- history and audit;
- the five business queries;
- the Java JDBC layer (CRUD, mapping, errors, resources, credentials);
- integration from Java down to the database;
- edge cases, member notes privacy, and the attendance improvement.

**How.**

| Item | Value |
|---|---|
| Database | PostgreSQL **18.7** on Windows, the owner's machine |
| Where tests run | A **throw-away database `akoma_verify`**, built from `db/schema/` and seeded from the CSV files for each run, then dropped. The real `akoma` is only **read**: read-only checks, and a schema fingerprint comparison |
| Java | Maven, pgJDBC 42.7.15, JUnit (versions in `java/pom.xml`), the `akoma_java` login with `akoma_app_role` |
| Scratch runs | Runs on a PostgreSQL 16 scratch database were used **only to predict results** before the real runs. They are never counted as evidence |
| Independence | Phase 6–8 logs were treated as a baseline, not as proof. Every requirement started as **NOT TESTED** in Phase 9 and needed a fresh run. Where possible, answers were compared with an **independent oracle** computed straight from the CSV files |
| Tests of the tests | Several suites include negative controls, to prove they *can* fail:<br>• **CC-3:** the race harness overbooks when the rule is switched off.<br>• **J-P01b:** the SQL scanner catches 4 of 4 unsafe snippets.<br>• **Mutation checks:** a resource leak, and each attendance trigger disabled in turn. Both ran on the scratch database only, so they are predictions, not evidence. |

## 2. Status values

| Status | Meaning |
|---|---|
| **PASS** | Executed in Phase 9 or later, and the result matched the expectation written down before the run |
| **FAIL** | Executed, and the result did not match. Every FAIL is kept in its log and explained in §8 |
| **BLOCKED** | Could not be executed (for example a missing script or broken tooling). Not counted as PASS or FAIL |
| **NOT TESTED** | No fresh execution yet |
| **NEEDS REVIEW** | Executed or inspected, but the outcome needs a decision or action from the owner, not a code fix |

Within a test log, **REVIEW** marks a probe whose correct answer was an owner decision, and **INFO** marks an observation with no
pass/fail.

## 3. Overall status

**52 requirements: 51 PASS · 0 FAIL · 0 BLOCKED · 0 NOT TESTED · 1 NEEDS REVIEW** (`VERIFICATION_REPORT.md` §3, latest totals).

| Still open | Status | What is needed |
|---|---|---|
| **VR-52: everything reachable from one repository link** | NEEDS REVIEW | All work is committed and pushed on `java/data-access`, but the commits after PR #3 are **not in `main`**, which is the branch a repository link opens. Merge them with a pull request |

Over time: 39 PASS and 4 FAIL after the first Phase 9 runs, then 47 PASS after the defect fixes, 50 after the improvement and owner
decisions, and 51 after the design rationale (`VERIFICATION_REPORT.md` §3.7).

## 4. Requirements traceability

Requirement sources: `REQUIREMENTS.md` (FR, NFR, BR, TC, DL) and the rules in `MODEL.md`. The full matrix, with implementation and
evidence for each row, is `VERIFICATION_REPORT.md` §3.

| Area | Requirements | Main tests | Status |
|---|---|---|---|
| **Schema integrity** | VR-01 build from empty · VR-02 tables · VR-03 primary keys · VR-04 foreign keys · VR-05 referential actions · VR-06 NOT NULL · VR-07 UNIQUE · VR-08 CHECK · VR-09 dates and times · VR-10 money · VR-11 active trainer · VR-12 no trainer overlap | DB-01…DB-13, Phase 6 K/R suites, R01 | **12 / 12 PASS** |
| **Capacity and concurrency** | VR-13 accept while places remain · VR-14 refuse when full · VR-15 cancellation frees a place, no revival · VR-16 only `booked` counts · VR-17 simultaneous bookings · VR-18 capacity not lowered below bookings · VR-19 unsafe isolation refused · VR-20 booking and cancellation windows | CAP-01…08, CC-1…6, CC-G, I-02 | **8 / 8 PASS** |
| **History and audit** | VR-21 plan change keeps the old period · VR-22 plan on any date · VR-23 no overlap, no back-dating · VR-24 bookings traceable, never deleted · VR-25 full booking history · VR-26 price history · VR-27–29 who and when for bookings, prices, plans · VR-30 actor required, audit append-only | HIS-01…10, R02, R16 | **10 / 10 PASS** |
| **Virtual classes and notes** | VR-31 virtual sessions without a rebuild · VR-32 notes isolated and append-only, no content in audit · VR-33 notes recommendation | DB-13, I-03, N-01…10, I-04, document review | **3 / 3 PASS** |
| **Business queries** | VR-34 Q1 · VR-35 Q2 · VR-36 Q3 · VR-37 Q4 · VR-38 Q5 · VR-39 one-line notes | BQ-01…08, CSV oracle, time-zone runs | **6 / 6 PASS** |
| **Java JDBC layer** | VR-40 Member CRUD · VR-41 ClassSession CRUD · VR-42 parameterised SQL only · VR-43 mapping · VR-44 error translation · VR-45 no credentials exposed · VR-46 setup from a clean clone · VR-47 resources closed · VR-48 runnable demo · VR-49 database rules protect the app | Phase 8 M/S/T tests, J-*, RES-*, I-01…06 | **10 / 10 PASS** |
| **Deliverables** | VR-50 improvement beyond the brief · VR-51 design rationale · VR-52 one repository link | DEL-01…03 | **2 PASS, 1 NEEDS REVIEW** |

**A note on older evidence rows.** Some rows quote counts from before attendance was added: "11 tables" (VR-02), "21 FKs" (VR-04) and
"20 RESTRICT + 1 NO ACTION" (VR-05). When attendance added 2 tables and 5 foreign keys, those test expectations were updated to
**13 tables, 26 FKs, 43 triggers**, each change commented in the test file, and they passed again (`VERIFICATION_REPORT.md` §11A).

## 5. Results by area

### 5.1 Database integrity (`VERIFICATION_REPORT.md` §4)

- **Build and seed from scratch.** Passed. The seed checks C1–C11 all pass. CSV booking 94 is refused with **AK001** (over capacity)
  and booking 95 with **23505** (duplicate). Both are kept in the `legacy` schema.
- **Phase 9 constraint suite:** 166 PASS, 1 FAIL (DEF-01), 1 REVIEW (DB-10d), 2 INFO. After the fixes and the owner decisions:
  **168 PASS, 0 REVIEW**. The Phase 6 suites (45 checks) were re-run and passed.
- **Every constraint was tested both ways.** One valid case and one invalid case each, and the refusal had to come from the
  **named** constraint. Boundaries were checked on both sides (capacity 1 / 0, price 0.01 / 0, duration 600 / 601 minutes).
- **The real `akoma` matches the scripts.** Its schema fingerprint is identical to a fresh build: 386 of 386 lines, 0 differences
  (E-D01, latest run `system_activity8_2026-12-12_0026.txt`, after `004` and `005` were applied).

### 5.2 Capacity and concurrency (§5)

| Part | Result |
|---|---|
| Sequential rules (CAP-01…08) | **32 / 32 PASS** |
| Real concurrent connections (CC-1…6, CC-G) | **29 PASS, 2 INFO, 0 FAIL**. Never overbooked. Losers waited for the session lock (2.03 s, 1.56 s, 3.07 s) and then got AK001 |
| Negative control CC-3 (rule switched off) | **Overbooked 9/5**, which proves the races were real |
| 8 Java threads, last 2 places (I-02) | **Exactly 2 booked, 6 AK001, final 3/3**, in each of three runs, with a different winner order each time |

The two INFO rows: under SERIALIZABLE the loser gets `40001` and must retry (CC-4). A place freed by a cancellation can only be booked
once the cancellation commits (CC-6).

### 5.3 Historical data and audit (§6)

- **First run:** 70 PASS, 1 FAIL (DEF-02), 3 REVIEW. **After the fixes:** 74 / 74 PASS.
- **Membership.** The plan was correct on 7 test dates, including both change days. Across the seed, **0 of 480 member-days** have zero
  or several plans.
- **Migration.** 95 CSV bookings = 93 migrated + 2 refused + 0 missing.
- **Prices.** Correct on both sides of each change date. Editing, back-dating and deleting were all refused.
- **Audit.** Correct actor and time for bookings (by staff and by member), prices and plan periods. No note content and no old e-mail
  appears in the audit log. The audit log cannot be changed.

### 5.4 SQL business queries (§7)

- **First run:** 46 PASS, 1 FAIL (DEF-03), 1 REVIEW. **After the fix:** **49 / 49 PASS**.
- **Q1, Q2, Q4 and Q5 equal an answer computed independently from the CSV files.**
- **Q3 also matches the oracle**, and its window is exact to the minute.
- All five queries give identical results with the client in UTC+14 and UTC−11. Each has its one-line note.

How each query works: [`SQL_QUERIES.md`](SQL_QUERIES.md).

### 5.5 Java CRUD (§8)

- **First run:** 72 tests, 69 PASS, 3 FAIL. The 3 failures were predicted: DEF-01, DEF-02 and DEF-04 reproduced through the Java API.
- **After the fixes:** **89 / 89 PASS** (48 Phase 8 + 41 Phase 9).
- **What was checked:**
  - changes were committed and read back on a **second connection**;
  - a failed create leaves nothing behind;
  - every field maps correctly, including NULL foreign keys as `null`, and instants are exact across JVM time zones;
  - "delete" keeps history, and a real `DELETE` is refused with `42501`;
  - the SQL scan finds no unsafe SQL, with its negative control;
  - no password appears in any message.
- `DaoDemo` and `ConnectionCheck` PASS.

### 5.6 Resource management (§8A)

**18 / 18 PASS.**
- Every DAO method opens and closes exactly one statement, and the result sets balance, on success, SQL-error and mapper-error paths.
- 1,000 repeated calls show no growth.
- 150 transactions leave no open sessions.
- After the JVM exits there are 0 application sessions and 0 locks.
- A mutation check (removing a close) made the tests fail. That was on the scratch database only.

### 5.7 Integration (§9)

**I-01…I-06 PASS on three runs:**
- A full class surfaces in Java as `BusinessRuleException AK001`.
- The 8-thread race is safe.
- A virtual class completes its lifecycle.
- The application login cannot read notes (`42501`).
- A write without an actor is refused (AK008) and nothing is saved.
- Unicode and hostile text survive the round trip.

### 5.8 Edge cases (§10)

- **Every edge case in the Phase 9 brief** is mapped to a test (§10.1).
- **Notes privacy, N-01…N-10:** all PASS.
- **E-01…E-08:** all PASS after the owner decisions.
  - E-06: names are now limited to 200 characters.
  - E-07 and E-08: the cancellation time is now stamped by the database.

### 5.9 Attendance improvement (§11A, §11B)

- **49 / 49 attendance tests.** Every refusal has a control. Disabling each of the 7 rule triggers in turn made a test fail, but that
  check ran on the scratch database only.
- **Change script `004` rehearsed:** 384 / 384 fingerprint lines, 0 differences. A second run is refused.
- **Applied to the real `akoma`**, which then matched a fresh build exactly.
- **Full regression:** every other suite still passes, including Java 89 / 89.

## 6. Defects found, corrections and retests

| ID | Severity | What was wrong | Correction | Retest |
|---|---|---|---|---|
| **DEF-05** | Medium–High | A booking could be cancelled **after its class had started**, by sending a back-dated `cancelled_at` | The database stamps `cancelled_at = now()`. Inserting an already-cancelled booking is refused (`13_booking_rules.sql`) | R16-a…f PASS. E-07 and E-08 PASS |
| **DEF-02** | Medium | The application could credit a booking or other change to the system identity "Legacy import", or to a former employee | New trigger `trg_actor_accountable` on every actor column: system identity only for administrators, never inactive staff (AK008) (`17_audit.sql`) | HIS-10m, HIS-10p, R02-a…l (12/12), J-A01 PASS |
| **DEF-01** | Medium | An inactive trainer could be scheduled to lead a session | `trg_class_session_trainer_available` (AK010), plus a guard: a trainer with future sessions cannot be deactivated (`16_history_rules.sql`) | DB-11b, R01-a…n (14/14), J-A03 PASS |
| **DEF-03** | Low–Medium | Q3 listed a member who had already booked a later class as "only cancelled bookings" | No upper bound on the class date. "Never booked" is now as of the reference date (owner decision) | BQ-03i/j/k/l PASS |
| **DEF-04** | Medium for the submission, none for the studio | `java/.env.example` was missing the three database settings, so a fresh clone could not run | Settings added with a placeholder password | J-S03 PASS |

**Getting the fixes into the real database.** All five fixes are in the build scripts. For the existing `akoma`,
`db/dev_changes/003_verification_defect_fixes.sql` was rehearsed (0 differences, second run refused), then applied. Activity 8 confirmed
the real database then matched a fresh build (`VERIFICATION_REPORT.md` §11.0.9).

**Test-tooling faults.** These were faults in the test scripts, not in the product. They are logged so that no FAIL is left unexplained:

| ID | Fault | Fix |
|---|---|---|
| TD-01 | The schema fingerprint treated Windows/Unix line endings as code changes | Line endings normalised. A real code change is still detected |
| TD-02 | The notes and edge script could not find the shared test harness | Path corrected |
| TD-03 | The `004` rehearsal ran against a commit that already contained `004` | The runner now reports that part as SKIPPED, pointing to the valid rehearsal run |

**Changes to test expectations.** An expectation was changed only when an **owner decision changed the requirement**, never to make a
failing test pass. Each change is commented in its file (`VERIFICATION_REPORT.md` §11.0.2, §11A).

**Owner decisions taken during testing:**
- **OBS-15:** naming another *active* staff member on a row is allowed.
- **DEF-03:** a later booking means the member has not stopped coming.
- **DEF-01:** a trainer with future sessions cannot be deactivated.
- **OBS-16:** the database stamps cancellation times.
- **DB-10d:** a price with 3 decimals is rounded half-up to the pesewa.
- **E-06:** names are at most 200 characters.

## 7. Known issues and what was not tested

**Open observations** (none is a defect, and each is recorded in `VERIFICATION_REPORT.md`):

| ID | Observation | Impact |
|---|---|---|
| OBS-20 | Check A1 in `run_verification.ps1` expects the Phase 6 row counts (12 members, 21 sessions). The real `akoma` has 13 and 22, because of the Java demo's rows, so A1 fails and the read-only checks A2–A4 are skipped on `akoma` | Tooling only. The same checks pass on `akoma_verify`. The fix would be to make A1 accept "at least" the seed counts |
| OBS-17 | No statement or lock timeout is set. A blocked call waits until the lock is released | A long-held lock blocks bookings for that one class |
| OBS-14 | No automatic retry after a SERIALIZABLE `40001` | Only matters if a caller chooses SERIALIZABLE. The Java layer uses READ COMMITTED |
| OBS-22 | Deactivating a trainer and creating a session for them at the same instant was tested one after the other, not raced | A theoretical race, unlikely at this studio's scale |

**Not tested, or only partly** (§12.2):
- **Setting up from a fresh clone on a new machine, end to end.** VR-46 covers the settings template, not a full walk-through of the
  README.
- **Volume and performance.** All data is the seed plus test rows (about 100 bookings). Indexes were justified by query plans, not timed
  at scale.
- **The Java side with the JVM outside UTC±0.** Partly covered: J-E03 proves instants survive any JVM zone.
- **Concurrency at scale.** Races used 2–6 connections and 8 Java threads on one machine.

**Requirements not enforced, so not testable as rules.** These are documented in `docs/DESIGN_RATIONALE.md` §4.2 and §9.4:
- PLN-09, "a plan is required to book";
- "every member has at least one membership period";
- category-based access to notes;
- a retention job for notes;
- removing a member's notes when they are anonymised.

## 8. How to re-run the evidence

From the repository root, typing the `postgres` password when asked. Each runner writes a timestamped log to `db/tests/results/`:

| Command | Covers |
|---|---|
| `powershell -ExecutionPolicy Bypass -File db\tests\system\run_attendance.ps1` | **Everything:** attendance tests, defect retests, and the regression of Activities 2–8 and the Phase 6 suite |
| `powershell -ExecutionPolicy Bypass -File db\tests\system\run_activity<N>.ps1` | One area: 2 schema, 3 capacity, 4 history and audit, 5 queries, 6 Java, 7 resources, 8 integration and edge cases, 9 defect retests |
| `powershell -ExecutionPolicy Bypass -File db\tests\run_verification.ps1` | The Phase 6 suite, including the two-connection race (A1 fails on `akoma` because of OBS-20) |
| `mvn test "-Dtest=JdbcMemberDaoIntegrationTest,JdbcClassSessionDaoIntegrationTest,TransactionRunnerIntegrationTest"` (from `java/`) | The 48 Phase 8 Java tests against the database in `java/.env`. They roll back, so they are safe on `akoma`. **Run all 89 only through `run_activity6.ps1`**: the Phase 9 tests commit rows, and must only touch the throw-away `akoma_verify` |
| `psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f sql/tests/business_queries_edge_cases.sql` | Phase 7 query edge cases, rolled back |

**What to expect from the latest full regression** (`system_attendance_2026-12-12_0021.txt`): 24 PASS and 3 FAIL, none in the product.
- 2 are TD-03, now reported as SKIPPED.
- 1 is the Phase 6 suite failing because of OBS-20.
