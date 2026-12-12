# Java JDBC data-access layer – architecture

This document explains **how and why** the Java layer is built the way it is. To set it up, run it, and see the saved evidence, use
[`java/README.md`](../java/README.md). The test results are in [`VERIFICATION_REPORT.md`](process/VERIFICATION_REPORT.md) §8–§9.

**Scope.** The brief asks for full create, read, update and delete for **two entities**, using parameterised queries only, handling
resources safely, with a runnable demo. The layer covers **`Member`** and **`ClassSession`**. It is plain Java 21 with the PostgreSQL JDBC
driver, and no ORM or framework (`java/pom.xml`).

---

## 1. What JDBC does

JDBC is Java's standard database API (`java.sql`). Three interfaces do almost all the work:

| Interface | What it represents | Used here for |
|---|---|---|
| `Connection` | One session with the database, and its current transaction | Opened, committed or rolled back, and closed by `TransactionRunner` |
| `PreparedStatement` | An SQL statement with `?` placeholders, filled with typed values | Every SQL statement the DAOs run |
| `ResultSet` | A cursor over the rows a query returns | Read row by row and turned into `Member` or `ClassSession` records |

The **PostgreSQL driver** (`org.postgresql:postgresql` 42.7.15) implements these interfaces and speaks PostgreSQL's network protocol. The
project's code compiles against `java.sql` only and never imports a PostgreSQL class. That's why the driver has Maven scope `runtime`.

## 2. The flow: Java application → DAO → JDBC → PostgreSQL

```mermaid
flowchart LR
    A["DaoDemo<br/>(Java application)"] -->|"inTransaction(actor, work)"| T["TransactionRunner<br/>owns Connection + transaction"]
    T -->|"passes the Connection"| D["MemberDao / ClassSessionDao<br/>interfaces"]
    D -.implemented by.-> J["JdbcMemberDao / JdbcClassSessionDao"]
    J --> S["JdbcSupport<br/>PreparedStatement + ResultSet"]
    S -->|"JDBC (java.sql)"| P["PostgreSQL driver"]
    P -->|"SQL with bound ? values"| DB[("PostgreSQL: akoma<br/>constraints, triggers, audit")]
    DB -->|"rows / SQLSTATE"| P
    S -->|"SQLException"| E["SqlErrorTranslator<br/>→ Constraint / BusinessRule / DataAccess exception"]
```

The same flow as text, for one call such as "create a member":

```
DaoDemo
  └─ tx.inTransaction(actorStaffId, conn -> new JdbcMemberDao(conn).create(member))
       TransactionRunner: open Connection → autocommit OFF → SELECT akoma.set_actor_staff(?)
         JdbcMemberDao.create(): binds name, e-mail and phone to INSERT … VALUES (?, ?, ?) RETURNING …
           JdbcSupport.queryOne(): prepareStatement → bind → executeQuery → map one row
             PostgreSQL: CHECK / UNIQUE / triggers run → row inserted → audit row written
           ResultSet row → Member record (with the generated id and created_at)
       TransactionRunner: COMMIT → close the Connection → return the Member
```

If anything fails on the way, `TransactionRunner` rolls back, closes the connection and throws. Nothing is half-saved.

## 3. Why the DAO pattern

A **DAO (Data Access Object)** keeps all the SQL for one table behind an interface. Callers ask for `Member` objects and never see SQL or
JDBC.

- **One place per table.** A column change touches one class.
- **Callers don't depend on JDBC.** The interfaces use only model types (`Member`, `Optional`, `List`), so a caller could be tested
  against another implementation.
- **The rules stay in the database.** The DAO only moves data. Capacity, history and the audit are enforced by PostgreSQL, so they protect
  every client equally, not just this one.

**Alternative considered.** An ORM such as Hibernate or JPA would hide the SQL. But the brief asks for JDBC with parameterised queries,
and this schema relies on database rules that an ORM would only get in the way of.

**Package structure** (dependencies point one way):

```
com.akoma.fitness
├── model/       Member, ClassSession (records) + MemberStatus, DeliveryMode, SessionStatus (enums)   ← depends on nothing
├── dao/         MemberDao, ClassSessionDao (interfaces – no java.sql types)                          ← model
│   └── jdbc/    JdbcMemberDao, JdbcClassSessionDao, JdbcSupport, SqlErrorTranslator                   ← dao, model, java.sql
├── db/          TransactionRunner (Connection + transaction + actor)
├── config/      EnvSettings, DatabaseConfig, ConnectionFactory
├── exception/   DataAccessException ← ConstraintViolationException, BusinessRuleException
└── demo/        DaoDemo, ConnectionCheck (main classes)
```

