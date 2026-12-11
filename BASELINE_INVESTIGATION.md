# Akoma Fitness Studio – Phase 3 Baseline Investigation Report

Status: **investigation complete – awaiting review** · Prepared: 2026-12-11 · Inputs: `data/*.csv`, `README.md`, `BUSINESS_QUESTIONS.md`, `REQUIREMENTS.md`, `RECONNAISSANCE.md`

Labels used:

- **CONFIRMED** – directly supported by a query (or command) that was executed, with the result quoted.
- **UNVERIFIED** – not yet checked, or not enough evidence.
- **ASSUMPTION** – a temporary interpretation that needs confirmation.
- **QUESTION** – the business or reviewer must clarify.

All SQL is saved in `investigation/sql/` and is read-only (`SELECT` only). References such as *04e Q7* mean
file `04e_relationships.sql`, query Q7.

---

## 1. Investigation environment

| Item | Value | Label |
|---|---|---|
| Database server | PostgreSQL **18.7**, native Windows service `postgresql-x64-18`, port **5432**, server encoding **UTF8** | CONFIRMED (`SELECT version()`, `SHOW port`, `\l`) |
| Client | psql 18.7, `C:\Program Files\PostgreSQL\18\bin\psql.exe` (not on PATH; per-window `Set-Alias`) | CONFIRMED |
| Deviation from README | README suggests Docker `postgres:17` with password `lab`; the existing native install was used instead (it already occupies port 5432) | CONFIRMED (decision) |
| Scratch database | `akoma_scratch` – comment *"Phase 3 scratch: raw CSV investigation only. Not production. Safe to drop."* | CONFIRMED |
| Raw schema | `raw` – all columns `text`, no keys, no constraints, no cleaning in place | CONFIRMED (`\dn+`) |
| Production schema | Not created (out of scope for Phase 3) | CONFIRMED (by design) |
| Source folder | `...\Labs\db\db-fundamentals-a-akoma-fitness-studio\data\` | CONFIRMED |
| Version control | Folder is not a git repository (also noted in Phase 2) | CONFIRMED |

**Why a separate scratch database:** raw rows must load even when they break business rules (a production
constraint would reject the evidence), the production database must start empty so its scripts can be run on an
empty database (NFR-14), and the scratch database can be dropped in one command.

**Raw vs production data:** raw data is the CSV content exactly as supplied, stored as text with no rules;
production data will be typed, normalised and constrained so the business rules hold.

## 2. Imported datasets and row counts

Import method: `\copy raw.<table> (<columns>) FROM 'data/<file>.csv' WITH (FORMAT csv, HEADER match, ENCODING 'UTF8')`.
Every table has an extra `load_row_no` identity column (file line = `load_row_no + 1`); no source value was changed.

| Dataset | File lines | Records (PowerShell `Import-Csv`) | `COPY` reported | `count(*)` | Label |
|---|---|---|---|---|---|
| `raw.plans` | 4 | 3 | `COPY 3` | 3 | CONFIRMED |
| `raw.plan_changes` | 4 | 3 | `COPY 3` | 3 | CONFIRMED |
| `raw.class_bookings` | 96 | 95 | `COPY 95` | 95 | CONFIRMED |

Import integrity checks (all CONFIRMED):

- File structure: no byte-order mark, Windows (CRLF) line endings, pure ASCII, every `class_bookings` record has 10 fields, no quoted value spans lines.
- `HEADER match` verified every header name against the column list.
- Trailing carriage returns in the last column: **0** in all three tables.
- Notes containing commas (quoted fields): **32** in PostgreSQL = **32** in PowerShell `Import-Csv`.
- Empty `member_notes`: **37** loaded as NULL, **0** as empty string (the file has 37 blank, 0 `""`).
- Leading zeros on phone numbers preserved (e.g. `0244000111`).
- Two failed connection attempts (empty password, wrong password) were refused before any SQL ran; the retries produced the counts above, not double counts.

**Source preservation – SHA-256 baseline (taken before import):**

| File | SHA-256 | Re-checked after import |
|---|---|---|
| `class_bookings.csv` | `efd7b1a94a2e66e6b1c431f8f979a920bf82705909b526a89d0a93c08fe16ce3` | Match – CONFIRMED |
| `plan_changes.csv` | `6f485281a957a6e77b9f5de91ae2b28a021b5e44065767445d79bea9d5ce09f2` | Match – CONFIRMED |
| `plans.csv` | `cbdb1c5491f8aef110554aa8b51c635701dbaf9a017e00e1b2dc522bec20fe12` | Match – CONFIRMED |
| Final check at end of Phase 3 (after all queries) | all three unchanged | Match – CONFIRMED |

## 3. Initial data profiling results

| Area | Result | Evidence | Label |
|---|---|---|---|
| `booking_id` | All whole numbers, **1–95, no gaps** | 04c Q1–Q3 | CONFIRMED |
| `class_capacity` | Only **8** (42 rows), **10** (27), **12** (26); all valid positive integers | 04c Q4 | CONFIRMED |
| `class_datetime` | All 95 in one format `YYYY-MM-DD HH:MI`, all valid; range **2025-01-20 07:00 → 2025-02-27 07:00**; 20 distinct values | 04c Q5–Q7 | CONFIRMED |
| Timetable | Monday–Friday only, at 07:00, 12:00 and 18:00 only | 04d Q6 | CONFIRMED |
| `changed_on` | All 3 valid ISO dates; **not** in chronological file order (row 3 = 2025-01-25) | 04c Q8 | CONFIRMED |
| `price_ghs` | All valid positive numbers (200, 180, 25) | 04c Q9 | CONFIRMED |
| Emails | All 95 well-formed | 04c Q10 | CONFIRMED (format only) |
| Phones | All 95 are 10 digits, one format | 04c Q11 | CONFIRMED |
| Plans used | `CLASS_PACK` 34, `MONTHLY` 47, `PAY_AS_YOU_GO` 14 | 04d Q1 | CONFIRMED |
| Classes | HIIT 14, Pilates 21, Spin 13, Strength 21, Yoga 26 | 04d Q2 | CONFIRMED |
| Trainers | Comfort A. 47, Daniel K. 27, Priscilla O. 21 | 04d Q3 | CONFIRMED |
| Sessions | One class per date-time → **20 sessions** (1 in January, 19 in February) | 04e Q1, 05 Q1–Q2 | CONFIRMED |
| Session attributes | Each session has exactly one trainer and one capacity; in this data, trainer and capacity are constant per class type | 04e Q2–Q3 | CONFIRMED (sample only) |
| Members | **11** members: 12 exact emails − 1 case variant = 11 names = 11 phones | 04e Q4 | CONFIRMED |
| Plan changes | 3 changes, one per member (Kwame, Yaa, Akosua); no change to the same plan | 04d Q7, 04e Q12 | CONFIRMED |
| Who changed plans | `Front desk (Esi)` ×2, `Owner` ×1 – free text | 04d Q8 | CONFIRMED |
| File order | Rows 1–83 are in chronological order (2025-02-03 → 2025-02-27). Rows **84–95** break the order: 84–85 = the only January session (Yoga 2025-01-20: Kojo Anane, Abena Osei), 86–94 = the entire over-capacity Strength 2025-02-07 session, 95 = Kwame's duplicate Pilates 2025-02-04 booking. Row count still 3 / 3 / 95. | 06 Q1–Q3, 05 Q5 | CONFIRMED |
| Why rows 84–95 are out of order | Appended to the export after the main block (a later batch of entries) | – | ASSUMPTION |

## 4. Duplicate and missing-value findings

| Check | Result | Evidence | Label |
|---|---|---|---|
| Duplicate `booking_id` | None | 04a Q2 | CONFIRMED |
| Missing / blank `booking_id` | 0 / 0 | 04a Q3 | CONFIRMED |
| Rows identical apart from `booking_id` (exact match) | None | 04a Q4 | CONFIRMED |
| Same member, same session (exact email) | None – **superseded** by the case-insensitive check below | 04a Q5 | CONFIRMED, but incomplete |
| Same member, same session (case-insensitive email) | **1: Kwame Owusu, Pilates 2025-02-04 12:00, bookings 6 and 95** | 04e Q7 | CONFIRMED → DQ-02 |
| Duplicate plan codes / plan-change records | None | 04a Q6a–Q6b | CONFIRMED |
| Spelling variants (case, spaces, punctuation) | **1: `kwame.o@example.com` vs `KWAME.O@example.com`**; none in names, plans, classes, trainers | 04d Q4–Q5 | CONFIRMED → DQ-01 |
| Missing / blank / padded values | None in any column except `member_notes` | 04b Q1–Q4 | CONFIRMED |
| `member_notes` | **37 of 95 NULL**, 58 filled | 04b Q1 | CONFIRMED |
| Meaning of empty notes | "Nothing to note" rather than "note lost" | – | ASSUMPTION |

## 5. Referential integrity concerns

| Check | Result | Evidence | Label |
|---|---|---|---|
| `class_bookings.current_plan` → `plans.plan` | All match | 04e Q8 | CONFIRMED |
| `plan_changes.old_plan` / `new_plan` → `plans.plan` | All match | 04e Q9 | CONFIRMED |
| `plan_changes.member_email` → bookings | All 3 found (exact and case-insensitive) | 04e Q10 | CONFIRMED |
| Member identity by email | Breaks under exact matching because of booking 95 | 04d Q4, 04e Q4 | CONFIRMED → DQ-01 |
| Plan at time of booking | Not recorded; `current_plan` shows today's plan on every past booking | 04e Q11 | CONFIRMED → DQ-04 |
| Plan-change chains | Each member has only one change; members' plans before their first change are unknown | 04e Q12 | CONFIRMED / UNVERIFIED |
| Members with no bookings | Cannot exist in the data – members are only recorded through bookings | structure | CONFIRMED limitation |
| Sessions with no bookings | Cannot exist in the data – sessions are only recorded through bookings | structure | CONFIRMED limitation → DQ-07 |

## 6. Capacity investigation

**Definitions used**

| Term | Definition | Basis | Label |
|---|---|---|---|
| Session | `class_name` + `class_datetime` | 04e Q1–Q2: one class, one trainer, one capacity per date-time | CONFIRMED |
| Capacity | `class_capacity` on that session's rows | 04c Q4: valid integers; 04e Q2: never contradictory within a session | CONFIRMED |
| Booking | Every row of `raw.class_bookings` | BQ calls the file "the bookings export"; no status/cancellation column exists | ASSUMPTION |

**Result (05 Q1–Q4):** of 20 sessions, **exactly one** is over capacity; none is exactly full. All 95 rows are
accounted for (20 sessions, 95 rows – 05 Q2).

| Session | Trainer | Capacity | Booking rows | Distinct members | Over by | Fill | Label |
|---|---|---|---|---|---|---|---|
| **Strength, 2025-02-07 12:00** | Priscilla O. | **8** | **9** | **9** | **1** | **112.5%** | CONFIRMED |

- Rows and distinct people are both 9, so the over-fill is **nine different people** in eight places, not a double count.
- Bookings involved: `booking_id` 86–94 (file lines 87–95): Akosua Mensah, Kwame Owusu, Yaa Boateng, Kofi Adjei, Efua Sarpong, Nana Asante, Ama Darko, Yaw Antwi, Esi Quaye.
- By `booking_id` order, **booking 94 (Esi Quaye)** is the 9th place. **ASSUMPTION:** lower ID = booked earlier; there is no booking timestamp, so which booking actually overfilled the class cannot be proven.
- This reproduces the Phase 2 lead (rows 86–94) and matches BQ: *"The data you were given already contains a class that breaks this rule."*

**Pilates 2025-02-04 12:00** (capacity 8): 6 booking rows but 5 people (Kwame twice, bookings 6 and 95) – **not**
over capacity, 2 places left (05 Q1, Q6). The double booking is a separate issue (DQ-02).

## 7. Confirmed data-quality issues

| ID | Issue | Dataset | Identifier | Actual value | Expected rule | Label |
|---|---|---|---|---|---|---|
| **DQ-03** | **Session over capacity** | `class_bookings` | Strength 2025-02-07 12:00; bookings 86–94 | 9 bookings, capacity 8 | Bookings ≤ capacity (BR-01, FR-12) | CONFIRMED |
| DQ-01 | Inconsistent email capitalisation | `class_bookings` | booking 95 | `KWAME.O@example.com` | One spelling per member (`kwame.o@example.com`) | CONFIRMED |
| DQ-02 | Member double-booked into one session | `class_bookings` | bookings 6 and 95 | Kwame ×2 in Pilates 2025-02-04 12:00 | One place per member per session | CONFIRMED |
| DQ-04 | Booking rows show today's plan, not the plan at the time | `class_bookings` vs `plan_changes` | Kwame (5 bookings before 2025-02-10), Yaa (4 bookings before 2025-02-14) | `MONTHLY` / `CLASS_PACK` | Plan at the booking date (`PAY_AS_YOU_GO` / `MONTHLY`) | CONFIRMED |
| DQ-05 | Member and class details repeated on every booking row (95 copies of capacity, trainer, name, phone, notes) | `class_bookings` | all rows | – | Each fact stored once | CONFIRMED (structure); no contradictions found yet other than DQ-01 |
| DQ-06 | Audit gaps | both | – | No `booked_at`, `booked_by` or status on bookings; `changed_by` is free text | Who changed what and when must be known | CONFIRMED |
| DQ-07 | Unbooked sessions and never-booked members are invisible | `class_bookings` | – | Sessions/members exist only through bookings | BQ1 needs unbooked sessions; BQ3 needs never-booked members | CONFIRMED limitation |

Other observations (not defects on their own): no time zone on `class_datetime` (QUESTION); `plan_changes` not
in date order (queries must sort by `changed_on`); `class_bookings` rows 84–95 are not in date order either, so file order and `booking_id` order are not reliable time orders; notes contain health information (e.g. knee injury, asthma – seen in the import spot check).

## 8. Evidence and SQL queries

### DQ-03 – Over capacity (05 Q3)

```sql
SELECT class_name, class_datetime,
       min(class_capacity)::int                              AS capacity,
       count(*)                                              AS booking_rows,
       count(*) - min(class_capacity)::int                   AS over_by,
       count(DISTINCT lower(member_email))                   AS distinct_members,
       string_agg(booking_id, ', ' ORDER BY booking_id::int) AS booking_ids
