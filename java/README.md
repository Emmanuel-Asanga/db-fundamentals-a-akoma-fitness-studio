# Akoma Fitness Studio – Java JDBC Data-Access Layer (Phase 8)

A small, plain-Java data-access layer over the Phase 6 PostgreSQL schema
([`../db/README.md`](../db/README.md)): full create / read / update / delete for **two entities**,
`Member` and `ClassSession`, using **JDBC only** (no ORM, no framework), **parameterised SQL only**,
safe resource handling, 100 integration tests (58 DAO and transaction tests, 42 added in Phase 9) and a runnable demo.
CRUD per entity, and why a session has both `delete` and `cancel`: [`../README.md`](../README.md) section 8.

| Deliverable | Where |
|---|---|
| Java project source | [`src/main/java/com/akoma/fitness/`](src/main/java/com/akoma/fitness) |
| Two model classes | [`model/Member.java`](src/main/java/com/akoma/fitness/model/Member.java), [`model/ClassSession.java`](src/main/java/com/akoma/fitness/model/ClassSession.java) (+ 3 enums) |
| Two DAO interfaces | [`dao/MemberDao.java`](src/main/java/com/akoma/fitness/dao/MemberDao.java), [`dao/ClassSessionDao.java`](src/main/java/com/akoma/fitness/dao/ClassSessionDao.java) |
| Two DAO implementations | [`dao/jdbc/JdbcMemberDao.java`](src/main/java/com/akoma/fitness/dao/jdbc/JdbcMemberDao.java), [`dao/jdbc/JdbcClassSessionDao.java`](src/main/java/com/akoma/fitness/dao/jdbc/JdbcClassSessionDao.java) |
| Connection configuration | [`config/`](src/main/java/com/akoma/fitness/config), [`.env.example`](.env.example) |
| PostgreSQL JDBC dependency | [`pom.xml`](pom.xml) – `org.postgresql:postgresql:42.7.15` |
| Runnable plain-Java demo | [`demo/DaoDemo.java`](src/main/java/com/akoma/fitness/demo/DaoDemo.java) |
| Test evidence | [`evidence/`](evidence) – section 6 |
| Setup and execution | sections 1–3 |
| JDBC and DAO design explanation | [`../docs/JDBC_ARCHITECTURE.md`](../docs/JDBC_ARCHITECTURE.md) |

---

## 1. Requirements

- Java **21 or later** (built and run on OpenJDK 25; compiled with `--release 21`).
- Maven 3.9+ (used: 3.10.1). Dependencies download from Maven Central on first build.
- The `akoma` database built and seeded as in [`../db/README.md`](../db/README.md), PostgreSQL 16 or later (used: 18.7; also 16.15).
- **Run every command from this `java/` folder** – the settings file is read from the working directory.

## 2. One-time setup

**2.1 Create the least-privilege login** (the scripts create the role `akoma_app_role`, but no login or
password, so no secret is ever in the repository). As `postgres`:

```sql
CREATE ROLE akoma_java LOGIN;          -- if it already exists: ALTER ROLE akoma_java LOGIN;
\password akoma_java                   -- type the password; psql sends only a hash
GRANT akoma_app_role TO akoma_java;    -- SELECT/INSERT/UPDATE; DELETE only for a session created by mistake; staff read-only; no member notes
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
mvn -q compile exec:java "-Dexec.mainClass=com.akoma.fitness.demo.ConnectionCheck"   # 1. can Java connect?
mvn test "-Dtest=JdbcMemberDaoIntegrationTest,JdbcClassSessionDaoIntegrationTest,TransactionRunnerIntegrationTest"   # 2. the 58 DAO and transaction tests
mvn -q compile exec:java                                                           # 3. the CRUD demo
```

1. **ConnectionCheck** (read-only) prints the driver version, the login, `In akoma_app_role: true`,
   `Can DELETE booking: false` and ends with `RESULT: CONNECTION OK`.
2. **Tests.** The 58 DAO and transaction tests run against the database in `.env`. Each runs in its own transaction that is **always rolled
   back**, so they leave no rows behind (identity numbers are still consumed).
   The 42 Phase 9 tests in `verification/` **commit rows on purpose**, and history can never be deleted, so they may only touch a
   throw-away `akoma_verify`. Plain `mvn test` includes all 100 (since 2026-12-12), and each `verification/` class first checks the
   database name (`testsupport/ThrowawayDatabase`): against `akoma_verify` all 100 run; against any other database, such as
   `akoma`, the 42 are reported **SKIPPED** with the reason and nothing is written, so plain `mvn test` is safe on `akoma`
   (`Tests run: 100, Skipped: 42`). The `-Pverification` profile, used by `..\db\tests\system\run_activity6.ps1` and CI, is
   strict: a wrong database **fails** the run instead of skipping. `run_activity6.ps1` creates `akoma_verify`, points the tests at
   it and drops it afterwards.
