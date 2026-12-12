# Design rationale – Akoma Fitness Studio database

The owner needs four things: answers to her questions (how full classes were, busiest trainers, who stopped coming, what a member was
on at any date), a class that **can never** be booked past capacity, history that is **never lost**, and to know **who changed a price or a
booking, and when**. Every decision below is judged against those four. Detail and evidence: [`MODEL.md`](MODEL.md) (model, ambiguity log),
[`IMPLEMENTATION_NOTES.md`](IMPLEMENTATION_NOTES.md) (schema), [`VERIFICATION_REPORT.md`](VERIFICATION_REPORT.md) (tests).

## 1. Key modelling decisions

| Decision | Why | Rejected alternative |
|---|---|---|
| **Booking is an event with its own identity** (member + session + who booked + when + status), not a member–session link table | A member may cancel and book the same class again; a dispute needs who booked and when | Composite key (member, session) – cannot hold a rebooking |
| **Plan history as membership periods** `[start, end)` per member | "Which plan was she on on 14 February?" is a lookup, and a plan change never overwrites the old plan (the spreadsheet's core failure) | A "current plan" column – loses history |
| **Prices as dated rows**, never edited, no back-dating | The price on any past date stays answerable; a changed price is a new row with who and when | Updating the price in place |
| **Capacity stored per session** (the class type only holds a default) | A virtual Yoga class can have a different capacity from an in-person one | Capacity on the class type only |
| **Trainer is a specialisation of Staff** | One person can be desk staff and a trainer; "led by a trainer" becomes a foreign key | A free-text trainer name (the spreadsheet) |
| **Nothing is deleted**: bookings and sessions are cancelled, members anonymised, periods closed | History is never lost; a dispute can always be reconstructed | Deleting rows, or soft-delete flags without rules |
| **Every change has an identifiable actor** (the row's "by" column or the transaction actor) and an audit row; the database stamps booking and cancellation times | "Who changed it and when" without trusting the client. Phase 9 closed the last gaps: no change can be credited to the system identity or a former employee, and a cancellation cannot be back-dated | Free-text "changed by"; application-only logging |
| **Rules live in the database** (constraints and triggers), not only in Java | No client – the Java app, psql, a future web page – can bypass them | Validation in the application only |
| **Surrogate keys, natural keys kept as UNIQUE** | E-mails change and have case variants; two sessions can start at the same moment once virtual classes run | E-mail or (class, datetime) as primary key |

## 2. The rule that must never break: capacity

A CHECK constraint sees one row, but "active bookings ≤ capacity" depends on many rows. And two people booking the last place at the same
moment would each count 7 of 8 and both succeed. So the booking trigger **locks the session row, then counts**: a second request for the
same class waits, re-counts, and is refused (AK001). Lowering capacity below current bookings, reviving a cancelled booking and moving a
booking are refused as well, so there is no side door. I chose this over a stored counter (a derived value to keep in step) and over
SERIALIZABLE isolation (it depends on every connection choosing it). Evidence: real two-connection races and eight Java threads racing for
two places – never overbooked in any run.

## 3. Normalisation

The export is in 1NF and 2NF but not 3NF: `booking → member e-mail → name, phone, plan, notes` and `booking → (class, time) → trainer,
capacity` copy the same facts up to 95 times, which is why names and plans disagree between rows. The model gives every fact one home:
member facts in `MEMBER`, session facts in `CLASS_SESSION`, prices in `PLAN_PRICE`. Anything derivable is **not stored**: current plan,
plan at booking, places left, a booking's trainer, and the new no-show outcome.

**Deliberate exceptions, each with a reason:**

- **Booking status alongside `cancelled_at`.** This is controlled redundancy, tied by a CHECK so the two can never disagree. It keeps
  queries simple.
- **Audit old/new values as JSON.** This is a technical record that no business question queries.
- **Who/when both on the row and in the audit log.** These serve two purposes: business history and accountability.

## 4. Virtual classes without a rebuild

A virtual class is still a class session: same type, trainer, time, capacity, bookings and rules. So it is the **same table** with a
`delivery_mode` (in person / virtual) and optional `join_details`, and a CHECK requires join details exactly when the class is virtual.
Adding virtual classes therefore added two columns and no new table, relationship or query change: BQ1–BQ5 and the capacity rule work
unchanged, and the trainer no-overlap rule applies across both modes. I rejected separate virtual and in-person tables (bookings would point
to two places and every report would become a union). Rooms follow the same path later: a `ROOM` table and an optional room link, required
when in person.

## 5. Where the free-form notes live: in PostgreSQL, isolated

The notes are a handful of short sentences about one member each – some are health information. A document store's strength (flexible,
nested, high-volume documents) is not needed here, and it would cost: no foreign key to the member, no single transaction when a member is
anonymised and their notes removed, and a second system to secure, back up and connect from Java – a second place for health data to leak.
So notes stay **relational but isolated**:

- **Separate schema and role:** they are in their own schema, which the application login cannot read.
- **Category is required:** each note is classed as health, preference or goal.
- **Append-only:** a correction is a new note that supersedes the old one.
- **Never in the audit log:** the log records who wrote a note, never what it says.

I would revisit this if notes became rich documents, attachments or large volumes.

## 6. Improvement beyond the brief

Attendance tracking: check-ins, a register the trainer closes, a derived no-show outcome, and two reports. It turns "stopped *booking*"
into "stopped *coming*" without touching bookings or the capacity rule. See the README section and `MODEL.md` §16.

## 7. What testing changed

Independent verification (Phase 9) found five real defects, all fixed in the database and retested. The most serious: a back-dated
cancellation could cancel a booking after the class had started. The others: an inactive trainer could be scheduled; the app could credit
changes to the "Legacy import" identity or a former employee; the stopped-coming report mislabelled members with a future booking; the setup
template was missing three settings. The status of every requirement, with evidence, is in `VERIFICATION_REPORT.md`.
