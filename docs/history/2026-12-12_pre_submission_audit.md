> **Historical record – superseded.** This is the independent pre-submission audit of 2026-12-12 (state `main` = `4791fe1`).
> Its findings D-01 to D-14 were fixed afterwards; what changed and how each was checked is in [`docs/TESTING.md`](../TESTING.md) §9.
> A later cross-project consistency audit (C-01 to C-19) is in §10 of the same file. Statements below describe the earlier state,
> and the mark estimates were the auditor's, not part of the submission.

# Akoma Fitness Studio – Independent Pre-Submission Audit

Audit date: 2026-12-12 · Repository: `db-fundamentals-a-akoma-fitness-studio` at `main` = `origin/main` = `4791fe1`
Scope: read-only. **No project file was changed.** All execution was done on separate copies.

Labels used: **FACT** (seen in a file or reproduced by me) · **ASSUMPTION** · **DEFECT** · **RECOMMENDATION**.

---

## 0. Inventory and what I could verify

### 0.1 Materials found

| Material | Location | Present? |
|---|---|---|
| Lab brief + rubric | Project instructions (claude.ai project "db") | Yes (not in the repo – see D-14) |
| Business questions | `BUSINESS_QUESTIONS.md` (repo) and `starter/BUSINESS_QUESTIONS.md` (project) | Yes, identical in substance |
| Starter data | `data/*.csv` (3 files) | Yes |
| ERDs | `erd/conceptual_erd.*`, `erd/logical_erd.*` (+ two orphan `-1.png` copies) | Yes |
| MODEL.md + ambiguity log | `MODEL.md` §13 (44 AMB entries) + `docs/ASSUMPTIONS_AND_DECISIONS.md` | Yes |
| DDL | `db/schema/01–20` driven by `00_build_all.sql` | Yes |
| Seed | `db/seed/run_seed.sql` (+ fixtures) | Yes |
| SQL answers | `sql/business_queries.sql` | Yes |
| Java JDBC layer | `java/` (Maven, 22 main/test classes) | Yes |
| Tests and logs | `db/tests/**`, `sql/tests/`, `java/src/test`, 60 committed result logs | Yes |
| Design rationale | `docs/DESIGN_RATIONALE.md` (9,212 words) | Yes |
| Improvement | `db/schema/20_attendance.sql`, `sql/attendance_report.sql`, `docs/IMPROVEMENT.md` | Yes |
| Git history | 37 commits, 9 branches, PRs #1–#5 merged into `main` | Yes |

### 0.2 What I executed myself (independent evidence)

| Check | Environment | Result |
|---|---|---|
| Fresh build `00_build_all.sql` | PostgreSQL **16.15**, clean database | **PASS** – built without error |
| Seed with and without fixtures | same | **PASS** – C1–C11 all PASS; 93 bookings in, CSV 94 refused (AK001), CSV 95 refused (23505) |
| All five business queries | same | **PASS** – results match the CSV meaning (details in §4) |
| Concurrency: 11 simultaneous bookings for a 3-place class, READ COMMITTED | 11 separate psql processes | **PASS** – exactly 3 committed, 8 refused "Session is full" |
| Same race under SERIALIZABLE | 11 processes | **PASS** (no overbooking) – 1 committed, 10 aborted with 40001 (no retry in the app) |
| REPEATABLE READ booking | single session | Refused AK005 as designed |
| Cancel frees a place; revive cancelled booking; lower capacity below bookings; DELETE booking; insert as "cancelled"; book a past session | single session | All behave as documented |
| App login (`akoma_app_role`) privileges | login role I created | No DELETE on member; no access to `akoma_private`; cannot act as Legacy import – **PASS** |
| App login can create an "owner" and rewrite closed plan history | same | **DEFECT confirmed** (D-03) |
| Project's own suites: 03 capacity (32), 04 history/audit (74), 09 defect retests (34), 10 attendance (49), 08 notes/edges (20) | PG 16 | **All PASS** |
| Project's suite 02 schema integrity | PG 16 | **164 PASS, 4 FAIL** – expected SQLSTATE 23001, PG 16 returns 23503 (D-07) |
| Java main sources compile (`javac -Xlint:all --release 21`) | JDK 21 | **PASS**, zero warnings |
| Java tests and demo (`mvn test`, `exec:java`) | – | **NOT VERIFIED** – Maven Central is blocked in my environment, so I could not download the driver/JUnit. I relied on your committed logs (`java/evidence/test_run.txt`: 48/48; `demo_run.txt`). |

