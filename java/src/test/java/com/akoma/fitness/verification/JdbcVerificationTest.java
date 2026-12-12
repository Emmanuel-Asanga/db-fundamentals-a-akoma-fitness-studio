package com.akoma.fitness.verification;

import com.akoma.fitness.testsupport.TestPlans;
import com.akoma.fitness.testsupport.TestRooms;
import static org.junit.jupiter.api.Assertions.assertAll;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertInstanceOf;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.junit.jupiter.api.Assertions.fail;

import com.akoma.fitness.config.ConnectionFactory;
import com.akoma.fitness.config.DatabaseConfig;
import com.akoma.fitness.config.EnvSettings;
import com.akoma.fitness.dao.jdbc.JdbcClassSessionDao;
import com.akoma.fitness.dao.jdbc.JdbcMemberDao;
import com.akoma.fitness.dao.jdbc.SqlErrorTranslator;
import com.akoma.fitness.db.TransactionRunner;
import com.akoma.fitness.exception.BusinessRuleException;
import com.akoma.fitness.exception.ConstraintViolationException;
import com.akoma.fitness.exception.DataAccessException;
import com.akoma.fitness.model.ClassSession;
import com.akoma.fitness.model.Member;
import com.akoma.fitness.model.MemberStatus;
import com.akoma.fitness.model.SessionStatus;
import com.akoma.fitness.testsupport.ThrowawayDatabase;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import java.util.Properties;
import java.util.TimeZone;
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
 * Phase 9 · Activity 6 · additional verification of the JDBC layer.
 *
 * <p>Complements the Phase 8 tests (58 since the 2026-12-12 review fixes); it does not replace or change them. Run against the THROW-AWAY
 * database akoma_verify (the runner points AKOMA_DB_URL there; environment variables win over .env).
 *
 * <p>Two kinds of transaction are used on purpose:
 * <ul>
 *   <li>rolled back (like the Phase 8 tests) - for rule checks;</li>
 *   <li>COMMITTED through {@link TransactionRunner}, then read back over a SECOND connection - this proves
 *       the change really reached PostgreSQL, which a rolled-back test on one connection cannot prove.
 *       Committed rows live only in akoma_verify, which the runner drops afterwards.</li>
 * </ul>
 *
 * <p>Display names starting with "[REVIEW]" record behaviour whose expected outcome is a design decision
 * (they pass and print what was observed). Tests named "(expected FAIL: DEF-nn / OBS-nn)" state the
 * business expectation; if they fail, that failure IS the evidence of the defect.
 */
@ExtendWith(ThrowawayDatabase.SkipOutsideThrowaway.class)   // skipped, with the reason, outside akoma_verify
class JdbcVerificationTest {

    private static final EnvSettings SETTINGS = EnvSettings.load(Path.of(".env"));
    private static final ConnectionFactory CONNECTIONS = new ConnectionFactory(DatabaseConfig.from(SETTINGS));
    private static final TransactionRunner TX = new TransactionRunner(CONNECTIONS);

    private long actor;          // active front-desk staff member (AKOMA_DEMO_ACTOR_STAFF_ID)
    private long trainer;        // active trainer (AKOMA_DEMO_TRAINER_ID)
    private long classType;      // TEST FIXTURE class type (AKOMA_DEMO_CLASS_TYPE_ID)
    private long room;           // a room of this test's own (in-person sessions need one, AK014)
    private Connection rollbackConnection;

    @BeforeAll
    static void throwawayDatabaseOnly() throws SQLException {
        ThrowawayDatabase.require(CONNECTIONS);   // commits rows: akoma_verify only
    }

