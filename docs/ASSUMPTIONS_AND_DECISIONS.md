# Ambiguity, assumptions and decisions log – index and current status

The decisions in this project were recorded phase by phase, in several documents. This file brings them together in one place. It shows:
- which decisions came from unclear requirements;
- which assumptions still need the owner;
- what the reviewer approved;
- how the model changed after approval;
- which recorded decisions are **not** implemented.

It does not repeat the full reasoning. Each row links to where the full entry lives.

| Source | What it holds |
|---|---|
| [`MODEL.md`](../MODEL.md) §13 | **The full ambiguity log**: AMB-01 to AMB-44, each with interpretations, the decision, its impact and its status |
| [`ROOT_CAUSE_AND_BUSINESS_RULES.md`](process/ROOT_CAUSE_AND_BUSINESS_RULES.md) §5, §7 | How the log stood in Phase 4, and the decisions referred to the reviewer |
| [`IMPLEMENTATION_NOTES.md`](process/IMPLEMENTATION_NOTES.md) §0, §2.4, §7.5, §10, §11 | Approval status, Phase 6 decisions Q1–Q4, seed decisions, implementation rules IMP-01–03, deviations DEV-01 and DEV-02 |
| [`VERIFICATION_REPORT.md`](process/VERIFICATION_REPORT.md) §11.0, §11A, §11B | Owner decisions taken during testing, the attendance decisions, and DB-10d and E-06 |

Status labels follow `MODEL.md`:
- **Provisional:** decided and implemented, but the owner still has to confirm it.
- **Open:** no decision yet.
- **Resolved:** confirmed by the owner, or by evidence.

---

## 1. Decisions made where the brief was unclear

These are the decisions that most shape the schema and the answers. Totals across the whole log: **45 entries, 35 provisional, 4 open,
5 resolved, 1 closed.**

| ID | What was unclear | Decision taken | Status |
|---|---|---|---|
| AMB-01 | The rubric says "a tutor or room booked twice", but the brief has trainers and no rooms | "Tutor" means trainer. There is no trainer overlap, across in-person and virtual classes. Rooms were first left out (approved by the reviewer, §3); after the grading review they were added as an optional table with their own no-overlap rule (2026-12-12, `MODEL.md` §17) | Implemented |
| AMB-03 | Which of bookings 86–94 overfilled Strength on 2025-02-07 | Bookings 86–93 were loaded. 94 was refused by the database and kept as evidence. So BQ1 shows 100 %, not 112.5 % | Provisional |
| AMB-04 | Booking 95: a duplicate or a guest? | A duplicate. Refused, and kept in `legacy` | Provisional |
| AMB-05 | Which plan applies on the day of a plan change | The new plan, from the start of that day (half-open periods) | Provisional |
| AMB-06 | When was a booking made? The CSV has no booking time | Migrated `booked_at` = the class start. BQ4 uses `booked_at`. BQ3 measures by class date | Provisional |
| AMB-07 | When did each member's first plan start? | 2025-01-20. **This is the weakest assumption**, and it is labelled as such | Provisional |
| AMB-09 | No unbooked sessions or never-booked members exist to test BQ1 and BQ3 | One labelled TEST FIXTURE session and one TEST FIXTURE member, loaded only with `fixtures=true` | Provisional |
| AMB-15 | Is a plan required to book? | Yes, enforced by the application plus an exception report. **Not implemented** (§4) | Provisional |
| AMB-16 | Are charges and payments in scope? | No. A dispute is investigated from bookings, the plan on the date and the price on the date | Provisional |
| AMB-18, AMB-19 | Class length; capacity per class type or per session | The end time is stored per session (the seed assumes 60 minutes). Capacity is stored per session, and the class type holds only a default | Provisional |
| AMB-21 | What virtual classes involve | One session table with a mode. Join details are required for virtual classes. No hybrid classes | Provisional |
| AMB-26 | Erasure versus history | Anonymise the member and remove their notes, but keep bookings and periods. Notes are deleted in the same transaction since 2026-12-12 (`DESIGN_RATIONALE.md` §9.5). **The admin-only legacy CSV copy keeps names and e-mails** (§4) | Provisional |
| AMB-45 | May a session ever be deleted? | Only one created by mistake (scheduled, not started, never booked), audited. Everything else is cancelled (D-01) | Provisional |
| AMB-28 | Are studio-cancelled sessions included in BQ1? | Included, and labelled | Provisional |
| AMB-29, AMB-30 | Can a change have no identifiable author? Who books? | Refused. Migrated rows use the "Legacy import" identity. Staff or the member themselves can book | Provisional |
| AMB-41–44 | Attendance: where it is stored, when a missing check-in counts as a no-show, the check-in window, how mistakes are corrected | A separate table. A no-show only after the register is closed. From 30 minutes before the start to the end. A mistake is voided with a reason, never edited | **Resolved** (owner, 2026-12-11) |

