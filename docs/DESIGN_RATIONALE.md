# Design rationale – Akoma Fitness Studio database

The owner needs four things:

1. **Answers to her questions:** how full classes were, which trainers are the busiest, who has stopped coming, and which plan a member
   was on at any date.
2. **A class that can never be booked past capacity.**
3. **History that is never lost.**
4. **To know who changed a price or a booking, and when.**

Every decision below is judged against those four. Internal codes such as AMB-01 or D-01 are explained in
[`GLOSSARY.md`](GLOSSARY.md). Detail and evidence: [`MODEL.md`](../MODEL.md) (model and ambiguity log),
[`IMPLEMENTATION_NOTES.md`](process/IMPLEMENTATION_NOTES.md) (schema), [`VERIFICATION_REPORT.md`](process/VERIFICATION_REPORT.md) (tests). All
table and constraint names below are the real names in `db/schema/`.

## Summary (one page)

My decisions, what I rejected, and what each gives the owner. Sections 1–11 hold the detail and the evidence.

| Decision | Rejected alternative | What it gives the business |
|---|---|---|
| A **booking is an event row** with its own id, who/when, and status `booked` → `cancelled` | Composite key (member, session) | A member can cancel and rebook. Every dispute can be reconstructed (Q4) |
| **Plan history as periods** `[start, end)`, which can't overlap (EXCLUDE) | A "current plan" column; a log of changes | "Which plan on date X" is one lookup (Q5). An old plan never disappears |
| **Prices as dated rows**: append-only, never back-dated | Updating the price in place | The price on any past date stays answerable |
| **Trainer = a specialisation of staff** (PK = FK) | A free-text trainer name | "Led by a trainer" is a foreign key; a trainer can't be double-booked (EXCLUDE on time range) |
| **Room as its own table**, required for a new in-person session (AK014), with the same no-overlap rule as trainers | No rooms (the CSVs have none); an optional room; a room required on every row | A room can't be booked twice. Old sessions keep no room, because no room data was invented |
| **Booking rules in the database**: a plan is needed on the booking day; a member can't hold two overlapping classes | Leaving both to the application | No client can book a member who has no plan, or put one person in two classes at once |
| **Capacity per session, enforced by a trigger** that locks the session row and then counts the bookings | A stored counter; relying on SERIALIZABLE; one row per place | A class can't be overbooked, even by simultaneous bookings (race tests: 6 connections for 2 places → exactly 2; 8 Java threads → exactly 2, §7.5) |
| **Rules in the database** (CHECK, UNIQUE, EXCLUDE, triggers). Every FK is **RESTRICT**, plus one NO ACTION for the note correction chain | Validation in Java only; CASCADE | No client can bypass a rule. A parent that is in use is history, so deleting it is refused rather than cascaded |
| **Audit written by a trigger**; every change needs an actor | Logging in the application | Who changed what and when, for every insert, update and delete |
| **Surrogate keys**, natural keys kept as UNIQUE | E-mail as the key | E-mail addresses can change without breaking history |

**Normalisation (3NF).** The export repeated member, plan, class and trainer on every booking row. I split it into `member`,
`membership_plan` + `plan_price`, `membership_period`, `staff`/`trainer`, `class_type`, `class_session` and `booking`. Each non-key
column now depends on its own key only. The plan a booking was made under is **derived** from the date, not copied. The one
deliberate redundancy is `status` stored next to `cancelled_at`, which a CHECK keeps consistent (§5.6).

**What "delete" means here.** Nothing that is history is deleted: members with history are anonymised, and sessions that were
booked, have started or were cancelled are cancelled. A row **created by mistake** is not history yet, so it is really deleted, and
the delete is audited: a session that is still scheduled, in the future and never booked (D-01), or a member with no booking, plan,
note or recorded action (AMB-47). The database decides which case applies (`trg_class_session_delete_rules`,
`trg_member_delete_rules`). The Java layer offers `delete()` and `cancel()` for sessions, and `delete()` and `anonymise()` for members.

**Virtual classes without a rebuild (§8).** `class_session.delivery_mode` (required, no default) and `join_details`, tied together by one
CHECK. No new table, no changed query. Capacity, history and the trainer no-overlap rule apply to both modes, including a trainer moving
between in-person and virtual classes.

**Free-form notes: my recommendation is PostgreSQL, isolated (§9).** The notes get their own schema (`akoma_private`) and role, a
required category, append-only corrections, and no note text in the audit. Deletion is allowed only for retention. I rejected a
document store: the notes are few and short and always belong to one member. They need the same backups and access control as the member row,
and erasure in the same transaction when a member is anonymised (automated since 2026-12-12: §9.4). A second store would duplicate member identity and double the places where health data can leak.
After the import, the raw CSV copy no longer holds notes or phone numbers (D-04), and since 2026-12-12 no member names or e-mail
addresses either; the independent query tests read `data/*.csv` instead (§9.5). I would revisit the choice if notes grew into large
media or needed full-text search at scale.

**Trust boundary (D-03).** The audit records *who* from `akoma.set_actor_staff(id)`. The application cannot create or change staff,
so it cannot invent an owner to act as. On the shared application login it is still trusted to name the real person behind each
change. A staff member with their own database login (`staff.db_login`, evaluation of the fixes, 2026-12-12) can act only as
themself under it (AK008), checked both in `set_actor_staff` and where the actor is read, so `set_config` cannot get round it.
Since 2026-12-12 every audit row also records the database login (`audit_log.session_login`). With one shared application login
that tells "the application" from "an admin session", not one person from another (§9.5).

**Rooms (AMB-01).** The rubric says a room must never be booked twice, but the CSVs have no rooms. So `room` is its own table and
`class_session.room_id` is allowed only for in-person classes. A second EXCLUDE (room, time) stops a double-booked room, exactly as
for trainers. The 21 migrated sessions keep no room rather than an invented one, so the column stays nullable. Since the evaluation
of the fixes (2026-12-12) trigger `trg_class_session_room_available` refuses a new scheduled in-person session without a room, a
change to in person without one, and taking the room away (AK014); only the legacy import is exempt. Without that, two roomless
in-person classes at the same time were accepted. A room in use is deactivated, never deleted.

**Studio-cancelled classes (D-11, AMB-48).** Their bookings keep status `booked`; the session status records that the class did not
happen. Q1 still lists the class, labelled cancelled, with how full it was. Q2 and Q3 ignore those bookings: the trainer did not teach
the class, and the member did not come. Both queries now use the same rule.

**Improvement beyond the brief (§10):** attendance tracking, so "stopped coming" can mean *stopped attending*, not just stopped booking.

## Contents

0. Summary (one page, above)
1. Key modelling decisions
2. Entities: what each one is and why it is a separate table
3. Relationships and cardinality
4. Keys and constraints
5. Normalisation
6. Historical data: membership, bookings, prices and audit
7. The rule that must never break: capacity
8. Virtual classes without a rebuild
9. Where the free-form notes live
10. Improvement beyond the brief
11. What testing changed

## 1. Key modelling decisions

