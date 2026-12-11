package com.akoma.fitness.model;

/** akoma.class_session.delivery_mode - CHECK (delivery_mode IN ('in_person', 'virtual')). */
public enum DeliveryMode {
    IN_PERSON("in_person"),
    VIRTUAL("virtual");

    private final String dbValue;

    DeliveryMode(String dbValue) {
        this.dbValue = dbValue;
    }

    /** The exact text stored in the database column. */
    public String dbValue() {
        return dbValue;
    }

    /** Maps a column value back to the enum; an unknown value is a bug, so fail loudly. */
    public static DeliveryMode fromDb(String value) {
        for (DeliveryMode candidate : values()) {
            if (candidate.dbValue.equals(value)) {
                return candidate;
            }
        }
        throw new IllegalArgumentException("Unknown DeliveryMode in database: " + value);
    }
}