## 2. Assumptions and questions still open

| ID | Open question | What is implemented meanwhile | Who decides |
|---|---|---|---|
| AMB-08 | Which time zone class times are in, especially for members joining virtual classes from elsewhere | Times stored as `timestamptz`, reported in Africa/Accra (UTC+0) | Owner |
| AMB-24 | How wide the audit should be | 12 tables are audited. Note content is never audited | Owner |
| AMB-25 | Who may read member notes, and for how long they are kept | One notes role reads all categories. **No retention period and no retention job** | Owner, with legal advice |
| AMB-27 | Is a phone number required? | Optional | Owner |
| IMP-01 | Can a member book for family or guests? | No. A member can only book or cancel their own place | Owner |
| (Improvement) | The "frequent no-shows" threshold | No-shows ≥ 50 % of recorded classes. This was chosen by the developer, not the owner | Owner |
| (All provisional entries) | 34 decisions in `MODEL.md` §13 still marked Provisional | Implemented as recorded. Each would change in one place if the owner decides otherwise | Owner or reviewer |

## 3. Reviewer feedback

| Date | Event | Evidence |
|---|---|---|
| 2026-12-11 15:49 | Phase 6 started before the review, on the student's instruction | `process/IMPLEMENTATION_NOTES.md` §0 |
| 2026-12-11 15:53 | The student reports the reviewer **approved `MODEL.md`**, including the ERDs, the ambiguity log and all 13 decisions in §15 (rooms not modelled among them) | **Reported verbally. No written feedback is in the repository** |
| After approval | DEV-01 and DEV-02 (§5) are marked "reviewer to be informed" | Whether the reviewer was told is **not recorded** |

**Action before the live review:** add the reviewer's written feedback, as a message, notes or a `REVIEW_FEEDBACK.md` file, and record
whether DEV-01 and DEV-02 were shown to the reviewer. Without it, the approval cannot be traced.

## 4. Decisions recorded but not implemented

| Decision | Where it is recorded | What actually happens | Possible fix |
|---|---|---|---|
| **A plan is required to book (PLN-09)** | `MODEL.md` AMB-15 | Nothing enforces it. The Java layer doesn't make bookings, and there is no exception report. The database accepts a booking from a member with no plan that day, and Q4 shows it with an empty plan | A trigger on `booking`, or a report of bookings with no covering period |
| **Every member has at least one membership period** | `MODEL.md` §7 | Not enforced. The application was meant to create the member and their first period together, but `MemberDao.create` doesn't | A procedure that creates both in one transaction |
| **Health notes more restricted than preferences and goals** | `MODEL.md` §11 | One notes role sees all categories | Row-level security, or a second role |
| **A retention period for notes** | NOTE-05, AMB-25 | No retention period is decided and there is no job. (Removing notes on anonymisation, AMB-26, is implemented since 2026-12-12: `DESIGN_RATIONALE.md` §9.5) | A scheduled job once the period is decided |
| **The legacy CSV copy forgets an anonymised member** | AMB-26, D-04 | Names and e-mails stay in `legacy.class_bookings` (admin-only); the independent query tests read them | Blank that member's rows as part of an erasure procedure |
| **Attendance used from Java** | Comment in `20_attendance.sql` | No Java code calls the attendance tables or reports | An `AttendanceDao` |