    @BeforeEach
    void open() throws SQLException {
        actor = Long.parseLong(SETTINGS.require("AKOMA_DEMO_ACTOR_STAFF_ID"));
        trainer = Long.parseLong(SETTINGS.require("AKOMA_DEMO_TRAINER_ID"));
        classType = Long.parseLong(SETTINGS.require("AKOMA_DEMO_CLASS_TYPE_ID"));
        room = TX.inTransaction(actor, TestRooms::create);
        rollbackConnection = CONNECTIONS.open();
        rollbackConnection.setAutoCommit(false);
        setActor(rollbackConnection, actor);
    }

    @AfterEach
    void close() throws SQLException {
        try {
            rollbackConnection.rollback();
        } finally {
            rollbackConnection.close();
        }
    }

    // ------------------------------------------------------------------ helpers

    private static void setActor(Connection c, long staffId) throws SQLException {
        try (PreparedStatement s = c.prepareStatement("SELECT akoma.set_actor_staff(?)")) {
            s.setLong(1, staffId);
            s.execute();
        }
    }

    private static String email(String tag) {
        return "p9j." + tag + "." + System.nanoTime() + "@akoma.test";
    }

    /** A fresh connection (autocommit) that sees only COMMITTED data. */
    private static <T> T onNewConnection(SqlWork<T> work) throws SQLException {
        try (Connection c = CONNECTIONS.open()) {
            return work.run(c);
        }
    }

    @FunctionalInterface
    private interface SqlWork<T> {
        T run(Connection c) throws SQLException;
    }

    private static long scalarLong(Connection c, String sql, Object... params) throws SQLException {
        try (PreparedStatement s = c.prepareStatement(sql)) {
            for (int i = 0; i < params.length; i++) {
                s.setObject(i + 1, params[i]);
            }
            try (ResultSet r = s.executeQuery()) {
                r.next();
                return r.getLong(1);
            }
        }
    }

    /** A future 1-hour slot unlikely to clash with other tests for the same trainer. */
    private static OffsetDateTime slot(int daysAhead, int minuteOfDay) {
        return OffsetDateTime.now(ZoneOffset.UTC).truncatedTo(ChronoUnit.DAYS)
                .plusDays(daysAhead).plusMinutes(minuteOfDay);
    }

    // ------------------------------------------------------------------ CREATE

    @Test
    @DisplayName("J-C01 create (valid, COMMITTED): a second connection reads back exactly the returned member")
    void createCommittedAndVisibleElsewhere() throws SQLException {
        Member created = TX.inTransaction(actor, c -> new JdbcMemberDao(c).create(
                Member.newMember("P9J Committed", email("c01"), "+233200000001")));
        Optional<Member> reread = onNewConnection(c -> new JdbcMemberDao(c).findById(created.id()));
        assertEquals(Optional.of(created), reread, "row returned by create must equal the committed row");
    }

    @Test
    @DisplayName("J-C02 create (invalid: blank name): ConstraintViolationException 23514 and NOTHING committed")
    void createInvalidIsAtomic() throws SQLException {
        String mail = email("c02");
        ConstraintViolationException e = assertThrows(ConstraintViolationException.class,
                () -> TX.inTransaction(actor, c -> new JdbcMemberDao(c).create(Member.newMember("   ", mail, null))));
        long saved = onNewConnection(c -> scalarLong(c, "SELECT count(*) FROM akoma.member WHERE email = ?", mail));
        assertAll(
                () -> assertEquals("23514", e.sqlState()),
                () -> assertInstanceOf(SQLException.class, e.getCause(), "original SQLException kept as cause"),
                () -> assertEquals(0L, saved, "nothing committed"));
    }

    @Test
    @DisplayName("J-C03 create session (invalid: unknown class type): ConstraintViolationException 23503 (foreign key)")
    void createSessionUnknownClassType() {
        ConstraintViolationException e = assertThrows(ConstraintViolationException.class,
                () -> new JdbcClassSessionDao(rollbackConnection).create(ClassSession.newInPerson(
                        -1, trainer, slot(400, 600), slot(400, 660), 5, room, actor)));
        assertEquals("23503", e.sqlState());
    }

