# Akoma Fitness Studio – Phase 2 Reconnaissance Report

Status: **draft for review** · Prepared: 2026-12-11 · Inputs: `README.md`, `BUSINESS_QUESTIONS.md`, `data/*.csv`, `REQUIREMENTS.md` (Phase 1 draft)

Labels used: **Confirmed** = seen directly in the files · **Suspected** = noticed, to verify in Phase 3 · **Assumption** = not stated anywhere · **Open** = needs a decision.

---

## 1. Repository overview

- Starter package for the Database Fundamentals lab. **No starter code** (README).
- Target database: **PostgreSQL** (README gives a Docker `postgres:17` setup).
- Reference date: **today = 2025-02-28**; "last month" = February 2025 (BQ).
- The CSVs are exports of today's spreadsheets and are **"messy on purpose"** (README).
- **Confirmed:** the folder is **not yet a git repository**. `MODEL.md` must be committed before any schema, and the commit time is checked (README), so git must be set up before modelling work is saved.

## 2. File inventory

| File | Lines | Role |
|---|---|---|
| `README.md` | 40 | Setup and list of deliverables |
| `BUSINESS_QUESTIONS.md` | 30 | One enforced rule + five questions + file notes |
| `data/class_bookings.csv` | 96 (95 records) | Bookings export |
| `data/plans.csv` | 4 (3 records) | Plan price list |
| `data/plan_changes.csv` | 4 (3 records) | Front-desk plan change log |
| `REQUIREMENTS.md` | 160 | Our Phase 1 requirements register (added during Phase 2) |
| `.gitignore`, `skills-lock.json`, `.agents/`, `.claude/` | – | AI-tool configuration; excluded by `.gitignore`; not project material |

## 3. CSV structure and column explanations

### `plans.csv` (3 records) – price list
| Column | Meaning | Values |
|---|---|---|
| `plan` | Plan code | MONTHLY, CLASS_PACK, PAY_AS_YOU_GO |
| `price_ghs` | Price in Ghana cedis | 200, 180, 25 |
| `billing` | Free-text billing unit | per month, per 10 classes, per class |

Current price only; no effective dates.

### `plan_changes.csv` (3 records) – plan change log
| Column | Meaning |
|---|---|
| `member_email` | Member identifier (the only one available) |
| `old_plan`, `new_plan` | Plan before / after (codes match `plans.csv`) |
| `changed_on` | **Date only**, 2025-01-25 to 2025-02-14 |
| `changed_by` | Free text: `Front desk (Esi)`, `Owner` |

### `class_bookings.csv` (95 records) – wide export
| Column | Meaning | Confirmed profile |
|---|---|---|
| `booking_id` | Booking identifier | 1–95, unique |
| `member_name` | Member name | 11 distinct |
| `member_email` | Member email | 12 distinct |
| `member_phone` | Phone (text) | 11 distinct |
| `current_plan` | Member's plan **today**, not at booking time (confirmed by BQ) | 3 codes |
| `class_name` | Class type | HIIT, Pilates, Spin, Strength, Yoga |
| `trainer` | Trainer, first name + initial | Comfort A., Daniel K., Priscilla O. |
| `class_capacity` | Maximum places | 8, 10, 12 |
| `class_datetime` | Session start, no end/duration | 20 distinct, Jan–Feb 2025 |
| `member_notes` | Free-form notes (incl. health information) | 6 distinct texts, 37 blank |

No other column has blank values.

## 4. Business questions analysis

| # | Business want | Sources | Key concepts | Special SQL handling |
|---|---|---|---|---|
| Rule | DB refuses any booking that overfills a session | bookings | session, capacity | Multi-row rule (beyond a column CHECK); concurrency; data already breaks it (BQ) |
| Q1 | Fill % for every Feb session, **incl. unbooked** | bookings | session, capacity | Outer join; count a booking column, not `*`; decimal division; half-open month range |
| Q2 | Trainers ranked by Feb bookings | bookings | trainer, booking | Tie handling (RANK / DENSE_RANK / ROW_NUMBER); include zero-booking trainers? |
| Q3 | Members with no booking in last 30 days, **incl. never booked** | bookings | member, activity window | Outer join or NOT EXISTS; avoid NOT IN with NULLs; filter placement; window definition |
| Q4 | Kwame's full history with **plan at booking** | bookings + plan_changes | identity, booking, plan period | Point-in-time join; same-day boundary (2025-02-10); no "booked at" time; duplicate/case identity |
| Q5 | Plan on a given date (Yaa, 2025-02-01) | plan_changes + current plan | plan period | Rebuild periods from `old_plan`; open-ended current period; unknown first start date |

