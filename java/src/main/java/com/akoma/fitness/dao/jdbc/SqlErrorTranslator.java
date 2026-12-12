package com.akoma.fitness.dao.jdbc;

import com.akoma.fitness.exception.BusinessRuleException;
import com.akoma.fitness.exception.ConstraintViolationException;
import com.akoma.fitness.exception.DataAccessException;

import java.sql.SQLException;

/**
 * The ONE place that turns a SQLException into a meaningful exception,
 * using the SQLSTATE that PostgreSQL sends (never by parsing message text):
 * <ul>
 *   <li>class 23 (23505 unique, 23514 check, 23503 FK, 23P01 overlap) -> ConstraintViolationException</li>
 *   <li>AK001-AK011 (raised by the schema's business-rule triggers)        -> BusinessRuleException</li>
 *   <li>anything else                                                       -> DataAccessException</li>
 * </ul>
 * The original SQLException is kept as the cause, so no detail is lost.
 */
public final class SqlErrorTranslator {

    private SqlErrorTranslator() {
    }

    public static DataAccessException translate(String action, SQLException e) {
        String state = e.getSQLState();
        String message = action + " failed [SQLSTATE " + state + "]: " + e.getMessage();
        if (state != null && state.startsWith("23")) {
            return new ConstraintViolationException(message, state, e);
        }
        if (state != null && state.startsWith("AK")) {
            return new BusinessRuleException(message, state, e);
        }
        return new DataAccessException(message, state, e);
    }
}