**Conclusion on evidence:** enough to audit every rubric category. The one gap is a live Java run, which you can close in two minutes (see §11).

---

## 1. Rubric and requirement traceability matrix

| # | Requirement (brief/rubric) | Expected | Actual implementation | Evidence | Status | Potential deduction | Recommended correction |
|---|---|---|---|---|---|---|---|
| R1 | Conceptual ERD | Entities + relationships from brief | `erd/conceptual_erd.png` (13 entities incl. attendance, ROOM dashed) | Viewed | PASS | – | – |
| R2 | Logical ERD | Keys, attributes, optionality | `erd/logical_erd.png` | Viewed | PARTIAL | Small (drift vs DDL) | Fix D-08 |
| R3 | Ambiguity log with decision + reason | Each unclear point resolved, not guessed | MODEL.md §13, 44 entries; assumptions A1–A9 | Read | PASS | – | Update stale status (D-09) |
| R4 | History/audit needs the brief implies | Plan history, price history, booking history, who/when | `membership_period`, `plan_price`, never-deleted `booking`, trigger-written `audit_log` | Build + 04 suite 74/74 | PASS | – | – |
| R5 | MODEL.md committed before schema; reviewer check-in | Commit order + check-in | MODEL 15:38, review recorded 15:53 (IMPLEMENTATION_NOTES), schema 17:21 | git log | PASS | – | Remove "mentor" wording (D-10) |
| R6 | 3NF schema with PK/FK | Every table keyed; no transitive deps | 13 + 1 tables; surrogate PKs + natural UKs | DDL read; MODEL §12 | PASS | – | – |
| R7 | Referential actions justified as business rules | Each FK action explained | All RESTRICT (+ one deliberate NO ACTION) with comments | DDL comments | PASS | Minor (uniformity looks formulaic) | Optional: one sentence why no CASCADE anywhere |
| R8 | Class can never exceed capacity, incl. concurrency | DB refuses | Trigger: `SELECT … FOR UPDATE` on session, recount, AK001; isolation guard | My 11-way race | PASS | – | – |
| R9 | "Tutor or room booked twice" impossible | DB refuses | Trainer: GiST EXCLUDE (scheduled only). Room: not modelled | 02 suite; MODEL AMB-01 | PARTIAL | Small | Defend AMB-01 verbally; optionally add `room` (D-12) |
| R10 | Constraints make the rules true by design | CHECK/UNIQUE/EXCLUDE/triggers | ~40 CHECKs, partial uniques, 2 EXCLUDEs, ~15 triggers | Build + suites | PASS | – | – |
| R11 | Seed data, runnable | Seed + reproducible | `run_seed.sql`, dry-run default, checks C1–C11 | Ran it | PASS | – | – |
| R12 | Q1 incl. sessions nobody booked | LEFT JOIN from session | Yes; relies on TEST FIXTURE session to demonstrate | Ran it (19 rows; 20 with fixture) | PASS | – | – |
| R13 | Q2 trainers ranked | Ranked list | `RANK()` from trainer, LEFT JOINs | Ran it: 44/27/20 | PASS | Debatable: counts bookings on studio-cancelled sessions (D-11) | Document or filter |
| R14 | Q3 no booking in last 30 days incl. never booked | Anti-join from member | `NOT EXISTS` from member | Ran it | PASS (with nits) | Small (D-05) | Filter session status; "as of" members |
| R15 | Q4 Kwame's history with plan at booking time | Plan reconstructed by date | Half-open `daterange @>` on `booked_at` | Ran it: 4 PAYG + 6 MONTHLY | PASS | – | – |
| R16 | Q5 Yaa's plan on 2025-02-01 | MONTHLY | Same technique | Ran it: MONTHLY [2025-01-20, 2025-02-14) | PASS | – | – |
| R17 | One-line note per query | Annotated | `-- Q1: …` lines present | Read | PASS | – | – |
| R18 | Java CRUD for two entities | Create, read, update, **delete** | Member and ClassSession; "delete" = anonymise / cancel | Code + demo log | PARTIAL | **Medium–high, examiner-dependent** (D-01) | See D-01 |
| R19 | Parameterised queries only | No string-built values | All `PreparedStatement`; only constant column lists concatenated | Code read | PASS | – | – |
| R20 | Safe resource handling | try-with-resources | Statement + ResultSet in `JdbcSupport`; Connection in `TransactionRunner` | Code read; ResourceManagementTest | PASS | – | – |
| R21 | Small runnable demo from plain Java | `main` that exercises DAOs | `DaoDemo` + `ConnectionCheck` | Committed log only | NOT VERIFIED (by me) | – | Re-run and commit fresh log (§11) |
| R22 | Short design rationale: modelling + 3NF decisions | Reasoned | `docs/DESIGN_RATIONALE.md` §1–5 | Read | PASS | Length (D-06) | Add 1-page summary |
| R23 | How schema absorbs virtual classes without rebuild | Explained + built | `delivery_mode` + `join_details` + CHECK; trainer overlap across modes | DDL; my test hit the CHECK | PASS | – | – |
| R24 | Reasoned call on notes (relational vs document) | Clear recommendation | Relational, isolated schema, append-only, no content in audit | MODEL §11, rationale §9 | PASS | Small: raw notes still copied in `legacy` (D-04) | Fix D-04 |
| R25 | One improvement, implemented, justified by business value | Real feature | Attendance: 2 tables, view, 2 report functions, rules, audit | 49/49 PASS on my build | PASS | Small (evidence log contradiction D-02) | Fix D-02 |
| R26 | Submission = one repo link with everything | All on default branch | `main` = `origin/main` = all work | git | PASS | Docs still say "not merged" (D-09) | Update text |

