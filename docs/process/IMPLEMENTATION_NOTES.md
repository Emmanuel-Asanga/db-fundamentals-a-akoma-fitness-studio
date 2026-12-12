# Akoma Fitness Studio – Phase 6 Implementation Notes

Phase 6: Physical Database Implementation · Started 2026-12-11 · Target: PostgreSQL 17 (`postgres:17` Docker image, see README)

> **Phase 10 note (2026-12-12).** This file records Phase 6 as built on 2026-12-11. Since then: the target was PostgreSQL 18.7 (not 17);
> Phase 9 added rules for DEF-01, DEF-02 and DEF-05 (AK010, more triggers); the attendance improvement added 2 tables, 5 foreign keys and
> AK011 (13 tables, 26 FKs: 25 RESTRICT + 1 NO ACTION); owner decisions added name-length limits. Current state:
> [`docs/DESIGN_RATIONALE.md`](../DESIGN_RATIONALE.md), [`docs/TESTING.md`](../TESTING.md). The reviewer approval in §0 is still recorded
> as verbal only.

## Status summary (2026-12-11)

| Activity | Status | Key evidence |
|---|---|---|
| 1 Review approved design | Done | MODEL.md approval reported by student 15:53; **written reviewer feedback still to be added to the repo** |
| 2 Plan structures and types | Done | sec. 2; decisions Q1-Q4 |
| 3 Tables and relationships | Done | 11 tables, 21 FKs (20 RESTRICT, 1 NO ACTION), 0 CASCADE |
| 4 Constraints and business rules | Done | capacity lock-and-count; concurrent race: B waited 6.3-6.4 s then AK001 |
| 5 History and audit | Done | history never deleted; audit on 10 tables; least privilege |
| 6 Indexes | Done | 4 indexes; plans with/without on 20,000 bookings |
| 7 Seed data | Done | 93 bookings committed; 94 (over capacity) and 95 (duplicate) refused by the database and preserved in `legacy` |
| 8 Verification | Done | `db/tests/results/verification_2026-12-11_1713.txt` - 15/15 PASS |
| 9 Documentation | Done | `db/README.md`, this file |

Open items: reviewer to see DEV-01 and DEV-02 (sec. 11); owner decisions still provisional: AMB-08 time zone, AMB-24 audit scope,
AMB-25 notes access/retention period, AMB-27 phone; IMP-01 (no family/guest booking) to confirm with the owner.

## Decision and code index

| ID | Decision | Section |
|---|---|---|
| Q1 | Email stored lower-case + UNIQUE | 2.4 |
| Q2 / DEV-01 | Email NULL only when anonymised | 2.4, 11 |
| Q3 | Legacy import may record past bookings/prices (admin + system actor only) | 2.4, 4.3, 5.1 |
| Q4 | `delivery_mode` has no default | 2.4 |
| DEV-02 | Staff role `general` for teaching-only trainers | 11 |
| IMP-01 | Members book/cancel only their own place | 10 |
| IMP-02 | Audit never stores member name/email/phone | 10 |
| IMP-03 | `booked_at` / `recorded_at` stamped by the database; `cancelled_at` too since Phase 9 (DEF-05) | 10 |
| AK001-AK011 | Business-rule error codes (AK010 added in Phase 9, AK011 with attendance; AK012-AK014 were added later, on 2026-12-12, see `db/README.md`) | `db/README.md` sec. 4 |

## 0. Approval status – read first

| Date | Event |
|---|---|
| 2026-12-11 15:49 | Phase 6 started before the review, on the student's instruction. No reviewer feedback was in the repository at that point |
| 2026-12-11 15:53 | **Student reports that the reviewer approved `MODEL.md`** (ERDs, ambiguity log and §15 decisions as submitted) |

Evidence: approval reported verbally by the student; **written reviewer feedback not yet added to the repository**.
Action: add the reviewer's feedback (message, notes or `REVIEW_FEEDBACK.md`) before the live review so the approval is traceable.

Implementation follows `MODEL.md` as submitted. Any later reviewer change is applied to the DDL and logged in §11.
Open ambiguities that approval does not resolve (owner decisions): AMB-08 time zone, AMB-24 audit scope, AMB-25 notes access/retention,
AMB-27 email/phone – implemented with the provisional choices in MODEL §13.

## 1. Activity 1 – Approved design confirmed against MODEL.md

| Item | Source in MODEL.md | Summary |
|---|---|---|
| Entities (11) | §6 | member, staff, trainer, membership_plan, plan_price, membership_period, class_type, class_session, booking, audit_log, member_note |
| Keys | §6, §12.2 | Surrogate PKs; natural keys UNIQUE; trainer PK = staff PK |
| FKs | §6.2 | All refuse deletion; no CASCADE |
| Cardinalities | §7 | As listed; capacity, one-plan-at-a-time and trainer no-overlap are rules, not cardinalities |
| History | §8 | Half-open membership periods; dated prices (no end date, no back-dating); bookings never deleted, one-way status |
| Capacity | §9 | Lock the session row, then count (option A); stored counter is the fallback |
| Audit | §6.1, §8, AUD-* | Separate log; exactly one actor; no FK on record_id; never note content |
| Virtual | §10 | One session table + delivery_mode + join details required iff virtual |
| Notes | §11 | Relational, separate restricted schema, mandatory category, append-only |
| Open decisions | §13, §15 | AMB-08 (time zone), AMB-24 (audit scope), AMB-25 (notes access/retention), AMB-27 (email/phone) |

**Implementation issue raised in Activity 1 (needs a decision before seed loading):** AMB-36 forbids bookings into sessions that have
started, and AMB-38 forbids back-dated prices – yet every migrated booking and price is in the past. A controlled, audited legacy-import
path is required (see §2.7 Q3).

## 2. Activity 2 – Physical structure plan

### 2.1 Cross-cutting type decisions

| Kind of value | PostgreSQL type | Why | Rejected alternatives |
|---|---|---|---|
| Surrogate keys | `bigint GENERATED ALWAYS AS IDENTITY` | SQL-standard auto-numbering; `ALWAYS` stops anyone typing their own id by accident; `bigint` never runs out and maps to Java `long` | `serial` (older, PostgreSQL-only, sequence not owned as cleanly); `uuid` (no benefit for one database; harder to read in the demo and in evidence) |
| Foreign keys | `bigint` | Must match the referenced key's type | – |
| Calendar dates (plan periods, price effective date) | `date` | The business decides plans and prices by whole day (AMB-05); a time would invite "which hour?" ambiguity | `timestamptz` (false precision) |
| Moments in time (class start/end, booked/cancelled/recorded/changed at) | `timestamptz` | Stores an absolute instant; virtual members may be in other time zones (AMB-08). Displayed in the session's zone `Africa/Accra` (UTC+0) | `timestamp` without zone (ambiguous once anyone is outside Ghana) |
| Money | `numeric(10,2)`, column suffix `_ghs` | Exact decimal – floats cannot store 0.10 exactly and drift when summed; currency stated in the name | `real`/`double precision` (rounding errors); `money` type (depends on server locale) |
| Flags | `boolean NOT NULL` | Exactly true/false; NOT NULL removes a third "unknown" state | `char(1)` 'Y'/'N' |
| Status fields | `text` + `CHECK (status IN (...))` | Readable values, easy to extend (status is the planned extension point for attendance – MODEL §12.3) by replacing one constraint; maps to a Java `String`/enum | PostgreSQL `ENUM` type (values cannot be removed, renaming is awkward); lookup table (extra join for 2–3 fixed values) |
| Free text (names, descriptions, notes) | `text` + `CHECK (btrim(col) <> '')` | PostgreSQL stores `text` and `varchar(n)` the same way; an arbitrary limit adds nothing. The CHECK refuses empty or whitespace-only values | `varchar(255)` (arbitrary limit) |
| Small counts (capacity, minutes) | `integer` + range CHECK | Simple, maps to Java `int` | `smallint` (saves nothing at this size, awkward in JDBC) |
| Audit old/new values | `jsonb` | One log serves many tables with different columns (MODEL §12.4 exception) | One audit table per business table (many tables, same purpose) |

