# Akoma Fitness Studio – Phase 7: SQL Business Queries and Reporting

Phase 7 · 2026-12-11 · Deliverables: [`sql/business_queries.sql`](../../sql/business_queries.sql),
[`sql/tests/business_queries_edge_cases.sql`](../../sql/tests/business_queries_edge_cases.sql), evidence in [`sql/results/`](../../sql/results)

## Status summary

| Activity | Status | Evidence |
|---|---|---|
| 1 Review database and questions | Done | Readiness check on `akoma` (§1) |
| 2–6 Questions 1–5 | Done | All five answered; real `akoma` results = expected answers (§5) |
| 7 Edge cases | Done on the replica and on `akoma` | §6; script `sql/tests/business_queries_edge_cases.sql`; output `sql/results/edge_cases_fresh_build_2026-12-12.txt` (fresh build, 2026-12-12) |
| 8 SQL file and report | Done | This file; `sql/business_queries.sql` |

Open items: owner confirmation of the provisional rules the queries apply (§8).

> **Phase 10 note.** A per-query explanation (tables, techniques, joins and filters, zero-activity handling, historical dates,
> limitations) is in [`docs/SQL_QUERIES.md`](../SQL_QUERIES.md). Phase 9 re-verified every query against the CSV files and fixed
> one defect in Q3 (DEF-03, `VERIFICATION_REPORT.md` §7.4 and §11).

## 1. Database readiness

- Schema and seed: branch `db/physical-implementation` (Phase 6). Latest Phase 6 verification: `db/tests/results/verification_2026-12-11_1713.txt`, 15/15 PASS.
- Readiness check run on the real `akoma` database (PostgreSQL 18) on 2026-12-11:

| Item | Count | Expected (seed + fixtures) |
|---|---|---|
| members | 12 | 11 + 1 test member |
| sessions | 21 | 20 + 1 test session |
| bookings | 93 | 95 offered, 2 refused (94 over capacity, 95 duplicate) |
| cancelled bookings | 0 | 0 |
| membership periods | 15 | 11 first + 3 changes + 1 test |
| test fixtures | 1 | 1 |

- Queries were developed and edge-tested on a replica built from the same scripts (PostgreSQL 16, seed checks C1–C11 PASS), then
  confirmed on `akoma`.

## 2. Official business questions

Source of truth: `BUSINESS_QUESTIONS.md` (repo copy = starter copy). Reference date: **2025-02-28**; "last month" = February 2025.

| # | Official wording | Answered by |
|---|---|---|
| 1 | How full was each class last month? Number booked against capacity, as a percentage, for every February session, including sessions nobody booked | Q1 |
| 2 | Which trainers are the most booked? Trainers ranked by bookings in February | Q2 |
| 3 | Which members have quietly stopped coming? No booking in the last 30 days, including members who have never booked | Q3 |
| 4 | Every booking Kwame Owusu has made, with the class, the time, and the plan he was on **when he made it** | Q4 |
| 5 | Which plan was a member on, on a **given** date? e.g. Yaa Boateng on 2025-02-01 | Q5 |

Differences from the Phase 7 brief's paraphrase (the official wording was used):
- Q1 asks explicitly for a **percentage** → `occupancy_pct` column.
- Q4 says "**when he made it**" → plan found from `booked_at` (date the booking was made), not the class date (AMB-06).
- Q5 says "on a **given** date" → member and date are parameters; Yaa / 2025-02-01 are the defaults.

## 3. Query design

Business rules applied (all from earlier phases; none invented in Phase 7):

| Rule | Source | Used in |
|---|---|---|
| Only `booked` places count; cancelled bookings do not | CAP-02 (same rule as the capacity trigger) | Q1, Q2, Q3 |
| Studio-cancelled sessions are listed, labelled by `session_status` | RPT-01, AMB-28 | Q1 (and Q2 counts their bookings; Q3 ignores them, D-05) |
| "February" = `[2025-02-01 00:00, 2025-03-01 00:00)` in Africa/Accra | AMB-08 | Q1, Q2 |
| "Last 30 days" = classes starting in `[2025-01-29 00:00, 2025-03-01 00:00)` Accra, by class date. A member who, by the reference date, has already booked a **later** class has not stopped coming and is not listed; "never booked" means no booking made by the reference date (Phase 9, DEF-03 – my decision). Only classes that went ahead count: a booking on a studio-cancelled session is not "coming" (D-05) | AMB-06 | Q3 |
| Anonymised members excluded from retention lists | AMB-26 | Q3 |
| Plan at a date = membership period whose half-open range `[start_date, end_date)` contains the date; change day = new plan | PLN-01, AMB-05 | Q3 (plan column), Q4, Q5 |
| Plan "when he made it" = date of `booked_at` | AMB-06 | Q4 |
| Every booking kept in history, including cancelled | BKG-01 | Q4 |

