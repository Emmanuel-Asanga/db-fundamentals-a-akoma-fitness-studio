package com.akoma.fitness.exception;

/**
 * A database operation failed. Unchecked, so DAO interfaces stay free of
 * java.sql types and callers handle only what they can act on.
 * The original SQLException is always kept as the cause.
 */
public class DataAccessException extends RuntimeException {

    private static final long serialVersionUID = 1L;

    private final String sqlState;

    public DataAccessException(String message, String sqlState, Throwable cause) {
        super(message, cause);
        this.sqlState = sqlState;
    }

    /** PostgreSQL SQLSTATE (e.g. 23505, AK004), or null if not from the database. */
    public String sqlState() {
        return sqlState;
    }
}