These are stated in `README.md` §11, `docs/DESIGN_RATIONALE.md` §4.2 and §9.4, and `docs/IMPROVEMENT.md` §8.

## 5. Changes to the original model after approval

| ID | Change | Why | Status |
|---|---|---|---|
| DEV-01 | `member.email` may be NULL, but only when the member is anonymised | The ERD said the e-mail is mandatory, but `MODEL.md` §6 says it is blanked on anonymisation | Accepted by the student. Reviewer to be informed |
| DEV-02 | New staff role `general`, for trainers who only teach | Removing `trainer` as a role (§12.3, fix 1) left no valid role for them | Accepted. Applied with `db/dev_changes/001`. Reviewer to be informed |
| Q1–Q4 (Phase 6) | E-mail stored in lower case. Past-dated rows allowed only for the legacy import. `delivery_mode` has no default | Implementation choices within the model | Decided by the student |
| IMP-01–03 | A member books only their own place. The audit log never stores name, e-mail or phone. The database stamps the time of each event | Implementation rules that follow from the model | Implemented |
| Phase 9 decisions | **OBS-15:** a row may name another *active* staff member. **DEF-01:** a trainer with future sessions cannot be deactivated. **DEF-03:** a later booking means the member has not stopped coming. **OBS-16:** the database stamps `cancelled_at` | Defects and observations found by testing | Implemented and retested (`process/VERIFICATION_REPORT.md` §11.0) |
| DB-10d, E-06 | A price with 3 decimals is rounded half-up. Names are at most 200 characters | My decisions ("owner decisions": the owner was not available, see `docs/TESTING.md` §2) | Implemented (`db/dev_changes/005`) |
| D-01 (pre-submission) | A class session **created by mistake** (scheduled, not started, never booked) may be deleted, and the delete is audited. Every other session can only be cancelled (AK009). The app role gets DELETE on `class_session` only | The brief asks for a real delete in the Java layer. Such a session is not history yet, so deleting it loses nothing that Q1–Q4 or a dispute needs | Implemented (`db/schema/16`, `18`; `db/dev_changes/006`) |
| D-03 (pre-submission) | The app role can only **read** `staff` and `trainer`. Staff administration is an admin task | Otherwise the application could create an "owner" and act as it in the audit. The remaining trust in the application is documented (`DESIGN_RATIONALE.md` §6.5) | Implemented (`db/schema/18`; `db/dev_changes/006`) |
| D-04 (pre-submission) | Health notes and phone numbers are blanked in `legacy.class_bookings` once the seed checks have passed | Notes must exist only in `akoma_private`. The CSV files in `data/` remain the evidence | Implemented (`db/seed/99b`; `db/dev_changes/006`) |
| D-05, D-11 (pre-submission) | Bookings on a session the studio cancelled keep status `booked`. Q1 lists them as demand for that session; Q2 and Q3 ignore them (Q2 since AMB-48, 2026-12-12) | A studio cancellation is not the member stopping coming, and the trainer did not teach the class | Implemented (`sql/business_queries.sql` Q2, Q3) |
| Attendance | New entities `ATTENDANCE` and `SESSION_REGISTER` (§16). Decision D-B ("attendance out of scope") was revisited | The improvement beyond the brief | Implemented (`db/dev_changes/004`) |
| C-02, C-05 (consistency audit) | A class that has started keeps its type, trainer, times, capacity and delivery; the database stamps a session's `cancelled_at` | Otherwise a held class could be re-attributed, rewriting Q1/Q2, and a cancellation time could be back-dated (bookings were already protected) | Implemented (`db/schema/16`; `db/dev_changes/007`). Reviewer to be informed |
| `MODEL.md` §12.3, fix 4 | The reason for keeping `booking.status` ("an extension point for attendance") no longer applies | Attendance became a separate table | Reason updated in `docs/DESIGN_RATIONALE.md` §5.6 |

## 6. Known limitations

The complete list is in [`README.md`](../README.md) §11 and [`docs/TESTING.md`](TESTING.md) §7.
