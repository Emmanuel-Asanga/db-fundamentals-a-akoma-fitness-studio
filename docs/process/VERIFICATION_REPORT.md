# Akoma Fitness Studio – Phase 9: Verification and Testing

Phase 9 · started 2026-12-11 · Branch inspected: `java/data-access` @ `315818a` (contains Phases 5–8)

## Status summary

| Activity | Status |
|---|---|
| 1 Review implementation, traceability matrix | **Done – awaiting your review** (§1–§3) |
| 2 Schema integrity | **Executed – awaiting your review** (§4): 166 PASS, 1 FAIL, 1 REVIEW, 2 INFO |
| 3 Capacity and concurrency | **Executed – awaiting your review** (§5.4): Part A 32 PASS; Part B 29 PASS, 2 INFO; 0 FAIL |
| 4 Historical data and audit | **Executed – awaiting your review** (§6.4): 70 PASS, 1 FAIL, 3 REVIEW |
| 5 Five business queries | **Executed – awaiting your review** (§7.4): 46 PASS, 1 FAIL, 1 REVIEW |
| 6 Java JDBC CRUD | **Executed – awaiting your review** (§8.4): 72 tests, 69 PASS, 3 FAIL (all predicted); demo and connection check PASS |
| 7 Resource management | **Executed** (§8A.5): 18 / 18 PASS |
| 8 Integration and edge cases | **Executed** (§9.4, §10.3, §11.0.6): run 2 12 / 12 PASS; re-run 21:08 after the fixes – all PASS except E-D01, which shows exactly the 13 differences expected while `003` is not applied to `akoma` |
| 9 Defects and retests | **Done**: DEF-01…DEF-05 fixed and retested (§11.0.5). Change script applied to `akoma` and verified, E-D01 0 differences (§11.0.9) |
| 10 Final report | **Done – awaiting your review** (§12, §13) |

