# Akoma Fitness Studio – Java JDBC Data-Access Layer (Phase 8)

A small, plain-Java data-access layer over the Phase 6 PostgreSQL schema
([`../db/README.md`](../db/README.md)): full create / read / update / delete for **two entities**,
`Member` and `ClassSession`, using **JDBC only** (no ORM, no framework), **parameterised SQL only**,
safe resource handling, 48 integration tests and a runnable demo.

| Deliverable | Where |
|---|---|
| Java project source | [`src/main/java/com/akoma/fitness/`](src/main/java/com/akoma/fitness/) |
| Two model classes | [`model/Member.java`](src/main/java/com/akoma/fitness/model/Member.java), [`model/ClassSession.java`](src/main/java/com/akoma/fitness/model/ClassSession.java) (+ 3 enums) |
| Two DAO interfaces | [`dao/MemberDao.java`](src/main/java/com/akoma/fitness/dao/MemberDao.java), [`dao/ClassSessionDao.java`](src/main/java/com/akoma/fitness/dao/ClassSessionDao.java) |
| Two DAO implementations | [`dao/jdbc/JdbcMemberDao.java`](src/main/java/com/akoma/fitness/dao/jdbc/JdbcMemberDao.java), [`dao/jdbc/JdbcClassSessionDao.java`](src/main/java/com/akoma/fitness/dao/jdbc/JdbcClassSessionDao.java) |
| Connection configuration | [`config/`](src/main/java/com/akoma/fitness/config/), [`.env.example`](.env.example) |
| PostgreSQL JDBC dependency | [`pom.xml`](pom.xml) – `org.postgresql:postgresql:42.7.15` |
| Runnable plain-Java demo | [`demo/DaoDemo.java`](src/main/java/com/akoma/fitness/demo/DaoDemo.java) |
| Test evidence | [`evidence/`](evidence/) – section 6 |
| Setup and execution | sections 1–3 |
| JDBC and DAO design explanation | section 5 |

---

## 1. Requirements

- Java **21 or later** (built and run on OpenJDK 25; compiled with `--release 21`).
- Maven 3.9+ (used: 3.10.1). Dependencies download from Maven Central on first build.
- The `akoma` database built and seeded as in [`../db/README.md`](../db/README.md), PostgreSQL 13+ (used: 18.7).
- **Run every command from this `java/` folder** – the settings file is read from the working directory.

## 2. One-time setup

**2.1 Create the least-privilege login** (the scripts create the role `akoma_app_role`, but no login or
password, so no secret is ever in the repository). As `postgres`:

```sql
CREATE ROLE akoma_java LOGIN;          -- if it already exists: ALTER ROLE akoma_java LOGIN;
\password akoma_java                   -- type the password; psql sends only a hash
GRANT akoma_app_role TO akoma_java;    -- SELECT/INSERT/UPDATE, no DELETE, no member notes
```

**2.2 Create your local settings file** – `.env` is git-ignored; only `.env.example` is committed.

```powershell
Copy-Item .env.example .env
notepad .env                    # set AKOMA_DB_PASSWORD; check the ids match your database
git check-ignore -v .env        # must print the matching .gitignore rule
```

| Key | Meaning |
|---|---|
| `AKOMA_DB_URL` | `jdbc:postgresql://<host>:<port>/<database>` – e.g. `jdbc:postgresql://localhost:5432/akoma` |
| `AKOMA_DB_USER` / `AKOMA_DB_PASSWORD` | the `akoma_java` login – never `postgres` |
| `AKOMA_DEMO_ACTOR_STAFF_ID` | existing active staff row acting in the demo/tests (audit actor), e.g. front desk |
| `AKOMA_DEMO_TRAINER_ID` | existing active trainer for demo/test sessions |
| `AKOMA_DEMO_CLASS_TYPE_ID` | the `TEST FIXTURE - empty session` class type, so test sessions are never mistaken for real classes |

Ids are configured, not hard-coded: identity values differ per database build (sequences never roll back).
Find them with `SELECT staff_id, full_name, role FROM akoma.staff;`, `SELECT trainer_id FROM akoma.trainer WHERE is_active;`
and `SELECT class_type_id, name FROM akoma.class_type;`.