    // ------------------------------------------------------------------ READ

    @Test
    @DisplayName("J-R01 read existing seeded member (Kwame): every field equals the raw row read independently")
    void readSeededMember() throws SQLException {
        Member m = new JdbcMemberDao(rollbackConnection).findByEmail("kwame.o@example.com").orElseThrow();
        try (PreparedStatement s = rollbackConnection.prepareStatement(
                "SELECT member_id, full_name, email, phone, status, created_at FROM akoma.member WHERE email = 'kwame.o@example.com'");
             ResultSet r = s.executeQuery()) {
            assertTrue(r.next());
            assertAll(
                    () -> assertEquals(r.getLong(1), m.id()),
                    () -> assertEquals(r.getString(2), m.fullName()),
                    () -> assertEquals(r.getString(3), m.email()),
                    () -> assertEquals(r.getString(4), m.phone()),
                    () -> assertEquals(r.getString(5), m.status().dbValue()),
                    () -> assertTrue(r.getObject(6, OffsetDateTime.class).isEqual(m.createdAt())),
                    () -> assertEquals("Kwame Owusu", m.fullName()));
        }
    }

    @Test
    @DisplayName("J-R02 read existing seeded session (Strength 2025-02-07 12:00): instant, capacity, NULL canceller -> null")
    void readSeededSession() throws SQLException {
        long id = scalarLong(rollbackConnection,
                "SELECT s.session_id FROM akoma.class_session s JOIN akoma.class_type t USING (class_type_id) "
                        + "WHERE t.name = 'Strength' AND s.starts_at = TIMESTAMPTZ '2025-02-07 12:00+00'");
        ClassSession s = new JdbcClassSessionDao(rollbackConnection).findById(id).orElseThrow();
        assertAll(
                () -> assertTrue(s.startsAt().isEqual(OffsetDateTime.parse("2025-02-07T12:00:00Z"))),
                () -> assertEquals(8, s.capacity()),
                () -> assertEquals(SessionStatus.SCHEDULED, s.status()),
                () -> assertNull(s.cancelledByStaffId(), "NULL FK must map to null, not 0"),
                () -> assertNull(s.cancelledAt()),
                () -> assertNull(s.joinDetails()));
    }

    @Test
    @DisplayName("J-R03 read nonexistent: unknown id / unknown e-mail / null e-mail -> Optional.empty, never null or an exception")
    void readNonexistent() {
        JdbcMemberDao members = new JdbcMemberDao(rollbackConnection);
        JdbcClassSessionDao sessions = new JdbcClassSessionDao(rollbackConnection);
        assertAll(
                () -> assertEquals(Optional.empty(), members.findById(Long.MAX_VALUE)),
                () -> assertEquals(Optional.empty(), members.findByEmail("nobody." + System.nanoTime() + "@akoma.test")),
                () -> assertEquals(Optional.empty(), members.findByEmail(null)),
                () -> assertEquals(Optional.empty(), sessions.findById(-1)));
    }

    // ------------------------------------------------------------------ UPDATE

    @Test
    @DisplayName("J-U01 update existing (COMMITTED): new contact details visible on a second connection; id, status, created_at unchanged")
    void updateCommitted() throws SQLException {
        Member created = TX.inTransaction(actor, c -> new JdbcMemberDao(c).create(Member.newMember("P9J Before", email("u01"), null)));
        String newMail = email("u01-new");
        boolean changed = TX.inTransaction(actor, c -> new JdbcMemberDao(c).update(
                created.withContactDetails("P9J After", "  " + newMail.toUpperCase() + " ", "+233200000002")));
        Member after = onNewConnection(c -> new JdbcMemberDao(c).findById(created.id())).orElseThrow();
        assertAll(
                () -> assertTrue(changed),
                () -> assertEquals("P9J After", after.fullName()),
                () -> assertEquals(newMail, after.email(), "e-mail normalised before it reached the database"),
                () -> assertEquals("+233200000002", after.phone()),
                () -> assertEquals(created.id(), after.id()),
                () -> assertEquals(MemberStatus.ACTIVE, after.status()),
                () -> assertTrue(created.createdAt().isEqual(after.createdAt())));
    }