| Decision | Why | Rejected alternative |
|---|---|---|
| **A booking is an event with its own identity** (member, session, who booked, when, status), not just a link between a member and a session | A member may cancel and book the same class again, and a dispute needs to know who booked and when | A composite key (member, session), which cannot hold a rebooking |
| **Plan history is stored as membership periods** `[start, end)` per member | "Which plan was she on on 14 February?" becomes a lookup, and a plan change never overwrites the old plan (the spreadsheet's core failure) | A "current plan" column, which loses history |
| **Prices are dated rows**, never edited and never back-dated | The price on any past date stays answerable. A changed price is a new row that records who entered it and when | Updating the price in place |
| **Capacity is stored per session** (the class type only holds a default) | A virtual Yoga class can have a different capacity from an in-person one | Capacity on the class type only |
| **A trainer is a specialisation of staff** | One person can be both desk staff and a trainer, and "led by a trainer" becomes a foreign key | A free-text trainer name (the spreadsheet) |
| **Nothing that is history is deleted.** Bookings and sessions are cancelled, members anonymised, periods closed. Only a session created by mistake (scheduled, future, never booked) may be deleted, and that delete is audited (D-01) | History is never lost, so a dispute can always be reconstructed | Deleting rows, or soft-delete flags with no rules behind them |
| **Every change has an identifiable actor** (the row's "by" column or the transaction's actor) and an audit row. The database stamps booking and cancellation times | "Who changed it and when" without trusting the client. Phase 9 closed the last gaps: no change can be credited to the system identity or a former employee, and a cancellation cannot be back-dated | A free-text "changed by" field, or logging in the application only |
| **Rules live in the database** (constraints and triggers), not only in Java | No client can bypass them: not the Java app, not psql, not a future web page | Validation in the application only |
| **Surrogate keys, with natural keys kept as UNIQUE** | E-mail addresses change and have case variants, and two sessions can start at the same moment once virtual classes run | E-mail, or (class, date and time), as the primary key |

## 2. Entities: what each one is and why it is a separate table

The CSV export had **one row per booking**, and each row also carried the member's details, the class details and the notes. Every
table below takes one of those mixed-in subjects out and gives it a home of its own. The rule of thumb: **if a fact can exist, or change,
without a particular booking, it does not belong on the booking.**

| Table | Business concept | Why it is stored separately |
|---|---|---|
| `member` | A customer | A member exists before their first booking and after their last one. BQ3 must list members who **never** booked, which the export could not even represent |
| `staff` | Anyone who works at the studio, plus one *system* row, "Legacy import" | "Who changed it" must point to a real person, not free text such as "Front desk (Esi)". The system row lets migrated data carry an honest author |
| `trainer` | A staff member who can lead classes | Teaching is a capability, not a separate person. Keeping it in its own table means `class_session.trainer_id` can only point to someone who can teach (see §3) |
| `membership_plan` | A product: MONTHLY, CLASS_PACK, PAY_AS_YOU_GO | The product's name and billing unit don't change when its price changes, and they are shared by many members |
| `plan_price` | What a plan costs from a given date | A price changes over time while the plan stays the same. Separate dated rows keep every past price (§6.4) |
| `membership_period` | "Member X was on plan Y from A until B" | This is the history the spreadsheet threw away. One row per period answers BQ4 (the plan when booked) and BQ5 (the plan on a date) |
| `class_type` | Yoga, Spin, Strength, Pilates | The type name and defaults are shared by every session of that type |
| `class_session` | One scheduled occurrence of a class | It has its own time, trainer, capacity and delivery mode, and must exist with **zero** bookings (BQ1) |
| `booking` | A member holding a place in a session | It's an event with its own time, author and status. It links a member to a session without copying either |
| `audit_log` | Who changed which row, when, and from what to what | A technical record of accountability, kept apart from the business tables so it can be append-only |
| `akoma_private.member_note` | A free-form note about a member | It holds health information, so it sits in a separate schema with separate permissions (§9) |
| `attendance` *(improvement)* | A member was checked in for a booking | Checking in must not change the booking, or the capacity count would change (§10) |
| `session_register` *(improvement)* | A class's register was closed | It separates "absent" from "attendance not taken" |

**Considered and rejected** (`MODEL.md` §6):
- **A *plan change* table.** It would store the same fact as the periods a second time.
- **A *person* supertype for members and staff.** It would blur customers and employees, and that difference matters for who may read
  health notes.
- **A *payment* table.** Charges are out of scope (AMB-16).
- **A *booking history* table.** A booking has two states and one transition, and `audit_log` already records every change to it.

## 3. Relationships and cardinality

| Relationship | Cardinality | What it means for the business | How it is enforced |
|---|---|---|---|
| Member → Booking | 1 to 0..* | Kwame has many bookings. The test member has none, which is why BQ3 needs an outer join | FK `fk_booking_member` |
| Class session → Booking | 1 to 0..* | A session can have no bookings (BQ1). The **upper limit is the session's capacity**, a number stored per session, so it is a business rule rather than a cardinality | FK `fk_booking_session`, plus the capacity trigger (§7) |
| **Member ↔ Session** | **many-to-many**, resolved by `booking` | Members book many classes, and each class has many members | `booking` is the associative entity, with its own key, time, author and status |
| Member → Membership period | 1 to 0..* | Kwame moved from PAY_AS_YOU_GO to MONTHLY, so he has two periods | FK `fk_membership_period_member` |
| **Member ↔ Plan over time** | **many-to-many, but at most one plan on any date**, resolved by `membership_period` | A member can hold several plans over the years, but never two at once | The "one at a time" rule is the exclusion constraint `ex_membership_period_no_overlap` |
| Plan → Plan price | 1 to 1..* | Every plan that is sold has a price history | FK `fk_plan_price_plan`. The minimum of one is ensured by the seed and the process, not by a constraint |
| Trainer → Class session | 1 to 0..* | Each session has **exactly one** trainer (AMB-20). A new trainer may lead nothing yet | `trainer_id NOT NULL` + FK `fk_class_session_trainer`. No double booking: `ex_class_session_trainer_no_overlap` |
| Class type → Class session | 1 to 0..* | Yoga has many sessions | FK `fk_class_session_class_type` |
| Staff → Trainer | 1 to 0..1 | Some staff teach, and every trainer is exactly one staff member | `trainer.trainer_id` is both the primary key and the FK to `staff` |
| Staff *or* Member → Booking (booked or cancelled by) | **exactly one of the two** | The front desk books on a member's behalf, or the member books online (AMB-30) | `ck_booking_exactly_one_booker`, and a member may only book their own place (`ck_booking_member_books_only_self`) |
| Staff → every history row (recorded, created, written, checked in or closed by) | 1 to 0..* | Every history row has an identifiable author | NOT NULL FKs to `staff` |
| Member → Member note, and note → the earlier note it corrects | 1 to 0..*; 0..1 to 0..1 | A correction is a new note pointing to the one it replaces | `fk_member_note_member`. The composite FK `fk_member_note_supersedes_same_member` makes sure a note can only correct a note **of the same member** |
| Booking → Attendance; Session → Session register *(improvement)* | 1 to 0..1 | A booking is checked in at most once, and a register is closed at most once | The FK is also the primary key (`pk_attendance`, `pk_session_register`) |

**Deliberately absent relationships**
- **Booking → Plan.** The plan is derived from the periods by date. A copy is exactly what went stale in the spreadsheet (DQ-04).
- **Booking → Trainer.** The trainer is reached through the session. A copy could disagree with it.
- **Audit log → the audited row.** The log covers 12 tables and must outlive the row it describes, so it has no FK. Its actor columns do
  have FKs.

**Why every foreign key refuses deletes.** There are 26 foreign keys. 25 are `ON DELETE RESTRICT` and one is `NO ACTION`; none
cascade or set null. The business rule behind them is **history is never deleted, so nothing that history points to can be deleted.**
A cascade on `booking → member` would quietly erase a member's bookings, which is the dispute evidence the owner asked for. Instead,
members are anonymised, sessions cancelled, trainers and plans deactivated. The single `NO ACTION` is on the note-correction chain:
deleting one corrected note on its own is still refused, but a retention job could delete a member's whole chain in one statement
(see the comment in `12_member_note.sql`). Every key also uses `ON UPDATE RESTRICT`, because identity keys never change.

## 4. Keys and constraints

### 4.1 Primary keys

Every table except three uses a database-generated surrogate key (`bigint GENERATED ALWAYS AS IDENTITY`). The natural candidates all fail
as primary keys:

| Natural candidate | Why it fails as a primary key | Kept as |
|---|---|---|
| Member e-mail | It changes. It had case variants in the export (`KWAME.O@…` vs `kwame.o@…`, DQ-01). It is blanked when a member is anonymised | `uq_member_email` on the stored lower-case value (`ck_member_email_normalised`) |
| Plan code | Codes could be renamed | `uq_membership_plan_code` |
| (class type, start time) for a session | Two sessions of the same type can run at the same time once virtual classes start | Not unique, on purpose. The real rule, "no trainer in two places at once", is enforced instead |
| (member, session) for a booking | A member can cancel and book again, giving two rows for the same pair | `uq_booking_one_active_per_member_session`: unique among **active** bookings only |
| Class type name | Case and spacing variants | `uq_class_type_name_ci` on `lower(btrim(name))` |

**The three exceptions.** `trainer`, `attendance` and `session_register` reuse their parent's key (`trainer_id` = `staff_id`,
`booking_id`, `session_id`). That makes the 0..1 cardinality true by construction: a second check-in for the same booking would need a
duplicate primary key, so it is impossible.