**Precedence:** a real environment variable with the same name **wins over** `.env`
(so a server can use environment variables and the code does not change).
`$env:NAME = "..."` lasts for the current PowerShell window; remove it with `Remove-Item Env:NAME`.

## 3. Run

```powershell
mvn -q compile exec:java -Dexec.mainClass=com.akoma.fitness.demo.ConnectionCheck   # 1. can Java connect?
mvn test                                                                           # 2. 48 integration tests
mvn -q compile exec:java                                                           # 3. the CRUD demo
```

1. **ConnectionCheck** (read-only) prints the driver version, the login, `In akoma_app_role: true`,
   `Can DELETE member: false` and ends with `RESULT: CONNECTION OK`.
2. **Tests** run against the real database. Each test runs in its own transaction that is **always rolled back**,
   so tests leave no rows behind (identity numbers are still consumed).
3. **DaoDemo** runs full CRUD for one member and one session, each step a **committed** transaction, then prints
   the audit trail. It ends with `RESULT: DEMO COMPLETED - all checks passed`; any failed check exits with code 1.

**What a demo run leaves in the database (permanently, by design – history is never deleted):** one member,
already anonymised (no name, email or phone); one session a year ahead on the TEST FIXTURE class type, already
cancelled; their audit rows. No seeded business row is changed.

To save evidence as UTF-8 (PowerShell 5.1 `>` and `Tee-Object` write UTF-16, which GitHub shows as binary):

```powershell
mvn -q compile exec:java 2>&1 | Out-File -Encoding utf8 evidence\demo_run.txt
mvn test 2>&1 | Out-File -Encoding utf8 evidence\test_run.txt
psql -U akoma_java -d akoma -f evidence\verify_db_state.sql -o evidence\db_state.txt
```

## 4. Structure

```
src/main/java/com/akoma/fitness/
├── config/     EnvSettings (env var > .env), DatabaseConfig (password masked), ConnectionFactory (only DriverManager user)
├── db/         TransactionRunner – owns Connection + transaction + actor; commit / rollback / close
├── model/      Member, ClassSession (records), MemberStatus, DeliveryMode, SessionStatus (enums)
├── dao/        MemberDao, ClassSessionDao (interfaces – no java.sql types)
│   └── jdbc/   JdbcMemberDao, JdbcClassSessionDao, JdbcSupport (statements/results), SqlErrorTranslator
├── exception/  DataAccessException ← ConstraintViolationException (23xxx), BusinessRuleException (AKxxx)
└── demo/       DaoDemo (main), ConnectionCheck (main)
src/test/java/  JdbcMemberDaoIntegrationTest (19), JdbcClassSessionDaoIntegrationTest (22),
                TransactionRunnerIntegrationTest (7), DatabaseTestSupport (rollback-only base)
```

Dependencies point one way: `demo → db, dao (interfaces) → model`; `dao.jdbc` implements `dao`.
`model` depends on nothing; the interfaces and models never import JDBC.

## 5. Design explanation

### 5.1 JDBC and the DAO pattern

**JDBC** is Java's standard database API (`java.sql`): `Connection` (one session with the database and its
transaction), `PreparedStatement` (SQL with `?` placeholders filled with typed values), `ResultSet` (a cursor
over returned rows). The **PostgreSQL driver** implements those interfaces and speaks PostgreSQL's network
protocol; our code compiles against `java.sql` only – the driver has Maven scope `runtime`.

A **DAO (Data Access Object)** keeps all SQL for one table behind an interface. Callers ask for `Member`
objects; they never see SQL or JDBC. SQL therefore lives in one class per table, callers can be tested
against another implementation, and a column change touches one file.

### 5.2 Why Member and ClassSession

They show both sides of the model: `member` is an **independent** entity (no outgoing FKs) and
`class_session` a **dependent** one with four many-to-one FKs; `booking` is the many-to-many event between them.
Both have genuine updates and a meaningful "delete". `booking` was rejected: by the Phase 6 design it is an
immutable event whose only change is booked → cancelled, so update and delete would be the same method, and its
capacity rule is already proven in the database (Phase 6 concurrency race).

