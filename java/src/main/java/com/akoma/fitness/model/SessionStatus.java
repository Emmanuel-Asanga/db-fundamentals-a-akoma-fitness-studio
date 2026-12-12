package com.akoma.fitness.model;

/** akoma.class_session.status - CHECK (status IN ('scheduled', 'cancelled')). */
public enum SessionStatus implements DbEnum {
    SCHEDULED("scheduled"),
    CANCELLED("cancelled");

    private final String dbValue;

    SessionStatus(String dbValue) {
        this.dbValue = dbValue;
    }

    @Override
    public String dbValue() {
        return dbValue;
    }

    /** Maps a column value back to the enum; an unknown value is a bug, so fail loudly. */
    public static SessionStatus fromDb(String value) {
        return DbEnum.fromDb(SessionStatus.class, value);
    }
}
