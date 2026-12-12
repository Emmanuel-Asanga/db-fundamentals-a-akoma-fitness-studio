# Testing and verification – summary

This is the short guide to how the Akoma system was tested, and what the evidence shows. The full record is
[`VERIFICATION_REPORT.md`](process/VERIFICATION_REPORT.md): test designs, predictions made before each run, every result, and every defect
with its investigation. Each section below links to the relevant part. All results come from saved logs in
[`db/tests/results/`](../db/tests/results). Nothing here is claimed without a log.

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
| Database | PostgreSQL **18.7** on Windows, the owner's machine. The pre-submission fixes (§9) were also run on PostgreSQL **16.15** |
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
| **CI-VERIFIED** | Executed and passed in CI (GitHub Actions, PostgreSQL 17). Used for §11, which since 2026-12-12 also has a saved local run (§8) |

Within a test log, **REVIEW** marks a probe whose correct answer was an owner decision, and **INFO** marks an observation with no
pass/fail.

**"Owner decision" in these documents** means a business rule that the brief left open and that **I decided**, standing in for the
studio owner because she was not available to ask. Each one is listed in §6 and in `docs/ASSUMPTIONS_AND_DECISIONS.md` so that she can
overturn it. None of them was made by the business.

## 3. Overall status

**52 requirements: 52 PASS · 0 FAIL · 0 BLOCKED · 0 NOT TESTED · 0 NEEDS REVIEW** (`process/VERIFICATION_REPORT.md` §3, latest totals).