### 5.3 What "delete" means

The schema never deletes history: `akoma_app_role` has **no DELETE privilege** and triggers refuse deletes
(AK009). So the DAOs name the operation for what it does:

| Entity | "Delete" | Effect | Why |
|---|---|---|---|
| Member | `anonymise(id)` | name → "Anonymised member", email and phone → NULL, status → anonymised; final (AK006) | AMB-26: personal data removed, bookings and plan history kept as evidence |
| ClassSession | `cancel(id, staffId)` | status → cancelled, `cancelled_at = now()` (database clock), canceller recorded; final (AK003); bookings unchanged | SCH-05: sessions are history; "cancelled by the studio" is derived from the status |

Known gap, by least privilege: AMB-26 also removes the member's notes, but the Java login has no access to
`akoma_private.member_note`; full erasure including notes is an `akoma_notes_role` action.

### 5.4 Transactions and the audit actor

Every change must name an actor (`akoma.set_actor_staff(?)`, AUD-08), and that setting lasts only until the
transaction ends. With JDBC's default **autocommit on**, it would end immediately and the next INSERT would be
refused (AK008). `TransactionRunner.inTransaction(actor, work)` therefore:

```
open Connection → autocommit OFF → set_actor_staff(?) → work(connection) → COMMIT
                                                     └─ any exception → ROLLBACK, rethrow the same exception
                                         Connection closed on every path (try-with-resources)
```

A unit of work is all-or-nothing (test T05), the actor can never leak to another transaction, and the
audit log records who changed what and when (demo audit trail).

### 5.5 Resource ownership

| Resource | Created and closed by | Never touched by |
|---|---|---|
| `Connection`, transaction | `TransactionRunner` (open, commit/rollback, close) | DAOs – they only borrow it |
| `PreparedStatement`, `ResultSet` | `JdbcSupport`, in try-with-resources | callers |

Closing too early (a DAO closing the connection) would break the next call in the same unit of work and lose
the actor; closing too late leaks a server process and holds row locks. try-with-resources closes on every path,
including exceptions (tests T03, T04).

### 5.6 Parameterised SQL only

All SQL is a `static final` constant with `?` placeholders; every value is bound with `setLong`, `setString`,
`setInt` or `setObject(OffsetDateTime)`. The only text joined into SQL is the constant column list.
There is no `Statement`/`createStatement` anywhere (scanned). Test M07 sends `x' OR '1'='1` as an email and
finds nothing. The driver's 2026 injection CVEs (CVE-2026-134841/134842) need simple query mode or JDBC escape
syntax – neither is used – and the driver is upgraded to 42.7.15 anyway.

### 5.7 Error handling

`SqlErrorTranslator` maps the **SQLSTATE** (never the message text) in one place:

| SQLSTATE | Exception | Meaning for the caller |
|---|---|---|
| `23505` unique, `23514` check, `23503` FK, `23P01` overlap | `ConstraintViolationException` | invalid data – retrying will fail again |
| `AK001`–`AK009` (schema triggers, see `../db/README.md` §4) | `BusinessRuleException` | the studio's rules refused it |
| anything else | `DataAccessException` | database failure |

All are unchecked and keep the original `SQLException` as the cause. A missing record is **not** an error:
`findById` returns `Optional.empty()`, `update` / `anonymise` / `cancel` return `false`.

### 5.8 Mapping rows to objects

Records mirror the table row exactly (foreign keys stay ids; no object graph). Types: `bigint` → `long`/`Long`
(`Long` when nullable or not yet generated), `integer` → `int`, `text` + CHECK → enum with an explicit
`dbValue()`, `timestamptz` → `OffsetDateTime` via `getObject(…, OffsetDateTime.class)`.
`getObject("cancelled_by_staff_id", Long.class)` is used for the nullable FK because `getLong` returns `0` for NULL.
The records check only what makes an object meaningless (missing name/status); **business rules stay in the
database** so they exist in one place and the tests prove the database enforces them. Email is normalised in
Java (`strip().toLowerCase(Locale.ROOT)`) to match the schema's CHECK.

