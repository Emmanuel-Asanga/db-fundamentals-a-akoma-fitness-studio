package com.akoma.fitness.model;

/** akoma.class_session.status - CHECK (status IN ('scheduled', 'cancelled')). */
public enum SessionStatus {
    SCHEDULED("scheduled"),
    CANCELLED("cancelled");

    private final String dbValue;

    SessionStatus(String dbValue) {
        this.dbValue = dbValue;
    }

    /** The exact text stored in the database column. */
    public String dbValue() {
        return dbValue;
    }

    /** Maps a column value back to the enum; an unknown value is a bug, so fail loudly. */
    public static SessionStatus fromDb(String value) {
        for (SessionStatus candidate : values()) {
            if (candidate.dbValue.equals(value)) {
                return candidate;
            }
        }
        throw new IllegalArgumentException("Unknown SessionStatus in database: " + value);
    }
}
