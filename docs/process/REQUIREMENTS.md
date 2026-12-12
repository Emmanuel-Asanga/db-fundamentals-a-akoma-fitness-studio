# Akoma Fitness Studio – Requirements List

Phase 1 (Requirements Analysis) – consolidated register. Status: **draft, awaiting review and approval**.

Sources: **Brief** = lab brief and rubric · **BQ** = `BUSINESS_QUESTIONS.md` · **README** = `README.md`

Status key:

| Code | Meaning |
|---|---|
| S | Stated by the sources |
| D | Derived – a stated requirement cannot be met without it |
| I | Implied by the owner's words |
| C | Candidate – depends on an open ambiguity (see ambiguity register) |
| R | Recommendation – engineering judgement, not a business rule |

---

## 1. Functional requirements (FR)

| ID | Requirement | Status | Source |
|---|---|---|---|
| FR-01 | Record members, each uniquely identifiable even when two share a name | S (uniqueness D) | Brief; BQ4–5 |
| FR-02 | Record membership plans and their prices | S | Brief; plans.csv |
| FR-03 | Record each member's plan and every plan change, without losing earlier plans | S | Brief; BQ |
| FR-04 | Identify the plan a member was on at any past date | S | Brief; BQ5 |
| FR-05 | Keep earlier plan prices with the date each took effect | D | Brief |
| FR-06 | Record trainers | S | Brief; BQ2 |
| FR-07 | Record the kinds of class offered | S | Brief |
| FR-08 | Schedule individual sessions with date and time, capacity and leading trainer | S | Brief; BQ1 |
| FR-09 | Mark sessions as in-person or virtual; add virtual sessions without a rebuild | S | Brief; rubric |
| FR-10 | Record a member's booking of a place in a session | S | Brief |
| FR-11 | Record when each booking was made | D | BQ4 |
| FR-12 | Refuse any booking that would exceed capacity, enforced by the database | S | Brief; BQ rule |
| FR-13 | Keep complete booking history, including bookings that were later changed | S | Brief; BQ4 |
| FR-14 | Allow cancellation while keeping the record | C (A-02) | Implied by FR-13 |
| FR-15 | Record who changed a booking, and when | S | Brief |
| FR-16 | Record who changed a price, and when | S | Brief |
| FR-17 | Record who changed a member's plan, and when | C (B-06) | Rubric; README |
| FR-18 | Keep free-form member notes, retrievable by member (where they live is still to be decided) | S | Brief |
| FR-19 | BQ1: percentage full for every February 2025 session, including sessions with no bookings | S | BQ1 |
| FR-20 | BQ2: trainers ranked by February 2025 bookings | S | BQ2 |
| FR-21 | BQ3: members with no booking in the last 30 days, including members who never booked | S | BQ3 |
| FR-22 | BQ4: every booking by Kwame Owusu, with class, time and the plan at booking | S | BQ4 |
| FR-23 | BQ5: the plan a member was on, on a given date (example: Yaa Boateng, 2025-02-01) | S | BQ5 |

## 2. Non-functional requirements (NFR)

| ID | Requirement | Status | Source |
|---|---|---|---|
| NFR-01 | Business rules are enforced by the database, not by the application | S | BQ; rubric |
| NFR-02 | Each fact is stored once (third normal form) | S | Brief |
| NFR-03 | No orphaned references; every delete or update action is a deliberate business decision | S | Rubric |
| NFR-04 | Capacity holds even when two bookings for the last place arrive at the same time | I | Brief ("never") |
| NFR-05 | Reports are correct and repeatable, including rows with no activity | S | Brief; BQ1, BQ3 |
| NFR-06 | History is never destroyed: a change adds a new record instead of overwriting | S | Brief |
| NFR-07 | Any past date gives exactly one answer, with no gaps or overlaps | I | Brief; BQ5 |
| NFR-08 | Time is recorded consistently, with a defined rule for boundary days | R | — |
| NFR-09 | Every price and booking change records who made it and when | S | Brief |
| NFR-10 | Audit records can't be edited or deleted in normal use | R | — |
| NFR-11 | "Who" refers to an identifiable person | I | Brief |
| NFR-12 | Every query has a one-line note | S | Brief |
| NFR-13 | Key design decisions are documented with reasons | S | Brief; rubric |
| NFR-14 | Schema and seed scripts run on an empty PostgreSQL database (rerunnable: R) | S | Brief |
| NFR-15 | Consistent naming and structure | R | — |
| NFR-16 | Virtual classes can be added without a rebuild | S | Brief; rubric |
| NFR-17 | No assumption that every session has a physical location | I | Brief |
| NFR-18 | Parameterised queries only | S | Brief; README |
| NFR-19 | Safe resource handling | S | Brief |
| NFR-20 | Member notes are readable only by staff who need them | R | — |
| NFR-21 | Collect only the personal data that's needed | R | — |