---

## 2. Data model audit (20%)

**What is strong (FACT):**
- The spreadsheet's four jobs are separated cleanly: `member`, `class_session`, `membership_plan`, `booking`. Sessions and members exist without bookings, which is exactly what Q1 and Q3 need.
- History is modelled, not bolted on: `membership_period` (half-open, non-overlapping), `plan_price` (append-only, effective-from), bookings never deleted, and a separate `audit_log`. The plan at booking time is **derived**, not copied – correct for 3NF and for disputes.
- `trainer` as a specialisation of `staff` (PK = FK) is a mature choice and is explained.
- 3NF is **demonstrated**, not asserted: MODEL §12 lists the CSV's transitive dependencies and four redundancies found and removed (e.g. `staff.role = trainer`, `member.status = left`). The `status` vs `cancelled_at` redundancy is acknowledged and justified.
- The ambiguity log is unusually complete (44 entries) and every risky assumption (A1 first-plan date 2025-01-20; A2 `booked_at` = session start) is labelled as such.

**Weaknesses:**
1. **ERD ↔ DDL drift (D-08).** Logical ERD and MODEL §6 list staff roles as owner/manager/front desk/system; DDL also allows `general` (DEV-02). ERD shows `member.email` as Mandatory; DDL allows NULL for anonymised members. `plan_price` UK (plan_id, effective_from) and the `akoma_private` placement of `member_note` are not shown. Small individually, but the brief asks the examiner to compare the ERD with the schema.
2. **Rooms not modelled.** The rubric literally says "a tutor or room booked twice". You argue (AMB-01) that the brief has no rooms. This is defensible, but a strict examiner may take 1 mark. Be ready to say how a `room` table + EXCLUDE would be added in 10 minutes.
3. **Weakest assumption in the model: A1.** Every member's first plan "starts 2025-01-20". Q5 (Yaa on 2025-02-01) depends on it. It is labelled, so no deduction expected, but expect a question about it in the live review.
4. **MODEL.md §15.1** says the decisions "were accepted with the mentor's reasoning". In an assessment where "judgement you have to own" is most of the mark, this sentence invites the question "whose model is this?" (D-10).

**Estimated mark: 17 / 20.** Full marks need: ERD matches DDL exactly, stale statuses removed, and a crisp in-person defence of rooms and A1.

---

## 3. Schema audit (20%)

