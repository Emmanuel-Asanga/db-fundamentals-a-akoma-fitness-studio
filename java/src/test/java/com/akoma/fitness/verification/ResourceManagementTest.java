package com.akoma.fitness.verification;

import static org.junit.jupiter.api.Assertions.assertAll;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.akoma.fitness.config.ConnectionFactory;
import com.akoma.fitness.config.DatabaseConfig;
import com.akoma.fitness.config.EnvSettings;
import com.akoma.fitness.dao.jdbc.JdbcClassSessionDao;
import com.akoma.fitness.dao.jdbc.JdbcMemberDao;
import com.akoma.fitness.db.TransactionRunner;
import com.akoma.fitness.exception.DataAccessException;
import com.akoma.fitness.model.ClassSession;
import com.akoma.fitness.model.Member;
import com.akoma.fitness.testsupport.TestRooms;
import com.akoma.fitness.testsupport.ThrowawayDatabase;
import java.io.IOException;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Proxy;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.List;
import java.util.Properties;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Consumer;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.stream.Stream;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;

/**
 * Phase 9 · Activity 7 · resource management, measured rather than assumed.
 *
 * <ul>
 *   <li><b>In the JVM:</b> the Connection handed to a DAO is wrapped in counting proxies, so every
 *       PreparedStatement and ResultSet the DAO opens - and every close() - is counted, on success AND
 *       failure paths. A DAO must close what it opens and must never close, commit or roll back the
 *       connection it borrowed (ownership belongs to TransactionRunner).</li>
 *   <li><b>On the server:</b> pg_stat_activity is read from a separate observer connection
 *       (ApplicationName p9-observer) to count sessions the application left open
 *       (ApplicationName akoma-dal), idle-in-transaction sessions and locks.</li>
 * </ul>
 * Run against the throw-away database akoma_verify (see run_activity7.ps1).
 */
@ExtendWith(ThrowawayDatabase.SkipOutsideThrowaway.class)   // skipped, with the reason, outside akoma_verify
class ResourceManagementTest {

    private static final EnvSettings SETTINGS = EnvSettings.load(Path.of(".env"));
    private static final DatabaseConfig CONFIG = DatabaseConfig.from(SETTINGS);
    private static final ConnectionFactory CONNECTIONS = new ConnectionFactory(CONFIG);
    private static final TransactionRunner TX = new TransactionRunner(CONNECTIONS);

    private long actor;
    private long trainer;
    private long classType;
    private long room;           // a room of this test's own (in-person sessions need one, AK014)
    private Connection raw;            // real connection, rolled back after each test
    private Counters n;
    private Connection tracked;        // counting proxy around raw - this is what the DAOs get

    @BeforeAll
    static void throwawayDatabaseOnly() throws SQLException {
        ThrowawayDatabase.require(CONNECTIONS);   // commits rows: akoma_verify only
    }

    @BeforeEach
    void open() throws SQLException {
        actor = Long.parseLong(SETTINGS.require("AKOMA_DEMO_ACTOR_STAFF_ID"));
        trainer = Long.parseLong(SETTINGS.require("AKOMA_DEMO_TRAINER_ID"));
        classType = Long.parseLong(SETTINGS.require("AKOMA_DEMO_CLASS_TYPE_ID"));
        room = TX.inTransaction(actor, TestRooms::create);   // committed and closed before the counters start
        raw = CONNECTIONS.open();
        raw.setAutoCommit(false);
        try (PreparedStatement s = raw.prepareStatement("SELECT akoma.set_actor_staff(?)")) {
            s.setLong(1, actor);
            s.execute();
        }
        n = new Counters();
        tracked = track(raw, n);
    }

    @AfterEach
    void close() throws SQLException {
        try {
            raw.rollback();
        } finally {
            raw.close();
        }
    }

    // ================================================================ counting proxies

    /** What the proxies saw. */
    static final class Counters {
        final AtomicInteger statementsOpened = new AtomicInteger();
        final AtomicInteger statementsClosed = new AtomicInteger();
        final AtomicInteger resultSetsOpened = new AtomicInteger();
        final AtomicInteger resultSetsClosed = new AtomicInteger();
        final AtomicInteger connectionCloseCalls = new AtomicInteger();
        final AtomicInteger connectionTxCalls = new AtomicInteger();   // commit / rollback / setAutoCommit
        volatile String forceStatus;                                    // to make a row mapper fail on purpose