3. **DaoDemo** runs full CRUD for one member and two sessions (one cancelled, one created by mistake and really deleted), each step a **committed** transaction, then prints
   the audit trail. It ends with `RESULT: DEMO COMPLETED - all checks passed`; any failed check exits with code 1.

**What a demo run leaves in the database (permanently, by design – history is never deleted):** one member,
already anonymised (no name, email or phone); one session a year ahead on the TEST FIXTURE class type, already
cancelled; their audit rows. The second session it creates is deleted for real, so only its audit rows remain. No seeded business row is changed.

To save evidence as UTF-8 (PowerShell 5.1 `>` and `Tee-Object` write UTF-16, which GitHub shows as binary):

```powershell
mvn -q compile exec:java 2>&1 | Out-File -Encoding utf8 evidence\demo_run.txt
mvn test "-Dtest=JdbcMemberDaoIntegrationTest,JdbcClassSessionDaoIntegrationTest,TransactionRunnerIntegrationTest" 2>&1 | Out-File -Encoding utf8 evidence\test_run.txt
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
src/test/java/  JdbcMemberDaoIntegrationTest (24), JdbcClassSessionDaoIntegrationTest (27),
                TransactionRunnerIntegrationTest (7), DatabaseTestSupport (rollback-only base);
                verification/ (Phase 9): JdbcVerificationTest (24), ResourceManagementTest (12), SystemIntegrationTest (6)
```

Dependencies point one way: `demo → db, dao (interfaces) → model`; `dao.jdbc` implements `dao`.
`model` depends on nothing; the interfaces and models never import JDBC.

## 5. Design explanation

Moved to [`../docs/JDBC_ARCHITECTURE.md`](../docs/JDBC_ARCHITECTURE.md). It covers what JDBC does, the DAO pattern, the responsibilities
of the model, DAO and transaction classes, connection configuration, parameterised SQL, row mapping, error handling, what "delete" means,
try-with-resources, and the layer's limitations.

## 6. Evidence (PostgreSQL 18.7, OpenJDK 25, pgJDBC 42.7.15)

> `test_run.txt` and `demo_run.txt` are unchanged extracts of `../db/tests/results/system_activity6_2026-12-12_0712.txt`, the run
> after D-01 (`delete`) and D-03 (staff read-only), on the throw-away `akoma_verify`. `db_state.txt` is an older read-only snapshot
> of `akoma` (2026-12-11), taken before D-01, so it still shows `can_delete_session = f`. Re-create all three with the commands in
> section 3 to have them from your own `akoma`.

| File | Shows |
|---|---|
| [`evidence/test_run.txt`](evidence/test_run.txt) | **94 tests, 0 failures, 0 errors** (19 member, 27 session, 7 transaction runner, 41 Phase 9), with the per-test table. Saved before M18–M22 and R-D04 were added (now 100) |
| [`evidence/demo_run.txt`](evidence/demo_run.txt) | demo run `20261212-071326`: member, session (cancel) and a session created by mistake (real DELETE, S9–S12), all checks OK, audit trail incl. the delete |
| [`evidence/db_state.txt`](evidence/db_state.txt) | 2026-12-11 snapshot of `akoma`, read-only as `akoma_java`: 13 members / 22 sessions / 93 bookings; **0** leftover test rows; 21 seeded sessions unchanged; no DELETE privilege at that time (D-01 later granted DELETE on `class_session` only) |

| Required check | Proven by |
|---|---|
| Connection | `ConnectionCheck`; every test |
| Create / Read / Update / Delete | M01–M12, S01–S10, S23–S27 (`delete`); demo M1–M6, S1–S12 |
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
| L1 | ~~An **inactive trainer can be scheduled**~~ – **fixed in Phase 9 (DEF-01)** | Fixed in the schema, not in Java: `trg_class_session_trainer_available` refuses it (AK010 → `BusinessRuleException`, tests R01-a…n in `db/tests/system/09_defect_retests.sql`), and a trainer with future scheduled sessions cannot be deactivated. See `../docs/process/VERIFICATION_REPORT.md` §11 |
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
