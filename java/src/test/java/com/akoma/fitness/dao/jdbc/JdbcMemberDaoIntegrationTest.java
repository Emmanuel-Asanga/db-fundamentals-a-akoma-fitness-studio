package com.akoma.fitness.dao.jdbc;

import com.akoma.fitness.dao.MemberDao;
import com.akoma.fitness.exception.BusinessRuleException;
import com.akoma.fitness.exception.ConstraintViolationException;
import com.akoma.fitness.model.Member;
import com.akoma.fitness.model.MemberStatus;
import com.akoma.fitness.testsupport.TestPlans;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.List;
import java.util.Optional;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/** JdbcMemberDao against the real akoma database; every test is rolled back. */
class JdbcMemberDaoIntegrationTest extends DatabaseTestSupport {

    private MemberDao members;

    @BeforeEach
    void createDao() {
        members = new JdbcMemberDao(connection);
    }

    private Member saveNewMember(String tag) {
        return members.create(Member.newMember("IT member " + tag, uniqueEmail(tag), "0244000000"));
    }

    // ---------------- CREATE ----------------

    @Test
    @DisplayName("M01 create: database generates id and created_at, defaults status to active")
    void createReturnsGeneratedValues() {
        Member saved = saveNewMember("m01");
        assertNotNull(saved.id());
        assertNotNull(saved.createdAt());
        assertEquals(MemberStatus.ACTIVE, saved.status());
    }

    @Test
    @DisplayName("M02 create: email is normalised (trim + lower case) before it reaches the CHECK")
    void createNormalisesEmail() {
        String email = uniqueEmail("m02");
        Member saved = members.create(Member.newMember("IT member m02", "  " + email.toUpperCase() + " ", null));
        assertEquals(email, saved.email());
        assertNull(saved.phone());
    }

    @Test
    @DisplayName("M03 create: the insert is audited with the transaction's acting staff member")
    void createIsAudited() throws SQLException {
        Member saved = saveNewMember("m03");
        try (PreparedStatement statement = connection.prepareStatement(
                "SELECT action, changed_by_staff_id FROM akoma.audit_log "
                + "WHERE entity_name = 'member' AND record_id = ?")) {
            statement.setLong(1, saved.id());
            try (ResultSet row = statement.executeQuery()) {
                assertTrue(row.next(), "expected an audit row");
                assertEquals("insert", row.getString("action"));
                assertEquals(actorStaffId, row.getLong("changed_by_staff_id"));
            }
        }
    }

    // ---------------- READ ----------------

    @Test
    @DisplayName("M04 findById: returns exactly the row create returned (ResultSet mapping round trip)")
    void findByIdRoundTrip() {
        Member saved = saveNewMember("m04");
        assertEquals(Optional.of(saved), members.findById(saved.id()));
    }

    @Test
    @DisplayName("M05 findById: unknown id gives an empty Optional, not null or an exception")
    void findByIdUnknown() {
        assertTrue(members.findById(Long.MAX_VALUE).isEmpty());
    }

    @Test
    @DisplayName("M06 findByEmail: matches regardless of case and surrounding spaces")
    void findByEmailNormalised() {
        Member saved = saveNewMember("m06");
        assertEquals(Optional.of(saved), members.findByEmail("  " + saved.email().toUpperCase() + "  "));
    }

    @Test
    @DisplayName("M07 findByEmail: an SQL-injection attempt is treated as a plain value")
    void findByEmailInjectionAttempt() {
        saveNewMember("m07");
        assertTrue(members.findByEmail("x' OR '1'='1").isEmpty());
    }

    @Test
    @DisplayName("M08 findAll: includes the new member and is ordered by id")
    void findAllOrdered() {
        Member saved = saveNewMember("m08");
        List<Member> all = members.findAll();
        assertTrue(all.contains(saved));
        for (int i = 1; i < all.size(); i++) {
            assertTrue(all.get(i - 1).id() < all.get(i).id(), "not ordered by id at index " + i);
        }
    }