### 4.2 Constraints that make business rules true by design

| Constraint | Business rule it encodes | What would go wrong without it |
|---|---|---|
| `NOT NULL` on every "by" column and every event time | AUD-01: every history row has an author and a time | Rows that answer "who and when" with nothing |
| `ck_booking_status`, `ck_booking_cancellation_consistent` | A booking is either booked (with no cancellation details) or cancelled (with a time and exactly one canceller) | A "cancelled" booking with no record of who cancelled it, which is useless in a dispute |
| `ck_booking_cancelled_after_booked` | A booking cannot be cancelled before it was made | Impossible timelines in a dispute |
| `uq_booking_one_active_per_member_session` (partial unique index) | One active place per member per session (BKG-03) | Booking 95: Kwame booked twice into the same Pilates class (DQ-02) |
| `ck_class_session_capacity_positive`, `ck_class_session_ends_after_starts` | A class has at least one place and ends after it starts | A capacity of 0 or a negative-length class |
| `ex_class_session_trainer_no_overlap` (exclusion constraint) | A trainer cannot lead two overlapping scheduled sessions, in person or virtual | The rubric's "tutor booked twice" |
| `ck_class_session_join_details_match_mode` | A virtual class has join details, and an in-person class has none | A virtual class that nobody can join |
| `ex_membership_period_no_overlap` | A member is on at most one plan on any date (PLN-01) | BQ5 returning two plans for one date |
| `ck_membership_period_end_after_start` | A period lasts at least one day | Zero-length or reversed periods |
| `uq_plan_price_plan_effective_from` | A plan has one price per start date | Two different prices for the same plan on the same day |
| `ck_plan_price_amount_positive`, `numeric(10,2)` | Prices are positive and stored exactly in cedis | Rounding errors in money (floating point) |
| `ck_member_email_required_unless_anonymised`, `ck_member_anonymised_has_no_contact` | An active member is contactable, and an anonymised one holds no contact details | Personal data left behind after an erasure request |
| `ck_member_full_name_length`, `ck_staff_full_name_length` | Names are at most 200 characters (my decision E-06) | A 10,000-character "name" accepted |
| `uq_staff_single_system_row` (partial unique index) | Exactly one "Legacy import" identity | Two system identities, and an ambiguous "who" |
| `ck_audit_log_exactly_one_actor` | Every audited change has exactly one actor, staff or member | An audit row that names nobody |
| `ck_member_note_category` | Every note is classed as health, preference or goal | Health notes that can't be told apart from preferences when access is restricted |

**Where a CHECK is not enough, a trigger does the job** (`13_booking_rules.sql`, `16_history_rules.sql`, `20_attendance.sql`). A
CHECK can only see the row being written. These rules depend on other rows or tables:
- capacity (§7);
- no booking for a class that has started (AK002);
- only an active trainer may be scheduled (AK010);
- history cannot be edited or deleted (AK006, AK009);
- prices cannot be back-dated (AK007).

The triggers raise named error codes (`AK001`–`AK011`, listed in `db/README.md`), so the Java layer can tell the user exactly which rule
refused the change.

**Rules that are *not* enforced by the database** (stated honestly):
- **PLN-09, "a plan is required to book".** The model gives this to the application (AMB-15), but the Java layer does not handle
  bookings, so today **nothing enforces it**.
- **"Every member has at least one membership period".** Again left to the application (`MODEL.md` §7), and also not implemented.

Both are candidates for a trigger if the owner confirms the rule.

## 5. Normalisation

A **functional dependency** A → B means: if you know A, you know B. For example, knowing a member's e-mail tells you their name.
Normalisation puts each fact in the one table whose key determines it.

### 5.1 The starting point: the spreadsheet export

`class_bookings.csv` has one row per booking (key `booking_id`), and each row repeats the member, class and notes. It meets 1NF
(single values, a key) and 2NF (the key is one column, so nothing can depend on only part of it). It **fails 3NF**, because most
columns depend on something other than the key:

- `booking_id → member_email → name, phone, current_plan, notes`
- `booking_id → (class, date and time) → trainer, capacity`
- `current_plan → price` (in `plans.csv`)

The result: each of those facts was copied into up to 95 rows (DQ-05).

### 5.2 First normal form: one value per cell, a key for every row

| Rule | How the Akoma schema applies it |
|---|---|
| Every row is identifiable | Every table has a primary key (§4.1) |
| One fact per cell, no lists | A member's plans over time are **rows** in `membership_period`, not columns such as `plan_1, plan_2`. Notes are one row per note in `member_note`, each with its own category, instead of one free-text cell mixing injuries, preferences and goals |
| No repeating groups | A session's bookings are rows in `booking`, not a list of member names on the session |

### 5.3 Second normal form: every column needs the *whole* key

2NF only matters where a key, or a candidate key, has more than one column. The schema has three such candidates:

- **`plan_price (plan_id, effective_from)`.** `amount_ghs` depends on both the plan *and* the date. The plan's name and billing unit
  depend on `plan_id` alone, so they live in `membership_plan`, not here. If `plan_name` were on `plan_price`, renaming a plan would mean
  editing every price row.
- **`booking (member_id, session_id)`**, among active bookings. A member's name depends on `member_id` alone, and a trainer on
  `session_id` alone. So the booking stores neither: only the two keys plus facts about the booking itself (when, by whom, status).
- **`membership_period (member_id, start_date)`.** This is not declared UNIQUE, but no two periods of one member can share a start
  date, because they would overlap and the exclusion constraint refuses that. `plan_id` and `end_date` depend on the whole pair.

### 5.4 Third normal form: every column describes the key, and nothing else

| Where the export had a transitive dependency | Where the fact lives now |
|---|---|
| booking → member → name, phone, notes | `member` (name, e-mail, phone) and `member_note` |
| booking → member → current plan | `membership_period`. The plan *at the time of a booking* is **derived** by matching the booking date to a period, not stored on the booking |
| booking → session → trainer, capacity | `class_session` |
| plan → price | `plan_price`, dated |

The same test was applied inside the new model, and found redundancies that were removed (`MODEL.md` §12.3):

1. **`staff.role = 'trainer'` was removed.** Being a trainer is recorded once, as a `trainer` row. A role value too would let the two
   disagree ("role says trainer, but there is no trainer row"). `staff.role` now describes office access only. That is why the role
   `general` exists, for trainers who only teach (DEV-02).
2. **`trainer.display_name` was removed.** It is derivable from `staff.full_name`.
3. **`member.status = 'left'` was removed.** It is derivable from "has no open membership period". `status` is now only `active` or
   `anonymised`.

**Values that look derivable but are not.** The model decides each of these as its own fact:
- **`class_session.capacity` vs `class_type.default_capacity`.** The session's capacity is its own fact: a virtual session may have a
  different capacity from the type's default. The default is only copied in as a starting value when a session is created.
