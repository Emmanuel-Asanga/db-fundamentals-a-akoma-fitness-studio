package com.akoma.fitness.demo;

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

import java.nio.file.Path;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Optional;

/**
 * Phase 8 runnable demo: full CRUD for Member and ClassSession through the
 * DAO layer, each step its own COMMITTED transaction via TransactionRunner.
 *
 * <p>Controlled test data: every row it creates is labelled with this run's
 * id, uses a fake @akoma.test address and the TEST FIXTURE class type, sits a
 * year in the future, and ends anonymised / cancelled. No seeded business row
 * is changed. Rows cannot be deleted afterwards (history rule), by design -
 * except the second member (steps M9-M12) and the second session (steps
 * S9-S12), which play rows created by mistake and are genuinely deleted, with
 * the delete audited.
 *
 * <p>Run from the java/ folder:  mvn -q compile exec:java
 */
public final class DaoDemo {

    private static final ZoneId STUDIO_ZONE = ZoneId.of("Africa/Accra");
    private static final DateTimeFormatter SHOW_TIME = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm z");
    private static final DateTimeFormatter RUN_ID =
            DateTimeFormatter.ofPattern("yyyyMMdd-HHmmss").withZone(ZoneOffset.UTC);

    private final TransactionRunner tx;
    private static final String DEMO_ROOM = "TEST FIXTURE - room";
    private static final String FIND_ROOM = "SELECT room_id FROM akoma.room WHERE name = ? AND is_active";
    private static final String CREATE_ROOM = "INSERT INTO akoma.room (name) VALUES (?) RETURNING room_id";

    private final long actorStaffId;
    private final long trainerId;
    private final long classTypeId;
    private final String runId;

    private DaoDemo(TransactionRunner tx, long actorStaffId, long trainerId, long classTypeId, String runId) {
        this.tx = tx;
        this.actorStaffId = actorStaffId;
        this.trainerId = trainerId;
        this.classTypeId = classTypeId;
        this.runId = runId;
    }

    public static void main(String[] args) {
        EnvSettings settings = EnvSettings.load(Path.of(".env"));
        DatabaseConfig config = DatabaseConfig.from(settings);
        DaoDemo demo = new DaoDemo(
                new TransactionRunner(new ConnectionFactory(config)),
                Long.parseLong(settings.require("AKOMA_DEMO_ACTOR_STAFF_ID")),
                Long.parseLong(settings.require("AKOMA_DEMO_TRAINER_ID")),
                Long.parseLong(settings.require("AKOMA_DEMO_CLASS_TYPE_ID")),
                RUN_ID.format(Instant.now()));

        System.out.println("=== Akoma Fitness Studio - Phase 8 DAO demo, run " + demo.runId + " ===");
        System.out.println("Database: " + config);
        System.out.println("Acting staff id " + demo.actorStaffId + ", trainer id " + demo.trainerId
                + ", class type id " + demo.classTypeId);
        try {
            long memberId = demo.memberWalkthrough();
            long deletedMemberId = demo.memberDeleteWalkthrough(memberId);
            long sessionId = demo.sessionWalkthrough();
            long deletedSessionId = demo.sessionDeleteWalkthrough(sessionId);
            demo.printAuditTrail(memberId, deletedMemberId, sessionId, deletedSessionId);
            System.out.println();
            System.out.println("RESULT: DEMO COMPLETED - all checks passed");
        } catch (DataAccessException e) {
            System.err.println("RESULT: DEMO FAILED - SQLSTATE " + e.sqlState() + ": " + e.getMessage());
            System.exit(1);
        } catch (IllegalStateException e) {
            System.err.println("RESULT: DEMO FAILED - check did not hold: " + e.getMessage());
            System.exit(1);
        }
    }

    // ------------------------------------------------------------------ Member