**Optional attributes:** an optional column is `NULL` when the fact does not apply or is unknown. Empty strings are refused by CHECK,
so "no phone" has exactly one representation (`NULL`), never both `NULL` and `''`.

**Time ranges:** start/end pairs stay as two columns (simple for SQL and JDBC). Overlap rules use range *expressions*
(`daterange(start_date, end_date, '[)')`, `tstzrange(starts_at, ends_at, '[)')`) inside EXCLUDE constraints. `'[)'` = start
included, end excluded – the half-open convention from MODEL §8.2. A `NULL` end in a range means "no end yet" (unbounded).

**Schemas:** `akoma` (operational tables), `akoma_private` (member_note only – restricted access, MODEL §11). Raw CSV staging
for seed loading will get its own schema in Activity 7.

**Naming:** tables singular snake_case as in the logical ERD. Constraints are named so errors are readable in Java and in evidence:
`pk_<table>`, `fk_<table>_<column>`, `uq_<table>_<what>`, `ck_<table>_<rule>`, `ex_<table>_<rule>`.

**Referential actions (preview, justified fully in Activity 3):** every FK `ON DELETE RESTRICT ON UPDATE RESTRICT`. History must
never be deleted (MODEL §6.2), so nothing history points at can be deleted; surrogate keys never change, so updates of a key are refused.

**Extension:** `btree_gist` – lets one EXCLUDE constraint combine "same member/trainer" (`=`) with "time ranges overlap" (`&&`).
Ships with PostgreSQL; must be enabled once per database.

### 2.2 Table plans

Legend: **NN** NOT NULL · **D** default · constraints are database-enforced unless marked *(trigger/function – Activity 4/5)*.

#### akoma.staff
| Column | Type | NN | Default | Constraints / notes |
|---|---|---|---|---|
| staff_id | bigint identity | ✓ | identity | PK |
| full_name | text | ✓ | – | not blank |
| role | text | ✓ | – | CHECK in ('owner','manager','front_desk','system'); "trainer" is not a role (MODEL §12.3 fix 1) |
| is_active | boolean | ✓ | true | |
| created_at | timestamptz | ✓ | now() | |

Extra: partial UNIQUE index – at most one `system` row ("Legacy import"). Justification: AMB-29 identity must be unambiguous.

#### akoma.trainer
| Column | Type | NN | Default | Constraints / notes |
|---|---|---|---|---|
| trainer_id | bigint | ✓ | – | PK **and** FK → staff (1 — 0..1). Not an identity: its value is the staff id |
| is_active | boolean | ✓ | true | "currently teaching" |

#### akoma.member
| Column | Type | NN | Default | Constraints / notes |
|---|---|---|---|---|
| member_id | bigint identity | ✓ | identity | PK |
| full_name | text | ✓ | – | not blank (replaced with "Anonymised member" on anonymisation) |
| email | text | see note | – | stored lower-case: CHECK `email = lower(btrim(email))`; plain UNIQUE |
| phone | text | – | – | optional; text, not a number – leading 0 matters ("0244…") and no arithmetic is done on it |
| status | text | ✓ | 'active' | CHECK in ('active','anonymised') |
| created_at | timestamptz | ✓ | now() | |

Email note: the ERD says mandatory, MODEL §6 says email is *blanked on anonymisation*. These conflict for an anonymised row.
Proposed: CHECK `status = 'anonymised' OR email IS NOT NULL` (mandatory for active members). UNIQUE allows several NULLs.
→ Proposed clarification **DEV-01** (§11).