        String summary() {
            return "statements " + statementsOpened + "/" + statementsClosed + " opened/closed, result sets "
                    + resultSetsOpened + "/" + resultSetsClosed + ", connection close() calls " + connectionCloseCalls
                    + ", commit/rollback/setAutoCommit calls " + connectionTxCalls;
        }

        void assertBalanced(String what) {
            assertAll(what + " - " + summary(),
                    () -> assertTrue(statementsOpened.get() > 0, "the operation must have used at least one statement"),
                    () -> assertEquals(statementsOpened.get(), statementsClosed.get(), "every PreparedStatement closed"),
                    () -> assertEquals(resultSetsOpened.get(), resultSetsClosed.get(), "every ResultSet closed"),
                    () -> assertEquals(0, connectionCloseCalls.get(), "a DAO must not close the borrowed connection"),
                    () -> assertEquals(0, connectionTxCalls.get(), "a DAO must not commit/roll back the caller's transaction"));
        }
    }

    private static Object call(Object target, java.lang.reflect.Method m, Object[] args) throws Throwable {
        try {
            return m.invoke(target, args);
        } catch (InvocationTargetException e) {
            throw e.getCause();
        }
    }

    static Connection track(Connection real, Counters n) {
        InvocationHandler h = (proxy, m, args) -> switch (m.getName()) {
            case "prepareStatement" -> {
                PreparedStatement ps = (PreparedStatement) call(real, m, args);
                n.statementsOpened.incrementAndGet();
                yield trackStatement(ps, n);
            }
            case "close" -> {
                n.connectionCloseCalls.incrementAndGet();      // counted, NOT forwarded: the test owns the connection
                yield null;
            }
            case "commit", "rollback", "setAutoCommit" -> {
                n.connectionTxCalls.incrementAndGet();
                yield null;
            }
            case "createStatement", "prepareCall" -> throw new AssertionError(m.getName() + " must never be used");
            default -> call(real, m, args);
        };
        return (Connection) Proxy.newProxyInstance(Connection.class.getClassLoader(), new Class<?>[] {Connection.class}, h);
    }

    static PreparedStatement trackStatement(PreparedStatement real, Counters n) {
        InvocationHandler h = (proxy, m, args) -> switch (m.getName()) {
            case "executeQuery" -> {
                ResultSet rs = (ResultSet) call(real, m, args);
                n.resultSetsOpened.incrementAndGet();
                yield trackResultSet(rs, n);
            }
            case "close" -> {
                n.statementsClosed.incrementAndGet();
                yield call(real, m, args);
            }
            default -> call(real, m, args);
        };
        return (PreparedStatement) Proxy.newProxyInstance(PreparedStatement.class.getClassLoader(), new Class<?>[] {PreparedStatement.class}, h);
    }

    static ResultSet trackResultSet(ResultSet real, Counters n) {
        InvocationHandler h = (proxy, m, args) -> {
            if (m.getName().equals("close")) {
                n.resultSetsClosed.incrementAndGet();
            }
            if (m.getName().equals("getString") && n.forceStatus != null && "status".equals(args[0])) {
                return n.forceStatus;                       // simulated corrupt value -> mapper throws
            }
            return call(real, m, args);
        };
        return (ResultSet) Proxy.newProxyInstance(ResultSet.class.getClassLoader(), new Class<?>[] {ResultSet.class}, h);
    }

    private static OffsetDateTime slot(int daysAhead) {
        return OffsetDateTime.now(ZoneOffset.UTC).truncatedTo(ChronoUnit.DAYS).plusDays(daysAhead).plusHours(9);
    }

    private static String email(String tag) {
        return "p9r." + tag + "." + System.nanoTime() + "@akoma.test";
    }

    /** Runs one DAO operation on a fresh set of counters and checks the balance. */
    private void balanced(String what, Consumer<Connection> operation) {
        n = new Counters();
        tracked = track(raw, n);
        operation.accept(tracked);
        System.out.println("[R] " + what + ": " + n.summary());
        n.assertBalanced(what);
    }

