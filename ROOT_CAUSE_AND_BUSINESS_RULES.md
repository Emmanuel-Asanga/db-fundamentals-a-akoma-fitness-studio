# Akoma Fitness Studio – Phase 4 Root Cause and Business-Rule Investigation

Status: **approved by student (2026-12-11) – provisional decisions await reviewer confirmation at the modelling check-in** · Prepared: 2026-12-11 · Inputs: `BASELINE_INVESTIGATION.md`, `investigation/sql/*`,
`REQUIREMENTS.md`, `RECONNAISSANCE.md`, `BUSINESS_QUESTIONS.md`, `README.md`, lab brief and rubric, `data/*.csv` (read only)

Labels used (same as Phase 3):

- **CONFIRMED** – supported by executed evidence or stated by the brief / business questions.
- **PROPOSED** – recommended and accepted by the student in Phase 4; still needs reviewer sign-off.
- **CLARIFY** – cannot be decided without the owner or reviewer.
- **HYPOTHESIS** – a possible explanation without enough evidence.

No ERD, DDL, production SQL or application logic is included. Raw CSV files were not modified.

---

## 1. Phase 3 evidence review

### 1.1 Independent re-check

The Phase 3 headline results were reproduced with a separate Python read of the raw CSVs (no database):
95 rows, 20 sessions, exactly one session over capacity, one same-member/same-session pair, one email case
variant. **All matched Phase 3.**

### 1.2 Confirmed problems, classified

| Kind | ID | Problem | Evidence | Label |
|---|---|---|---|---|
| Symptom | DQ-03 | Strength 2025-02-07 12:00: 9 bookings, capacity 8 | 05 Q3; re-check | CONFIRMED |
| Symptom | DQ-02 | Kwame booked twice into Pilates 2025-02-04 12:00 (bookings 6, 95) | 04e Q7; re-check | CONFIRMED |
| Symptom | DQ-01 | Booking 95 email `KWAME.O@example.com` | 04d Q5 | CONFIRMED |
| Symptom | DQ-04 | 9 past bookings show the wrong plan for their date (raw count) | 04e Q11 | CONFIRMED |
| Structural weakness | DQ-05 | Member and class details repeated on every row | structure | CONFIRMED |
| Structural weakness | DQ-06 | No booking time, booked-by or status; `changed_by` is free text | structure | CONFIRMED |
| Structural weakness | DQ-07 | Sessions and members exist only through bookings | structure | CONFIRMED |

Structural weaknesses are treated as **causes** in section 2, not as additional symptoms.

### 1.3 The over-capacity session

**Strength, 2025-02-07 12:00, trainer Priscilla O., capacity 8, bookings 86–94, 9 distinct members, over by 1** – CONFIRMED.
Which booking was the ninth is **not** known: there is no booking timestamp and file order is not time order (rows 84–95 were appended).

### 1.4 New findings in Phase 4

| Finding | Evidence | Label |
|---|---|---|
| Kojo Anane and Abena Osei have no booking after 2025-01-20 (closes Phase 3 Q-13) | Re-check: last booking per member | CONFIRMED |
| Name, phone, plan and notes are identical on every row for each member; repetition has caused only one defect (DQ-01) | Re-check | CONFIRMED |
| Notes are a property of the member, not the booking | Same re-check | CONFIRMED |
| No two sessions share a date-time; no trainer has two sessions on one day; starts are only 07:00, 12:00, 18:00 | Re-check | CONFIRMED |
| Trainer or room double-booking can be neither shown nor ruled out (no end times, no rooms) | Structure | CONFIRMED limitation |
| Kwame's booking 26 (Yoga 2025-02-10 12:00) is the only booking on a plan-change day | Re-check | CONFIRMED |
| With booking 95 excluded, Kwame has 4 bookings before his change (not 5) | Re-check | CONFIRMED |
| Yaa's first booking is 2025-02-05, after the BQ5 date 2025-02-01 | Re-check | CONFIRMED |

### 1.5 Corrections to the Phase 3 report

- Section 5 says plans before the first change are unknown. `old_plan` does give that plan; what is unknown is **when it started**.
- Health-related notes include **pregnancy** (Phase 2) as well as knee injury and asthma.
- "Every row is a live booking" remains an ASSUMPTION; all counts depend on it.

### 1.6 Open items carried forward

The Phase 1 ambiguity register (A-02, B-06, D-09) was not found in the folder or the project. It was **rebuilt** in section 5
from `REQUIREMENTS.md`, Phase 2 U-01–U-12 and Phase 3 Q-01–Q-13.

---

## 2. Root-cause investigation

### 2.1 Primary root causes

1. **One flat sheet does four jobs** – booking log, member register, class timetable and plan record. None of them has its own home, so none has its own rules. (CONFIRMED – structure)
2. **Nothing enforces a rule at the moment of entry.** Even a better-structured spreadsheet would accept a ninth booking. (CONFIRMED – structure)

The first is fixed by modelling and normalisation; the second by constraints and transactions.

