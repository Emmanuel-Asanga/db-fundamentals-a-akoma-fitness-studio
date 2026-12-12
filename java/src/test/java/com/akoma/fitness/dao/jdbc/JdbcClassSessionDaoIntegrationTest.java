package com.akoma.fitness.dao.jdbc;

import com.akoma.fitness.testsupport.TestPlans;
import com.akoma.fitness.testsupport.TestRooms;
import com.akoma.fitness.dao.ClassSessionDao;
import com.akoma.fitness.dao.MemberDao;
import com.akoma.fitness.exception.BusinessRuleException;
import com.akoma.fitness.exception.ConstraintViolationException;
import com.akoma.fitness.model.ClassSession;
import com.akoma.fitness.model.DeliveryMode;
import com.akoma.fitness.model.Member;
import com.akoma.fitness.model.SessionStatus;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Optional;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * JdbcClassSessionDao against the real akoma database; every test is rolled back.
 * Sessions are placed about ten years ahead on the TEST FIXTURE class type, so
 * they can never clash with the seeded 2025 sessions or with real bookings.
 * Times use UTC because PostgreSQL returns timestamptz values with offset +00:00,
 * and OffsetDateTime.equals compares the offset as well as the instant.
 */
class JdbcClassSessionDaoIntegrationTest extends DatabaseTestSupport {

    private ClassSessionDao sessions;
    private long trainerId;
    private long classTypeId;
    private OffsetDateTime slot;   // start of a free hour, far in the future
    private long roomId;           // a room created in this test's transaction (rolled back), AK014

    @BeforeEach
    void createDao() {
        sessions = new JdbcClassSessionDao(connection);
        trainerId = Long.parseLong(SETTINGS.require("AKOMA_DEMO_TRAINER_ID"));
        classTypeId = Long.parseLong(SETTINGS.require("AKOMA_DEMO_CLASS_TYPE_ID"));
        slot = OffsetDateTime.now(ZoneOffset.UTC).plusYears(10).truncatedTo(ChronoUnit.HOURS);
        try {
            roomId = TestRooms.create(connection);
        } catch (SQLException e) {
            throw new IllegalStateException("could not create the test room", e);
        }
    }

    private ClassSession inPerson(OffsetDateTime start, int capacity) {
        return ClassSession.newInPerson(classTypeId, trainerId, start, start.plusHours(1), capacity, roomId, actorStaffId);
    }

    private ClassSession saveInPerson(OffsetDateTime start) {
        return sessions.create(inPerson(start, 10));
    }

    private long anotherActiveTrainer() throws SQLException {
        try (PreparedStatement statement = connection.prepareStatement(
                "SELECT trainer_id FROM akoma.trainer WHERE is_active AND trainer_id <> ? ORDER BY trainer_id LIMIT 1")) {
            statement.setLong(1, trainerId);
            try (ResultSet row = statement.executeQuery()) {
                assertTrue(row.next(), "need a second active trainer");
                return row.getLong(1);
            }
        }
    }

    private void book(long memberId, long sessionId) throws SQLException {
        TestPlans.ensurePlanToday(connection, memberId, actorStaffId);   // PLN-09: a plan is needed to book (AK012)
        try (PreparedStatement statement = connection.prepareStatement(
                "INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (?, ?, ?)")) {
            statement.setLong(1, memberId);
            statement.setLong(2, sessionId);
            statement.setLong(3, actorStaffId);
            statement.executeUpdate();
        }
    }

    // ---------------- CREATE ----------------

    @Test
    @DisplayName("S01 create in person: id and created_at generated, status scheduled, no cancellation")
    void createInPerson() {
        ClassSession saved = saveInPerson(slot);
        assertNotNull(saved.id());
        assertNotNull(saved.createdAt());
        assertEquals(SessionStatus.SCHEDULED, saved.status());
        assertEquals(DeliveryMode.IN_PERSON, saved.deliveryMode());
        assertNull(saved.joinDetails());
        assertNull(saved.cancelledAt());
        assertNull(saved.cancelledByStaffId());
    }