## 4. Responsibilities

### 4.1 Model classes (`model/`)

`Member` and `ClassSession` are Java **records**, which are immutable. Each one mirrors one table row exactly:

| Rule | Example |
|---|---|
| Foreign keys stay ids, with no object graph | `ClassSession.trainerId()` is a `long`, not a `Trainer` object |
| A value the database generates is `null` until saved | `Member.id()` and `createdAt()` are `null` on a new member |
| Columns limited by a CHECK become enums with an explicit database value | `DeliveryMode.VIRTUAL.dbValue()` = `"virtual"`; `MemberStatus.fromDb("anonymised")` |
| The constructor checks only what would make the object meaningless | A missing name or status is refused (`Objects.requireNonNull`) |
| Business rules are **not** repeated in Java | E-mail format, capacity ≥ 1 and the no-overlap rule live in the database only, so there is one source of truth |
| Small helpers produce correct new values | `Member.newMember(...)`, `withContactDetails(...)` and `ClassSession.withDelivery(...)`. The e-mail is normalised (`strip().toLowerCase(Locale.ROOT)`) to match the schema's CHECK |

### 4.2 DAO interfaces (`dao/`)

The interfaces say **what** can be done, in business terms, with no JDBC types:

| `MemberDao` | `ClassSessionDao` |
|---|---|
| `Member create(Member)` | `ClassSession create(ClassSession)` |
| `Optional<Member> findById(long)` | `Optional<ClassSession> findById(long)` |
| `Optional<Member> findByEmail(String)` | `List<ClassSession> findStartingBetween(OffsetDateTime from, OffsetDateTime to)` |
| `List<Member> findAll()` | – |
| `boolean update(Member)`: name, e-mail, phone | `boolean update(ClassSession)`: trainer, times, capacity, delivery mode, join details |
| `boolean anonymise(long)`: the "delete" | `boolean delete(long sessionId)`: real DELETE of a session created by mistake |
| – | `boolean cancel(long sessionId, long cancelledByStaffId)`: the "delete" of a session that is history |

**Conventions**
- A missing record is **not an error**. A find returns `Optional.empty()`, and `update`, `anonymise`, `cancel` and `delete` return `false`.
- Misuse fails **before** any SQL runs. Creating an object that already has an id, or updating one that has none, throws
  `IllegalArgumentException`.

### 4.3 DAO implementations (`dao/jdbc/`)

| Class | Responsibility |
|---|---|
| `JdbcMemberDao`, `JdbcClassSessionDao` | Hold the SQL as `private static final` constants. Bind each method's values to the `?` placeholders. Map one row to one record (`mapRow`). They **borrow** a `Connection` and never open, commit or close it |
| `JdbcSupport` | Three helpers: `queryOne`, `queryList` and `update`. Each creates the `PreparedStatement` and `ResultSet` and closes them in try-with-resources, so this code is written once. `queryOne` also refuses a query that returns more than one row |
| `SqlErrorTranslator` | Turns an `SQLException` into this project's exceptions, based on the **SQLSTATE**, never the message text (§8) |

### 4.4 Transaction runner (`db/TransactionRunner`)

`TransactionRunner` owns the connection and the transaction. It exists because of an audit rule in the database: **every change must
name an actor** (`akoma.set_actor_staff(?)`, AK008), and that setting lasts only until the end of the transaction. With JDBC's default,
autocommit on, every statement is its own transaction, so the actor would be gone before the INSERT and the database would refuse it.

```java
public <T> T inTransaction(long actorStaffId, Work<T> work) {
    try (Connection connection = connections.open()) {          // closed whatever happens
        connection.setAutoCommit(false);
        try {
            setActor(connection, actorStaffId);                   // SELECT akoma.set_actor_staff(?)
            T result = work.run(connection);
            connection.commit();                                  // only reached if nothing failed
            return result;
        } catch (SQLException e) {
            rollbackAfter(connection, e);
            throw SqlErrorTranslator.translate("transaction", e);
        } catch (RuntimeException | Error e) {
            rollbackAfter(connection, e);
            throw e;
        }
    } catch (SQLException e) {
        throw SqlErrorTranslator.translate("database connection", e);
    }
}
```