### 2.2 Per problem

**DQ-03 Over capacity**

- What happened: nine members hold eight places.
- Why the spreadsheet allowed it: capacity is a typed value; nothing counts existing rows before a new one is added.
- Missing control: a capacity check at booking time that counts active bookings.
- Hypotheses (cannot be separated without timestamps, booked-by or status):
  - H1 – staff knowingly added a walk-in.
  - H2 – two people booked at about the same time.
  - H3 – the session was entered after the class from a paper list (all nine rows are in the appended block).
- Prevention: the database refuses the booking that would overfill a session, and two simultaneous requests take turns
  (transaction with locking). A single-row check cannot do this because the rule spans many rows.

**DQ-02 Double booking**

- Why allowed: no rule of one booking per member per session; differing email case hides the duplicate from exact matching.
- Hypothesis (medium confidence): the uppercase email points to a separate re-entry rather than a deliberate second place.
- Prevention: at most one active booking per member per session.

**DQ-01 Email capitalisation**

- Root cause (CONFIRMED): member details are retyped on every booking instead of chosen from one member list.
- Prevention: each member is stored once and bookings refer to that record; email unique regardless of capitalisation.

**DQ-04 Plan history lost**

- Root cause (CONFIRMED): the plan is one overwritable value; the business questions state the export only shows the current plan.
  History lives in an unlinked free-text log that is not in date order.
- The same weakness exists for **prices** (one price per plan, no effective date). No price change appears in the data, so this is a risk, not a confirmed problem.
- Prevention: dated plan periods and dated prices; a defined change-day rule.

**DQ-05 / DQ-06 / DQ-07 as causes**

| Weakness | What it causes |
|---|---|
| DQ-05 repetition | DQ-01, and therefore hides DQ-02 |
| DQ-06 no booking time / booked-by / status | DQ-03 cannot be investigated (Q-02); disputes cannot be settled; cancellation can only be done by deleting |
| DQ-07 sessions/members only through bookings | BQ1 and BQ3 cannot be answered; cancelling the last booking would make a session disappear |

### 2.3 Pattern (HYPOTHESIS, low–medium confidence)

Rows 1–83 contain none of the booking defects. The 12 appended rows contain the over-capacity session, the duplicate and the only
January session. Late or batch entry may skip informal checks – or the file may simply have been built that way. Not relied on.

### 2.4 Separation

| Category | Items |
|---|---|
| Confirmed root causes | One sheet doing four jobs; no enforcement at entry; identity retyped per row; plan and price overwritten; no booking time or user recorded; no capacity check at booking time |
| Hypotheses | H1–H3; booking 95 is a re-entry; late batches skip checks |
| Business-process weaknesses | Free-text `changed_by`; change log not in date order; possible back-entry of bookings after class |
| Database-enforcement requirements | Capacity including concurrency; one active booking per member per session; members stored once, case-insensitive email; dated plan and price periods; booking status instead of deletion; booking time and booked-by; sessions and members independent of bookings |

### 2.5 Decisions taken in Activity 2 (PROPOSED)

| # | Decision | Reason |
|---|---|---|
| D-A | Root cause = one sheet doing four jobs + no enforcement at entry | Leads to both fixes (model and constraints) |
| D-B | The system records **bookings only**; capacity applies to bookings without exception; attendance is out of scope (candidate improvement) | Brief and BQ speak only of bookings; BQ3 uses bookings as the measure; "never" means no exceptions |
| D-C | The plan for a booking is **derived from dated plan history**, not copied onto the booking | One source of truth; a copy is what failed in DQ-04; 3NF. A copy would be right only for charges, which are out of scope |

Caveats recorded: strict capacity turns some customers away (state it openly); derived plans are only as good as the plan history (assumptions labelled).

---

## 3. Business-rule register

Enforcement levels: **column check** (one value on one row) · **key / uniqueness** (against other rows or a reference) ·
**cross-row rule** (depends on many rows; needs more than a simple check) · **transaction** (steps happen together; competing requests take turns) ·
**application / process** (database helps, people or app do part).

### A. Class capacity

| ID | Business rule | Reason | Evidence / source | Enforcement | Status | Open question |
|---|---|---|---|---|---|---|
| CAP-01 | A session's active bookings never exceed its capacity, at any moment | Owner's "never" | Brief; BQ rule; DQ-03 | Cross-row rule + transaction | CONFIRMED | – |
| CAP-02 | Active booking = status *booked*; cancelled bookings do not count | Makes CAP-01 testable | – | Column check | PROPOSED | No-shows stay active (no attendance tracked) |
| CAP-03 | Cancelling frees the place immediately and keeps the record | History | FR-13/14; DQ-06 | Status change, never delete | PROPOSED | Cut-off (AMB-22) |
| CAP-04 | When two requests compete for the last place, exactly one succeeds | "Never" includes simultaneous requests | NFR-04 | Transaction with locking | CONFIRMED | Test with two connections |
| CAP-05 | Capacity is a whole number ≥ 1 | Sanity | BR-09 | Column check | PROPOSED | – |
| CAP-06 | Capacity cannot be reduced below current active bookings | Closes a back door to CAP-01 | – | Cross-row rule | PROPOSED | – |
| CAP-07 | Re-activating a cancelled booking is a new booking and must pass CAP-01 | Closes a back door | – | Cross-row rule | PROPOSED | – |
| CAP-08 | Capacity is set per session (may default from class type) | Virtual sessions may differ | Q-09 | Column on session | CLARIFY | AMB-19 |