- **`membership_period.end_date`.** It cannot be derived from the next period's start, because a member may leave and there is then a
  gap (PLN-10). `plan_price` has **no** end date, because prices are continuous and the next row's start always ends the previous one.
- **`trainer.is_active` vs `staff.is_active`.** These are two different facts: "still teaches" and "still works here". A person can
  stop teaching and keep working at the desk. Scheduling checks both (`16_history_rules.sql`).

**Derived and therefore not stored at all:** the current plan, the plan and price at the time of a booking, the number of places booked,
the places left, the trainer of a booking, and the no-show outcome (§10).

### 5.5 The anomalies this prevents, with examples from the Akoma data

| Anomaly | In the spreadsheet | In the database |
|---|---|---|
| **Update anomaly**: one real change needs many row edits | When Kwame moved to MONTHLY on 2025-02-10, the export showed MONTHLY on **every** row, including his 5 earlier bookings (DQ-04). Changing his phone number would mean editing every one of his booking rows | A plan change closes one period and adds one. A phone change edits one `member` row |
| **Insertion anomaly**: a fact can't be recorded until something unrelated exists | A new member, a new trainer or a session nobody booked could not appear at all, because a row *is* a booking. So BQ1 ("include sessions nobody booked") and BQ3 ("members who never booked") were unanswerable | `member`, `trainer` and `class_session` exist on their own. The seed includes a labelled test session and member with no bookings to prove it (AMB-09) |
| **Deletion anomaly**: removing one fact destroys another | Kojo has one booking. Deleting it would delete everything the studio knows about Kojo: name, phone, plan and notes | A booking is never deleted, only cancelled. Even if it were, Kojo's `member` row, periods and notes would stay |
| **Unnecessary duplication** | Trainer and capacity were copied into every booking row of a session, and member details into every booking row. The one copy that already disagreed was the e-mail case of booking 95 (DQ-01) | Each fact is stored once. E-mails are stored in lower case and unique |

**Correction to the earlier version of this document.** It said the copies were "why names and plans disagree between rows". Phase 3
did not find that. The copies were **consistent** apart from booking 95's e-mail capitalisation (DQ-01, DQ-05). The plan problem was
different: every row showed *today's* plan, so the history was lost (DQ-04), not contradicted. The risk of duplication is that copies
*can* drift apart; Akoma's data shows one case where it started.

### 5.6 Deliberate exceptions

| Exception | Normal form it bends | Why it is acceptable |
|---|---|---|
| **`booking.status` next to `cancelled_at`** (and the same pair on `class_session`) | 3NF: status can be derived from whether `cancelled_at` is set | The CHECK `ck_booking_cancellation_consistent` ties the two together, so they can never disagree. Status is also what the database's rules are built on: the active-booking unique index (`WHERE status = 'booked'`), the trainer exclusion constraint (`WHERE status = 'scheduled'`) and the capacity count all filter on it. *The original reason in `MODEL.md` §12.3, "an extension point for attendance", no longer applies: attendance was deliberately built as a separate table (§10).* |
| **`audit_log.old_values` / `new_values` as `jsonb`** | 1NF: one cell holds a whole row | It's a technical record that no business question queries. A typed column per audited table would mean 12 audit tables |
| **Who and when stored on the business row *and* in the audit log** | Duplication | The two serve different purposes. The row answers the business question ("who booked this?") and the log answers accountability ("who changed what, from what to what"). The audit log is written only by triggers, so it cannot disagree with the row at the moment of change |
| **`membership_plan.billing_unit`** holds a unit and a quantity together ("per 10 classes") | 1NF, strictly read | No requirement calculates with it. Split it if class-pack balances are ever tracked |

## 6. Historical data: membership, bookings, prices and audit

### 6.1 The principle: record what was true and when, never overwrite it

The spreadsheet kept *current state*: one value per fact, overwritten on every change. That is how Kwame's earlier plan disappeared.
The database keeps *history*: each change adds a new row, or closes an open one, and the old rows stay.

History has two clocks, and the schema keeps both:

| Clock | Question | Example | Where it is stored |
|---|---|---|---|
| **Valid time** | When was this true for the business? | Kwame was on MONTHLY *from 2025-02-10* | `membership_period.start_date` / `end_date`, `plan_price.effective_from`, `booking.booked_at` |
| **Recorded time** | When was it entered, and by whom? | Entered on 2025-02-10 by Esi | `recorded_at` / `recorded_by_staff_id` on the row, and `audit_log` |

**Why the audit log alone is not enough.**
- It only knows when something was *recorded*, not when it was *true*.
- It cannot hold a price that starts next month.
- It cannot stop two plans overlapping.
- Its generic old and new values (JSON) would make BQ4 and BQ5 fragile queries.

So the business questions read the business tables and never the audit log. The audit log answers a different question: who changed what.

### 6.2 Membership history

**How a period is represented.** Each row of `membership_period` says "member *M* was on plan *P* from `start_date` until `end_date`".
- The range is **half-open**: the start day is included and the end day is not.
- An empty `end_date` means the period is still open, so this is the current plan.
- A member who leaves has their period closed and no new one opened. The gap shows they were not a member.

**How a plan change is recorded.** It's one transaction: close the open period on the change date, then open the new period on the same
date. Because the old period ends on day *D* (excluded) and the new one starts on day *D* (included), there is no gap and no overlap.
The new plan applies from the start of the change day (AMB-05). The SQL steps are listed in `db/README.md` §4. The Java layer does not
implement plan changes; they are made in SQL.

**How the database protects it** (`07_membership_period.sql`, `16_history_rules.sql`):

| Rule | Mechanism |
|---|---|
| At most one plan on any date | Exclusion constraint `ex_membership_period_no_overlap` (error `23P01`) |
| Only `end_date` may ever change, and only once, from empty | Trigger (AK006). Changing the plan or the start date of a past period is refused |
| A set end date can be corrected only by an owner or manager, and the correction is audited | Trigger (AK006) plus the audit log (AMB-33) |
| A plan change cannot be back-dated before the start of the member's current period | Trigger (AK006, AMB-35). The legacy import is exempt |
| Periods are never deleted | Trigger (AK009) |

**How the plan on a past date is found.** This is query Q5 (`sql/business_queries.sql`), shown here in short form:

```sql
SELECT p.plan_code
FROM   akoma.membership_period mp
JOIN   akoma.membership_plan  p ON p.plan_id = mp.plan_id
WHERE  mp.member_id = :member
AND    daterange(mp.start_date, mp.end_date, '[)') @> DATE '2025-02-01';
```

`daterange(start, end, '[)')` builds the half-open range, `@>` means "contains", and a NULL end means "open-ended". The exclusion
constraint guarantees **at most one** row.

| Example | Periods | Answer |
|---|---|---|
| Yaa Boateng on 2025-02-01 (BQ5) | MONTHLY `[2025-01-20, 2025-02-14)`, then CLASS_PACK `[2025-02-14, open)` | **MONTHLY** |
| Yaa Boateng on 2025-02-14, the change day | same | **CLASS_PACK** (the new plan from the start of the day) |
| A date before 2025-01-20 | none covers it | The member is returned with **no plan**. "No plan" is an answer in itself |

BQ4 uses the same lookup for every booking, with the date the booking was **made** (`booked_at`, AMB-06) instead of a fixed date.

**The weakest assumption.** The CSVs don't say when anyone's first plan started. First periods are seeded from **2025-01-20** (AMB-07,
provisional). Any answer for a date before that is "no plan".

**Evidence.** HIS-01–03 passed 23 of 23. Across the seed, **0 of 480 member-days** have zero or several plans, and all 3 rows of
`plan_changes.csv` are reproduced. Every attempt to rewrite the past was refused. BQ5 matched an independent oracle built directly from
the CSV (`process/VERIFICATION_REPORT.md` §6.4, §7.4).

