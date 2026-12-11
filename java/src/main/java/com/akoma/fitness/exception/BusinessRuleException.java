package com.akoma.fitness.exception;

/**
 * A business rule enforced by a schema trigger refused the change
 * (SQLSTATE AK001-AK009, see db/README.md section 4), e.g. AK003 a cancelled
 * session cannot change, AK004 capacity below active bookings, AK006 an
 * anonymised member cannot change, AK008 no identifiable actor.
 */
public class BusinessRuleException extends DataAccessException {

    private static final long serialVersionUID = 1L;

    public BusinessRuleException(String message, String sqlState, Throwable cause) {
        super(message, sqlState, cause);
    }
}