**Key insight:** Q1 and Q3 need sessions and members that exist **without bookings**. A bookings export can't hold those, so the schema must model them separately and the seed data must add examples.

## 5. Relationship clues between data sources

Checked as "if you know A, you always know B" (no exceptions in the sample):

| A | → B | Suggests |
|---|---|---|
| `member_email` | name, phone, current plan, notes | Member entity |
| `class_name` | trainer, capacity | Class type, **or** a sample coincidence |
| `class_datetime` | class_name | 20 sessions |
| plan columns (both files) | `plans.plan` | Plan entity |
| `plan_changes.member_email` | booking emails | Only link between files is a text email |

Cross-file check (confirmed): each member's `current_plan` equals the `new_plan` of their latest change (Kwame, Yaa, Akosua).

## 6. Comparison with Phase 1 requirements

- **Supported:** FR-02, FR-06, FR-07, FR-08, FR-10, FR-18, DC-04; named people for FR-20/22/23.
- **Partly supported:** FR-01 (no ID; email case), FR-03/04 · BR-03 · NFR-07 (no first-plan start dates), FR-17 (free-text `changed_by`), NFR-08 (date vs date-time), BR-07 (text links).
- **Not in data (schema + seed must provide):** FR-05/BR-11 price history, FR-09/NFR-16/BR-05 virtual flag, FR-11 booking timestamp, FR-14 cancellation, FR-15/16/NFR-09 audit, FR-19/21 empty sessions and never-booked members, BR-13 (no durations).

## 7. Missing information and uncertainties (Open – not resolved)

| ID | Issue | Evidence |
|---|---|---|
| U-01 | Are rooms in scope? | Rubric mentions "room booked twice"; no room data; NFR-17 avoids physical location |
| U-02 | FR-17 status: C or higher? | `changed_by` exists in `plan_changes.csv`; brief names only price and booking changes |
| U-03 | "Front desk's log" vs `Owner` entry | BQ wording vs `plan_changes.csv` row 2 |
| U-04 | Is "Front desk (Esi)" the member Esi Quaye? | Free-text name only |
| U-05 | Capacity on class type or session? | Constant per class type in sample; FR-08 puts it on the session |
| U-06 | Are charges/payments in scope? | Brief mentions disputed charges; no FR, no data |
| U-07 | Which plan applies on a change day? | `changed_on` has no time; Kwame booking 2025-02-10 12:00 |
| U-08 | Q3: class date or booking date; window boundaries | No booking timestamp |
| U-09 | When did each member's first plan start? | No join dates |
| U-10 | Class duration / end time | Not in data; needed for overlap rules |
| U-11 | Are all current sessions in-person? | Assumption; no flag |
| U-12 | Ambiguity register (A-02, B-06, D-09) | Referenced in REQUIREMENTS.md; not found in folder |

## 8. Risks to investigate in Phase 3

These are **targets, not findings**.

| Risk | What to check | Suspected lead |
|---|---|---|
| Over-capacity | Bookings per session vs capacity | Strength 2025-02-07 12:00: rows 86–94 (9 rows, capacity 8). BQ confirms *a* class breaks the rule |
| Duplicates | Same member + session twice; case/whitespace variants | Booking 95 `KWAME.O@…` vs booking 6, same Pilates session |
| Missing values | Blanks per column; blank vs "no note" meaning | Only `member_notes` (37) seen blank |
| Invalid references | Plan codes not in `plans.csv`; change-log emails not in bookings | None seen at structural level; verify formally |
| Inconsistent identifiers | Email case, phone formats, name spellings, trainer naming | 12 emails vs 11 names/phones |
| Inconsistent dates | Formats, ordering, out-of-range dates, date vs date-time | Rows 84–85 (January) at file end |
| Historical plans | `current_plan` vs plan at booking time; gaps/overlaps when periods are rebuilt | Kwame Feb 3–7 rows show MONTHLY; log says PAY_AS_YOU_GO until 2025-02-10 |
| Sensitive data | Health details in notes | Pregnancy, asthma, knee injury notes |

## 9. Recommended next steps

1. **Initialise git** and commit the current files (sources unchanged) so later commit times are meaningful.
2. **Create the ambiguity log** (U-01 to U-12 plus A-02, B-06, D-09) with a decision and reason for each.
3. **Phase 3:** run each check in section 8 and record evidence (row IDs, counts).
4. Load the CSVs as-is into PostgreSQL **staging tables** (all text columns) so checks can be run in SQL without touching the source files.
5. Work out expected answers to Q1–Q5 **by hand** (RR-04) for use as test cases later.
6. Update `REQUIREMENTS.md` statuses once the open items are decided.
