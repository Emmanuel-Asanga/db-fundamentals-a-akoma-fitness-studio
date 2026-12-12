# SQL business queries – how each question is answered

This document explains how [`sql/business_queries.sql`](../sql/business_queries.sql) answers the five official questions in
[`BUSINESS_QUESTIONS.md`](../BUSINESS_QUESTIONS.md). The SQL file itself holds the final queries, each with a one-line note and detailed
comments. The Phase 7 report with the full result tables is [`BUSINESS_QUERIES.md`](process/BUSINESS_QUERIES.md), and the Phase 9 verification
is in [`VERIFICATION_REPORT.md`](process/VERIFICATION_REPORT.md) §7.

```powershell
psql -U postgres -d akoma -f sql/business_queries.sql                                    # all five, with the official examples
psql -U postgres -d akoma -v member_email=someone@example.com -f sql/business_queries.sql   # Q4 for another member
psql -U postgres -d akoma -v q5_member_email=kwame.o@example.com -v q5_on_date=2025-02-09 -f sql/business_queries.sql
```

---

## Ground rules shared by all five queries

| Rule | Why | Source |
|---|---|---|
| **"Today" is 2025-02-28, and "last month" is February 2025** | The lab defines the reference date | `BUSINESS_QUESTIONS.md` |
| **Periods are half-open in studio time.** February is `[2025-02-01 00:00, 2025-03-01 00:00)`, Africa/Accra | It includes every minute of 28 February. `BETWEEN '2025-02-01' AND '2025-02-28'` would stop at 28 February 00:00 and lose that evening's classes | AMB-08 |
| **Only active bookings count** (`status = 'booked'`) | The same rule as the capacity trigger, so a report can never disagree with what the database enforces. Cancelled bookings stay in history (Q4) | CAP-02 |
| **Studio-cancelled sessions are listed, and labelled** | They were real sessions in the month. The label lets the owner filter them | RPT-01, AMB-28 |
| **A plan on a date is found from membership periods**, never from a "current plan" | The period whose range `[start_date, end_date)` contains the date. On a change day, the new plan applies | PLN-01, AMB-05 |
| **Members are found by e-mail** (unique, stored in lower case), not by name | Names are not unique. The input is passed through `lower(btrim(...))`, so `' KWAME.O@Example.com '` still finds Kwame | DQ-01 |
| **No `SELECT *`, explicit joins, meaningful aliases** | Readability. The result does not change if a column is added to a table | – |

**The trap behind three of the questions: zero activity.** BQ1, BQ2 and BQ3 all ask for things that have **no** activity: a session
nobody booked, a trainer with no bookings, a member who never booked. Two common mistakes silently drop exactly those rows:

1. **An INNER JOIN.** It keeps only rows that have a matching row on the other side. A session with no bookings has nothing to match,
   so it disappears, with no error.
2. **A filter on the outer-joined table placed in `WHERE`.** For a session with no bookings, a LEFT JOIN produces one row whose booking
   columns are all NULL. `WHERE b.status = 'booked'` then tests `NULL = 'booked'`, which is not true, so the row is removed and the outer
   join quietly becomes an inner join again. The filter belongs in the `ON` clause.

Each query below says how it avoids these traps, and which wrong version was run to prove the difference.

---

## Q1. How full was each class last month?

> For every class session in February, the number booked against its capacity, as a percentage. Include sessions nobody booked.