> **Current status (pre-submission, 2026-12-12):** 52 requirements · **52 PASS · 0 FAIL · 0 BLOCKED · 0 NOT TESTED · 0 NEEDS REVIEW**
> (VR-52 closed: all work merged into `main` through PRs #1–#5). The pre-submission audit fixes D-01 to D-14 are summarised in
> `docs/TESTING.md` §9, and the consistency-audit fixes C-01 to C-19 (with the new suite `11_consistency_retests.sql`) in §10.
> VR-52 stays PASS only once that last fix branch is merged into `main` (C-01). The "awaiting your review" labels above record the state when each activity finished. Summary:
> [`docs/TESTING.md`](../TESTING.md).

### Status rule used in this report

Phases 6–8 left execution logs in the repository. They were **read, not re-executed**, in Activity 1. A log produced while the
code was being written is useful as an expected baseline, but it is the builder checking their own work, and the code or database may
have changed since. So every requirement stays **NOT TESTED** until a Phase 9 activity re-executes it and records fresh evidence.
**NEEDS REVIEW** is used only where inspection alone found a problem or a gap.

---

## 1. Scope of testing

In scope: the PostgreSQL schema, seed and rules (Phase 6), the five business queries (Phase 7), and the Java JDBC layer and demo
(Phase 8), checked against `REQUIREMENTS.md` (Phase 1), the approved `MODEL.md` (Phase 5) and `BUSINESS_QUESTIONS.md`.

Test environments planned: a throw-away database `akoma_verify` (built by `db/tests/run_verification.ps1`) for any test that writes;
the real `akoma` database only read-only or inside rolled-back transactions. Out of scope: performance beyond the Phase 6 index
check, UI, deployment.

## 2. Implementation reviewed (Activity 1)

### 2.1 What exists

| Area | Deliverable | Found | Notes from inspection |
|---|---|---|---|
| Model | `MODEL.md`, `erd/` (conceptual + logical, drawio/PNG/SVG) | Yes | 40-entry ambiguity log; 4 still **Open** (AMB-08, 24, 25, 27) |
| Schema | `db/schema/00`–`19` | Yes | 11 tables in `akoma` + `akoma_private`; 21 FKs, 0 CASCADE |
| Constraints | CHECK / UNIQUE / EXCLUDE in `02`–`12` | Yes | ~45 named constraints; 2 EXCLUDE (period overlap, trainer overlap); partial unique index for one active booking |
| Capacity | `13_booking_rules.sql` | Yes | `BEFORE INSERT OR UPDATE` trigger: `SELECT … FOR UPDATE` on the session, count `booked`, refuse `AK001`; REPEATABLE READ refused (`AK005`); capacity-lowering trigger (`AK004`) |
| History | `07_membership_period`, `06_plan_price`, `16_history_rules.sql` | Yes | Half-open periods; dated prices, no back-dating; delete guards `AK009`; one-way booking status |
| Audit | `11_audit_log`, `15_actor_context`, `17_audit.sql` | Yes | One trigger on 10 tables; actor required (`AK008`); audit log immutable; no note content / e-mail copied |
| Privileges | `14_roles`, `18_privileges` | Yes | `akoma_app_role`: no DELETE, no notes, prices INSERT only |
| Indexes | `19_indexes.sql` | Yes | 4 indexes with before/after plans |
| Seed | `db/seed/` | Yes | 93 bookings; 94 (over capacity) and 95 (duplicate) refused and kept in `legacy` staging |
| Queries | `sql/business_queries.sql` | Yes | Q1–Q5, each annotated; Q4/Q5 parameterised via psql variables |
| Java models | `Member`, `ClassSession` (+3 enums) | Yes | Java records |
| DAOs | `MemberDao`, `ClassSessionDao` + `Jdbc*` | Yes | "Delete" = `anonymise` / `cancel` (no DELETE privilege by design) |
| Connection config | `EnvSettings`, `DatabaseConfig`, `ConnectionFactory` | Yes | env var > `.env`; password masked in `toString` |
| Transactions | `TransactionRunner` | Yes | owns Connection, autocommit off, sets actor, commit/rollback, try-with-resources |
| Demo | `DaoDemo`, `ConnectionCheck` | Yes | Committed CRUD walkthrough + audit trail |
| Tests | 48 JUnit integration tests; SQL suites in `db/tests/`, `sql/tests/` | Yes | Tests need the live seeded DB and ids in `.env` |
| Design rationale | `MODEL.md` §9–§12 | Partly | No standalone rationale document (see OBS-13) |
| Improvement beyond the brief | – | **Not identified** | See OBS-05 |

### 2.2 Prior-phase evidence found (baseline only, not yet re-verified)

| File | Claims |
|---|---|
| `db/tests/results/verification_2026-12-11_1711.txt` | Run 1: tooling failure, nothing executed (kept – good practice) |
| `db/tests/results/verification_2026-12-11_1713.txt` | 15/15 steps PASS incl. K01–K33, R1–R12, H/U/PV, race, A1–A4 |
| `sql/results/business_queries_akoma_2026-12-11.txt` | Q1–Q5 results on `akoma` (replaced on 2026-12-12 by `sql/results/business_queries_fresh_build_2026-12-12.txt`) |
| `sql/results/edge_cases_akoma_2026-12-11.txt` | Edge scenarios S1–S4 on `akoma`, baseline unchanged after (replaced on 2026-12-12 by `sql/results/edge_cases_fresh_build_2026-12-12.txt`) |
| `java/evidence/test_run.txt` | 48 tests, 0 failures, BUILD SUCCESS (**untracked in git**) |
| `java/evidence/demo_run.txt` | Demo run `20261211-191847`, "all checks passed" |
| `java/evidence/db_state.txt` | Post-demo state read-only as `akoma_java` (**untracked in git**) |

### 2.3 Observations from inspection (candidate issues – not yet defects)

These come from reading files, not from running tests. Each will be confirmed or dismissed by a test in the activity shown.

| ID | Observation | Impact | Confirm in |
|---|---|---|---|
| OBS-01 | `main` contains only Phase 5 (`fc63704`). Phases 6–8 live on stacked branches `db/physical-implementation` → `queries/business-queries` → `java/data-access`, none merged | **High** – a grader opening the repository link sees no schema, SQL or Java | **Resolved 2026-12-11:** PRs #1–#3 merged, `main` = `206541e`; `db/schema`, `db/seed`, `sql`, `java/src` identical to `315818a` (git diff empty) |
| OBS-02 | Uncommitted work: `README.md` modified; `java/README.md`, `java/evidence/test_run.txt`, `db_state.txt`, `verify_db_state.sql` untracked | High – the Java README and its 48-test evidence are not in the repository | Act. 6 / 10 |
| OBS-03 | `java/.env.example` (committed) contains only the three `AKOMA_DEMO_*` ids – **no `AKOMA_DB_URL`, `AKOMA_DB_USER`, `AKOMA_DB_PASSWORD`**, although `java/README.md` §2.2 says to copy it and set the password | Medium – a fresh clone fails with "Missing setting AKOMA_DB_URL" | **Confirmed by J-S03 → DEF-04** |
| OBS-04 | `MODEL.md` approval is recorded as verbal only; no written reviewer feedback in the repo | Medium – process evidence for the live review | Act. 10 |
| OBS-05 | No document names "the one improvement beyond the brief" (DL-08, 10 % of the grade). Candidates exist: indexes (`19_indexes.sql`), audit + least privilege, Q3 `reason` column | **High** for grading | Act. 10 – you choose and justify |
| OBS-06 | `BUSINESS_QUERIES.md` §6 and §8 say the edge-case run on `akoma` is pending, but `sql/results/edge_cases_akoma_2026-12-11.txt` exists in the same commit. PowerShell also logged the expected S4 NOTICE as `NativeCommandError` | Low – document out of date; must confirm the run completed (baseline printed at the end suggests it did) | Act. 5 |
| OBS-07 | Race timing: `IMPLEMENTATION_NOTES.md` says B waited 6,417 ms; the log summary says 6.6 s | Low – possibly two different measurements | Act. 3 |
| OBS-08 | Known gap (Java README L1): an **inactive** trainer can be scheduled; no trigger checks `trainer.is_active` | Medium – BR-06 only partly enforced | **Confirmed by DB-11b → DEF-01** |
| OBS-09 | JVM time zone `Africa/Casablanca`, database `Africa/Accra`. Q4 uses `booked_at::date`, which depends on the **session** time zone. Both zones are UTC+0 today, so a mismatch is invisible now | Medium – latent date-boundary bug if either zone changes offset | **Closed for the 5 queries (Act. 5 BQ-06/07: identical in UTC+14 / UTC-11).** Still relevant to any new SQL using a bare `::date` (Java, Act. 6) |
| OBS-10 | `amount_ghs numeric(10,2)`: a 3-decimal input (e.g. 150.005) is rounded silently, not rejected. No prior test covers this | Low/Medium – decide whether silent rounding is acceptable for prices | **Confirmed by DB-10d (150.005 → 150.01); owner decision** |
| OBS-11 | Concurrency proof covers one shape only: two connections, capacity 1, both INSERT. Not covered: several requests for the last places, capacity-lowering racing a booking | Medium – the critical rule deserves more than one race shape | Act. 3 |
| OBS-12 | Edge-case tests use `SET LOCAL session_replication_role = replica`. `BUSINESS_QUERIES.md` says "constraints stay active", but in PostgreSQL this mode also **disables foreign-key enforcement** (FKs are internal triggers); only CHECK, UNIQUE, NOT NULL and EXCLUDE stay active | Low for the query results, but the statement is inaccurate and must be corrected | Act. 5 |
| OBS-14 | Under SERIALIZABLE the database stops the losing booking with **40001** (CC-4), which callers must retry. The Java `SqlErrorTranslator` maps 40001 to the generic `DataAccessException`; no retry exists. Harmless while Java uses the default READ COMMITTED | Low – only if isolation is ever raised | Act. 6 |
| OBS-15 | Audit "who" for bookings, prices, periods and notes is taken from the row's own `…_by` column when present; the transaction actor (`set_actor_*`) is ignored, is not required, and is not compared with it (`17_audit.sql`) | Medium – accountability rests on a value the caller supplies | **Confirmed by HIS-10n/o/p (REVIEW); system-identity case = DEF-02** |
| OBS-16 | Found while reading `13_booking_rules.sql` for Activity 5: `booked_at` is stamped by the database (IMP-03), but **`cancelled_at` is taken from the caller**. The trigger only checks it is before the class start (and the CHECK that it is after `booked_at`). Staff could record a cancellation as made earlier than it really was, e.g. "before the deadline" in a dispute. The audit row's `changed_at` still shows the real time | Medium – affects dispute evidence (BKG-07) | Act. 8 (edge) |
| OBS-17 | `ConnectionFactory` sets only `connectTimeout=10`: no `socketTimeout`, `statement_timeout` or `lock_timeout`. A capacity change (`ClassSessionDao.update`) waiting for a session lock held by a stuck transaction would block the caller indefinitely | Low – no booking DAO in Java today; relevant once one exists | **Confirmed by R-D03 (REVIEW): still blocked after 3 s, 1 backend waiting on a lock; completes once released** |
| OBS-18 | `java/README.md` §5.6 says all SQL is a `static final` constant; `DaoDemo.printAuditTrail` uses a local literal-only `sql` variable (safe, parameterised) | Low – documentation only | Act. 6 (J-P01 INFO) |
| OBS-21 | **Closed 21:12** – Documents not updated for the Phase 9 fixes: `java/README.md` L1, `IMPLEMENTATION_NOTES.md` / `db/README.md` (AK010, cancellation stamping, system identity, deactivation guard), `BUSINESS_QUERIES.md` Q3 | Medium – submission | Act. 10 |
| OBS-22 | Deactivation guard vs. new session for the same trainer are not serialised against each other (different rows locked). Theoretical race; low likelihood | Low | Act. 10 |
| OBS-13 | Design rationale exists only inside `MODEL.md`; the brief asks for "a short written design rationale" | Low/Medium – deliverable packaging | Act. 10 |

### 2.4 Checked during inspection (no issue found)

- `java/.env` is git-ignored and has **never** been committed (`git log --all -- java/.env` is empty); no password in any tracked file.
- Every JDBC call uses `connection.prepareStatement` with `?`; no `Statement`/`createStatement`. String concatenation is used only for the
  constant column list and constant SQL fragments (to be confirmed line by line in Activity 6).
- `PreparedStatement` and `ResultSet` are opened in try-with-resources in `JdbcSupport`; `Connection` in `TransactionRunner`
  (ownership to be proven by execution in Activity 7, not assumed).

---

## 3. Requirements traceability matrix

Requirement sources: `REQUIREMENTS.md` (FR / NFR / BR / TC / DL), `MODEL.md` rules (CAP / PLN / BKG / AUD / SCH / VIR / NOTE), brief.
Test-case prefixes: **DB** Activity 2 · **CAP** Activity 3 · **HIS** Activity 4 · **BQ** Activity 5 · **JDBC** Activity 6 ·
**RES** Activity 7 · **INT / EDGE** Activity 8 · **DEL** Activity 10.

### 3.1 Schema integrity

| Req ID | Requirement | Implementation | Test case | Evidence | Status |
|---|---|---|---|---|---|
| VR-01 (NFR-14) | Schema and seed build on an empty database | `00_build_all.sql`, `run_seed.sql` (checks C1–C11) | DB-01 build `akoma_verify` from scratch | Run 2: fresh build + seed C1–C11 PASS (PG 18.7) · Act. 8 run 2: E-D01 real `akoma` = fresh build, 315 / 315 fingerprint lines identical | PASS |
| VR-02 (DL-04) | All 11 expected tables exist | `02`–`12` | DB-02 catalogue query | Run 2: DB-02a; Phase 6 S1 re-run PASS | PASS |
| VR-03 (TC-05) | Primary keys present; identity values cannot be typed | identity PKs; trainer PK = staff PK | DB-03 duplicate PK, typed identity | Run 2: DB-03a–f; K04, K05 re-run PASS | PASS |
| VR-04 (BR-07, NFR-03) | Foreign keys refuse orphans | 21 FKs | DB-04 insert with unknown member / session / trainer | Run 2: DB-04a–p (21 FKs validated; 14 invalid refs refused); K06/K24/K30 re-run PASS | PASS |
| VR-05 (TC-06, BKG-08) | Referential actions match business rules: history parents cannot be deleted | 20 RESTRICT + 1 NO ACTION; delete-guard triggers `AK009` | DB-05 delete a referenced member/plan/session; delete an unused row | Run 2: DB-05a–m (RESTRICT 23001, guards AK009, NO ACTION 23503, unused row deletable); R1–R11 re-run PASS | PASS |
| VR-06 | NOT NULL rejects missing mandatory values | column definitions | DB-06 one missing value per table | Run 2: DB-06a nullable set = ERD; DB-06c all 46 NOT NULL columns (43 × 23502, 3 stamped by DB) | PASS |
| VR-07 (FR-01, BR-08) | UNIQUE rejects duplicates (email ignoring case, plan code, price per day, legacy id, one active booking per member per session) | `uq_*`, `uq_booking_one_active_per_member_session` | DB-07 | Run 2: DB-07a–j, named constraint confirmed | PASS |
| VR-08 (BR-09, PLN-08) | CHECK rejects invalid values (capacity ≥ 1, price > 0, end after start, status values, email format, exactly one actor…) | `ck_*` | DB-08 valid and invalid case per CHECK | Run 2: DB-08a–ae, named constraint confirmed | PASS |
| VR-09 (NFR-08) | Dates and timestamps behave correctly: `timestamptz`, half-open date ranges, studio time zone | `timestamptz` columns; `daterange(...,'[)')`; DB tz `Africa/Accra` | DB-09 boundary inserts; session-zone change (OBS-09) | Run 2: DB-09a–n; DB-09o/p showed the mechanism; **Act. 5 BQ-06/07: all 5 queries identical in UTC+14 and UTC-11 → OBS-09 does not affect the queries** | PASS |
| VR-10 | Money stored exactly | `numeric(10,2)` | DB-10 exact storage, sums, 3-decimal input (OBS-10) | Decision 2026-12-12: round half-up to the pesewa, documented (§11B). Run `system_activity2_2026-12-12_0023`: DB-10a–f all PASS (DB-10d "stored as 150.01" against the decision) | PASS |
| VR-11 (BR-06) | Every session is led by an (active) trainer | FK `class_session → trainer` | DB-11 non-trainer refused; inactive trainer (OBS-08) | Act. 9 run 1: DB-11b refused AK010; R01-a…n 14 / 14 (incl. reassignment, staff-row inactive, deactivation guard, controls); J-A03 AK010 via Java | PASS |
| VR-12 (BR-13, SCH-02) | A trainer is never in two overlapping sessions, across modes ("tutor booked twice") | `ex_class_session_trainer_no_overlap` | DB-12 overlap same mode / across modes / back-to-back | Run 2: DB-09g–j (back-to-back OK; 1-min overlap and cross-mode overlap refused; cancelled frees trainer); K21 re-run PASS | PASS |
### 3.2 Capacity and concurrency

| Req ID | Requirement | Implementation | Test case | Evidence | Status |
|---|---|---|---|---|---|
| VR-13 (FR-12) | Booking accepted while places remain | `trg_booking_rules` lock + count | CAP-01 | Act. 3: CAP-01a–e (1st, 2nd, last of 3 accepted; 3/3) | PASS |
| VR-14 (FR-12, BR-01) | Booking refused when full (`AK001`) | same | CAP-02 fill to capacity, one more | Act. 3: CAP-02a–c, CAP-03g (AK001, no row left, multi-row insert refused); CAP-08a and CC-G: 0 sessions over capacity | PASS |
| VR-15 (FR-14, CAP-07) | Cancellation frees a place; a cancelled booking cannot be revived | one-way status, `AK003` | CAP-03 | Act. 3: CAP-03a–f (cancel frees a place, rebooked; revive and move refused AK003); CC-6.c | PASS |
| VR-16 (CAP-02) | Only `booked` status counts toward capacity and reports | trigger count; Q1 filter in `ON` | CAP-04 | Act. 3: CAP-04a–b (3 booked + 1 cancelled → 100.0 %) | PASS |
| VR-17 (NFR-04, CAP-04) | Simultaneous bookings never exceed capacity | `FOR UPDATE` on session row under READ COMMITTED | CAP-05 two sessions, last place; CAP-06 several requests, several last places (OBS-11) | Act. 3: CC-1/2/4/5/6 – real overlapping connections never exceeded capacity; losers waited for the lock (2.03 s, 3.07 s); negative control CC-3 overbooked 9/5 under the same harness | PASS |
| VR-18 (CAP-06) | Capacity cannot be lowered below active bookings | `trg_class_session_capacity` `AK004` | CAP-07 incl. lowering racing a booking | Act. 3: CAP-05a–f; CC-5 (lowering won, concurrent booking refused AK001, 3/3) | PASS |
| VR-19 | Unsafe isolation level refused | `AK005` under REPEATABLE READ | CAP-08 | Act. 3: CAP-07a–c (REPEATABLE READ refused AK005; SERIALIZABLE allowed); CC-4 (SERIALIZABLE race: loser 40001, 1/1) | PASS |
| VR-20 (AMB-36, AMB-22) | No booking into cancelled/started sessions; no cancellation after start | `AK002` | CAP-09 | Act. 3: CAP-06a–e (cancelled / started session refused; cancel after real start refused AK002) | PASS |
### 3.3 Historical data and audit

| Req ID | Requirement | Implementation | Test case | Evidence | Status |
|---|---|---|---|---|---|
| VR-21 (FR-03, PLN-02) | A plan change keeps the previous period | close old + open new period; end date set once | HIS-01 change plan in one transaction | Act. 4: HIS-01a–d (two plan changes, each in one transaction; all 3 periods kept with who recorded them) | PASS |
| VR-22 (FR-04, BR-03) | Plan on any past date, incl. change day | half-open `[start, end)` | HIS-02 day before / of / after change | Act. 4: HIS-02a–i (plan on 7 dates incl. change days; seed: 0 member-days with ≠ 1 plan; 3/3 CSV plan changes); HIS-03i | PASS |
| VR-23 (BR-10, NFR-07) | Overlapping periods refused; back-dating before latest start refused | `ex_membership_period_no_overlap`; `16_history_rules` | HIS-03 | Act. 4: HIS-03a–h (overlap 23P01; back-date, rewrite, desk correction AK006; delete AK009; manager correction accepted and audited) | PASS |
| VR-24 (FR-13, BR-02) | Booking changes traceable; cancellation kept; bookings never deleted or moved | one-way status, immutable columns `AK003`, `AK009` | HIS-04 | Act. 4: HIS-04a–j (cancellation keeps original facts; booked_at / member / cancellation time immutable AK003; no delete AK009) · Act. 9 run 1: DEF-05 fixed – cancelled_at stamped by the database (R16-a/b, E-07/E-08 retest pending in Act. 8 rerun), no cancellation after start even when back-dated (R16-e), no pre-cancelled insert (R16-c) | PASS |
| VR-25 (FR-13) | A member's complete booking history can be rebuilt | Q4 query | HIS-05 (with BQ-04) | Act. 4: HIS-04e (full history with plan at booking); HIS-05a (95 CSV = 93 migrated + 2 refused + 0 missing); HIS-05b (Kwame 10) | PASS |
| VR-26 (FR-05, BR-11) | New price keeps the old one; price on a date identifiable; no back-dating | dated `plan_price`, `AK007` | HIS-06 | Act. 4: HIS-06a–m (price on 7 dates incl. boundaries; edit / back-date AK007; delete AK009; seed = plans.csv; plan + price at each disputed booking) | PASS |
| VR-27 (FR-15, NFR-09) | Who/when recorded for booking changes | `trg_audit` on booking | HIS-07 | Act. 4: HIS-07a–d, HIS-09b–d, HIS-10b, HIS-10q (booking trail by desk / by member; audit time = cancellation time; reschedule keeps old values; every row has its insert audit) | PASS |
| VR-28 (FR-16) | Who/when recorded for price changes | `trg_audit` on plan_price; `recorded_by/at` | HIS-08 | Owner decision 2026-12-11 (OBS-15): a mismatch between two ACTIVE real staff is allowed, audit names the row fact. Act. 9 run 1: HIS-10n, HIS-10o PASS against that expectation; R02-k PASS | PASS |
| VR-29 (FR-17) | Who/when recorded for plan changes | `trg_audit` on membership_period | HIS-09 | Act. 4: HIS-09a (5 period changes, each with its actor); HIS-03h (correction old → new end, by manager) | PASS |
| VR-30 (NFR-10, AUD-08) | Change with no actor refused; audit log cannot be edited or deleted | `AK008`; protect triggers | HIS-10 | Act. 9 run 1: HIS-10m/HIS-10p refused AK008; R02-a…l 12 / 12 (every actor column, app + notes roles, admin control); J-A01 AK008 via Java | PASS |
### 3.4 Virtual classes and member notes

| Req ID | Requirement | Implementation | Test case | Evidence | Status |
|---|---|---|---|---|---|
| VR-31 (FR-09, NFR-16) | Virtual sessions supported without a rebuild; join details iff virtual | `delivery_mode`, `join_details`, `ck_class_session_join_details_match_mode` | DB-13 + JDBC-02 virtual session | Act. 8 run 1: I-03 Java virtual session lifecycle PASS (create, read back, 23514 on inconsistent change, conversion); Act. 2 DB-13 PASS | PASS |
| VR-32 (FR-18, NOTE-01–05, NFR-20) | Notes in PostgreSQL, isolated schema, append-only, content never in audit, app role cannot read | `akoma_private.member_note`, `trg_member_note_append_only`, privileges | HIS-11 | Act. 8 run 2: N-01…N-10 PASS (own schema; app role 42501 read/write; notes role writes/reads; edit refused 42501 and AK006 even for owner; correction = superseding note; partial-chain delete 23503; whole-chain delete OK; 7 note audit rows, 0 with content) + I-04 PASS | PASS |
| VR-33 (DL-07) | Reasoned recommendation on where notes live | `MODEL.md` §11 | DEL-02 document review | Act. 10 document review: MODEL.md §11 gives a clear call (relational, isolated schema, append-only, no content in audit, retention), compares 7 criteria, answers the main objection and states when to revisit. Implementation matches: Act. 8 N-01…N-10 PASS | PASS |

### 3.5 Business reporting

| Req ID | Requirement | Implementation | Test case | Evidence | Status |
|---|---|---|---|---|---|
| VR-34 (FR-19) | Q1: February occupancy % for every session, incl. unbooked | Q1, LEFT JOIN, filter in `ON` | BQ-01 | Act. 5: BQ-01a–j – 20 rows = CSV oracle (0 missing / 0 extra); Strength 8/8 100.0; fixture 0/10; sum 91 = DB; date boundaries, zero, cancelled and studio-cancelled cases | PASS |
| VR-35 (FR-20) | Q2: trainers ranked by February bookings | Q2, RANK() | BQ-02 | Act. 5: BQ-02a–d – = CSV oracle; 44 / 27 / 20; total = Q1 total; trainer with no sessions listed at 0 | PASS |
| VR-36 (FR-21) | Q3: no booking in last 30 days, incl. never booked | Q3, NOT EXISTS | BQ-03 | Act. 9 run 1: BQ-03j (not listed), BQ-03k (owner decision: not listed), new BQ-03l (as-of "never booked"); full Activity 5 49 / 49 incl. CSV-oracle comparisons | PASS |
| VR-37 (FR-22) | Q4: Kwame's full history with plan at booking time | Q4, period containing `booked_at::date` | BQ-04 (+ time zone, OBS-09) | Act. 5: BQ-04a–f – (CSV id, plan) = CSV + plan_changes oracle; 95 absent; plan taken at booking time (02-09 23:30 → PAY_AS_YOU_GO for a 02-11 class); unknown e-mail → 0 rows | PASS |
| VR-38 (FR-23) | Q5: Yaa's plan on 2025-02-01 | Q5 | BQ-05 | Act. 5: BQ-05a–f – Yaa 2025-02-01 MONTHLY = plan_changes oracle; both change days; no plan before first period; ≤ 1 row | PASS |
| VR-39 (NFR-12, RR-02) | Every query has a one-line note | `sql/business_queries.sql` | BQ-06 inspection | Act. 5: BQ-08 – one `-- Qn:` note for each of Q1–Q5; delivered file runs unchanged with its defaults | PASS |
### 3.6 Java JDBC layer

| Req ID | Requirement | Implementation | Test case | Evidence | Status |
|---|---|---|---|---|---|
| VR-40 (TC-10) | Member: create, read, update, delete (= anonymise), incl. invalid and nonexistent cases | `JdbcMemberDao` | JDBC-01 | Act. 6: 19/19 Phase 8 member tests re-run on `akoma_verify`; J-C01/C02/U01 committed and read on a 2nd connection; J-R01/R03, J-U02/U03, J-D01 (anonymise keeps booking), J-D02 (DELETE refused 42501) | PASS |
| VR-41 (TC-10) | ClassSession: create, read, update, delete (= cancel) | `JdbcClassSessionDao` | JDBC-02 | Act. 6: 22/22 Phase 8 session tests re-run; J-C03, J-R02/R03, J-D03 (cancel keeps bookings). Rule gaps reachable through this DAO recorded under VR-11 (J-A03) and VR-30 (J-A01) | PASS |
| VR-42 (NFR-18, TC-08) | Parameterised SQL only | `prepareStatement` + `?` | JDBC-03 line-by-line scan + injection input | Act. 6: J-P01 source scan (20 files; all SQL from constants/literals, no Statement) **with negative control J-P01b (4/4 unsafe snippets caught)**; J-P02 hostile text stored literally; M07 | PASS |
| VR-43 | Correct ResultSet → object mapping incl. NULLs and time zones | `map(...)`; `getObject(...,Long.class)` | JDBC-04 | Act. 6: J-R01/R02 every field = raw row (NULL FK → null); J-U01; J-E03 same instant written under JVM UTC+14, read under UTC-8; M04, S03 | PASS |
| VR-44 | Errors translated by SQLSTATE; nothing swallowed | `SqlErrorTranslator` | JDBC-05 23505/23514/23503/23P01/AKxxx | Act. 6: J-E01 (23505 → Constraint, AK004 → BusinessRule, 08006 → DataAccess; state and cause kept); J-C02 (23514, nothing committed); J-D02 (42501 → DataAccess). J-E02 [REVIEW]: 40001 has no retry signal (OBS-14, only matters under SERIALIZABLE) | PASS |
| VR-45 | No credentials exposed | `.env` git-ignored, masked `toString` | JDBC-06 | Act. 6: J-S01 (toString masked, missing-key message names key only), J-S02 (failed login 28P01: tried password in no message), J-S04 `.env` git-ignored, J-S05 never committed on any branch, J-S06 no password value in tracked files | PASS |
| VR-46 | Setup reproducible from a clean clone | `.env.example`, README §2 | JDBC-07 clean-clone setup | Act. 6: J-S03 FAIL → DEF-04 (kept). **Act. 9 run 1: J-S03 PASS** (`.env.example` complete, placeholder password); J-S06 no password value in tracked files PASS | PASS |
| VR-47 (NFR-19, TC-09) | Connections, statements and result sets always closed; ownership clear | `TransactionRunner`, `JdbcSupport` | RES-01–RES-04 (success, SQL error, exception in work, repeated runs: no lingering sessions in `pg_stat_activity`) | Act. 7: 18/18 PASS – counting proxies: every DAO method balanced on success, SQL-error and mapper-error paths, 0 calls closing/committing the borrowed connection; 1,000 calls → 2,500/2,500 statements, server prepared statements 2 → 2; 150 transactions (6 outcomes) → no extra session; locks released after failure; nothing left after JVM exit; leaks proven detectable by mutation (scratch run only, §8A.3) | PASS |
| VR-48 (TC-03) | Runnable plain-Java demo | `DaoDemo` | INT-01 | Act. 6: `DaoDemo` against `akoma_verify`: M1–M8, S1–S8 all CHECK OK, audit trail by staff 2, "RESULT: DEMO COMPLETED"; `ConnectionCheck` "RESULT: CONNECTION OK" (pgJDBC 42.7.15, PG 18.7, no DELETE privilege) | PASS |
| VR-49 (NFR-01) | Database rules still protect the app (capacity, actor, privileges) when called from Java | triggers + `akoma_app_role` | INT-02, INT-03 | Act. 8 run 1: I-01 AK001 → `BusinessRuleException`, I-02 8 Java threads → 2 booked / 6 AK001 / 3 of 3, I-05 AK008 nothing saved – all PASS | PASS |

### 3.7 Deliverables

| Req ID | Requirement | Implementation | Test case | Evidence | Status |
|---|---|---|---|---|---|
| VR-50 (DL-08) | One improvement beyond the brief, implemented and justified | Not declared | DEL-01 | Attendance tracking (§11A, §11B): implemented, 49 tests (+ mutation check on the PG16 scratch database only, not repeated on PG 18), `004` rehearsed (0 differences, run `…_0002`), live in `akoma` (E-D01 0 differences, runs `…_0011` and `…_0026`); README section, MODEL.md §16, both ERDs | PASS |
| VR-51 (DL-07) | Short written design rationale | `MODEL.md` §9–§12 only | DEL-02 | 2026-12-12: `docs/DESIGN_RATIONALE.md` (moved from the root in Phase 10) (key modelling decisions with rejected alternatives, capacity, 3NF and deliberate exceptions, virtual classes without a rebuild, notes recommendation, improvement, what testing changed), linked from README item 5. Drafted at the owner's request from MODEL.md; the owner edits the wording and defends it live | PASS |
| VR-52 (DL-09, PC-03) | Everything reachable from one repository link | Stacked unmerged branches; uncommitted files | DEL-03 | All work committed on `java/data-access` and pushed (2026-12-12). Open: the commits after PR #3 are **not yet in `main`** (the default branch a repository link opens) – merge via a PR (#4). **Closed:** PRs #4 and #5 merged; `main` = `origin/main` holds all work | **PASS** |
**Totals (after Activity 7):** 52 requirements · 39 PASS · 4 FAIL · 0 BLOCKED · 5 NOT TESTED · 4 NEEDS REVIEW.

**Totals (after Activity 8, run 1):** 52 requirements · 41 PASS · 4 FAIL · 1 BLOCKED (VR-32) · 2 NOT TESTED (VR-33, VR-51 – documents, Activity 10) · 4 NEEDS REVIEW.

**Totals (after Activity 8, run 2):** 52 requirements · **42 PASS · 4 FAIL · 0 BLOCKED · 2 NOT TESTED · 4 NEEDS REVIEW**.

**Totals (after Activity 9, run 1):** 52 requirements · **47 PASS · 0 FAIL · 0 BLOCKED · 2 NOT TESTED (VR-33, VR-51) · 3 NEEDS REVIEW (VR-10 DB-10d, VR-50, VR-52)**.

**Totals (2026-12-12 00:27, after the improvement and decisions):** 52 requirements · **50 PASS · 0 FAIL · 0 BLOCKED · 0 NOT TESTED · 2 NEEDS REVIEW** (VR-51 short design rationale, VR-52 push the commits).

**Totals (2026-12-12, after DESIGN_RATIONALE.md):** 52 requirements · **51 PASS · 0 FAIL · 0 BLOCKED · 0 NOT TESTED · 1 NEEDS REVIEW** (VR-52: merge `java/data-access` into `main`).

---

## 4. Database integrity test results

### 4.1 How the tests run

`db/tests/system/run_activity2.ps1` builds a fresh throw-away `akoma_verify` (the real `akoma` is never opened), seeds it, then:

1. **re-executes** the Phase 6 suites `verify/01_catalogue.sql` and `verify/02_constraints_and_keys.sql`, so their earlier PASS is re-verified rather than trusted;
2. runs the new suite `db/tests/system/02_schema_integrity.sql`: one transaction, ending in ROLLBACK, with a savepoint per statement so one failure never hides the next;
3. drops `akoma_verify` and writes `db/tests/results/system_activity2_<timestamp>.txt`.

Expected values come from the **logical ERD** (M/O column), `MODEL.md` and `REQUIREMENTS.md`, not from reading the DDL. Otherwise the tests
would only prove that the DDL equals itself. Where a rejection could come from more than one rule, the test also checks **which named
constraint** fired. A row can only pass for the right reason.

Fixtures are labelled `P9 …`, dated in the future, and created by a **manager** actor, so the legacy-import exemptions never apply.

### 4.2 Test design (expected outcomes)

| Group | Tests | What is checked | Valid cases | Invalid cases |
|---|---|---|---|---|
| DB-01 | build, seed | Scripts alone build and seed an empty database (C1–C11) | ✓ | – |
| DB-02 | 1 | Exactly the 11 modelled tables | ✓ | – |
| DB-03 | 6 | PK on every table; duplicate, typed, changed and NULL keys refused | – | 5 |
| DB-04 | 16 | 21 FKs, all validated; an unknown parent refused for every relationship type, on INSERT and UPDATE | – | 14 |
| DB-05 | 13 | ON DELETE 20 × RESTRICT + 1 × NO ACTION, ON UPDATE 21 × RESTRICT; referenced parents cannot be deleted; history guards (`AK009`) fire first; an unreferenced row *can* be deleted | 1 | 10 |
| DB-06 | ~70 | Nullable columns = ERD "O" attributes + `member.email` (DEV-01); **every** NOT NULL column set to NULL one at a time (data-driven from the catalogue), with a valid control row per table; a column the DB stamps itself counts as protected | 11 controls | ~46 |
| DB-07 | 10 | Email (exact / case / spaces), plan code, class-type name ignoring case, price per day, CSV id, one active booking, single system identity | 1 (re-book after cancel) | 9 |
| DB-08 | 31 | Every CHECK validated; boundaries (capacity 1/0/−1, price 0.01/0/−5, duration 600/601, phone, email); allowed values; single-row cross-column rules (virtual ⇔ join details, cancellation consistency, exactly one booker/actor) | 4 | 26 |
| DB-09 | 16 | DB time zone Accra; no zone-less timestamps; impossible date; half-open periods (one-day, adjacent, 1-day overlap); trainer schedule (back-to-back OK, 1-minute overlap, across modes, cancelled sessions free the trainer); DB-stamped `booked_at`/`recorded_at`; back-dated price; **one instant = two dates in two zones (OBS-09)** | 5 | 5 |
| DB-10 | 6 | `numeric(10,2)`; 0.10 + 0.20 = 0.30 exactly; max value; overflow refused; non-numeric refused; **3-decimal input (OBS-10, REVIEW)** | 2 | 2 |
| DB-11 | 2 | Active trainer accepted; **inactive trainer refused (OBS-08)** | 1 | 1 |

### 4.3 Expected non-PASS rows (stated before execution)

| Test | Expected status | Why |
|---|---|---|
| DB-11b inactive trainer scheduled | **FAIL** | Inspection (OBS-08) says no rule checks `trainer.is_active`. The test states the business expectation (BR-06), so if the gap is real it will FAIL. That is the intended outcome of a test that finds a defect |
| DB-10d 150.005 stored | REVIEW | `numeric(10,2)` rounds silently. Reject or round is your decision, not a test verdict |
| DB-09o, DB-09p | INFO | Show the time-zone mechanism behind OBS-09 |

### 4.4 Results

| Run | Log | Outcome |
|---|---|---|
| 1 · 2026-12-11 19:40 | `db/tests/results/system_activity2_2026-12-11_1940.txt` | **Tooling failure – nothing executed.** All 5 psql calls failed with `fe_sendauth: no password supplied`: the password prompt delivered an empty string. `akoma_verify` was never created and no test ran, so this run is **not** a FAIL of any requirement. Fix to the runner: empty password refused up front; a connection pre-check stops the script before any step runs. Log kept as evidence |

| 2 · 2026-12-11 19:42 | `db/tests/results/system_activity2_2026-12-11_1942.txt` | **Executed.** PostgreSQL 18.7 (Windows), commit `315818a`, fresh `akoma_verify`, dropped afterwards. Real `akoma` not opened |

**Run 2, step by step**

| Step | Result | Evidence |
|---|---|---|
| Connection check | PASS | `PostgreSQL 18.7 on x86_64-windows` |
| DB-01 build (`00_build_all.sql` alone) | PASS | exit 0 |
| DB-01 seed + C1–C11 | PASS | 93 inserted; 94 refused `AK001` (session full), 95 refused `23505` (duplicate); Q-expected values C5–C8 reproduced |
| Phase 6 S1–S8 catalogue (re-executed) | PASS | 21 FKs, 24 triggers, all constraints validated, app role has no DELETE |
| Phase 6 V1, K01–K33, R1–R11 (re-executed) | PASS | 45 / 45 |
| Phase 9 DB-02…DB-11 | 166 PASS · **1 FAIL** · 1 REVIEW · 2 INFO | 170 rows; step exit code 3 because of the FAIL |

**Phase 9 results by group**

| Group | PASS | Other | Notes |
|---|---|---|---|
| DB-02 tables | 1 | – | Exactly the 11 modelled tables |
| DB-03 primary keys | 6 | – | Duplicate (23505), typed (428C9), changed (428C9), NULL (23502) all refused |
| DB-04 foreign keys | 16 | – | 21 FKs, all validated; unknown parent refused on every relationship type, INSERT and UPDATE |
| DB-05 referential actions | 13 | – | 20 RESTRICT + 1 NO ACTION, 21 ON UPDATE RESTRICT; PG 18 reports RESTRICT as **23001**; history guards fire before FKs (AK009) |
| DB-06 NOT NULL | 69 | – | Nullable columns = logical ERD "O" + `member.email` exactly. 46 NOT NULL columns: 43 refused with 23502; `booking.booked_at`, `membership_period.recorded_at`, `plan_price.recorded_at` set to NULL were **stamped by the database** (IMP-03): never stored empty |
| DB-07 unique | 10 | – | Each rejection came from the named constraint; re-booking after cancellation accepted |
| DB-08 check | 31 | – | Boundaries hold on both sides (capacity 1 / 0, price 0.01 / 0, duration 600 / 601) |
| DB-09 dates and times | 14 | 2 INFO | Half-open periods and trainer slots exact to the day / minute; client timestamps overwritten by DB clock; back-dated price refused (AK007) |
| DB-10 money | 5 | 1 REVIEW | Exact decimal arithmetic (0.10 + 0.20 = 0.30); overflow refused, not truncated |
| DB-11 trainer | 1 | **1 FAIL** | See DEF-01 |

**Predictions made before execution (§4.3) vs actual:** DB-11b FAIL ✓, DB-10d REVIEW ✓, DB-09o/p INFO ✓; no unexpected result.

**What this activity does NOT prove**

- Tests ran on `akoma_verify`, built from the scripts. They prove the **scripts** are correct, not that the real `akoma` (which also had
  `dev_changes/001`, `002` applied by hand) has the identical schema. A read-only catalogue comparison of `akoma` vs a fresh build is
  scheduled for Activity 8.
- Constraint tests prove single-statement behaviour. Behaviour under concurrent transactions is Activity 3.

**Interpretation of the two non-test rows**

- **OBS-09 confirmed as a mechanism (DB-09o):** the same instant 2025-02-28 23:30 UTC is `2025-02-28` in Accra and `2025-03-01` when a
  session in a UTC+1 zone casts it with `::date`. Today Accra and Casablanca are both UTC+0 (DB-09p), so nothing is wrong *now*. Whether
  Q4 is affected is tested in Activity 5 (BQ-04).
- **OBS-10 (DB-10d):** `numeric(10,2)` rounds 150.005 to 150.01 **before** any CHECK runs, so a CHECK on `amount_ghs` cannot detect it.
  Rejecting extra decimals would need the column declared `numeric(10,2)` → `numeric` + `CHECK (scale(amount_ghs) <= 2 AND amount_ghs < 1e8)`,
  or validation in the application. Owner decision.

**Cosmetic (not a defect):** each `SELECT pg_temp.t_…` prints an empty one-row result, adding ~390 blank lines to the log. To be tidied
in the harness before Activity 3; no effect on results.

## 5. Capacity and concurrency test results

### 5.1 Sequential vs concurrent – why two parts

- **Sequential:** one transaction finishes (COMMIT) before the next starts. Each sees everything before it, so a simple
  "count, then insert" would already be correct. Sequential tests prove the **rules** but say nothing about safety under load.
- **Concurrent:** transactions overlap in time. Neither can see the other's *uncommitted* row. With 7 of 8 places taken, two
  overlapping requests each count 7 and both insert → 9 of 8. That is exactly DQ-03, and why an availability query is **not** proof.
- The schema's defence (`13_booking_rules.sql`): each booking first **locks its session row** (`SELECT … FOR UPDATE`). A second
  booking for the same session **waits** at that lock until the first commits. Under READ COMMITTED its count then starts a fresh
  snapshot and sees the new row. Capacity lowering takes the same row lock (an UPDATE), so it queues with bookings.
  **Cancellations take no session lock:** a place freed by a cancellation exists only once the cancellation commits.

### 5.2 Part A – rules, one connection (`03_capacity_sequential.sql`)

| Test | Requirement | Case | Expected |
|---|---|---|---|
| CAP-01 | VR-13 | 1st, 2nd and **last** of 3 places | accepted; 3/3 |
| CAP-02 | VR-14 | 4th booking; two bookings in one statement | AK001; no row left behind |
| CAP-03 | VR-15 | Cancel → place freed → rebooked; revive cancelled; move booking to another session; book again when full | accepted / 2/3 / accepted / AK003 / AK003 / AK001 |
| CAP-04 | VR-16 | 3 booked + 1 cancelled; Q1-style occupancy | "3 booked / 1 cancelled"; 100.0 % |
| CAP-05 | VR-18 | Lower 2→1 with 2 booked; raise; lower to exactly the booked number; cancelled rows don't block | AK004 / accepted / accepted / accepted |
| CAP-06 | VR-20 | Cancelled session; started session; cancel **after** the class starts (real 9-second wait) | AK002 each |
| CAP-07 | VR-19 | REPEATABLE READ booking and capacity change; SERIALIZABLE booking | AK005 / AK005 / accepted |
| CAP-08 | VR-14 | Whole database: sessions over capacity | 0 |

### 5.3 Part B – real concurrent transactions

**Harness.** Every racer is a **separate psql process** (its own connection and transaction). A controller connection takes an
exclusive advisory lock (the barrier). Each racer waits on it **before** starting its transaction. The runner checks that the
barrier is closed before launching racers. When all N are waiting, the controller releases it and they start together. Each racer
does one action, then keeps its transaction open for 1.5–2 s, so the others have to deal with its locks. Verdicts use the **final
committed database state**, plus timing that shows who waited.

| Test | Scenario | Start | Expected |
|---|---|---|---|
| CC-1 | DQ-03 replayed: 2 connections, last place | 7/8 | 1 booked, 1 AK001; **8/8**; loser waited ≥ 1.6 s for the winner's lock |
| CC-2 | 6 connections, last 2 places | 3/5 | 2 booked, 4 AK001; **5/5**; every loser waited |
| CC-3 | **Negative control:** same as CC-2 but application-style check (count → 0.5 s → insert) with triggers switched off | 3/5 | **Overbooks (> 5)**. Proves the harness creates real overlap, so CC-1/CC-2 passing means something |
| CC-4 | 2 connections under **SERIALIZABLE**, capacity 1 | 0/1 | **1/1**; loser stopped by AK001 or 40001 (claimed safe in Phase 6, never raced) |
| CC-5 | Book last place **vs** lower capacity 4→3 | 3/4 | exactly one wins; loser AK001 (if lowering won) or AK004 (if booking won); never over the final capacity |
| CC-6 | Cancel one booking **vs** book | 2/2 | cancellation commits; booking may be refused (it counted before the cancel committed). Either outcome is safe; result INFO |
| CC-x.a / .b | every scenario | – | all racers logged; all statements started within the hold time (true overlap) |
| CC-G | whole database except CC-3's session | – | 0 sessions over capacity |

**Predictions before execution:** all PASS. CC-3 overbooks **by design**: its PASS means "the race was real". CC-4.e and CC-6.e are INFO.
In the scratch dry run (PostgreSQL 16, not evidence), the SERIALIZABLE loser was stopped by **40001** (serialization failure), not by
AK001, and the CC-6 booking was refused because the cancellation had not yet committed. PG 18 may differ in detail; the invariant must not.

**Limits stated up front:** these scenarios use 2–6 connections on one machine. They prove the locking logic, not behaviour under
hundreds of connections or across a network partition.

### 5.4 Results

| Run | Log | Environment |
|---|---|---|
| 1 · 2026-12-11 19:53 | `db/tests/results/system_activity3_2026-12-11_1953.txt` | PostgreSQL 18.7 (Windows), **`main` @ `206541e`** (merge of PRs #1–#3; schema, seed, SQL and Java source identical to `315818a` used in Activity 2), fresh `akoma_verify`, dropped afterwards |

**Part A – sequential rules: 32 / 32 PASS.** Every expected outcome in §5.2 was reproduced. Highlights:
- A refused booking leaves no row; a two-row insert for one remaining place is refused as a whole.
- Cancel → 2/3 → rebook → 3/3 → still refused: no off-by-one. Reviving or moving a booking is refused (AK003), which closes the two side doors around the count.
- Capacity lowering is refused below the booked number (AK004) but allowed down to exactly it, and cancelled rows do not block it.
- Booking window: cancelled and started sessions refused (AK002). After a **real** 9-second wait, cancelling a class that had started was refused, so a place cannot be "freed" retroactively.

**Part B – real concurrent transactions: 29 PASS, 2 INFO, 0 FAIL.**

| Scenario | Start | Final | What happened (race log) | Verdict |
|---|---|---|---|---|
| CC-1 DQ-03 replay, 2 conns | 7/8 | **8/8** | Both started within **1 ms**. Winner done in 18 ms; loser's statement took **2,031 ms**: it waited on the session lock for the winner's 2 s transaction, then counted 8 and got AK001 | PASS |
| CC-2 6 conns, 2 places | 3/5 | **5/5** | Started within 18 ms. 1st winner 22 ms; **2nd winner waited 1,556 ms** and still got the last place; 4 losers waited **~3,075 ms** (both winners) then AK001 | PASS |
| CC-3 **negative control** | 3/5 | **9/5** | Same harness, application-style check, no database rule: all 6 counted 3 and all 6 inserted | PASS (proves the races were real) |
| CC-4 SERIALIZABLE, 2 conns | 0/1 | **1/1** | Loser waited 1,535 ms, then **40001** serialization failure | PASS |
| CC-5 lower vs book | 3/4 | **3/3** | Lowering got the lock first; the booking waited, re-counted against the **new** capacity → AK001 | PASS |
| CC-6 cancel vs book | 2/2 | **1/2** | Cancellation took no session lock; the booking counted while the cancellation was still uncommitted → AK001 | PASS (INFO on outcome) |
| CC-G | – | – | 0 sessions over capacity anywhere except the deliberate CC-3 session | PASS |

**Why this is real evidence of concurrency safety, not just an availability query**

1. **The races were real.** All racers started within 1–24 ms of each other while every transaction was held open 1.5–2 s, and the
   negative control overbooked (9/5) under exactly the same harness. Without the database rule, this harness reproduces DQ-03.
2. **The protection is the lock, as designed.** Losers' statement times equal the winners' hold times (2.03 s; 1.56 s; 3.07 s =
   two holds). They were blocked at `SELECT … FOR UPDATE` and only counted after the winner committed.
3. **The final committed state** (not the racers' own reports) never exceeded capacity in any protected scenario.

**Interpretation of the INFO rows**

- **CC-4:** SERIALIZABLE is safe, but it is protected by a different mechanism. The loser receives **40001** and must be **retried** by
  the caller (→ OBS-14, Java layer, Activity 6). READ COMMITTED, which the Java layer uses, gives the clearer AK001 directly.
- **CC-6:** a place freed by a cancellation is available only **after the cancellation commits**. A member booking at that exact moment
  may be told "full" and must try again. This is safe (it never overbooks) and matches the brief's priority of "never past capacity"
  over "never refuse". Worth one sentence in the design rationale.

**Limitations of this evidence**

- **CC-5 observed one ordering only** (lowering first → booking refused AK001). The opposite ordering (booking first → lowering refused
  AK004) is proven sequentially by CAP-05b, and was seen in the scratch dry run, which is not evidence. Not forced in this run.
- 2–6 connections on one machine: proves the locking logic, not behaviour at hundreds of connections.
- Racers connect as `postgres` (superuser). Constraints and triggers apply to superusers too, but the app role's privileges are not
  part of this test (Activity 6/8).

## 6. Historical data and audit test results

### 6.1 Approach

Script `db/tests/system/04_history_audit.sql`, runner `run_activity4.ps1` (fresh `akoma_verify`, dropped afterwards).
Expected outcomes come from `MODEL.md` §8, `REQUIREMENTS.md` (FR-03…FR-05, FR-13…FR-17, NFR-06/07/09/10/11), the ambiguity decisions
(AMB-05, 13, 26, 30, 33, 35, 38, 40) and `IMPLEMENTATION_NOTES.md` §4.3/§5. New history uses dates relative to today, because the rules
forbid normal staff from back-dating. The seeded 2025 history is checked against the original CSV files.

**Two lessons from the dry run, applied before execution:**
1. A test that accepts "any error" can pass for the wrong reason. HIS-10m first "passed" because of an unrelated duplicate booking
   (23505). It now uses a member with no booking, and it has a **control test** (HIS-10m2): the identical statement with a legitimate actor
   must be accepted. A refusal in HIS-10m can then only mean the system identity was refused.
2. Results recorded inside a savepoint that is later undone are lost. Probes now capture the outcome first and record it after the undo.

### 6.2 Test design

| Group | Requirement | What is reconstructed or refused |
|---|---|---|
| HIS-01 | VR-21 | Member signs up d-60, changes plan d-10 (manager) and today (front desk), each in one transaction; all 3 periods kept with who recorded them |
| HIS-02 | VR-22 | Plan on 7 dates incl. day before sign-up (none), each change day (new plan, AMB-05), a year ahead. **Seed:** every active member has exactly one plan on every day 2025-01-20…02-28 (12 × 40 member-days); seed matches all 3 rows of `plan_changes.csv` |
| HIS-03 | VR-23 | Second open plan (23P01); back-dating before current start (AK006); rewriting plan or start (AK006); front desk correcting a set end date (AK006); delete (AK009). Manager correction **accepted and audited** with old → new end. Member who left has no plan after leaving |
| HIS-04 | VR-24 | Booked by desk → booked online by the member → cancelled → rebooked. History shows all 3 rows with plan at booking time; cancelled row keeps who/when booked and adds who/when cancelled; `booked_at`, member, cancellation time cannot be rewritten (AK003); no delete (AK009) |
| HIS-05 | VR-25 | **Migration completeness:** every CSV booking 1–95 is either migrated or recorded as refused with a reason (expected 93 + 2 + 0 missing). Kwame: 10 bookings, 4 × PAY_AS_YOU_GO + 6 × MONTHLY |
| HIS-06 | VR-26 | Prices 100 / 120 / 150 from d, d+10, d+20; price on 7 dates incl. boundaries; edit (AK007), back-date (AK007), delete (AK009) refused. Seed prices = `plans.csv`. **Dispute support:** plan and price in force at each of Kwame's bookings |
| HIS-07…09 | VR-27…29 | Audit trails: booking (insert by desk → update by desk, status booked → cancelled, audit time = cancellation time); online booking audited as the **member**; 3 price inserts; 5 period changes with their actors; session reschedule keeps the **old** time and capacity (AMB-40); a no-op update writes nothing |
| HIS-10 | VR-30, VR-32 | Note audited without content; anonymisation leaves the email in **no** audit row; no actor → AK008 (period close, reschedule); inactive actor refused; audit UPDATE / DELETE / TRUNCATE refused (AK009); app role cannot write audit, edit prices, delete bookings (42501), cannot act as the system identity, and **cannot attribute a booking to it** (HIS-10m + control HIS-10m2); every business row has its insert audit row |
| HIS-10n/o/p | VR-28, VR-30 | **REVIEW probes:** what the audit records when (n) no actor is set but the row names one, (o) the logged-in actor and the row's `…_by` column disagree, (p) the row names an inactive staff member |

### 6.3 Predictions before execution

From the scratch dry run (PostgreSQL 16, not evidence):

| Test | Predicted | Why it matters |
|---|---|---|
| **HIS-10m** | **FAIL** | The app role can record a new booking as made by "Legacy import". `IMPLEMENTATION_NOTES.md` §4.3 says only the owner/migration role may write as the system actor. The Phase 6 test PV5 checked only the past-booking *exemption*, not the attribution. Audit evidence for a disputed booking would name a migration identity |
| HIS-10n | REVIEW | With no actor set, a price is accepted because its `recorded_by_staff_id` names someone. AUD-08 ("no identifiable actor → refuse") is satisfied only by a value the caller typed |
| HIS-10o | REVIEW | Front desk logged in, row says "recorded by manager": the audit names the **manager**, and no audit row names the desk user who actually did it |
| HIS-10p | REVIEW | A booking can be attributed to an inactive (former) staff member, although `set_actor_staff` refuses that person (HIS-10e) |
| all others | PASS | – |

### 6.4 Results

| Run | Log | Environment |
|---|---|---|
| 1 · 2026-12-11 20:02 | `db/tests/results/system_activity4_2026-12-11_2002.txt` | PostgreSQL 18.7 (Windows), `java/data-access` @ `315818a` (schema, seed, SQL, Java source identical to `main` @ `206541e`, verified with git diff), fresh `akoma_verify`, dropped afterwards |

**Seed and checks C1–C11: PASS. Test step: 70 PASS · 1 FAIL · 3 REVIEW (74 rows). Every prediction in §6.3 held; no unexpected result.**

| Area | Result | Evidence highlights |
|---|---|---|
| Membership history (HIS-01–03) | 23 / 23 PASS | Two plan changes kept as 3 periods with their recorders. Plan correct on all 7 dates, including both change days (new plan applies from the change day). **Seed:** 0 of 480 member-days have zero or several plans; all 3 rows of `plan_changes.csv` reproduced. Every attempt to rewrite the past was refused. A manager's correction was accepted and audited `2026-11-21 -> 2026-11-20 by P9H Manager` |
| Booking history (HIS-04–05) | 12 / 12 PASS | Member history `s1 cancelled - s2 booked - s1 booked`, each with plan at booking. The cancelled row keeps who/when booked and adds who/when cancelled. **Migration: 93 migrated + 2 refused + 0 missing** |
| Price history (HIS-06) | 13 / 13 PASS | Prices 100 → 120 → 150 resolved correctly on both sides of each boundary. Seed = `plans.csv`. Kwame's bookings resolve to `MONTHLY @ 200.00, PAY_AS_YOU_GO @ 25.00` |
| Audit (HIS-07–10) | 22 PASS · 1 FAIL · 3 REVIEW | Who/when/what correct for bookings (staff and member), prices, periods, session reschedule (old time and capacity kept). No note content and no old email in the audit. Actor required; audit append-only; app role cannot write audit, edit prices, delete bookings or act as the system identity. **HIS-10m FAIL (DEF-02)** |

**REVIEW findings (OBS-15) – what the audit actually records**

| Probe | Observed |
|---|---|
| HIS-10n | No actor set in the transaction; the price row says `recorded_by = manager` → **accepted**, audit: "insert by P9H Manager" |
| HIS-10o | Logged in as **front desk**; row says `recorded_by = manager` → **accepted**, audit names the manager, and **0 audit rows name the desk user who did it** |
| HIS-10p | Booking with `booked_by = P9H Former Desk` (inactive) → **accepted**, audit names the former employee, although `set_actor_staff` refuses that person (HIS-10e) |

In plain words: for any row with a `…_by` column, the audit records **what the caller wrote in that column**, not who was logged in.
`MODEL.md` says "actor = fact on the row, else the session actor", so this is the documented design. What the documents don't settle is
whether a mismatch, or an inactive person, should be refused. That decision is yours (§11, DEF-02 options).

**Cosmetic:** the log shows `IMP ┬º4.3` instead of `IMP §4.3`. The `§` in my test labels is mis-rendered by the Windows console code
page. No effect on results; later test labels avoid non-ASCII characters.

## 7. SQL business query results

### 7.1 Approach – testing the delivered file, with an independent oracle

- **The real file is tested, not a copy.** The runner reads `sql/business_queries.sql` and removes comment lines and the psql
  `\if`/`\set` default lines. It splits the rest on `;` (exactly 5 statements expected) and wraps each one as
  `CREATE TABLE p9q.q<n>_<run> AS SELECT row_number() OVER () AS rn, x.* FROM (<statement>) x`. Every result, in its original row
  order, becomes a table that SQL can check. The file is also run once unchanged, with its own defaults.
- **Independent oracle.** Base results are compared with answers derived from the **raw CSV text** in the legacy staging tables (and
  `plan_changes.csv`), never from the model's own tables. Agreement therefore means the queries, schema and migration all agree with
  the business's source data. Only bookings 94 and 95 are excluded, as decided in AMB-03 and AMB-04.
- **Edge data goes through the real triggers.** Unlike the Phase 7 edge script, nothing is switched off (OBS-12). Past rows use the
  same audited legacy-import path as the seed.
- **Client time zone (OBS-09).** All five queries are captured three times: in studio time, in Pacific/Kiritimati (UTC+14) and in
  Pacific/Pago_Pago (UTC-11). They must give identical results, including a booking made at 23:30 and sessions at 23:59.
  Reading the SQL first showed that Q4 converts `booked_at` to studio time *before* taking the date, so OBS-09 is expected **not** to
  affect the queries. The test proves it rather than assuming it.

### 7.2 Test design

| Test | Question | Checks |
|---|---|---|
| BQ-01 | Q1 occupancy | 20 rows = every February session incl. the unbooked fixture; **= CSV oracle**; % and spaces consistent on every row; Strength 8/8 100.0, Pilates 5/8 62.5, fixture 0/10 0.0; sum 91 = bookings in the DB (no fan-out); order. **Edge:** sessions at 01-31 23:59 and 03-01 00:00 excluded; 02-01 00:00 and 02-28 23:59 included; zero-booking session 0.0; cancelled booking not counted; studio-cancelled session listed and labelled; the 20 original rows unchanged |
| BQ-02 | Q2 trainers | **= CSV oracle**; ranking 44 / 27 / 20; total = Q1 total. **Edge:** trainer with no sessions listed at 0; full ranking |
| BQ-03 | Q3 stopped coming | **= CSV oracle**; base reasons. **Edge:** last class 01-28 23:59 listed; class at 01-29 00:00 not listed; only-cancelled → "only cancelled bookings"; never booked → listed; anonymised → not listed; 01-31 / 02-28 23:59 → not listed; exactly 3 edge members added. **Plus a member whose only booking is an ACTIVE booking for a future class (5 Mar)** |
| BQ-04 | Q4 Kwame | 10 rows, each booking once, 95 absent; **(CSV id, plan) = CSV + plan_changes oracle**; no incomplete rows; order. **Edge:** booked 02-09 23:30 for a class on 02-11 → plan **when booked** (PAY_AS_YOU_GO), not at class time; e-mail in other case; unknown member → 0 rows |
| BQ-05 | Q5 Yaa | MONTHLY [01-20, 02-14); **= plan_changes oracle**; 02-13 / 02-14 (change day) and Kwame 02-09 / 02-10; date before any plan → member returned, plan empty; unknown → 0 rows; other case → found; never > 1 row |
| BQ-06/07 | all | Each query identical in UTC+14 and UTC-11, on base and edge data |
| BQ-08 | all | Each query has its one-line `-- Qn:` note (runner) |

### 7.3 Predictions before execution

From the scratch dry run (PostgreSQL 16, not evidence). The dry run also caught three bugs in **my** test code, all fixed: an oracle
column-name mismatch, a variable-name clash, and a fixture name I had **guessed**. That expected value is now taken from
`db/seed/90_test_fixtures.sql`, not copied from the query output.

| Test | Predicted | Meaning |
|---|---|---|
| **BQ-03j** | **FAIL** | A member whose only booking is **active**, for a class on 5 March, is listed with reason **"only cancelled bookings"**. That is false. Q3's `CASE` reaches that branch whenever no booked class falls *before* 1 March, which also covers future classes |
| BQ-03k | REVIEW | Whether such a member should be listed at all. The window is by class date (AMB-06), so the query lists them. A member who has just booked next week's class has arguably not "stopped coming" |
| everything else | PASS | incl. all 10 time-zone comparisons (OBS-09 not affecting the queries) |

### 7.4 Results

| Run | Log | Environment |
|---|---|---|
| 1 · 2026-12-11 20:11 | `db/tests/results/system_activity5_2026-12-11_2011.txt` | PostgreSQL 18.7 (Windows), `java/data-access` @ `315818a` (= `main` @ `206541e` for schema, seed, SQL, Java), fresh `akoma_verify`, dropped afterwards |

**All 24 runner steps ran. The delivered `sql/business_queries.sql` runs unchanged with its defaults; all 5 statements were extracted;
65 result tables captured. Verdicts: 46 PASS · 1 FAIL · 1 REVIEW. Every prediction in §7.3 held.**

| Query | Result | What the evidence shows |
|---|---|---|
| Q1 occupancy | 10 / 10 PASS | **Identical to the answer computed from the raw CSV** (20 sessions, 0 missing / 0 extra). Strength 2025-02-07 = 8/8 100.0 (not 112.5); unbooked fixture 0/10 0.0. Sum 91 = bookings in the database, so no double counting. Edge: 1 Feb 00:00 and 28 Feb 23:59 included, 31 Jan 23:59 and 1 Mar 00:00 excluded; a cancelled booking is not counted; a studio-cancelled class is listed and labelled; the original 20 rows are unchanged |
| Q2 trainers | 4 / 4 PASS | = CSV oracle; 44 / 27 / 20; total 91 = Q1. A trainer with no classes is listed at 0 and ranked last |
| Q3 stopped coming | 9 PASS · **1 FAIL** · 1 REVIEW | = CSV oracle; window exact to the minute (28 Jan 23:59 listed, 29 Jan 00:00 not); never-booked, only-cancelled and anonymised cases correct. **DEF-03** (below) |
| Q4 Kwame | 6 / 6 PASS | (CSV id, plan) = **CSV + `plan_changes.csv` oracle**; 95 absent; each booking once. Edge: booked 9 Feb 23:30 for an 11 Feb class → **PAY_AS_YOU_GO** (plan when *made*, not at class time); e-mail case-insensitive; unknown member → 0 rows |
| Q5 plan on date | 6 / 6 PASS | Yaa 2025-02-01 MONTHLY = oracle; both change days resolve to the new plan; before the first plan → member shown with no plan; never more than one row |
| Client time zone | 10 / 10 PASS | All 5 queries return **identical** results in UTC+14 and UTC-11, on seed and edge data (23:30 and 23:59 boundaries). **OBS-09 does not affect the queries** |
| One-line notes | PASS | `-- Q1:` … `-- Q5:` present |

**Why this is stronger evidence than Phase 7:** Phase 7 compared results with hand-worked expectations. Here every base answer is
independently re-derived from the business's own CSV files and matches **exactly**. The edge data went through every trigger and
constraint (Phase 7 switched them off). Each query was also checked against 13 different runs, not one.

**BQ-03k (REVIEW, owner decision):** a member whose only booking is for a class next week is listed as "stopped coming", because
the window is by class date (AMB-06). Options: keep listing them, with a truthful label; or exclude anyone holding an active future
booking. That decision shapes the DEF-03 fix.

## 8. Java JDBC CRUD test results

### 8.1 Approach

- **Isolated, as the brief requires.** In Phase 8, the 48 tests ran against the real `akoma` (rolled back) and `DaoDemo` **committed**
  rows there. Here everything runs against a fresh `akoma_verify`. The runner sets `AKOMA_DB_URL` (derived from your own `.env`, with
  only the database name changed) and the three demo ids **as environment variables**, which the code already ranks above `.env`.
  `java/.env` is read, never changed, and the password is never printed.
- **The 48 Phase 8 tests are re-executed, not trusted.** The new tests live in their own package
  (`src/test/java/com/akoma/fitness/verification/JdbcVerificationTest.java`, 24 tests). No production code was changed.
- **Committed vs rolled back.** Phase 8 tests roll back on one connection, which cannot prove a change really reached PostgreSQL.
  J-C01, J-C02, J-U01 and J-E03 commit through `TransactionRunner` and **read back over a second connection**.
- **Tests of the tests.** J-P01 (no SQL built from input) has a negative control, J-P01b, which feeds the same scanner four unsafe
  snippets and requires it to report all four. A scanner that never reports anything can't pass.

### 8.2 Test design (Phase 9 additions)

| Test | Requirement | Case | Expected |
|---|---|---|---|
| J-C01 | VR-40 | Create member, **committed**, read on a second connection | identical record |
| J-C02 | VR-40, VR-44 | Create with blank name | `ConstraintViolationException` 23514, cause kept, **nothing committed** |
| J-C03 | VR-41 | Create session, unknown class type | 23503 |
| J-R01 / R02 | VR-43 | Seeded Kwame / seeded Strength session vs raw row read independently | every field equal; NULL FK → `null` (not 0); instant exact |
| J-R03 | VR-40, VR-41 | Unknown id, unknown / null e-mail, unknown session | `Optional.empty()` |
| J-U01 | VR-40 | Update, **committed**, second connection; e-mail typed `"  UPPER "` | stored normalised; id, status, created_at unchanged |
| J-U02 / U03 | VR-40 | Update nonexistent / never-saved member | `false` and nothing changed / `IllegalArgumentException` before SQL |
| J-D01 | VR-40 | "Delete" member (anonymise) who has a booking | personal data gone; row and booking kept |
| J-D02 | VR-40, VR-49 | Real `DELETE` through the app login | refused 42501 → plain `DataAccessException` |
| J-D03 | VR-41 | "Delete" session (cancel) with a booking | session cancelled, booking unchanged (no cascade) |
| J-E01 | VR-44 | SQLSTATE translation 23505 / AK004 / 08006 | Constraint / BusinessRule / DataAccess; state and cause kept |
| J-E02 | VR-44, OBS-14 | 40001 | **[REVIEW]** plain `DataAccessException`, no retry signal |
| J-E03 | VR-43, OBS-09 | Write with the JVM in UTC+14, read with the JVM in UTC-8 | same instant found |
| J-P01 / P01b | VR-42 | Source scan + negative control | no Statement; all SQL text from constants/literals; scanner catches 4/4 unsafe snippets |
| J-P02 | VR-42 | Name `Robert'); DROP TABLE akoma.member; --` | stored and read back literally, table intact |
| J-S01 / S02 | VR-45 | `toString`, missing-setting message, **failed login** | password never in any message (28P01 checked) |
| J-S03 | VR-46, OBS-03 | `.env.example` lists every key the code requires | **expected FAIL** |
| J-S04–S06 | VR-45 | (runner) `.env` ignored, never committed on any branch, no password value in tracked files | PASS |
| J-A01 | VR-30, DEF-02 | Java `cancel(session, <system id>)` as the app login | **expected FAIL** (DEF-02 through the Java API) |
| J-A02 | OBS-15 | Actor = desk, `createdByStaffId` = owner | **[REVIEW]** accepted; audit names the owner |
| J-A03 | VR-11, DEF-01 | Java `update(withTrainer(inactive))` | **expected FAIL** (DEF-01 through the Java API) |
| demo | VR-48 | `ConnectionCheck`, `DaoDemo` against `akoma_verify` | `RESULT: CONNECTION OK` / `RESULT: DEMO COMPLETED` |

### 8.3 Predictions before execution

Dry run on a scratch PostgreSQL 16 with Java 21 (not evidence; Maven Central was unreachable from the scratch workspace, so the
packaged JUnit 5.10 and pgJDBC 42.7.2 jars stood in for the project's versions): **48 / 48 Phase 8 tests PASS against `akoma_verify`;
Phase 9: 21 PASS, 3 FAIL (J-S03, J-A01, J-A03, all predicted); both demos OK.** The scratch run also caught two bugs in my new tests,
both fixed: an ambiguous generic call, and a committed test that could not be repeated on the same database.

**One finding was investigated before being recorded.** The first version of J-P01 flagged `DaoDemo.java: prepareStatement(sql)`.
On inspection, `sql` is a local variable built only from string literals with `?` placeholders. That is **safe, parameterised** SQL,
so it is not a defect. The rule was refined to accept literal-only locals and to **report** them as INFO. It remains a small
documentation inaccuracy: `java/README.md` §5.6 says *"All SQL is a `static final` constant"*.

### 8.4 Results

| Run | Log | Outcome |
|---|---|---|
| 1 · 2026-12-11 20:20 | `db/tests/results/system_activity6_2026-12-11_2020.txt` | **Tooling failure in my runner, no Java result recorded.** Build, seed C1–C11 and J-S04 (`.env` ignored), J-S05 (never committed), J-S06 (no password in tracked files) completed and PASSED. Then the runner changed into `java\` for Maven, and its *relative* log path resolved to `java\db\tests\results\…`, which does not exist. The first log write failed and the script stopped. Fix: log path made absolute. `akoma_verify` was left behind; the next run drops it first. Not a FAIL of any requirement |

| 2 · 2026-12-11 20:22 | `db/tests/results/system_activity6_2026-12-11_2022.txt` | **Executed.** PostgreSQL 18.7, Maven, pgJDBC **42.7.15**, JUnit (project versions), `java/data-access` @ `315818a`; fresh `akoma_verify` used via environment variables, dropped afterwards. Real `akoma` not opened |

**Summary: 72 tests · 69 PASS · 3 FAIL, the 3 predicted. Demo and connection check PASS. Every prediction in §8.3 held.**

| Part | Result | Evidence |
|---|---|---|
| Repository / credentials (runner) | 3 / 3 PASS | `.env` ignored by `.gitignore:14`; 0 commits ever touched it; no password value in any tracked file |
| Phase 8 tests, **re-run on an isolated database** | **48 / 48 PASS** | Member DAO 19, Session DAO 22, TransactionRunner 7. Phase 8 had run them only against the real `akoma` |
| Phase 9 tests | 21 PASS · 3 FAIL | per-test table in the log |
| `ConnectionCheck` | PASS | connected as `akoma_java` to `akoma_verify`; in `akoma_app_role`; **cannot DELETE**; |
| `DaoDemo` | PASS | full CRUD for one member and one session, 16 checks OK, audit trail; it committed **only into `akoma_verify`**, which was then dropped |

**What the Phase 9 tests proved (beyond Phase 8)**

- **Changes really reach PostgreSQL.** A member created and then updated through `TransactionRunner` was read back, identical, on a
  **second connection** (J-C01, J-U01). A failed create left **nothing** committed (J-C02).
- **Mapping is faithful.** Seeded Kwame and the seeded Strength session match their raw rows field by field. A NULL canceller maps to
  `null`, not 0 (J-R01, J-R02). A session written with the JVM in UTC+14 is found at the same instant from a JVM in UTC-8 (J-E03),
  so the Java side of OBS-09 is safe.
- **"Delete" preserves history.** Anonymising a member keeps the row and its booking; cancelling a session keeps its booking; a real
  `DELETE` through the app login is refused (42501) and surfaces as a plain `DataAccessException` (J-D01–D03).
- **Parameterised SQL only, with a test that can fail.** All 20 source files were scanned: every SQL text sent to the driver is built
  from constants or literals, and there is no `Statement`. The negative control (J-P01b) proves the scanner catches 4 of 4 unsafe
  patterns, so the clean result is meaningful. A `DROP TABLE` payload was stored as plain text (J-P02).
- **No password leaks**, even in the error from a failed login (J-S02: SQLSTATE 28P01, attempted password in no message or cause).

**The 3 failures**

| Test | What happened | Recorded as |
|---|---|---|
| J-S03 | `.env.example` lacks `AKOMA_DB_URL`, `AKOMA_DB_USER`, `AKOMA_DB_PASSWORD` | **DEF-04** (new) |
| J-A01 | Through the Java API, `cancel(session, <Legacy import id>)` was accepted; the audit names "Legacy import" | **DEF-02** – now reproduced through the application's own API, not only raw SQL |
| J-A03 | Through the Java API, `update(session.withTrainer(<inactive>))` was accepted | **DEF-01** – reproduced through the application's own API |

**[REVIEW] / [INFO] rows:** J-E02, 40001 has no retry signal (OBS-14). J-A02, actor = front desk but `createdByStaffId` = owner is
accepted, and the audit names the owner (OBS-15, now seen through Java). J-P01 INFO: `DaoDemo` uses a literal-only local SQL variable
(OBS-18).

**Not covered here (by design):** resource-leak measurement (Activity 7); the real `akoma` schema vs a fresh build (Activity 8).

## 8A. Resource management (Activity 7)

### 8A.1 Code inspection – who creates and who closes each resource

| Resource | Created in | Closed by | Ownership rule |
|---|---|---|---|
| `Connection` | `ConnectionFactory.open()` (`DriverManager.getConnection`) | the **caller**: `TransactionRunner.inTransaction` (try-with-resources); `ConnectionCheck.main` (try-with-resources) | only one class creates connections; the creator's caller owns and closes them |
| transaction (autocommit off, commit / rollback) | `TransactionRunner` | `TransactionRunner`: commit on success; rollback on `SQLException`, `RuntimeException` **and** `Error`; a rollback failure is added as a *suppressed* exception, so the original is never lost | DAOs never commit, roll back or close |
| `PreparedStatement` | `JdbcSupport.queryOne / queryList / update`; `TransactionRunner.setActor`; `DaoDemo.printAuditTrail`; `ConnectionCheck` | try-with-resources at the same site | closed where opened |
| `ResultSet` | `JdbcSupport.queryOne / queryList`; `DaoDemo`; `ConnectionCheck` | try-with-resources nested in the statement's | closed where opened, before the statement |

Inspection alone is not proof (the brief says so), so every row above is also **measured** below.

### 8A.2 Test design (`ResourceManagementTest`, 11 tests, + 7 Phase 8 `TransactionRunner` tests re-run)

| Test | How it is measured | Expected |
|---|---|---|
| R-J01 / R-J02 | The DAO gets a **counting proxy** around the real `Connection`; every `PreparedStatement` / `ResultSet` it creates is proxied too. All 11 DAO methods (both DAOs) on their success paths | opened = closed for statements and result sets; **0** `close()`, `commit()`, `rollback()`, `setAutoCommit()` calls on the borrowed connection |
| R-J03 | Same, on failure **during execution**: 23505, 23503, 23514, AK003 | still balanced |
| R-J04 | Same, on failure **inside the row mapper** (proxy returns a corrupt `status`) | still balanced; the result set really existed |
| R-J05 | 1,000 iterations on one connection (2,500 statements) | 2,500 / 2,500 closed; server-side prepared statements **identical** after call 500 and call 1,000, and bounded by the number of distinct SQL texts |
| R-D01 | 150 `TransactionRunner` transactions: success; SQL error in work; DAO constraint error; caller `RuntimeException`; `Error`; unknown actor (fails before work). An **observer** connection with a different application name counts sessions in `pg_stat_activity` | application sessions after = before; no extra session **idle in transaction** |
| R-D02 | A transaction takes a session row lock, then fails. A second connection with `lock_timeout = 2s` updates the same row | no lock timeout (the lock was released); the failed change is not visible |
| R-D03 | **[REVIEW] OBS-17.** Another connection holds the session row lock; a Java capacity change is started | records that it is still blocked after 3 s (no timeout configured) and completes once the lock is released, with its connection then closed |
| R-S01 / R-S01b | Executable inspection: every resource-creating call in `src/main` must be a try-with-resources resource (except `ConnectionFactory.open`, which hands ownership on), **plus a negative control** that must flag three leaky snippets and pass a safe one | 0 problems / control catches 3 of 3 |
| R-S02 | DAO package never calls `close` / `commit` / `rollback` / `setAutoCommit` on its connection | 0 |
| R-X01 / X02 | (runner) after the JVM has exited | 0 application sessions, 0 locks |

### 8A.3 Do the tests detect a leak? (mutation check, scratch only)

On my scratch copy only (nothing on your machine was changed), the production code was broken on purpose and the tests re-run:

| Mutant | Caught by |
|---|---|
| `JdbcSupport.queryOne` no longer closes its `ResultSet` | **R-J01, R-J02, R-J04, R-J05** (4 tests failed) |
| `TransactionRunner` no longer closes its `Connection` | **R-D01** ("application sessions before 6, after 25"), **R-D03**, and Phase 8 **T03, T04** |

So a clean result on the real code is meaningful: these tests fail when resources leak. (The static scan R-S01 reads the real source
tree, so it was not expected to see the mutated copy.) The negative control R-S01b also caught a bug in **my** scanner before
execution: a resource call on the last line of a file without a trailing newline crashed it. Fixed.

### 8A.4 Predictions before execution

Scratch dry run (PostgreSQL 16, Java 21, JUnit 5.10, pgJDBC 42.7.2; not evidence): **18 / 18 PASS**, twice in a row.
Observed values: every DAO operation 1/1 statements and 0–1/0–1 result sets; 1,000 iterations → 2,500/2,500 statements,
2,000/2,000 result sets, **2** server-side prepared statements after call 500 and after call 1,000; 150 transactions → application
sessions 1 before and 1 after (the 1 is the test's own open connection); R-D03 still blocked after 3 s with 1 backend waiting on a lock.

### 8A.5 Results

| Run | Log | Environment |
|---|---|---|
| 1 · 2026-12-11 20:32 | `db/tests/results/system_activity7_2026-12-11_2032.txt` | PostgreSQL 18.7, Maven, pgJDBC 42.7.15, `java/data-access` @ `315818a`, fresh `akoma_verify` via environment variables, dropped afterwards |

**18 / 18 PASS (7 Phase 8 `TransactionRunner` + 11 Phase 9). Both post-JVM server checks PASS. Every value matched the prediction in §8A.4.**

| Evidence | Measured |
|---|---|
| Every DAO method, success path (11 methods) | each **1/1** statements opened/closed, result sets 1/1 (queries) or 0/0 (updates); **0** `close` / `commit` / `rollback` / `setAutoCommit` on the borrowed connection |
| Failure during execution (23505, 23503, 23514, AK003) | each **1/1** statements, nothing left open |
| Failure inside the row mapper (`IllegalArgumentException`) | **1/1** statements, **1/1** result sets |
| 1,000 iterations on one connection | **2,500/2,500** statements, **2,000/2,000** result sets; server-side prepared statements **2 after call 500, 2 after call 1,000** (no growth) |
| 150 `TransactionRunner` transactions, 6 outcomes | 25 successful, 125 failed as intended; application sessions **1 before, 1 after** (the 1 is the test's own connection); idle in transaction: only that one |
| Failed transaction holding a row lock | second connection updated the row under `lock_timeout = 2s` with no wait; the failed change was not visible |
| After the JVM exited (runner) | application sessions **0**, locks **0** |
| **[REVIEW] R-D03 (OBS-17)** | a capacity change blocked by another transaction's lock was **still waiting after 3 s** (1 backend in `wait_event_type = Lock`); it completed as soon as the lock was released, and its connection was then closed |

**Conclusion for VR-47:** resources are closed on every path that was exercised, ownership is exactly as designed (DAOs borrow, never
manage), and the evidence is meaningful because the same tests fail when a leak is introduced (§8A.3). One limitation is
recorded, not a leak: **no timeouts** (OBS-17). A blocked call waits forever rather than failing after a known time.

## 9. Integration test results

### 9.1 What integration testing proves that isolated tests do not

The isolated tests (Activities 2–7) prove that each part works on its own: a constraint refuses a bad row, a DAO maps a row, a
transaction closes its connection. They cannot prove the parts work **together, as deployed**:

- the application's own login, through its own `TransactionRunner`, actually reaches the database rules, and those rules surface as
  the **right Java exception** (a full class as `BusinessRuleException AK001`, not a crash or a silent success);
- what one connection commits is exactly what another connection then sees;
- concurrency still holds when the competitors are **Java threads** going through the whole stack (Activity 3 raced psql sessions);
- the least-privilege login really cannot reach the health notes, from the code the studio will run;
- the database that was actually built (the real `akoma`, with hand-applied `dev_changes`) is the one the scripts describe.

### 9.2 Test design

| Test | Requirement | Path | Expected |
|---|---|---|---|
| I-01 | VR-49, FR-12 | Java creates member + session (capacity 2), books twice, a third booking | `BusinessRuleException`, SQLSTATE AK001, message "full"; another connection sees 2/2 |
| I-02 | VR-49, NFR-04 | **8 Java threads**, released by one latch, book the last 2 places; each holds its transaction 0.3 s | exactly 2 `booked`, 6 `AK001`; final 3/3 |
| I-03 | VR-31 | Virtual class created in Java (capacity 40), read back, made inconsistent (in person + join link), then converted properly | read-back equal; inconsistent change refused 23514; conversion stored with link cleared |
| I-04 | VR-32 | Java app login reads `member_note` | `DataAccessException` 42501 |
| I-05 | VR-49, AUD-08 | Java writes **without** `TransactionRunner` (no actor) | `BusinessRuleException` AK008; nothing saved |
| I-06 | VR-43 | Unicode + hostile text through Java and back | identical |
| E-D01 | VR-01 | **Real `akoma` vs fresh build**: 259-line schema fingerprint of each (read-only), compared line by line | identical, or each difference listed for review |

**E-D01 checked before use:** two fresh builds give identical fingerprints, and in a negative control, disabling one trigger
(`trg_booking_rules`) changed exactly one line (`enabled=O` → `enabled=D`). So the comparison is sensitive to the kind of drift that
matters.

### 9.3 Predictions before execution

Scratch dry run (PostgreSQL 16, Java 21; not evidence): **I-01…I-06 6/6 PASS, twice.** I-02 outcomes:
`[AK001, booked, AK001, AK001, AK001, AK001, booked, AK001]` → 3/3. E-D01 cannot be predicted: it depends on your real database.
Any difference will be listed line by line for review, not judged automatically.

### 9.4 Results – run 1 (2026-12-11 20:40, PostgreSQL 18.7, commit `315818a`, branch `java/data-access`)

Log: `db/tests/results/system_activity8_2026-12-11_2040.txt`, plus the two fingerprint files with the same timestamp (kept).

| Test | Result | Evidence (actual) |
|---|---|---|
| I-01 | **PASS** | Third booking refused as `BusinessRuleException` AK001; another connection saw 2 of 2 |
| I-02 | **PASS** | `[booked, AK001, AK001, booked, AK001, AK001, AK001, AK001]`; final active bookings 3 of 3 (a different winner order than in the dry run, same outcome) |
| I-03 | **PASS** | Virtual session stored and read back (link, capacity 40); in-person + link refused 23514; conversion stored with link cleared |
| I-04 | **PASS** | App login reading `member_note` → `DataAccessException` 42501 |
| I-05 | **PASS** | Write without `TransactionRunner` → `BusinessRuleException` AK008; member not found afterwards |
| I-06 | **PASS** | Unicode + `'; --` name identical after the round trip |
| R-X01 / R-X02 | **PASS** | 0 application sessions, 0 locks after the JVM exited |
| E-D01 | **FAIL as reported → test fault (TD-01), not drift** | 315 fingerprint lines each; 314 – 2 = 312 identical; **all 28 differences are the bodies of 14 functions** (`only in akoma` / `only in fresh build` pairs). Columns, constraints, indexes, triggers (incl. enabled state), grants, settings: identical |

**Investigation of E-D01 (Investigate → Diagnose).** All 14 functions with more than one line differed. The 2 one-line functions
(`current_actor_staff_id`, `current_actor_member_id`) matched. A pattern like that points to line endings, not to code changes. To check it, I
extracted each of the 16 function bodies from the committed `db/schema` files and hashed them two ways:

- body **as it is in your working tree (CRLF)** → equals the **fresh build** hash, for 16 / 16 functions;
- body **with CRLF turned into LF** → equals the **real `akoma`** hash, for 16 / 16 functions.

`git ls-files --eol` shows the files stored as LF in git and checked out as CRLF on Windows (`i/lf w/crlf`). So the real `akoma` was built
from the same code with LF line endings (earlier checkout or a different tool), and the fresh build from the CRLF working copy. PostgreSQL
keeps a function body byte-for-byte, so a line-ending difference changes the hash but not the behaviour. **Conclusion: no schema
drift; the code in `akoma` is the committed code.** The test was too strict (TD-01).

**Retest required.** This analysis explains the difference. It is not a passing run. E-D01 stays unresolved until it is re-run with
the corrected fingerprint.

### 9.5 Results – run 2 (2026-12-11 20:43, same commit, TD-01 and TD-02 corrected)

Log: `db/tests/results/system_activity8_2026-12-11_2043.txt` (+ fingerprints `…_2043.txt`). **12 / 12 steps PASS.**

| Test | Result | Evidence (actual) |
|---|---|---|
| E-D01 | **PASS** | 315 lines each, **0 differences**: the real `akoma` has exactly the columns, constraints, indexes, triggers (all enabled), function code and grants that `db/schema` builds. The fingerprint still separates a real code change (TD-01 retest) |
| I-01…I-06 | **PASS** (6 / 6, second time) | I-02 outcomes `[AK001, booked, booked, AK001, AK001, AK001, AK001, AK001]` → 3 of 3. A third winner order across three runs, the same safe outcome each time |
| R-X01 / R-X02 | **PASS** | 0 sessions, 0 locks left |

## 10. Edge-case test results

### 10.1 Every edge case in the Phase 9 brief, and where it is tested

| Edge case (brief §10) | Meaningful because | Test(s) | Status |
|---|---|---|---|
| Class with zero bookings | BQ1 must still list it | BQ-01a/d (fixture 0/10 0.0 %), BQ-01i (P9Q 1 Feb 0/4), DB-06 / Q1 LEFT JOIN | PASS |
| Class at full capacity | the "must never happen" rule | CAP-01e/02a/02c/03g, CC-1…CC-6, I-01, I-02, BQ-01d (Strength 8/8) | PASS |
| Member who has never booked | BQ3 must list them | BQ-03b (fixture), BQ-03f | PASS |
| Last booking outside the reporting window | BQ3 boundary | BQ-03c (28 Jan 23:59 listed), BQ-03d (29 Jan 00:00 not listed) | PASS |
| Member with several membership periods | BQ4 / BQ5 history | HIS-01, HIS-02a–g, BQ-04b (Kwame), BQ-05c (Yaa, Kwame) | PASS |
| Cancelled booking | not counted, still in history | CAP-03/04, CC-6, HIS-04, BQ-01i, BQ-03e | PASS |
| Nonexistent member or session | must not crash | J-R03, J-U02, BQ-04f, BQ-05e, S04/S08/S10, M05/M10/M12 | PASS |
| Invalid foreign-key references | integrity | DB-04c–p (14 relationships), J-C03, K06/K24/K30 | PASS |
| Duplicate identifiers | integrity | DB-03b/e, DB-07a–j, K03/K05/K08/K14/K28/K32 | PASS |
| Empty or optional values | NULL vs '' | DB-06 (every NOT NULL column), **E-01…E-04** (new), J-R02 (NULL FK → null) | PASS (pending run of E-01…E-04) |
| Historical date boundaries | change days, half-open ranges | HIS-02d/f, HIS-06b–h, BQ-01h, BQ-05c, DB-09d–f | PASS |
| *Added:* Unicode / very long text | real names, robustness | **E-05, E-06, I-06** | pending |
| *Added:* caller-supplied cancellation time | dispute evidence (OBS-16) | **E-07, E-08** | pending (REVIEW) |
| *Added:* client time zones | report correctness (OBS-09) | BQ-06/07, J-E03 | PASS |

### 10.2 New edge tests (Activity 8)

| Test | Case | Expected |
|---|---|---|
| N-01…N-10 | Notes: own schema; app role cannot read or write (42501); notes role writes and reads; nobody can edit (42501 for the notes role, AK006 even for the owner); a correction is a superseding note; retention cannot delete only the old note (23503) but can delete a whole chain; no note audit row holds content | all PASS |
| E-01…E-04 | `''` as phone, e-mail, class description refused; NULL phone accepted | PASS |
| E-05 | `Ámà Dàrkó-Ɔwusu 👍 (测试)` round trip | PASS |
| E-06 | 10,000-character name | **REVIEW**: accepted, no length limit is modelled |
| E-07 / E-08 | Cancellation with a back-dated / future `cancelled_at` | **REVIEW (OBS-16)**: accepted; the audit row shows the real time |

### 10.3 Results – run 1 (2026-12-11 20:40)

**Not executed.** The step stopped on line 15: `\ir _harness.sql: No such file or directory` (psql exit code 3). No N- or E- test ran,
so none is PASS or FAIL. Cause: test fault TD-02 (§11). The first Java tests (I-01…I-06) are not affected.

Dry run of the corrected script (scratch PostgreSQL 16, **not evidence**): N-01…N-10 and E-01…E-05 PASS, E-06/E-07/E-08 REVIEW,
0 FAIL. That is the prediction for the retest.

### 10.4 Results – run 2 (2026-12-11 20:43): 15 PASS · 0 FAIL · 3 REVIEW (as predicted)

| Test | Result | Actual |
|---|---|---|
| N-01…N-10 | **PASS** | as §10.2; N-10 checked 7 note audit rows, none holds content |
| E-01…E-04 | **PASS** | `''` refused 23514 by the named checks; NULL phone accepted |
| E-05 | **PASS** | Stored and read back equal, 22 characters. *Display note:* the log shows the letter Ɔ as `╞å` because the Windows console printed UTF-8 in another code page. The comparison happened inside the database (`true`), so this is a display issue only |
| E-06 | **REVIEW** | 10,000-character name accepted. Decision: add a sensible limit (e.g. `char_length(full_name) <= 200`) or accept as designed |
| E-07 | **REVIEW** (OBS-16) | Back-dated `cancelled_at` accepted, 1.0 s before the real cancellation. The audit row still shows the real time, so the true time is recoverable, but `booking` itself can be wrong |
| E-08 | **REVIEW** (OBS-16) | Cancellation dated tomorrow accepted |

## 11. Defects and corrections

Observations OBS-01 to OBS-13 become defects only when a test confirms them.

### 11.0 Activity 9 – decisions, corrections and retest plan

**Owner decisions (2026-12-11)**, taken before any code was changed:

| Item | Decision |
|---|---|
| DEF-02 / OBS-15 | Refuse the system identity (except administrators) and inactive staff on every actor column. A mismatch between two **active** real staff (HIS-10n/o) stays allowed by design |
| DEF-03 / BQ-03k | A member who has booked a later class has not stopped coming, so is **excluded** from Q3 |
| DEF-01 | A scheduled session needs an active trainer. A trainer with future scheduled sessions **cannot be deactivated** until those are reassigned or cancelled |
| OBS-16 / E-07, E-08 | The **database stamps** `booking.cancelled_at`. Only the legacy import keeps a historical time |
| Still open (not decided) | DB-10d (3-decimal price rounded) and E-06 (no name length limit). They stay **NEEDS REVIEW** |

**New defect found while building the retests – DEF-05 (Medium–High).** In the negative control (§11.0.3), retest R16-e showed that, on the
**old** schema, a booking could be cancelled **after its class had started**: the cancellation-window check compared the caller's
`cancelled_at` with the start time, so back-dating it was enough. A member could avoid a late-cancellation or no-show charge, which is
exactly the kind of dispute the brief cares about. OBS-16 had been logged as REVIEW only, so this is more serious than first assessed.
The same correction (the database stamps the time) closes it.

#### 11.0.1 Corrections (implemented in the build scripts + one change script for the existing database)

| Defect | Change | Files |
|---|---|---|
| DEF-01 | New `trg_class_session_trainer_available` (INSERT, or UPDATE OF trainer_id, of a scheduled session → AK010 unless trainer **and** staff row active; legacy import exempt; missing trainer still left to the FK). New `trg_trainer_deactivation_guard` on `trainer` and `staff` (`is_active` true→false with future scheduled sessions → AK010, lists the sessions) | `db/schema/16_history_rules.sql` |
| DEF-02 | New `trg_actor_accountable` (SECURITY INVOKER, BEFORE) on booking, class_session, plan_price, membership_period, member_note. It checks the same actor columns `trg_audit` trusts. System identity → AK008 unless the caller is `akoma_admin`; inactive staff → AK008. It is not inside `trg_audit` because that function is SECURITY DEFINER, where `current_user` is always its owner | `db/schema/17_audit.sql` |
| DEF-05 / OBS-16 | `trg_booking_rules`: on booked→cancelled, `cancelled_at := now()` unless the canceller is the legacy import. A non-legacy INSERT of an already-cancelled booking → AK003 (it was a second route to a chosen time). Other invalid statuses are still left to `ck_booking_status` | `db/schema/13_booking_rules.sql` |
| DEF-03 | Q3 anti-join has no upper bound on the class date, only `booked_at` before the reference end. "never booked" is now **as of** the reference date | `sql/business_queries.sql` |
| DEF-04 | `AKOMA_DB_URL`, `AKOMA_DB_USER`, `AKOMA_DB_PASSWORD=<set-locally-never-commit>` added (the `<` keeps J-S06's no-password rule satisfied) | `java/.env.example` |
| (doc) | Javadoc AK001–AK010 | `SqlErrorTranslator.java` |
| Existing database | `db/dev_changes/003_verification_defect_fixes.sql`, **generated** from the three schema scripts (identical function bodies), one transaction, refuses a second run. **Not yet applied to `akoma`** – needs your approval | new file |

#### 11.0.2 Test changes, and why each one is legitimate

A test expectation is changed only where the **requirement** changed by an owner decision, never to make a failing test pass. Each change
is commented in the file.

| Test | Change | Reason |
|---|---|---|
| Phase 6 S6 | trigger count 24 → 32 | 8 new triggers (3 DEF-01, 5 DEF-02) |
| Phase 6 PV5 | expects AK008 instead of AK002 | The app can no longer name the system identity at all, so it is refused earlier. Still refused |
| DB-08ac | probe goes through the legacy-import path | A non-legacy insert of a cancelled booking now stops at AK003 (retested as R16-c). The constraint it tests is only reachable through the legacy path |
| HIS-10n, HIS-10o | REVIEW → PASS/FAIL with expected "accepted, audit names the manager" | OBS-15 decision |
| BQ-03k | REVIEW → expected "not listed" | DEF-03 decision |
| BQ-03i, new BQ-03l | new edge member `q3_late` (booked 2 Mar for 5 Mar): excluded from BQ-03i's list, must be "never booked" | Covers the as-of label of DEF-03 |
| E-07, E-08 | REVIEW → expected "stamped" | OBS-16 decision |
| J-A01, J-A03, J-S03 | "expected FAIL" removed; J-A01/J-A03 now assert `BusinessRuleException` **and** the exact SQLSTATE (AK008 / AK010), not just "some error" | Retests must prove the specific rule |
| New `09_defect_retests.sql` | 34 checks: R01-a…n (DEF-01), R02-a…l (DEF-02, every actor column, both roles), R16-a…f (DEF-05/OBS-16), each refusal with a control | Full defect scope |

#### 11.0.3 Scratch evidence before your run (PostgreSQL 16, Java 21 – **not evidence**, prediction only)

- **Negative control:** `09_defect_retests.sql` against the **old** schema – all 20 defect probes FAIL, all 14 controls PASS. Against the
  fixed schema – 34 / 34 PASS. So every retest can detect its defect.
- **Change script:** old schema + seed + `003` → fingerprint identical to a fresh corrected build (13 differing lines before, 0 after).
  A second run is refused. 34 / 34 retests PASS on the migrated database.
- **Regression:** Activity 2 163 PASS (4 DB-05 rows differ only because PG16 says 23503 where PG18 says 23001, known), 2 INFO, 1 REVIEW
  (DB-10d) · Activity 3 Part A 32 / 32 · Activity 4 74 / 74 · Activity 5 49 / 49 · Activity 8 notes/edges 17 PASS + 1 REVIEW (E-06) ·
  Phase 6 catalogue, keys, booking rules, history/privileges all PASS · Java: 89 / 89 tests.
- Not runnable on scratch: Activity 3 Part B (PowerShell racers), Phase 6 two-connection race, Maven build. These are covered by your run.

#### 11.0.4 Predictions for `run_activity9.ps1` (PostgreSQL 18)

Part A retests 34 / 34 PASS · Part B: B-1 differs, B-3 0 differences, B-4 refused, B-5 34 / 34 · Part C: every suite PASS **except
Activity 8**, whose E-D01 must FAIL. The real `akoma` does not have the fixes yet, and E-D01 should list exactly the 4 functions and
8 triggers involved. That FAIL is the evidence that the change script is still needed. After `003` is applied to `akoma` (with your
approval), a re-run of Activity 8 must show E-D01 PASS.

#### 11.0.5 Results – Activity 9 run 1 (2026-12-11 21:00–21:03, PostgreSQL 18.7, commit `315818a` + working-tree fixes)

Log: `db/tests/results/system_activity9_2026-12-11_2100.txt` (lines 1–832) **and** `phase9_activity9_2026-12-11_2100.txt` (the last
41 lines). Each suite also wrote its own log.

**Evidence-integrity note (kept, not hidden).** At **21:03:22, during the run**, all Phase 9 scripts were moved from `db/tests/phase9/` to
`db/tests/system/`, and logs and this report were renamed to the `system_` naming. The effects:
- The runner's log was renamed while it was still writing, so its tail went to a new file under the old name. Activity 7's log was split
  the same way (`system_activity7_2026-12-11_2103.txt` header + `phase9_activity7_2026-12-11_2103.txt` body).
- Activity 8 could not start, because its script path no longer existed (exit −196608): **BLOCKED, not failed**.

Everything that did run used complete scripts, since each suite reads its script at start. No test result is affected except Activity 8.
Lesson for the remaining runs: no file moves while a run is in progress.

| Part | Step | Result | Evidence |
|---|---|---|---|
| A | R01 / R02 / R16 retests, fresh corrected build | **PASS 34 / 34** | No FAIL rows |
| B | B-1 pre-fix build (git HEAD) differs from corrected | **PASS** | the rehearsal is meaningful |
| B | B-2 apply `003_phase9_defect_fixes.sql` | **PASS** | one transaction |
| B | B-3 migrated = fresh corrected build | **PASS** | 326 / 326 fingerprint lines, **0 differences** |
| B | B-4 second run refused, schema unchanged | **PASS** | "already been applied", exit 3 |
| B | B-5 retests on the migrated database | **PASS 34 / 34** | |
| C | Activity 2 | **PASS** (9 steps) | 167 PASS, 1 REVIEW (DB-10d), 2 INFO. **DB-11b refused AK010**, DB-08u / DB-08ac PASS |
| C | Activity 3 | **PASS** (15 steps) | Part A 32 / 32; Part B 29 PASS, 2 INFO (concurrency still safe with the new triggers) |
| C | Activity 4 | **PASS** (74 / 74) | **HIS-10m AK008**, HIS-10m2 control accepted, **HIS-10p AK008**, HIS-10n/o PASS (decision) |
| C | Activity 5 | **PASS** (49 / 49) | **BQ-03j not listed, BQ-03k not listed, BQ-03l "never booked"**, BQ-03i exact list; CSV-oracle comparisons unchanged |
| C | Activity 6 | **PASS** (13 steps) | Java 89 / 89: **J-A01 AK008, J-A03 AK010, J-S03 PASS**; J-S04…S06 PASS |
| C | Activity 7 | **PASS** (10 steps) | 18 / 18; 0 sessions, 0 locks left |
| C | Activity 8 | **BLOCKED** | script moved mid-run – rerun pending |
| C | Phase 6 suite | **14 PASS, 1 FAIL (pre-existing, not a regression)** | All akoma_verify steps PASS (S6 = 32 triggers, PV5 AK008, the two-connection race: B waited 6.5 s then AK001). **A1** on the real `akoma`: `members 13, sessions 22` where `12, 21` is hard-coded (OBS-20) |

**Defect status after run 1:** DEF-01, DEF-02, DEF-03, DEF-04, DEF-05 – **retest PASS** on fresh builds. The real `akoma` does not
have DEF-01/02/05 yet: `003` has to be applied (with your approval), then Activity 8 re-run. E-D01 there must show 0 differences, and
E-07/E-08 must show "stamped".

#### 11.0.6 Activity 8 re-run after Activity 9 (2026-12-11 21:08, `system_activity8_2026-12-11_2108.txt`)

| Test | Result | Evidence |
|---|---|---|
| E-D01 real `akoma` = corrected build | **FAIL – the expected "before" state** | 13 differences, exactly the predicted ones: `akoma` lacks `trg_actor_accountable`, `trg_class_session_trainer_available`, `trg_trainer_deactivation_guard` and their 8 triggers, and still has the old `trg_booking_rules` body. **`003_phase9_defect_fixes.sql` has not been applied to `akoma`** (it is one transaction, so `akoma` is unchanged, not half-changed). The first backup command had failed (`pg_dump` not on PATH); corrected full-path commands were given |
| N-01…N-10, E-01…E-05 | **PASS** | as before |
| E-07, E-08 | **PASS** (were REVIEW) | "stamped: stored cancelled_at = transaction time" – DEF-05 / OBS-16 retest on PostgreSQL 18 |
| E-06 | REVIEW | still undecided (no length limit) |
| I-01…I-06 | **PASS** 6 / 6 | I-02 `[AK001, booked, AK001, AK001, booked, AK001, AK001, AK001]` → 3 / 3 |
| R-X01 / R-X02 | **PASS** | 0 sessions, 0 locks |

**Open action (owner):** apply `db/dev_changes/003_verification_defect_fixes.sql` (renamed from `003_phase9_defect_fixes.sql` at about 21:13) to `akoma` (backup first), then re-run Activity 8. E-D01
must show 0 differences. Until then, **the fixes are verified on fresh and migrated test databases, not live in `akoma`.**

#### 11.0.7 Activity 8 re-run 23:34 (`system_activity8_2026-12-11_2334.txt`, commit `063f42b`)

Same result as 21:08: E-D01 **FAIL with the same 13 differences** (the fixes are not in `akoma`). N/E 17 PASS + E-06 REVIEW, E-07/E-08 PASS,
Java 6 / 6, R-X01/02 PASS. This contradicts the 21:14 report that `003` was applied, and the log is the evidence: A-1 stays open.

#### 11.0.8 Change script applied to the real `akoma` (2026-12-11 ~23:37, output pasted by the owner)

- Pre-check on `akoma`: the 4 new trigger names → `0` (confirms 23:34: not applied before).
- `psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f db/dev_changes/003_verification_defect_fixes.sql` →
  `BEGIN · DO · CREATE FUNCTION ×4 · CREATE TRIGGER ×8 · COMMENT ×4 · COMMIT`. This matches rehearsal B-2 exactly, with no error.
- Backup `akoma_before_003.dump`: not confirmed in the conversation.
- **Pending:** an Activity 8 re-run must show E-D01 with 0 differences. Only then does A-1 count as verified.

#### 11.0.9 Activity 8 re-run 23:38 – A-1 verified (`system_activity8_2026-12-11_2338.txt`)

**12 / 12 steps PASS.** **E-D01 PASS: fresh build 326, `akoma` 326, 0 differences.** The real database now has exactly the corrected
schema: DEF-01, DEF-02 and DEF-05 are live. N/E 17 PASS + E-06 REVIEW (undecided), E-07/E-08 PASS, Java I-01…I-06 6 / 6 (I-02
`[AK001, AK001, AK001, AK001, AK001, booked, booked, AK001]` → 3 / 3), R-X01/02 PASS.

### OBS-20 (new, Low) – Phase 6 check A1 has hard-coded row counts for the real database

`db/tests/verify/90_akoma_readonly.sql` expects `members 12, sessions 21`. The real `akoma` has 13 and 22 since 19:18. That is the Phase 8
`DaoDemo` committed walkthrough (member 633, anonymised; session 2141, cancelled – `java/evidence/db_state.txt`). It was intentional, and
history is never deleted, so it is correct data. Because A1 raises an exception, **A2–A4 (capacity, audit completeness, privacy) on the
real database were not executed** in this run. Suggested correction (not implemented; your call): make A1 check "at least" the seed counts,
or compare with the seed plus rows created after the seed, so A2–A4 always run.

**Test-tooling faults (TD-…)** are faults in the verification scripts, not in the application. They are listed so that a
FAIL in a log is never left unexplained, and they do not count against the product.

### TD-02 – Activity 8 notes/edge script could not find the shared test harness

| Field | Value |
|---|---|
| Test ID | N-01…N-10, E-01…E-08 (Activity 8, run 1) |
| Expected | Script loads `_harness.sql` and runs 18 checks |
| Actual | `psql:db/tests/phase9/08_notes_and_edges.sql:15: error: db/tests/phase9/_harness.sql: No such file or directory`, exit code 3 |
| Diagnosis | At 20:29, the Activity 2–6 scripts (including `_harness.sql` and `_report.sql`) were moved into `db/tests/system/` and their logs renamed `system_activity*`. I wrote the Activity 8 script after that and still referred to the old folder. I did not check the repository layout before copying the file |
| Correction (implemented) | `\ir ../system/_harness.sql` and `\ir ../system/_report.sql`. Verified on scratch: harness loads, 15 PASS, 3 REVIEW |
| Retest | **CLOSED** – Activity 8 run 2 (`system_activity8_2026-12-11_2043.txt`): step ran, 15 PASS, 3 REVIEW, 0 FAIL |

### TD-01 – Schema fingerprint treated line endings as code changes (E-D01 false positive)

| Field | Value |
|---|---|
| Test ID | E-D01 (Activity 8, run 1) |
| Expected | Real `akoma` and fresh build give identical fingerprints when the schema code is the same |
| Actual | 28 different lines, all `body_md5` of multi-line functions |
| Diagnosis | See §9.4: the bodies differ only by CRLF vs LF, proven for all 16 functions. `md5(prosrc)` hashes raw bytes. My negative control (disabling a trigger) proved the test **catches** real changes. It did not prove the test **ignores** harmless ones, so the false-positive side was never checked |
| Correction (implemented) | `md5(replace(prosrc, E'\r\n', E'\n'))`. Checked: CRLF and LF text now hash equal, and a one-character code change still hashes different |
| Retest | **CLOSED** – Activity 8 run 2: 0 differences (315 / 315 lines) |

### OBS-19 (new, Low) – Function bodies carry the line endings of whoever built the database

`.gitattributes` does not set an `eol` for `*.sql`, so with Windows `core.autocrlf` a build from a Windows checkout stores CRLF in every
function body, and a build from elsewhere stores LF. Behaviour is the same. But any tool that compares source with the database (as
E-D01 did) will report differences that are not real. Suggested correction (optional): `*.sql text eol=lf` in `.gitattributes`.

### DEF-04 – `java/.env.example` omits the database settings the code requires

| Field | Value |
|---|---|
| Test ID | J-S03 (Activity 6, run 2) |
| Requirement | VR-46 (setup reproducible from a clean clone) · DL-06 runnable demo · `java/README.md` §2.2 ("Copy-Item .env.example .env; set AKOMA_DB_PASSWORD") |
| Expected | `.env.example` lists every key `DatabaseConfig.from` and the demo require: `AKOMA_DB_URL`, `AKOMA_DB_USER`, `AKOMA_DB_PASSWORD`, `AKOMA_DEMO_ACTOR_STAFF_ID`, `AKOMA_DEMO_TRAINER_ID`, `AKOMA_DEMO_CLASS_TYPE_ID` |
| Actual | Only the three `AKOMA_DEMO_*` keys are present; **`AKOMA_DB_URL`, `AKOMA_DB_USER`, `AKOMA_DB_PASSWORD` are missing** |
| Evidence | `db/tests/results/system_activity6_2026-12-11_2022.txt`, `envExampleIsComplete` FAIL with that list. Inspection in Activity 1 (OBS-03): committed in `045f222` without these lines |
| Severity / business impact | **Medium for the submission, none for the studio.** A reviewer who clones the repository and follows the README gets `Missing setting AKOMA_DB_URL` before any demo runs, so the Java deliverable looks broken in the live review. The demo itself works (run 2 above) once the keys exist |
| Likely cause | The three database keys were probably removed from the template while the real password was being kept out of git, and the template was not re-checked against `DatabaseConfig` |
| Proposed correction (not yet implemented) | Add three placeholder lines to `java/.env.example`, e.g. `AKOMA_DB_URL=jdbc:postgresql://localhost:5432/akoma`, `AKOMA_DB_USER=akoma_java`, `AKOMA_DB_PASSWORD=<set-locally-never-commit>`. Then re-check J-S06 (it ignores a `<`-placeholder by design) |
| Retest | J-S03 and J-S06 unchanged; optionally a clean-clone run of `ConnectionCheck` |

### DEF-03 – Q3 labels a member with an active future booking as "only cancelled bookings"

| Field | Value |
|---|---|
| Test ID | BQ-03j (Activity 5, run 1) |
| Requirement | VR-36 · FR-21 · RR-03/RR-04 (a report's labels must be true) · Phase 7 issue I-1, whose fix introduced the `reason` column |
| Expected | A member listed by Q3 gets a reason that matches their data |
| Actual | Member `p9q.q3.future@verify.test`, whose only booking is **active** (status `booked`, made 2025-02-20, class 2025-03-05), is listed with reason **"only cancelled bookings"** |
| Evidence | `db/tests/results/system_activity5_2026-12-11_2011.txt`, row BQ-03j; edge data in `db/tests/system/05_queries_edge_setup.sql` (E10) |
| Severity / business impact | **Low–Medium.** The seed has no classes after the reference date, so the official answer to BQ3 is correct (BQ-03a = CSV oracle). In live use, members book next week's classes all the time: the owner's "stopped coming" list would name engaged members and say they only cancelled, which could trigger the wrong outreach ("we noticed you cancelled…") |
| Likely cause | In Q3's `CASE`, `last_class` looks only at booked classes **before** 2025-03-01. A member with no booking rows → "never booked" (correct). A member whose booked classes are all after the window also has `last_class` NULL and falls into "only cancelled bookings". The branch assumes NULL can only mean "all cancelled" |
| Proposed correction (not yet implemented) | Depends on BQ-03k. **(a) Keep listing them:** add a branch before the cancelled one, `WHEN EXISTS (active booking for a class on/after the window end) THEN 'next class already booked'`. **(b) Exclude them:** extend the `NOT EXISTS` to any active booking for a class from 2025-01-29 onwards (no upper bound). Either is a few lines in one query; the BQ3 official answer is unchanged in both |
| Retest | Pending (Activity 9): BQ-03j and BQ-03k re-run, plus the full Activity 5 suite (the CSV-oracle comparisons guard against regressions) |

### DEF-02 – The application can attribute a new booking to the system "Legacy import" identity

| Field | Value |
|---|---|
| Test ID | HIS-10m (Activity 4, run 1); control HIS-10m2 PASS |
| Requirement | VR-30 · NFR-11 "who is an identifiable person" · AMB-29 (the system identity exists only for migrated rows) · `IMPLEMENTATION_NOTES.md` §4.3: *"only the owner/migration role may write as the system actor"* |
| Expected | As `akoma_app_role` (how Java connects), a new booking with `booked_by_staff_id` = the system row is refused |
| Actual | **Accepted (no error).** The booking and its audit row both say it was made by "Legacy import". The control (same statement, real front-desk user) is accepted, so the result is about the system identity alone |
| Evidence | `db/tests/results/system_activity4_2026-12-11_2002.txt`, rows HIS-10l (acting *as* the system identity via `set_actor_staff`: correctly refused), HIS-10m (attributing *to* it: accepted), HIS-10m2 (control) |
| Severity / business impact | **Medium.** In a dispute, a booking made through the app could be shown as "imported from the old spreadsheet", with no person accountable, so the audit's purpose fails for exactly the rows it exists for. Capacity and history are not affected. Needs an app-level bug or misuse to happen, which lowers likelihood, not impact |
| Likely cause | The system identity is checked in two places only: `set_actor_staff` (refuses non-admins) and `is_legacy_import_staff` (grants the *exemptions*). `trg_booking_rules` treats a non-admin naming the system row as an ordinary booking, and `trg_audit` copies `booked_by_staff_id` into the audit unchecked (OBS-15). Phase 6 PV5 tested only the exemption path (past session), not attribution |
| Likely scope (not yet tested) | Every column the audit trusts as the actor: `booking.booked_by_staff_id / cancelled_by_staff_id`, `class_session.created_by_staff_id / cancelled_by_staff_id`, `plan_price.recorded_by_staff_id`, `membership_period.recorded_by_staff_id`, `member_note.written_by_staff_id`. The retest will cover them all |
| Proposed correction (not yet implemented) | One check in `trg_audit` (it already resolves the actor for all 10 tables): refuse (`AK008`) when the resolved staff actor is the system row and the current user is not `akoma_admin`. **Optionally, depending on your OBS-15 decision:** also refuse when the row's actor is inactive, and/or when a transaction actor is set and differs from the row's actor |
| Decision needed | OBS-15: should the logged-in actor and the row's `…_by` column be required to match? (a) Yes, strict: the audit always names the authenticated actor. (b) Only refuse the system identity and inactive staff (minimal). (c) Keep as designed and document the limitation |
| Also reproduced | Activity 6, J-A01: through the Java API, `ClassSessionDao.cancel(sessionId, <system id>)` as `akoma_java` – accepted, audit names "Legacy import". The Java API takes the acting staff member twice (`TransactionRunner` actor and the `…ByStaffId` argument) and nothing checks they agree |
| Retest | Pending (Activity 9): HIS-10m and J-A01 unchanged, plus the same probe for each column above, plus the full Activity 2–6 suites for regressions (the seed must still load as "Legacy import") |

### DEF-01 – An inactive trainer can be scheduled to lead a new session

| Field | Value |
|---|---|
| Test ID | DB-11b (Activity 2, run 2) |
| Requirement | VR-11 · BR-06 "every session is led by a trainer" · `MODEL.md` §6 Trainer "active-as-trainer flag" · OBS-08 / Java README L1 |
| Expected | INSERT of a scheduled session whose `trainer_id` has `trainer.is_active = false` is refused |
| Actual | **Accepted (no error)** |
| Evidence | `db/tests/results/system_activity2_2026-12-11_1942.txt`, row DB-11b; control DB-11a (active trainer) accepted; DB-04i/p (non-trainer) refused by `fk_class_session_trainer` |
| Severity / business impact | **Medium.** A class can be published under someone who no longer teaches. Members book it, nobody turns up, and BQ2 credits bookings to a departed trainer. Capacity, history and audit are not affected |
| Likely cause | `fk_class_session_trainer` proves only that the trainer row **exists**. `is_active` is read by no constraint or trigger. A plain CHECK cannot read another table, and the FK cannot include the flag |
| Proposed correction (not yet implemented) | Extend the existing `trg_class_session_rules` (or add a trigger) **BEFORE INSERT OR UPDATE OF trainer_id, status**: refuse when the new row is `scheduled` and the trainer is inactive (new SQLSTATE e.g. `AK010`). Only checked on insert / reassignment, so past sessions of a retired trainer stay valid history |
| Open question for the owner | When a trainer is deactivated while still holding **future** scheduled sessions: block the deactivation, or allow it and list those sessions for reassignment? |
| Also reproduced | Activity 6, J-A03: through the Java API (`ClassSessionDao.update(session.withTrainer(inactive))`) as the application login – accepted |
| Retest | Pending (Activity 9). DB-11b and J-A03 re-run unchanged; DB-11a and the full suites re-run for regressions |

## 11A. Improvement beyond the brief – attendance tracking (implemented 2026-12-12)

**Owner decisions (2026-12-11 23:48):** a separate `attendance` table, not a booking status (a status would free the place in the
capacity count, so a full class could be overbooked after check-in). The trainer **closes the register**, and only then is a missing
check-in a no-show. The check-in window runs from **30 minutes before the start to the end**. A mistaken check-in is **voided by an
owner/manager with a reason**, never edited or deleted.

| Part | What | File |
|---|---|---|
| Data | `attendance` (1 : 0..1 per booking: who, when, void who/when/why), `session_register` (1 : 0..1 per session) | `db/schema/20_attendance.sql` |
| Rules | window, active booking only, one per booking, register closed = no more check-ins, void by owner/manager with reason, never edited/deleted, no cancelling a checked-in booking or a class with check-ins (AK011/AK006/AK009); time stamped by the database; actor accountable and audited like every table | same + `11_audit_log.sql`, `17_audit.sql` |
| Derived outcome | `v_booking_attendance`: attended / no-show / upcoming / not recorded / cancelled booking / class cancelled – **no-show is derived, never stored** (3NF) | same |
| Reports | `attendance_by_member(from, to)` (every active member, LEFT JOIN, follow-up flag), `attendance_by_class(from, to)` (every class, places lost to no-shows in full classes) | same + `sql/attendance_report.sql` |
| Existing DB | `db/dev_changes/004_attendance_tracking.sql`, generated from the schema files, one transaction, refuses a second run and refuses to run before 003 | new |
| Tests | 49 checks: AT-01…25 rules with a control for every refusal, AO-* outcomes, AR-* exact report values, AX-* nothing else changed (capacity still counts checked-in members; all 93 migrated bookings "not recorded") | `db/tests/system/10_attendance_tests.sql` |
| Runner | A: tests + report; B: 004 rehearsal on git HEAD; C: regression of every suite | `db/tests/system/run_attendance.ps1` |

**Test changes (requirement changed: the schema grew):** DB-02a 11 → 13 tables, DB-04a / Phase 6 S3a 21 → 26 FKs, DB-05a/b +5 RESTRICT,
DB-06a + 3 optional void columns, Phase 6 S6 32 → 43 triggers. Each change is commented in the file. No behaviour test changed.

**Scratch evidence (PostgreSQL 16 – prediction, not evidence):** 49 / 49 attendance tests. **Mutation check:** each of the 7 rule
triggers disabled in turn, and every one made at least one test fail (rules → 7, void → 10, register → 3, booking guard → 1,
session guard → 1, accountability → 2, delete guard → 1). Rehearsal: 58 fingerprint differences before `004`, **0 after**; second run
refused; 49 / 49 on the migrated DB. Regression: Activities 2–5, 8, 9 and Phase 6 all PASS (DB-05c–f PG16 codes only), Java 89 / 89.

### 11A.1 Results – `run_attendance.ps1` (2026-12-12 00:02–00:07, PostgreSQL 18.7, HEAD `63f6cdc` + working tree)

Log: `db/tests/results/system_attendance_2026-12-12_0002.txt` (+ one log per suite). **27 steps: 25 PASS, 2 FAIL – both explained, neither caused by the improvement.**

| Part | Result | Evidence |
|---|---|---|
| A | **PASS** – build with `20_attendance.sql`, seed C1–C11, attendance tests **49 / 49**, Activity 9 retests **34 / 34**, both reports ran (seed: every February class "not recorded") | |
| B | **PASS** – HEAD build differs (B-1); `004` applied (B-2); **384 / 384 fingerprint lines, 0 differences** (B-3); second run refused (B-4); **49 / 49** on the migrated DB (B-5) | |
| C | Activities 2, 3, 4, 5, 6 (Java 89 / 89), 7 **PASS** | own logs `…_0004`–`…_0006` |
| C | Activity 8 **FAIL – expected**: E-D01 64 differences (the real `akoma` had no attendance objects yet; `004` was applied *after* this run) | `system_activity8_2026-12-12_0007.txt` |
| C | Phase 6 **FAIL – pre-existing OBS-20**: A1 hard-coded `members 12, sessions 21` vs 13 / 22 (Phase 8 demo rows). **My prediction missed this known item** – it should have been listed, as in Activity 9 | `verification_2026-12-12_0003.txt` |

### 11A.2 `004` applied to the real `akoma` (2026-12-12 ~00:08, owner's psql output)

Backup `akoma_before_004.dump` taken first (owner's command; file outside the repository). Output: `BEGIN · DO · ALTER TABLE ×2 ·
CREATE FUNCTION ×8 · CREATE TABLE ×2 · CREATE TRIGGER ×11 · CREATE VIEW · COMMENT ×6 · GRANT ×3 · COMMIT`. This is identical to rehearsal
B-2, with no error.

### 11A.3 Activity 8 re-run 00:11 – attendance live in `akoma` (`system_activity8_2026-12-12_0011.txt`)

**12 / 12 PASS. E-D01: fresh build 384, `akoma` 384, 0 differences.** The real database has exactly the schema of a fresh build,
including attendance tracking. N/E 17 PASS + E-06 REVIEW, Java I-01…I-06 6 / 6, no sessions or locks left.

**Status:** implemented, tested and live in `akoma` (11A.3). VR-50 stays **NEEDS REVIEW** only until the README names the improvement and its business
value **in your words** (A-3). The ERD must also show `attendance` and `session_register`.

## 11B. Owner decisions DB-10d and E-06, and documentation of the improvement (2026-12-12)

| Item | Decision | Change | Scratch result (PG16, prediction) |
|---|---|---|---|
| DB-10d – price with 3 decimals | **Keep rounding half-up to the pesewa** (150.005 → 150.01), documented. Refusing would need a different column type: `numeric(10,2)` rounds *before* any CHECK or trigger can see the value, and every price output would change, for a case the owner never raised | comment in `06_plan_price.sql`; DB-10d REVIEW → expected "150.01" | DB-10d PASS |
| E-06 – name length | **At most 200 characters** for member and staff names | `ck_member_full_name_length`, `ck_staff_full_name_length` in `04_member.sql` / `02_staff.sql`; `db/dev_changes/005_owner_decisions.sql` for `akoma`; E-06 REVIEW → refused 23514, new E-06b (200 accepted) and E-06c (staff 201 refused) | E-06/E-06b/E-06c PASS; `005` rehearsed: 2 differences before, 0 after, second run refused |
| Documentation of the improvement | README section "Improvement beyond the brief: attendance tracking" (problem, separate table vs status, closed register, trade-off, rules, evidence); MODEL.md §2, §6, §7, §8.3, §12.3 (superseded note), AMB-41…44, §15 #8, new §16; both ERDs (draw.io, SVG and PNG) show `ATTENDANCE` and `SESSION_REGISTER` | written at the owner's request (21:13 instruction "do them"); the owner must be able to defend the wording in the live review | – |

ERD note: the SVG/PNG files were generated by a script, not exported from draw.io, so they were extended in the same drawing conventions and
the PNGs re-rendered from the SVGs. The edited SVGs no longer carry the old embedded content-credentials manifest, which had become invalid.

### 11B.1 Results – `005` applied, then `run_attendance.ps1` (2026-12-12 00:21–00:27)

Log: `system_attendance_2026-12-12_0021.txt` (+ own logs `…_0022`–`…_0026`). **27 steps: 24 PASS, 3 FAIL – none in the product.**

| Step | Result | Evidence |
|---|---|---|
| `005` on the real `akoma` | **Applied and verified**: Activity 8 E-D01 386 / 386, 0 differences | `system_activity8_2026-12-12_0026.txt` (12 / 12 PASS) |
| E-06, E-06b, E-06c | **PASS** | 10,000 characters refused (`ck_member_full_name_length`), 200 accepted, staff 201 refused |
| DB-10d | **PASS** against the decision | 168 PASS, 0 REVIEW in Activity 2 |
| Part A | **PASS** – attendance 49 / 49, Activity 9 retests 34 / 34 | |
| Activities 2–8 | **PASS** | Java 89 / 89 in Activity 6 |
| B-2, B-3 | **FAIL – test-tooling fault TD-03** (below) | |
| Phase 6 | FAIL – OBS-20 (A1 stale counts), as before | |

### TD-03 – The `004` rehearsal ran against a HEAD that already contained `004`

| Field | Value |
|---|---|
| Actual | B-2: "004_attendance_tracking.sql has already been applied" (the script's own guard, correct). B-3: 2 differences, which are exactly the two uncommitted `005` name-length constraints |
| Diagnosis | Part B builds the schema of git HEAD as "before". After commit `ff9578a`, HEAD already includes attendance, so there was nothing to rehearse. It is a one-time pre-commit check (same as Activity 9 Part B). My prediction missed it |
| Correction | `run_attendance.ps1` now detects that HEAD already has `akoma.attendance` and reports Part B as **SKIPPED** (not counted as a failure), pointing to the valid rehearsal run `system_attendance_2026-12-12_0002.txt` (B-1…B-5 PASS, 0 differences) |
| Product impact | None: `004` and `005` are both proven on the real `akoma` by E-D01 = 0 |

## 12. Remaining limitations

**Final requirement totals (updated before submission, 2026-12-12):** 52 requirements · **52 PASS · 0 FAIL · 0 BLOCKED ·
0 NOT TESTED · 0 NEEDS REVIEW**. VR-52 was closed by merging PRs #4 and #5 into `main`. VR-10 was closed by the DB-10d decision (§11B), VR-50 by declaring the attendance improvement
(§11A, §11B, README) and VR-51 by the design rationale (`docs/DESIGN_RATIONALE.md`). *Superseded line, kept for the record: "after
Activity 10: 48 PASS · 4 NEEDS REVIEW (VR-10, VR-50, VR-51, VR-52)".*

### 12.1 Open actions (owner)

| # | Item | Why it matters | Effort |
|---|---|---|---|
| A-1 | **Apply `db/dev_changes/003_verification_defect_fixes.sql` to `akoma`** (backup first, full-path commands in the conversation), then re-run Activity 8. E-D01 must show 0 differences. ✅ **Status 23:38: APPLIED AND VERIFIED** – E-D01 0 differences (§11.0.9). Before that – **Status 23:35: NOT applied.** The owner reported it applied at 21:14, but the Activity 8 re-run at 23:34 (`system_activity8_2026-12-11_2334.txt`, commit `063f42b`) still shows the same 13 differences, read directly from `akoma`. The script is all-or-nothing, so it did not run against `akoma` or it rolled back. Needs the psql output of the apply step | Until then the live database still has DEF-01, DEF-02 and DEF-05 (§11.0.6). A live-review demo on `akoma` would show the old behaviour | 2 min |
| A-2 | ✅ **Committed, pushed and merged into `main`** (PRs #4, #5; VR-52 PASS). – **Commit** the Phase 8/9 work (OBS-02 / VR-52): verification report, `db/tests/system/`, fixes, change script, logs. **Never** `java/.env` or the backup dump | The submission is a repository link: uncommitted work does not exist for the reviewer | 5 min |
| A-3 | ✅ **Done 2026-12-12** – attendance tracking (§11A, §11B; README §10; `MODEL.md` §16). – **Declare the one improvement beyond the brief** (OBS-05 / VR-50, 10 % of the grade) in the README, with its business value. Candidates already built and tested: (a) indexes with measured plans (`19_indexes.sql`, Phase 6 index test); (b) audit log with privacy rules; (c) the Phase 9 accountability rules (DEF-02) + trainer-deactivation guard. Your choice: you will defend it | Not declarable on your behalf: it is graded judgement | 15 min |
| A-4 | ✅ **Done 2026-12-12** – `docs/DESIGN_RATIONALE.md` (VR-51 PASS). – **Short design rationale** (OBS-13 / VR-51): one page linking MODEL.md §10–§12, and README item 5 pointing to it | Rubric 17 %. The reviewer should not have to find it in a 560-line model | 30 min |
| A-5 | ✅ **Done 21:12** (factual lines only, your wording kept) – **Bring docs up to date with Phase 9** (OBS-21, new): `java/README.md` L1 (now fixed → AK010), `IMPLEMENTATION_NOTES.md` and `db/README.md` §4 (AK001–AK010; `cancelled_at` is stamped by the database; only administrators may name the system identity; trainer-deactivation rule), `BUSINESS_QUERIES.md` Q3 (later bookings exclude; "never booked" is as of the reference date) | A document that contradicts the code is the first thing a reviewer notices | 30 min |
| A-6 | ✅ **Done 2026-12-12** – DB-10d keep rounding; E-06 at most 200 characters (§11B). – Decide **DB-10d** (3-decimal price silently rounded: reject or keep) and **E-06** (name length limit) | Money accuracy; robustness. Both are one CHECK constraint once decided | 10 min |
| A-7 | Optional: make Phase 6 check **A1** count-tolerant (OBS-20) so A2–A4 run on the real database again | A2–A4 (capacity, audit completeness, privacy) on `akoma` were not re-executed in Activity 9 | 10 min |

### 12.2 What was not tested, or only partly

- **Clean-clone setup end to end** (VR-46 covers the template file, not a fresh machine following the README).
  *Update 2026-12-12 (after this report):* now covered. README sections 6–9 were followed from a fresh clone
  (`db/tests/results/fresh_clone_2026-12-12_1518.txt`), and the CI job `clean-machine` follows them on a fresh Windows runner with
  PostgreSQL 17 (`docs/TESTING.md` §7 and §11). Installing Maven and PostgreSQL themselves is still not tested.
- **Volume and performance:** all data is the seed plus fixtures (~100 bookings). Index benefit was shown by plans, not timings at scale.
  *Update 2026-12-12 (after this report):* `db/tests/20_business_query_plans.sql` runs the five business queries with EXPLAIN ANALYZE
  on about 175,000 synthetic bookings, with and without the indexes (`docs/TESTING.md` §11). Still single runs, not a load test.
- **Timeouts:** the application sets no statement or lock timeout. A held lock blocks other bookings for as long as it is held (OBS-17, R-D03 REVIEW).
  *Update 2026-12-12 (after this report):* fixed for the Java layer. `ConnectionFactory` sets `lock_timeout` 5 s and
  `statement_timeout` 30 s; R-D04 shows a blocked call ending with 55P03 after about 5 s (`docs/TESTING.md` OBS-17).
- **SERIALIZABLE retry:** the 40001 outcome is safe (no overbooking) but the Java layer does not retry; callers see an error (OBS-14).
- **JVM time zone:** queries are time-zone invariant (OBS-09 closed for queries). The Java side was only run in UTC±0.
- **Activity 3 Part B on PG16 scratch:** not run (PowerShell racers). Covered on PostgreSQL 18 by your runs.
- **Concurrency of the new rules:** the deactivation guard and the trainer rule were tested sequentially, not raced against each other.
  A trainer deactivated at the same instant as a new session is created for them is a theoretical race (two different rows are locked).
  Low likelihood at this studio's scale. Listed for honesty (OBS-22).
  *Update 2026-12-12 (after this report):* a two-connection test proved the race real in both orders. It is fixed by
  `db/dev_changes/009_trainer_race_lock.sql` and tested by `db/tests/system/13_trainer_deactivation_race.sh`; see
  `docs/TESTING.md` OBS-22 and §11. The same race for rooms was found and fixed the same day
  (`010_room_race_lock.sql`, `14_room_deactivation_race.sh`).

### 12.3 Evidence integrity

- Every FAIL is kept with its log: tooling faults TD-01, TD-02 and the Activity 2/6 tooling runs; defects DEF-01…DEF-05 with their failing runs.
- Two logs are split (§11.0.5) because files were moved during Activity 9 run 1. Both parts are kept.
- Scratch (PostgreSQL 16) runs were used only for predictions, never as evidence. Every result in §4–§11 comes from a log produced on
  your machine (PostgreSQL 18.7).
- Test expectations were changed only after an owner decision changed the requirement (§11.0.2), each with a comment in the file.

## 13. Overall readiness assessment

| Area | Verdict | Basis |
|---|---|---|
| **"A class can never be booked past capacity"** | **Ready** | Trigger lock + count, CAP-01…07, real psql races (CC-1…6), 8 Java threads (I-02, three runs, always 3 / 3), SERIALIZABLE path, Phase 6 two-connection race. Never overbooked in any run |
| History (plan at any date, booking history, price history) | **Ready** | HIS-01…09, BQ-04/05 against an independent CSV oracle, nothing deletable (AK009) |
| Audit ("who changed it and when") | **Ready – also live in `akoma` (A-1 verified 23:38)** | Every change has an accountable actor. DEF-02 closed every route to "Legacy import" or a former employee. Cancellation times can no longer be faked (DEF-05) |
| Business questions BQ1–BQ5 | **Ready** | 49 / 49 incl. CSV-oracle equality, time-zone invariance, edge cases, DEF-03 fixed |
| Schema integrity / 3NF / FK actions | **Ready** | 167 PASS. DB-10d awaits a decision |
| Java JDBC layer | **Ready** | 89 / 89 tests, parameterised-only scan with negative control, no leaked connections or locks (R-X01/02); mutation check on scratch only (§8A.3) |
| Notes placement | **Ready** | Decision documented (VR-33), privacy enforced (N-01…N-10) |
| Virtual classes | **Ready** | Same entity, no rebuild (I-03, DB-13) |
| **Submission as a whole** | **Ready** | A-1 to A-6 done, and `java/data-access` merged into `main` (VR-52). A-7 (OBS-20) is optional tooling. Pre-submission audit fixes: `docs/TESTING.md` §9 |

**Bottom line.** The database and Java layer do what the brief demands, and Phase 9 found and fixed five real defects. The most serious,
DEF-05, allowed cancelling after a class had started. The fixes are live in `akoma` (E-D01, 0 differences), the improvement is implemented
and declared, and the design rationale is written. One step remains: merge the work into `main`.
*Update (after this report):* that merge is done (VR-52, "Submission as a whole" above).

*Superseded text (kept for the record): "What remains is your judgement and paperwork, not engineering: apply the change to `akoma`,
commit, name the improvement, and write the short rationale in your own words so you can defend it."*
