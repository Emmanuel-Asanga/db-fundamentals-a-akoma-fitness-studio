# Akoma Fitness Studio – Data Model (MODEL.md)

Phase 5: Database Solution Architecture and Modelling

**Status: approved.** The reviewer approved this model, the ERDs, the ambiguity log and the §15 decisions on 2026-12-11 at 15:53
(recorded in `docs/process/IMPLEMENTATION_NOTES.md` §0). It is implemented in `db/schema/`. Labels below such as "provisional" mean a decision I
took where the brief was silent, which the real studio owner could still overturn. They do not mean the model is waiting for approval.

Prepared: 2026-12-11 · Inputs: `docs/process/REQUIREMENTS.md` (Phase 1), `docs/process/RECONNAISSANCE.md`, `docs/process/BASELINE_INVESTIGATION.md`,
`docs/process/ROOT_CAUSE_AND_BUSINESS_RULES.md`, `BUSINESS_QUESTIONS.md`, `README.md`, lab brief, `data/*.csv` (read only).

Labels used throughout:

| Label | Meaning |
|---|---|
| **CONFIRMED** | Stated by the brief / business questions, or shown by executed evidence |
| **ASSUMPTION** | Needed to proceed; not stated anywhere; must be confirmed |
| **RECOMMENDATION** | My engineering judgement in Phase 5; approved by the reviewer on 2026-12-11 |
| **OPEN** | Unresolved; needs the owner or reviewer |

This document contains no DDL, no data types and no implementation code. Those belong to Phase 6, after reviewer approval.

---

## Contents

1. Project overview
2. Modelling scope
3. Confirmed requirements and assumptions
4. Conceptual ERD
5. Logical ERD
6. Entity descriptions
7. Relationships and cardinality
8. Historical data strategy
9. Capacity enforcement strategy
10. Virtual-class design
11. Member notes storage recommendation
12. Normalisation and 3NF justification
13. Ambiguity log
14. Traceability matrix
15. Decisions requiring reviewer approval
16. Improvement beyond the brief: attendance tracking (added 2026-12-12)
17. Changes after the grading review (2026-12-12)

---

## 1. Project overview

Akoma Fitness Studio runs scheduled classes (yoga, spin, strength, …) led by trainers, which members book on one of a few
membership plans. Today everything lives in spreadsheets. Phases 2–4 showed what goes wrong:

| Problem (evidence) | Business consequence |
|---|---|
| Strength 2025-02-07 12:00 has 9 bookings for 8 places (DQ-03) | The thing the owner says must never happen has happened |
| Kwame booked twice into one Pilates session under a differently capitalised email (DQ-01, DQ-02) | One person holds two places; history split across two "people" |
| Bookings show today's plan, not the plan at the time (DQ-04) | Disputed charges cannot be settled |
| Sessions and members exist only through bookings (DQ-07) | "Empty" classes and members who never booked are invisible |
| No booking time, no booker, free-text "changed by" (DQ-06) | Nobody can reconstruct who did what, or when |

**Root cause (Phase 4):** one flat sheet does four jobs (booking log, member register, timetable, plan record), and nothing enforces a rule
at the moment of entry. This model fixes the first by giving each job its own entity; Phase 6 fixes the second with constraints and transactions.

The owner's goals, in her words from the brief: answer the questions reliably, never let a class be booked past capacity, always reconstruct a
member's booking history and plan at any past date, and know who changed a price or booking and when.

## 2. Modelling scope

| In scope | Out of scope (and why) |
|---|---|
| Members, staff, trainers | Payments / charges (AMB-16): plan and price on a date are enough to settle a dispute |
| Membership plans, dated prices, membership periods | Attendance / no-shows (D-B): candidate improvement beyond the brief – **implemented 2026-12-12 as the improvement (§16)** |
| Class types, scheduled sessions (in-person and virtual) | Rooms (AMB-01): no room in brief or data; extension path documented |
| Bookings with full lifecycle | Dispute records (AMB-34): the model makes disputes *investigable* |
| Audit of who changed what and when | Trainer qualifications per class type (AMB-39) |
| Member notes (storage decided in §11) | Rescheduling as a business entity (AMB-40): audit log covers it |

Reference date: **today = 2025-02-28**; "last month" = February 2025 (BUSINESS_QUESTIONS.md).

## 3. Confirmed requirements and assumptions

### 3.1 Confirmed requirements (from `docs/process/REQUIREMENTS.md`, status S)

- Members uniquely identifiable (FR-01); plans and prices (FR-02); plan history never lost and plan on any past date (FR-03, FR-04).
- Trainers (FR-06); class types (FR-07); sessions with time, capacity and trainer (FR-08); in-person and virtual (FR-09, NFR-16).
- Bookings with booking time and full history (FR-10, FR-11, FR-13); who changed a booking or a price, and when (FR-15, FR-16, NFR-09).
- **Capacity enforced by the database, never exceeded** (FR-12, NFR-01, BQ rule).
- Free-form member notes (FR-18).
- BQ1–BQ5 answerable, including sessions and members with no activity (FR-19 to FR-23).
- Third normal form, primary and foreign keys, justified referential actions (NFR-02, NFR-03, TC-04 to TC-07).

### 3.2 Confirmed business rules (Phase 4, status CONFIRMED)

CAP-01, CAP-04 · PLN-01, PLN-02, PLN-04, PLN-07 · BKG-01, BKG-02, BKG-04 · AUD-01, AUD-02 · SCH-01 · VIR-01 · MEM-01.
All other rules are PROPOSED and listed with their status in the Phase 4 register.

### 3.3 Assumptions the model depends on (ASSUMPTION – must be confirmed)

| # | Assumption | Ambiguity |
|---|---|---|
| A1 | Every migrated member's first known plan, and every current price, starts on **2025-01-20** (earliest date in the files) | AMB-07 |
| A2 | Migrated bookings: `booked_at` = session start time; booker = "Legacy import – original booker unknown" | AMB-06, AMB-29 |
| A3 | Booking 94 is the ninth Strength booking and is not migrated; it is kept as a test the database must refuse | AMB-03 |
| A4 | Booking 95 is a duplicate re-entry and is not migrated | AMB-04 |
| A5 | Sessions last **60 minutes** | AMB-18 |
| A6 | A new plan applies from the start of the change date | AMB-05 |
| A7 | All existing sessions are in-person; times are Ghana time (UTC+0) | AMB-08, AMB-21 |
| A8 | Empty `member_notes` means "nothing to note" | AMB-12 |
| A9 | Seed data adds one **labelled test** session with no bookings and one **labelled test** member who never booked | AMB-09 |

### 3.4 Data limitations that shaped the design

No booking timestamps or bookers · no session end times · no rooms · no join dates · plan-change dates without times · no staff list
(free-text "who") · no price history · notes as one blob per member · one plan change per member in the sample.

## 4. Conceptual ERD

![Conceptual ERD](erd/conceptual_erd.png)

Editable source: [`erd/conceptual_erd.drawio`](erd/conceptual_erd.drawio) (open in draw.io / diagrams.net).

**Notation:** `||` exactly one · `|o` zero or one · `|<` one or more · `o<` zero or more. Read each line from the "one" end, e.g.
*"each class session fills places with zero or more bookings; each booking is for exactly one class session."*
Blue = a thing that exists over time; amber = an event or historical record that is never overwritten. (Until 2026-12-12 a dashed box marked ROOM as considered, not modelled.)

**How to read it (reviewer walk-through):**