FROM raw.class_bookings
GROUP BY class_name, class_datetime
HAVING count(*) > min(class_capacity)::int
ORDER BY class_datetime;
```

```
 class_name |  class_datetime  | capacity | booking_rows | over_by | distinct_members |            booking_ids
------------+------------------+----------+--------------+---------+------------------+------------------------------------
 Strength   | 2025-02-07 12:00 |        8 |            9 |       1 |                9 | 86, 87, 88, 89, 90, 91, 92, 93, 94
(1 row)
```

Supporting: 05 Q1 (all 20 sessions, one `OVER CAPACITY`), 05 Q4 (9 distinct members), 05 Q5 (exact rows; booking 94 flagged as 9th by ID).

**Why it matters:** nine members were promised eight places; this is the failure the owner says must never happen, and the production database must make it impossible (FR-12, NFR-04).

### DQ-01 – Email capitalisation (04d Q5)

```sql
SELECT load_row_no, booking_id, member_email
FROM raw.class_bookings
WHERE member_email <> lower(member_email);
```

```
 load_row_no | booking_id |    member_email
-------------+------------+---------------------
          95 | 95         | KWAME.O@example.com
(1 row)
```

**Why it matters:** exact matching treats booking 95 as a different member, breaking Kwame's booking history (BQ4) and hiding DQ-02.

### DQ-02 – Double booking (04e Q7)

```sql
SELECT lower(member_email) AS member_email_ci, class_name, class_datetime,
       count(*) AS bookings,
       string_agg(booking_id, ', ' ORDER BY load_row_no) AS booking_ids