    /** Same, for an operation that must FAIL; the failure must not leak either. */
    private void balancedFailure(String what, Class<? extends Throwable> expected, Consumer<Connection> operation) throws SQLException {
        n = new Counters();
        tracked = track(raw, n);
        try (var sp = new Savepointed(raw)) {                    // keep the test transaction usable after a SQL error
            assertThrows(expected, () -> operation.accept(tracked));
        }
        System.out.println("[R] " + what + ": " + n.summary());
        n.assertBalanced(what);
    }

    /** Savepoint + rollback-to-savepoint, so one failing statement does not abort the whole test transaction. */
    private static final class Savepointed implements AutoCloseable {
        private final Connection c;
        private final java.sql.Savepoint sp;
        Savepointed(Connection c) throws SQLException {
            this.c = c;
            this.sp = c.setSavepoint();
        }
        @Override
        public void close() throws SQLException {
            c.rollback(sp);
        }
    }

    // ================================================================ R-J: statements and result sets (JVM side)

    @Test
    @DisplayName("R-J01 member DAO, every method, success path: statements and result sets all closed; connection untouched")
    void memberDaoSuccessPaths() {
        Member m = new JdbcMemberDao(raw).create(Member.newMember("P9R Member", email("j01"), null));
        balanced("member.create", c -> new JdbcMemberDao(c).create(Member.newMember("P9R Other", email("j01b"), null)));
        balanced("member.findById (found)", c -> new JdbcMemberDao(c).findById(m.id()));
        balanced("member.findById (not found)", c -> new JdbcMemberDao(c).findById(Long.MAX_VALUE));
        balanced("member.findByEmail", c -> new JdbcMemberDao(c).findByEmail(m.email()));
        balanced("member.findAll", c -> new JdbcMemberDao(c).findAll());
        balanced("member.update", c -> new JdbcMemberDao(c).update(m.withContactDetails("P9R Renamed", m.email(), null)));
        balanced("member.anonymise", c -> new JdbcMemberDao(c).anonymise(m.id()));
    }

    @Test
    @DisplayName("R-J02 class-session DAO, every method, success path: statements and result sets all closed; connection untouched")
    void sessionDaoSuccessPaths() {
        ClassSession s = new JdbcClassSessionDao(raw).create(ClassSession.newInPerson(classType, trainer, slot(501), slot(501).plusHours(1), 5, room, actor));
        balanced("session.create", c -> new JdbcClassSessionDao(c).create(ClassSession.newInPerson(classType, trainer, slot(502), slot(502).plusHours(1), 5, room, actor)));
        balanced("session.findById", c -> new JdbcClassSessionDao(c).findById(s.id()));
        balanced("session.findStartingBetween", c -> new JdbcClassSessionDao(c).findStartingBetween(slot(500), slot(503)));
        balanced("session.update", c -> new JdbcClassSessionDao(c).update(s.withCapacity(6)));
        balanced("session.cancel", c -> new JdbcClassSessionDao(c).cancel(s.id(), actor));
    }

    @Test
    @DisplayName("R-J03 failure DURING execution (23505, 23503, 23514, AK003): statement still closed, nothing leaked")
    void failingStatementsStillClosed() throws SQLException {
        Member m = new JdbcMemberDao(raw).create(Member.newMember("P9R Dup", email("j03"), null));
        ClassSession s = new JdbcClassSessionDao(raw).create(ClassSession.newInPerson(classType, trainer, slot(504), slot(504).plusHours(1), 5, room, actor));
        new JdbcClassSessionDao(raw).cancel(s.id(), actor);
        balancedFailure("member.create duplicate e-mail (23505)", DataAccessException.class,
                c -> new JdbcMemberDao(c).create(Member.newMember("P9R Dup 2", m.email(), null)));
        balancedFailure("session.create unknown class type (23503)", DataAccessException.class,
                c -> new JdbcClassSessionDao(c).create(ClassSession.newInPerson(-1, trainer, slot(505), slot(505).plusHours(1), 5, room, actor)));
        balancedFailure("member.update blank name (23514)", DataAccessException.class,
                c -> new JdbcMemberDao(c).update(m.withContactDetails("   ", m.email(), null)));
        balancedFailure("session.update of a cancelled session (AK003)", DataAccessException.class,
                c -> new JdbcClassSessionDao(c).update(s.withCapacity(9)));
    }