    @Test
    @DisplayName("J-U02 update nonexistent: returns false and changes nothing")
    void updateNonexistent() throws SQLException {
        String mail = email("u02");
        Member ghost = new Member(Long.MAX_VALUE, "P9J Ghost", mail, null, MemberStatus.ACTIVE, null);
        assertFalse(new JdbcMemberDao(rollbackConnection).update(ghost));
        assertEquals(0L, scalarLong(rollbackConnection, "SELECT count(*) FROM akoma.member WHERE email = ?", mail));
    }

    @Test
    @DisplayName("J-U03 update a member that was never saved (no id): IllegalArgumentException before any SQL")
    void updateUnsaved() {
        assertThrows(IllegalArgumentException.class,
                () -> new JdbcMemberDao(rollbackConnection).update(Member.newMember("P9J New", email("u03"), null)));
    }

    // ------------------------------------------------------------------ DELETE of history (= anonymise / cancel; the real session DELETE is S23-S27)

    @Test
    @DisplayName("J-D01 'delete' member = anonymise: personal data gone, row and booking history kept")
    void anonymiseKeepsHistory() throws SQLException {
        JdbcMemberDao members = new JdbcMemberDao(rollbackConnection);
        String mail = email("d01");
        Member m = members.create(Member.newMember("P9J To Forget", mail, "+233200000003"));
        ClassSession s = new JdbcClassSessionDao(rollbackConnection).create(
                ClassSession.newInPerson(classType, trainer, slot(401, 600), slot(401, 660), 5, room, actor));
        try (PreparedStatement b = rollbackConnection.prepareStatement(
                "INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (?, ?, ?)")) {
            TestPlans.ensurePlanToday(rollbackConnection, m.id(), actor);   // PLN-09 (AK012)
            b.setLong(1, m.id());
            b.setLong(2, s.id());
            b.setLong(3, actor);
            b.executeUpdate();
        }
        assertTrue(members.anonymise(m.id()));
        Member after = members.findById(m.id()).orElseThrow();
        assertAll(
                () -> assertEquals(MemberStatus.ANONYMISED, after.status()),
                () -> assertNull(after.email()),
                () -> assertNull(after.phone()),
                () -> assertEquals(Optional.empty(), members.findByEmail(mail)),
                () -> assertEquals(1L, scalarLong(rollbackConnection,
                        "SELECT count(*) FROM akoma.booking WHERE member_id = ? AND status = 'booked'", m.id()),
                        "the booking still points at the (anonymised) member"));
    }

    @Test
    @DisplayName("J-D02 a real DELETE of a member WITH history (Kwame) is refused by the database (AK009) and translated to BusinessRuleException")
    void hardDeleteOfHistoryRefused() throws SQLException {
        // 2026-12-12 (AMB-47): the app login may now DELETE a member created by mistake,
        // so the refusal for a member with history comes from the history rule, not from a missing grant.
        long seeded = scalarLong(rollbackConnection, "SELECT member_id FROM akoma.member WHERE email = 'kwame.o@example.com'");
        BusinessRuleException e = assertThrows(BusinessRuleException.class,
                () -> new JdbcMemberDao(rollbackConnection).delete(seeded));
        assertEquals("AK009", e.sqlState());
    }