Case-insensitive uniqueness – two options: (a) store lower-case + plain UNIQUE (**proposed**: a real constraint, lookups are
plain equality, Java and SQL can't forget `lower()`); (b) store as typed + UNIQUE index on `lower(email)`.

#### akoma.membership_plan
| Column | Type | NN | Default | Constraints / notes |
|---|---|---|---|---|
| plan_id | bigint identity | ✓ | identity | PK |
| plan_code | text | ✓ | – | UNIQUE; CHECK `plan_code ~ '^[A-Z][A-Z_]*$'` (MONTHLY, CLASS_PACK, PAY_AS_YOU_GO) |
| plan_name | text | ✓ | – | not blank |
| billing_unit | text | ✓ | – | not blank ("per month", "per 10 classes", "per class") – MODEL §12.4 |
| is_active | boolean | ✓ | true | withdraw a plan instead of deleting it |

#### akoma.plan_price
| Column | Type | NN | Default | Constraints / notes |
|---|---|---|---|---|
| plan_price_id | bigint identity | ✓ | identity | PK |
| plan_id | bigint | ✓ | – | FK → membership_plan |
| amount_ghs | numeric(10,2) | ✓ | – | CHECK > 0 (PLN-08, AMB-17) |
| effective_from | date | ✓ | – | UNIQUE (plan_id, effective_from); no back-dating *(trigger – Activity 5)* |
| recorded_by_staff_id | bigint | ✓ | – | FK → staff |
| recorded_at | timestamptz | ✓ | now() | |

No `effective_to`: the next row's start ends a price (MODEL §6.1).

#### akoma.membership_period
| Column | Type | NN | Default | Constraints / notes |
|---|---|---|---|---|
| period_id | bigint identity | ✓ | identity | PK |
| member_id | bigint | ✓ | – | FK → member |
| plan_id | bigint | ✓ | – | FK → membership_plan |
| start_date | date | ✓ | – | inclusive |
| end_date | date | – | – | exclusive; NULL = current. CHECK `end_date IS NULL OR end_date > start_date` |
| recorded_by_staff_id | bigint | ✓ | – | FK → staff |
| recorded_at | timestamptz | ✓ | now() | |

EXCLUDE `(member_id WITH =, daterange(start_date, end_date, '[)') WITH &&)` – no overlaps (PLN-01). This also guarantees at most
one open period per member, and makes a separate UNIQUE (member_id, start_date) redundant. End date set once, never changed
afterwards *(trigger – Activity 5)*.

#### akoma.class_type
| Column | Type | NN | Default | Constraints / notes |
|---|---|---|---|---|
| class_type_id | bigint identity | ✓ | identity | PK |
| name | text | ✓ | – | UNIQUE; not blank |
| description | text | – | – | optional, not blank if present |
| default_capacity | integer | – | – | CHECK ≥ 1 if present |
| default_duration_minutes | integer | – | – | CHECK between 1 and 600 if present |

Defaults are copied into a new session by the application; a column DEFAULT cannot read another table.

#### akoma.class_session
| Column | Type | NN | Default | Constraints / notes |
|---|---|---|---|---|
| session_id | bigint identity | ✓ | identity | PK |
| class_type_id | bigint | ✓ | – | FK → class_type |
| trainer_id | bigint | ✓ | – | FK → trainer |
| starts_at | timestamptz | ✓ | – | |
| ends_at | timestamptz | ✓ | – | CHECK ends_at > starts_at (SCH-03) |
| capacity | integer | ✓ | – | CHECK ≥ 1 (CAP-05); not below active bookings *(function – Activity 4)* |
| delivery_mode | text | ✓ | **none** | CHECK in ('in_person','virtual'). No default on purpose: once virtual classes start, a forgotten mode must fail, not silently become in-person |
| join_details | text | – | – | CHECK `(delivery_mode = 'virtual') = (join_details IS NOT NULL)` (VIR-04) |
| status | text | ✓ | 'scheduled' | CHECK in ('scheduled','cancelled') |
| cancelled_at | timestamptz | – | – | |
| cancelled_by_staff_id | bigint | – | – | FK → staff. CHECK: cancelled ⇔ both cancellation columns present |
| created_by_staff_id | bigint | ✓ | – | FK → staff |
| created_at | timestamptz | ✓ | now() | |

EXCLUDE `(trainer_id WITH =, tstzrange(starts_at, ends_at, '[)') WITH &&) WHERE (status = 'scheduled')` – a trainer can't lead two
overlapping sessions in any mode (SCH-02). Cancelled sessions are ignored so a slot can be reused.

#### akoma.booking
| Column | Type | NN | Default | Constraints / notes |
|---|---|---|---|---|
| booking_id | bigint identity | ✓ | identity | PK |
| member_id | bigint | ✓ | – | FK → member |
| session_id | bigint | ✓ | – | FK → class_session; never changed *(trigger)* |
| booked_at | timestamptz | ✓ | now() | |
| booked_by_staff_id | bigint | – | – | FK → staff |
| booked_by_member_id | bigint | – | – | FK → member. CHECK `num_nonnulls(booked_by_staff_id, booked_by_member_id) = 1` |
| status | text | ✓ | 'booked' | CHECK in ('booked','cancelled'); only booked → cancelled *(trigger)* |
| cancelled_at | timestamptz | – | – | |
| cancelled_by_staff_id | bigint | – | – | FK → staff |
| cancelled_by_member_id | bigint | – | – | FK → member. CHECK: booked ⇒ all three NULL; cancelled ⇒ cancelled_at present and exactly one canceller |
| legacy_booking_id | integer | – | – | UNIQUE; CSV booking_id for traceability |

Extra: partial UNIQUE index `(member_id, session_id) WHERE status = 'booked'` – one active booking per member per session (BKG-03,
stops the booking-95 duplicate) while still allowing cancel-then-rebook. CHECK `cancelled_at >= booked_at`.
Capacity and booking window: *(function – Activity 4)*.

#### akoma.audit_log
| Column | Type | NN | Default | Constraints / notes |
|---|---|---|---|---|
| audit_id | bigint identity | ✓ | identity | PK |
| entity_name | text | ✓ | – | CHECK in audited table names |
| record_id | bigint | ✓ | – | **no FK** by design (MODEL §6.1) |
| action | text | ✓ | – | CHECK in ('insert','update','delete') |
| changed_at | timestamptz | ✓ | now() | |
| changed_by_staff_id | bigint | – | – | FK → staff |
| changed_by_member_id | bigint | – | – | FK → member. CHECK exactly one actor (AUD-08) |
| old_values | jsonb | – | – | NULL for inserts |
| new_values | jsonb | – | – | NULL for deletes |

Rows written only by database triggers; ordinary roles get no UPDATE/DELETE *(Activity 5)*.

#### akoma_private.member_note
| Column | Type | NN | Default | Constraints / notes |
|---|---|---|---|---|
| note_id | bigint identity | ✓ | identity | PK |
| member_id | bigint | ✓ | – | FK → akoma.member |
| category | text | ✓ | – | CHECK in ('health','preference','goal') |
| content | text | ✓ | – | not blank |
| written_by_staff_id | bigint | ✓ | – | FK → akoma.staff |
| written_at | timestamptz | ✓ | now() | |
| supersedes_note_id | bigint | – | – | UNIQUE (a note is superseded at most once); CHECK ≠ note_id |

Proposed: UNIQUE (member_id, note_id) plus a composite FK `(member_id, supersedes_note_id) → (member_id, note_id)` so a correction
can only supersede a note **of the same member** – enforced by a key, no trigger needed.

### 2.3 Rules that cannot be single-row constraints (planned for Activities 4–5)

| Rule | Mechanism | Why not a CHECK |
|---|---|---|
| Active bookings ≤ capacity, under concurrency (CAP-01/04) | Function: lock session row (`SELECT … FOR UPDATE`), count, insert | CHECK sees one row; the count spans many |
| Capacity never below active bookings (CAP-06) | Same lock + count on capacity update | Same |
| Booking only into scheduled, not-started sessions (AMB-36) | Same function | Reads another table + the clock |
| Status one-way; session_id immutable (CAP-07, BKG-06) | BEFORE UPDATE trigger on booking | Compares old vs new row |
| Period end set once (PLN-04); no back-dated price (PLN-12) | BEFORE UPDATE/INSERT triggers | Old vs new / clock |
| Audit of who/when (AUD-*) | AFTER triggers + actor passed per transaction | Must happen whatever the application does |

### 2.4 Decisions taken (student, 2026-12-11)

| # | Question | Decision |
|---|---|---|
| Q1 | Case-insensitive email | Store lower-case, CHECK `email = lower(btrim(email))`, plain UNIQUE constraint |
| Q2 | DEV-01 | Accepted: email NULL only when status = 'anonymised' |
| Q3 | Loading past-dated legacy rows | Past-dated bookings and prices allowed **only** when the actor is the single `system` staff row ("Legacy import"); every such row audited. Rules stay on for every other actor |
| Q4 | `delivery_mode` default | None – mode must always be stated |
| – | Reviewer scope | All 13 MODEL §15 decisions approved as written, including rooms not modelled (AMB-01) |

## 3. Activity 3 – Tables and relationships

Scripts live in `db/schema/`, numbered in dependency order (a table is created only after every table it references).
Each script runs in one transaction (`BEGIN … COMMIT`): if any statement fails, nothing from that script is kept.

| Script | Creates | Depends on |
|---|---|---|
| `01_extensions_and_schemas.sql` | `btree_gist`, schemas `akoma`, `akoma_private`, database time zone | – |
| `02_staff.sql` | `akoma.staff` | 01 |
| `03_trainer.sql` | `akoma.trainer` | staff |
| `04_member.sql` | `akoma.member` | 01 |
| `05_membership_plan.sql` | `akoma.membership_plan` | 01 |
| `06_plan_price.sql` | `akoma.plan_price` | plan, staff |
| `07_membership_period.sql` | `akoma.membership_period` | member, plan, staff |
| `08_class_type.sql` | `akoma.class_type` | 01 |
| `09_class_session.sql` | `akoma.class_session` | class_type, trainer, staff |
| `10_booking.sql` | `akoma.booking` | member, session, staff |
| `11_audit_log.sql` | `akoma.audit_log` | staff, member |
| `12_member_note.sql` | `akoma_private.member_note` | member, staff |

Execution evidence is recorded per script below as results come in.

**Environment:** PostgreSQL 18 (NOT NULL rules appear in `pg_constraint`, a PostgreSQL 18 feature) installed natively on Windows, `psql` from PowerShell (Docker not used – any PostgreSQL ≥ 13 works).
Run pattern: `psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f <script>`.

| Date | Script | Result (psql output) |
|---|---|---|
| 2026-12-11 16:02 | `CREATE DATABASE akoma;` | `CREATE DATABASE` |
| 2026-12-11 16:02 | `01_extensions_and_schemas.sql` | BEGIN · CREATE EXTENSION · CREATE SCHEMA ×2 · COMMENT ×2 · ALTER DATABASE · COMMIT |
| 2026-12-11 16:02 | `02_staff.sql` | BEGIN · CREATE TABLE · CREATE INDEX · COMMENT ×3 · COMMIT |
| 2026-12-11 16:06 | `03_trainer.sql` | BEGIN · CREATE TABLE · COMMENT ×2 · COMMIT |
| 2026-12-11 16:06 | `tests/03_staff_and_trainer_checks.sql` (run 1) | T1–T8 PASS. T9: delete **was refused** ("violates RESTRICT setting of foreign key constraint fk_trainer_staff"), but the test caught the wrong error code (23503 instead of 23001), so the script stopped. Test fixed; transaction rolled back, no rows kept |
| 2026-12-11 16:07 | `tests/03_staff_and_trainer_checks.sql` (run 2) | **T1–T9 PASS**; T9 caught `restrict_violation`, proving fk_trainer_staff is RESTRICT, not NO ACTION. Catalogue: staff has pk, 2 CHECKs, 5 NOT NULL; trainer has pk, FK `ON UPDATE RESTRICT ON DELETE RESTRICT`, 2 NOT NULL. Rolled back |
| 2026-12-11 16:09 | `04_member.sql` | BEGIN · CREATE TABLE · COMMENT ×3 · COMMIT |
| 2026-12-11 16:09 | `tests/04_member_checks.sql` | **T1–T11 PASS** (lower-case email, uniqueness, DEV-01, anonymisation rules, status, email/phone format, blank name). 9 constraints listed. Rolled back |
| 2026-12-11 16:13 | `dev_changes/001_dev02_staff_general_role.sql` | BEGIN · ALTER TABLE ×2 · COMMENT · COMMIT |
| 2026-12-11 16:13 | `tests/03_staff_and_trainer_checks.sql` (run 3) | **T1–T9 + T2b PASS**; ck_staff_role now lists general. Rolled back |
| 2026-12-11 16:14 | `05_membership_plan.sql` | BEGIN · CREATE TABLE · COMMENT ×2 · COMMIT |
| 2026-12-11 16:15 | `06_plan_price.sql` | First attempt: no password typed, connection refused, nothing ran. Second attempt: BEGIN · CREATE TABLE · COMMENT ×2 · COMMIT |
| 2026-12-11 16:16 | `tests/06_plan_and_price_checks.sql` | **T1–T10 PASS** (code format/uniqueness, price > 0, one price per plan per date, price-on-date 200 → 220 with old price kept, RESTRICT on plan and recorder, FK). INFO: 180.005 stored as 180.01 – numeric(10,2) rounds, so Java must send 2-decimal BigDecimal. Rolled back |
| 2026-12-11 16:17 | `07_membership_period.sql` | BEGIN · CREATE TABLE · COMMENT ×2 · COMMIT |
| 2026-12-11 16:18 | `tests/07_membership_period_checks.sql` | **T1–T11 PASS** (second current plan refused by exclusion; same-day change accepted; plan on 2025-02-09 vs 2025-02-10 correct; overlapping back-dated, zero-length and reversed periods refused; other members unaffected; gaps allowed; RESTRICT on member and plan). Rolled back |
| 2026-12-11 16:19 | `08_class_type.sql` | BEGIN · CREATE TABLE · CREATE INDEX · COMMENT · COMMIT |
| 2026-12-11 16:19 | `09_class_session.sql` | BEGIN · CREATE TABLE · COMMENT ×3 · COMMIT |
| 2026-12-11 16:20 | `tests/09_class_type_and_session_checks.sql` | **T1–T12 PASS** (case-insensitive type name; VIR-04 both directions; mode mandatory; trainer overlap refused across modes; back-to-back allowed; cancellation consistency; cancelled slot reusable; times/capacity; trainer FK; RESTRICT on trainer and type). 18 constraints listed. Rolled back |
| 2026-12-11 16:23 | `10_booking.sql` | BEGIN · CREATE TABLE · CREATE INDEX · COMMENT ×3 · COMMIT |
| 2026-12-11 16:24 | `tests/10_booking_checks.sql` | **T1–T10 PASS** (exactly one booker; IMP-01; one active booking per member/session; cancellation consistency; rebook as new row; legacy id unique; RESTRICT on member and session). T9 ('attended') refused by `ck_booking_cancellation_consistent` – PostgreSQL reports the first failing CHECK in name order; `ck_booking_status` would also refuse it. **GAP1** 3 active bookings at capacity 2 and **GAP2** cancelled → booked both still possible – expected; Activity 4 closes them. 15 constraints, 3 indexes. Rolled back |
| 2026-12-11 16:26 | `11_audit_log.sql`, `12_member_note.sql` | Both: BEGIN · CREATE TABLE · COMMENT ×2 · COMMIT |
| 2026-12-11 16:26 | `tests/12_audit_log_and_member_note_checks.sql` (run 1) | **A1–A6, N1–N7 PASS**. Review found N5 passed for the wrong reason: the member was also an audit actor, so `fk_audit_log_changed_by_member` refused the delete, not the note FK. Test fixed to use a member with only a note; re-run pending. Console showed `â?"` for an en dash in a test message (Windows console encoding) – all `db/*.sql` converted to ASCII; stored COMMENTs were unaffected (no non-ASCII in literals) |
| 2026-12-11 16:27 | `tests/activity3_catalogue.sql` | 11 tables, each with 1 PK. 21 FKs: 20 RESTRICT/RESTRICT, 1 NO ACTION/RESTRICT (`fk_member_note_supersedes_same_member`, deliberate). **0 CASCADE / SET NULL / SET DEFAULT.** Note: the "uniques" column counts UNIQUE constraints only; the three partial/expression unique indexes (`uq_staff_single_system_row`, `uq_class_type_name_ci`, `uq_booking_one_active_per_member_session`) are indexes, not constraints |

**Activity 3 status: complete.** N5 re-run 16:30: refused by `fk_member_note_member` (correct reason); A1-A6, N1-N7 all PASS. All 11 tables of the logical model exist with keys, relationships and single-row rules.
Known gaps carried to Activity 4: GAP1 capacity, GAP2 one-way booking status.

> Note on per-table tests: they record the state of the schema **at the time they were run**. After Activity 4 adds triggers,
> `tests/10_booking_checks.sql` no longer runs to the end (it inserts into past sessions and demonstrates GAP1/GAP2, which are now refused).
> The final, re-runnable suite is produced in Activity 8.

## 4. Activity 4 - Constraints and business rules across rows

### 4.1 Why capacity cannot be a CHECK
A CHECK is evaluated on one row at a time and can only see that row's columns. "Active bookings <= capacity" needs the
session row **and** a count of many booking rows. A UNIQUE constraint can stop duplicates but cannot count.

### 4.2 The race (why an application-side check is not enough)
Capacity 8, 7 booked. Request A counts 7, request B counts 7 (A has not committed yet, so B cannot see it). Both insert, both
commit: 9 of 8 – exactly DQ-03. Each check was correct on its own; neither could see the other.

### 4.3 Implementation (`13_booking_rules.sql`)
`BEFORE INSERT OR UPDATE` trigger on `booking` – runs for every write, whatever program sends it:
1. `SELECT ... FROM class_session WHERE session_id = ... FOR UPDATE` – locks that one session row. A second booking for the
   same session **waits** here until the first transaction ends. Other sessions are not affected.
2. Count active bookings – under READ COMMITTED this statement takes a fresh snapshot, so after waiting it **sees** the first booking.
3. Refuse with SQLSTATE `AK001` if `active >= capacity`.

Same trigger also enforces: booking window (AMB-36, `AK002`), cancellation before start (AMB-22, `AK002`), one-way status and
immutable member/session/booked_at/booker/legacy id (CAP-07, BKG-06, `AK003`), and stamps `booked_at = now()` for every non-legacy
booking so a booking time cannot be back-dated. Legacy import (actor = the single `system` staff row, decision Q3) may book past
sessions with their original time, **but capacity still applies** (booking 94 will be refused).

`BEFORE UPDATE OF capacity` trigger on `class_session`: lowering below active bookings refused (CAP-06, `AK004`).

**Isolation level:** under REPEATABLE READ a transaction keeps its first snapshot, so after waiting for the lock it would still
count the old number – the lock alone would not protect it. The triggers therefore refuse REPEATABLE READ (`AK005`). READ COMMITTED
(the default) re-counts after the wait; SERIALIZABLE detects the conflict and aborts one transaction. Both are safe.

**Known limitation:** any connection that can write `booked_by_staff_id` could name the system row and use the legacy exemption.
Closed by privileges (only the owner/migration role may write as the system actor) – Activity 5/9.

| SQLSTATE | Meaning | Java reaction |
|---|---|---|
| AK001 | Session full | "Class is full" |
| AK002 | Session cancelled / started; cancellation too late | "Booking window closed" |
| AK003 | Booking move/edit/revival refused | Programming error or misuse |
| AK004 | Capacity below active bookings | Show current bookings |
| AK005 | Unsafe isolation level | Configuration error |

### 4.4 Evidence

| Date | Script | Result |
|---|---|---|
| 2026-12-11 16:30 | `13_booking_rules.sql` | BEGIN · CREATE FUNCTION ×3 · CREATE TRIGGER · CREATE FUNCTION · CREATE TRIGGER · COMMENT ×2 · COMMIT |
| 2026-12-11 16:31 | `tests/13_booking_rules_checks.sql` | **R1-R12 PASS.** R1 "Session 14 is full (2 of 2 places taken)" (GAP1 closed); R2 cancellation frees a place; R3 revival refused (GAP2 closed); R4/R5 move and booked_at edit refused; R6 client sent 2020-01-01, DB stored now(); R7/R8 cancelled and started sessions refused; R9a legacy past booking accepted, R9b legacy refused at capacity 1/1, R9c ordinary actor refused for past session; R10 cancellation after start refused; R11 capacity 2 -> 1 refused, 2 and 3 accepted; R12 REPEATABLE READ refused. Triggers listed: trg_booking_rules (BEFORE INSERT, UPDATE), trg_class_session_capacity (BEFORE UPDATE). Rolled back |
| 2026-12-11 16:35 | concurrency scripts, run 1 | **Not a race**: A committed before B started (B's insert took 30.8 ms, no wait). Shows only sequential refusal (`AK001 Session 19 is full (1 of 1)`, final 1 active booking). Concurrency not yet demonstrated |
| 2026-12-11 16:37 | concurrency scripts, run 2 | Only window A was run (booking 24 held, then committed); B not run; fixtures cleaned up. Concurrency not yet demonstrated. Replaced by automated `run_concurrency_test.ps1` |
| 2026-12-11 16:40 | `tests/run_concurrency_test.ps1` (automated race) | **PASS - concurrent protection demonstrated.** A inserted booking 25 into session 21 (capacity 1) at 16:40:50.598 and held it uncommitted. B started its INSERT at 16:40:52.259, **waited 6,310.9 ms** on the session lock, A committed at 16:40:58.601, B finished at 16:40:58.632 (31 ms later) with `AK001: Session 21 is full (1 of 1 places taken)`. Final state: 1 active booking (member A). Cleanup: 0 fixture rows left |

**Activity 4 status: complete.** Capacity is enforced by the database for single and concurrent requests; booking window,
cancellation window, one-way status, immutable bookings and capacity-lowering rules are active. PowerShell note: the script locates
`psql.exe` itself (first attempt failed with "psql not recognized" in a child PowerShell process; nothing ran).

## 5. Activity 5 - History and audit

### 5.1 Scripts
| Script | Content |
|---|---|
| `14_roles.sql` | Group roles `akoma_admin` (migrations, legacy import), `akoma_app_role` (Java), `akoma_notes_role` (health notes). Server-wide, created only if missing. No login users or passwords in the repo |
| `15_actor_context.sql` | `set_actor_staff(id)` / `set_actor_member(id)` store the acting person in a **transaction-local** setting; only an admin may act as the system identity. `is_legacy_import_staff` now also requires the connected user to be an admin (closes the Activity 4 limitation) |
| `16_history_rules.sql` | Never delete booking / session / member / period / price (AK009). Period: only end_date may change, set once; correction owner/manager only (AMB-33); no new period before the member's latest start (AMB-35). Price: never edited (AK007), no back-dating (legacy exempt), recorded_at stamped by DB. Cancelled session and anonymised member are final. Notes append-only |
| `17_audit.sql` | One SECURITY DEFINER AFTER trigger on all 10 audited tables; actor = fact on the row, else the transaction actor, else refuse (AK008). Note content never copied; member name/email/phone never copied (only `personal_details_changed`). audit_log UPDATE/DELETE/TRUNCATE refused. Bootstraps the single "Legacy import" system row |
| Phase 9 corrections | `13`: `cancelled_at` stamped by the database, no pre-cancelled inserts except legacy (DEF-05). `16`: active trainer required for scheduled sessions, deactivation guard on trainer/staff (DEF-01, AK010). `17`: `trg_actor_accountable` – no row may name the system identity (non-admins) or inactive staff (DEF-02, AK008). Existing databases: `db/dev_changes/003_phase9_defect_fixes.sql`. Evidence: `VERIFICATION_REPORT.md` §11 |
| `18_privileges.sql` | PUBLIC gets nothing. App: SELECT/INSERT/UPDATE, prices INSERT only, audit SELECT only, **no DELETE**, no notes. Notes role: notes SELECT/INSERT/DELETE (retention) |

### 5.2 Date boundaries (how history is read)
- Membership period: `[start_date, end_date)`; plan on date D = `start_date <= D AND (end_date IS NULL OR D < end_date)`. A change on D ends the old period on D and starts the new one on D.
- Price: effective from the start of `effective_from` until the next row's `effective_from`; price on D = latest `effective_from <= D`.
- Dates are calendar dates in studio time (database time zone Africa/Accra).

### 5.3 Defence in depth
Triggers refuse wrong changes by **anyone** (including the owner by mistake); privileges stop the application role from
even attempting deletes or audit writes. A deliberate emergency fix requires the database owner to disable a trigger with
`ALTER TABLE ... DISABLE TRIGGER` - a visible, intentional DDL step, not something an application can do.

### 5.4 Consequence for tests
Once history/audit rules exist, test rows cannot be deleted from `akoma`. All later tests either roll back or run in a
throw-away verification database (Activity 8). `13_concurrency_setup.sql` now refuses to run in `akoma`. Earlier per-table
tests that insert without an actor (e.g. `04_member_checks.sql`) now stop with AK008 - expected; they document earlier stages.

### 5.5 Evidence

| Date | Script | Result |
|---|---|---|
| 2026-12-11 16:4x | `14`-`18` | All committed. Order actually run: 14, 15, 17, 18, 16 (first 16 attempt: no password typed, nothing ran). Order has no effect: 16, 17, 18 are independent and triggers fire in name order. 17 created the system row (`INSERT 0 1`, staff_id 33) |
| 2026-12-11 16:51 | `tests/18_history_audit_privileges_checks.sql` | **S0, H1a-H13, U1-U7c, PV1-PV6 all PASS.** Highlights: front desk cannot correct a set end date, owner can (audited, U3); period before existing history refused; back-dated price refused, legacy price accepted; deletes of booking/session/member/period/price refused (AK009); cancelled session and anonymised member final; note edit refused; audit: actor from row (U2) or transaction, note content never copied (U4), anonymisation keeps no email (U5), no-actor change refused (U6), audit UPDATE/DELETE/TRUNCATE refused (U7); as `akoma_app_role`: audit write, booking delete and notes read denied by privilege, system identity and legacy exemption refused, normal booking accepted and audited. 23 row triggers listed (TRUNCATE trigger not shown by information_schema), 3 NOLOGIN roles, 1 system row. Rolled back |
| 2026-12-11 16:55 | review of U1 | Member INSERT audit row showed `personal_details_changed: true` - meaningless without a "before". Fixed: flag on UPDATE rows only (`17_audit.sql`; existing DB: `dev_changes/002_audit_member_flag_update_only.sql`) |

| 2026-12-11 16:53 | `dev_changes/002...` + test re-run | BEGIN · CREATE FUNCTION · COMMIT. Re-run: all checks PASS; U1 member insert audit now `{"status","member_id","created_at"}` (no flag); U5 still passes (flag present on UPDATE) |

**Activity 5 status: complete.**

## 6. Activity 6 - Indexes

### 6.1 What already exists (created automatically by constraints)
Every PRIMARY KEY, UNIQUE and EXCLUDE constraint has an index. Relevant ones:
`uq_member_email` (member lookup by email), `uq_plan_price_plan_effective_from` (price on date, FK plan_id),
`ex_membership_period_no_overlap` (GiST on member_id + date range: BQ5 plan on date, FK member_id),
`uq_member_note_member_note` (FK member_id on notes), `ex_class_session_trainer_no_overlap` (partial: scheduled only),
`uq_booking_one_active_per_member_session` (partial: active only).

### 6.2 Foreign keys: indexed or not, and why
PostgreSQL does not index FK columns automatically. An FK index matters for (a) joins/lookups from parent to children and
(b) deleting/updating the parent (the RESTRICT check scans the child). (b) is irrelevant here - parents are never deleted
and keys never change - so only (a) counts.

| FK column | Index | Decision |
|---|---|---|
| booking.session_id | `ix_booking_session_status` (new) | Capacity trigger on every booking, BQ1 |
| booking.member_id | `ix_booking_member_booked_at` (new) | BQ4, BQ3, member history incl. cancelled |
| membership_period.member_id | exclusion GiST (exists) | BQ5 |
| plan_price.plan_id | unique (exists) | price on date |
| member_note.member_id | unique (exists) | notes of a member |
| trainer.trainer_id | PK (exists) | - |
| class_session.trainer_id | none | BQ2 filters by month first (`ix_class_session_starts_at`), then groups; ~3 trainers |
| class_session.class_type_id | none | Few types; no query starts from a type |
| membership_period.plan_id | none | No business question lists members by plan |
| all `*_by_staff_id`, `*_by_member_id` actor columns, audit actor columns | none | Never queried by actor; "who did it" is read from the row or audit entry already found |

### 6.3 New indexes (`19_indexes.sql`)
| Index | Serves | Benefit | Cost |
|---|---|---|---|
| `ix_booking_session_status (session_id, status)` | capacity trigger, BQ1 | count of one session's bookings without scanning all bookings - also shortens how long the session lock is held | +1 index write per booking insert/cancel |
| `ix_booking_member_booked_at (member_id, booked_at)` | BQ4, BQ3 | one member's history already in time order | +1 index write per booking insert |
| `ix_class_session_starts_at (starts_at)` | BQ1, BQ2, BQ3, timetable | sessions in a date range | +1 write per session insert/reschedule (rare) |
| `ix_audit_log_entity_record (entity_name, record_id, changed_at)` | dispute investigation | history of one record from the fastest-growing table | +1 write per audited change (every change) - the most expensive one; justified because investigating disputes is a stated business need |

Query-writing note: BQ5 should be written with `daterange(start_date, end_date, '[)') @> date` so the exclusion index *can* be used when the table grows (at 500 rows the planner still prefers a sequential scan - see 6.4).

### 6.4 Evidence

| Date | Script | Result |
|---|---|---|
| 2026-12-11 16:55 | `19_indexes.sql` | BEGIN · CREATE INDEX ×4 · COMMIT |
| 2026-12-11 16:56 | `tests/19_index_checks.sql` | Synthetic load inside one transaction: 2,000 sessions, 500 members, 500 periods, **20,000 bookings in 8.3 s** through the capacity + audit triggers (~0.42 ms per booking), max 12 per session, 23,042 audit rows (= 20,000 + 2,000 + 500 + 500 + 20 + 20 + 1 + 1, i.e. every insert audited). ROLLBACK: 4 `ix_` indexes present afterwards, 0 synthetic members left |

**Plans, same data and query, with vs without the new index (Execution Time):**

| Query | With | Without | Without: what PostgreSQL did |
|---|---|---|---|
| Q1 capacity count, one session | Bitmap Index Scan `ix_booking_session_status`, **0.085 ms** | 0.639 ms | Index Only Scan on the partial unique index `(member_id, session_id)` - PostgreSQL 18 "skip scan" jumps through every member_id to reach session 28 |
| Q2 one member's history, ordered | Index Scan `ix_booking_member_booked_at`, **0.025 ms**, no sort | 1.540 ms | Seq Scan of 20,000 rows + Sort |
| Q3 sessions in one day | Index Scan `ix_class_session_starts_at`, **0.066 ms** | 0.432 ms | Seq Scan of 2,000 rows |
| Q4 audit history of one booking | Index Scan `ix_audit_log_entity_record`, **0.025 ms**, no sort | 3.225 ms | Seq Scan of 23,042 rows + Sort |
| Q5 plan on a date (BQ5) | **Seq Scan** (0.082 ms) | - | - |

**Corrections to the Activity 6 predictions (honest findings):**
1. *Q1:* I expected a full table scan without the new index. PostgreSQL 18 instead used the existing partial unique index with a skip scan. The new
   index is still ~7.5x faster here, and skip-scan cost grows with the number of distinct members (500 here), while the new index's cost does not.
   Index kept: this count runs on every booking while the session lock is held.
2. *Q5:* I claimed the exclusion index serves BQ5. At 500 rows the planner chose a sequential scan (whole table in a few pages, 0.08 ms).
   Not demonstrated at this volume. No new index added: membership_period grows only on plan changes, so it stays small.
3. Q2 and Q4 grow linearly with table size without their index (whole-table scan + sort); the audit log is the fastest-growing table.

**Activity 6 status: complete.**

## 7. Activity 7 - Seed data

### 7.1 Source preservation
The CSV files are never modified. SHA-256 re-checked 2026-12-11 before seeding - identical to the Phase 3 baseline:
`class_bookings.csv efd7b1a9...e16ce3`, `plan_changes.csv 6f485281...09f2`, `plans.csv cbdb1c54...fe12`.
They are copied **as text, unchanged** into a staging schema `legacy` (`legacy.class_bookings`, `legacy.plans`,
`legacy.plan_changes`) so the raw evidence stays queryable beside the clean data. `legacy` holds phone numbers and health
notes, so no application role is granted access. Files: ASCII only, LF line endings, 95 + 3 + 3 data rows.

### 7.2 Column mapping

**`class_bookings.csv` (95 rows) - one flat row = four facts**

| CSV column | Target | Transformation |
|---|---|---|
| `booking_id` | `booking.legacy_booking_id` | text -> integer; new `booking_id` generated |
| `member_name`, `member_phone` | `member.full_name`, `member.phone` | one row per member (11), taken once |
| `member_email` | `member.email`; booking -> member lookup | `lower(btrim())` - merges `KWAME.O@example.com` (booking 95) into Kwame (DQ-01) |
| `current_plan` | **not stored on booking** | used only to *validate* the derived plan history (must equal the member's open period) |
| `class_name` | `class_type.name` | 5 distinct: Yoga, Pilates, HIIT, Spin, Strength |
| `class_capacity` | `class_session.capacity`; also `class_type.default_capacity` | constant per type in the data (Yoga 12, HIIT 10, Spin 10, Pilates 8, Strength 8) |
| `trainer` | `staff.full_name` (role `general`) + `trainer` row | 3 trainers; names kept as given ("Comfort A.") - full names not in source |
| `class_datetime` | `class_session.starts_at` | `'YYYY-MM-DD HH:MM'` read as Africa/Accra (UTC+0, A7); 20 distinct (type, time) = 20 sessions |
| *(none)* | `class_session.ends_at` | `starts_at + 60 min` (A5); `class_type.default_duration_minutes` = 60 |
| *(none)* | `class_session.delivery_mode` / `status` / `created_by` | `in_person` (A7) / `scheduled` / Legacy import |
| *(none)* | `booking.booked_at` | = session start (A2, AMB-06) |
| *(none)* | `booking.booked_by_staff_id` | Legacy import (A2, AMB-29) - original booker unknown |
| `member_notes` | `akoma_private.member_note` | 6 non-empty -> 1 note each; empty = no note (A8); category per AMB-37; written_by Legacy import |

**`plans.csv` (3 rows)**

| CSV column | Target | Transformation |
|---|---|---|
| `plan` | `membership_plan.plan_code` | unchanged |
| *(none)* | `membership_plan.plan_name` | display name: Monthly / Class pack / Pay as you go |
| `billing` | `membership_plan.billing_unit` | unchanged |
| `price_ghs` | `plan_price.amount_ghs` | text -> numeric(10,2); `effective_from` 2025-01-20 (A1); recorded_by Legacy import |

**`plan_changes.csv` (3 rows)**

| CSV column | Target | Transformation |
|---|---|---|
| `member_email` | member lookup | lower-case |
| `old_plan` | the member's FIRST period, `[2025-01-20, changed_on)` | first period recorded_by Legacy import (A1) |
| `new_plan`, `changed_on` | the NEW period, `[changed_on, open)` | the plan change is done exactly as the application would: close old period + open new one, one transaction |
| `changed_by` | `recorded_by_staff_id` of the new period and the transaction actor | "Front desk (Esi)" -> staff "Esi (front desk)" (front_desk); "Owner" -> staff "Owner (name not recorded)" (owner). Not linked to member Esi Quaye (AMB-23) |

Members without a plan change: one period `[2025-01-20, open)` on their `current_plan`.
Check: for the 3 changed members, `new_plan` = `current_plan` in the bookings export (Kwame MONTHLY, Yaa CLASS_PACK, Akosua MONTHLY).

### 7.3 Records that cannot be inserted directly

| Record | Problem | Handling |
|---|---|---|
| Booking **94** (Esi Quaye, Strength 2025-02-07 12:00) | 9th booking for 8 places (DQ-03) | **Attempted** through the real trigger after 86-93; the database refuses it (AK001). Outcome logged |
| Booking **95** (`KWAME.O@...`, Pilates 2025-02-04 12:00) | Kwame already holds booking 6 in that session (DQ-01/02) | **Attempted**; refused by `uq_booking_one_active_per_member_session`. Outcome logged |
| Notes column | 11 copies per member; health data | One note per member, restricted schema |
| `current_plan` on every booking | today's plan, not plan at booking time (DQ-04) | Not stored; history comes from periods |

**No row is silently dropped:** every CSV booking is inserted one at a time inside its own savepoint, and the outcome
(`inserted` + new id, or `refused` + SQLSTATE + message) is written to `legacy.booking_import_result`. The raw rows stay in
`legacy.class_bookings`. Investigation evidence = raw row + refusal record; operational data = only what passed every rule.

### 7.4 Expected results after seeding (from MODEL.md sec. 14)
93 bookings inserted, 2 refused (94 AK001, 95 unique); 11 members; 20 sessions; Strength 2025-02-07 8/8; Pilates 2025-02-04 5/8;
February bookings by trainer: Comfort A. 44, Daniel K. 27, Priscilla O. 20; Kwame 10 bookings (2, 6, 12, 87 on PAY_AS_YOU_GO;
26, 40, 48, 51, 69, 74 on MONTHLY); Yaa on 2025-02-01 MONTHLY, 2025-02-14 CLASS_PACK.

### 7.5 Decisions (student, 2026-12-11)
- Test fixtures (A9): separate optional script `90_test_fixtures.sql`, loaded only with `-v fixtures=true`; names say TEST FIXTURE;
  e-mail domain `fixture.test`. Once committed they cannot be deleted (history rules) - only removed by rebuilding the database.
- Note categories (AMB-37): health = knee injury, asthma, pregnancy, "Wants to lose 5 kg" (borderline -> health);
  goal = "Training for a 10k in April"; preference = "Prefers morning classes".
- Staff names not in the source are not invented: "Esi (front desk)", "Owner (name not recorded)", trainers as given ("Comfort A.").

### 7.6 Scripts (`db/seed/`) and how they run
`run_seed.sql` runs 01-06 (+90) and `99_seed_checks.sql` in **one transaction**. Default is a **dry run** (ROLLBACK);
`-v commit=true` keeps it. Any failed statement or check stops psql and nothing is kept - important because seeded history can
never be deleted afterwards. A second run fails at `CREATE SCHEMA legacy` (no double load). Must run as an administrator
(only an admin may act as Legacy import and record past bookings/prices).

| Script | Content |
|---|---|
| `01_legacy_staging.sql` | schema `legacy`; raw CSVs as text via `\copy`; `legacy.booking_import_result` |
| `02_reference_data.sql` | staff, trainers, class types, plans, prices (2025-01-20) |
| `03_members_and_plan_history.sql` | 11 members; first periods; the 3 plan changes applied as the named staff |
| `04_sessions.sql` | 20 sessions (Accra time, 60 min, in person) |
| `05_bookings.sql` | each CSV booking offered in its own savepoint; outcome logged |
| `06_member_notes.sql` | 6 notes, categorised |
| `90_test_fixtures.sql` | optional TEST member (never booked) + TEST empty session 2025-02-28 18:00 |
| `99_seed_checks.sql` | C1-C11 assertions (counts, refusals 94/95, capacity, BQ2/BQ4/BQ5 expectations, current plans, notes, attribution, audit) + evidence tables |

### 7.7 Evidence

| Date | Run | Result |
|---|---|---|
| 2026-12-11 17:03 | `run_seed.sql -v fixtures=true` (**dry run**, rolled back) | COPY 95 / 3 / 3. Plan changes: Akosua CLASS_PACK -> MONTHLY 2025-01-25 and Kwame PAY_AS_YOU_GO -> MONTHLY 2025-02-10 by Esi (front desk); Yaa MONTHLY -> CLASS_PACK 2025-02-14 by Owner. Bookings: **94 refused `[AK001] Session 2033 is full (8 of 8 places taken)`; 95 refused `[23505] uq_booking_one_active_per_member_session`**. **C1-C11 all PASS** (counts; refusals exactly 94/95; no session over capacity, Strength 8/8, Pilates 5/8; Comfort 44 / Daniel 27 / Priscilla 20; Kwame 10 bookings with correct plan; Yaa 01 Feb MONTHLY, 13 Feb MONTHLY, 14 Feb CLASS_PACK; current plans match export; notes 4/1/1; legacy attribution; 93 booking audit rows). Audit rows: booking 93, class_session 21, class_type 6, member 12, member_note 6, period 15 insert + 3 update, plan 3, price 3, staff 5, trainer 3. Session ids start at 2028 (ids consumed by the rolled-back Activity 6 volume test - gaps carry no meaning) |
| 2026-12-11 17:04 | `run_seed.sql -v commit=true -v fixtures=true` | **COMMITTED.** Identical outcome to the dry run: 94 refused AK001 (Strength session 2054, 8 of 8), 95 refused 23505; **C1-C11 all PASS** before COMMIT; sessions 2049-2068 + TEST FIXTURE 2069 (0/10). Audit rows written: 170 (93 + 21 + 6 + 12 + 6 + 15 + 3 + 3 + 3 + 5 + 3) |
| 2026-12-11 17:05 | SHA-256 of `data/*.csv` after commit | Unchanged: `efd7b1a9...e16ce3`, `6f485281...09f2`, `cbdb1c54...fe12` = Phase 3 baseline; `git status data/` clean |

**Activity 7 status: complete.** Operational data contains only rows that passed every rule; the over-capacity booking (94) and
the duplicate (95) are preserved as raw rows in `legacy.class_bookings` with the database's refusal in `legacy.booking_import_result`.

## 8. Activity 8 - Verification

### 8.1 Approach
Per-stage tests (Activities 3-6) proved each step when it was added, but some can no longer run once later rules exist (e.g. no actor,
past sessions, delete tests). The final suite is **re-runnable** and proves the finished system:

1. `run_verification.ps1` drops and re-creates a throw-away database **`akoma_verify`** (the only database it ever drops).
2. Builds it with **`db/schema/00_build_all.sql` only** - proves the numbered scripts alone produce the schema (no dev_changes needed).
3. Seeds it with `run_seed.sql` (checks C1-C11).
4. Runs the suite; test rows there do not matter, so the two-connection race can run without cleanup.
5. Drops `akoma_verify`, then runs **read-only** checks on the real `akoma` (`BEGIN READ ONLY`: PostgreSQL refuses any write).
6. Writes everything to `db/tests/results/verification_<timestamp>.txt` and prints a PASS/FAIL summary per step.

Fix found while preparing it: `01_extensions_and_schemas.sql` hard-coded `ALTER DATABASE akoma SET timezone`; building `akoma_verify`
would have changed the real database's setting. Now uses `current_database()`. (Same effect on `akoma`, where it already ran.)

### 8.2 Coverage against the Phase 6 brief

| Brief item | Where proven |
|---|---|
| All expected tables exist; primary keys present | verify/01 S1, S2 |
| Foreign keys valid; referential actions as intended | 01 S3 (21 FKs, actions), 02 R1-R11, K06/K24/K30 |
| Constraints active | 01 S4-S6 (validated, triggers enabled) |
| Invalid records rejected | 02 K01-K33, 13 R1-R12, 18 H/U/PV |
| Valid records accepted | 02 V1, 13 R2/R6/R9a/R11b, 18 H6/H9/PV6, seed C3-C4 |
| Historical records remain accessible | seed C7/C8, 18 U3, 90 (Kwame history, Yaa on date, price on date) |
| Capacity enforcement | 13 R1/R9b/R11, seed C4/C5 (booking 94), 90 A2 |
| Concurrent booking protection | race: setup + A (holds 8 s) + B (must wait >= 4 s, then AK001) + 03 result |
| Audit | 18 U1-U7, seed C11, 90 A3/A4 |
| Privileges | 01 S8, 18 PV1-PV6 |
| Indexes | 19 (plans with/without) |

### 8.3 Evidence

| Date | Run | Result |
|---|---|---|
| 2026-12-11 17:11 | `run_verification.ps1` (run 1) | **Tooling failure, nothing executed**: the `cmd /c` wrapper mis-quoted `C:\Program Files\...psql.exe`, so psql never started (5 steps FAIL at the same point). Fixed: psql called directly, stderr NOTICEs converted to text. Log kept: `results/verification_2026-12-11_1711.txt` |
| 2026-12-11 17:13 | `run_verification.ps1` (run 2) | **15 / 15 steps PASS.** Log: `db/tests/results/verification_2026-12-11_1713.txt`. Fresh `akoma_verify` built by `00_build_all.sql` alone (ids start at 1); seed C1-C11 PASS (94 AK001, 95 23505); catalogue S1-S8; V1 + K01-K33 (33 rejections, each with expected SQLSTATE and rule) + R1-R11 (RESTRICT 23001 x5, guards AK009 x3, NO ACTION 23503, chain delete, unused row deletable); R1-R12; S0, H1-H13, U1-U7, PV1-PV6; **race: B started 17:13:39.840 while A held the last place, waited 6,417 ms, AK001 at 17:13:46.259 (A committed 17:13:46.238); exactly 1 booking**; index plans as in Activity 6; `akoma_verify` dropped; real `akoma` READ ONLY A1-A4 PASS (12 members, 21 sessions, 93 bookings, 2 refused, 15 periods, 6 notes; no over-capacity; every row audited; no note content or e-mail in audit) plus Kwame history, Yaa on 2025-02-01 = MONTHLY, prices on 2025-02-01 |

**Observation (not a failure):** the 20,000-booking synthetic insert took 71.9 s in the fresh `akoma_verify` versus 8.3 s in `akoma`
earlier. *Hypothesis, not proven:* the new database had no statistics yet, and the capacity trigger's count query kept a plan chosen
while the table was tiny as it grew inside one transaction. Normal bookings (one per transaction) are not affected. Possible
improvement: `ANALYZE` after bulk loads.

**Activity 8 status: complete.**

## 9. Activity 9 - Documentation and deliverables

| Phase 6 deliverable | Where |
|---|---|
| 1. PostgreSQL schema DDL | `db/schema/01`-`12` (tables), run by `db/schema/00_build_all.sql` |
| 2. Seed data SQL | `db/seed/` (`run_seed.sql` + 01-06, 90, 99) |
| 3. Justified functions and triggers | `db/schema/13_booking_rules.sql`, `15_actor_context.sql`, `16_history_rules.sql`, `17_audit.sql`; justification sec. 4-5 |
| 4. Index definitions | `db/schema/19_indexes.sql`; justification sec. 6 |
| 5. Setup instructions | `db/README.md` |
| 6. Implementation notes | this file |
| 7. Verification SQL and actual results | `db/tests/run_verification.ps1`, `db/tests/verify/`, `db/tests/13_*`, `18_*`, `19_*`; results `db/tests/results/verification_2026-12-11_1713.txt`; per-stage evidence in each activity's evidence table |
| 8. Deviations from the approved model | sec. 11 (DEV-01, DEV-02); implementation-level rules sec. 10 |

## 10. Implementation-level rules added (no model change)

| ID | Rule | Traces to | Status |
|---|---|---|---|
| IMP-02 | Audit log never stores member name, email or phone (only whether they changed) | AMB-26 (anonymisation must remove personal details); otherwise the audit log would keep them | Added in `17_audit.sql` |
| IMP-03 | `booked_at`, `recorded_at` stamped by the database for non-legacy rows | BKG-07 (disputes), AUD-01 | `13_booking_rules.sql`, `16_history_rules.sql` |
| IMP-01 | A member acting for themselves can only book or cancel their own place (`booked_by_member_id` / `cancelled_by_member_id` = `member_id`) | AMB-30 (members book online), BKG-07 (disputes must be investigable) | Added in `10_booking.sql`; owner to confirm no family/guest booking |

## 11. Deviations from the submitted model / review changes

| ID | Change | Reason | Status |
|---|---|---|---|
| DEV-01 | member.email nullable when status = 'anonymised' | ERD "mandatory" conflicts with MODEL §6 "blanked on anonymisation" | Accepted by student 2026-12-11; reviewer to be informed |
| DEV-02 | staff.role gains value `general` (no office/system access) | Logical ERD roles (owner, manager, front desk, system) leave no valid role for a trainer who only teaches (Comfort, Daniel, Priscilla); adding `trainer` would undo MODEL §12.3 fix 1 | Accepted by student 2026-12-11; applied to `02_staff.sql` and to the existing database by `db/dev_changes/001_dev02_staff_general_role.sql`; reviewer to be informed |
