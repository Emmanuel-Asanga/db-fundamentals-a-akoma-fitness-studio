package com.akoma.fitness.verification;

import com.akoma.fitness.testsupport.TestPlans;
import com.akoma.fitness.testsupport.TestRooms;
import static org.junit.jupiter.api.Assertions.assertAll;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertInstanceOf;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.akoma.fitness.config.ConnectionFactory;
import com.akoma.fitness.config.DatabaseConfig;
import com.akoma.fitness.config.EnvSettings;
import com.akoma.fitness.dao.jdbc.JdbcClassSessionDao;
import com.akoma.fitness.dao.jdbc.JdbcMemberDao;
import com.akoma.fitness.db.TransactionRunner;
import com.akoma.fitness.exception.BusinessRuleException;
import com.akoma.fitness.exception.ConstraintViolationException;
import com.akoma.fitness.exception.DataAccessException;
import com.akoma.fitness.model.ClassSession;
import com.akoma.fitness.model.DeliveryMode;
import com.akoma.fitness.model.Member;
import com.akoma.fitness.testsupport.ThrowawayDatabase;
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
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;

/**
 * Phase 9 · Activity 8 · integration: Java application -> DAO -> JDBC -> PostgreSQL -> returned Java object.
 *
 * <p>Every test COMMITS through {@link TransactionRunner} exactly as the application does, connected as the
 * least-privilege application login, against the throw-away akoma_verify. What these tests prove that the
 * isolated tests do not: the database's rules still protect the application when the application is the
 * caller (errors arrive as the right Java exceptions), concurrency holds for real Java threads, and the
 * application's view of a row matches what other connections see after commit.
 *
 * <p>Bookings have no DAO (by Phase 8 design), so they are written with plain parameterised JDBC inside the
 * same TransactionRunner, as a booking feature would.
 */
@ExtendWith(ThrowawayDatabase.SkipOutsideThrowaway.class)   // skipped, with the reason, outside akoma_verify
class SystemIntegrationTest {

    private static final EnvSettings SETTINGS = EnvSettings.load(Path.of(".env"));
    private static final ConnectionFactory CONNECTIONS = new ConnectionFactory(DatabaseConfig.from(SETTINGS));
    private static final TransactionRunner TX = new TransactionRunner(CONNECTIONS);
    private static final String BOOK = "INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (?, ?, ?)";
    private static final String ACTIVE = "SELECT count(*) FROM akoma.booking WHERE session_id = ? AND status = 'booked'";

    private long actor;
    private long trainer;
    private long classType;
    private long room;           // a room of this test's own (in-person sessions need one, AK014)

    @BeforeAll
    static void throwawayDatabaseOnly() throws SQLException {
        ThrowawayDatabase.require(CONNECTIONS);   // commits rows: akoma_verify only
    }

    @BeforeEach
    void ids() {
        actor = Long.parseLong(SETTINGS.require("AKOMA_DEMO_ACTOR_STAFF_ID"));
        trainer = Long.parseLong(SETTINGS.require("AKOMA_DEMO_TRAINER_ID"));
        classType = Long.parseLong(SETTINGS.require("AKOMA_DEMO_CLASS_TYPE_ID"));
        room = TX.inTransaction(actor, TestRooms::create);
    }

    private static int uniqueDay() {
        return 3000 + (int) (System.nanoTime() / 1_000_000 % 20000);
    }

    private static OffsetDateTime at(int day) {
        return OffsetDateTime.now(ZoneOffset.UTC).truncatedTo(ChronoUnit.DAYS).plusDays(day).plusHours(10);
    }

    private Member newMember(String tag) {
        return TX.inTransaction(actor, c -> new JdbcMemberDao(c).create(
                Member.newMember("P9I " + tag, "p9i." + tag + "." + System.nanoTime() + "@akoma.test", null)));
    }

    private void book(Connection c, long member, long session) throws SQLException {
        TestPlans.ensurePlanToday(c, member, actor);   // PLN-09: a plan is needed to book (AK012)
        try (PreparedStatement s = c.prepareStatement(BOOK)) {
            s.setLong(1, member);
            s.setLong(2, session);
            s.setLong(3, actor);
            s.executeUpdate();
        }
    }