| Q | Driving table and joins | Key technique |
|---|---|---|
| 1 | `class_session` → class_type, staff (inner, NOT NULL FKs) → `LEFT JOIN booking` | Status filter in `ON`, not `WHERE`; `COUNT(b.booking_id)` not `COUNT(*)`; `100.0 *` avoids integer division |
| 2 | `trainer` → staff → `LEFT JOIN class_session` (February in `ON`) → `LEFT JOIN booking` | No booking→trainer link: path trainer → session → booking; `RANK()` for ties |
| 3 | `member` with `NOT EXISTS` (recent booked class) | Anti-join; NULL-safe (unlike `NOT IN`); `LEFT JOIN LATERAL` for last class; `reason` column |
| 4 | `member` (by e-mail) → booking → session → class_type, staff → `LEFT JOIN membership_period` on date | Historical plan via `daterange(...,'[)') @> booked_at::date`; LEFT JOIN so no booking is hidden |
| 5 | `member` (by e-mail) → `LEFT JOIN membership_period` on date | One `@>` expression handles both boundaries and the open period; EXCLUDE guarantees ≤ 1 row |

**Why an INNER JOIN gives an incomplete report (Q1–Q3):** an inner join keeps only rows that have a partner. A session nobody booked,
a trainer with no sessions and a member who never booked have no partner, so they vanish without an error – exactly the rows these
questions ask for. The same happens when a filter on the outer-joined table is put in `WHERE`, because `NULL = 'booked'` is not true.

**Why historical plans matter (Q4, Q5):** the old export showed only the *current* plan. Kwame is on MONTHLY today, but his bookings of
3–7 February were made on PAY_AS_YOU_GO; reading the current plan would wrongly suggest those classes were covered by a monthly fee.
The current plan is the open period (`end_date IS NULL`); a plan on a past date is the period that *contains* that date.

**Parameters:** Q4 (`member_email`) and Q5 (`q5_member_email`, `q5_on_date`) take psql variables with the official examples as defaults;
in the Java layer the same queries use `?` placeholders. Members are found by e-mail (unique), not by name (not unique).

## 4. Final SQL

The final queries, each with its one-line annotation, concept notes and verification notes, are in
[`sql/business_queries.sql`](../../sql/business_queries.sql) (kept in one place so the report cannot drift from the code). No query uses
`SELECT *`; all joins are explicit; all aliases are meaningful.

```
psql -U postgres -d akoma -f sql/business_queries.sql
psql -U postgres -d akoma -v q5_member_email=kwame.o@example.com -v q5_on_date=2025-02-09 -f sql/business_queries.sql
```

## 5. Execution results on `akoma`

Full output: [`sql/results/business_queries_fresh_build_2026-12-12.txt`](../../sql/results/business_queries_fresh_build_2026-12-12.txt), regenerated on 2026-12-12 from the committed queries on a fresh build
(the 2026-12-11 run on `akoma` it replaces is in git history; same answers, different surrogate ids). All results equal
the hand-checked answers in MODEL.md §14. Surrogate ids differ from the replica (identity values are used up by rolled-back dry runs),
so no query or test relies on them.

| Q | Result on `akoma` | Expected (MODEL §14) |
|---|---|---|
| 1 | 20 February sessions; Strength 2025-02-07 12:00 **8/8 100.0 %**; Pilates 2025-02-04 12:00 **5/8 62.5 %**; TEST FIXTURE session **0/10 0.0 %**; 2025-01-20 session excluded; sum booked 91 | S-29 ✓ |
| 2 | Comfort A. **44** (1), Daniel K. **27** (2), Priscilla O. **20** (3) | S-30 ✓ |
| 3 | TEST FIXTURE member (never booked), Abena Osei, Kojo Anane (last class 2025-01-20 07:00) | S-28 ✓ |
| 4 | 10 bookings; CSV 2, 6, 12, 87 → PAY_AS_YOU_GO; 26, 40, 48, 51, 69, 74 → MONTHLY; booking 95 absent | S-17 ✓ |
| 5 | Yaa Boateng on 2025-02-01 → **MONTHLY**, period [2025-01-20, 2025-02-14) | S-14 ✓ |

Extra run: Kwame on 2025-02-09 → PAY_AS_YOU_GO, period [2025-01-20, 2025-02-10) – the day before his change.

## 6. Edge cases tested

**Scripted** (`sql/tests/business_queries_edge_cases.sql`): each scenario changes data inside a transaction, runs the real
`business_queries.sql`, prints the expected values first, and rolls back. Replica run 2026-12-11: every result equal to its EXPECT line;
data identical before and after (93 bookings, 21 sessions, 15 periods, 0 cancelled, 0 anonymised).