    @Test
    @DisplayName("R-J04 failure INSIDE the row mapper (corrupt status value): ResultSet and statement still closed")
    void failingMapperStillCloses() throws SQLException {
        Member m = new JdbcMemberDao(raw).create(Member.newMember("P9R Mapper", email("j04"), null));
        n = new Counters();
        n.forceStatus = "corrupt-value";
        tracked = track(raw, n);
        Throwable t = assertThrows(RuntimeException.class, () -> new JdbcMemberDao(tracked).findById(m.id()));
        System.out.println("[R] member.findById with corrupt status -> " + t.getClass().getSimpleName() + ": " + n.summary());
        n.assertBalanced("mapper failure");
        assertEquals(1, n.resultSetsOpened.get(), "the query really ran and returned a ResultSet");
    }

    @Test
    @DisplayName("R-J05 1,000 DAO calls on ONE connection: JVM balance holds and server-side prepared statements do not grow")
    void noGrowthOverManyCalls() throws SQLException {
        Member m = new JdbcMemberDao(raw).create(Member.newMember("P9R Loop", email("j05"), null));
        n = new Counters();
        tracked = track(raw, n);
        JdbcMemberDao dao = new JdbcMemberDao(tracked);
        long atHalf = -1;
        for (int i = 1; i <= 1000; i++) {
            dao.findById(m.id());
            dao.findByEmail(m.email());
            if (i % 2 == 0) {
                dao.update(m.withContactDetails("P9R Loop " + (i % 7), m.email(), null));
            }
            if (i == 500) {
                atHalf = serverPreparedStatements();
            }
        }
        long atEnd = serverPreparedStatements();
        final long half = atHalf;
        System.out.println("[R] 1,000 iterations: " + n.summary() + "; server-side prepared statements after 500: " + atHalf + ", after 1000: " + atEnd);
        assertAll(
                () -> assertEquals(2500, n.statementsOpened.get(), "2,500 statements were used (1,000 + 1,000 + 500)"),
                () -> n.assertBalanced("1,000 iterations"),
                () -> assertEquals(half, atEnd, "no server-side growth between call 500 and call 1,000"),
                () -> assertTrue(atEnd <= 5, "bounded by the number of DIFFERENT SQL texts used, got " + atEnd));
    }

    private long serverPreparedStatements() throws SQLException {
        try (PreparedStatement s = raw.prepareStatement("SELECT count(*) FROM pg_prepared_statements");
             ResultSet r = s.executeQuery()) {
            r.next();
            return r.getLong(1) - 1;   // minus this counting statement itself, if the driver prepared it server-side
        }
    }

    // ================================================================ R-D: connections and locks (server side)

    /** A connection that is NOT the application's (different ApplicationName), used only to observe. */
    private static Connection observer(String name) throws SQLException {
        Properties p = new Properties();
        p.setProperty("user", CONFIG.user());
        p.setProperty("password", CONFIG.password());
        p.setProperty("ApplicationName", name);
        return DriverManager.getConnection(CONFIG.url(), p);
    }

    private static long count(Connection c, String sql) throws SQLException {
        try (PreparedStatement s = c.prepareStatement(sql); ResultSet r = s.executeQuery()) {
            r.next();
            return r.getLong(1);
        }
    }

    private static final String OPEN_APP_SESSIONS =
            "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND application_name = 'akoma-dal' AND pid <> pg_backend_pid()";
    private static final String IDLE_IN_TX =
            "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND application_name = 'akoma-dal' AND state LIKE 'idle in transaction%'";

    /** Polls until the count reaches the target (a closed socket ends its server process a few ms later). */
    private static long settle(Connection obs, String sql, long target) throws SQLException, InterruptedException {
        long v = count(obs, sql);
        for (int i = 0; i < 30 && v != target; i++) {
            Thread.sleep(100);
            v = count(obs, sql);
        }
        return v;
    }