| Aspect | How it is answered |
|---|---|
| **Tables** | `class_session` (the driving table), `class_type`, `staff` (the trainer's name), `booking` |
| **Main techniques** | `LEFT JOIN`, `GROUP BY` on the session's primary key, `COUNT(column)`, numeric percentage with `ROUND(100.0 * … / capacity, 1)` |
| **Joins and filters** | `class_session → class_type` and `→ staff` are INNER joins. That's safe because both foreign keys are NOT NULL, so every session has exactly one of each. `LEFT JOIN booking ON b.session_id = cs.session_id AND b.status = 'booked'`. The February filter is on `cs.starts_at` in `WHERE`, which is correct here because it filters the driving table, not the outer-joined one |
| **Zero activity** | The query starts from sessions, so every February session appears. The status filter is in `ON`, not `WHERE`. `COUNT(b.booking_id)` counts only non-NULL values, giving **0** for an empty session. `COUNT(*)` would count the all-NULL row and give **1** |
| **Historical dates** | Not needed. Capacity is stored per session and doesn't change over time in the seed data |
| **Output** | Session, class, trainer, start (Accra time), delivery mode, session status, booked, capacity, places remaining, occupancy % |
| **Result on `akoma`** | 20 February sessions (the 2025-01-20 session is correctly excluded). Strength 2025-02-07 **8/8, 100.0 %**, not the export's 9/8 = 112.5 %, because booking 94 was refused (AMB-03). TEST FIXTURE session **0/10, 0.0 %**. Total booked 91 |
| **Wrong versions tested** | INNER JOIN, status filter in `WHERE`, `BETWEEN`: each gives 19 rows, losing a session. `COUNT(*)`: the empty session shows 1 |

**Limitations**
- The date range is **fixed** to February 2025. Another month needs an edit to the two timestamps.
- A studio-cancelled session is shown with the bookings it held when it was cancelled. It's labelled, not excluded (AMB-28,
  provisional).
- Occupancy counts **bookings, not attendance**. The attendance report (`sql/attendance_report.sql`) shows who actually came.

## Q2. Which trainers are the most booked?

> Trainers ranked by bookings in February.

| Aspect | How it is answered |
|---|---|
| **Tables** | `trainer` (the driving table), `staff` (name), `class_session`, `booking` |
| **Main techniques** | Two LEFT JOINs, `COUNT`, the window function `RANK() OVER (ORDER BY COUNT(...) DESC)` |
| **Joins and filters** | There is **no booking → trainer column**, deliberately (3NF). The path is trainer → session → booking. Each booking belongs to one session and each session to one trainer, so no booking can be counted twice. The February filter and the `'booked'` filter are both in the `ON` clauses |
| **Zero activity** | It starts from trainers. A trainer with no February sessions, or with sessions but no bookings, is listed with **0** and ranked last. Putting the February filter in `WHERE` would remove that trainer, because `cs.starts_at` would be NULL |
| **Ties** | `RANK()` gives tied trainers the same rank and skips the next number (1, 1, 3), so the owner sees a real tie rather than an arbitrary order. Ties are then sorted by name |
| **Historical dates** | Not needed. The trainer is a fact of the session, stored once |
| **Result on `akoma`** | Comfort A. **44** (rank 1), Daniel K. **27** (2), Priscilla O. **20** (3). 44 + 27 + 20 = 91, the same total as Q1, which shows no double counting |
| **Wrong versions tested** | Inner joins, or the date filter in `WHERE`: trainers with no bookings disappear (3 rows instead of 5 in the test with two extra trainers) |

**Limitations**
- The date range is **fixed** to February 2025.
- Bookings on a studio-cancelled session still count towards its trainer. This is consistent with Q1, and a one-line change if the owner
  wants otherwise.
- A trainer who has been deactivated still appears, because they led classes in February. That is the right answer for a historical
  month.

## Q3. Which members have quietly stopped coming?

> Members with no booking in the last 30 days, including members who have never booked.

