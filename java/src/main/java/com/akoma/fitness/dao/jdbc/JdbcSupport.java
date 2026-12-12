package com.akoma.fitness.dao.jdbc;

import com.akoma.fitness.exception.DataAccessException;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.Optional;

/**
 * The shared JDBC plumbing for all DAOs, so that statement handling, result
 * reading, resource closing and error translation are written exactly once.
 *
 * <p>Resource ownership:
 * <ul>
 *   <li>PreparedStatement and ResultSet are created AND closed here (try-with-resources).</li>
 *   <li>The Connection is NOT owned here: it belongs to the caller's transaction
 *       and is never closed, committed or rolled back by a DAO.</li>
 * </ul>
 *
 * <p>Every statement is a PreparedStatement; values only ever reach the
 * database through the {@link Binder}, never by building SQL text.
 */
final class JdbcSupport {

    /** Sets the ? parameters of a statement, in order. */
    @FunctionalInterface
    interface Binder {
        void bind(PreparedStatement statement) throws SQLException;
    }

    /** Turns the CURRENT row of a ResultSet into one object (must not call next()). */
    @FunctionalInterface
    interface RowMapper<T> {
        T map(ResultSet row) throws SQLException;
    }

    static final Binder NO_PARAMETERS = statement -> { };

    private final Connection connection;

    JdbcSupport(Connection connection) {
        this.connection = Objects.requireNonNull(connection, "connection");
    }

    /** At most one row (by primary key, unique column, or INSERT ... RETURNING). */
    <T> Optional<T> queryOne(String action, String sql, Binder binder, RowMapper<T> mapper) {
        try (PreparedStatement statement = connection.prepareStatement(sql)) {
            binder.bind(statement);
            try (ResultSet rows = statement.executeQuery()) {
                if (!rows.next()) {
                    return Optional.empty();
                }
                T result = mapper.map(rows);
                if (rows.next()) {
                    throw new DataAccessException(action + " returned more than one row", null, null);
                }
                return Optional.of(result);
            }
        } catch (SQLException e) {
            throw SqlErrorTranslator.translate(action, e);
        }
    }

    /** Zero or more rows, in the order the SQL returns them. Never null. */
    <T> List<T> queryList(String action, String sql, Binder binder, RowMapper<T> mapper) {
        try (PreparedStatement statement = connection.prepareStatement(sql)) {
            binder.bind(statement);
            try (ResultSet rows = statement.executeQuery()) {
                List<T> results = new ArrayList<>();
                while (rows.next()) {
                    results.add(mapper.map(rows));
                }
                return results;
            }
        } catch (SQLException e) {
            throw SqlErrorTranslator.translate(action, e);
        }
    }

    /** INSERT/UPDATE/DELETE without RETURNING; returns how many rows changed. */
    int update(String action, String sql, Binder binder) {
        try (PreparedStatement statement = connection.prepareStatement(sql)) {
            binder.bind(statement);
            return statement.executeUpdate();
        } catch (SQLException e) {
            throw SqlErrorTranslator.translate(action, e);
        }
    }
}
