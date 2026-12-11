package com.akoma.fitness.db;

import com.akoma.fitness.config.ConnectionFactory;
import com.akoma.fitness.config.DatabaseConfig;
import com.akoma.fitness.config.EnvSettings;
import com.akoma.fitness.dao.MemberDao;
import com.akoma.fitness.dao.jdbc.JdbcMemberDao;
import com.akoma.fitness.exception.BusinessRuleException;
import com.akoma.fitness.exception.ConstraintViolationException;
import com.akoma.fitness.model.Member;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import java.nio.file.Path;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertSame;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * TransactionRunner against the real database. No test commits a data change:
 * failing units of work roll back, successful ones only read.
 */
class TransactionRunnerIntegrationTest {

    private static final EnvSettings SETTINGS = EnvSettings.load(Path.of(".env"));
    private static final TransactionRunner RUNNER =
            new TransactionRunner(new ConnectionFactory(DatabaseConfig.from(SETTINGS)));
    private static final long ACTOR = Long.parseLong(SETTINGS.require("AKOMA_DEMO_ACTOR_STAFF_ID"));

    private static String uniqueEmail(String tag) {
        return "it." + tag + "." + System.nanoTime() + "@akoma.test";
    }

    private static boolean memberExists(String email) {
        return RUNNER.inTransaction(ACTOR, c -> new JdbcMemberDao(c).findByEmail(email).isPresent());
    }

    @Test
    @DisplayName("T01 the actor is set inside the transaction (audit context)")
    void actorVisibleInsideWork() {
        long seen = RUNNER.inTransaction(ACTOR, c -> {
            try (PreparedStatement s = c.prepareStatement("SELECT akoma.current_actor_staff_id()");
                 ResultSet r = s.executeQuery()) {
                r.next();
                return r.getLong(1);
            }
        });
        assertEquals(ACTOR, seen);
    }

    @Test
    @DisplayName("T02 autocommit is off inside the work")
    void autocommitOff() {
        assertFalse(RUNNER.inTransaction(ACTOR, Connection::getAutoCommit));
    }

    @Test
    @DisplayName("T03 the Connection is closed after a successful unit of work")
    void connectionClosedAfterSuccess() throws Exception {
        AtomicReference<Connection> used = new AtomicReference<>();
        RUNNER.inTransaction(ACTOR, c -> { used.set(c); return null; });
        assertTrue(used.get().isClosed());
    }

    @Test
    @DisplayName("T04 an exception rolls back: the member created before it is NOT saved; same exception rethrown")
    void exceptionRollsBack() throws Exception {
        String email = uniqueEmail("t04");
        IllegalStateException failure = new IllegalStateException("simulated failure after the insert");
        AtomicReference<Connection> used = new AtomicReference<>();

        IllegalStateException thrown = assertThrows(IllegalStateException.class, () ->
                RUNNER.inTransaction(ACTOR, c -> {
                    used.set(c);
                    new JdbcMemberDao(c).create(Member.newMember("IT t04", email, null));
                    throw failure;
                }));

        assertSame(failure, thrown);
        assertTrue(used.get().isClosed(), "connection must be closed on the failure path too");
        assertFalse(memberExists(email), "rolled back: the insert must not be visible");
    }

    @Test
    @DisplayName("T05 all-or-nothing: a constraint error on the 2nd insert undoes the 1st")
    void atomicUnitOfWork() {
        String email = uniqueEmail("t05");
        assertThrows(ConstraintViolationException.class, () ->
                RUNNER.inTransaction(ACTOR, c -> {
                    MemberDao members = new JdbcMemberDao(c);
                    members.create(Member.newMember("IT t05 first", email, null));
                    members.create(Member.newMember("IT t05 duplicate", email, null));   // 23505
                    return null;
                }));
        assertFalse(memberExists(email));
    }

    @Test
    @DisplayName("T06 unknown actor is refused (AK008) and the work never runs")
    void unknownActorRefused() {
        AtomicBoolean ran = new AtomicBoolean(false);
        BusinessRuleException e = assertThrows(BusinessRuleException.class, () ->
                RUNNER.inTransaction(Long.MAX_VALUE, c -> { ran.set(true); return null; }));
        assertEquals("AK008", e.sqlState());
        assertFalse(ran.get());
    }

    @Test
    @DisplayName("T07 the app login cannot act as the system (Legacy import) identity (AK008)")
    void systemIdentityRefused() {
        long systemStaffId = RUNNER.inTransaction(ACTOR, c -> {
            try (PreparedStatement s = c.prepareStatement("SELECT staff_id FROM akoma.staff WHERE role = 'system'");
                 ResultSet r = s.executeQuery()) {
                r.next();
                return r.getLong(1);
            }
        });
        BusinessRuleException e = assertThrows(BusinessRuleException.class, () ->
                RUNNER.inTransaction(systemStaffId, c -> null));
        assertEquals("AK008", e.sqlState());
    }
}
