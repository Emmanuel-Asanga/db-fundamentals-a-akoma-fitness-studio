package com.akoma.fitness.exception;

/**
 * A business rule enforced by a schema trigger refused the change
 * (SQLSTATE AK001-AK010, see db/README.md section 4), e.g. AK003 a cancelled
 * session cannot change, AK004 capacity below active bookings, AK006 an
 * anonymised member cannot change, AK008 no identifiable actor, AK010 the
 * trainer is not active.
 */
public class BusinessRuleException extends DataAccessException {

    private static final long serialVersionUID = 1L;

    public BusinessRuleException(String message, String sqlState, Throwable cause) {
        super(message, sqlState, cause);
    }
}