1. **The three jobs the spreadsheet mixed up** each have a home: `MEMBER`, `CLASS_SESSION`, `MEMBERSHIP_PLAN`. Sessions and members now exist
   without bookings (BQ1, BQ3).
2. **`BOOKING` sits between `MEMBER` and `CLASS_SESSION`** – the many-to-many relationship turned into an event with its own time, actor and
   status. Capacity is a rule on the Session → Booking line; it is not a cardinality (see §7).
3. **History is held in amber entities:** `MEMBERSHIP_PERIOD` (which plan on date X – BQ4, BQ5), `PLAN_PRICE` (what it cost then), `BOOKING`
   (never deleted), `CLASS_SESSION` (cancelled sessions kept). `AUDIT_LOG` answers *who changed it* and is deliberately separate from business history.
4. **People:** `STAFF` is everyone working for the studio; `TRAINER` is a staff member who can lead classes; `MEMBER` is a customer. Both
   staff and members can be the actor in a change.
5. **Deliberately absent:** no Booking → Plan line (plan is derived, D-C); no Payment or Dispute. `ROOM` was drawn dashed (not modelled)
   until 2026-12-12; it is now a solid entity with an optional link to `CLASS_SESSION` (AMB-01, §17).

Conceptual simplifications: Member → Membership Period is drawn **1..\*** (business intent: everyone signs up on a plan); the logical ERD shows
0..\* with the minimum enforced by the application (§7).

## 5. Logical ERD

![Logical ERD](erd/logical_erd.png)

Editable source: [`erd/logical_erd.drawio`](erd/logical_erd.drawio).

Each row shows key role (PK / FK / UK), attribute name, and **M** (mandatory) or **O** (optional). Data types are deliberately absent until Phase 6.

**Naming conventions:** singular entity names; keys `<entity>_id`; foreign keys repeat the referenced key or name their role
(`recorded_by_staff_id`); flags start `is_`; date-times end `_at`; dates end `_date` or `_from`.

**Rules the diagram cannot show** (implemented in Phase 6):

| Rule | Entities | Kind |
|---|---|---|
| Active bookings ≤ capacity, also under simultaneous requests (CAP-01, CAP-04) | Booking, Class Session | Cross-row + transaction (§9) |
| Capacity cannot be lowered below active bookings (CAP-06) | Class Session, Booking | Cross-row + transaction |
| One active booking per member per session (BKG-03) | Booking | Uniqueness among active rows only |
| A member's periods never overlap (PLN-01) | Membership Period | Cross-row range rule |
| A trainer's sessions never overlap, in any mode (SCH-02) | Class Session | Cross-row range rule |
| A room's sessions never overlap; only in-person sessions have a room; a new scheduled in-person session must name one (AMB-01, §17) | Class Session, Room | Cross-row range rule; single-row check |
| A new booking needs a plan on the day it is made (PLN-09, AMB-15) | Booking, Membership Period | Cross-row |
| A member's active bookings never overlap in time (AMB-46) | Booking, Class Session | Cross-row + transaction |
| Bookings only into scheduled, not-yet-started sessions (AMB-36) | Booking, Class Session | Cross-row |
| Virtual ⇒ join details present; in-person ⇒ absent (VIR-04) | Class Session | Single-row check |
| Status and cancellation fields agree | Booking, Class Session | Single-row check |
| Exactly one actor (staff or member) | Booking, Audit Log | Single-row check |
| End after start (SCH-03); capacity ≥ 1 (CAP-05); price > 0 (PLN-08) | Session, Plan Price | Single-row check |
| Status moves only booked → cancelled; session_id never changes (CAP-07, BKG-06) | Booking | Change rule |
| History is not deleted (BKG-01, BKG-08). Two exceptions, both audited: a session created by mistake (scheduled, not started, never booked, AMB-45) and a member created by mistake (no history at all, AMB-47) may be deleted | All | Foreign keys refuse deletion; triggers; permissions |
| A class that has started keeps its type, trainer, times, capacity and delivery; its cancellation time is set by the database (C-02, C-05) | Class Session | Change rule |

## 6. Entity descriptions

Surrogate keys are used everywhere; natural identifiers are enforced as unique constraints. Reason: every natural candidate fails as a key –
email changes, has case variants (DQ-01) and is blanked on anonymisation; plan codes could be renamed; two sessions can start at the same
moment once virtual classes run; a member can cancel and rebook the same session. The exception is `TRAINER`, whose key *is* the staff key.

| Entity | Kind | Represents | Why it must exist | Owns (key facts) |
|---|---|---|---|---|
| `MEMBER` | Thing | A customer with a membership | FR-01, MEM-01/02; must exist without bookings (BQ3) | name, email (unique ignoring case), optional phone, status (active / anonymised) |
| `STAFF` | Thing | Anyone working for the studio, plus one *system* row "Legacy import" | AUD-03, AMB-23: "who" must be a real record, not free text | name, role (owner / manager / front desk / general / system), active flag, own database login (optional, §17) |
| `TRAINER` | Thing (specialisation of Staff) | A staff member who can lead sessions | SCH-01, BQ2: the FK guarantees a session is led by a trainer; one person can hold several roles | active-as-trainer flag; name comes from Staff |
| `MEMBERSHIP_PLAN` | Thing | A product (MONTHLY, CLASS_PACK, PAY_AS_YOU_GO) | FR-02 | code (unique), name, billing unit, active flag |
| `PLAN_PRICE` | Historical record | What a plan costs from a date | FR-05, PLN-07, RC-08 | amount (GHS, > 0), effective-from, recorded by / at |
| `MEMBERSHIP_PERIOD` | Historical record (associative Member ↔ Plan over time) | A member was on plan X from A until B | FR-03/04, PLN-01–03, BQ4, BQ5 | start, optional exclusive end, recorded by / at |
| `CLASS_TYPE` | Thing | Yoga, Spin, Strength, … | FR-07 | name (unique), description, default capacity and duration |
| `ROOM` *(added 2026-12-12, §17)* | Thing | A physical space where in-person classes are held | Rubric: a room must never be booked twice (AMB-01) | name (unique ignoring case), active flag |
| `CLASS_SESSION` | Event | One scheduled occurrence | FR-08/09; must exist without bookings (BQ1) | type, trainer, start, end, capacity, mode, join details, room (in person only; required for a new in-person session, AK014; none on migrated sessions), status, cancellation, created by / at |
| `BOOKING` | Event (associative Member ↔ Session) | A member holds a place | FR-10–14, CAP-01–03, BKG-01–05 | booked at / by, status, cancelled at / by, legacy CSV id |
| `AUDIT_LOG` | Historical record (technical) | Who changed which row, when, from what to what | FR-15/16, AUD-01–08 | entity, record id, action, when, actor, old / new values |
| `MEMBER_NOTE` | Thing owned by a member | One note about a member | FR-18, NOTE-01–05 | category, content, written by / at, optional link to the note it supersedes |
| `ATTENDANCE` *(improvement, §16)* | Event (0..1 per booking) | The member was checked in for the class they booked | "Stopped coming" needs attendance, not bookings; no-shows block places (§16) | checked in at / by (database time), optional void at / by / reason |
| `SESSION_REGISTER` *(improvement, §16)* | Event (0..1 per session) | The register of a class was closed | Without it a missing check-in cannot be told apart from "not recorded" (§16) | closed at / by |

**Considered and rejected:** a separate *Plan Change* entity (would store the same fact as periods – 3NF); a *Booking History* entity (a booking
has two states and one transition; revisit if attendance arrives – revisited 2026-12-12: attendance arrived as its own entities, §16, and
booking keeps its two states); a *Person* supertype (blurs customer vs employee, which matters for
notes access); a *Payment* entity (out of scope).