FROM raw.class_bookings
GROUP BY lower(member_email), class_name, class_datetime
HAVING count(*) > 1;
```

```
   member_email_ci   | class_name |  class_datetime  | bookings | booking_ids
---------------------+------------+------------------+----------+-------------
 kwame.o@example.com | Pilates    | 2025-02-04 12:00 |        2 | 6, 95
(1 row)
```

**Why it matters:** one member occupies two of eight places and could be charged twice; the exact-match check (04a Q5) missed it.

### DQ-04 – Plan history lost (04e Q11)

Query: latest plan change per member (`DISTINCT ON … ORDER BY changed_on DESC`) joined to that member's
bookings, counting bookings before and after the change. Full text in `investigation/sql/04e_relationships.sql`.

```
   member_email_ci    | changed_on | plan_after_latest_change | current_plan_in_bookings | bookings_before_change | bookings_on_or_after_change
----------------------+------------+--------------------------+--------------------------+------------------------+-----------------------------
 akosua.m@example.com | 2025-01-25 | MONTHLY                  | MONTHLY                  |                      0 |                          11
 kwame.o@example.com  | 2025-02-10 | MONTHLY                  | MONTHLY                  |                      5 |                           6
 yaa.b@example.com    | 2025-02-14 | CLASS_PACK               | CLASS_PACK               |                      4 |                           4