    // ---------------- UPDATE ----------------

    @Test
    @DisplayName("M09 update: new contact details are stored; id, status and created_at unchanged")
    void updateChangesContactDetails() {
        Member saved = saveNewMember("m09");
        Member changed = saved.withContactDetails("IT member m09 renamed", uniqueEmail("m09b"), "+233244111222");

        assertTrue(members.update(changed));
        assertEquals(Optional.of(changed), members.findById(saved.id()));
    }

    @Test
    @DisplayName("M10 update: unknown id returns false")
    void updateUnknown() {
        Member ghost = new Member(Long.MAX_VALUE, "Nobody", uniqueEmail("m10"), null, MemberStatus.ACTIVE, null);
        assertFalse(members.update(ghost));
    }

    // ---------------- DELETE = ANONYMISE ----------------

    @Test
    @DisplayName("M11 anonymise: personal details removed, status anonymised, row kept")
    void anonymiseRemovesPersonalDetails() {
        Member saved = saveNewMember("m11");
        assertTrue(members.anonymise(saved.id()));

        Member after = members.findById(saved.id()).orElseThrow();
        assertEquals("Anonymised member", after.fullName());
        assertNull(after.email());
        assertNull(after.phone());
        assertEquals(MemberStatus.ANONYMISED, after.status());
        assertEquals(saved.createdAt(), after.createdAt());
    }

    @Test
    @DisplayName("M12 anonymise: unknown id returns false")
    void anonymiseUnknown() {
        assertFalse(members.anonymise(Long.MAX_VALUE));
    }

    // ---------------- business rules and invalid data ----------------

    @Test
    @DisplayName("M13 anonymised member is final: a second anonymise is refused (AK006)")
    void anonymiseTwiceRefused() {
        Member saved = saveNewMember("m13");
        members.anonymise(saved.id());
        BusinessRuleException e = assertThrows(BusinessRuleException.class, () -> members.anonymise(saved.id()));
        assertEquals("AK006", e.sqlState());
    }

    @Test
    @DisplayName("M14 anonymised member is final: updating contact details is refused (AK006)")
    void updateAfterAnonymiseRefused() {
        Member saved = saveNewMember("m14");
        members.anonymise(saved.id());
        Member attempt = saved.withContactDetails("Back again", uniqueEmail("m14b"), null);
        BusinessRuleException e = assertThrows(BusinessRuleException.class, () -> members.update(attempt));
        assertEquals("AK006", e.sqlState());
    }

    @Test
    @DisplayName("M15 duplicate email is refused by uq_member_email (23505)")
    void duplicateEmailRefused() {
        Member saved = saveNewMember("m15");
        ConstraintViolationException e = assertThrows(ConstraintViolationException.class,
                () -> members.create(Member.newMember("Copy", saved.email(), null)));
        assertEquals("23505", e.sqlState());
    }

    @Test
    @DisplayName("M16 invalid email format is refused by ck_member_email_format (23514)")
    void invalidEmailRefused() {
        ConstraintViolationException e = assertThrows(ConstraintViolationException.class,
                () -> members.create(Member.newMember("Bad email", "not-an-email", null)));
        assertEquals("23514", e.sqlState());
    }

    @Test
    @DisplayName("M17 invalid phone format is refused by ck_member_phone_format (23514)")
    void invalidPhoneRefused() {
        ConstraintViolationException e = assertThrows(ConstraintViolationException.class,
                () -> members.create(Member.newMember("Bad phone", uniqueEmail("m17"), "12ab")));
        assertEquals("23514", e.sqlState());
    }

    @Test
    @DisplayName("M18 a member with an id is rejected in Java before any SQL is sent")
    void createWithIdRejected() {
        Member withId = new Member(999L, "Has id", uniqueEmail("m18"), null, MemberStatus.ACTIVE, null);
        assertThrows(IllegalArgumentException.class, () -> members.create(withId));
    }