    @Test
    @DisplayName("S02 create virtual: join details stored (the brief's coming change)")
    void createVirtual() {
        ClassSession saved = sessions.create(ClassSession.newVirtual(classTypeId, trainerId,
                slot, slot.plusHours(1), 30, "https://meet.example/akoma-it", actorStaffId));
        assertEquals(DeliveryMode.VIRTUAL, saved.deliveryMode());
        assertEquals("https://meet.example/akoma-it", saved.joinDetails());
    }

    // ---------------- READ ----------------

    @Test
    @DisplayName("S03 findById: returns exactly the row create returned (all 13 columns mapped)")
    void findByIdRoundTrip() {
        ClassSession saved = saveInPerson(slot);
        assertEquals(Optional.of(saved), sessions.findById(saved.id()));
    }

    @Test
    @DisplayName("S04 findById: unknown id gives an empty Optional")
    void findByIdUnknown() {
        assertTrue(sessions.findById(Long.MAX_VALUE).isEmpty());
    }

    @Test
    @DisplayName("S05 findStartingBetween: half-open window [from, to), ordered by start")
    void findStartingBetweenWindow() {
        ClassSession second = saveInPerson(slot.plusHours(2));
        ClassSession first = saveInPerson(slot);
        saveInPerson(slot.plusHours(4));                       // starts exactly at 'to': excluded

        List<ClassSession> found = sessions.findStartingBetween(slot, slot.plusHours(4));
        assertEquals(List.of(first, second), found);
    }

    // ---------------- UPDATE ----------------

    @Test
    @DisplayName("S06 update: new trainer, time and capacity stored; identity and creation unchanged")
    void updateSchedule() throws SQLException {
        ClassSession saved = saveInPerson(slot);
        ClassSession changed = saved
                .withTrainer(anotherActiveTrainer())
                .withSchedule(slot.plusHours(3), slot.plusHours(4))
                .withCapacity(15);

        assertTrue(sessions.update(changed));
        assertEquals(Optional.of(changed), sessions.findById(saved.id()));
    }

    @Test
    @DisplayName("S07 update: in person -> virtual with join details")
    void updateToVirtual() {
        ClassSession saved = saveInPerson(slot);
        ClassSession changed = saved.withDelivery(DeliveryMode.VIRTUAL, "https://meet.example/moved-online");

        assertTrue(sessions.update(changed));
        assertEquals(Optional.of(changed), sessions.findById(saved.id()));
    }

    @Test
    @DisplayName("S08 update: unknown id returns false")
    void updateUnknown() {
        ClassSession ghost = new ClassSession(Long.MAX_VALUE, classTypeId, trainerId, slot, slot.plusHours(1),
                10, DeliveryMode.IN_PERSON, null, SessionStatus.SCHEDULED, null, null, actorStaffId, null, null);
        assertFalse(sessions.update(ghost));
    }

    // ---------------- DELETE (real) - a session created by mistake ----------------

    @Test
    @DisplayName("S23 delete: a future, never-booked session is removed (real DELETE)")
    void deleteMistakeRemovesRow() {
        ClassSession saved = saveInPerson(slot);
        assertTrue(sessions.delete(saved.id()));
        assertTrue(sessions.findById(saved.id()).isEmpty());
    }

    @Test
    @DisplayName("S24 delete: audited with the acting staff member and the deleted values")
    void deleteIsAudited() throws SQLException {
        ClassSession saved = saveInPerson(slot);
        sessions.delete(saved.id());
        try (PreparedStatement statement = connection.prepareStatement(
                "SELECT changed_by_staff_id, (old_values ->> 'capacity')::int AS old_capacity, new_values IS NULL AS no_new "
                + "FROM akoma.audit_log WHERE entity_name = 'class_session' AND record_id = ? AND action = 'delete'")) {
            statement.setLong(1, saved.id());
            try (ResultSet row = statement.executeQuery()) {
                assertTrue(row.next(), "expected an audit row for the delete");
                assertEquals(actorStaffId, row.getLong("changed_by_staff_id"));
                assertEquals(saved.capacity(), row.getInt("old_capacity"));
                assertTrue(row.getBoolean("no_new"));
            }
        }
    }