    private long memberWalkthrough() {
        section("MEMBER  (delete of a member with history = anonymise)");

        Member created = tx.inTransaction(actorStaffId, c -> new JdbcMemberDao(c).create(
                Member.newMember("DEMO Phase 8 run " + runId, "  Demo." + runId + "@AKOMA.test ", "0244000000")));
        step("M1 CREATE", describe(created));
        check(created.id() != null && created.createdAt() != null, "database generated id and created_at");

        Member read = findMember(created.id()).orElseThrow();
        step("M2 READ by id", describe(read));
        check(read.equals(created), "row read back equals row created");

        Member changed = read.withContactDetails(read.fullName() + " (updated)", read.email(), "+233244111222");
        boolean updated = tx.inTransaction(actorStaffId, c -> new JdbcMemberDao(c).update(changed));
        step("M3 UPDATE name and phone", "returned " + updated);
        check(updated, "update found the row");

        Member reread = findMember(created.id()).orElseThrow();
        step("M4 READ after update", describe(reread));
        check(reread.equals(changed), "stored values equal the update");

        boolean anonymised = tx.inTransaction(actorStaffId, c -> new JdbcMemberDao(c).anonymise(created.id()));
        step("M5 DELETE (anonymise)", "returned " + anonymised);

        Member after = findMember(created.id()).orElseThrow();
        step("M6 READ after anonymise", describe(after));
        check(after.email() == null && after.phone() == null, "personal details removed, row kept");

        Optional<Member> missing = findMember(Long.MAX_VALUE);
        step("M7 READ unknown id", String.valueOf(missing));
        check(missing.isEmpty(), "missing record gives Optional.empty");

        try {
            tx.inTransaction(actorStaffId, c -> new JdbcMemberDao(c).create(
                    Member.newMember("DEMO invalid " + runId, "not-an-email", null)));
            throw new IllegalStateException("invalid email was accepted");
        } catch (ConstraintViolationException e) {
            step("M8 CREATE invalid email", "refused, SQLSTATE " + e.sqlState() + " - rolled back, nothing saved");
        }
        return created.id();
    }

    /**
     * The real DELETE: a member created by mistake (no booking, plan period,
     * note or recorded action) is removed; the database refuses the same for
     * the anonymised member from the walkthrough above (AK009).
     */
    private long memberDeleteWalkthrough(long anonymisedMemberId) {
        section("MEMBER  (real DELETE of a member created by mistake)");

        Member mistake = tx.inTransaction(actorStaffId, c -> new JdbcMemberDao(c).create(
                Member.newMember("DEMO mistake " + runId, "demo.mistake." + runId + "@akoma.test", null)));
        step("M9 CREATE a member by mistake", describe(mistake));

        boolean deleted = tx.inTransaction(actorStaffId, c -> new JdbcMemberDao(c).delete(mistake.id()));
        step("M10 DELETE (real SQL DELETE)", "returned " + deleted);
        check(deleted, "delete found the row");

        Optional<Member> gone = findMember(mistake.id());
        step("M11 READ after delete", String.valueOf(gone));
        check(gone.isEmpty(), "row is gone");

        try {
            tx.inTransaction(actorStaffId, c -> new JdbcMemberDao(c).delete(anonymisedMemberId));
            throw new IllegalStateException("delete of an anonymised member was accepted");
        } catch (BusinessRuleException e) {
            step("M12 DELETE the anonymised member " + anonymisedMemberId,
                    "refused, SQLSTATE " + e.sqlState() + " - it is history, rolled back");
            check("AK009".equals(e.sqlState()), "history is never deleted (AK009)");
        }
        return mistake.id();
    }

    private Optional<Member> findMember(long id) {
        return tx.inTransaction(actorStaffId, c -> new JdbcMemberDao(c).findById(id));
    }

    // ------------------------------------------------------------------ ClassSession