### 6.1 Attributes worth explaining

| Attribute | Decision | Reason |
|---|---|---|
| `MEMBER.phone` optional | Kept, optional | No requirement uses it (NFR-21 argues for dropping it); owner to confirm (AMB-27) |
| No `MEMBER.current_plan` / join date | Derived from periods | A stored copy is exactly what failed in DQ-04 |
| `MEMBER.status` = active / anonymised only | "Left" is derived from having no open period | Removes a redundancy found in §12 |
| `STAFF.role` excludes "trainer" | Being a trainer = having a `TRAINER` row | Otherwise two facts could disagree (§12) |
| `MEMBERSHIP_PLAN.billing_unit` | On the plan, not the price | "Per 10 classes" defines the product; a changed unit is a new plan (AMB-32) |
| `PLAN_PRICE` has no end date | The next row's start ends it | Prices are continuous; an end date would repeat the next start |
| `MEMBERSHIP_PERIOD.end_date` | Stored, exclusive, empty = current | Gaps are allowed when a member leaves (PLN-10), so the end is a real fact |
| `CLASS_SESSION` has no booked count | Derived | Avoids a stored derived value (alternative discussed in §9) |
| `BOOKING` has no plan, price, member or class details | Derived via joins | Every copy can go stale (DQ-04, DQ-05) |
| `BOOKING.legacy_booking_id` | Kept, optional, unique | Traceability to Phase 3/4 evidence (bookings 26, 86–94, 95) and to old references in disputes |
| `AUDIT_LOG.record_id` | No foreign key | A log covers many tables and must outlive the row it describes; written only by the database; actor columns do have FKs |
| `MEMBER_NOTE.supersedes_note_id` | Optional, unique | Notes are append-only; a correction is a new note |

### 6.2 Foreign keys and their delete behaviour (to be fully justified in Phase 6)

Principle: **history is never deleted, so nothing that history points to can be deleted.**

| From → To | On delete of the parent | Business reason |
|---|---|---|
| Trainer → Staff | Refuse | A trainer with sessions is part of history; deactivate instead |
| Plan Price, Membership Period → Plan | Refuse | Withdraw a plan with `is_active`, never erase it |
| Membership Period, Booking, Member Note → Member | Refuse | Members with history are anonymised, not deleted (AMB-26). Only a member with no history may be deleted (AMB-47) |
| Class Session → Class Type, Trainer | Refuse | Past sessions must keep their type and trainer (BQ2). A trigger also refuses changing them once the class has started (C-02) |
| Class Session → Room | Refuse | A room that has held sessions is part of their history; deactivate it instead (§17) |
| Booking → Class Session | Refuse | Sessions that are history are cancelled, not deleted (SCH-05). Only a never-booked future session created by mistake may be deleted (AMB-45) |
| All `*_by_staff_id`, `*_by_member_id` → Staff / Member | Refuse | Audit "who" must stay resolvable |
| Member Note → Member Note (supersedes) | Refuse | The correction chain is part of the safety record. Implemented as `NO ACTION` (checked at the end of the statement): deleting one note of a chain is still refused, but a retention job can delete a whole chain in one statement |

## 7. Relationships and cardinality

| Relationship | Cardinality (logical) | Business meaning and example |
|---|---|---|
| Member — Membership Period | 1 — 0..\* (business: 1..\*) | Kwame has two periods (PAY_AS_YOU_GO then MONTHLY). Minimum of one enforced by the application creating member + first period in one transaction |
| Membership Plan — Membership Period | 1 — 0..\* | MONTHLY is held by many members; a new plan by none yet |
| **Member ↔ Plan overall** | **many-to-many over time, at most one on any date** | Resolved by Membership Period. "One at a time" is a cross-row rule (PLN-01), not a cardinality |
| Membership Plan — Plan Price | 1 — 1..\* | A plan that is sold always has a price |
| Member — Booking | 1 — 0..\* | Kwame 10 bookings, Kojo 1, the test member 0 – hence outer joins in BQ3 |
| Class Session — Booking | 1 — 0..\* | Session with no bookings must exist (BQ1). Active bookings are capped by **capacity, a stored value per session** – a rule, not a cardinality |
| **Member ↔ Session overall** | **many-to-many** | Resolved by Booking, an event with its own identity, time, actor and status |
| Trainer — Class Session | 1 — 0..\* | Priscilla leads every Strength session; a new trainer leads none. Exactly one trainer per session (SCH-01, AMB-20); no overlapping times (SCH-02) |
| Class Type — Class Session | 1 — 0..\* | Yoga has many sessions |
| Room — Class Session *(§17)* | 0..1 — 0..\* | An in-person session may be held in one room; a virtual session in none. No room holds two overlapping scheduled sessions. The migrated sessions have no room recorded |
| Staff — Trainer | 1 — 0..1 | Some staff teach; every trainer is one staff member |
| Member — Member Note | 1 — 0..\* | Notes belong to the member, not to a booking (NOTE-02) |
| Member Note — Member Note | 0..1 — 0..1 | A note may supersede one earlier note |
| Staff — Period / Price / Session / Note (recorded, created, written by) | 1 — 0..\* | Every history row has an identifiable author |
| Staff — Session (cancelled by) | 0..1 — 0..\* | Only cancelled sessions have a canceller |
| Staff *or* Member — Booking (booked / cancelled by) | exactly one of the two | Front desk books for a member, or the member books online (AMB-30) |
| Staff *or* Member — Audit Log | exactly one of the two | AUD-08: a change with no identifiable actor is refused |
| Booking — Attendance *(§16)* | 1 — 0..1 | A booking is checked in at most once; most past bookings have no check-in (not recorded) |
| Class Session — Session Register *(§16)* | 1 — 0..1 | A class's register is closed once, after it has started |
| Staff — Attendance (checked in / voided by), Session Register (closed by) *(§16)* | 1 — 0..\* | Every check-in, void and closing has an identifiable, active staff author |

**Deliberately absent:** Booking → Plan (derived, D-C); Booking → Trainer (via the session; a copy could disagree); Audit Log → audited row (no FK, §6.1).

## 8. Historical data strategy

### 8.1 Current state vs history

*Current state* is one value per fact, overwritten on change – the spreadsheet's `current_plan`, which is how Kwame's earlier plan vanished.
*History* records what was true and when, and never overwrites. History has two clocks, and the model keeps both:

| Clock | Question | Example | Stored in |
|---|---|---|---|
| **Valid time** | When was this true for the business? | Kwame on MONTHLY *from 2025-02-10* | Business entities (period dates, `effective_from`, `booked_at`) |
| **Recorded time** | When was it entered, and by whom? | Entered 2025-02-10 by Esi | `recorded_at` / `recorded_by` columns and the audit log |

**Why the audit log alone is not enough:** it only has recorded time; it cannot hold a future-dated price; it cannot stop two plans overlapping;
its generic old/new values are a poor basis for BQ4 and BQ5. Business questions never read the audit log (AUD-06).

### 8.2 Membership history

- **Periods are half-open:** `start_date ≤ date < end_date`; empty end = current.
- **Plan on date D** = the period with `start_date ≤ D` and (`end_date` empty or `D < end_date`) – exactly one, or none in a gap.
- **A plan change is one transaction** (PLN-02): close the current period at the change date and open the new one on the same date – no gap,
  no overlap. The new period records who and when; the audit log records the update that closed the old one.