What this guarantees:
- A unit of work is **all or nothing**.
- The actor can never leak into another transaction.
- If the rollback itself fails, the **original** error is kept, and the rollback failure is attached to it as a suppressed exception.

The isolation level is left at PostgreSQL's default, **READ COMMITTED**. That is one of the two levels the capacity rule accepts
(`DESIGN_RATIONALE.md` §7.4).

## 5. How database connections are configured

| Class | Responsibility |
|---|---|
| `EnvSettings` | Reads `KEY=VALUE` lines from `java/.env`. A real **environment variable with the same name wins**, so a server can be configured without a file. `require(key)` fails with a message that names the missing key, never its value |
| `DatabaseConfig` | A record holding `url`, `user` and `password` (`AKOMA_DB_URL`, `AKOMA_DB_USER`, `AKOMA_DB_PASSWORD`). It refuses a URL that does not start with `jdbc:postgresql://`. `toString()` is overridden so the password prints as `****` |
| `ConnectionFactory` | The **only** class that calls `DriverManager.getConnection`. It sets `ApplicationName=akoma-dal` (visible to a database administrator in `pg_stat_activity`) and `connectTimeout=10` (fail within 10 s, not hang). A connection pool would replace this one class and nothing else |

**Least privilege.** The application logs in as `akoma_java`, which holds `akoma_app_role`:
- It can SELECT, INSERT and UPDATE, except on `staff` and `trainer`, which it can only read (D-03).
- Its **only DELETE** is on `class_session`, and a trigger allows that only for a session created by mistake (D-01).
- It cannot write to the audit log.
- It cannot read member notes.

It never logs in as `postgres`. `.env` is ignored by git, and only `.env.example`, with a placeholder password, is committed.

## 6. How PreparedStatement is used: parameterised SQL only

Every SQL statement is a fixed constant with `?` placeholders, and every value is bound with a typed setter:

```java
private static final String UPDATE_CONTACT_DETAILS =
        "UPDATE akoma.member SET full_name = ?, email = ?, phone = ? WHERE member_id = ?";

jdbc.update("update member " + member.id(), UPDATE_CONTACT_DETAILS, statement -> {
    statement.setString(1, member.fullName());
    statement.setString(2, member.email());
    statement.setString(3, member.phone());
    statement.setLong(4, member.id());
});
```

- **Values never become SQL.** The driver sends the statement and the values separately, so an input such as `x' OR '1'='1` is just a
  strange e-mail address. It finds nothing (test M07).
- **The only text joined into SQL is another constant:** the column list (`COLUMNS`). The `"update member " + id` above is the
  *description used in error messages*, not SQL.
- **There is no `Statement` / `createStatement` anywhere.** A Phase 9 source scan (J-P01) checked every Java file. A negative control
  (J-P01b) proves the scanner does catch unsafe code: it reported all four deliberately unsafe snippets.
- **Typed setters:** `setLong`, `setInt`, `setString`, and `setObject(OffsetDateTime)` for `timestamptz`. `null` is sent as SQL NULL.

`DaoDemo.printAuditTrail` builds its query in a local variable rather than a constant. The SQL is still a fixed literal with `?`
placeholders, so it is safe. This was noted in Phase 9 as a documentation point (OBS-18).

## 7. How ResultSet rows become Java objects

Each DAO has one `mapRow(ResultSet)` method. Every query selects the same column list, so one mapper fits them all:

```java
private static ClassSession mapRow(ResultSet row) throws SQLException {
    return new ClassSession(
            row.getLong("session_id"),
            ...
            DeliveryMode.fromDb(row.getString("delivery_mode")),
            row.getString("join_details"),                          // NULL -> null
            SessionStatus.fromDb(row.getString("status")),
            row.getObject("cancelled_at", OffsetDateTime.class),
            row.getObject("cancelled_by_staff_id", Long.class),     // NULL -> null (getLong would give 0)
            row.getLong("created_by_staff_id"),
            row.getObject("created_at", OffsetDateTime.class));
}
```