    @Test
    @DisplayName("R-D01 TransactionRunner, 6 outcomes x 25 runs: no application session left open, none idle in transaction")
    void runnerNeverLeaksConnections() throws Exception {
        try (Connection obs = observer("p9-observer")) {
            long before = settle(obs, OPEN_APP_SESSIONS, 1);     // 1 = this test class's own rolled-back connection (raw)
            List<String> outcomes = new ArrayList<>();
            int ok = 0, failed = 0;
            for (int i = 0; i < 25; i++) {
                // 1. success
                TX.inTransaction(actor, c -> new JdbcMemberDao(c).findAll().size());
                ok++;
                // 2. SQLException inside work (raw SQL error)
                failed += expectFailure(() -> TX.inTransaction(actor, c -> {
                    try (PreparedStatement bad = c.prepareStatement("SELECT * FROM akoma.no_such_table")) {
                        return bad.executeQuery();
                    }
                }));
                // 3. DataAccessException from a DAO (constraint)
                failed += expectFailure(() -> TX.inTransaction(actor, c -> new JdbcMemberDao(c).create(Member.newMember("   ", email("d01"), null))));
                // 4. RuntimeException thrown by the caller's own code
                failed += expectFailure(() -> TX.inTransaction(actor, c -> { throw new IllegalStateException("caller bug"); }));
                // 5. an Error (e.g. an assertion) inside work
                failed += expectFailure(() -> TX.inTransaction(actor, c -> { throw new AssertionError("error inside work"); }));
                // 6. failure before work even starts: unknown actor (AK008)
                failed += expectFailure(() -> TX.inTransaction(-1, c -> 1));
            }
            long after = settle(obs, OPEN_APP_SESSIONS, before);
            long idle = count(obs, IDLE_IN_TX);
            outcomes.add(ok + " successful and " + failed + " failed transactions");
            System.out.println("[R] R-D01 " + outcomes + "; application sessions before " + before + ", after " + after + "; idle in transaction " + idle);
            final int succeeded = ok, refused = failed;
            assertAll(
                    () -> assertEquals(25, succeeded),
                    () -> assertEquals(125, refused, "every failing run really failed"),
                    () -> assertEquals(before, after, "150 transactions, no extra application session left open"),
                    () -> assertEquals(1, idle, "only this test's own open transaction is idle in transaction"));
        }
    }

    private static int expectFailure(Runnable r) {
        try {
            r.run();
        } catch (RuntimeException | AssertionError expected) {
            return 1;
        }
        throw new AssertionError("expected a failure");
    }

    @Test
    @DisplayName("R-D02 a failed transaction releases its row locks immediately (rollback really happened)")
    void failedTransactionReleasesLocks() throws Exception {
        ClassSession s = TX.inTransaction(actor, c -> new JdbcClassSessionDao(c).create(
                ClassSession.newInPerson(classType, trainer, slot(600 + (int) (System.currentTimeMillis() / 1000 % 5000)),
                        slot(600 + (int) (System.currentTimeMillis() / 1000 % 5000)).plusHours(1), 5, room, actor)));
        // the update takes the session's row lock, then the work fails
        assertThrows(IllegalStateException.class, () -> TX.inTransaction(actor, c -> {
            new JdbcClassSessionDao(c).update(s.withCapacity(7));
            throw new IllegalStateException("fail after taking the lock");
        }));
        try (Connection other = observer("p9-locker")) {
            other.setAutoCommit(false);
            try (PreparedStatement t = other.prepareStatement("SET LOCAL lock_timeout = '2s'")) {
                t.execute();
            }
            try (PreparedStatement a = other.prepareStatement("SELECT akoma.set_actor_staff(?)")) {
                a.setLong(1, actor);
                a.execute();
            }
            try (PreparedStatement u = other.prepareStatement("UPDATE akoma.class_session SET capacity = 8 WHERE session_id = ?")) {
                u.setLong(1, s.id());
                assertEquals(1, u.executeUpdate(), "row lock was free: no 55P03 lock timeout");
            }
            assertEquals(5, TX.inTransaction(actor, c -> new JdbcClassSessionDao(c).findById(s.id())).orElseThrow().capacity(),
                    "the failed update (7) was rolled back; 8 is uncommitted in the other connection");
            other.rollback();
        }
    }