    @Test
    @DisplayName("S25 delete: unknown id returns false")
    void deleteUnknown() {
        assertFalse(sessions.delete(Long.MAX_VALUE));
    }

    @Test
    @DisplayName("S26 delete refused once the session has a booking (AK009): it is history, cancel it instead")
    void deleteBookedRefused() throws SQLException {
        ClassSession saved = saveInPerson(slot);
        Member m = new JdbcMemberDao(connection).create(Member.newMember("IT member s26", uniqueEmail("s26"), null));
        book(m.id(), saved.id());
        BusinessRuleException e = assertThrows(BusinessRuleException.class, () -> sessions.delete(saved.id()));
        assertEquals("AK009", e.sqlState());
    }

    @Test
    @DisplayName("S27 delete refused for a cancelled session (AK009): cancelled is final")
    void deleteCancelledRefused() {
        ClassSession saved = saveInPerson(slot);
        sessions.cancel(saved.id(), actorStaffId);
        BusinessRuleException e = assertThrows(BusinessRuleException.class, () -> sessions.delete(saved.id()));
        assertEquals("AK009", e.sqlState());
    }

    // ---------------- CANCEL - the everyday "delete" of a session that is history ----------------

    @Test
    @DisplayName("S09 cancel: status cancelled, canceller and database time recorded, row kept")
    void cancelRecordsWhoAndWhen() {
        ClassSession saved = saveInPerson(slot);
        assertTrue(sessions.cancel(saved.id(), actorStaffId));

        ClassSession after = sessions.findById(saved.id()).orElseThrow();
        assertEquals(SessionStatus.CANCELLED, after.status());
        assertNotNull(after.cancelledAt());
        assertEquals(Long.valueOf(actorStaffId), after.cancelledByStaffId());
        assertEquals(saved.startsAt(), after.startsAt());
    }

    @Test
    @DisplayName("S10 cancel: unknown id returns false")
    void cancelUnknown() {
        assertFalse(sessions.cancel(Long.MAX_VALUE, actorStaffId));
    }

    @Test
    @DisplayName("S11 cancel: audited with the acting staff member")
    void cancelIsAudited() throws SQLException {
        ClassSession saved = saveInPerson(slot);
        sessions.cancel(saved.id(), actorStaffId);
        try (PreparedStatement statement = connection.prepareStatement(
                "SELECT changed_by_staff_id, new_values ->> 'status' AS new_status FROM akoma.audit_log "
                + "WHERE entity_name = 'class_session' AND record_id = ? AND action = 'update'")) {
            statement.setLong(1, saved.id());
            try (ResultSet row = statement.executeQuery()) {
                assertTrue(row.next(), "expected an audit row for the cancellation");
                assertEquals(actorStaffId, row.getLong("changed_by_staff_id"));
                assertEquals("cancelled", row.getString("new_status"));
            }
        }
    }

    // ---------------- business rules ----------------

    @Test
    @DisplayName("S12 cancelled session is final: second cancel refused (AK003)")
    void cancelTwiceRefused() {
        ClassSession saved = saveInPerson(slot);
        sessions.cancel(saved.id(), actorStaffId);
        BusinessRuleException e = assertThrows(BusinessRuleException.class,
                () -> sessions.cancel(saved.id(), actorStaffId));
        assertEquals("AK003", e.sqlState());
    }

    @Test
    @DisplayName("S13 cancelled session is final: update refused (AK003)")
    void updateCancelledRefused() {
        ClassSession saved = saveInPerson(slot);
        sessions.cancel(saved.id(), actorStaffId);
        BusinessRuleException e = assertThrows(BusinessRuleException.class,
                () -> sessions.update(saved.withCapacity(20)));
        assertEquals("AK003", e.sqlState());
    }