- **Immutability** (PLN-04): an end date may be set once, from empty. Corrections are owner/manager only and always audited (AMB-33).
- **Back-dating** allowed only back to the start of the member's current open period (AMB-35); the gap between `start_date` and
  `recorded_at` stays visible to investigators.
- **BQ4 "plan when he made it"** uses the booking's `booked_at` date (AMB-06).

**Migration from `plan_changes.csv`** (first periods start 2025-01-20, assumption A1):

| Member | Periods | Check |
|---|---|---|
| Kwame | PAY_AS_YOU_GO [2025-01-20, 2025-02-10) → MONTHLY [2025-02-10, –) | Booking 26 on 2025-02-10 → MONTHLY (S-18) |
| Yaa | MONTHLY [2025-01-20, 2025-02-14) → CLASS_PACK [2025-02-14, –) | 2025-02-01 → **MONTHLY** (S-14) |
| Akosua | CLASS_PACK [2025-01-20, 2025-01-25) → MONTHLY [2025-01-25, –) | |
| Other 8 members | current plan [2025-01-20, –) | |

First periods are recorded by "Legacy import"; change periods by the staff named in the CSV ("Esi (front desk)", "Owner").

### 8.3 Booking history

- The booking row is the event record: **never deleted**; status moves one way, booked → cancelled; cancellation records when and who.
- **Current status** = the row's status. **History** = booked at/by → cancelled at/by, plus the audit log for anything unusual.
- **No separate booking-history entity** while there are two states and moves are forbidden (BKG-06). Boundary: attendance, no-show or
  waitlist states would justify one.
- **Disputes are not a booking status.** A dispute is a process about a booking or charge. The model makes it investigable (BKG-07):
  booking, session, type, trainer, plan on date, price on date, status timeline (AMB-34).
- **Attendance (§16):** whether the member came is a separate fact with its own time and author, so it is a separate entity, not a third
  booking state. A checked-in booking cannot be cancelled; a mistaken check-in is voided, never deleted.
- **Studio-cancelled sessions:** bookings are left unchanged; "cancelled by the studio" is derived from the session status, so one fact is not
  copied onto every booking (AMB-28).

### 8.4 Price history

- A new price is a **new row** with `effective_from`; past rows are never updated; future-dated prices are allowed.
- **Price on date D** = the row with the latest `effective_from` on or before D.
- **No back-dating** (PLN-12 / AMB-38) except during migration – a back-dated row would silently change "the price on a past date".
- Who and when: `recorded_by_staff_id`, `recorded_at`, plus the audit log (AUD-01).
- Seed: current prices effective 2025-01-20 (assumption A1).

## 9. Capacity enforcement strategy

**Where capacity lives:** on `CLASS_SESSION`, one value per session; `CLASS_TYPE` holds only a default (AMB-19), so a virtual Yoga class can
differ from an in-person one.

**How bookings relate to places:** active bookings = bookings for the session with status *booked*; places left = capacity − active;
full = active equals capacity; BQ1 percentage = active ÷ capacity. None of these are stored.

**Why a simple CHECK cannot do it:** a CHECK sees one row; "bookings ≤ capacity" depends on many booking rows and the session row. A unique
constraint can prevent duplicates but cannot count.

**The concurrency problem:** with 7 of 8 places taken, two requests each count 7, both insert, both commit → 9 of 8. Each check was correct;
neither could see the other's uncommitted booking. This is DQ-03 reproduced inside a database.

| Option | How | Verdict |
|---|---|---|
| **A. Lock the session, then count** | The booking rule locks that session's row, then counts active bookings; a second request for the same session waits, then sees 8 and is refused | **RECOMMENDED** – nothing duplicated (3NF), only that session is serialised, enforced whatever the application does |
| B. Stored counter + CHECK | Session keeps an active-booking count maintained by the database; a single-row CHECK enforces count ≤ capacity | Strong fallback; stores a derived value that must be justified as controlled redundancy |
| C. Serializable isolation | The database detects the conflict; one request retries | Depends on every connection choosing it – not "the database itself refuses" |
| D. One row per place | Pre-created slots | Overkill; capacity changes become awkward |

**Every route to an overbooked session goes through the rule:**

| Route | Rule |
|---|---|
| New booking | Lock + count (CAP-01, CAP-04) |
| Lowering capacity | Lock + count; refused below active bookings (CAP-06) |
| Cancelled → booked again | Refused – status is one-way; rebooking is a new booking (CAP-07) |
| Moving a booking | Refused (BKG-06) |
| Booking a cancelled or started session | Refused (AMB-36) |

Locks are always taken on the session first, so two requests cannot wait on each other in opposite order. Verified by **S-02** (ninth Strength
booking refused) and **S-03** (two connections race for the last place; exactly one succeeds).

## 10. Virtual-class design

| Information | Applies to |
|---|---|
| Type, trainer, start/end, capacity, status, bookings, audit, every rule | All sessions |
| Join details (link, platform, access code) | Virtual only (VIR-04) |
| Room / location | In-person only; required for a new scheduled in-person session, absent on migrated ones (AMB-01, §17) |

| Option | Verdict |
|---|---|
| **1. One `CLASS_SESSION` entity + `delivery_mode` + optional join details, with a rule: virtual ⇒ present, in-person ⇒ absent** | **RECOMMENDED** – VIR-04 is a single-row check (true by design); bookings, capacity, BQ1 and BQ2 unchanged |
| 2. Shared session + separate Virtual Details entity (1 — 0..1) | Tidier if virtual fields grow, but "virtual must have details" becomes a must-have-a-child rule that is much harder to enforce |
| 3. Separate in-person and virtual session entities | Rejected – bookings would point to two places, the capacity rule written twice, every report a union |

**Why this needs no rebuild:** adding virtual classes means one mode attribute and one optional attribute group; no entity, relationship or query
changes. Rooms later = one `ROOM` entity + an optional room link required when in-person, reusing the trainer no-overlap pattern. The trainer
no-overlap rule applies **across modes** (Comfort cannot teach virtual and in-person at once).

**Trade-offs stated:** in-person rows carry empty virtual fields; if virtual sessions gain many fields, move to option 2; hybrid sessions
(AMB-21) would need a third mode.

## 11. Member notes storage recommendation

**The actual data:** six notes for six of eleven members – four health (knee injury, asthma, pregnancy, and "lose 5 kg", a borderline goal
counted as health under AMB-37), one preference (morning classes) and one goal (10k training). Short sentences about one member: free text, not the nested, variable-shape, high-volume
data a document database is built for.

| Criterion | Relational (PostgreSQL) | Document store |
|---|---|---|
| Structure and flexibility | A text value holds any sentence; JSON available if notes gain structure | Very flexible – flexibility nothing here needs |
| Query requirements | No business question reads notes; lookup by member is trivial | Same |
| Relationship with members | Real foreign key | Copied member id that nothing checks (DQ-01 again) |
| Consistency | Anonymising a member and removing their notes in **one transaction** (AMB-26) | Two systems, no shared transaction; erasure can half-succeed |
| Access control and privacy | Database roles, separate restricted schema, row-level security if needed – one security model | Second set of users, permissions and network exposure – a second place health data can leak |
| Retention and auditing | Same audit mechanism and retention job as everything else | Separate tooling |
| Operational complexity | None added | Another database to run, back up, secure and connect from Java – for six sentences |

**RECOMMENDATION: relational, isolated, minimal.**