    @Test
    @DisplayName("J-D03 cancel (the delete of a booked session): session kept as cancelled, its bookings unchanged (no cascade)")
    void cancelKeepsBookings() throws SQLException {
        JdbcClassSessionDao sessions = new JdbcClassSessionDao(rollbackConnection);
        ClassSession s = sessions.create(ClassSession.newInPerson(classType, trainer, slot(402, 600), slot(402, 660), 5, room, actor));
        Member m = new JdbcMemberDao(rollbackConnection).create(Member.newMember("P9J Booker", email("d03"), null));
        try (PreparedStatement b = rollbackConnection.prepareStatement(
                "INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (?, ?, ?)")) {
            TestPlans.ensurePlanToday(rollbackConnection, m.id(), actor);   // PLN-09 (AK012)
            b.setLong(1, m.id());
            b.setLong(2, s.id());
            b.setLong(3, actor);
            b.executeUpdate();
        }
        assertTrue(sessions.cancel(s.id(), actor));
        assertAll(
                () -> assertEquals(SessionStatus.CANCELLED, sessions.findById(s.id()).orElseThrow().status()),
                () -> assertEquals(1L, scalarLong(rollbackConnection,
                        "SELECT count(*) FROM akoma.booking WHERE session_id = ? AND status = 'booked'", s.id())));
    }

    // ------------------------------------------------------------------ errors and mapping

    @Test
    @DisplayName("J-E01 SQLSTATE translation: 23505 -> Constraint, AK004 -> BusinessRule, 08006 -> DataAccess; cause and state kept")
    void translationBySqlState() {
        SQLException unique = new SQLException("dup", "23505");
        DataAccessException a = SqlErrorTranslator.translate("t", unique);
        DataAccessException b = SqlErrorTranslator.translate("t", new SQLException("rule", "AK004"));
        DataAccessException c = SqlErrorTranslator.translate("t", new SQLException("io", "08006"));
        assertAll(
                () -> assertInstanceOf(ConstraintViolationException.class, a),
                () -> assertEquals("23505", a.sqlState()),
                () -> assertEquals(unique, a.getCause()),
                () -> assertInstanceOf(BusinessRuleException.class, b),
                () -> assertEquals(DataAccessException.class, c.getClass()));
    }

    @Test
    @DisplayName("J-E02 [REVIEW] OBS-14: serialization failure 40001 maps to plain DataAccessException; nothing tells the caller to retry")
    void serializationFailureNotRetryable() {
        DataAccessException e = SqlErrorTranslator.translate("t", new SQLException("could not serialize", "40001"));
        System.out.println("[REVIEW J-E02] 40001 translated to " + e.getClass().getSimpleName()
                + " (sqlState " + e.sqlState() + "); no retry signal");
        assertEquals("40001", e.sqlState());
    }

    @Test
    @DisplayName("J-E03 timestamptz mapping is time-zone safe: written and read under JVM zones UTC+14 and UTC-8, same instant")
    void timeZoneSafeMapping() throws SQLException {
        TimeZone original = TimeZone.getDefault();
        // committed test: a day unique to this run, so the test can be repeated on the same database
        int day = 1000 + (int) (System.currentTimeMillis() / 1000 % 20000);
        OffsetDateTime start = slot(day, 23 * 60 + 30).withOffsetSameInstant(ZoneOffset.ofHours(3));
        try {
            TimeZone.setDefault(TimeZone.getTimeZone("Pacific/Kiritimati"));
            ClassSession created = TX.inTransaction(actor, c -> new JdbcClassSessionDao(c).create(
                    ClassSession.newInPerson(classType, trainer, start, start.plusHours(1), 5, room, actor)));
            TimeZone.setDefault(TimeZone.getTimeZone("America/Los_Angeles"));
            List<ClassSession> found = onNewConnection(c -> new JdbcClassSessionDao(c)
                    .findStartingBetween(start.minusMinutes(1), start.plusMinutes(1)));
            assertTrue(found.stream().anyMatch(s -> s.id().equals(created.id()) && s.startsAt().isEqual(start)),
                    "the same instant must be found from a session in another time zone");
        } finally {
            TimeZone.setDefault(original);
        }
    }

    // ------------------------------------------------------------------ parameterised SQL only