### B. Membership plans and prices

| ID | Business rule | Reason | Evidence / source | Enforcement | Status | Open question |
|---|---|---|---|---|---|---|
| PLN-01 | A member is on at most one plan on any date; periods never overlap | BQ5 one answer | BR-10 | Cross-row rule (date ranges) | CONFIRMED | – |
| PLN-02 | A plan change ends the old period and starts the new one in one step, with no gap or overlap | History never lost | Brief | Transaction | CONFIRMED | – |
| PLN-03 | The new plan applies from the start of the change date | Change dates have no time | Q-07 | Date convention | PROPOSED | Test: booking 26 → MONTHLY |
| PLN-04 | Past plan periods are never edited or deleted in normal use | History | FR-03; NFR-06 | Permissions + trigger | CONFIRMED | Correction procedure |
| PLN-05 | A plan change is to a different plan | Meaningless otherwise | 04e Q12 | Column check | PROPOSED | – |
| PLN-06 | A plan change records who and when | Disputes | Rubric; README; DQ-06 | Columns + audit | PROPOSED | AMB-13 |
| PLN-07 | Each price has an effective date; one price per plan per date; a change adds a record | Price at a past date | FR-05; BR-11 | Cross-row rule + transaction | CONFIRMED | – |
| PLN-08 | Price > 0 | Sanity | plans.csv | Column check | PROPOSED | Free trials (AMB-17) |
| PLN-09 | A member must be on a plan on the booking date | A booking must be chargeable | – | Cross-row rule | PROPOSED | Drop-ins (AMB-15) |
| PLN-10 | At most one plan at a time; gaps only when membership has ended | Resolves NFR-07 vs BR-10 conflict | – | Cross-row rule | PROPOSED | – |
| PLN-11 | Each migrated member's first known plan is assumed to start on **2025-01-20** (earliest date in the files) | BQ5 asks about a date before Yaa's first booking | Q-08; re-check | Seed data + documented assumption | PROPOSED (assumption) | Owner may know real join dates |

### C. Booking history

| ID | Business rule | Reason | Evidence / source | Enforcement | Status | Open question |
|---|---|---|---|---|---|---|
| BKG-01 | Bookings are never deleted in normal use | Reconstructable history | FR-13; BR-02 | Permissions; FK refuses deletion of referenced rows | CONFIRMED | – |
| BKG-02 | Every booking refers to exactly one existing member and one existing session | Integrity | BR-07 | Non-null foreign keys | CONFIRMED | – |
| BKG-03 | At most one active booking per member per session | DQ-02 | BR-08 | Uniqueness on active bookings only | PROPOSED | Guests not supported (AMB-04) |
| BKG-04 | Every booking records when it was made and who made it | Disputes; audit | FR-11; FR-15; DQ-06 | Required columns | CONFIRMED | Migrated rows: time = session time; who = Legacy import (AUD-08) |
| BKG-05 | A cancellation records when and who | Disputes | – | Required with cancelled status | PROPOSED | Record a reason? |
| BKG-06 | A booking cannot be moved; a move = cancel + new booking | Keeps capacity and history honest | – | App/process + DB refuses change of session | PROPOSED | – |
| BKG-07 | For a dispute, staff can see member, class, time, trainer, booked at/by, status, cancellation details and plan on the booking date | Brief | BQ4 | Query | PROPOSED | – |
| BKG-08 | Members, sessions and trainers with history are not deleted; they are made inactive (members may be anonymised) | History | – | FKs refuse deletion | PROPOSED | Erasure (AMB-26) |

### D. Audit history

| ID | Business rule | Reason | Evidence / source | Enforcement | Status | Open question |
|---|---|---|---|---|---|---|
| AUD-01 | Every price change records who and when | Brief | Brief | Audit trigger | CONFIRMED | – |
| AUD-02 | Every booking create, cancel or change records who and when | Brief | Brief | Columns + audit trigger | CONFIRMED | – |
| AUD-03 | "Who" is an identifiable staff member (or the member if self-booking), never free text | `Front desk (Esi)` | NFR-11; DQ-06 | FK to staff | PROPOSED | AMB-23 |
| AUD-04 | Audit records cannot be edited or deleted in normal use | Trust | NFR-10 | Permissions | PROPOSED | Retention |
| AUD-05 | The database knows which person acted, not just the app's login | A trigger only sees the shared app login | – | **App must pass the acting user to the database** | PROPOSED | Java layer |
| AUD-06 | Business history is separate from the technical audit log; business questions never depend on the audit log | Different purposes | – | Design principle | PROPOSED | – |
| AUD-07 | Also audited: plan changes, capacity changes, session time / trainer / cancellation changes | Disputes and accountability | – | Audit trigger | PROPOSED | Notes access logging deferred |
| AUD-08 | A change with no identifiable acting user is **refused**; migrated rows use one named identity, "Legacy import – original booker unknown" | Otherwise AUD-03 can be bypassed; 93 rows have no booker | Brief; data | Non-null "who" + seeded legacy identity | PROPOSED | – |