    @Test
    @DisplayName("S14 capacity cannot drop below active bookings (AK004, CAP-06)")
    void capacityBelowBookingsRefused() throws SQLException {
        ClassSession saved = sessions.create(inPerson(slot, 3));
        MemberDao members = new JdbcMemberDao(connection);
        for (String tag : List.of("s14a", "s14b")) {
            Member m = members.create(Member.newMember("IT member " + tag, uniqueEmail(tag), null));
            book(m.id(), saved.id());
        }
        BusinessRuleException e = assertThrows(BusinessRuleException.class,
                () -> sessions.update(saved.withCapacity(1)));
        assertEquals("AK004", e.sqlState());
    }

    @Test
    @DisplayName("S15 trainer double-booking refused by the exclusion constraint (23P01)")
    void overlappingSessionRefused() {
        saveInPerson(slot);
        ConstraintViolationException e = assertThrows(ConstraintViolationException.class,
                () -> saveInPerson(slot.plusMinutes(30)));
        assertEquals("23P01", e.sqlState());
    }

    @Test
    @DisplayName("S16 cancelling frees the trainer's slot (exclusion ignores cancelled sessions)")
    void cancelFreesSlot() {
        ClassSession saved = saveInPerson(slot);
        sessions.cancel(saved.id(), actorStaffId);
        assertNotNull(saveInPerson(slot).id());
    }

    // ---------------- invalid data ----------------

    @Test
    @DisplayName("S17 virtual without join details refused (23514, VIR-04)")
    void virtualWithoutJoinDetailsRefused() {
        ConstraintViolationException e = assertThrows(ConstraintViolationException.class,
                () -> sessions.create(ClassSession.newVirtual(classTypeId, trainerId,
                        slot, slot.plusHours(1), 10, null, actorStaffId)));
        assertEquals("23514", e.sqlState());
    }

    @Test
    @DisplayName("S18 in person with join details refused (23514, VIR-04)")
    void inPersonWithJoinDetailsRefused() {
        ClassSession bad = new ClassSession(null, classTypeId, trainerId, slot, slot.plusHours(1), 10,
                DeliveryMode.IN_PERSON, "https://should-not-be-here", SessionStatus.SCHEDULED,
                null, null, actorStaffId, null, roomId);   // with a room, so only the join-details check can refuse it
        ConstraintViolationException e = assertThrows(ConstraintViolationException.class,
                () -> sessions.create(bad));
        assertEquals("23514", e.sqlState());
    }

    @Test
    @DisplayName("S19 end before start refused (23514, SCH-03)")
    void endBeforeStartRefused() {
        ConstraintViolationException e = assertThrows(ConstraintViolationException.class,
                () -> sessions.create(ClassSession.newInPerson(classTypeId, trainerId,
                        slot, slot.minusMinutes(1), 10, roomId, actorStaffId)));
        assertEquals("23514", e.sqlState());
    }

    @Test
    @DisplayName("S20 capacity 0 refused (23514, CAP-05)")
    void zeroCapacityRefused() {
        ConstraintViolationException e = assertThrows(ConstraintViolationException.class,
                () -> sessions.create(inPerson(slot, 0)));
        assertEquals("23514", e.sqlState());
    }

    @Test
    @DisplayName("S21 unknown trainer refused by the foreign key (23503)")
    void unknownTrainerRefused() {
        ConstraintViolationException e = assertThrows(ConstraintViolationException.class,
                () -> sessions.create(ClassSession.newInPerson(classTypeId, Long.MAX_VALUE,
                        slot, slot.plusHours(1), 10, roomId, actorStaffId)));
        assertEquals("23503", e.sqlState());
    }

    @Test
    @DisplayName("S22 a session with an id is rejected in Java before any SQL is sent")
    void createWithIdRejected() {
        ClassSession withId = new ClassSession(5L, classTypeId, trainerId, slot, slot.plusHours(1), 10,
                DeliveryMode.IN_PERSON, null, SessionStatus.SCHEDULED, null, null, actorStaffId, null, null);
        assertThrows(IllegalArgumentException.class, () -> sessions.create(withId));
    }
}