    private static long active(long session) throws SQLException {
        try (Connection c = CONNECTIONS.open(); PreparedStatement s = c.prepareStatement(ACTIVE)) {
            s.setLong(1, session);
            try (ResultSet r = s.executeQuery()) {
                r.next();
                return r.getLong(1);
            }
        }
    }

    @Test
    @DisplayName("I-01 full flow: Java creates member + session, books to capacity; the database refuses the next booking as BusinessRuleException AK001")
    void capacityProtectsTheApplication() throws SQLException {
        ClassSession s = TX.inTransaction(actor, c -> new JdbcClassSessionDao(c).create(
                ClassSession.newInPerson(classType, trainer, at(uniqueDay()), at(uniqueDay()).plusHours(1), 2, room, actor)));
        Member a = newMember("i01a"), b = newMember("i01b"), late = newMember("i01c");
        TX.inTransaction(actor, c -> { book(c, a.id(), s.id()); return null; });
        TX.inTransaction(actor, c -> { book(c, b.id(), s.id()); return null; });
        DataAccessException e = assertThrows(DataAccessException.class,
                () -> TX.inTransaction(actor, c -> { book(c, late.id(), s.id()); return null; }));
        assertAll(
                () -> assertInstanceOf(BusinessRuleException.class, e, "a studio rule, not a technical error"),
                () -> assertEquals("AK001", e.sqlState()),
                () -> assertTrue(e.getMessage().contains("full")),
                () -> assertEquals(2, active(s.id()), "committed state on another connection: 2 of 2, never 3"));
    }

    @Test
    @DisplayName("I-02 eight Java threads race for the last 2 places: exactly 2 commit, 6 get AK001, final count = capacity")
    void javaThreadsCannotOverbook() throws Exception {
        int day = uniqueDay();
        ClassSession s = TX.inTransaction(actor, c -> new JdbcClassSessionDao(c).create(
                ClassSession.newInPerson(classType, trainer, at(day), at(day).plusHours(1), 3, room, actor)));
        Member first = newMember("i02-first");
        TX.inTransaction(actor, c -> { book(c, first.id(), s.id()); return null; });          // 1 of 3 taken
        List<Member> racers = new ArrayList<>();
        for (int i = 0; i < 8; i++) {
            racers.add(newMember("i02-" + i));
        }
        CountDownLatch start = new CountDownLatch(1);
        ExecutorService pool = Executors.newFixedThreadPool(8);
        List<Future<String>> outcomes = new ArrayList<>();
        try {
            for (Member m : racers) {
                outcomes.add(pool.submit(() -> {
                    start.await();
                    try {
                        TX.inTransaction(actor, c -> {
                            book(c, m.id(), s.id());
                            try (PreparedStatement hold = c.prepareStatement("SELECT pg_sleep(0.3)")) {
                                hold.execute();                       // keep the transaction (and its lock) open
                            }
                            return null;
                        });
                        return "booked";
                    } catch (BusinessRuleException e) {
                        return e.sqlState();
                    }
                }));
            }
            start.countDown();
            List<String> results = new ArrayList<>();
            for (Future<String> f : outcomes) {
                results.add(f.get(60, TimeUnit.SECONDS));
            }
            long booked = results.stream().filter("booked"::equals).count();
            long full = results.stream().filter("AK001"::equals).count();
            System.out.println("[I-02] outcomes: " + results + "; final active bookings " + active(s.id()) + "/3");
            assertAll(
                    () -> assertEquals(2, booked, "exactly the 2 free places were taken"),
                    () -> assertEquals(6, full, "everyone else was refused with AK001"),
                    () -> assertEquals(3, active(s.id()), "never above capacity"));
        } finally {
            pool.shutdownNow();
        }
    }