### E. Class scheduling

| ID | Business rule | Reason | Evidence / source | Enforcement | Status | Open question |
|---|---|---|---|---|---|---|
| SCH-01 | Every session has exactly one leading trainer | BQ2 | BR-06; data | Non-null FK | CONFIRMED | Co-led classes (AMB-20) |
| SCH-02 | A trainer cannot lead two sessions whose times overlap (in-person or virtual); a session may start when the previous one ends | Rubric "tutor booked twice" | D-09 | Cross-row rule (time ranges); needs end time | PROPOSED | AMB-01 |
| SCH-03 | A session ends after it starts | Needed for SCH-02 | – | Column check | PROPOSED | Duration source (AMB-18) |
| SCH-04 | Rooms are not modelled unless confirmed | No room in the brief or data | U-01 | – | CLARIFY | AMB-01 |
| SCH-05 | A session the studio cancels is kept, with its bookings, marked cancelled | History | – | Status + transaction | PROPOSED | – |

### F. Virtual classes

| ID | Business rule | Reason | Evidence / source | Enforcement | Status | Open question |
|---|---|---|---|---|---|---|
| VIR-01 | Every session is either in-person or virtual | Coming change | FR-09 | Column check | CONFIRMED | Hybrid (AMB-21) |
| VIR-02 | Capacity, booking, plan, audit and trainer rules apply equally to virtual sessions | Run alongside in-person | Brief | Same mechanisms | PROPOSED | – |
| VIR-03 | Virtual sessions have a capacity | Keeps CAP-01 universal | – | Same as CAP-05 | CLARIFY | AMB-21 |
| VIR-04 | A virtual session must have joining details | Members must be able to join | – | Conditional check by mode | PROPOSED | Which details |
| VIR-05 | Session times are stored with their time zone | Online members may be elsewhere | Q-05 | Data type | PROPOSED | AMB-08 |
| VIR-06 | Plans cover virtual classes the same way | Unknown | – | – | CLARIFY | AMB-21 |

### G. Member notes

| ID | Business rule | Reason | Evidence / source | Enforcement | Status | Open question |
|---|---|---|---|---|---|---|
| NOTE-01 | Notes exist for member safety (injury, pregnancy, asthma) and personalisation (goals, preferences) | Brief | Note contents | Purpose statement | PROPOSED | Owner to confirm |
| NOTE-02 | Notes belong to the member, not to a booking | Data | Re-check | Design input | PROPOSED (evidence-backed) | – |
| NOTE-03 | Health notes are readable only by the member's trainers and managers | Health data | NFR-20 | Mainly app / permissions | CLARIFY | AMB-25 |
| NOTE-04 | Each note records author and date | Accountability | – | Columns | PROPOSED | Keep versions? |
| NOTE-05 | Notes are removed or anonymised a set time after a member leaves | Privacy | – | Process + scheduled job | CLARIFY | Retention; legal advice |

Storage technology for notes (relational vs document store) is **not** decided here – Phase 5.

### H. Member identity

| ID | Business rule | Reason | Evidence / source | Enforcement | Status | Open question |
|---|---|---|---|---|---|---|
| MEM-01 | Each member is stored once and identified by a system key | DQ-01 | FR-01 | Primary key | CONFIRMED | – |
| MEM-02 | No two members share an email, regardless of capitalisation | DQ-01 | – | Case-insensitive uniqueness | PROPOSED | AMB-27 |

### I. Reporting

| ID | Business rule | Reason | Evidence / source | Enforcement | Status | Open question |
|---|---|---|---|---|---|---|
| RPT-01 | Sessions the studio cancelled appear in BQ1, labelled as cancelled | "Every session"; history never lost; avoids a misleading 0% | BQ1 | Query | PROPOSED | Owner to confirm |

### Phase 1 wording made testable

- BR-02 "Historical bookings stay reconstructable" → BKG-01, BKG-05, BKG-07.
- BR-04 "who and when" → AUD-03, AUD-05, AUD-08 (identifiable person; database must know the acting user).
- Rubric "tutor booked twice" → SCH-02, which depends on session end times.

---

## 4. Root-cause register

