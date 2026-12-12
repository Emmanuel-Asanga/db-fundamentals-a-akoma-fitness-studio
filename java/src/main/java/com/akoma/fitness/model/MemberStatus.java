package com.akoma.fitness.model;

/** akoma.member.status - CHECK (status IN ('active', 'anonymised')). */
public enum MemberStatus implements DbEnum {
    ACTIVE("active"),
    ANONYMISED("anonymised");

    private final String dbValue;

    MemberStatus(String dbValue) {
        this.dbValue = dbValue;
    }

    @Override
    public String dbValue() {
        return dbValue;
    }

    /** Maps a column value back to the enum; an unknown value is a bug, so fail loudly. */
    public static MemberStatus fromDb(String value) {
        return DbEnum.fromDb(MemberStatus.class, value);
    }
}