## 3. Business rules (BR)

| ID | Rule | Kind | Status |
|---|---|---|---|
| BR-01 | A session can never be booked past its capacity | Prevention | S |
| BR-02 | Historical bookings stay reconstructable | Preservation | S |
| BR-03 | Exactly one plan is identifiable for any past date | Preservation | S |
| BR-04 | Booking and price changes record who made them and when | Preservation | S |
| BR-05 | Both in-person and virtual sessions are supported | Extensibility | S |
| BR-06 | Every session is led by a trainer | Prevention | S |
| BR-07 | A booking refers to one real member and one real session | Prevention | I |
| BR-08 | A member can't hold two active bookings for the same session | Prevention | I |
| BR-09 | Capacity is a positive whole number | Prevention | R |
| BR-10 | A member is on at most one plan at a time | Prevention | I |
| BR-11 | A plan's price on any past date is identifiable | Preservation | I |
| BR-12 | History and audit records aren't deleted or edited in normal use | Preservation | R |
| BR-13 | A trainer is never in two sessions that overlap in time | Prevention | C (D-09) |

Prevention rules: the database must **refuse** a bad change. Preservation rules: the database must **remember**.

## 4. Reporting requirements (RR)

| ID | Requirement | Status |
|---|---|---|
| RR-01 | Every business question has a SQL answer | S |
| RR-02 | Every query has a one-line note | S |
| RR-03 | BQ1 and BQ3 include rows with no activity | S |
| RR-04 | Results are checked against expected answers worked out by hand | R |
| RR-05 | Definitions (cancellations, dates, windows) are applied the same way in every query | R |

Reference date: **today = 2025-02-28**, "last month" = February 2025 (BQ).

## 5. Constraints

### Technology (TC)

| ID | Constraint | Source |
|---|---|---|
| TC-01 | PostgreSQL | README |
| TC-02 | Java over JDBC, with no ORM | Brief |
| TC-03 | A runnable demo in plain Java | Brief |
| TC-04 | Third normal form | Brief |
| TC-05 | Primary and foreign keys | Brief |
| TC-06 | Every referential action justified as a business rule | Brief; rubric |
| TC-07 | Constraints make the rules true by design (capacity enforced in PostgreSQL) | Brief; BQ |
| TC-08 | Parameterised queries only | Brief; README |
| TC-09 | Safe resource handling | Brief |
| TC-10 | Full create, read, update and delete for two entities | Brief; README |

### Data (DC)

| ID | Constraint | Source |
|---|---|---|
| DC-01 | Today is 2025-02-28, so last month is February 2025 | BQ |
| DC-02 | The sample data is deliberately messy and repetitive | README; BQ |
| DC-03 | Find the overbooked session and make overbooking impossible | BQ |
| DC-04 | Plan history comes from the front-desk change log | BQ |
| DC-05 | Provide a small set of seed data | Brief |

### Process (PC)

| ID | Constraint | Source |
|---|---|---|
| PC-01 | No starter code | Brief; README |
| PC-02 | Modelling check-in with a reviewer before any schema | Brief |
| PC-03 | `MODEL.md` committed before any schema (commit time is checked) | README |
| PC-04 | Live review to defend your decisions | Brief |
| PC-05 | AI use is allowed, but the judgement must be yours | Brief |

### Deliverables (DL)

| ID | Deliverable | Source |
|---|---|---|
| DL-01 | Conceptual ERD | Brief |
| DL-02 | Logical ERD | Brief |
| DL-03 | Ambiguity log (each unclear point, decision and reason) | Brief; README |
| DL-04 | Schema (DDL) and seed-data scripts | Brief; README |
| DL-05 | SQL answers to every BQ, each with a one-line note | Brief; README |
| DL-06 | Java data-access layer for two entities, plus a runnable demo | Brief; README |
| DL-07 | Design rationale (modelling and 3NF choices, virtual classes without a rebuild, notes recommendation) | Brief |
| DL-08 | One improvement beyond the brief, implemented and justified | Brief; rubric |
| DL-09 | Submission as a link to one repository | Brief |

---

**Totals:** 23 functional · 21 non-functional · 13 business rules · 5 reporting · 29 constraints

Open items marked **C** depend on the ambiguity register (A-02, B-06, D-09) and must be confirmed at the modelling check-in.