    @Test
    @DisplayName("I-03 virtual class end to end: created, read back, refused when made inconsistent or left without a room, converted correctly (VR-31, AK014)")
    void virtualClassLifecycle() {
        int day = uniqueDay();
        ClassSession v = TX.inTransaction(actor, c -> new JdbcClassSessionDao(c).create(ClassSession.newVirtual(
                classType, trainer, at(day), at(day).plusHours(1), 40, "https://meet.example/p9i", actor)));
        ClassSession back = TX.inTransaction(actor, c -> new JdbcClassSessionDao(c).findById(v.id())).orElseThrow();
        ConstraintViolationException inconsistent = assertThrows(ConstraintViolationException.class,
                () -> TX.inTransaction(actor, c -> new JdbcClassSessionDao(c).update(back.withDelivery(DeliveryMode.IN_PERSON, back.joinDetails()).withRoom(room))));
        BusinessRuleException noRoom = assertThrows(BusinessRuleException.class,
                () -> TX.inTransaction(actor, c -> new JdbcClassSessionDao(c).update(back.withDelivery(DeliveryMode.IN_PERSON, null))));
        boolean converted = TX.inTransaction(actor, c -> new JdbcClassSessionDao(c).update(back.withDelivery(DeliveryMode.IN_PERSON, null).withRoom(room)));
        ClassSession after = TX.inTransaction(actor, c -> new JdbcClassSessionDao(c).findById(v.id())).orElseThrow();
        assertAll(
                () -> assertEquals(DeliveryMode.VIRTUAL, back.deliveryMode()),
                () -> assertEquals("https://meet.example/p9i", back.joinDetails()),
                () -> assertEquals(40, back.capacity(), "virtual capacity is per session, not per class type"),
                () -> assertEquals("23514", inconsistent.sqlState(), "in person with join details refused"),
                () -> assertEquals("AK014", noRoom.sqlState(), "in person without a room refused (AMB-01)"),
                () -> assertTrue(converted),
                () -> assertEquals(DeliveryMode.IN_PERSON, after.deliveryMode()),
                () -> assertNull(after.joinDetails()),
                () -> assertEquals(room, after.roomId()));
    }

    @Test
    @DisplayName("I-04 member notes are out of the application's reach: read through the app login -> DataAccessException 42501 (VR-32)")
    void notesUnreachableFromApplication() {
        DataAccessException e = assertThrows(DataAccessException.class, () -> TX.inTransaction(actor, c -> {
            try (PreparedStatement s = c.prepareStatement("SELECT content FROM akoma_private.member_note");
                 ResultSet r = s.executeQuery()) {
                return r.next();
            }
        }));
        assertEquals("42501", e.sqlState());
    }

    @Test
    @DisplayName("I-05 the audit rule protects the application: a change with no actor -> BusinessRuleException AK008, nothing saved")
    void noActorNoChange() throws SQLException {
        String mail = "p9i.noactor." + System.nanoTime() + "@akoma.test";
        DataAccessException e;
        try (Connection c = CONNECTIONS.open()) {                       // deliberately WITHOUT TransactionRunner (no set_actor)
            e = assertThrows(DataAccessException.class, () -> new JdbcMemberDao(c).create(Member.newMember("P9I No actor", mail, null)));
        }
        try (Connection c = CONNECTIONS.open()) {
            assertEquals(java.util.Optional.empty(), new JdbcMemberDao(c).findByEmail(mail));
        }
        assertAll(
                () -> assertInstanceOf(BusinessRuleException.class, e),
                () -> assertEquals("AK008", e.sqlState()));
    }

    @Test
    @DisplayName("I-06 Unicode and hostile text survive the full round trip Java -> PostgreSQL -> Java unchanged")
    void textRoundTrip() {
        String name = "Ámà Dàrkó-Ɔwusu 👍 (测试) '; --";
        Member m = TX.inTransaction(actor, c -> new JdbcMemberDao(c).create(
                Member.newMember(name, "p9i.unicode." + System.nanoTime() + "@akoma.test", "+233200000099")));
        Member back = TX.inTransaction(actor, c -> new JdbcMemberDao(c).findById(m.id())).orElseThrow();
        assertEquals(name, back.fullName());
    }
}