Over time: 39 PASS and 4 FAIL after the first Phase 9 runs, then 47 PASS after the defect fixes, 50 after the improvement and owner
decisions, 51 after the design rationale, and 52 once the work was merged into `main` (VR-52, PRs #4 and #5).

These 52 results come from the saved local logs. They do not cover the 2026-12-12 grading-review fixes (§11), merged after PRs #6–#8:
those are **CI-VERIFIED**, and they also pass in the saved local full regression `db/tests/results/system_attendance_2026-12-12_1522.txt` (§8).

## 4. Requirements traceability

Requirement sources: `process/REQUIREMENTS.md` (FR, NFR, BR, TC, DL) and the rules in `MODEL.md`. The full matrix, with implementation and
evidence for each row, is `process/VERIFICATION_REPORT.md` §3.

| Area | Requirements | Main tests | Status |
|---|---|---|---|
| **Schema integrity** | VR-01 build from empty · VR-02 tables · VR-03 primary keys · VR-04 foreign keys · VR-05 referential actions · VR-06 NOT NULL · VR-07 UNIQUE · VR-08 CHECK · VR-09 dates and times · VR-10 money · VR-11 active trainer · VR-12 no trainer overlap | DB-01…DB-13, Phase 6 K/R suites, R01 | **12 / 12 PASS** |
| **Capacity and concurrency** | VR-13 accept while places remain · VR-14 refuse when full · VR-15 cancellation frees a place, no revival · VR-16 only `booked` counts · VR-17 simultaneous bookings · VR-18 capacity not lowered below bookings · VR-19 unsafe isolation refused · VR-20 booking and cancellation windows | CAP-01…08, CC-1…6, CC-G, I-02 | **8 / 8 PASS** |
| **History and audit** | VR-21 plan change keeps the old period · VR-22 plan on any date · VR-23 no overlap, no back-dating · VR-24 bookings traceable, never deleted · VR-25 full booking history · VR-26 price history · VR-27–29 who and when for bookings, prices, plans · VR-30 actor required, audit append-only | HIS-01…10, R02, R16 | **10 / 10 PASS** |
| **Virtual classes and notes** | VR-31 virtual sessions without a rebuild · VR-32 notes isolated and append-only, no content in audit · VR-33 notes recommendation | DB-13, I-03, N-01…10, I-04, document review | **3 / 3 PASS** |
| **Business queries** | VR-34 Q1 · VR-35 Q2 · VR-36 Q3 · VR-37 Q4 · VR-38 Q5 · VR-39 one-line notes | BQ-01…08, CSV oracle, time-zone runs | **6 / 6 PASS** |
| **Java JDBC layer** | VR-40 Member CRUD · VR-41 ClassSession CRUD · VR-42 parameterised SQL only · VR-43 mapping · VR-44 error translation · VR-45 no credentials exposed · VR-46 setup from a clean clone · VR-47 resources closed · VR-48 runnable demo · VR-49 database rules protect the app | Phase 8 M/S/T tests, J-*, RES-*, I-01…06 | **10 / 10 PASS** |
| **Deliverables** | VR-50 improvement beyond the brief · VR-51 design rationale · VR-52 one repository link | DEL-01…03 | **3 / 3 PASS** (VR-52 holds once the last fix branch is merged, §10 C-01) |

**A note on older evidence rows.** Some rows quote counts from before attendance was added: "11 tables" (VR-02), "21 FKs" (VR-04) and
"20 RESTRICT + 1 NO ACTION" (VR-05). When attendance added 2 tables and 5 foreign keys, those test expectations were updated to
**13 tables, 26 FKs, 43 triggers**, each change commented in the test file, and they passed again (`process/VERIFICATION_REPORT.md` §11A).

## 5. Results by area

### 5.1 Database integrity (`process/VERIFICATION_REPORT.md` §4)

- **Build and seed from scratch.** Passed. The seed checks C1–C11 all pass (C12, added before submission, too). CSV booking 94 is refused with **AK001** (over capacity)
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
- **After the fixes:** **89 / 89 PASS** (48 Phase 8 + 41 Phase 9). After the pre-submission changes (§9) the suite has **94 tests
  (53 + 41): 94 / 94 PASS** (`system_activity6_2026-12-12_0712.txt`). The 2026-12-12 review fixes add M18–M22 and R-D04: **100 tests
  (58 + 42)**, 100 / 100 PASS locally on PostgreSQL 18.7 (log not saved; CI on PostgreSQL 17).
- **What was checked:**
  - changes were committed and read back on a **second connection**;
  - a failed create leaves nothing behind;
  - every field maps correctly, including NULL foreign keys as `null`, and instants are exact across JVM time zones;
  - "delete" of history keeps it, and a real `DELETE FROM member` is refused with `42501` (J-D02);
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
- **Full regression:** every other suite still passes, including Java 89 / 89 at the time (100 / 100 now).

## 6. Defects found, corrections and retests

| ID | Severity | What was wrong | Correction | Retest |
|---|---|---|---|---|
| **DEF-05** | Medium–High | A booking could be cancelled **after its class had started**, by sending a back-dated `cancelled_at` | The database stamps `cancelled_at = now()`. Inserting an already-cancelled booking is refused (`13_booking_rules.sql`) | R16-a…f PASS. E-07 and E-08 PASS |
| **DEF-02** | Medium | The application could credit a booking or other change to the system identity "Legacy import", or to a former employee | New trigger `trg_actor_accountable` on every actor column: system identity only for administrators, never inactive staff (AK008) (`17_audit.sql`) | HIS-10m, HIS-10p, R02-a…l (12/12), J-A01 PASS |
| **DEF-01** | Medium | An inactive trainer could be scheduled to lead a session | `trg_class_session_trainer_available` (AK010), plus a guard: a trainer with future sessions cannot be deactivated (`16_history_rules.sql`) | DB-11b, R01-a…n (14/14) PASS. (J-A03 was re-purposed for D-03 in §9; DEF-01 stays covered by R01) |
| **DEF-03** | Low–Medium | Q3 listed a member who had already booked a later class as "only cancelled bookings" | No upper bound on the class date. "Never booked" is now as of the reference date (owner decision) | BQ-03i/j/k/l PASS |
| **DEF-04** | Medium for the submission, none for the studio | `java/.env.example` was missing the three database settings, so a fresh clone could not run | Settings added with a placeholder password | J-S03 PASS |

**Getting the fixes into the real database.** All five fixes are in the build scripts. For the existing `akoma`,
`db/dev_changes/003_verification_defect_fixes.sql` was rehearsed (0 differences, second run refused), then applied. Activity 8 confirmed
the real database then matched a fresh build (`process/VERIFICATION_REPORT.md` §11.0.9).

**Test-tooling faults.** These were faults in the test scripts, not in the product. They are logged so that no FAIL is left unexplained:

| ID | Fault | Fix |
|---|---|---|
| TD-01 | The schema fingerprint treated Windows/Unix line endings as code changes | Line endings normalised. A real code change is still detected |
| TD-02 | The notes and edge script could not find the shared test harness | Path corrected |
| TD-03 | The `004` rehearsal ran against a commit that already contained `004` | The runner now reports that part as SKIPPED, pointing to the valid rehearsal run |

**Changes to test expectations.** An expectation was changed only when an **owner decision changed the requirement**, never to make a
failing test pass. Each change is commented in its file (`process/VERIFICATION_REPORT.md` §11.0.2, §11A).

**Decisions I took during testing** ("owner decisions", see §2):
- **OBS-15:** naming another *active* staff member on a row is allowed.
- **DEF-03:** a later booking means the member has not stopped coming.
- **DEF-01:** a trainer with future sessions cannot be deactivated.
- **OBS-16:** the database stamps cancellation times.
- **DB-10d:** a price with 3 decimals is rounded half-up to the pesewa.
- **E-06:** names are at most 200 characters.

## 7. Known issues and what was not tested

**Open observations** (none is a defect, and each is recorded in `process/VERIFICATION_REPORT.md`):

| ID | Observation | Impact |
|---|---|---|
| OBS-20 | **Fixed before submission.** Check A1 compared total row counts with the Phase 6 seed, so it failed once the Java demo had added rows | A1 now counts only the rows the seed loaded (audited as the Legacy import) and reports the rows added since |
| OBS-17 | **Fixed for the Java layer (2026-12-12).** `ConnectionFactory` sets `lock_timeout` 5 s and `statement_timeout` 30 s; R-D04 shows a blocked call ending with 55P03 after about 5 s. Clients other than the Java layer still set none | A lock held by such a client still blocks bookings for that one class |
| OBS-14 | No automatic retry after a SERIALIZABLE `40001` | Only matters if a caller chooses SERIALIZABLE. The Java layer uses READ COMMITTED |
| OBS-22 | **Fixed for trainers (2026-12-12).** A two-connection test (`13_trainer_deactivation_race.sh`) showed that deactivating a trainer and creating a session for them could both commit, in either order. Migration 009 adds advisory locks; the test now passes in both orders (§11). **Fixed for rooms (2026-12-12)**: the same race, reproduced by `14_room_deactivation_race.sh` (both orders failed), is fixed by migration 010 the same way | Not raced: one transaction deactivating a trainer and a room together against a session using both; possible deadlock error (40P01), rule kept |

**Not tested, or only partly** (§12.2):
- **Setting up on a new machine.** README sections 6–9 were followed from a fresh clone on 2026-12-12 (§11), but on this machine,
  with its tools already installed, and with throw-away names in place of `akoma` and `akoma_java`. The CI job `clean-machine`
  (2026-12-12) follows the same sections in Windows PowerShell 5.1 on a fresh `windows-latest` runner, on a PostgreSQL 17 cluster it
  creates with a random password; only the three interactive steps (password prompt, `\password`, editing `.env`) are scripted. Its
  steps were simulated locally in a temporary clone (PostgreSQL 18.7, throw-away names; all 9 README steps passed, 58 and then 100
  Java tests, demo completed); its later step "plain `mvn test` on akoma, 42 skipped" was not in that simulation, only checked the
  same way on a throw-away database (§8 table, `mvn test` row). On GitHub the first run (`30d86ed`) hung in the cluster start step:
  piping `pg_ctl start` let the server hold the step's output open; fixed in `908e62e` and reproduced/checked locally first. CI run
  49005916910 (2026-12-12, commit `908e62e`, pull request #10) then passed every step of the job on PostgreSQL 17: dry-run seed 12
  PASS, ConnectionCheck `CONNECTION OK` on server 17, queries, edge cases and attendance reports, demo completed, 58 Phase 8 tests,
  plain `mvn test` on `akoma` 100 run / 42 skipped, and `run_activity6.ps1` (100 tests, J-S06) with exit 0. After the rooms and
  own-login change, runs 49014203902 (commit `80c721f`, pull request #11) and 49014420670 (the merge `3e89b39` on `main`) passed
  every step of all three jobs again (job and step results read from the GitHub API; the step logs were not read). Maven and the
  PostgreSQL binaries come with the runner image, so installing them is not tested.
- **Volume and performance.** The suites run on the seed plus test rows (about 100 bookings). Query plans at volume exist for the
  access patterns (`19_index_checks.sql`, 20,000 bookings) and for the five business queries (`20_business_query_plans.sql`, about
  175,000 bookings, §11). Neither is a load test: no concurrent users, single runs, warm cache.
- **The Java side with the JVM outside UTC±0.** Partly covered: J-E03 proves instants survive any JVM zone.
- **Concurrency at scale.** Races used 2–6 connections and 8 Java threads on one machine.

**Requirements not enforced, so not testable as rules.** These are documented in `docs/DESIGN_RATIONALE.md` §4.2 and §9.4:
- PLN-09, "a plan is required to book";
- "every member has at least one membership period";
- category-based access to notes;
- a retention job for notes.

(Removing a member's notes when they are anonymised is enforced since 2026-12-12 and tested in §11.)

## 8. How to re-run the evidence

From the repository root, typing the `postgres` password when asked. Each runner writes a timestamped log to `db/tests/results/`:

| Command | Covers |
|---|---|
| `powershell -ExecutionPolicy Bypass -File db\tests\system\run_attendance.ps1` | **Everything:** attendance tests, defect retests, and the regression of Activities 2–8 and the Phase 6 suite |
| `powershell -ExecutionPolicy Bypass -File db\tests\system\run_activity<N>.ps1` | One area: 2 schema, 3 capacity, 4 history and audit, 5 queries, 6 Java, 7 resources, 8 integration and edge cases, 9 defect retests |
| `powershell -ExecutionPolicy Bypass -File db\tests\run_verification.ps1` | The Phase 6 suite, including the two-connection race |
| `mvn test "-Dtest=JdbcMemberDaoIntegrationTest,JdbcClassSessionDaoIntegrationTest,TransactionRunnerIntegrationTest"` (from `java/`) | The 58 Phase 8 Java tests against the database in `java/.env`. They roll back, so they are safe on `akoma`. **Run all 100 through `run_activity6.ps1`** (`mvn -Pverification test`): the Phase 9 tests commit rows, and must only touch the throw-away `akoma_verify`. Each Phase 9 class checks the database name first: plain `mvn test` (which includes them since 2026-12-12) reports them SKIPPED, with the reason, on any other database and writes nothing; `-Pverification` fails instead. Checked on 2026-12-12 on throw-away databases: wrong name, plain → 100 run, 42 skipped, 0 rows added; wrong name, `-Pverification` → 3 classes refused, build failed, 0 rows added; `akoma_verify`, plain → 100 PASS |
| `psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f sql/tests/business_queries_edge_cases.sql` | Phase 7 query edge cases, rolled back |
| `psql -X -U postgres -d <throw-away build> -v ON_ERROR_STOP=1 -f db/tests/20_business_query_plans.sql 2> plans.txt > /dev/null` | Plans of the five business queries at volume, with and without the four indexes, rolled back; refuses to run on `akoma` |

**Latest full regression on PostgreSQL 18:** `system_attendance_2026-12-12_1522.txt` (2026-12-12 15:22), 25 steps, 24 passed. It includes
`11_consistency_retests.sql`, `12_review_fixes_tests.sql` and all 100 Java tests (M18–M21 among them), all PASS. The one step not passed
is Activity 8 E-D01, "real `akoma` = fresh build": all 40 differing fingerprint lines are objects that `db/dev_changes/008`, `009` and
`010` create or change, and none of them has been applied to `akoma` (no `room` table there). It passes once they are applied (§11).
The earlier full regression, `system_attendance_2026-12-12_0710.txt` (23 steps, 0 not passed), predates §10 and §11.

**History – the earlier log** `system_attendance_2026-12-12_0021.txt`: 24 PASS and 3 FAIL, none in the product.
- 2 are TD-03, now reported as SKIPPED.
- 1 is the Phase 6 suite failing because of OBS-20 (now fixed, see §7).

## 9. Pre-submission fixes (D-01 to D-14)

An independent pre-submission audit listed 14 findings. What changed, and how each was checked:

| ID | Finding | Change | Checked by |
|---|---|---|---|
| D-01 | Java "delete" was only anonymise/cancel | `ClassSessionDao.delete()`: a real SQL DELETE for a session created by mistake (scheduled, not started, never booked), audited. Trigger `trg_class_session_delete_rules` refuses any other session (AK009). App role: DELETE on `class_session` only. Demo steps S9–S12 | SQL DB-05s1–s6; Java S23–S27 |
| D-02 | Log `..._0021.txt` says "Not passed: 3" while the docs said all passed | Explained in §8 and `IMPROVEMENT.md` (TD-03 rehearsal after commit, OBS-20). OBS-20 fixed | `verify/90_akoma_readonly.sql` A1 |
| D-03 | The app login could create an "owner" and act as it | App role reads `staff`/`trainer` only. Remaining trust in the application documented (`DESIGN_RATIONALE.md` §6.5). J-A03 now asserts 42501 (AK010 stays covered by `09_defect_retests.sql`) | HIS-10t–v; S8 catalogue; J-A03 |
| D-04 | Health notes and phones kept in `legacy` | Blanked after the seed checks (`db/seed/99b_…`) | Seed check C12 |
| D-05, D-11 | Q3 counted bookings on studio-cancelled classes; window and "as of" not explained | Q3 counts only classes that went ahead; comments explain the 31-date window and the as-of rule | Seed and edge results unchanged; probe member listed |
| D-06 | Design rationale too long | One-page summary at the top of `DESIGN_RATIONALE.md` (~780 words) | Read |
| D-07 | RESTRICT tests expected 23001 only (PostgreSQL 18) | Accept 23001 or 23503 | Phase 9 suite 02 and Phase 6 R1–R5 pass on 16.15 |
| D-08 | ERD vs DDL drift | Logical ERD: staff role `general`, `member.email` optional, `plan_price` UK, `member_note` in `akoma_private`; `MODEL.md` §6 | Side by side with `db/schema` |
| D-09 | Stale statuses | VR-52 closed (merged), MODEL approval status | grep |
| D-10 | "mentor" wording, "owner decision" | Reworded; "owner decision" defined in §2 | grep |
| D-12 | Rooms | Not modelled (AMB-01); the extension path is written in the README and the rationale summary | – |
| D-13 | Placeholder CVE comment in `pom.xml` | Neutral comment | Read |
| D-14 | Repo tidiness | README no longer claims the brief is in the repo; orphan `erd/*-1.png` removed | `ls erd/` |

Not changed on purpose: the Q1–Q3 reference date stays a literal, because `run_activity5.ps1` extracts the statements and feeds them
without extra psql variables. The old timestamped logs are kept, because the documents link to them as evidence.

**Evidence so far.** `db/tests/results/presubmission_2026-12-12_0200.txt` (PostgreSQL 16.15, Linux, runner
`db/tests/system/run_presubmission.sh`): build and seed (C1–C12) PASS; every SQL suite PASS (Phase 6: 8 + 45 + 15 + 33; Phase 9:
174 + 32 + 77 + 20 + 34 + 49); the official queries run; `006` applied to the previous schema gives **0 fingerprint differences**,
and a second run is refused. Java main and test sources compile (`javac --release 21`); the Java tests and the demo were **not** run
there, because no Maven repository was reachable.

**Final run on the owner's machine (PostgreSQL 18, Windows, 2026-12-12 07:10), after `006` was applied to `akoma`:**
`db/tests/results/system_attendance_2026-12-12_0710.txt` - **23 steps, 0 not passed** (Part B SKIPPED as designed, TD-03).
- Phase 6 suite `verification_2026-12-12_0710.txt`: 15 steps, 0 failed. A1 now passes on the used `akoma` (seed intact; 32 members,
  14 sessions, 10 bookings added since by staff).
- Java `system_activity6_2026-12-12_0712.txt`: **94 tests, 0 failures, 0 errors**, including S23-S27 (`delete`) and the new J-A03.
- Activity 8 (`system_activity8_2026-12-12_0714.txt`): the real `akoma` equals a fresh build.
- DAO demo (run `20261212-070829` on `akoma`): all checks passed, including S9-S12 - session 2273 deleted and audited, the delete of
  the cancelled session 2272 refused with AK009. *That run and the 07:08 DAO-test run on `akoma` were read from the console and not
  saved.* The saved evidence of the same steps is the `akoma_verify` run in `system_activity6_2026-12-12_0712.txt`, extracted to
  `java/evidence/test_run.txt` and `demo_run.txt`.

## 10. Consistency-audit fixes (C-01 to C-19)

A cross-project consistency audit (2026-12-12) compared the brief, the model, the DDL, the seed, the queries, the Java layer, the tests
and the documents with one another. It found 19 inconsistencies. What changed, and how each was checked:

| ID | Inconsistency | Change | Checked by |
|---|---|---|---|
| C-01 | `main` (the repository link) lacked the D-01…D-14 fixes | **Open until merged:** merge the fix branch into `main` by pull request | `git log origin/main` contains the fix commits |
| C-02 | A class that had happened could be given another trainer, time or capacity, which rewrote Q1/Q2 | `trg_class_session_rules`: once a class has started, its type, trainer, times, capacity and delivery cannot change; a future class cannot be moved into the past (AK003). Cancelling and the legacy import still work | `11_consistency_retests.sql` C02-a…k (Q2 unchanged after every attempt; controls for rescheduling, cancelling, legacy) |
| C-05 | A session's cancellation time was taken from the client (bookings' was not) | The same trigger stamps `cancelled_at = now()`; only the legacy import keeps a supplied time | C05-a…c |
| C-06 | D-01 was not in the model or the table comment | `MODEL.md` AMB-45, §5, §6.2; `09_class_session.sql` header and comment | `db/dev_changes/007` sets the same comment; fingerprint |
| C-03, C-19 | Erasure claims went further than the system | Rationale summary, §6.5, §9.4, MODEL AMB-26, README §11: notes and the admin-only legacy copy are named as not erased. Notes-category comment corrected | Read. (Blanking legacy names/e-mails was rejected at the time, because the independent query oracle in `05_queries_verdicts.sql` read them. Later the same day it was built: the oracle reads `data/*.csv` instead, see the "Legacy copy (issue 9)" row in §11 and `db/dev_changes/013`) |
| C-04 | `java/evidence/` predated D-01 | `test_run.txt` and `demo_run.txt` replaced by unchanged extracts of `system_activity6_2026-12-12_0712.txt`; `db_state.txt` labelled as a 2026-12-11 snapshot | Read |
| C-07 | Check-in timeline told two ways | MODEL §15 now gives 15:49 / 15:53 / 17:21 and the verbal-only status | Read |
| C-08, C-09 | Test counts and "latest log" disagreed | 94 = 53 + 41 everywhere at the time (now 100 = 58 + 42); §4 VR-50…52 3/3; latest regression = 0710; runner labels fixed | grep |
| C-10 | The first audit sat in `Claude outputs/` as if current | Moved to `docs/history/`, marked superseded | `ls` |
| C-11 | Rows in the real `akoma` that README did not mention | README §8 names them (A1 reports them) | `verify/90_akoma_readonly.sql` A1 |
| C-12…C-18 | Versions, table counts, C1–C12, AK001–AK011, Phase 7 report, note counts, NO ACTION | Text corrected | grep |

**Evidence.** `db/tests/results/presubmission_2026-12-12_0758.txt` (PostgreSQL 16.15, `run_presubmission.sh`): build, seed C1–C12, all 11 SQL suites
(the new one 15 / 15), the official queries, and a rehearsal of `007` on the schema before it - 0 fingerprint differences, a second run
refused, and the new suite passing on the migrated copy. The Activity 5 query suite (49 / 49) and the edge-case script were also re-run
on PostgreSQL 16 with identical answers. Java main sources compile (`javac --release 21`); only comments changed in Java.
**Still to run on PostgreSQL 18 (Windows):** apply `007` to `akoma`, then `run_attendance.ps1`, which now includes the new suite and the
Java tests (94 then, 100 now).

## 11. Grading-review fixes (2026-12-12)

What changed, in plain words, and the test that covers each change. The decisions are in `MODEL.md` §17.

| Change | Rule | Tests |
|---|---|---|
| Rooms (AMB-01) | A room is never booked twice; a virtual class has no room; a new in-person class, or one changed to in person, must name a room, and its room can't be taken away (AK014; legacy import exempt); an inactive room can't be used, and a room in use can't be deactivated (AK010); a used room can't be deleted | `12_review_fixes_tests.sql` RM-a…RM-o (RM-d…RM-d6 for AK014); Java I-03 (AK014 reaches Java as `BusinessRuleException`) |
| Plan to book (PLN-09, AMB-15) | A member needs a plan on the booking day, in studio time (AK012). The legacy import is exempt | BR-a…BR-f, BR-n |
| No overlapping bookings (AMB-46) | A member can't hold two classes that overlap, in person or virtual (AK013), also when a class is moved. Back-to-back is fine; a cancelled booking or class frees the time | BR-g…BR-m, BR-o |
| Member delete (AMB-47) | A member with no booking, plan, note or recorded action may be deleted, and the delete is audited; anyone else gets AK009 | MD-a…MD-g; Java M18–M21 and J-D02 |
| Q2 rule (AMB-48) | Q2 counts only classes that went ahead, like Q3 | `05_queries_verdicts.sql` BQ-02d; edge scenario S1 in `sql/tests/business_queries_edge_cases.sql` |
| Existing databases | `db/dev_changes/008_review_fixes.sql` brings a database built before these fixes to the same state as a fresh build | `run_presubmission.sh` step 6: fingerprint against a fresh build, a second run refused, then `12_` on the migrated copy |
| Trainer race (OBS-22) | Deactivating a trainer and creating a session for them can no longer both commit: whichever comes second waits, then gets AK010. Shared/exclusive advisory locks (key space 2201), so the application stays read-only on trainer and staff | `13_trainer_deactivation_race.sh` (two connections, both orders) in `run_presubmission.sh` steps 2 and 6; `db/dev_changes/009_trainer_race_lock.sql` rehearsed in steps 5 and 6 (fingerprint, refused before 008 and on a second run) |
| Room race (OBS-22) | Deactivating a room and creating a session in it can no longer both commit: whichever comes second waits, then gets AK010. Advisory locks in key space 2202; sessions with no room take no room lock | `14_room_deactivation_race.sh` (two connections, both orders) in `run_presubmission.sh` steps 2 and 6; `db/dev_changes/010_room_race_lock.sql` rehearsed in steps 5 and 6 (fingerprint, refused before 009 and on a second run) |
| Erasure (AMB-26, issue 11) | Anonymising a member deletes all their notes in the same transaction, whole correction chains included; each deletion is audited without content; with no actor the anonymisation is refused (AK008) and nothing is deleted | `15_privacy_fixes_tests.sql` ER-a…ER-i in `run_presubmission.sh` steps 2 and 6 and `run_attendance.ps1` part A; `db/dev_changes/011_anonymise_erases_notes.sql` rehearsed in steps 5 and 6 (fingerprint, refused before 010 and on a second run) |
| Audit login (issue 10) | Every audit row records the database login (`session_login`, default `session_user`) next to the named actor; the application cannot write or change it | `15_privacy_fixes_tests.sql` AL-a…AL-f, same runs; `db/dev_changes/012_audit_session_login.sql` rehearsed in steps 5 and 6 (fingerprint, refused before 011 and on a second run; rows written before it stay NULL) |
| Own login (D-03, evaluation of the fixes) | A staff member's own login (`staff.db_login`) can act only as that staff member and never as a member (AK008), also when the actor setting is written with `set_config`; the shared application login still names the desk person; only an administrator sets `db_login` | `15_privacy_fixes_tests.sql` OL-a…OL-j, same runs; `db/dev_changes/014_rooms_required_staff_login.sql` rehearsed in steps 5 and 6 (refused while the legacy copy still holds names, i.e. before 013, and on a second run; no session changed; fingerprint) |
| Legacy copy (issue 9) | After the seed checks the admin-only raw CSV copy holds no member names, e-mails, phones or notes; ids, classes, trainers, times, plans and the import log stay. The independent query tests read `data/*.csv` | `15_privacy_fixes_tests.sql` LG-a…LG-d and seed check C12, same runs; `05_queries_verdicts.sql` (`run_activity5.ps1`) and HIS-02i on the CSV files; `db/dev_changes/013_redact_legacy_names_emails.sql` rehearsed in step 6 on a legacy copy reloaded from `data/` (refused before 012; afterwards no names or e-mails, rows kept; a second run changes 0 rows) |
| PostgreSQL 17 | Build, seed, every SQL suite and all Java tests | `.github/workflows/ci.yml` |

Existing suites were updated where the new rules changed what is valid: members who book in a test now get a plan first, and the
catalogue counts include the new table, foreign key, constraint, index and triggers.

**Status.** Run locally on PostgreSQL 18.7 on 2026-12-12, after the evaluation of the fixes (rooms required, own logins, 014):
`run_presubmission.sh` 0 steps not passed (`presubmission_2026-12-12_1818.txt`: `12_` 42 PASS and `15_` 29 PASS on the fresh and the
migrated build, both race scripts, 014 rehearsal); `run_attendance.ps1` (`system_attendance_2026-12-12_1845.txt`) with Java 100/100,
one step not passed, the expected E-D01 of §8. On PostgreSQL 17, CI run 49014203902 (commit `80c721f`, pull request #11) and
run 49014420670 (the merge `3e89b39` on `main`) passed every step of the SQL, Java and clean-machine jobs; the SQL job runs
`run_presubmission.sh`, so this includes the 014 rehearsal, RM-d…RM-d6 and OL-a…OL-j. To run them locally:
`PGUSER=postgres bash db/tests/system/run_presubmission.sh`, then `run_attendance.ps1` for the Java tests. To update the real
`akoma`: `psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f db/dev_changes/008_review_fixes.sql`, then the same with
`009_trainer_race_lock.sql`, `010_room_race_lock.sql`, `011_anonymise_erases_notes.sql`, `012_audit_session_login.sql`, `013_redact_legacy_names_emails.sql` and `014_rooms_required_staff_login.sql`, in that order.
Before and after, `psql -U postgres -d akoma -X -f db/tests/verify/92_dev_changes_status.sql` (read-only) shows which of 008–014 the
database has, using the same markers as each script's guard, and prints the command for each missing one. On 2026-12-12 it reported
all six MISSING in `akoma` and all six applied on a fresh build (that check was before 014 was added). Afterwards, `08_fingerprint.sql` on `akoma` and on a fresh build
should show no difference (`run_attendance.ps1` check E-D01).

The trainer-race fix (row above) was run locally on 2026-12-12 on PostgreSQL 18.7: `run_presubmission.sh` with 0 steps not passed;
the race test 10 times on a fresh build and 3 times on a database migrated with 009 (every run: both orders refused with AK010,
no deadlock); all 100 Java tests; `run_verification.ps1` and `run_activity3.ps1`. Those runs' logs were not saved in
`db/tests/results/`. CI run 49005916910 (2026-12-12, commit `908e62e`, pull request #10) passed it on PostgreSQL 17.

The room-race fix (row above) was run locally on 2026-12-12 on PostgreSQL 18.7: before 010, `14_room_deactivation_race.sh` failed
in both orders (3 runs); after it, `run_presubmission.sh` (with 010 and 14_) had 0 steps not passed; the room race test passed 10
times on a fresh build and 3 times on a database migrated with 010 (every run: both orders refused with AK010); the trainer race
test 3 more times; all 100 Java tests; `run_verification.ps1` and `run_activity3.ps1`. Those runs' logs were not saved in
`db/tests/results/`. CI run 49005916910 (2026-12-12, commit `908e62e`, pull request #10) passed it on PostgreSQL 17.

The erasure and audit-login fixes (rows above, issues 11 and 10) were run locally on 2026-12-12 on PostgreSQL 18.7:
`run_presubmission.sh` with 0 steps not passed (`15_privacy_fixes_tests.sql` 15/15 on the fresh build and on a database migrated
with 008–012; fingerprint 0 differences in steps 5 and 6; 011 refused before 010, 012 refused before 011, each refused on a second
run; on the migrated database 170 audit rows written before 012 kept `session_login` NULL, 0 were stamped); all 100 Java tests
(`run_activity6.ps1`, 13 steps, 0 not passed). Once, by hand, a second connection under a temporary login
(granted `akoma_app_role`, dropped afterwards) added a member: its audit row recorded that login. Those runs' logs were not saved in
`db/tests/results/`. CI run 49005916910 (2026-12-12, commit `908e62e`, pull request #10) passed it on PostgreSQL 17.

The legacy-copy fix (issue 9) was run locally on 2026-12-12 on PostgreSQL 18.7: `run_presubmission.sh` with 0 steps not passed
(seed check C12 PASS; `15_privacy_fixes_tests.sql` 19/19 on the fresh and the migrated build; `04_history_audit.sql` 77/77 with
HIS-02i on `data/plan_changes.csv`; in step 6 a legacy copy reloaded from `data/` had 95 rows with a name or e-mail and 3
plan-change e-mails before 013, and 0 and 0 after it, with 95 and 3 rows kept; 013 refused before 012; a second run changed 0
rows; fingerprint 0 differences); `run_activity5.ps1` 24 steps, 0 not passed, `05_queries_verdicts.sql` 49/49 on the CSV files.
Those runs' logs were not saved in `db/tests/results/`. CI run 49005916910 (commit `908e62e`) passed the seed, `15_` and the 013
rehearsal on PostgreSQL 17; CI does not run `run_activity5.ps1`, so the `05_` oracle change is verified locally only.

**Business query plans at volume (2026-12-12).** `db/tests/20_business_query_plans.sql` loads two years of synthetic history (14,641
sessions, 3,012 members, 175,533 bookings, about 100 times the studio) inside a transaction it rolls back, then runs the committed
`sql/business_queries.sql` through `auto_explain` (EXPLAIN ANALYZE with buffers), first with the four indexes of
`db/schema/19_indexes.sql`, then with them dropped. Saved run: `db/tests/results/business_query_plans_2026-12-12_1504.txt` (PostgreSQL 18.7, first run on a fresh build; a second fresh
build gave the same plans and buffer counts).

| Query | Index the plan uses | Shared buffers with / without | Verdict |
|---|---|---|---|
| Q1, Q2 (monthly reports) | `ix_class_session_starts_at` for February's sessions; every booking is still read | 1,973 / 2,080 | No real gain: times overlapped across runs (about 45–110 ms either way). The index is kept for timetable look-ups (`19_index_checks.sql`), not for these reports |
| Q3 (members who stopped coming) | `ix_booking_member_booked_at` (index-only scan) | 10,254 / 12,644 | Small gain |
| Q4 (one member's booking history) | `ix_booking_member_booked_at` | 59 / 1,922 | Clear gain: 0.3–0.4 ms against 33–46 ms |
| Q5 (plan on a date) | the exclusion-constraint index on plan periods | 9 / 8 | Needs no new index |

`ix_booking_session_status` and `ix_audit_log_entity_record` are not used by the five queries; they serve the capacity check on every
booking and audit look-ups in a dispute (`19_index_checks.sql`). No index was added. Each run leaves dead rows behind until vacuum:
on a database that had already run the script four times, the planner switched Q1 and Q2 to the `ix_booking_session_status` index
(9 and 17 ms). That is why the saved evidence is a first run on a fresh build.

**Fresh-clone walk-through (2026-12-12).** README sections 6–9 were followed in order from a fresh clone of `fix/evaluation-hygiene`
(at `f681682`), in Windows PowerShell 5.1 with PostgreSQL 18.7, by a script that logs every command and its output: `db/tests/results/fresh_clone_2026-12-12_1518.txt`.
Deviations, each recorded in the log: cloned from the local repository (the branch was not pushed yet); database `akoma_fc` and login
`akoma_java_fc` instead of `akoma` and `akoma_java`, which already exist on this server; the password set with `ALTER ROLE` instead of
the interactive `\password`; `.env` filled in by the script with the ids the README's own queries return; `psql` added to PATH.
Result: the build, dry run (rolled back, 0 bookings), seed (C1–C12 PASS), login, `.env` (ignored by git), business queries (20 / 3 /
3 / 10 / 1 rows), the demo, the 58 Phase 8 tests and `run_activity6.ps1` (100 / 100) all worked as written. **One defect found:**
step 6, `mvn -q compile exec:java -Dexec.mainClass=...`, fails in PowerShell, which splits the unquoted argument at the dot. README
§6 and `java/README.md` §3 now quote it; the corrected command was re-run in the same clone (`RESULT: CONNECTION OK`). The log also
records that the script first mis-typed the §8 command; §8 as written was re-run and passed.
