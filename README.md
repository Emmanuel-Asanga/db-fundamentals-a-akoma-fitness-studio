# Akoma Fitness Studio: Data and Business Questions

Starter materials for the **Database Fundamentals** applied lab. Read the lab brief
alongside these files; it explains the business and how your work is assessed.
There is no starter code: you design and build the database from the brief.

## What you are given

- `data/class_bookings.csv`, `data/plans.csv`, `data/plan_changes.csv`: today's records.
- `BUSINESS_QUESTIONS.md`: the questions your database and SQL must answer, and the
  rule it must enforce. Your schema and queries are checked against it.

The files are exports from how the business keeps its records today. They are messy
on purpose. Read them before you design anything: they show what goes wrong when the
data lives this way.

## Setting up PostgreSQL

The lab uses **PostgreSQL**. The quickest setup is Docker:

```bash
docker run --name labdb -e POSTGRES_PASSWORD=lab -p 5432:5432 -d postgres:17
```

Then connect with any client (psql, IntelliJ's database tool, DBeaver) to
`localhost:5432`, user `postgres`, password `lab`. Load the CSV files with your
client's import tool or with `\copy` in psql.

## What you hand in

See the lab brief for the full list. In short:

1. **MODEL.md**, committed before you write any schema: your draft ERD and your
   ambiguity log. Your reviewer reads it, and when it was committed, in the live review.
2. Your schema (DDL) and seed-data scripts. Your constraints must make an overbooked class impossible.
3. Your SQL answers to every question in `BUSINESS_QUESTIONS.md`, each with a one-line note.
4. A Java data-access layer over JDBC for two of your entities, with full create, read,
   update and delete and a small runnable demo. Every query must use parameters: never
   build SQL by pasting values into a string.
5. Your design rationale and one improvement beyond the brief.
   → [`DESIGN_RATIONALE.md`](DESIGN_RATIONALE.md) and [the attendance improvement](#improvement-beyond-the-brief-attendance-tracking).

## Project work (this repository)

| Phase | Document |
|---|---|
| 1 Requirements | [`REQUIREMENTS.md`](REQUIREMENTS.md) |
| 2 Reconnaissance | [`RECONNAISSANCE.md`](RECONNAISSANCE.md) |
| 3 Baseline investigation | [`BASELINE_INVESTIGATION.md`](BASELINE_INVESTIGATION.md) |
| 4 Root cause and business rules | [`ROOT_CAUSE_AND_BUSINESS_RULES.md`](ROOT_CAUSE_AND_BUSINESS_RULES.md) |
| 5 Data model, ERDs, ambiguity log | [`MODEL.md`](MODEL.md), [`erd/`](erd/) |
| 6 Physical database | [`db/README.md`](db/README.md) (setup, run order, verification), [`IMPLEMENTATION_NOTES.md`](IMPLEMENTATION_NOTES.md) |
| 7 SQL business queries | [`BUSINESS_QUERIES.md`](BUSINESS_QUERIES.md), [`sql/`](sql/) |
| 8 Java JDBC data-access layer | [`java/README.md`](java/README.md) (setup, run, design, evidence) |
| Design rationale | [`DESIGN_RATIONALE.md`](DESIGN_RATIONALE.md) (key decisions, capacity, 3NF, virtual classes, member notes) |
| 9 Verification and testing | [`VERIFICATION_REPORT.md`](VERIFICATION_REPORT.md) (traceability matrix, evidence, defects found and fixed) |
| Improvement beyond the brief | [Attendance tracking](#improvement-beyond-the-brief-attendance-tracking) (below), [`MODEL.md` §16](MODEL.md), [`db/schema/20_attendance.sql`](db/schema/20_attendance.sql) |

## Improvement beyond the brief: attendance tracking

**The problem it solves.** The owner wants to know which members have *quietly stopped coming*. The brief's data can only answer that
from **bookings** – but a booking is not a visit. A member who books every week and never turns up looks perfectly healthy on a
bookings-only report, and the studio never notices them drifting away. Worse, every no-show in a **full** class holds a place that another
member was turned away from – the exact situation the capacity rule exists to protect.

**What it adds.** Staff check members in at the door (or the trainer does, for a virtual class); after the class has started the trainer
closes the register. From then on, a member with a booking but no check-in is a **no-show**. Two reports answer the owner's questions
directly:

- `attendance_by_member(from, to)` – for every active member, even those with no bookings: classes recorded, attended, no-shows, no-show
  rate, last attended, and a follow-up flag (*booked but never came*, *frequent no-shows*).
- `attendance_by_class(from, to)` – for every class: booked, attended, no-shows, and **places lost to no-shows in full classes**.

Run them with `sql/attendance_report.sql` (default: the last 30 days).

**Why a separate table and not a new booking status.** The capacity rule counts bookings whose status is *booked*. If checking in changed
the status to *attended*, the member's place would stop counting – and a full class could then be booked past capacity, the one thing the
owner said must never happen. So `ATTENDANCE` is its own table (at most one check-in per booking), bookings and the capacity rule are
untouched, and a checked-in member keeps their place.

**Why a missing check-in only counts once the register is closed.** The studio's history has no attendance at all. If "no check-in" alone
meant "no-show", every one of the 93 migrated bookings – and every class where staff forgot to take attendance – would wrongly mark members
as no-shows. A class only produces no-shows after its register is closed; everything else is reported as *not recorded*. No-show is
calculated, never stored, so it can never disagree with the facts.

**Rules the database enforces** (like every other rule here, so no client can bypass them): check-in from 30 minutes before the start to the
end of class, only for an active booking; none after the register is closed; check-in times are set by the database; a check-in is never
edited or deleted – an owner or manager voids a mistake with a reason, and the history stays; every check-in, void and closing names an
active staff member and is audited.

**Trade-off.** Attendance history starts on the day this goes live: all earlier classes stay *not recorded*, and the reports only become
meaningful as registers are closed. In return, nobody is ever labelled a no-show without evidence.

**Evidence.** 49 database tests (every refusal with a control; each rule switched off once to prove a test catches it), a rehearsed change
script for the existing database (`db/dev_changes/004_attendance_tracking.sql`), and a full regression – see `VERIFICATION_REPORT.md` §11A.