    private static final Pattern PREPARE = Pattern.compile("prepareStatement\\(\\s*([^)]*?)\\s*\\)");
    private static final Pattern DAO_CALL = Pattern.compile("jdbc\\.(queryOne|queryList|update)\\(\\s*[^,]+,\\s*([A-Za-z_][A-Za-z0-9_]*)\\s*,");
    private static final Pattern SQL_CONSTANT = Pattern.compile("private static final String ([A-Z_]+)\\s*=");

    /** Checks one source file; adds a line to problems for every SQL text that is not built only from constants/literals. */
    private static void scanSource(String name, String src, List<String> problems, List<String> notes) {
        Pattern prepare = PREPARE, daoCall = DAO_CALL, sqlConstant = SQL_CONSTANT;
        if (src.contains("createStatement(") || src.contains("prepareCall(") || src.contains(".addBatch(\"")) {
            problems.add(name + ": uses Statement / prepareCall / literal batch");
        }
        Matcher m = prepare.matcher(src);
        while (m.find()) {
            String arg = m.group(1);
            boolean ok = arg.matches("[A-Z_]+") || (name.equals("JdbcSupport.java") && arg.equals("sql"));
            if (!ok && arg.matches("[a-z][A-Za-z0-9_]*")) {
                // a LOCAL variable is acceptable only if it is assigned once, from string literals alone
                Matcher local = Pattern.compile("String " + arg + "\\s*=([^;]*);").matcher(src);
                if (local.find() && local.group(1).replaceAll("\"(\\\\.|[^\"\\\\])*\"", "").replaceAll("[\\s+]", "").isEmpty()
                        && !Pattern.compile("\\b" + arg + "\\s*(\\+=|=[^=])").matcher(src.substring(local.end())).find()) {
                    ok = true;
                    notes.add(name + ": prepareStatement(" + arg + ") - local variable built only from literals (safe; not a static final constant)");
                }
            }
            if (!ok) {
                problems.add(name + ": prepareStatement(" + arg + ") is not built only from constants/literals");
            }
        }
        Matcher d = daoCall.matcher(src);
        while (d.find()) {
            String sql = d.group(2);
            if (!sql.matches("[A-Z_]+") || !src.matches("(?s).*" + Pattern.quote("private static final String " + sql) + "\\s*=.*")) {
                problems.add(name + ": " + d.group(1) + " is given SQL " + sql + ", not a static final constant");
            }
        }
        Matcher k = sqlConstant.matcher(src);
        while (k.find()) {
            // a constant may only be built from string literals and other constants (no method calls, no variables)
            int start = k.end();
            int end = src.indexOf(';', start);
            String body = src.substring(start, end).replaceAll("\"(\\\\.|[^\"\\\\])*\"", "").replaceAll("[A-Z_]+", "");
            if (!body.replaceAll("[\\s+]", "").isEmpty()) {
                problems.add(name + ": constant " + k.group(1) + " is built from something other than literals/constants: " + body.strip());
            }
        }
    }

    @Test
    @DisplayName("J-P01 source scan: no Statement, and every SQL text sent to the driver is built only from constants/literals")
    void onlyConstantParameterisedSql() throws IOException {
        List<String> problems = new ArrayList<>();
        List<String> notes = new ArrayList<>();
        int files = 0;
        try (Stream<Path> all = Files.walk(Path.of("src/main/java"))) {
            for (Path p : all.filter(f -> f.toString().endsWith(".java")).toList()) {
                scanSource(p.getFileName().toString(), Files.readString(p, StandardCharsets.UTF_8), problems, notes);
                files++;
            }
        }
        notes.forEach(n -> System.out.println("[INFO J-P01] " + n));
        System.out.println("[INFO J-P01] files scanned: " + files);
        assertTrue(files >= 20, "scanner must actually see the source tree");
        assertTrue(problems.isEmpty(), String.join("\n", problems));
    }