| Aspect | How it is answered |
|---|---|
| **Tables** | `member` (the driving table), `booking`, `class_session`, `membership_period` and `membership_plan` (context columns) |
| **Main techniques** | An **anti-join** with `NOT EXISTS`, `LEFT JOIN LATERAL` (each member's last class), a `CASE` for the reason, and a `daterange … @>` lookup for the plan on the reference date |
| **Joins and filters** | `WHERE m.status = 'active'` (anonymised members asked to be erased and are never targeted, AMB-26). `NOT EXISTS` finds no **active** booking for a class **that went ahead** (`status = 'scheduled'`) starting on or after **2025-01-29 00:00**, made by the reference date. The window is 31 calendar dates (29 Jan–28 Feb) on purpose: 30 days counted back from the **end** of the reference day |
| **Studio-cancelled classes (D-05, D-11, AMB-48)** | When the studio cancels a session, its bookings keep status `booked` and the session status records the cancellation. Q1 still lists the class, labelled cancelled, with how full it was. Q2 and Q3 ignore those bookings: the trainer did not teach the class, and the member did not come (Q2 changed 2026-12-12; before, it counted them). Seed and edge-case results are unchanged; a probe member with only a studio-cancelled class is now listed |
| **Zero activity** | This question *is* about absence. `NOT EXISTS` is true for a member with no booking rows at all, so **never-booked members are included automatically**. `NOT EXISTS` was chosen over `NOT IN` because `NOT IN` returns nothing if the subquery ever yields a NULL |
| **Window measured on the class date** | "Stopped coming" is about classes attended, not about when a booking was typed in (AMB-06) |
| **Later bookings (Phase 9, DEF-03)** | A member who, by 2025-02-28, had already booked a **later** class has not stopped coming, so is excluded (my decision, DEF-03). Before the fix, such a member was wrongly listed as "only cancelled bookings" |
| **Historical dates** | The plan column is the plan **on 2025-02-28**, from membership periods. A NULL plan means the member had left, which lets the owner tell "left" from "quietly stopped" |
| **Output** | Member, e-mail, plan on the reference date, last booked class, and a reason: `never booked`, `only cancelled bookings`, or `no booking in window` |
| **Result on `akoma`** | TEST FIXTURE member (never booked), Abena Osei and Kojo Anane (last class 2025-01-20 07:00) |
| **Wrong versions tested** | INNER JOIN + HAVING: the never-booked member is lost (2 rows). LEFT JOIN with the window filter in `WHERE`: 0 rows |

**Limitations**
- **It measures bookings, not visits.** A member who books every week and never turns up does not appear. This is the gap the
  attendance improvement closes: `akoma.attendance_by_member` flags "booked but never came" and "frequent no-shows" once registers are
  closed.
- The window is **fixed** to the 30 days up to 2025-02-28.
- "Never booked" means no booking made by the reference date, not ever.
- Members are "as of" the reference date through their bookings, not their join date, because `member.created_at` is the load
  date in this data. A member who joined after 28 Feb would appear as "never booked". With real join dates, add
  `m.created_at < <reference date + 1 day>`.

## Q4. A member's booking history, for a disputed charge

> Every booking Kwame Owusu has made, with the class, the time, and the plan he was on when he made it.

| Aspect | How it is answered |
|---|---|
| **Tables** | `member`, `booking`, `class_session`, `class_type`, `staff` (trainer), `membership_period`, `membership_plan` |
| **Main techniques** | Inner joins along mandatory foreign keys, and a **date-range join** `daterange(mp.start_date, mp.end_date, '[)') @> (b.booked_at AT TIME ZONE 'Africa/Accra')::date` |
| **Joins and filters** | `WHERE m.email = lower(btrim(:'member_email'))`, which defaults to `kwame.o@example.com`. **No status filter**: cancelled bookings are part of the history, and in a dispute the cancellation is often the point |
| **Historical dates** | "When he made it" means the plan is matched to the date the booking was **made** (`booked_at`, AMB-06), not the class date and not today's plan. The exclusion constraint `ex_membership_period_no_overlap` guarantees at most one matching period, so the join can never duplicate a booking |
| **Zero activity** | The membership period is a LEFT JOIN, so a booking made on a day with no recorded plan is still shown, with an empty plan. A history must never hide a booking. An unknown e-mail returns 0 rows, not an error |
| **Output** | Booking id, CSV booking id, member, booked at, class, trainer, class start, booking status, cancelled at, session status, plan code and name when booked |
| **Result on `akoma`** | 10 bookings. CSV 2, 6, 12 and 87 (3–7 Feb) were made on **PAY_AS_YOU_GO**. CSV 26, 40, 48, 51, 69 and 74 (10–25 Feb) were made on **MONTHLY**. Booking 95 (the refused duplicate) is absent. 26 is on the change day, so it is MONTHLY |
| **Why it matters** | Kwame is on MONTHLY today. Reading his current plan would suggest his 3–7 February classes were covered by a monthly fee, when he was paying per class |
| **Wrong versions tested** | Join to the current plan: all 10 show MONTHLY. No date condition: 20 rows (every booking doubled). Inclusive `BETWEEN`: booking 26 matches two plans |

**Limitations**
- **Migrated bookings have no real booking time.** The spreadsheet had none, so `booked_at` is the class start (AMB-06). For those rows
  "plan when made" equals the plan at class time. A Phase 9 edge test shows the difference with a booking made on 9 Feb for an 11 Feb
  class: PAY_AS_YOU_GO.
- **The price is not shown.** The price in force on that date can be looked up from `plan_price` (`DESIGN_RATIONALE.md` §6.4). The
  amount actually charged isn't stored, because charges are out of scope (AMB-16).

## Q5. Which plan was a member on, on a given date?

> For example, Yaa Boateng on 2025-02-01.

| Aspect | How it is answered |
|---|---|
| **Tables** | `member`, `membership_period`, `membership_plan` |
| **Main techniques** | A LEFT JOIN with a range-contains condition: `daterange(mp.start_date, mp.end_date, '[)') @> CAST(:'q5_on_date' AS date)` |
| **Parameters** | `q5_member_email` (default `yaa.b@example.com`) and `q5_on_date` (default `2025-02-01`), because the question says "on a **given** date" |
| **Historical dates** | `[)` means the start is included and the end excluded, and a NULL end means still open. That one expression handles both boundaries **and** the current period. On a change day only the new period contains the date, so the new plan applies (AMB-05) |
| **Zero activity** | It starts from the member, with a LEFT JOIN to periods. A known member with no plan on that date returns **one row with an empty plan**: "no plan" is a real answer. An unknown member returns 0 rows |
| **At most one row** | Guaranteed by the database (`ex_membership_period_no_overlap`), so no `DISTINCT`, `LIMIT 1` or "pick the latest" is needed. Any of those would only hide a data error |
| **Result on `akoma`** | Yaa Boateng on 2025-02-01: **MONTHLY**, period `[2025-01-20, 2025-02-14)`. Extra run: Kwame on 2025-02-09 gives PAY_AS_YOU_GO, the day before his change |
| **Boundaries tested** | 2025-01-19: no plan. 2025-01-20: MONTHLY (start included). 2025-02-13: MONTHLY. 2025-02-14: **CLASS_PACK** (end excluded). 2025-02-28: CLASS_PACK (open period) |
| **Wrong versions tested** | The current plan gives CLASS_PACK. `BETWEEN start_date AND end_date` on 2025-02-14 gives 2 plans. `start_date <= d AND end_date > d` gives 0 rows for an open period (`NULL > d` is not true) |

**Limitations**
- The answer before **2025-01-20** is always "no plan". The CSVs don't say when first plans started, and the seed assumes 2025-01-20
  (AMB-07, the weakest assumption in the model).

---

## How the queries were verified

| Phase | What was done | Result |
|---|---|---|
| 7 | Each query compared with hand-worked expected answers (`MODEL.md` §14). Wrong versions run to show what each design choice prevents | All match. Output (fresh build, 2026-12-12): `sql/results/business_queries_fresh_build_2026-12-12.txt` |
| 7 | Edge cases S1–S4 (`sql/tests/business_queries_edge_cases.sql`): cancellations, zero activity and privacy, date boundaries, one plan per date. Each scenario runs inside a rolled-back transaction | Output (fresh build, 2026-12-12): `sql/results/edge_cases_fresh_build_2026-12-12.txt`. Data identical before and after |
| 9 | The delivered file run unchanged. Every base answer **re-derived independently from the CSV files** and compared exactly. Edge data passed through every real trigger and constraint. All five queries run with the client in UTC+14 and UTC−11 | 46 PASS, 1 FAIL (DEF-03), 1 REVIEW. DEF-03 was fixed and retested. Final: **all PASS** (`process/VERIFICATION_REPORT.md` §7.4, §11) |

## Known limitations across all queries

- **Fixed reporting dates.** Q1–Q3 use the lab's reference date. Reusing them for another month means editing literals. A natural next
  step is to turn them into SQL functions with the period as a parameter, as the attendance reports already are. Q4 and Q5 already take
  parameters.
- **The Java layer does not run these queries.** They are run with psql. The Java DAOs cover `Member` and `ClassSession` CRUD only.
- **Provisional rules.** These choices are marked provisional in `MODEL.md` §13: the time zone (AMB-08), counting cancelled sessions
  (AMB-28), the Q3 window on the class date (AMB-06), and the first plan start (AMB-07). Each affects one clause if the owner decides
  otherwise.