    private long sessionWalkthrough() {
        section("CLASS SESSION  (cancel = delete of a session that is history)");

        ClassSession saved = createInFreeSlot();
        step("S1 CREATE in person", describe(saved));

        ClassSession read = findSession(saved.id()).orElseThrow();
        step("S2 READ by id", describe(read));
        check(read.equals(saved), "row read back equals row created");

        ClassSession changed = read
                .withSchedule(read.startsAt().plusHours(1), read.endsAt().plusHours(1))
                .withCapacity(12)
                .withDelivery(DeliveryMode.VIRTUAL, "https://meet.example/akoma-demo-" + runId);
        boolean updated = tx.inTransaction(actorStaffId, c -> new JdbcClassSessionDao(c).update(changed));
        step("S3 UPDATE: +1 hour, capacity 12, now virtual", "returned " + updated);
        check(updated, "update found the row");

        ClassSession reread = findSession(saved.id()).orElseThrow();
        step("S4 READ after update", describe(reread));
        check(reread.equals(changed), "stored values equal the update");

        OffsetDateTime from = reread.startsAt().minusHours(1);
        OffsetDateTime to = reread.startsAt().plusHours(1);
        List<ClassSession> window = tx.inTransaction(actorStaffId,
                c -> new JdbcClassSessionDao(c).findStartingBetween(from, to));
        step("S5 READ many: sessions starting in a 2-hour window", window.size() + " found");
        check(window.stream().anyMatch(s -> s.id().equals(saved.id())), "window contains the demo session");

        boolean cancelled = tx.inTransaction(actorStaffId,
                c -> new JdbcClassSessionDao(c).cancel(saved.id(), actorStaffId));
        step("S6 DELETE (cancel)", "returned " + cancelled);

        ClassSession after = findSession(saved.id()).orElseThrow();
        step("S7 READ after cancel", describe(after));
        check(after.cancelledAt() != null && after.cancelledByStaffId() != null, "who and when recorded, row kept");

        Optional<ClassSession> missing = findSession(Long.MAX_VALUE);
        step("S8 READ unknown id", String.valueOf(missing));
        check(missing.isEmpty(), "missing record gives Optional.empty");
        return saved.id();
    }

    /**
     * The real DELETE: a session created by mistake (scheduled, not started,
     * never booked) is removed; the database refuses the same for the
     * cancelled session from the walkthrough above (AK009).
     */
    private long sessionDeleteWalkthrough(long cancelledSessionId) {
        section("CLASS SESSION  (real DELETE of a session created by mistake)");

        ClassSession mistake = createInFreeSlot();
        step("S9 CREATE a session by mistake", describe(mistake));

        boolean deleted = tx.inTransaction(actorStaffId, c -> new JdbcClassSessionDao(c).delete(mistake.id()));
        step("S10 DELETE (real SQL DELETE)", "returned " + deleted);
        check(deleted, "delete found the row");

        Optional<ClassSession> gone = findSession(mistake.id());
        step("S11 READ after delete", String.valueOf(gone));
        check(gone.isEmpty(), "row is gone");

        try {
            tx.inTransaction(actorStaffId, c -> new JdbcClassSessionDao(c).delete(cancelledSessionId));
            throw new IllegalStateException("delete of a cancelled session was accepted");
        } catch (BusinessRuleException e) {
            step("S12 DELETE the cancelled session " + cancelledSessionId,
                    "refused, SQLSTATE " + e.sqlState() + " - it is history, rolled back");
            check("AK009".equals(e.sqlState()), "history is never deleted (AK009)");
        }
        return mistake.id();
    }

    /**
     * A year ahead, on the hour. If the trainer is already busy (an earlier
     * run that never reached its cancel step), the exclusion constraint says
     * so with 23P01 and we try the next hour: a constraint used as information.
     */
    private ClassSession createInFreeSlot() {
        long roomId = demoRoom();
        OffsetDateTime first = OffsetDateTime.now(ZoneOffset.UTC).truncatedTo(ChronoUnit.HOURS).plusYears(1);
        for (int attempt = 0; attempt < 24; attempt++) {
            OffsetDateTime start = first.plusHours(attempt * 3L);
            try {
                return tx.inTransaction(actorStaffId, c -> new JdbcClassSessionDao(c).create(
                        ClassSession.newInPerson(classTypeId, trainerId, start, start.plusHours(1), 10, roomId, actorStaffId)));
            } catch (ConstraintViolationException e) {
                if (!"23P01".equals(e.sqlState())) {
                    throw e;
                }
                step("   slot " + show(start), "trainer or room already booked (23P01) - trying a later slot");
            }
        }
        throw new IllegalStateException("no free slot found for trainer " + trainerId);
    }