| Scenario | Change | Result |
|---|---|---|
| S1 Cancellations | CSV 86 cancelled; Pilates 02-04 cancelled by studio; all 7 of Esi's bookings cancelled; Kwame's CSV 40 cancelled | Q1 Strength 7/8 87.5, Pilates 02-04 listed as cancelled 5/8, sum 82; Q2 32/26/19 (37 before AMB-48: the 5 bookings on the studio-cancelled Pilates no longer count); Q3 adds Esi "only cancelled bookings"; Q4 CSV 40 listed as cancelled (and booking 6 shows its session cancelled) |
| S2 Zero activity, privacy | 2 trainers with no sessions; test member anonymised | Q2 both at 0, tied rank 4; Q3 anonymised member not listed; Q5 on 2025-01-19 → member returned, no plan |
| S3 Date boundaries | Classes at 01-31 23:59, 02-28 23:59, 03-01 00:00; Kojo 01-28 23:59, Abena 01-29 00:00; Kwame booked 02-09 for 02-11; booking with no plan | Q1 includes only 02-28 23:59 (21 rows); Q3 Kojo still listed, Abena not; Q4 02-09 booking → PAY_AS_YOU_GO, plan-less booking still listed; Q5 change day 02-14 → CLASS_PACK |
| S4 One plan per date | Overlapping period for Yaa | Refused, 23P01 `ex_membership_period_no_overlap` |

**Wrong variants** (run on the replica to show what each design choice prevents):

| Q | Wrong variant | Wrong result |
|---|---|---|
| 1 | INNER JOIN / status filter in WHERE / `BETWEEN '2025-02-01' AND '2025-02-28'` | 19 rows – the empty session is lost |
| 1 | `COUNT(*)` | empty session shows 1 booking |
| 2 | inner joins / date filter in WHERE | trainers without bookings lost |
| 3 | INNER JOIN + HAVING / window filter in WHERE | never-booked member lost / 0 rows |
| 4 | join to current plan / no date condition / inclusive `BETWEEN` | all MONTHLY / 20 rows / 2 plans for booking 26 |
| 5 | current plan / `BETWEEN` / `start <= d AND end > d` | CLASS_PACK / 2 plans on 02-14 / open period lost |

## 7. Issues discovered and corrections

| # | Issue | Correction |
|---|---|---|
| I-1 | Q3 first labelled a member whose bookings were **all cancelled** as "never booked" (found by edge test E2) | `reason` now distinguishes `never booked` (no booking rows), `only cancelled bookings`, `no booking in window` |
| I-2 | Past bookings cannot be cancelled or created for tests (AK002 – the trigger working as designed) | Tests run with `SET LOCAL session_replication_role = replica` inside a rolled-back transaction; constraints stay active |
| I-3 | Two test setups were refused by the schema: same-trainer 30-minute test classes (`ex_class_session_trainer_no_overlap`), cancellation time before booking time (`ck_booking_cancelled_after_booked`) | Test data corrected; recorded as evidence that the constraints work |
| I-4 | Surrogate ids on `akoma` differ from the replica (e.g. session 2050 vs 2) | Queries and tests identify rows by CSV id, e-mail, class + start time – never by surrogate id |
| I-5 | Working copy on `main` has no `db/` folder; Phase 6 is on `db/physical-implementation` | Commit Phase 7 on a branch created from `db/physical-implementation` |
| I-6 | (Phase 9, DEF-03) A member whose only booking was an **active booking for a later class** was listed as "only cancelled bookings" | Later bookings made by the reference date now exclude the member; "never booked" is judged as of the reference date. Result on the seed unchanged; retested BQ-03j/k/l (`VERIFICATION_REPORT.md` §11) |

## 8. Outstanding limitations

- **Provisional rules.** AMB-05, AMB-06, AMB-08, AMB-26, AMB-28 / RPT-01 and CAP-02 are marked *Provisional – owner to confirm* in
  MODEL.md. If the owner decides differently (e.g. measure Q3 by booking date, or exclude cancelled sessions from Q1), the affected
  query changes in one clause.
- **Q2 counts only classes that went ahead** (AMB-48, changed 2026-12-12). Bookings on a class the studio cancelled are not credited to the trainer, the same rule Q3 uses. Q1 still lists the cancelled class, labelled. The seed has no cancelled classes, so the February answer is unchanged (44 / 27 / 20).
- **Q3 measures bookings, not attendance.** No attendance is recorded (D-B), so a member who books and never turns up is not flagged.
  *Updated in Phase 10:* attendance was later added as the improvement beyond the brief, as a **separate table** rather than a booking
  status, so the capacity rule is unaffected. See `README.md` §10 and `akoma.attendance_by_member`.
- **Migrated `booked_at` = class start time** (AMB-06): in the seed data "when he made it" and "class date" coincide; the difference
  is demonstrated only with test data (S3).
- **Dates in Q1–Q3 are fixed** to the lab's reference date (2025-02-28). Making them parameterised functions is a possible next step; the Java layer does not run these queries.
- **Edge-case script** needs a superuser (it bypasses triggers for test data) and has been run on the replica, on `akoma`
  and, on 2026-12-12, on a fresh build (`sql/results/edge_cases_fresh_build_2026-12-12.txt`; data identical before and after).
- **Replica version:** PostgreSQL 16 for development/testing; `akoma` is PostgreSQL 18. All main results were re-run on `akoma`.