| # | Problem | Evidence | Likely root cause | Confidence | Business impact | Proposed prevention | Remaining questions |
|---|---|---|---|---|---|---|---|
| RC-01 | Strength 2025-02-07 12:00 over capacity (DQ-03) | 05 Q3; re-check | No capacity check at entry; capacity is typed text | **High** (enabling cause, structural); trigger H1–H3 **low** | Nine members promised eight places; the failure the owner says must never happen | CAP-01, CAP-04, CAP-06, CAP-07 | Who was ninth (Q-02); what happened on the day (Q-04) |
| RC-02 | Kwame double-booked (DQ-02) | 04e Q7 | No one-per-session rule; identity retyped so duplicates aren't detected | High (enabling); re-entry vs guest **medium** | One member holds two places; possible double charge | BKG-03, MEM-02 | Duplicate or guest (Q-03) |
| RC-03 | Email capitalisation (DQ-01) | 04d Q5 | Member details retyped per booking; no member list | **High** | Breaks member history; hides RC-02 | MEM-01, MEM-02 | – |
| RC-04 | Wrong plan on past bookings (DQ-04) | 04e Q11; BQ file text | Plan stored as one overwritable value; history in unlinked log | **High** (stated by the business questions) | Disputed charges cannot be settled | PLN-01 to PLN-03, PLN-07, D-C | Change-day rule (provisional); first plan start (assumed) |
| RC-05 | Repetition (DQ-05) | Structure | One sheet doing four jobs | High | Inconsistency risk; one actual defect | Normalised design (Phase 5) | – |
| RC-06 | Audit gaps (DQ-06) | Structure | No record of time, user or status; free-text "who" | High | Disputes and the overbooking cannot be investigated | BKG-04, BKG-05, AUD-01 to AUD-08 | – |
| RC-07 | Invisible sessions and members (DQ-07) | Structure | Sessions and members derived from bookings | High | BQ1 and BQ3 cannot include "no activity" rows | Independent sessions and members (Phase 5) | Q-10 |
| RC-08 | Price history at risk (no observed defect) | plans.csv structure | One price per plan, no effective date | Medium (risk, not observed) | First price change would erase the old price | PLN-07, AUD-01 | – |

---

## 5. Updated ambiguity log

Rebuilt from Phase 1 A-02, B-06, D-09, Phase 2 U-01–U-12, Phase 3 Q-01–Q-13 and Phase 4 CLARIFY items. Old IDs in brackets.
**Provisional** = accepted by the student in Phase 4, awaiting confirmation. **Open** = recommendation only. Nothing here is a confirmed requirement unless marked Resolved.

