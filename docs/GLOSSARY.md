# Glossary of internal codes

The documents and SQL comments use short codes so that a decision, a rule or a test can be traced from the question that raised it to
the code and the test that proves it. You do not need them to read the project: every important decision is also explained in plain
words in [`DESIGN_RATIONALE.md`](DESIGN_RATIONALE.md). This page says what each family of codes means and where it is defined.

## Decisions and open questions

| Code | Meaning | Defined in |
|---|---|---|
| **AMB-nn** | An ambiguity in the brief or the data, the options considered and the choice made (for example AMB-01 rooms, AMB-48 Q2 and cancelled classes) | [`MODEL.md`](../MODEL.md) §13 |
| **D-nn** | A fix from the first pre-submission review (for example D-01: a session created by mistake may be deleted) | [`ASSUMPTIONS_AND_DECISIONS.md`](ASSUMPTIONS_AND_DECISIONS.md), [`TESTING.md`](TESTING.md) §9 |
| **C-nn** | A fix from the cross-project consistency audit | [`TESTING.md`](TESTING.md) §10 |
| **DEV-nn** | A place where the built schema deliberately differs from the ERD, and why | [`process/IMPLEMENTATION_NOTES.md`](process/IMPLEMENTATION_NOTES.md) |
| **IMP-nn** | A rule decided while implementing (for example: a member books only their own place) | [`process/IMPLEMENTATION_NOTES.md`](process/IMPLEMENTATION_NOTES.md) |
| **U-nn** | An unknown found while reading the brief | [`process/RECONNAISSANCE.md`](process/RECONNAISSANCE.md) |

## Requirements and business rules

| Code | Meaning | Defined in |
|---|---|---|
| **FR-nn / NFR-nn** | Functional and non-functional requirements taken from the brief | [`process/REQUIREMENTS.md`](process/REQUIREMENTS.md) |
| **BR-nn** | A business rule stated in the brief (for example BR-01: never book past capacity) | [`process/REQUIREMENTS.md`](process/REQUIREMENTS.md) |
| **DC-, DL-, PC-, RR-, TC-nn** | Date conventions, deliverables, project constraints, reporting requirements, technical constraints | [`process/REQUIREMENTS.md`](process/REQUIREMENTS.md) |
| **CAP-nn** | Capacity rules | [`MODEL.md`](../MODEL.md), [`process/ROOT_CAUSE_AND_BUSINESS_RULES.md`](process/ROOT_CAUSE_AND_BUSINESS_RULES.md) |
| **PLN-nn** | Membership plan and price rules (for example PLN-09: a plan is needed to book) | as above |
| **BKG-nn** | Booking rules | as above |
| **SCH-nn** | Scheduling rules (trainers, sessions) | as above |
| **VIR-nn** | Virtual class rules | as above |
| **MEM-nn** | Member rules | as above |
| **AUD-nn** | Audit rules (who changed what, and when) | as above |
| **NOTE-nn** | Member notes (private health and preference notes) | as above |
| **RPT-nn** | Reporting rules for the business queries | as above |
| **S-nn** | A worked scenario used to check the model ("a member books the last place ...") | [`MODEL.md`](../MODEL.md) §14 |

## The data investigation

| Code | Meaning | Defined in |
|---|---|---|
| **DQ-nn** | A data-quality problem found in the CSV exports (for example DQ-03: Strength on 2025-02-07 overbooked) | [`process/BASELINE_INVESTIGATION.md`](process/BASELINE_INVESTIGATION.md) |
| **RC-nn** | The root cause behind a data-quality problem | [`process/ROOT_CAUSE_AND_BUSINESS_RULES.md`](process/ROOT_CAUSE_AND_BUSINESS_RULES.md) |

## Tests and verification

| Code | Meaning | Defined in |
|---|---|---|
| **VR-nn** | A verification requirement: something that must be shown to work, with its evidence | [`process/VERIFICATION_REPORT.md`](process/VERIFICATION_REPORT.md) |
| **DEF-nn** | A defect found by testing, then fixed and retested | [`TESTING.md`](TESTING.md), [`process/VERIFICATION_REPORT.md`](process/VERIFICATION_REPORT.md) |
| **OBS-nn** | An observation made during testing that was not a product defect (tooling, documentation) | [`process/VERIFICATION_REPORT.md`](process/VERIFICATION_REPORT.md) |
| **TD-nn** | A defect in the test tooling itself | [`TESTING.md`](TESTING.md) |
| **DB-, HIS-, BQ-, E-, I-nn** | Test ids in the SQL suites: schema integrity, history and audit, business queries, edge cases, issues found while writing the queries | the suite files in `db/tests/` and `sql/tests/` |
| **RM-, BR-, MD- (letters)** | Tests for the review fixes: rooms, booking rules, member delete | `db/tests/system/12_review_fixes_tests.sql` |
| **M-nn, S-nn, J-…** | Java test ids (member DAO, session DAO, verification tests) | `java/src/test/java/` |
| **C1–C12** | Checks the seed runs before it commits | `db/seed/` |

## Errors raised by the database

Every business rule the database enforces raises its own error code, so the Java layer can tell the user what went wrong. They are
listed in [`db/README.md`](../db/README.md):

| Code | In plain words |
|---|---|
| AK001 | The class is full |
| AK002 | The class was cancelled or has started |
| AK003 | That part of the history cannot be changed |
| AK004 | Capacity cannot go below the places already booked |
| AK005 | The transaction isolation level is unsafe for bookings |
| AK006 | A plan period, anonymised member or note cannot be rewritten |
| AK007 | A price cannot be edited or back-dated: add a new dated price |
| AK008 | Nobody is named as making the change |
| AK009 | History cannot be deleted (cancel or anonymise instead) |
| AK010 | The trainer or room is not available |
| AK011 | Attendance rule (check-in window, closed register) |
| AK012 | The member has no plan on the booking day |
| AK013 | The member would be in two classes at the same time |
| AK014 | An in-person session names no room |