### 6.3 Booking history

**How a booking keeps its history.** The booking row *is* the event record, and the database protects it:

| Rule | Mechanism |
|---|---|
| A booking is never deleted | Trigger (AK009). The application role also has no DELETE right |
| Status only moves one way, booked → cancelled | Trigger (AK003). A cancelled booking cannot be revived. Booking again creates a **new** row |
| A booking can never be moved to another member or session, and its booking time and booker cannot be rewritten | Trigger (AK003) |
| The **database** records when a booking was made and when it was cancelled (`now()`), whatever the client sends | Trigger. The cancellation time was added in Phase 9 (DEF-05): before that, a back-dated cancellation time could cancel a class that had already started |
| Every booking and cancellation names exactly one author, a staff member or the member themselves | `ck_booking_exactly_one_booker`, `ck_booking_cancellation_consistent`. A member can only book or cancel their own place |
| No booking for a cancelled or started class, and no cancellation once a class has started | Trigger (AK002) |
| A class that has started keeps its type, trainer, times, capacity and delivery, so Q1 and Q2 cannot be rewritten afterwards; a future class cannot be moved into the past. The **database** also records when a session was cancelled | Trigger `trg_class_session_rules` (AK003), consistency fixes C-02 and C-05 |

**How cancelled bookings are handled.**
- The row stays, with who booked it and when, plus who cancelled it and when.
- It no longer counts towards capacity, which only counts `status = 'booked'`.
- It no longer blocks the member from booking the same class again, because the unique index only covers active bookings.

When the **studio** cancels a class, the bookings themselves are left unchanged. "Cancelled by the studio" is read from the session's
status rather than copied onto every booking (AMB-28).

**How a booking dispute is investigated.** For example: "I was charged for a class I cancelled", or "I was on MONTHLY, so why was I
charged per class?"

1. **Q4** (`sql/business_queries.sql`) lists every booking the member made, **including cancelled ones**. Each booking shows the class,
   trainer, start time, booking time, cancellation time, the session's own status, and the **plan the member was on when they booked**.
   For Kwame, bookings 2, 6, 12 and 87 (3–7 February) show PAY_AS_YOU_GO, and the six from 10 February onwards show MONTHLY.
2. **The price in force** on that date comes from `plan_price` (§6.4).
3. **Who did what, and when** comes from `audit_log` for that booking (`entity_name = 'booking'`, `record_id` = the booking id). It
   shows the insert and the cancellation, each with its actor and time.
4. **Old spreadsheet references** can still be traced: migrated bookings keep their CSV number in `legacy_booking_id`.

**Limits of what can be proven.** These should be stated in any dispute:
- **Migrated bookings were not timestamped in the spreadsheet**, so their `booked_at` is the class start time (AMB-06). For bookings
  made in the new system, the time is exact.
- **The audit records the staff member named on the row.** It does not record who was logged in. A row naming another *active* staff
  member is accepted, by design (my decision on OBS-15). The system identity and former staff are refused (DEF-02).
- **Charges and the dispute itself are not recorded** (AMB-16, AMB-34). The database proves the booking, the plan and the price in
  force, but not the amount that was actually charged.
- **A rescheduled class is visible only in the audit log**, which keeps the old time and capacity (AMB-40).

**Evidence.** HIS-04–05 passed 12 of 12. A member's history (booked, cancelled, booked again) shows all three rows, each with the plan at
the time. Migration: 93 bookings migrated, 2 refused with a reason, 0 missing. Q4 for Kwame equals the CSV oracle (10 rows).

### 6.4 Price history

**How prices are preserved.** A price change is a **new row** in `plan_price`, starting on its `effective_from` date. It records who
entered it and when (`recorded_by_staff_id`, `recorded_at`, the latter set by the database). The rules:
- A price row is **never edited** (AK007) and **never deleted** (AK009).
- A price **cannot start in the past** (AK007). A back-dated price would silently change the answer to "what did this cost then?".
  Only the legacy import is exempt.
- A price **can start in the future**, so an announced increase can be entered in advance.
- `uq_plan_price_plan_effective_from` allows one price per plan per start date.

`plan_price` has no end date. The next row's start date ends the previous price, so the end of a price is never stored twice.

**How the price on a date is found:** take the row with the latest `effective_from` on or before that date.

```sql
SELECT amount_ghs
FROM   akoma.plan_price
WHERE  plan_id = :plan AND effective_from <= DATE '2025-02-05'
ORDER  BY effective_from DESC
LIMIT  1;
```

This is the logic the Phase 9 tests use (`db/tests/system/04_history_audit.sql`, HIS-06). It is **not** delivered as a view or function,
and none of the five business questions asks for it. A staff member runs it as needed.

**Evidence.** HIS-06 passed 13 of 13. Prices of 100 → 120 → 150 resolved correctly on both sides of each change date. Editing,
back-dating and deleting were all refused. The seed prices equal `plans.csv`. Kwame's bookings resolve to MONTHLY at GHS 200.00 and
PAY_AS_YOU_GO at GHS 25.00.

### 6.5 Who changed it, and when: the audit log

The owner asked to know who changed a price or a booking, and when. `audit_log` provides this:

- **Coverage.** A trigger writes one row for every insert, update or delete on 12 tables. Each row records which table and record, the
  action, the time, the actor, and the old and new values.
- **An actor is always required.** A change with no identifiable actor is refused (AK008). The actor is the staff member or member named
  on the row, or otherwise the actor the application sets for the transaction (`akoma.set_actor_staff` or `akoma.set_actor_member`).
- **Not anyone can be named.** The system identity "Legacy import" can only be used by an administrator, and a former (inactive) staff
  member can never be named (AK008, Phase 9 DEF-02).
- **The log is append-only.** UPDATE, DELETE and TRUNCATE on `audit_log` are refused (AK009). The application role cannot write to it at
  all; only the trigger can.
- **Privacy.** The log never stores a note's text, or a member's name, e-mail or phone. It records only *that* they changed, so
  the audit log never keeps a member's details after anonymisation (IMP-02). Since 2026-12-12 anonymising also deletes the
  member's notes, and the admin-only raw CSV copy holds no member details after the import (§9.4). Outside the database, the lab's
  input files in `data/` still hold them.

**Evidence.** HIS-07–10, plus the Phase 9 retests of DEF-02 for every actor column (`process/VERIFICATION_REPORT.md` §6.4 and §11).

**Trust boundary (D-03).** The actor comes from `akoma.set_actor_staff(id)`, which the application calls. It accepts any *active*
staff member. Two things follow. First, the application must not be able to create its own "owner" to act as, so `akoma_app_role`
can only read `staff` and `trainer`; adding or promoting staff is an admin task (HIS-10t–v). Second, the application is still
**trusted** to name the real person at the desk. A dishonest application could name a real manager, and the audit would record that
manager. The change itself is still recorded, with its old values, so no history is lost; only the *who* depends on the application.
What *is* recorded since 2026-12-12 is the database login of each change (`audit_log.session_login`, §9.5). After the evaluation of
the fixes (same day) a staff member may also have their own login (`staff.db_login`, set by an administrator): a session under it
can act only as that staff member, never as another or as a member (AK008). The check is in `set_actor_staff`/`set_actor_member`
and again in `current_actor_staff_id()`/`current_actor_member_id()`, because the setting can also be written with `set_config`.
The shared application login belongs to nobody, so on it the trust above remains; removing it entirely means giving every person
their own login and retiring the shared one, a deployment change.

### 6.6 Why overwriting history would damage the business