**Time zones:** the driver sets the session time zone from the JVM (`Africa/Casablanca` here, not the
database default `Africa/Accra`). The DAOs never depend on the session zone: values travel as absolute
`OffsetDateTime` instants; the demo displays them in `Africa/Accra`.

## 6. Evidence (2026-12-11, PostgreSQL 18.7, OpenJDK 25, pgJDBC 42.7.15)

| File | Shows |
|---|---|
| [`evidence/test_run.txt`](evidence/test_run.txt) | **48 tests, 0 failures, 0 errors** (19 member, 22 session, 7 transaction runner) |
| [`evidence/demo_run.txt`](evidence/demo_run.txt) | demo run `20261211-191847`: member 633 and session 2141 through create → read → update → read → delete, all checks OK, 6 audit rows by staff 65 |
| [`evidence/db_state.txt`](evidence/db_state.txt) | afterwards, read-only as `akoma_java`: 13 members / 22 sessions / 93 bookings (seed + one demo row each); **0** leftover test rows; 21 seeded sessions unchanged; no DELETE privilege |

| Required check | Proven by |
|---|---|
| Connection | `ConnectionCheck`; every test |
| Create / Read / Update / Delete | M01–M12, S01–S10; demo M1–M6, S1–S7 |
| Record does not exist | M05, M10, M12, S04, S08, S10; demo M7, S8 |
| Invalid data | M15–M18, S17–S22; demo M8 (refused, nothing saved) |
| Business rules from Java | AK003 (S12–S13), AK004 (S14), AK006 (M13–M14), AK008 (M19, T06, T07), 23P01 (S15) |
| Parameterised queries | M07; code scan |
| ResultSet mapping | M04, S03 (read back equals written, all columns) |
| Resource management | T03–T05; code scan |
| Audit "who and when" | M03, S11; demo audit trail |

## 7. Known limitations (and what we would do next)

| # | Limitation | Decision |
|---|---|---|
| L1 | ~~An **inactive trainer can be scheduled**~~ – **fixed in Phase 9 (DEF-01)** | Fixed in the schema, not in Java: `trg_class_session_trainer_available` refuses it (AK010 → `BusinessRuleException`, test J-A03), and a trainer with future scheduled sessions cannot be deactivated. See `VERIFICATION_REPORT.md` §11 |
| L2 | `ClassSession` copy methods repeat all 13 fields | Accepted for four methods; a builder if it grows |
| L3 | `Member.toString()` prints email and phone | Fine for fake demo data; mask in a real application (the audit log already strips them) |
| L4 | `MemberDao.findAll()` has no paging | Fine at studio size; add `LIMIT/OFFSET` if it grows |
| L5 | Tests need the live seeded database and the ids in `.env` | Deliberate: they test the real triggers and constraints. Testcontainers would remove the dependency at the cost of a framework |
| L6 | One new connection per transaction (no pool) | Fine for a demo; `ConnectionFactory` is the single place to add one |

## 8. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `no POM in this directory` | Run Maven from `java/`, not the repository root |
| `28P01 password authentication failed` although `.env` is right | An environment variable is overriding `.env`: check `Get-ChildItem Env:AKOMA*`; remove with `Remove-Item Env:AKOMA_DB_PASSWORD` (and `[Environment]::SetEnvironmentVariable('AKOMA_DB_PASSWORD',$null,'User')` if it was set permanently) |
| `Missing setting AKOMA_…` | Add the key to `java/.env` (see `.env.example`) |
| `08001 No suitable driver` | Run through Maven (`mvn exec:java`), not plain `java` – the driver is a Maven dependency |
| `08001` connection refused | PostgreSQL not running, or wrong host/port in `AKOMA_DB_URL` |
| `3D000` | Wrong database name at the end of `AKOMA_DB_URL` |
| `AK008` | Actor id in `.env` does not exist, is inactive, or is the system identity |
| `\password`: "Passwords didn't match" | Pasting into psql's hidden prompt on Windows can fail – type it, or set it with `ALTER ROLE` from PowerShell `Read-Host -AsSecureString` |
| Evidence file shows as binary on GitHub | It was written as UTF-16 – use `Out-File -Encoding utf8` |