| ID | What is unclear / decision needed | Why it matters | Interpretations | Provisional decision | Impact if wrong | Confirm | Status |
|---|---|---|---|---|---|---|---|
| AMB-01 (U-01, D-09, SCH-02/04) | Rubric: "a tutor or room booked twice". Brief: "trainer", no rooms. Data: no rooms, no end times | Rubric "must never happen" example (20%) | Generic rubric wording; real multiple rooms; both expected | "Tutor" = trainer; enforce trainer non-overlap; do not model rooms; explain that rooms can be added with one table and the same rule | Marks lost if rooms expected; low cost to add | **Reviewer – first question at check-in** | Provisional |
| AMB-02 (Q-01, A-02) | Is every export row a live booking? How do cancellations work? | All counts | All live; some cancelled | All 95 live at export; new system uses status and keeps cancelled records | BQ1/BQ2 inflated | Owner | Provisional |
| AMB-03 (Q-02, Q-04) | Which of bookings 86–94 overfilled the class? | Seed cannot contain a breach | Highest ID last; other | Seed 86–93; booking 94 kept as a test the database must refuse; not a claim about attendance | **BQ1 shows 100% not 112.5%; BQ2 Priscilla 20 not 21** – must be stated | Owner + reviewer | Provisional |
| AMB-04 (Q-03) | Booking 95: duplicate or guest? | BQ4 count | Re-entry (likely); guest | Duplicate; not seeded; no guest bookings | BQ4 one booking short | Owner | Provisional |
| AMB-05 (Q-07, U-07) | Which plan applies on a change day? | Booking 26 | Old until end of day; new from start | New plan from start of change date | One BQ4 line wrong | Owner | Provisional |
| AMB-06 (U-08) | No booking time. Meaning of "when he made it" (BQ4); BQ3 measure | BQ3, BQ4 | Booking time; session time | Migrated booking time = session time; BQ3 counts sessions 2025-01-29 to 2025-02-28 | BQ3 unchanged in this data | Reviewer | Provisional |
| AMB-07 (Q-08, U-09) | When did each first plan start? | BQ5 asks about 2025-02-01, before Yaa's first booking | Unknown | **First known plan starts 2025-01-20** (earliest date in the files) – weakest assumption, labelled | BQ5 could show a plan before a member joined | Owner | Provisional |
| AMB-08 (Q-05) | Time zone of class times | Virtual members | Local; UTC | Ghana time (UTC+0); store with time zone | Low now | Owner | Open |
| AMB-09 (Q-10) | Unbooked sessions / never-booked members | BQ1, BQ3 need "no activity" rows | None existed; not exported | Seed one **labelled test** unbooked session and one **labelled test** never-booked member | Unlabelled = invented evidence; absent = untested joins | Reviewer | Provisional |
| AMB-10 (Q-12) | Why rows 84–95 were appended | Process insight only | Late entry; batch; exercise design | Not resolvable; no design impact | None | – | Closed |
| AMB-11 (Q-13) | Kojo / Abena later bookings | BQ3 | – | **Resolved:** none after 2025-01-20 | – | – | Resolved |
| AMB-12 (Q-06) | Empty note = nothing to note? | Avoid empty records | Nothing to note; lost note | Nothing to note; no note record | Lost health note unnoticed | Owner | Provisional |
| AMB-13 (B-06, U-02) | Must plan changes record who and when? | Disputes | Required; optional | Required | Accountability gap | Reviewer | Provisional |
| AMB-14 (PLN-10) | Gaps in plan history? | NFR-07 vs BR-10 conflict | No gaps; gaps when membership ended | At most one plan; gaps only when membership ended | Rejoining members unrepresentable | Owner | Provisional |
| AMB-15 (PLN-09) | Plan required to book? Drop-ins? | Chargeability | Required; drop-ins | Required; PAY_AS_YOU_GO covers drop-ins | Walk-ins refused | Owner | Provisional |
| AMB-16 (U-06) | Charges / payments in scope? | Disputes mentioned, no data | Out; in | Out of scope; plan and price on date suffice; charges would store a frozen amount | Large model change | Reviewer | Provisional |
| AMB-17 (PLN-08) | Zero-price plans? | Price check | Positive only; free trials | Price > 0 | Free trials blocked | Owner | Provisional |
| AMB-18 (U-10, SCH-03) | Class duration | SCH-02 needs end times | Per type; per session | End time per session; seed assumes **60 minutes** (labelled). No effect on existing data (same-day sessions ≥ 5 h apart; none for the same trainer) | Overlap checks wrong windows | Owner | Provisional |
| AMB-19 (Q-09, U-05) | Capacity per type or per session | Virtual capacity | Per type; per session | Per session, default from type | Low | Reviewer | Provisional |
| AMB-20 (SCH-01) | Co-led sessions? | BQ2 | One; many | Exactly one trainer | Model change | Owner | Provisional |
| AMB-21 (U-11, VIR-01/03/04/06) | Virtual: capacity, joining details, hybrid, pricing | Change without rebuild | Many | Existing sessions in-person; each session in-person or virtual (no hybrid); virtual has capacity and joining details; same plans | Extra design for hybrid / separate pricing | Owner | Provisional |
| AMB-22 (CAP-03/06) | Cancellation timing; capacity reduction | Freeing places | Until start; cut-off | Cancel until session start; capacity not below active bookings | Late cancellations mis-recorded | Owner | Provisional |
| AMB-23 (Q-11, U-03, U-04) | Who is "Front desk (Esi)"? Change log includes "Owner" | Identifiable "who" | Staff Esi; member Esi Quaye; shared login | Staff separate from members; "Esi (front desk)" and "Owner" are staff records; Esi is not assumed to be Esi Quaye | Wrong person on 2 changes | Owner | Provisional |
| AMB-24 (AUD-07) | What else is audited? | Accountability | Minimum; wider | Bookings, prices, plan changes, capacity, session time / trainer / cancellation; notes-access logging deferred | Gaps or excess logging | Owner | Open |
| AMB-25 (NOTE-01/03/04/05) | Notes purpose, access, retention, separation of health notes | Health data | – | Safety and personalisation; trainers and managers only; retention open; storage decided in Phase 5 | Privacy / legal exposure | Owner + legal advice | Open |
| AMB-26 (BKG-08) | Member erasure vs history | Privacy | Delete; keep; anonymise | Anonymise personal details, keep bookings and plan periods | History lost or erasure not honoured | Reviewer + legal | Provisional |
| AMB-27 (MEM-02) | Email required? | Identity | Required; optional | Required, unique case-insensitively | Members without email excluded | Owner | Open |
| AMB-28 (S-27) | Do studio-cancelled sessions appear in BQ1? | Report completeness | Include; exclude | Include, labelled cancelled (RPT-01); no effect on seed data | Misleading or missing report rows | Owner | Provisional |
| AMB-29 (S-22) | Refuse changes with no identifiable user? Migrated rows have no booker | AUD-03 bypass | Refuse; allow | Refuse; migrated rows use "Legacy import – original booker unknown" (AUD-08) | Audit trail silently incomplete | Reviewer | Provisional |

Summary: 29 entries – 1 resolved, 1 closed, 22 provisional, 5 open.

---

## 6. Testable business scenarios

Expected outcomes use the real data where possible. **Core** = must be tested first. **(L)** = needs more than one SQL statement to test
(two connections, or application permissions). Not implemented in Phase 4.

### A. Capacity