```

**Why it matters:** BQ4 (plan Kwame was on for each booking) and BQ5 (Yaa's plan on 2025-02-01) cannot be answered from bookings alone; 9 past bookings show the wrong plan for their date.

### Script index

| Script | Purpose |
|---|---|
| `04a_counts_and_duplicates.sql` | Row counts, duplicate IDs and rows |
| `04b_missing_values.sql` | NULL / blank / padded values per column |
| `04c_formats.sql` | Number, date, email and phone validity |
| `04d_unexpected_values.sql` | Value lists, spelling variants, timetable |
| `04e_relationships.sql` | Session and member consistency, cross-table references, plan history |
| `05_capacity.sql` | Capacity rule |
| `06_closing_checks.sql` | January rows / file order, final row counts |

Final source check (PowerShell `Get-FileHash .\data\*.csv -Algorithm SHA256`), after every query: all three hashes equal the baseline in section 2 – **CONFIRMED**.

## 9. Unresolved questions

| ID | Item | Label |
|---|---|---|
| Q-01 | Does every row in the export represent a live booking, or could some be cancelled or no-shows? (no status column) | QUESTION |
| Q-02 | Which of bookings 86–94 actually overfilled Strength 2025-02-07 – i.e. who booked last? (no timestamp) | QUESTION |
| Q-03 | Is booking 95 a duplicate entry to be voided, or did Kwame genuinely book two places (e.g. for a guest)? | QUESTION |
| Q-04 | What did the studio do on 2025-02-07: did nine people attend, or was one turned away? | QUESTION |
| Q-05 | Time zone of `class_datetime` (presumably local Ghana time, UTC+0) | QUESTION |
| Q-06 | Does an empty `member_notes` mean "nothing to note"? | ASSUMPTION |
| Q-07 | Which plan applies on the day of a change? (`changed_on` has no time; Kwame has a booking on 2025-02-10 – Phase 2 U-07) | QUESTION |
| Q-08 | What plan was each member on before their first recorded change, and since when? (Phase 2 U-09) | UNVERIFIED |
| Q-09 | Is capacity a property of the class type or of each session? Constant per type in this sample only (Phase 2 U-05) | QUESTION |
| Q-10 | Were other February sessions run with zero bookings? | UNVERIFIED |
| Q-11 | Is "Esi" in `Front desk (Esi)` the member Esi Quaye? (Phase 2 U-04) | QUESTION |
| Q-12 | Why were rows 84–95 (January session, the whole over-capacity session, the duplicate) added after the main block? Were they entered later or by a different process? | QUESTION |
| Q-13 | Kojo Anane and Abena Osei appear in the January session; whether they have any later booking (relevant to BQ3, "quietly stopped coming") has not been queried | UNVERIFIED |

## 10. Recommendations for Phase 4

These are design inputs, not production DDL.

1. **Make over-capacity impossible in the database** (DQ-03): enforce capacity per session inside PostgreSQL, and make it safe when two requests race for the last place (NFR-04). A simple column `CHECK` cannot do this, because the rule spans many rows.
2. **Separate the entities** the export flattens (DQ-05): members, plans, class types, trainers, sessions, bookings – each fact stored once.
3. **Give sessions their own table** (DQ-07), so sessions with zero bookings exist (BQ1) and the coming virtual/in-person distinction has a home.
4. **One place per member per session** (DQ-02): a uniqueness rule on (session, member).
5. **Case-insensitive member identity** (DQ-01): emails must be unique regardless of capitalisation.
6. **Keep plan history with effective dates** (DQ-04) so "which plan on date X" (BQ4, BQ5) is a query, not a guess; decide the change-day rule (Q-07).
7. **Close the audit gaps** (DQ-06): booking time, who booked/changed, booking status (cancellation keeps the record – FR-13/14), and a log of price and booking changes.
8. **Decide how the bad rows are migrated** – a business decision, not a silent fix: the 9th Strength booking (Q-02, Q-04) and booking 95 (Q-03). The seed data should keep one over-capacity attempt as a **test case** that the new schema must reject.
9. **Treat notes as sensitive** (health information) when deciding relational vs document store.
10. **Initialise git** and commit the unchanged CSVs and `investigation/` before modelling work (Phase 2 recommendation, still open).
