package com.akoma.fitness.model;

/** akoma.member.status - CHECK (status IN ('active', 'anonymised')). */
public enum MemberStatus {
    ACTIVE("active"),
    ANONYMISED("anonymised");

    private final String dbValue;

    MemberStatus(String dbValue) {
        this.dbValue = dbValue;
    }

    /** The exact text stored in the database column. */
    public String dbValue() {
        return dbValue;
    }

    /** Maps a column value back to the enum; an unknown value is a bug, so fail loudly. */
    public static MemberStatus fromDb(String value) {
        for (MemberStatus candidate : values()) {
            if (candidate.dbValue.equals(value)) {
                return candidate;
            }
        }
        throw new IllegalArgumentException("Unknown MemberStatus in database: " + value);
    }
}