| PostgreSQL type | Java type | Why |
|---|---|---|
| `bigint` NOT NULL | `long` | |
| `bigint` that may be NULL, or not yet generated | `Long` via `getObject(…, Long.class)` | `getLong` returns **0** for NULL, which would look like a real id |
| `integer` | `int` | |
| `text` limited by a CHECK | enum, via `fromDb` | An unknown value fails loudly instead of being passed on |
| `text` | `String` (may be `null`) | |
| `timestamptz` | `OffsetDateTime` via `getObject(…, OffsetDateTime.class)` | An exact instant, whatever the JVM's time zone |

- **Columns are read by name, not position**, so a reordered SELECT cannot mix up the values.
- **Mapping only converts.** It never calls `next()`; `JdbcSupport` moves the cursor.
- **Time zones.** The driver sets the session time zone from the JVM, but because values travel as absolute instants, the results do not
  depend on it. Phase 9 test J-E03 wrote a value under a JVM at UTC+14 and read it back under UTC−8: the same instant.

## 8. Error handling

`SqlErrorTranslator` is the one place that interprets database errors:

| SQLSTATE | Java exception | Meaning for the caller |
|---|---|---|
| `23xxx`: `23505` unique, `23514` check, `23503` foreign key, `23P01` overlap | `ConstraintViolationException` | The data is invalid, so retrying will fail again |
| `AKxxx`: the studio's rules, from the triggers (`AK001`–`AK014`, see `db/README.md` §4; any `AK` code is mapped, so new codes need no Java change) | `BusinessRuleException` | A business rule refused the change, e.g. `AK001` class full, `AK006` member already anonymised |
| anything else, e.g. `42501` permission denied, `08xxx` connection | `DataAccessException` | A database or configuration failure |

All three exceptions are unchecked. Each keeps the SQLSTATE (`sqlState()`) and the original `SQLException` as its cause, so nothing is
swallowed (J-E01).

## 9. How CRUD is performed

| Operation | `Member` | `ClassSession` |
|---|---|---|
| **Create** | `INSERT … (full_name, email, phone) VALUES (?, ?, ?) RETURNING …`. Status (`active`) and `created_at` come from the database defaults | `INSERT … (8 columns) VALUES (?, …) RETURNING …`. Status, cancellation columns and `created_at` come from the database |
| **Read** | `findById`, `findByEmail` (the input is normalised first), `findAll` (ordered by id) | `findById`, `findStartingBetween(from, to)` (half-open window, ordered by start time) |
| **Update** | Name, e-mail, phone only. Status and `created_at` are never changed here | Trainer, times, capacity, delivery mode, join details. Type, status and creation columns are never changed here |
| **Delete** | `anonymise(id)`: name becomes "Anonymised member", e-mail and phone become NULL, status `anonymised`. Final (AK006) | `delete(id)`: `DELETE FROM akoma.class_session WHERE session_id = ?`, for a session created by mistake (scheduled, not started, never booked). Audited with the old row |
| **Delete of history** | (a member is always history) | `cancel(id, staffId)`: status `cancelled`, `cancelled_at = now()` (the database clock), canceller recorded. Final (AK003). Bookings are kept |

**When delete is a SQL `DELETE`, and when it is not.** The owner's rule is that history is never lost, so the question is whether the
row is history yet:
- A **session created by mistake** (still scheduled, not started, never booked) is not history. `delete()` removes it with a real SQL
  `DELETE`, and the audit trigger records who removed it and what it held (S23–S25). This is the application role's only DELETE
  privilege.
- A session that was **booked, has started or was cancelled** is history: Q1 reports it (Q2 too, once it has gone ahead) and disputes need it. The trigger
  `trg_class_session_delete_rules` refuses `delete()` with AK009 (S26, S27), and `cancel()` is the operation to use.
- A **member** is always history (their bookings point at them). "Delete" means removing their personal data with `anonymise()`,
  while their bookings and plan history stay as evidence (AMB-26). A real `DELETE FROM member` through the application login is
  refused with `42501` (J-D02).

**Every CRUD call runs in a `TransactionRunner` transaction**, so every change is audited with its actor. For example, from `DaoDemo`:

```java
Member created = tx.inTransaction(actorStaffId,
        c -> new JdbcMemberDao(c).create(Member.newMember("DEMO …", "  Demo.…@AKOMA.test ", "0244000000")));
boolean anonymised = tx.inTransaction(actorStaffId, c -> new JdbcMemberDao(c).anonymise(created.id()));
```

## 10. How try-with-resources manages resources

