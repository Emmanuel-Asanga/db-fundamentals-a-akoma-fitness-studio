package com.akoma.fitness.model;

/** akoma.class_session.delivery_mode - CHECK (delivery_mode IN ('in_person', 'virtual')). */
public enum DeliveryMode implements DbEnum {
    IN_PERSON("in_person"),
    VIRTUAL("virtual");

    private final String dbValue;

    DeliveryMode(String dbValue) {
        this.dbValue = dbValue;
    }

    @Override
    public String dbValue() {
        return dbValue;
    }

    /** Maps a column value back to the enum; an unknown value is a bug, so fail loudly. */
    public static DeliveryMode fromDb(String value) {
        return DbEnum.fromDb(DeliveryMode.class, value);
    }
}
