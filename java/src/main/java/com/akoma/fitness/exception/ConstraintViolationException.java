package com.akoma.fitness.exception;

/**
 * The data broke a schema constraint (class 23): unique 23505, check 23514,
 * foreign key 23503, exclusion/overlap 23P01, not null 23502.
 * The caller supplied invalid data; retrying the same data will fail again.
 */
public class ConstraintViolationException extends DataAccessException {

    private static final long serialVersionUID = 1L;

    public ConstraintViolationException(String message, String sqlState, Throwable cause) {
        super(message, sqlState, cause);
    }
}