    /**
     * An in-person session must name an active room (AK014, AMB-01). The demo uses the
     * clearly labelled TEST FIXTURE room (db/seed/90_test_fixtures.sql) and creates it,
     * with the same name, in a database seeded without the fixtures.
     */
    private long demoRoom() {
        return tx.inTransaction(actorStaffId, c -> {
            try (PreparedStatement find = c.prepareStatement(FIND_ROOM)) {
                find.setString(1, DEMO_ROOM);
                try (ResultSet row = find.executeQuery()) {
                    if (row.next()) {
                        return row.getLong(1);
                    }
                }
            }
            try (PreparedStatement add = c.prepareStatement(CREATE_ROOM)) {
                add.setString(1, DEMO_ROOM);
                try (ResultSet row = add.executeQuery()) {
                    row.next();
                    step("S0 room", "'" + DEMO_ROOM + "' was missing - created it");
                    return row.getLong(1);
                }
            }
        });
    }

    private Optional<ClassSession> findSession(long id) {
        return tx.inTransaction(actorStaffId, c -> new JdbcClassSessionDao(c).findById(id));
    }

    // ------------------------------------------------------------------ audit

    /** The brief: "when a booking or price is changed, she wants to know who changed it and when". */
    private void printAuditTrail(long memberId, long deletedMemberId, long sessionId, long deletedSessionId) {
        section("AUDIT TRAIL written by the database for these rows (incl. the deleted member and session)");
        String sql = "SELECT entity_name, record_id, action, changed_by_staff_id, changed_at "
                + "FROM akoma.audit_log "
                + "WHERE (entity_name = 'member' AND record_id IN (?, ?)) "
                + "   OR (entity_name = 'class_session' AND record_id IN (?, ?)) "
                + "ORDER BY audit_id";
        tx.inTransaction(actorStaffId, c -> {
            try (PreparedStatement statement = c.prepareStatement(sql)) {
                statement.setLong(1, memberId);
                statement.setLong(2, deletedMemberId);
                statement.setLong(3, sessionId);
                statement.setLong(4, deletedSessionId);
                try (ResultSet row = statement.executeQuery()) {
                    while (row.next()) {
                        System.out.printf("  %-13s %-6d %-6s by staff %d at %s%n",
                                row.getString("entity_name"), row.getLong("record_id"), row.getString("action"),
                                row.getLong("changed_by_staff_id"),
                                show(row.getObject("changed_at", OffsetDateTime.class)));
                    }
                }
            }
            return null;
        });
    }

    // ------------------------------------------------------------------ output helpers

    private static void section(String title) {
        System.out.println();
        System.out.println("--- " + title + " ---");
    }

    private static void step(String label, String detail) {
        System.out.printf("%-52s %s%n", label, detail);
    }

    private static void check(boolean condition, String what) {
        if (!condition) {
            throw new IllegalStateException(what);
        }
        System.out.printf("%-52s %s%n", "", "CHECK OK: " + what);
    }

    private static String show(OffsetDateTime t) {
        return t == null ? "-" : t.atZoneSameInstant(STUDIO_ZONE).format(SHOW_TIME);
    }

    private static String describe(Member m) {
        return "id=" + m.id() + " name='" + m.fullName() + "' email=" + m.email() + " phone=" + m.phone()
                + " status=" + m.status() + " created=" + show(m.createdAt());
    }

    private static String describe(ClassSession s) {
        return "id=" + s.id() + " " + show(s.startsAt()) + " -> " + show(s.endsAt()).substring(11)
                + " cap=" + s.capacity() + " " + s.deliveryMode()
                + (s.joinDetails() == null ? "" : " join=" + s.joinDetails())
                + " status=" + s.status()
                + (s.cancelledAt() == null ? "" : " cancelled " + show(s.cancelledAt()) + " by staff " + s.cancelledByStaffId());
    }
}