| If this were overwritten | What the business would lose | Akoma example |
|---|---|---|
| The member's plan (a `current_plan` column) | BQ4 and BQ5 become unanswerable, and a disputed charge is judged against the wrong plan | Kwame's bookings of 3–7 February would show MONTHLY, suggesting his monthly fee covered them, when he was actually on PAY_AS_YOU_GO. This is exactly what the export did (DQ-04) |
| The price (updated in place) | Nobody can say what a plan cost when a member was charged, and every past revenue figure changes silently | A price rise to MONTHLY would rewrite the price behind every earlier MONTHLY month |
| A cancelled booking (deleted) | "I cancelled in time" can no longer be checked, and cancelled-class figures disappear from reports | The member's word against the studio's, with no record |
| A booking's time or author (edited) | A booking or cancellation time can be moved to suit one side of a dispute | Before DEF-05 was fixed, a back-dated cancellation could cancel a class that had already started |
| A session (deleted) | Its bookings, trainer and occupancy disappear from BQ1 and BQ2 | A cancelled Pilates class would vanish from February's occupancy report. Hence only a session that was never booked and has not started may be deleted (D-01) |

## 7. The rule that must never break: capacity

The brief says the database itself must refuse a booking that would overfill a class. The export already contained a breach: Strength
on 2025-02-07 had 9 bookings for 8 places, bookings 86–94 (DQ-03).

### 7.1 How capacity is represented

- `class_session.capacity` is an `integer NOT NULL`, and `ck_class_session_capacity_positive` makes it at least 1. It is stored **per
  session**, so a virtual class can have a different capacity from an in-person class of the same type.
- `class_type.default_capacity` is only a suggested starting value for new sessions. It never limits anything.

### 7.2 How bookings relate to places

- A booking belongs to exactly one session (`booking.session_id`, NOT NULL, foreign key).
- A place is taken by an **active** booking, meaning `status = 'booked'`. Cancelled bookings free their place.
- The number booked, the places left, "full" and BQ1's percentage are all **calculated** when needed. None of them is stored, so none can
  go out of step.

### 7.3 Why "check the free places, then insert" is not safe

A CHECK constraint can only see the row being written, but "active bookings ≤ capacity" depends on many booking rows plus the session
row. The obvious application-side check is also unsafe:

> Capacity 8, 7 places taken. Request A counts 7: there's room. At the same moment, request B also counts 7, because A has not
> committed yet, so B cannot see A's booking. Both insert, both commit: **9 of 8**.

Each check was correct on its own; neither could see the other. That is DQ-03 happening inside a database. Phase 9 proved it happens: the
negative control CC-3 ran the "count, then insert" approach with the database rule switched off, and six simultaneous connections turned
**3 of 5 places into 9 of 5**.

### 7.4 The mechanism: lock the session, then count

Trigger `trg_booking_rules` runs **before every insert or update on `booking`**, whatever program sends it (Java, psql, a future app):

1. **Lock** the session row: `SELECT … FROM akoma.class_session WHERE session_id = … FOR UPDATE`. A second booking for the **same**
   session waits here until the first transaction commits or rolls back. Bookings for other sessions lock other rows and never wait.
2. **Check** that the session is scheduled and has not started (AK002).
3. **Count** the active bookings. Under READ COMMITTED, PostgreSQL's default, each statement takes a fresh snapshot, so after waiting
   the count **includes** the booking that was just committed.
4. **Refuse** with `AK001` ("Session … is full") if the count has reached the capacity.

**The isolation level matters.**

| Level | Safe? | Why |
|---|---|---|
| READ COMMITTED (default, used by the Java layer) | **Yes** | The count after the wait sees committed bookings, and the loser gets `AK001` |
| SERIALIZABLE | **Yes** | PostgreSQL detects the conflict and aborts one transaction with `40001`. The caller must retry. The Java layer does not retry, so the user sees an error (OBS-14) |
| REPEATABLE READ | **No, so it is refused (AK005)** | The transaction keeps the snapshot from its first statement, so after waiting it would still count the *old* number and could overfill the class |

**No side door.** Every other way of overfilling a class is closed too:

| Route | Outcome |
|---|---|
| Lowering capacity below the active bookings | Refused (AK004). The UPDATE locks the same session row, so it queues behind bookings for that class |
| Reviving a cancelled booking | Refused (AK003). Booking again creates a new row, which passes the capacity check |
| Moving a booking to another session | Refused (AK003) |
| Booking a cancelled or started session | Refused (AK002) |
| Inserting several bookings in one statement | Each row goes through the trigger, and the statement is refused as a whole |
| The legacy import (migrating the CSV) | Capacity still applies. That is why CSV booking 94 was refused and kept as evidence in the `legacy` schema |

**One consequence by design.** A cancellation takes no lock on the session, so a freed place only exists once the cancellation commits.
Someone booking at that exact moment may be told the class is full and must try again (CC-6). That never overbooks, and it matches the
owner's priority: "never past capacity" comes before "never refuse".

**Alternatives considered** (`MODEL.md` §9):
- **A stored booked-places counter with a CHECK.** This was the fallback. It stores a derived value that must be kept in step.
- **SERIALIZABLE only.** It protects only connections that remember to choose it, so it is not "the database itself refuses".
- **Checking in the application.** It is unsafe, as shown above, and other clients could bypass it.
- **One pre-created row per place.** It makes capacity changes awkward.

### 7.5 How it was verified

| Test | Setup | Result |
|---|---|---|
| Seed (Phase 6) | Load CSV bookings 86–94 into Strength, 2025-02-07 | 8 accepted. **Booking 94 refused with AK001** and kept in `legacy` |
| Phase 6 race (`run_concurrency_test.ps1`) | Two connections, capacity 1 | The second insert **waited 6.3 s** for the first transaction, then got AK001. 1 active booking |
| Phase 9 Part A (sequential rules, CAP-01–08) | Last place, one over, cancel and rebook, revive, move, lower capacity, started class, REPEATABLE READ | **32 of 32 PASS** |
| CC-1: DQ-03 replayed | 2 connections, last place of 8 | Started within 1 ms. The loser waited **2,031 ms**, then AK001. Final **8/8** |
| CC-2 | 6 connections, 2 places left of 5 | 2 booked, 4 refused, every loser waited. Final **5/5** |
| CC-3: negative control | Same harness as CC-2, application-style check, rule off | **9/5**. Proves the races were real |
| CC-4 | 2 connections under SERIALIZABLE, capacity 1 | Final **1/1**. The loser got 40001 |
| CC-5 | Book the last place vs lower capacity 4 → 3 | Final **3/3**. The booking re-counted against the new capacity and got AK001 |
| CC-6 | Cancel vs book in a full class | The booking was refused, because the cancellation had not committed yet. Safe (INFO) |
| I-02 (Java) | 8 Java threads through the DAO layer as `akoma_java`, last 2 places | **Exactly 2 booked, 6 AK001, final 3/3**, in each of three runs |
| CC-G | Whole database | **0 sessions over capacity** (outside the deliberate CC-3 session) |

Totals: Part A 32 PASS; Part B 29 PASS, 2 INFO, 0 FAIL (`db/tests/results/system_activity3_2026-12-11_1953.txt`). Details are in
`process/VERIFICATION_REPORT.md` §5 and §9.

**What this evidence does not cover**
- **2–6 connections on one machine.** It proves the locking logic, not behaviour with hundreds of connections.
- **CC-5 observed only one ordering**: lowering first. The opposite ordering, booking first so the lowering gets AK004, is proven only
  sequentially (CAP-05).
- **Timeouts are set for the Java layer only.** Its connections give up a lock wait after 5 s and cancel a statement after 30 s
  (`ConnectionFactory`, 2026-12-12). A session lock held by another client, such as `psql`, still blocks bookings for that one class until it ends.
- **Retrying after a SERIALIZABLE `40001`** is left to the caller.

## 8. Virtual classes without a rebuild