    @Test
    @DisplayName("J-P01b negative control: the scanner DOES report SQL built from input (proves J-P01 can fail)")
    void scannerCatchesUnsafeSql() {
        List<String> problems = new ArrayList<>();
        List<String> notes = new ArrayList<>();
        scanSource("Bad1.java", "class B { void f(Connection c, String email) throws Exception {"
                + " c.prepareStatement(\"SELECT 1 FROM akoma.member WHERE email = '\" + email + \"'\"); } }", problems, notes);
        scanSource("Bad2.java", "class B { void f(Connection c, long id) throws Exception {"
                + " String q = \"SELECT 1 WHERE id = \" + id; c.prepareStatement(q); } }", problems, notes);
        scanSource("Bad3.java", "class B { void f(Connection c) throws Exception { c.createStatement(); } }", problems, notes);
        scanSource("Bad4.java", "class B { private static final String Q = \"SELECT \" + System.getenv(\"X\"); }", problems, notes);
        assertEquals(4, problems.size(), "each unsafe snippet must be reported: " + problems);
    }

    @Test
    @DisplayName("J-P02 hostile text is stored and read back literally (no injection), table intact")
    void hostileTextStoredLiterally() throws SQLException {
        String name = "Robert'); DROP TABLE akoma.member; --";
        JdbcMemberDao members = new JdbcMemberDao(rollbackConnection);
        Member m = members.create(Member.newMember(name, email("p02"), null));
        assertEquals(name, members.findById(m.id()).orElseThrow().fullName());
        assertTrue(scalarLong(rollbackConnection, "SELECT count(*) FROM akoma.member") > 1);
    }

    // ------------------------------------------------------------------ credentials and configuration

    @Test
    @DisplayName("J-S01 no secret in logs: DatabaseConfig.toString masks the password; a missing setting names the key only")
    void secretsMasked() {
        DatabaseConfig cfg = new DatabaseConfig("jdbc:postgresql://localhost:5432/x", "u", "p9-SECRET-value");
        IllegalStateException missing = assertThrows(IllegalStateException.class,
                () -> EnvSettings.load(Path.of("does-not-exist.env")).require("P9_NOT_SET_" + System.nanoTime()));
        assertAll(
                () -> assertFalse(cfg.toString().contains("p9-SECRET-value")),
                () -> assertTrue(missing.getMessage().contains("P9_NOT_SET_")));
    }

    @Test
    @DisplayName("J-S02 failed login: the error the caller sees does not contain the password that was tried")
    void wrongPasswordNotLeaked() {
        String secret = "p9-WRONG-" + System.nanoTime();
        DatabaseConfig real = CONNECTIONS.config();
        TransactionRunner bad = new TransactionRunner(new ConnectionFactory(new DatabaseConfig(real.url(), real.user(), secret)));
        DataAccessException e = assertThrows(DataAccessException.class, () -> bad.inTransaction(actor, c -> 1));
        StringBuilder all = new StringBuilder(String.valueOf(e.getMessage()));
        for (Throwable t = e.getCause(); t != null; t = t.getCause()) {
            all.append(' ').append(t.getMessage());
        }
        assertAll(
                () -> assertEquals("28P01", e.sqlState()),
                () -> assertFalse(all.toString().contains(secret)));
    }

    @Test
    @DisplayName("J-S03 (DEF-04 retest) java/.env.example lists every setting the code requires")
    void envExampleIsComplete() throws IOException {
        Properties example = new Properties();
        try (var in = Files.newBufferedReader(Path.of(".env.example"), StandardCharsets.UTF_8)) {
            example.load(in);
        }
        List<String> required = List.of(DatabaseConfig.URL_KEY, DatabaseConfig.USER_KEY, "AKOMA_DB_PASSWORD",
                "AKOMA_DEMO_ACTOR_STAFF_ID", "AKOMA_DEMO_TRAINER_ID", "AKOMA_DEMO_CLASS_TYPE_ID");
        List<String> missing = required.stream().filter(k -> !example.containsKey(k)).toList();
        assertTrue(missing.isEmpty(), "missing from .env.example: " + missing
                + " - a fresh clone that follows java/README.md section 2.2 stops with 'Missing setting'");
    }