1. Store notes in PostgreSQL as `MEMBER_NOTE`, in a **separate schema** readable only by roles permitted to see health information (NOTE-03).
2. **Category is mandatory** (health / preference / goal) so preferences and goals can be shown more widely than health notes. Classifying the
   six migrated notes is a staff decision; borderline notes count as health (AMB-37).
3. **Append-only:** a correction is a new note that supersedes the old one – injury history ("knee injury" → "cleared for HIIT") is safety information.
4. **The audit log never copies note content** – only note id, action and actor – so health data does not spread to a less protected table.
5. **Retention is the one exception to "never delete":** notes may be removed a set time after a member leaves (NOTE-05); nothing else depends on a note.

**The objection, answered:** separation of health data is a fair principle, but a separate *database* is not automatically more secure – it is
one more system to secure. Isolation is achieved with a restricted schema and role. **Revisit** if notes become rich assessments, attachments
or large volumes.

## 12. Normalisation and 3NF justification

A functional dependency A → B means: knowing A fixes B.

| Form | Rule | Plain question |
|---|---|---|
| 1NF | Atomic values, no repeating groups, every row identifiable | One value per cell, and a key? |
| 2NF | 1NF + no attribute depends on only part of a composite key | Does every column need the *whole* key? |
| 3NF | 2NF + no non-key attribute depends on another non-key attribute | Does every column describe the key, and nothing else? |

### 12.1 The source export

`class_bookings.csv` is in 1NF (atomic values, key `booking_id`) and trivially 2NF (single-column key), but fails 3NF through transitive dependencies:

- `booking_id → member_email → name, phone, current_plan, notes`
- `booking_id → (class, datetime) → capacity, trainer`
- `current_plan → price` (in `plans.csv`)

Each chain is a fact copied up to 95 times – the cause of DQ-01 and DQ-05.
**Partial dependency example:** if Booking were keyed by (member, session) and kept `member_name`, the name would depend on only part of the key (2NF violation). Moving member facts to `MEMBER` removes it.

### 12.2 The proposed model

| Entity | Key (candidate keys) | Every non-key attribute depends on the key only? |
|---|---|---|
| Member | member_id (email) | Yes |
| Staff | staff_id | Yes (after fix 1) |
| Trainer | trainer_id = staff_id | Yes (after fix 2) |
| Membership Plan | plan_id (plan_code) | Yes |
| Plan Price | plan_price_id (plan_id + effective_from) | Yes – no end date, so no repeated fact |
| Membership Period | period_id (member_id + start_date) | Yes – end date not derivable because gaps are allowed |
| Class Type | class_type_id (name) | Yes |
| Class Session | session_id | Yes – session capacity is its own fact, not a copy of the type default |
| Booking | booking_id (legacy_booking_id) | Yes, with one controlled redundancy (fix 4) |
| Member Note | note_id | Yes |
| Audit Log | audit_id | See exception below |

Derived, therefore not stored: current plan, plan at booking, price at booking, booked count, places left, join date, trainer of a booking.

### 12.3 Redundancies found and fixed during review

1. `STAFF.role = trainer` duplicated the existence of a `TRAINER` row → role now describes job/access only.
2. `TRAINER.display_name` ("Comfort A.") derivable from `STAFF.full_name` → removed.
3. `MEMBER.status = left` derivable from having no open period → status is active / anonymised only.
4. `BOOKING.status` vs `cancelled_at`: "cancelled" ⇔ cancelled_at present → **kept as controlled redundancy** with a rule tying them, because
   status is the extension point for attendance states (no rebuild). Same for `CLASS_SESSION`.
   **Superseded 2026-12-12 (§16):** attendance was *not* added as a booking status, so "extension point" no longer justifies keeping
   `status`; the current justification (the indexes and rules filter on it) is in `docs/DESIGN_RATIONALE.md` §5.6. The capacity rule counts `status = booked`; an
   "attended" status would free the place and let a full class be overbooked. Status stays booked / cancelled; attendance is its own entity.

### 12.4 Deliberate exceptions

| Exception | Why acceptable |
|---|---|
| Audit old/new values hold a set of values (not strictly 1NF) | Technical record; no business question queries it (AUD-06) |
| Who/when on business rows *and* in the audit log | Two purposes by design: business history vs accountability |
| `billing_unit` combines unit and quantity ("per 10 classes") | No requirement calculates with it; split if class-pack balances are ever tracked |

## 13. Ambiguity log

Consolidated from Phase 1 (A-02, B-06, D-09), Phase 2 (U-01–U-12), Phase 3 (Q-01–Q-13), Phase 4 (AMB-01–29) and Phase 5 (AMB-30–40).
**Provisional** = my decision, approved by the reviewer with this model, that the studio owner has not confirmed (she was not
available to ask). **Open** = no decision yet. Nothing here is a requirement stated by the brief unless marked Resolved.