The brief says the studio "is about to start offering virtual classes, joined online, alongside the in-person ones". The question is
whether the schema can take this without being rebuilt.

### 8.1 What is shared and what is specific

| Information | Applies to | Where it lives |
|---|---|---|
| Class type, trainer, start and end, capacity, status, cancellation, who created it | **Every** session | `class_session` |
| Bookings, the capacity rule, the trainer no-overlap rule, history and audit | **Every** session | `booking`, triggers, `audit_log`, all unchanged |
| How the class is delivered | **Every** session | `class_session.delivery_mode`: `in_person` or `virtual`, required and with **no default** (decision Q4), so nobody can create a class without saying how it is delivered |
| Join details (link, platform, access code) | **Virtual only** | `class_session.join_details`, optional text |
| Room or location | In person only | **Not modelled** (AMB-01, §8.4) |

A virtual class is still a class session. Members book it, it has a trainer and a capacity, and it appears in the reports. So it is
**the same table**, not a different kind of thing.

### 8.2 The rules that make it correct

| Rule | Mechanism |
|---|---|
| A virtual class must have join details, and an in-person class must have none | `ck_class_session_join_details_match_mode`: `(delivery_mode = 'virtual') = (join_details IS NOT NULL)`. A single-row CHECK, so it holds by design |
| Join details cannot be blank | `ck_class_session_join_details_not_blank` |
| Only the two known modes | `ck_class_session_delivery_mode` |
| A trainer cannot teach a virtual and an in-person class at the same time | `ex_class_session_trainer_no_overlap` compares **all** scheduled sessions of a trainer, whatever their mode |
| A virtual class cannot be overbooked either | The same capacity trigger (§7), because a virtual booking is an ordinary `booking` row |

### 8.3 Why this avoids a rebuild

- **No new table, relationship or foreign key.** Virtual support is one required column and one optional column on an existing table.
- **Nothing that depends on sessions changes.** Bookings, the capacity trigger, the history and audit rules, and BQ1–BQ5 work exactly as
  before. Q1 shows `delivery_mode` as an extra column, so the owner can see occupancy by mode, but none of the five answers depends on it.
- **The Java layer already handles it.** `ClassSession` has a `DeliveryMode` (`IN_PERSON`, `VIRTUAL`) and `joinDetails`. The demo turns a
  session into a virtual one, and Phase 9 test I-03 creates a virtual class through Java and reads it back. An inconsistent change (in
  person *with* a join link) is refused with `23514`, and a proper conversion clears the link.

**The options compared** (`MODEL.md` §10):

| Option | Verdict |
|---|---|
| **1. One `class_session` table with `delivery_mode` and optional join details** | **Chosen.** "Virtual needs join details" is a single-row CHECK, and nothing else changes |
| 2. Shared session plus a separate `virtual_details` table (1 to 0..1) | Tidier if virtual sessions gain many fields. But "a virtual session **must** have a details row" becomes a rule spanning two tables, which needs a trigger or deferred constraint instead of a CHECK |
| 3. Separate in-person and virtual session tables | Rejected. Bookings would need to point to two tables, the capacity rule would be written twice, and every report would need a UNION |

### 8.4 Trade-offs and limits

- **In-person rows carry an empty `join_details`.** This costs a NULL per row. If virtual sessions gain several fields (platform, host
  key, recording link), the plan is to move them to option 2.
- **`join_details` is free text.** It is not checked as a URL, and anyone who can read sessions can read it, including the application
  role. That's acceptable for a class link, but not for a secret such as a host password.
- **Hybrid classes** (some members in the room, some online, AMB-21) are not supported. They would need a third mode and probably separate
  capacities, which is a real model change.
- **Rooms** (AMB-01, added 2026-12-12). `room` is its own table; `room_id` is allowed only for in-person sessions and required for a
  new one (AK014), and a second exclusion constraint stops a room being booked twice. A virtual class never has a room. Migrated
  sessions have none.
- **Time zones** matter more for online members elsewhere. Times are stored as absolute instants (`timestamptz`) and reported in studio
  time (Africa/Accra). Whether members should see their own local time is still an open question (AMB-08).
- **No real virtual class exists yet.** Every seeded session is `in_person`: the 21 from the CSV, which has no virtual classes, and the test fixture. Virtual support is
  proven by tests (DB-13, I-03) and by the demo, not by real data.

**Evidence.** DB-13 (the CHECK, valid and invalid cases) and I-03 (the Java virtual-session lifecycle) both PASS (`process/VERIFICATION_REPORT.md`
§3.4, VR-31).

## 9. Where the free-form notes live: in PostgreSQL, isolated

The owner was not sure whether the notes on members (injuries, preferences, goals) "belong in the same database at all". This section
gives the recommendation, then separates clearly **what is implemented** from **what is only recommended**.

### 9.1 What the notes actually are

The export holds **six notes**, one each for six of the eleven members, repeated on every one of their booking rows. Each is a short
sentence about one member:

| Note | Category given at migration |
|---|---|
| Knee injury, avoid high-impact moves | health |
| Asthma, keep inhaler nearby | health |
| Pregnant, cleared by doctor for gentle classes | health |
| Wants to lose 5 kg | health (borderline, so treated as health, AMB-37) |
| Training for a 10k in April | goal |
| Prefers morning classes | preference |

Four of the six are health information. That, not the format, is what makes notes special.

### 9.2 The recommendation: relational, isolated, minimal

Keep notes in PostgreSQL, in their own table `akoma_private.member_note`, kept apart from everything else:

1. **A separate schema and role.** Only `akoma_notes_role` can read or write notes. The application role cannot.
2. **A required category** (health, preference or goal). This is what will later let preferences and goals be shown to more staff than
   health notes.
3. **Append-only.** A correction is a new note that supersedes the old one. An injury history ("knee injury" → "cleared for HIIT") is
   safety information and should not be overwritten.
4. **Note content never goes into the audit log.** The log records who wrote or removed a note and when, never what it says, so health
   data does not spread to a less protected table.
5. **Retention is the one exception to "never delete".** A member's notes may be removed a set time after they leave, or when they are
   anonymised. Nothing else depends on a note.
6. **No copies elsewhere.** The import needs the raw CSV copy in `legacy.class_bookings`. Once the seed checks have passed, its
   notes and phone numbers are blanked (`db/seed/99b_redact_legacy_personal_data.sql`, D-04), and since 2026-12-12 its member names
   and e-mail addresses too, so the private schema is the only place a health note exists.

### 9.3 The alternative considered: a document store

| Criterion | PostgreSQL, isolated schema (chosen) | Separate document store (e.g. MongoDB) |
|---|---|---|
| **Data structure and flexibility** | A `text` column holds any sentence. If notes gain structure, `jsonb` is available in the same database | Very flexible, nested and variable-shape documents. That flexibility is not needed for six one-line sentences |
| **Query requirements** | None of the five business questions reads notes. "A member's notes" is a simple lookup by `member_id` | The same. There is no query a document store would make easier |
| **Relationship with members** | A real foreign key (`fk_member_note_member`). A note cannot point to a member who doesn't exist, and a correction can only supersede a note of the **same** member (`fk_member_note_supersedes_same_member`) | A member id copied into each document, which nothing checks. That is the spreadsheet's identity problem again (DQ-01) |
| **Consistency** | Anonymising a member and removing their notes can happen in **one transaction**: both happen or neither does | Two systems with no shared transaction, so an erasure can half-succeed |
| **Privacy and access control** | One security model: database roles, a restricted schema, and row-level security if needed | A second set of users, permissions, network exposure and backups. That's a second place for health data to leak |
| **Retention and audit** | The same audit trigger and the same privileges as the rest of the system | Separate tooling for both |
| **Operations** | Nothing added | Another database to run, back up, secure and connect to from Java, for six sentences |