    // ------------------------------------------------------------------ business rules reached through Java

    @Test
    @DisplayName("J-A01 (DEF-02 retest) cancel() naming the system 'Legacy import' identity is refused with AK008")
    void cancelAsSystemIdentityRefused() throws SQLException {
        long system = scalarLong(rollbackConnection, "SELECT staff_id FROM akoma.staff WHERE role = 'system'");
        JdbcClassSessionDao sessions = new JdbcClassSessionDao(rollbackConnection);
        ClassSession s = sessions.create(ClassSession.newInPerson(classType, trainer, slot(404, 600), slot(404, 660), 5, room, actor));
        try {
            sessions.cancel(s.id(), system);
        } catch (DataAccessException refused) {
            // Activity 9: assert the RULE, not just "some error"
            assertInstanceOf(BusinessRuleException.class, refused, "a studio rule, not a technical error");
            assertEquals("AK008", refused.sqlState(), refused.getMessage());
            return;
        }
        String audit = auditActorOf("class_session", s.id(), "update");
        fail("accepted: session cancelled as 'Legacy import' by the application login; audit names: " + audit);
    }

    @Test
    @DisplayName("J-A02 [REVIEW] OBS-15 via Java: transaction actor = front desk, createdByStaffId = another staff member")
    void creatorDiffersFromActor() throws SQLException {
        long other = scalarLong(rollbackConnection,
                "SELECT staff_id FROM akoma.staff WHERE is_active AND role IN ('owner', 'manager') AND staff_id <> ? ORDER BY staff_id LIMIT 1", actor);
        ClassSession s = new JdbcClassSessionDao(rollbackConnection).create(
                ClassSession.newInPerson(classType, trainer, slot(405, 600), slot(405, 660), 5, room, other));
        String audit = auditActorOf("class_session", s.id(), "insert");
        System.out.println("[REVIEW J-A02] transaction actor " + actor + ", createdByStaffId " + other + " -> accepted; audit names staff " + audit);
        assertNotNull(audit);
    }

    @Test
    @DisplayName("J-A03 (D-03) the application login cannot create staff, so it cannot invent an 'owner' to act as (42501)")
    void appCannotCreateStaff() {
        // Before D-03 this test created an inactive trainer through the app login to retest
        // DEF-01 (AK010). Staff administration is now an admin task, so the app login is
        // refused here; the AK010 rule itself is retested as admin in 09_defect_retests.sql.
        DataAccessException e;
        try (PreparedStatement st = rollbackConnection.prepareStatement(
                "INSERT INTO akoma.staff (full_name, role) VALUES ('P9J Fake Owner', 'owner')")) {
            st.executeUpdate();
            fail("the application login created a staff member");
            return;
        } catch (SQLException raw) {
            e = SqlErrorTranslator.translate("create staff", raw);
        }
        assertEquals("42501", e.sqlState(), e.getMessage());
    }

    private String auditActorOf(String entity, long id, String action) throws SQLException {
        try (PreparedStatement a = rollbackConnection.prepareStatement(
                "SELECT coalesce(s.full_name, 'member ' || l.changed_by_member_id) FROM akoma.audit_log l "
                        + "LEFT JOIN akoma.staff s ON s.staff_id = l.changed_by_staff_id "
                        + "WHERE l.entity_name = ? AND l.record_id = ? AND l.action = ? ORDER BY l.audit_id DESC LIMIT 1")) {
            a.setString(1, entity);
            a.setLong(2, id);
            a.setString(3, action);
            try (ResultSet r = a.executeQuery()) {
                return r.next() ? r.getString(1) : null;
            }
        }
    }
}