| ID | Question | Why it matters | Interpretations | Recommended decision | Impact on model | Confirm by | Status |
|---|---|---|---|---|---|---|---|
| **AMB-01** | Rubric: "a tutor or room booked twice". Brief: trainers, no rooms. Data: no rooms, no end times | Rubric "must never happen" example | Generic rubric wording; studio has rooms; both expected | "Tutor" = trainer; trainer no-overlap enforced **across in-person and virtual**. **Revised 2026-12-12 (§17): rooms are now modelled.** A `ROOM` entity; an in-person session *may* name a room (a virtual one may not); no room can hold two overlapping scheduled sessions. The room is optional because the export names no rooms, so the 21 migrated sessions keep "room not recorded" rather than an invented one. **Revised again 2026-12-12 (evaluation, §17): a new scheduled in-person session must name a room** (also when a session is switched to in person or its room is removed); migrated sessions keep no room, and the legacy import is exempt | `ROOM` entity, Session → Room link (required for new in-person sessions), room no-overlap rule | Reviewer | Provisional |
| AMB-02 | Is every export row a live booking? How do cancellations work? | All counts | All live; some cancelled | All 95 live at export; new system uses status and keeps cancelled records | Booking.status | Owner | Provisional |
| AMB-03 | Which of bookings 86–94 overfilled Strength 2025-02-07? | Seed cannot contain a breach | Highest id last; other | Seed 86–93; booking 94 kept as a refused test; **BQ1 shows 100 % (not 112.5 %), BQ2 Priscilla 20 (not 21)** | Seed and expected answers | Owner + reviewer | Provisional |
| AMB-04 | Booking 95: duplicate or guest? | BQ4 count | Re-entry; guest | Duplicate; not migrated; no guest bookings | One active booking per member per session | Owner | Provisional |
| AMB-05 | Which plan applies on a change day? | Booking 26 | Old until end of day; new from start | New plan from start of change date (exclusive end dates) | Period convention | Owner | Provisional |
| AMB-06 | No booking time; meaning of "when he made it" (BQ4); BQ3 measure | BQ3, BQ4 | Booking time; session time | Migrated `booked_at` = session time; BQ4 uses `booked_at`; BQ3 counts sessions 2025-01-29 to 2025-02-28 | Booking.booked_at mandatory | Reviewer | Provisional |
| AMB-07 | When did each first plan start? Current prices effective when? | BQ5 asks about a date before Yaa's first booking | Unknown | First known plan and current prices start **2025-01-20** – weakest assumption, labelled | Seed data | Owner | Provisional |
| AMB-08 | Time zone of class times | Virtual members elsewhere | Local; UTC | Ghana time (UTC+0); stored with time zone | Session start/end | Owner | Open |
| AMB-09 | Unbooked sessions / never-booked members | BQ1, BQ3 need "no activity" rows | None existed; not exported | One labelled test session and one labelled test member in seed data | Seed only | Reviewer | Provisional |
| AMB-10 | Why rows 84–95 were appended | Process insight | Late entry; batch | Not resolvable; no design impact | None | – | Closed |
| AMB-11 | Kojo / Abena later bookings | BQ3 | – | None after 2025-01-20 (re-checked) | None | – | Resolved |
| AMB-12 | Empty note = nothing to note? | Avoid empty records | Nothing; lost note | Nothing to note; no note row | Note.content mandatory | Owner | Provisional |
| AMB-13 | Must plan changes record who and when? | Disputes | Required; optional | Required | Period.recorded_by mandatory | Reviewer | Provisional |
| AMB-14 | Gaps in plan history? | One-answer rule vs leavers | No gaps; gaps on leaving | At most one plan; gaps only when membership ended | End date stored | Owner | Provisional |
| AMB-15 | Plan required to book (PLN-09)? Drop-ins? | Chargeability | Required; drop-ins | Required, PAY_AS_YOU_GO covers drop-ins. **Revised 2026-12-12 (§17): enforced by the database.** A new booking is refused unless the member has a membership period covering the day the booking is made (studio time), the same date BQ4 uses for "the plan he was on when he made it". Migrated bookings are exempt (they all have one anyway) | Booking rule (AK012), no new entity | Owner + reviewer | Provisional |
| AMB-16 | Charges / payments in scope? | Disputes mentioned, no data | Out; in | Out; plan and price on a date suffice | No Payment entity | Reviewer | Provisional |
| AMB-17 | Zero-price plans? | Price check | Positive only; free trials | Price > 0 | Check on Plan Price | Owner | Provisional |
| AMB-18 | Class duration | Trainer overlap needs end times | Per type; per session | End time per session; seed assumes 60 minutes | Session.ends_at mandatory | Owner | Provisional |
| AMB-19 | Capacity per type or per session | Virtual capacity | Type; session | Per session; type holds a default | Session.capacity | Reviewer | Provisional |
| AMB-20 | Co-led sessions? | BQ2 | One; many | Exactly one trainer | Session.trainer_id | Owner | Provisional |
| AMB-21 | Virtual: capacity, joining details, hybrid, pricing | Change without rebuild | Many | Existing sessions in-person; one session entity with mode; virtual has capacity and join details; no hybrid; same plans | Option 1 (§10) | Owner | Provisional |
| AMB-22 | Cancellation timing; capacity reduction | Freeing places | Until start; cut-off | Cancel until session start; capacity never below active bookings | Rules | Owner | Provisional |
| AMB-23 | Who is "Front desk (Esi)"? Change log includes "Owner" | Identifiable "who" | Staff Esi; member Esi Quaye | Staff rows "Esi (front desk)" and "Owner"; not linked to member Esi Quaye | Staff entity | Owner | Provisional |
| AMB-24 | What else is audited? | Accountability | Minimum; wider | Bookings, prices, plan periods, capacity, session time / trainer / cancellation; notes audited without content | Audit triggers | Owner | Open |
| AMB-25 | Notes: purpose, access, retention, storage | Health data | – | **Storage decided:** relational, isolated schema (§11). Access (trainers of the member + managers?) and retention period still open | Member Note | Owner + legal advice | Open |
| AMB-26 | Member erasure vs history | Privacy | Delete; anonymise | Anonymise personal details and remove notes; keep bookings and periods. Notes are deleted in the same transaction since 2026-12-12 (trigger `trg_member_anonymise_erases_notes`). The admin-only legacy CSV copy holds no member names, e-mails, phones or notes after the import (same date). *Outside the database:* the input files in `data/` still hold them (`docs/DESIGN_RATIONALE.md` §9.4–9.5). A member **with no history** may be deleted outright (AMB-47) | Member.status; FKs refuse delete | Reviewer + legal | Provisional |
| AMB-27 | Email required? Phone needed? | Identity; data minimisation | Required; optional | Email required and unique ignoring case; phone optional pending owner | Member attributes | Owner | Open |
| AMB-28 | Do studio-cancelled sessions appear in BQ1? How are their bookings shown? | Report completeness | Include; exclude | Included, labelled cancelled; bookings unchanged, status derived from the session. BQ2 and BQ3 leave them out (AMB-48) | No copy on bookings | Owner | Provisional |
| AMB-29 | Refuse changes with no identifiable user? | Audit bypass | Refuse; allow | Refuse; migrated rows use the "Legacy import" staff identity | Exactly-one-actor rule | Reviewer | Provisional |
| AMB-30 | Do members book for themselves, or only through staff? | Who can be an actor | Staff only; both | Both: staff and member actor links, exactly one filled | Drop member links if staff-only | Owner | Provisional |
| AMB-31 | Are trainers system users or only class leaders? | Actor and permissions | Users; teaching only | Trainer is a Staff specialisation either way | Permissions only | Owner | Provisional |
| AMB-32 | Does the studio change pack sizes / billing units? | Where billing unit lives | Never; sometimes | Plan attribute; a changed unit is a new plan | Move to Plan Price if frequent | Owner | Provisional |
| AMB-33 | How are mistakes in history corrected? | No-edit rule vs real errors | None; audited | Owner/manager only, always audited | Permission rule | Reviewer | Provisional |
| AMB-34 | Are disputes themselves recorded? | Brief mentions disputes | Entity; investigation only | Not recorded; model supports investigation (BKG-07) | Dispute entity would come with charges | Reviewer | Provisional |
| AMB-35 | Can plan changes be back-dated? | Late entry by front desk | Never; freely; limited | Back to the start of the current open period only | Period rule | Owner | Provisional |
| AMB-36 | Until when can a session be booked? | Booking past or cancelled sessions | Any time; until start; cut-off | Only scheduled sessions that have not started | Cross-row rule | Owner | Provisional |
| AMB-37 | Who classifies migrated notes? Is "Wants to lose 5 kg" health? | Restricted access | Goal; health | Staff classify; borderline = health | Seed only | Owner | Provisional |
| AMB-38 | Can prices be back-dated? (PLN-12) | Silent change of past answers | Allowed; forbidden | Forbidden except migration | Plan Price rule | Owner | Provisional |
| AMB-39 | Are trainers restricted to class types they are qualified for? | Wrong trainer on a class | No rule; qualification list | Not modelled – no evidence in brief or data | Would add a Trainer ↔ Class Type associative entity | Owner | Provisional |
| AMB-40 | Must session reschedules be reportable business history? | Disputes about moved classes | Audit only; Reschedule entity | Audit log only (AUD-07) | Would add a Session Change entity | Owner | Provisional |
| AMB-41 | Where is attendance stored? | Capacity must never break | Booking status `attended`; separate entity | Separate `ATTENDANCE` entity (0..1 per booking) | New entity; booking unchanged | Owner | Resolved 2026-12-11 |
| AMB-42 | When is a missing check-in a no-show? | Old data has no attendance at all | Any past booking without check-in; tracking start date; register closed | Only after the class's register is closed; otherwise "not recorded" | New `SESSION_REGISTER` entity; no-show derived | Owner | Resolved 2026-12-11 |
| AMB-43 | When may a member be checked in? | Late check-ins weaken dispute evidence | Any time; class day; window | 30 minutes before the start until the end of the class | Rule (AK011) | Owner | Resolved 2026-12-11 |
| AMB-44 | How is a mistaken check-in corrected? | History is never lost | Delete; edit; void | Owner/manager voids it with a reason; the row stays | Void attributes on `ATTENDANCE` | Owner | Resolved 2026-12-11 |
| AMB-45 | The brief asks for a real delete in the Java layer, but sessions are history (SCH-05). May a session ever be deleted? | Full CRUD vs history never lost | Never; always; only before it becomes history | Only a session created by mistake – still scheduled, not started, never booked – may be deleted; the delete is audited. Everything else is cancelled (D-01, 2026-12-12; added to the model after the reviewer's approval) | Trigger `trg_class_session_delete_rules`; app role DELETE on `class_session` (and, since AMB-47, on `member`) | Reviewer | Provisional |
| AMB-46 | May a member hold places in two classes that overlap in time? | A member cannot be in two classes at once; a second place blocks someone else | Allowed; refused | Refused for a new booking: a member cannot have two active bookings for scheduled classes whose times overlap (in person or virtual). The export has no such pair (no member has two bookings at the same start time). Added 2026-12-12 (§17) | Booking rule (AK013), also checked when a class is rescheduled | Owner | Provisional |
| AMB-47 | The brief asks for full CRUD in the Java layer, but members are history (AMB-26). May a member ever be deleted? | Full CRUD vs history never lost | Never; always; only before they become history | Same principle as AMB-45: a member **created by mistake** – no booking, plan period or note, and never named as the actor of a change – may be deleted, and the delete is audited. Anyone with history is anonymised instead. Added 2026-12-12 (§17) | Trigger `trg_member_delete_rules`; app role DELETE on `member` | Reviewer | Provisional |
| AMB-48 | Do bookings on a class the studio cancelled count in BQ2 (trainer ranking)? | Consistency between BQ2 and BQ3 | Count them as demand; leave them out | Left out: a trainer is credited only for classes that went ahead, the same rule BQ3 uses for "coming". BQ1 still lists cancelled sessions, labelled. No seeded session is cancelled, so the BQ2 answer is unchanged (44 / 27 / 20). Added 2026-12-12 (§17) | Query rule only | Owner | Provisional |

**Totals: 48 entries – 38 provisional, 4 open (AMB-08, 24, 25, 27), 5 resolved (AMB-11, AMB-41–44), 1 closed.**
*(2026-12-12, after the grading review: AMB-46–48 added; AMB-01 and AMB-15 revised, see §17.)*
*(Phase 10 review, 2026-12-12: the line previously read "40 entries … 1 resolved", written before AMB-41–44 were added.)*

> **Phase 10 note – decisions recorded here that are not implemented.** "Every member has at least one period" (§7) and category-based
> access to notes (AMB-25) are not enforced. *(AMB-15, a plan is required to book, was on this list; since 2026-12-12 the database
> enforces it, §17.)* Full list:
> [`docs/ASSUMPTIONS_AND_DECISIONS.md`](docs/ASSUMPTIONS_AND_DECISIONS.md) §4.
(Correction: Phase 4's summary said "22 provisional, 5 open"; its table actually held 23 provisional and 4 open.)

## 14. Traceability matrix

| Requirement | Business rule | Entity / relationship | Design decision | Verification scenario |
|---|---|---|---|---|
| FR-01 unique members | MEM-01, MEM-02 | Member | Surrogate key; email unique ignoring case | S-08 |
| FR-02, FR-05 plans and prices | PLN-07, PLN-08, PLN-12 | Plan 1 — 1..\* Plan Price | Start date only; no back-dating | S-15, S-16, S-32 (new: back-dated price refused) |
| FR-03, FR-04 plan history | PLN-01–05, PLN-10, PLN-11 | Membership Period (associative) | Half-open periods; change in one transaction | S-11, S-12, S-13, S-14 |
| FR-06 trainers | SCH-01 | Staff 1 — 0..1 Trainer; Trainer 1 — 0..\* Session | Specialisation gives the FK guarantee | S-24 |
| FR-07, FR-08 classes and sessions | CAP-05, SCH-03 | Class Type 1 — 0..\* Session | Capacity per session | S-25 |
| FR-09, NFR-16 virtual | VIR-01–04 | Session.delivery_mode, join_details | Single entity + conditional check | S-26 |
| FR-10, FR-11 bookings | BKG-02, BKG-04 | Booking (associative Member ↔ Session) | booked_at and actor mandatory | S-01 |
| **FR-12, NFR-04 capacity** | **CAP-01–07** | Session ↔ Booking | **Lock the session, then count; one-way status** | **S-02, S-03**, S-04, S-05, S-06 |
| FR-13, FR-14 booking history | BKG-01, BKG-03, BKG-05, BKG-06 | Booking status and cancellation fields | Never deleted; no separate history entity | S-04, S-07, S-10, S-19 |
| FR-15, FR-16, FR-17, NFR-09 audit | AUD-01–08 | Audit Log; actor links | Business history separate from audit | S-15, S-22, S-23 |
| FR-18 notes | NOTE-01–05 | Member 1 — 0..\* Member Note | Relational, isolated, append-only, no content in audit | S-31, S-34 (new: audit row holds no note content) |
| FR-19 / BQ1 | RPT-01 | Session outer join Booking | Sessions exist without bookings | S-29, S-27 |
| FR-20 / BQ2 | SCH-01 | Trainer → Session → Booking | No direct Booking → Trainer | S-30 |
| FR-21 / BQ3 | – | Member outer join Booking | Members exist without bookings | S-28 |
| FR-22 / BQ4 | PLN-03 | Booking + Period on booked_at date | Plan derived, not copied (D-C) | S-17, S-18 |
| FR-23 / BQ5 | PLN-01, PLN-11 | Membership Period | One range lookup | S-14 |
| Rubric "tutor booked twice" | SCH-02 | Session trainer + time range | Applies across modes | S-24, S-26 |
| Rubric "room booked twice" | SCH-04 | Not modelled (AMB-01) | Extension documented | Reviewer decision |
| NFR-02 3NF | – | All | §12 fixes; controlled redundancy stated | Design review |
| NFR-03, BKG-08 no orphans | BKG-08 | All foreign keys | Refuse deletion; anonymise members | S-19, S-20, S-21 |
| AMB-36 booking window | – | Booking → Session status and start | Scheduled, not-yet-started sessions only | S-33 (new: booking a cancelled or past session refused) |

**Hand-checked expected answers** (re-verified against the raw CSV in Phase 5, assuming AMB-03 and AMB-04):

| Scenario | Expected |
|---|---|
| S-14 (BQ5) | Yaa on 2025-02-01 → MONTHLY; 2025-02-13 → MONTHLY; 2025-02-14 → CLASS_PACK |
| S-17 (BQ4) | Kwame: 10 bookings. 2, 6, 12, 87 (3–7 Feb) → PAY_AS_YOU_GO; 26, 40, 48, 51, 69, 74 (10–25 Feb) → MONTHLY; booking 95 absent |
| S-28 (BQ3) | Kojo Anane, Abena Osei, plus the labelled test member |
| S-29 (BQ1) | Every February session; test session 0 %; Strength 2025-02-07 8/8 = 100 %; Pilates 2025-02-04 5/8 |
| S-30 (BQ2) | Comfort A. 44, Daniel K. 27, Priscilla O. 20 |

**Challenges raised by the matrix:** `MEMBER.phone` traces to no requirement (AMB-27); `created_at` on Member and Session traces to the audit
need only. No requirement lacks an entity and no entity lacks a requirement, apart from Room (deliberate, AMB-01).

## 15. Decisions requiring reviewer approval

In priority order for the modelling check-in:

| # | Decision | Ref | Why it needs approval |
|---|---|---|---|
| 1 | Tutor = trainer; trainer no-overlap across modes; rooms not modelled | AMB-01 | Rubric names rooms; brief does not |
| 2 | Lock-and-count for capacity (stored counter as fallback) | §9 | The core "must never happen" rule |
| 3 | Seed 86–93; booking 94 as a refused test; BQ1/BQ2 differ from the raw export | AMB-03 | Changes expected answers |
| 4 | Labelled test rows for an unbooked session and a never-booked member | AMB-09 | Must not read as invented evidence |
| 5 | Charges out of scope; plan derived from periods, never copied onto bookings | AMB-16, D-C | Determines how disputes are answered |
| 6 | First plans and current prices start 2025-01-20 | AMB-07 | Weakest assumption; needed for BQ5 |
| 7 | 60-minute sessions | AMB-18 | Needed for trainer overlap |
| 8 | Bookings only; attendance out of scope – *later added as the improvement beyond the brief (§16), without changing bookings or capacity* | D-B | Capacity applies strictly |
| 9 | Changes with no identifiable actor refused; "Legacy import" identity; staff and member actor links | AMB-29, AMB-30 | Affects the Java layer |
| 10 | Plan changes audited; members anonymised, never deleted | AMB-13, AMB-26 | Beyond the brief's explicit wording |
| 11 | Notes relational in an isolated schema; audit holds no note content | §11, AMB-25 | Graded design call |
| 12 | PLN-09 enforced by the application, not the database – *revised 2026-12-12: now enforced by the database (§17)* | AMB-15 | Rubric favours database enforcement |
| 13 | Booking/session status kept alongside cancelled_at (controlled redundancy) | §12.3 | Departs from strict 3NF |

**Gate:** no production DDL and no Phase 6 work until the reviewer has checked this document, the conceptual and logical ERDs, and the ambiguity log.
*Approval reported (verbally) on 2026-12-11 at 15:53. Phase 6 work began at 15:49, four minutes earlier (`docs/process/IMPLEMENTATION_NOTES.md` §0);
the first schema commit is at 17:21. No written reviewer feedback is in the repository yet, and changes made after the approval
(DEV-01, DEV-02, AMB-45, the attendance entities) are listed in `docs/ASSUMPTIONS_AND_DECISIONS.md` §5 for the reviewer.*

### 15.1 Live-review preparation

These are my modelling decisions. For each one I should be able to give the reason in one sentence:

1. Why Staff with a Trainer specialisation rather than a role column?
2. Why dated price records rather than relying on the audit log?
3. Why PLN-09 is now a database rule, and why it checks the day the booking was made rather than the class day? (§17)
4. Why plan *periods* rather than a log of plan *changes* make BQ5 easy?
5. Why Plan Price has no end date but Membership Period does?
6. Why the audit log's `record_id` has no foreign key, and why that is acceptable?
7. Why capacity is a rule and not a cardinality?
8. Lock-and-count vs a stored counter – which, and why?
9. Why notes are not in a document database (two sentences)?
10. Why booking status is kept even though it is derivable from `cancelled_at`?

## 16. Improvement beyond the brief: attendance tracking (added 2026-12-12)

**Gap it closes.** BQ3 ("which members have quietly stopped coming") can only be answered from bookings, and a booking is not a visit: a
member who books every week and never turns up looks healthy, and a no-show blocks a place in a class others were turned away from
(D-B listed this as the candidate improvement).

**Model.** Two event entities, drawn in both ERDs:

- `ATTENDANCE` – 0..1 per booking, keyed by `booking_id`: checked in at / by; optional void at / by / reason.
- `SESSION_REGISTER` – 0..1 per session, keyed by `session_id`: closed at / by.

**No-show is derived, never stored:** an active booking in a class whose register is closed, with no valid check-in. A stored no-show flag
would be a second copy of that fact and could disagree with it (3NF). Classes without a closed register – all migrated history – are
"not recorded", so nobody is labelled a no-show without evidence.

**3NF.** Every `ATTENDANCE` attribute depends on the check-in (key `booking_id`), not on the member or the session, which are reached
through the booking (no copies). The void attributes describe the same check-in. `SESSION_REGISTER` attributes depend only on the session.

**Rules (database, AK011 / AK006 / AK009):** check-in from 30 minutes before the start until the end, active bookings in scheduled classes
only, none after the register is closed; the register is closed once, not before the start; a checked-in booking cannot be cancelled, nor a
class with check-ins; check-ins are never edited or deleted, an owner/manager voids them with a reason; times are set by the database; every
row has an active, accountable staff author and is audited (AMB-41 – AMB-44).

**What did not change:** bookings, the capacity rule (a checked-in member still holds the place), BQ1–BQ5. Implementation:
`db/schema/20_attendance.sql`; reports `attendance_by_member` / `attendance_by_class` (`sql/attendance_report.sql`); evidence in
`docs/process/VERIFICATION_REPORT.md` §11A.

## 17. Changes after the grading review (2026-12-12)

A self-assessment against the rubric found four places where the model asked a reader to accept a gap. Each was closed with the
smallest change that keeps every earlier answer and rule intact. The owner-facing decisions are in the ambiguity log (§13).

| Change | Why | Model impact | Ambiguity entry |
|---|---|---|---|
| **Rooms modelled.** New `ROOM` entity. An in-person session may name a room, a virtual session may not, and a room never holds two overlapping scheduled sessions (the same rule as for trainers) | The rubric names "a room booked twice" as a thing that must never happen | One entity, one optional link, one overlap rule. The 21 migrated sessions keep no room: the export does not say where they were held, and inventing a room would be invented data | AMB-01 |
| **A plan is required to book**, enforced by the database for every new booking | The rule was in the model but nothing enforced it (PLN-09) | A booking rule; no new entity. The plan is looked up on the day the booking is made, the same date BQ4 uses | AMB-15 |
| **No overlapping bookings for one member** | A member cannot attend two classes at once, and the second place blocks someone else | A booking rule, checked again when a class is rescheduled | AMB-46 |
| **A member created by mistake may be deleted** | "Full CRUD" for members without losing history | A delete rule mirroring AMB-45 for sessions; members with any history are still anonymised | AMB-47 |
| **BQ2 counts only classes that went ahead** | BQ2 and BQ3 treated studio-cancelled classes differently | Query rule only; BQ1 still lists cancelled sessions | AMB-48 |

**Later the same day (evaluation of the fixes):**

| Change | Why | Model impact | Ambiguity entry |
|---|---|---|---|
| **A room is required for a new scheduled in-person session** | With an optional room, two roomless in-person classes at the same time were accepted, so "a room booked twice" was prevented only where a room was recorded | Session → Room becomes required for new in-person sessions (and when a session becomes in person or loses its room). The 21 migrated sessions keep no room; the legacy import is exempt; virtual sessions still have none | AMB-01 |
| **A staff member's own login can act only as that staff member** | The application names the actor, so a session could credit a change to any active staff member (D-03) | `STAFF` gains an optional own database login. A session connected with that login cannot name anyone else as the actor (nor a member). The shared application login is not anyone's own login, so it still names the person at the desk; the audit records which login was used | D-03 |

**What did not change:** the capacity rule, history and audit rules, the existing entities and keys, and the answers to BQ1–BQ5 on the
seeded data. Implementation: `db/schema/` for a fresh build, `db/dev_changes/008_review_fixes.sql` for a database built before it.