    @Test
    @DisplayName("M19 a change without an identified actor is refused by the audit trigger (AK008)")
    void createWithoutActorRefused() throws SQLException {
        try (Connection noActor = CONNECTIONS.open()) {
            noActor.setAutoCommit(false);
            try {
                MemberDao dao = new JdbcMemberDao(noActor);
                BusinessRuleException e = assertThrows(BusinessRuleException.class,
                        () -> dao.create(Member.newMember("No actor", uniqueEmail("m19"), null)));
                assertEquals("AK008", e.sqlState());
            } finally {
                noActor.rollback();
            }
        }
    }

    // ---------------- DELETE (AMB-47, 2026-12-12) ----------------

    @Test
    @DisplayName("M18 delete: a member created by mistake is really deleted, and the delete is audited")
    void deleteMistakenMember() throws SQLException {
        Member saved = saveNewMember("m18");
        assertTrue(members.delete(saved.id()));
        assertEquals(Optional.empty(), members.findById(saved.id()));
        try (PreparedStatement statement = connection.prepareStatement(
                "SELECT changed_by_staff_id FROM akoma.audit_log "
                + "WHERE entity_name = 'member' AND record_id = ? AND action = 'delete'")) {
            statement.setLong(1, saved.id());
            try (ResultSet row = statement.executeQuery()) {
                assertTrue(row.next(), "expected an audit row for the delete");
                assertEquals(actorStaffId, row.getLong("changed_by_staff_id"));
            }
        }
    }

    @Test
    @DisplayName("M19 delete: unknown id returns false")
    void deleteUnknown() {
        assertFalse(members.delete(Long.MAX_VALUE));
    }

    @Test
    @DisplayName("M20 delete: a member with plan history is history - refused (AK009), row kept")
    void deleteMemberWithHistoryRefused() throws SQLException {
        Member saved = saveNewMember("m20");
        TestPlans.ensurePlanToday(connection, saved.id(), actorStaffId);
        BusinessRuleException e = assertThrows(BusinessRuleException.class, () -> members.delete(saved.id()));
        assertEquals("AK009", e.sqlState());
    }

    @Test
    @DisplayName("M21 delete: an anonymised member is history - refused (AK009)")
    void deleteAnonymisedRefused() {
        Member saved = saveNewMember("m21");
        members.anonymise(saved.id());
        BusinessRuleException e = assertThrows(BusinessRuleException.class, () -> members.delete(saved.id()));
        assertEquals("AK009", e.sqlState());
    }

    @Test
    @DisplayName("M22 test helper: a CLOSED period that covers today counts as a plan today (same test as AK012)")
    void ensurePlanTodayAcceptsClosedPeriodCoveringToday() throws SQLException {
        Member saved = saveNewMember("m22");
        // [today, today + 30): ended, but still covers today. The old guard looked only for end_date IS NULL,
        // added an open period from today, and the period no-overlap rule refused it (23P01).
        try (PreparedStatement statement = connection.prepareStatement(
                "INSERT INTO akoma.membership_period (member_id, plan_id, start_date, end_date, recorded_by_staff_id) "
                + "SELECT ?, plan_id, (now() AT TIME ZONE 'Africa/Accra')::date, "
                + "(now() AT TIME ZONE 'Africa/Accra')::date + 30, ? "
                + "FROM akoma.membership_plan WHERE plan_code = 'PAY_AS_YOU_GO'")) {
            statement.setLong(1, saved.id());
            statement.setLong(2, actorStaffId);
            assertEquals(1, statement.executeUpdate());
        }
        TestPlans.ensurePlanToday(connection, saved.id(), actorStaffId);
        try (PreparedStatement statement = connection.prepareStatement(
                "SELECT count(*) FROM akoma.membership_period WHERE member_id = ?")) {
            statement.setLong(1, saved.id());
            try (ResultSet row = statement.executeQuery()) {
                assertTrue(row.next());
                assertEquals(1, row.getLong(1), "the covering period was recognised, so no second period was added");
            }
        }
    }
}
