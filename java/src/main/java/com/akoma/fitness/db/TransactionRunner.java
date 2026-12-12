package com.akoma.fitness.db;

import com.akoma.fitness.config.ConnectionFactory;
import com.akoma.fitness.dao.jdbc.SqlErrorTranslator;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.SQLException;
import java.util.Objects;

/**
 * Owns the Connection and the transaction for one unit of work.
 *
 * <p>For every call it:
 * <ol>
 *   <li>opens a new Connection (try-with-resources: closed on every path),</li>
 *   <li>turns autocommit OFF, so all statements form one transaction,</li>
 *   <li>identifies the acting staff member with akoma.set_actor_staff(?)
 *       (the audit trigger refuses changes without one: AK008),</li>
 *   <li>runs the work, which creates DAOs on that Connection,</li>
 *   <li>COMMITS if the work returned normally, ROLLS BACK on any exception
 *       and rethrows it, so a unit of work is all-or-nothing.</li>
 * </ol>
 *
 * <p>DAOs never commit, roll back or close: they only borrow the Connection.
 *
 * <p>Retries (caller contract). This runner never retries. It runs at the
 * server's default isolation level, READ COMMITTED (nothing in this layer
 * raises it; db/README.md). If PostgreSQL still aborts the transaction with a
 * serialization failure (SQLSTATE 40001) or a deadlock (40P01), the work has
 * already been rolled back and a DataAccessException is thrown whose
 * {@code sqlState()} names the cause. The caller may then call
 * {@code inTransaction} again: a retry re-runs the WHOLE unit of work from the
 * start, and is safe only if the work does nothing outside this transaction
 * (no e-mail sent, no file written). The same applies to a lock wait that
 * hit lock_timeout (55P03) or a statement cancelled by statement_timeout
 * (57014), both set by ConnectionFactory. A business-rule refusal (AK0xx,
 * BusinessRuleException) or a constraint violation (class 23,
 * ConstraintViolationException) is a final answer: retrying gives the same
 * refusal.
 */
public final class TransactionRunner {

    /** The work done inside one transaction. May use DAOs or plain JDBC on the given Connection. */
    @FunctionalInterface
    public interface Work<T> {
        T run(Connection connection) throws SQLException;
    }

    private static final String SET_ACTOR = "SELECT akoma.set_actor_staff(?)";

    private final ConnectionFactory connections;

    public TransactionRunner(ConnectionFactory connections) {
        this.connections = Objects.requireNonNull(connections, "connections");
    }

    /**
     * Runs {@code work} in one transaction on behalf of {@code actorStaffId}.
     *
     * @return what the work returned, after a successful commit
     * @throws com.akoma.fitness.exception.DataAccessException (or a subclass) for
     *         database failures, including an unknown/inactive actor (AK008);
     *         any other exception from the work is rethrown unchanged after rollback
     */
    public <T> T inTransaction(long actorStaffId, Work<T> work) {
        try (Connection connection = connections.open()) {          // closed whatever happens
            connection.setAutoCommit(false);
            try {
                setActor(connection, actorStaffId);
                T result = work.run(connection);
                connection.commit();                                  // only reached if nothing failed
                return result;
            } catch (SQLException e) {
                rollbackAfter(connection, e);
                throw SqlErrorTranslator.translate("transaction", e);
            } catch (RuntimeException | Error e) {
                rollbackAfter(connection, e);
                throw e;                                              // same exception the caller can catch
            }
        } catch (SQLException e) {
            // opening or setAutoCommit failed (nothing was committed), or close failed
            // (after a commit or a rollback has already completed)
            throw SqlErrorTranslator.translate("database connection", e);
        }
    }

    private static void setActor(Connection connection, long actorStaffId) throws SQLException {
        try (PreparedStatement statement = connection.prepareStatement(SET_ACTOR)) {
            statement.setLong(1, actorStaffId);
            statement.execute();
        }
    }

    /** Roll back; if even that fails, keep the ORIGINAL error and attach the rollback failure to it. */
    private static void rollbackAfter(Connection connection, Throwable original) {
        try {
            connection.rollback();
        } catch (SQLException rollbackFailure) {
            original.addSuppressed(rollbackFailure);
        }
    }
}