| ID | Starting conditions | Action | Expected business outcome | Rules | Priority |
|---|---|---|---|---|---|
| S-01 | Session, capacity 8, 7 active bookings | A member books | Accepted; 8 active; 100% | CAP-01 | – |
| S-02 | Strength 2025-02-07 12:00 seeded with bookings 86–93 (8/8) | Booking for Esi Quaye (original 94) | **Refused**; still 8 active; no partial record | CAP-01, AMB-03 | **Core** |
| S-03 (L) | Session 7/8 | Two members book at the same moment from two connections | Exactly one succeeds, the other is refused; final 8 | CAP-04 | **Core** |
| S-04 | Session 8/8 | One member cancels | Booking kept, status cancelled, time and who recorded; active 7; another member can book | CAP-02, CAP-03, BKG-01, BKG-05 | **Core** |
| S-05 | Session 8/8 with one cancelled booking | Re-activate the cancelled booking | Refused | CAP-07 | – |
| S-06 | Capacity 8, 6 active | Set capacity to 5, then 6 | 5 refused; 6 accepted and audited | CAP-06, AUD-07 | – |

### B. Bookings and identity

| ID | Starting conditions | Action | Expected business outcome | Rules | Priority |
|---|---|---|---|---|---|
| S-07 | Kwame active in Pilates 2025-02-04 12:00 | Second booking for Kwame in that session (original 95) | Refused; allowed only after the first is cancelled, subject to capacity | BKG-03, AMB-04 | – |
| S-08 | Member `kwame.o@example.com` exists | Create member `KWAME.O@example.com` | Refused | MEM-01, MEM-02 | – |
| S-09 | Member has no plan on the booking date | Member books | Refused | PLN-09 | – |
| S-10 | A booking exists | Move it to another session | Refused | BKG-06 | – |

### C. Plans and prices

| ID | Starting conditions | Action | Expected business outcome | Rules | Priority |
|---|---|---|---|---|---|
| S-11 | Kwame on PAY_AS_YOU_GO from 2025-01-20 | Esi (front desk) changes him to MONTHLY on 2025-02-10 | Old period ends end of 2025-02-09; new starts 2025-02-10; no gap or overlap; who and when recorded; old period unchanged | PLN-01, PLN-02, PLN-03, PLN-06 | – |
| S-12 | Kwame on MONTHLY | Change to MONTHLY | Refused | PLN-05 | – |
| S-13 | Kwame MONTHLY from 2025-02-10 | Add an overlapping period | Refused | PLN-01 | – |
| S-14 | Plan history loaded | Yaa's plan on 2025-02-01, 2025-02-13, 2025-02-14 | Exactly one each: **MONTHLY, MONTHLY, CLASS_PACK** | PLN-01, PLN-03, PLN-11, BQ5 | **Core** |
| S-15 | MONTHLY = 200 GHS | Owner sets 220 GHS from 2025-03-01 | New price record; 200 on 2025-02-28, 220 on 2025-03-01; audit shows owner, time, old and new value; old record unchanged | PLN-07, AUD-01, AUD-04 | – |
| S-16 | Any plan | Set price to 0 | Refused | PLN-08 | – |

### D. Booking history and disputes

| ID | Starting conditions | Action | Expected business outcome | Rules | Priority |
|---|---|---|---|---|---|
| S-17 | Seeded data | Investigate Kwame's disputed charge (BQ4) | **10 bookings.** 2, 6, 12, 87 (3–7 Feb) → **PAY_AS_YOU_GO**; 26, 40, 48, 51, 69, 74 (10–25 Feb) → **MONTHLY**; each with class, time, trainer, booked at/by, status; booking 95 absent | BKG-07, PLN-03, AMB-04 | **Core** |
| S-18 | Booking 26 (Yoga 2025-02-10 12:00) | Look up its plan | **MONTHLY** | PLN-03, AMB-05 | – |
| S-19 | Bookings and plan periods exist | Delete a booking; edit a past plan period | Both refused | BKG-01, PLN-04 | – |
| S-20 | Member with bookings | Delete the member | Refused | BKG-08 | – |
| S-21 | Same member requests erasure | Anonymise | Name, email, phone, notes replaced; bookings and plan periods remain; BQ1 and BQ2 counts unchanged | AMB-26 | Lower |

### E. Audit

| ID | Starting conditions | Action | Expected business outcome | Rules | Priority |
|---|---|---|---|---|---|
| S-22 (L) | Staff member Esi logged into the app | Esi cancels a booking | Audit shows Esi, not the app's database login; a change with no identified user is refused | AUD-03, AUD-05, AUD-08 | – |
| S-23 | Audit records exist | Normal user edits or deletes an audit record | Refused | AUD-04 | – |

### F. Scheduling and virtual classes