**The objection, answered.** Keeping health data apart is a sound principle. But a separate *database* is not automatically more secure:
it is one more system to secure. The isolation that matters is achieved here with a restricted schema and role.

**When to revisit.** If notes become rich documents (assessments, attachments, images) or grow to large volumes, a document or file
store becomes worth its cost.

### 9.4 What is implemented and what is only recommended

| Recommendation | Status | Evidence or gap |
|---|---|---|
| Notes in their own schema, `akoma_private` | **Implemented** | `12_member_note.sql`. Test N-01 |
| The application login cannot read or write notes | **Implemented** | `18_privileges.sql`. N-02/N-03: the app role gets `42501` (permission denied) for both reading and writing |
| Only `akoma_notes_role` reads and writes notes | **Implemented** | The role exists. **No login is given it by default**: a staff login must be granted it explicitly (`db/README.md` §2) |
| Category required: health, preference or goal | **Implemented** | `ck_member_note_category`. The seed stops if a note can't be classified |
| Append-only, with corrections as superseding notes | **Implemented** | `trg_member_note_append_only`, the composite FK, and `uq_member_note_supersedes`. An edit is refused even for the owner (`42501` / `AK006`) |
| No note content in the audit log | **Implemented** | `ck_audit_log_values_match_action` forces both value columns to be empty for notes. N-10: 7 note audit rows, 0 with content |
| Retention deletes a whole correction chain, never half of one | **Implemented** (the *ability*) | The notes role has DELETE. Deleting only the old note is refused (`23503`), but deleting the whole chain works |
| **Different access by category** (health more restricted than preferences and goals) | **Not implemented** | One notes role sees **all** categories. Needs row-level security or a second role, after the owner decides who may read what (AMB-25, open) |
| **A retention period and a job that applies it** | **Not implemented** | No retention period has been decided (AMB-25, open), and there is no scheduled job. Today notes stay until someone with the notes role deletes them |
| **Anonymising a member also removes their notes** | **Implemented** (2026-12-12) | `MemberDao.anonymise()` blanks the member's name, e-mail and phone; the trigger `trg_member_anonymise_erases_notes` (`SECURITY DEFINER`, because the application role cannot touch notes) then deletes all of that member's notes in the same transaction, whole correction chains included. Each deletion is audited with the actor and no content; with no actor the whole anonymisation is refused (AK008). Tests ER-a…ER-i in `15_privacy_fixes_tests.sql`. Members anonymised **before** the change keep their notes until a notes-role user deletes them (`db/dev_changes/011` lists them) |
| **The raw CSV copy forgets the member too** | **Implemented** (2026-12-12) | After the seed checks, `99b_redact_legacy_personal_data.sql` blanks names, e-mails, phones and notes in `legacy.class_bookings` and e-mails in `legacy.plan_changes`; check C12 stops the seed otherwise. The independent query oracle (`05_queries_verdicts.sql`) and HIS-02i read `data/*.csv` instead. Tests LG-a…LG-d in `15_privacy_fixes_tests.sql`. The input files in `data/` still hold the data |

Note erasure on anonymisation and the redaction of the raw CSV copy were built on 2026-12-12 with the owner's approval (§9.5); the
retention period and category access still wait for AMB-25.

**Evidence.** N-01–N-10 and I-04 all PASS (`process/VERIFICATION_REPORT.md` §10, VR-32). VR-33 records the review of the recommendation itself.

### 9.5 Three privacy and audit gaps: options evaluated and decisions (2026-12-12)

An external review raised the three gaps below. The options were weighed first and recorded here; the owner then approved one option
for each. The last column says what was built and how it is tested.

| Gap | Options evaluated | Decision and status |
|---|---|---|
| **Raw CSV copy keeps names and e-mails** (`legacy.class_bookings`, admin-only) | (a) The independent query oracle (`05_queries_verdicts.sql`) reads `data/*.csv` into a temporary table at test time, so the names and e-mails in `legacy` can be blanked after the import like phones and notes (D-04). (b) Do the import in a separate staging database, so the studio's database never holds a raw copy. (c) Keep the copy and blank one member's rows as part of each erasure (the current written rule, done by hand) | **Built: (a).** `99b_redact_legacy_personal_data.sql` blanks `member_name` and `member_email` (and, as before, phones and notes) in `legacy.class_bookings`, and `member_email` in `legacy.plan_changes`, after the seed checks; booking ids, classes, trainers, times, plans and the import log are kept. `05_queries_verdicts.sql` and HIS-02i read `data/*.csv` into temporary tables. Tests LG-a…LG-d in `15_privacy_fixes_tests.sql`; `db/dev_changes/013_redact_legacy_names_emails.sql` for older databases (a second run changes 0 rows). **Limit:** the lab's input files in `data/` keep the same names and e-mails in the repository |
| **The application can name any active staff member as the actor** (`set_actor_staff`) | (a) Add a column to `audit_log` that records the database login (`session_user`) next to the named staff member. (b) One database login per staff member, with the actor taken from that login. (c) Make `set_actor_staff` check a secret per staff member | (a) changes the audit schema, and with one shared application login it would show only "the application" or "an admin in psql", not the person. (b) is a deployment change (a login per person). (c) is a new authentication mechanism, out of scope. **Built: (a).** `audit_log.session_login`, default `session_user`: the login that connected, not changed by `SET ROLE` or by the `SECURITY DEFINER` audit trigger. The application cannot write or change it (no INSERT or UPDATE on `audit_log`). Tests AL-a…AL-f in `15_privacy_fixes_tests.sql`; `db/dev_changes/012_audit_session_login.sql` for older databases, where rows written before it stay NULL (unknown). **Limit:** with the one shared application login it shows "the application" or "an admin session", not the person. **Then (evaluation of the fixes): (b) in part.** `staff.db_login`: a staff member's own login can act only as them (AK008, also through `set_config`); tests OL-a…OL-j in `15_privacy_fixes_tests.sql`; `db/dev_changes/014_rooms_required_staff_login.sql` for older databases. The shared login still names the desk person |
| **Notes stay after a member is anonymised** | (a) `anonymise()` also deletes or tombstones the member's notes in the same transaction, through a `SECURITY DEFINER` function owned by the notes role (the application role cannot touch `akoma_private`); a correction chain is deleted whole. (b) A notes-role procedure run after anonymising, plus a read-only check that lists anonymised members who still have notes. (c) A retention job | **Built: (a), deleting.** Trigger `trg_member_anonymise_erases_notes` (`SECURITY DEFINER`, pinned `search_path`; owned, like `trg_member_delete_rules`, by the role that builds the schema, not by the notes role). When a member becomes anonymised it deletes all their notes in the same statement; each deletion is audited without content, and with no actor the whole anonymisation is refused. Tests ER-a…ER-i in `15_privacy_fixes_tests.sql`; `db/dev_changes/011_anonymise_erases_notes.sql` for older databases. Notes of members anonymised before 011 are only listed, not deleted. A retention job (c) still waits for AMB-25 |

## 10. Improvement beyond the brief

Attendance tracking adds check-ins, a register the trainer closes, a derived no-show outcome and two reports. It turns "stopped
*booking*" into "stopped *coming*" without touching bookings or the capacity rule. Full justification:
[`IMPROVEMENT.md`](IMPROVEMENT.md). Model: `MODEL.md` §16.

## 11. What testing changed

Independent verification in Phase 9 found five real defects. All were fixed in the database and retested. The most serious: a
back-dated cancellation could cancel a booking after the class had started. The other four:
- an inactive trainer could be scheduled;
- the app could credit changes to the "Legacy import" identity or a former employee;
- the stopped-coming report mislabelled members who had a future booking;
- the setup template was missing three settings.

The status of every requirement, with evidence, is in `process/VERIFICATION_REPORT.md`.