    @Test
    @DisplayName("R-D03 [REVIEW] OBS-17: a capacity change blocked by another transaction's lock is still waiting after 3 s (lock_timeout is 5 s)")
    void blockedCallHasNoTimeout() throws Exception {
        int day = 700 + (int) (System.currentTimeMillis() / 1000 % 5000);
        ClassSession s = TX.inTransaction(actor, c -> new JdbcClassSessionDao(c).create(
                ClassSession.newInPerson(classType, trainer, slot(day), slot(day).plusHours(1), 5, room, actor)));
        try (Connection holder = observer("p9-holder"); Connection obs = observer("p9-observer")) {
            holder.setAutoCommit(false);
            try (PreparedStatement lock = holder.prepareStatement("SELECT 1 FROM akoma.class_session WHERE session_id = ? FOR UPDATE")) {
                lock.setLong(1, s.id());
                lock.executeQuery().close();
            }
            CompletableFuture<Boolean> blocked = CompletableFuture.supplyAsync(
                    () -> TX.inTransaction(actor, c -> new JdbcClassSessionDao(c).update(s.withCapacity(9))));
            Thread.sleep(3000);
            long waiting = count(obs, "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() "
                    + "AND application_name = 'akoma-dal' AND wait_event_type = 'Lock'");
            boolean stillBlocked = !blocked.isDone();
            System.out.println("[REVIEW R-D03] after 3 s: Java call still blocked = " + stillBlocked
                    + ", application sessions waiting on a lock = " + waiting + " (lock_timeout 5 s not yet reached)");
            holder.rollback();                                       // release: the blocked call must now finish
            boolean finished = blocked.get(10, TimeUnit.SECONDS);
            long left = settle(obs, OPEN_APP_SESSIONS, 1);
            assertAll(
                    () -> assertTrue(stillBlocked, "observation: the call was still waiting after 3 s"),
                    () -> assertEquals(1, waiting, "observation: its backend was waiting on a lock"),
                    () -> assertTrue(finished, "once the lock was released the update completed"),
                    () -> assertEquals(1, left, "and its connection was closed afterwards (only this test's own remains)"));
        }
    }

    @Test
    @DisplayName("R-D04 OBS-17: a call blocked by a lock that is never released gives up after the 5 s lock_timeout (55P03), rolled back and closed")
    void blockedCallTimesOut() throws Exception {
        int day = 5800 + (int) (System.currentTimeMillis() / 1000 % 1000);   // apart from R-D02/R-D03's days
        ClassSession s = TX.inTransaction(actor, c -> new JdbcClassSessionDao(c).create(
                ClassSession.newInPerson(classType, trainer, slot(day), slot(day).plusHours(1), 5, room, actor)));
        try (Connection holder = observer("p9-holder"); Connection obs = observer("p9-observer")) {
            holder.setAutoCommit(false);
            try (PreparedStatement lock = holder.prepareStatement("SELECT 1 FROM akoma.class_session WHERE session_id = ? FOR UPDATE")) {
                lock.setLong(1, s.id());
                lock.executeQuery().close();
            }
            long started = System.nanoTime();
            DataAccessException e = assertThrows(DataAccessException.class,
                    () -> TX.inTransaction(actor, c -> new JdbcClassSessionDao(c).update(s.withCapacity(9))));
            long waitedMs = (System.nanoTime() - started) / 1_000_000;
            holder.rollback();
            long left = settle(obs, OPEN_APP_SESSIONS, 1);
            System.out.println("[R-D04] blocked call ended after " + waitedMs + " ms with SQLSTATE " + e.sqlState());
            assertAll(
                    () -> assertEquals("55P03", e.sqlState(), "lock_timeout, not a hang and not another error"),
                    () -> assertTrue(waitedMs >= 4_500 && waitedMs < 15_000, "gave up near 5 s, waited " + waitedMs + " ms"),
                    () -> assertEquals(5, TX.inTransaction(actor, c -> new JdbcClassSessionDao(c).findById(s.id())).orElseThrow().capacity(),
                            "nothing was changed"),
                    () -> assertEquals(1, left, "its connection was closed (only this test's own remains)"));
        }
    }

    // ================================================================ R-S: code inspection made executable

    private static final Pattern RESOURCE_CALL = Pattern.compile(
            "\\.prepareStatement\\(|\\.executeQuery\\(|\\.open\\(\\)|DriverManager\\.getConnection\\(|\\.getResultSet\\(|\\.createStatement\\(");

