package com.akoma.fitness.model;

/**
 * An enum stored in a text column whose values are fixed by a CHECK constraint
 * (member.status, class_session.status, class_session.delivery_mode).
 *
 * <p>Writes the column-to-enum lookup once, instead of once per enum. Package-private:
 * callers still use each enum's own {@code dbValue()} and {@code fromDb(String)}.
 */
interface DbEnum {

    /** The exact text stored in the database column. */
    String dbValue();

    /** Maps a column value back to the enum; an unknown value is a bug, so fail loudly. */
    static <E extends Enum<E> & DbEnum> E fromDb(Class<E> type, String value) {
        for (E candidate : type.getEnumConstants()) {
            if (candidate.dbValue().equals(value)) {
                return candidate;
            }
        }
        throw new IllegalArgumentException("Unknown " + type.getSimpleName() + " in database: " + value);
    }
}