| Resource | Opened and closed by | Never touched by |
|---|---|---|
| `Connection` and its transaction | `TransactionRunner` (`try (Connection connection = connections.open())`) | DAOs, which only borrow it |
| `PreparedStatement`, `ResultSet` | `JdbcSupport` (nested try-with-resources) | Callers |

try-with-resources closes each resource **on every path**, including when an exception is thrown, and in reverse order: the `ResultSet`,
then the `PreparedStatement`, then the `Connection`. Both mistakes are therefore impossible:
- **Closing too early.** If a DAO closed the connection, the next call in the same transaction would fail and the actor would be lost.
- **Closing too late.** A leaked connection keeps a server process alive and can hold row locks. Here, it could hold the lock on a class
  session and block bookings for that class.

**Evidence.** Phase 8 tests T03–T05. Phase 9 `ResourceManagementTest`, 12 tests, checked after each scenario that no extra connection was
open and no lock was held (R-X01/02). A mutation check, run on a scratch copy only, confirmed these tests fail if a close is removed
(`process/VERIFICATION_REPORT.md` §8A).

## 11. Test evidence

| Suite | Tests | Latest result |
|---|---|---|
| `JdbcMemberDaoIntegrationTest` (Phase 8, + M18–M21 for `delete`, M22 for the test helper) | 24 | PASS |
| `JdbcClassSessionDaoIntegrationTest` (Phase 8, + S23–S27 for `delete`) | 27 | PASS |
| `TransactionRunnerIntegrationTest` (Phase 8) | 7 | PASS |
| `JdbcVerificationTest` (Phase 9: CRUD committed and read on a second connection, mapping, errors, secrets, parameterised scan) | 24 | PASS |
| `ResourceManagementTest` (Phase 9, + R-D04 for the lock timeout) | 12 | PASS |
| `SystemIntegrationTest` (Phase 9: capacity race with 8 threads, rules from Java, virtual session) | 6 | PASS |
| **Total** | **100** | **100 / 100 PASS** on a fresh build, locally on PostgreSQL 18.7 on 2026-12-12 (log not saved). The last saved log, `db/tests/results/system_activity6_2026-12-12_0712.txt`, shows 94 / 94: it predates M18–M22 and R-D04 |

`java/evidence/test_run.txt` and `java/evidence/demo_run.txt` are unchanged extracts of that log: the 94-test run and a complete demo
run, including the real DELETE of a session created by mistake (S9–S12).

## 12. Limitations

| # | Limitation | Consequence or next step |
|---|---|---|
| L1 | Only two entities: `Member` and `ClassSession` | Bookings, plan changes, prices and attendance are used through SQL. A `BookingDao` would be the natural next DAO |
| L2 | **The acting staff member can be given twice.** `ClassSessionDao.cancel(sessionId, cancelledByStaffId)` takes a canceller separately from the transaction actor, and nothing requires them to match | The database refuses the system identity and inactive staff (DEF-02). Naming another **active** staff member is allowed by design (OBS-15). Taking the canceller from the transaction actor would remove the duplication |
| L3 | No retry after a SERIALIZABLE `40001` (the caller contract is in the `TransactionRunner` Javadoc) | Not needed at READ COMMITTED, which the layer uses. Since 2026-12-12 `ConnectionFactory` sets `lock_timeout` 5 s and `statement_timeout` 30 s, so a held session lock blocks a Java caller for at most 5 s (55P03) |
| L4 | One new connection per transaction (no pool) | Fine for a demo. `ConnectionFactory` is the single place to add a pool |
| L5 | `findAll()` has no paging | Fine at studio size. Add `LIMIT`/`OFFSET` if the number of members grows |
| L6 | `Member.toString()` prints the e-mail and phone | Acceptable for fake demo data. A real application should mask them. The audit log already leaves them out |
| L7 | `anonymise()` does not touch the member's notes itself | The Java login has no access to notes, by least privilege. Since 2026-12-12 the database deletes them in the same transaction when the member becomes anonymised (trigger `trg_member_anonymise_erases_notes`, `DESIGN_RATIONALE.md` §9.4) |
| L8 | The tests need a live, seeded database and the ids in `.env` | Deliberate: they exercise the real triggers and constraints. Testcontainers would remove the dependency at the cost of a framework |
| L9 | The Java side was run only with the JVM in UTC±0 | The queries were shown to give the same results in any time zone, and J-E03 proves timestamps keep the same instant |