| ID | Starting conditions | Action | Expected business outcome | Rules | Priority |
|---|---|---|---|---|---|
| S-24 | Priscilla leads Strength 2025-02-12 07:00–08:00 | Schedule Priscilla at 07:30, then at 08:00 | 07:30 refused; 08:00 accepted | SCH-02, AMB-01, AMB-18 | – |
| S-25 | – | Create a session that ends before it starts | Refused | SCH-03 | – |
| S-26 | – | Schedule virtual Yoga, Comfort A., 2025-03-03 18:00–19:00, capacity 20, with joining details | Accepted. Without joining details: refused. 21st booking: refused. In-person class for Comfort at 18:30 the same day: refused | VIR-01 to VIR-04, CAP-01, SCH-02 | – |
| S-27 | Session with 5 bookings | Studio cancels the session | Session and 5 bookings kept, marked cancelled by the studio; session appears in BQ1 labelled cancelled | SCH-05, RPT-01 | – |

### G. Reporting

| ID | Starting conditions | Action | Expected business outcome | Rules | Priority |
|---|---|---|---|---|---|
| S-28 | Seeded data; today 2025-02-28 | BQ3 (no booking 2025-01-29 to 2025-02-28) | **Kojo Anane, Abena Osei**, and the labelled never-booked test member; no one else | FR-21, AMB-06, AMB-09 | **Core** |
| S-29 | Seeded data | BQ1 for February | Every February session; labelled test session **0 / 0%**; Strength 2025-02-07 **8/8, 100%**; Pilates 2025-02-04 **5/8** | FR-19, AMB-03, AMB-04, AMB-09 | **Core** |
| S-30 | Seeded data | BQ2 | **Comfort A. 44, Daniel K. 27, Priscilla O. 20**, in that order | FR-20 | – |

### H. Privacy

| ID | Starting conditions | Action | Expected business outcome | Rules | Priority |
|---|---|---|---|---|---|
| S-31 (L) | Akosua has a knee-injury note | Her trainer reads it; unrelated staff try to | Trainer allowed; other staff refused (mainly app / permissions) | NOTE-03 | Lower |

---

## 7. Decisions requiring reviewer confirmation

Priority order for the modelling check-in:

| # | Decision | Ref | Why it needs confirmation |
|---|---|---|---|
| 1 | Tutor = trainer; trainer non-overlap enforced; rooms not modelled | AMB-01 | Rubric names rooms; brief does not |
| 2 | Seed 86–93, booking 94 as a refused test; BQ1/BQ2 differ from the raw export | AMB-03 | Changes expected answers |
| 3 | Labelled test rows for an unbooked session and a never-booked member | AMB-09 | Must not be read as invented evidence |
| 4 | Charges out of scope; plan derived from history, not copied | AMB-16, D-C | Determines the model for disputes |
| 5 | 60-minute assumed duration | AMB-18 | Needed for SCH-02 |
| 6 | First known plan starts 2025-01-20 | AMB-07 | Weakest assumption; required for BQ5 |
| 7 | Bookings only; attendance out of scope | D-B | Capacity applies strictly |
| 8 | Changes without an identifiable user refused; "Legacy import" identity for migrated rows | AMB-29 | Affects the Java layer |
| 9 | Plan changes audited; anonymisation instead of deletion | AMB-13, AMB-26 | Beyond the brief's explicit wording |

Owner-level items (AMB-02, 04, 05, 08, 12, 14, 15, 17, 20–25, 27, 28) keep their provisional decisions until confirmed.

---

## 8. Recommendations for Phase 5

1. **Initialise git now** and commit the unchanged CSVs, `investigation/` and all phase reports. The reviewer checks when `MODEL.md` was committed relative to the schema.
2. **Create `MODEL.md`** with the conceptual and logical ERD and the ambiguity log from section 5; commit it **before** any DDL.
3. **Rank the rules** so the build effort goes to: capacity with concurrency (CAP-01, CAP-04) → history (PLN-01/02/07, BKG-01) → audit (AUD-01–08) → scheduling and virtual (SCH-02, VIR-01–04) → the rest.
4. **Model each job of the old sheet separately:** members, staff, plans, plan prices, plan periods, trainers, class types, sessions (with mode and end time), bookings (with status, time, who), audit log.
5. **For each cross-row rule, decide the mechanism** (range-overlap constraint, trigger, locking) and justify it; do not claim a simple check does it.
6. **Justify every foreign-key action as a business rule** – the default for history is "refuse deletion" (BKG-01, BKG-08).
7. **Plan the seed data** to include the test cases: booking 94 as a refused insert, the labelled empty session and never-booked member, the "Legacy import" identity, and assumed dates (2025-01-20, 60-minute sessions, booking time = session time).
8. **Decide where notes live** (relational vs document store) using NOTE-01–05 and the privacy questions in AMB-25.
9. **Candidate improvement beyond the brief:** attendance / no-show tracking – it turns BQ3 from "stopped booking" into "stopped turning up". To be evaluated against alternatives in Phase 5.
10. **Prepare hand-checked expected answers** for BQ1–BQ5 from section 6 (S-14, S-17, S-28, S-29, S-30) to verify the SQL later.