    /** Every resource-creating call must be a try-with-resources resource, unless it hands ownership to the caller. */
    static List<String> unmanagedResources(String name, String src) {
        List<String> problems = new ArrayList<>();
        Matcher m = RESOURCE_CALL.matcher(src);
        while (m.find()) {
            int at = m.start();
            int tryAt = src.lastIndexOf("try (", at);
            int depth = 0;
            if (tryAt >= 0) {
                for (int i = tryAt + 4; i < at; i++) {
                    char ch = src.charAt(i);
                    if (ch == '(') depth++;
                    if (ch == ')') depth--;
                }
            }
            boolean inTryHeader = tryAt >= 0 && depth > 0;
            int lineStart = src.lastIndexOf('\n', at) + 1;
            int lineEnd = src.indexOf('\n', at);
            String line = src.substring(lineStart, lineEnd < 0 ? src.length() : lineEnd).strip();
            boolean handsOwnership = line.startsWith("return DriverManager.getConnection(");   // ConnectionFactory.open(): caller owns it
            if (!inTryHeader && !handsOwnership) {
                problems.add(name + ": not managed by try-with-resources: " + line);
            }
        }
        return problems;
    }

    @Test
    @DisplayName("R-S01 inspection: every Connection / PreparedStatement / ResultSet in src/main is a try-with-resources resource")
    void everyResourceInTryWithResources() throws IOException {
        List<String> problems = new ArrayList<>();
        int sites = 0;
        try (Stream<Path> files = Files.walk(Path.of("src/main/java"))) {
            for (Path p : files.filter(f -> f.toString().endsWith(".java")).toList()) {
                String src = Files.readString(p, StandardCharsets.UTF_8);
                Matcher m = RESOURCE_CALL.matcher(src);
                while (m.find()) {
                    sites++;
                }
                problems.addAll(unmanagedResources(p.getFileName().toString(), src));
            }
        }
        System.out.println("[R] R-S01 resource-creating call sites inspected: " + sites);
        assertTrue(sites >= 8, "the scan must actually find the resource sites");
        assertTrue(problems.isEmpty(), String.join("\n", problems));
    }

    @Test
    @DisplayName("R-S01b negative control: the inspection DOES report a statement or result set opened outside try-with-resources")
    void inspectionCatchesLeaks() {
        String leaky1 = "class A { void f(Connection c) throws Exception { PreparedStatement s = c.prepareStatement(Q); s.execute(); } }";
        String leaky2 = "class A { void f(PreparedStatement s) throws Exception { ResultSet r = s.executeQuery(); r.next(); } }";
        String leaky3 = "class A { void f(ConnectionFactory f) throws Exception { Connection c = f.open(); c.commit(); } }";
        String safe = "class A { void f(Connection c) throws Exception { try (PreparedStatement s = c.prepareStatement(Q);\n ResultSet r = s.executeQuery()) { r.next(); } } }";
        assertAll(
                () -> assertEquals(1, unmanagedResources("L1", leaky1).size()),
                () -> assertEquals(1, unmanagedResources("L2", leaky2).size()),
                () -> assertEquals(1, unmanagedResources("L3", leaky3).size()),
                () -> assertEquals(0, unmanagedResources("S", safe).size()));
    }

    @Test
    @DisplayName("R-S02 inspection: DAO code never closes, commits or rolls back the connection it is given (ownership)")
    void daosNeverManageTheConnection() throws IOException {
        List<String> problems = new ArrayList<>();
        try (Stream<Path> files = Files.walk(Path.of("src/main/java/com/akoma/fitness/dao"))) {
            for (Path p : files.filter(f -> f.toString().endsWith(".java")).toList()) {
                String src = Files.readString(p, StandardCharsets.UTF_8);
                for (String forbidden : List.of("connection.close(", "connection.commit(", "connection.rollback(", "connection.setAutoCommit(")) {
                    if (src.contains(forbidden)) {
                        problems.add(p.getFileName() + " calls " + forbidden);
                    }
                }
            }
        }
        assertTrue(problems.isEmpty(), String.join("\n", problems));
        assertFalse(Files.readString(Path.of("src/main/java/com/akoma/fitness/db/TransactionRunner.java")).isEmpty());
    }
}