**Capacity and concurrency – the critical requirement (FACT, reproduced):**
- The booking trigger locks the session row (`FOR UPDATE`), recounts active bookings and refuses with AK001. Under READ COMMITTED my 11-way race produced exactly 3 of 3; under SERIALIZABLE PostgreSQL aborted the losers (no overbooking). REPEATABLE READ is refused outright, which closes the snapshot hole. Cancelling frees a place; reviving a cancelled booking, moving a booking, lowering capacity below bookings and booking a cancelled or started session are all refused. The CSV's overbooked class (booking 94) is refused **by the database during the seed**, which is the best possible evidence.
- This is a genuinely strong implementation and should score near full marks.

**Other strengths:** `numeric(10,2)` for money; `timestamptz` throughout with an explicit studio zone; `date` + half-open ranges for plan periods; `GENERATED ALWAYS AS IDENTITY`; partial unique index for one active booking per member per session; deletion refused by trigger **and** by privilege; audit written by a `SECURITY DEFINER` trigger with a fixed `search_path`; least-privilege roles; no secrets in the repo.

**Weaknesses:**
1. **D-03 (MEDIUM) – the audit "who" is self-declared by the application.** `akoma.set_actor_staff(id)` accepts any active staff id, and `akoma_app_role` can `INSERT` into `staff`. I confirmed that the Java login can create a staff row with role `owner`, act as it, and change a closed membership period – which the trigger says only an owner/manager may do. The audit log then records "Fake Owner". The change is still audited (old values kept), so history is not lost, but the claim "know who changed it" holds only if the application is honest. This is not documented anywhere.
2. **D-04 (MEDIUM) – health notes are copied outside the private schema.** `legacy.class_bookings` keeps the raw CSV permanently, including `member_notes` (pregnancy, asthma) and phone numbers. Only admins can read it, but it contradicts "notes live only in `akoma_private`" and the retention story.
3. **D-11 (LOW) – cancelling a session leaves its bookings `booked`.** They still count in Q1/Q2/Q3. You document this as a choice for Q1/Q2, but Q3 consequently treats a member whose only recent class was cancelled by the studio as "still coming".
4. **D-07 (MEDIUM for evidence) – tests depend on PostgreSQL 18.** Four `02_schema_integrity` tests expect SQLSTATE 23001; PostgreSQL 16 (and, as far as I know, 17 – the version in the starter's Docker command) returns 23503 for the same correct refusal. The schema is right; the tests are brittle. An examiner using the starter's `postgres:17` would see FAILs.
5. **Complexity risk (not a defect).** ~15 triggers, 3 roles, SECURITY DEFINER, isolation guards, legacy-import exemptions. Everything I tested works, but in the live review you must be able to explain each one. Over-engineering is not penalised by the rubric, but being unable to explain it would be.

**Estimated mark: 17.5 / 20.** Full marks need D-03 either closed (revoke `INSERT/UPDATE` on `staff`/`trainer` from the app role, or tie the actor to the DB login) or explicitly documented as a trust boundary, plus D-04.

---

## 4. SQL audit (18%)

Results on my fresh build (fixtures on):

| Q | Result | Business check against CSV | Verdict |
|---|---|---|---|
| Q1 | 20 Feb sessions incl. TEST FIXTURE 0/10; Strength 02-07 = 8/8 100% | 95 CSV rows − 94 (refused overbook) − 95 (duplicate) = 91 Feb bookings; sums match | Correct |
| Q2 | Comfort A. 44, Daniel K. 27, Priscilla O. 20 | 44+27+20 = 91 | Correct |
| Q3 | TEST FIXTURE (never booked), Abena Osei, Kojo Anane | Only Jan 20 bookings in CSV | Correct |
| Q4 | 10 rows; CSV 2, 6, 12, 87 → PAY_AS_YOU_GO; 26…74 → MONTHLY | Plan change 2025-02-10; booking 95 duplicate absent | Correct |
| Q5 | MONTHLY, [2025-01-20, 2025-02-14) | Change to CLASS_PACK on 02-14 | Correct |

Join choices are right (LEFT JOIN from the driving table, filters in `ON`, `COUNT(col)` not `COUNT(*)`, `NUMERIC` division, half-open date ranges, `NOT EXISTS` anti-join). No `SELECT *`. ORDER BY present everywhere it matters. Aliases are clear.

**Weaknesses (all small):**
- **D-05a** Q3 does not exclude bookings on studio-cancelled sessions (`cs.status = 'scheduled'`), so a studio cancellation counts as "coming".
- **D-05b** Q3 is "as of 2025-02-28" for bookings (`booked_at < 2025-03-01`) but not for members: a member who joined after the reference date is listed as "never booked" (seen on my build with test members). For this dataset `created_at` is load time, so the cleanest filter is "had a membership period covering the reference date" or simply document it.
- **D-05c** The window `>= 2025-01-29` plus all of 28 Feb is 31 calendar days. Defensible ("30 days back from today") but say so in one line.
- Q1/Q2 hard-code the February dates while Q4/Q5 use psql variables – inconsistent but harmless; a `\set ref_date` would be tidier.
- Q2 credits trainers for bookings on cancelled sessions (stated in comments; be ready to defend).
- The answers to Q1/Q3 include rows labelled TEST FIXTURE. They are clearly labelled and justified (AMB-09); keep that justification visible because an examiner may otherwise read them as invented data.
- The verification comments inside `business_queries.sql` are longer than the queries (~780 lines file). Not wrong, but they bury the five answers.

**Estimated mark: 16 / 18.**

---

## 5. JDBC audit (15%)

**Strong (FACT from code):** interface + implementation per DAO; records as models; every value bound through `PreparedStatement`; the only concatenation is constant column lists; `ResultSet` mapped by column name; `getObject(…, Long.class)` for nullable FKs (no silent 0); `OffsetDateTime` for `timestamptz`; `Optional` for "not found"; `update`/`anonymise`/`cancel` return `false` when no row exists; SQLSTATE → typed exceptions (23xxx, AKxxx); `TransactionRunner` owns connection + commit/rollback with suppressed rollback errors; credentials from `.env` (git-ignored, never committed – I checked history) and masked in `toString`. Compiles with zero lint warnings. No framework bloat.

**Weaknesses:**
1. **D-01 (HIGH risk, examiner-dependent) – "delete" is not a delete.** The brief says "full create, read, update, and delete". Member "delete" = anonymise; session "delete" = cancel; the app role has no `DELETE` privilege at all. Your reasoning (history is never deleted) is sound and consistent with the whole design – but a literal examiner can mark R18 as partial. You need to make the mapping impossible to miss and defend it, or add a real delete somewhere where deletion is a legitimate business action (options in §10).
2. No retry on SERIALIZABLE failure (40001) – documented limitation; fine since READ COMMITTED is the default and is safe.
3. One `DriverManager` connection per unit of work, no pool – acceptable for a lab; mention it.
4. `pom.xml` comment cites CVE ids including a placeholder-looking "CVE-2026-1348xx" and says "Re-check before submission" – looks unfinished (D-13).
5. I could not run the tests/demo myself (network). Your committed logs say 48/48 and "DEMO COMPLETED".

**Estimated mark: 12 / 15** (range 10–13 depending on how the examiner reads "delete").

---

## 6. Design reasoning audit (17%)

**Strong:** each key decision states the problem, the alternatives, the choice and the consequence – e.g. capacity options A–D (lock-and-count vs counter vs serializable vs slots), virtual-class options 1–3, notes relational vs document with a criteria table, periods vs change-log, price without end date vs period with end date. This is exactly what the rubric asks for and is clearly above average.

**Weaknesses:**
1. **D-06 (MEDIUM) – not "short".** The brief asks for "a short written design rationale". `DESIGN_RATIONALE.md` is 9,212 words; MODEL.md another 8,748; README 3,084; total documentation >40,000 words across 17 markdown files, with heavy repetition between MODEL.md, DESIGN_RATIONALE.md, IMPLEMENTATION_NOTES.md and docs/*. An examiner with limited time may not find your best arguments, and repetition is itself listed as a quality issue.
2. Stale or contradictory statements (D-09): MODEL.md "awaiting reviewer sign-off" (approved at 15:53); README §9 and VERIFICATION_REPORT VR-52 "not yet merged into main" (it is merged); README says the change script "was rehearsed and applied" while the latest committed run log shows the rehearsal steps FAIL (D-02).
3. D-03 (actor self-assertion) is a real trade-off that the rationale never mentions.
4. Phase/activity vocabulary ("Phase 9 DEF-03", "Activity 8", "owner decision 2026-12-11") throughout the code and docs reads as process narrative rather than design reasoning, and "owner decisions" were not actually made by the business owner – say "my decision" or "assumed".

**Estimated mark: 14.5 / 17.** A one-page executive rationale on top would likely recover 1.5–2 marks.

---

## 7. Additional improvement audit (10%)

Attendance tracking is **genuinely additional, implemented and tested**: `attendance` (0..1 per booking) and `session_register` (0..1 per session), derived no-show (not stored – correct 3NF), check-in window rules, register closed once, checked-in bookings cannot be cancelled, audited, plus `attendance_by_member` and `attendance_by_class` reports. I ran the project's 49 attendance tests on my independent PostgreSQL 16 build: **49/49 PASS**. The business link is strong ("stopped *coming*" vs "stopped *booking*"; places lost to no-shows in full classes). The key design point – a separate table, not a booking status, so capacity cannot be undermined – is excellent.

**Weaknesses:** no seeded attendance data, so on the shipped database both reports show "nothing recorded" for everyone; the value is only visible through tests. The latest committed log (`system_attendance_2026-12-12_0021.txt`) ends "Steps: 27 Not passed: 3" while README/IMPROVEMENT.md say 49/49 and "rehearsed and applied" (D-02). The scope (≈19 KB of DDL) is large for 10% of the mark – fine, as long as you can explain it.

**Estimated mark: 8.5 / 10.** Add a small, clearly labelled demo script (or fixture) that checks in a few members and closes one register so the report shows something.

---

## 8. Cross-document consistency, quality and security findings

| Area | Finding | Impact |
|---|---|---|
| Working tree | 64 files show as modified, but `git diff --ignore-cr-at-eol` is empty – pure CRLF churn | Risk of a noisy final commit; run `git checkout -- .` or set `core.autocrlf` before any further commit |
| Repo hygiene | 60 timestamped result logs committed (8 runs of Activity 8 + 16 fingerprint files) | Noise; keep the latest per suite |
| Repo hygiene | `erd/conceptual_erd-1.png`, `erd/logical_erd-1.png` are unreferenced, different-content copies | Examiner may open the wrong ERD |
| Repo hygiene | `.idea/` tracked? – No (ignored). `.agents/`, `skills-lock.json` ignored. `.env` ignored and never committed | Good |
| Root clutter | 10 markdown reports at the repo root plus `docs/` | Harder to navigate; README points the way, so low impact |
| README | "The lab brief and the official business questions are in BUSINESS_QUESTIONS.md" – the brief is not there | Cosmetic inaccuracy |
| README / tests | "Use PostgreSQL 18" vs starter's `postgres:17`; 4 tests SQLSTATE-sensitive | See D-07 |
| Security | No hard-coded credentials; password masked in logs; no SQL injection path; least privilege; health notes isolated (except `legacy`) | Strong; see D-03, D-04 |
| `sql/tests/business_queries_edge_cases.sql` | Expectations are printed comments for a human to compare, not assertions (the automated version is `db/tests/system/05_*`) | Low |

---

## 9. Estimated marks

| Assessment category | Weight | Estimated mark | Main reason for lost marks |
|---|---:|---:|---|
| Data model | 20 | 17.0 | ERD/DDL drift, rooms not modelled, stale status, "mentor" wording |
| Schema | 20 | 17.5 | Self-declared audit actor (D-03), health data in `legacy` (D-04), cancelled-session bookings stay active |
| SQL correctness | 18 | 16.0 | Q3 edge semantics (cancelled sessions, "as of" members, 31-day window) |
| JDBC layer | 15 | 12.0 | "Delete" implemented as anonymise/cancel (D-01); demo not re-verified |
| Design reasoning | 17 | 14.5 | Far from "short", repetition, stale/contradictory statements, undisclosed trust boundary |
| Additional improvement | 10 | 8.5 | No visible data; contradictory latest test log |
| **TOTAL** | **100** | **85.5** | |

- **Current estimate: ~85 / 100** (plausible range 80–90).
- **After Priority 1 + 2 corrections: ~90–92.**
- **Confidence: moderate.** The database and SQL were verified by execution; Java was verified by reading and compiling only.
- **Main uncertainties:** (1) how the examiner reads "delete" (±3 marks); (2) the live review – the design is sophisticated enough that an unconvincing explanation would cost more than any defect listed here; (3) whether the examiner runs on PostgreSQL 17 and sees the 4 SQLSTATE test failures.

---

## 10. Prioritised defect register

| ID | Defect | Evidence | Severity | Rubric impact | Required correction | Verification method |
|---|---|---|---|---|---|---|
| D-01 | Java "delete" = anonymise/cancel; no physical delete anywhere | `MemberDao.anonymise`, `ClassSessionDao.cancel`; `18_privileges.sql` grants no DELETE | HIGH | JDBC 15% | Choose: (a) keep, and add a short "CRUD mapping" table to README §8 + `java/README.md` stating *why* delete is a business-safe soft delete and naming the methods `delete…`-aliases; or (b) add a genuine `delete(id)` for a session that has no bookings and has not started (needs a narrow DELETE grant + trigger exception), or (c) add a third small DAO (e.g. `ClassType`) with real DELETE protected by FK RESTRICT. Your decision. | Demo shows C/R/U/D steps; test asserts the row is gone (b/c) or documentation reviewed (a) |
| D-02 | Latest committed attendance log shows 3 non-passed steps, contradicting README/IMPROVEMENT "49/49, rehearsed and applied" | `db/tests/results/system_attendance_2026-12-12_0021.txt` lines 1113–1118 | MEDIUM | Improvement, Design reasoning | Re-run `run_attendance.ps1` on current runner, commit the clean log; delete or annotate the failing one; align wording | Log ends with 0 not passed (or each exception explained in TESTING.md) |
| D-03 | Audit actor is self-declared; app login can create an "owner" and bypass owner/manager-only rule | Reproduced (UPDATE 1 as "Fake Owner") | MEDIUM | Schema, Design reasoning | Revoke `INSERT, UPDATE` on `akoma.staff` and `akoma.trainer` from `akoma_app_role` (staff admin becomes an admin task), **and** document in the rationale that actor identity is asserted by the application (trust boundary) | Re-run my test: INSERT into staff → permission denied; Java tests still pass |
| D-04 | Health notes and phones kept permanently in `legacy.class_bookings` | `db/seed/01_legacy_staging.sql` | MEDIUM | Schema (privacy), Notes reasoning | After seeding, `UPDATE legacy.class_bookings SET member_notes = NULL, member_phone = NULL` (or don't load those columns) and keep only the import result as evidence; or document it as an admin-only, time-limited copy | `SELECT count(member_notes) FROM legacy.class_bookings` = 0; seed checks still PASS |
| D-05 | Q3 semantics: counts bookings on studio-cancelled sessions; lists members not yet existing on the reference date; 31-day window unexplained | `sql/business_queries.sql` Q3 | LOW–MEDIUM | SQL 18% | Add `AND recent_cs.status = 'scheduled'`; either restrict to members with a period covering 2025-02-28 or state the choice; one comment line on the window | Q3 output on seed unchanged (3 rows); edge test with a cancelled session |
| D-06 | Design rationale is not "short" and repeats MODEL.md | 9,212 words | MEDIUM | Design reasoning 17% | Add a 1–2 page `Design rationale – summary` at the top (decisions, alternatives, consequence, one line each; virtual classes; notes call) and link to detail | Word count of summary < 1,200; every rubric point findable in it |
| D-07 | Tests assume PostgreSQL 18 SQLSTATE 23001 for RESTRICT | 4 FAIL in `02_schema_integrity.sql` on PG16 | MEDIUM (evidence) | Schema evidence | Accept `23001` **or** `23503` in DB-05c–f; state "tested on 16 and 18" | Suite passes on PG16 (I can re-run it) |
| D-08 | ERD/MODEL vs DDL drift (staff role `general`, member email optionality, plan_price UK, notes schema) | logical ERD vs `02_staff.sql`, `04_member.sql`, `06_plan_price.sql` | LOW | Data model | Update drawio → re-export SVG/PNG; MODEL §6 role list | Side-by-side check of every column/constraint |
| D-09 | Stale statements: "awaiting reviewer sign-off", "VR-52 not merged", "Known test-environment issue" wording | MODEL.md l.14, README §9, VERIFICATION_REPORT l.20/203 | LOW | Design reasoning / professionalism | Update to current state | grep for "awaiting", "not yet merged" |
| D-10 | "accepted with the mentor's reasoning" and process jargon ("owner decision", "Phase 9 DEF-xx") | MODEL.md §15.1; code comments | LOW (but live-review risk) | Data model / reasoning ownership | Reword in your own voice; decisions you made are "my decision", assumptions are "assumed" | grep "mentor", "owner decision" |
| D-11 | Cancelling a session does not release/cancel its bookings | `13_booking_rules.sql`, `JdbcClassSessionDao.cancel` | LOW | Schema | Either cancel active bookings in the same transaction (trigger) or document the rule and filter in Q2/Q3 | Cancel a session with bookings; check counts |
| D-12 | Rooms not modelled though rubric names them | AMB-01 | LOW | Schema / model | Optional: `room` table + nullable `room_id` + EXCLUDE (room, time) for in-person; else rehearse the verbal defence | 02-style test: double-booked room refused |
| D-13 | `pom.xml` comment with placeholder CVE id and "re-check before submission" | `java/pom.xml` | COSMETIC | JDBC polish | Replace with a neutral comment ("latest 42.7.x at time of writing") | Read |
| D-14 | Orphan ERD copies, 60 result logs, CRLF-only working-tree changes, README says brief is in BUSINESS_QUESTIONS.md | repo | COSMETIC | Professionalism | Remove `-1.png`; keep latest log per suite; `git checkout -- .`; fix README sentence | `git status` clean; `ls erd/` |

---

## 11. Correction plan (nothing has been changed)

### Priority 1 – must fix before submission
1. **D-01 Java delete.** Decide between options (a), (b) or (c). Minimum: option (a). Regression risk: (a) none; (b) touches privileges and triggers – re-run 02/03/04 suites and Java tests; (c) new code + tests only.
2. **D-02 Evidence contradiction.** Re-run the attendance runner and commit a clean log; make README/IMPROVEMENT/TESTING agree. Risk: none to code.
3. **D-09 Stale statements** (merged, approved, statuses). Risk: none.
4. **Close the Java evidence gap**: from `java/`, run `mvn test "-Dtest=JdbcMemberDaoIntegrationTest,JdbcClassSessionDaoIntegrationTest,TransactionRunnerIntegrationTest"` and `mvn -q compile exec:java` on a fresh build and commit the new `test_run.txt` / `demo_run.txt` (or paste them to me to check).

### Priority 2 – should fix
5. **D-03** revoke staff/trainer writes from the app role + document the actor trust boundary. Risk: any Java test that creates staff will fail – check first.
6. **D-04** strip notes/phones from `legacy`. Risk: seed checks C2/C10 read from `legacy` – order the clean-up after checks.
7. **D-06** one-page rationale summary.
8. **D-05** Q3 refinements (+ D-11 decision, since they interact).
9. **D-07** make the 4 SQLSTATE expectations version-tolerant.
10. **D-10** remove "mentor" phrasing; own the decisions in your voice.

### Priority 3 – polish
11. D-08 ERD/MODEL sync; D-12 rooms (optional); D-13 pom comment; D-14 repo tidy; parameterise Q1–Q3 reference date with `\set`.

---

## 12. Final independent assessor verdict

1. **Overall quality:** High. This is a well-above-average submission: the database genuinely makes the feared mistakes impossible, history is reconstructable, and the five answers are correct on execution.
2. **Most serious weaknesses:** the literal "delete" requirement in the Java layer; documentation volume and staleness that hide strong reasoning and, in two places, contradict the evidence; an undisclosed trust boundary in the audit design.
3. **Strongest aspects:** concurrency-safe capacity enforcement proven by a real race; the seed that lets the database itself refuse the overbooked and duplicate rows; half-open period history; isolated notes with a reasoned recommendation; a business-driven improvement that protects the capacity rule.
4. **Unverified by me:** Java tests and demo execution; behaviour on PostgreSQL 17/18 (I used 16).
5. **Most likely deductions:** JDBC delete (−2 to −4), design-reasoning length/consistency (−2 to −3), small SQL semantics (−1 to −2), model drift and rooms (−1 to −3).
6. **Essential corrections:** D-01, D-02, D-09, and a fresh Java run.
7. **Readiness:** **Ready to submit after minor corrections.** None of the defects is a correctness failure of an explicit requirement except the debatable "delete"; the largest remaining risk is the live review – practise explaining the capacity trigger, the period model, A1, AMB-01 and the delete decision in your own words.
