package com.akoma.fitness.model;

import java.time.OffsetDateTime;
import java.util.Locale;
import java.util.Objects;

/**
 * One row of {@code akoma.member} (db/schema/04_member.sql).
 *
 * <p>An immutable snapshot: changing a member means building a changed copy
 * and passing it to {@code MemberDao.update}. Business rules (email format,
 * phone format, anonymised members have no contact details) are enforced by
 * the database CHECK constraints, not repeated here.
 *
 * @param id        member_id; null until the database has generated it
 * @param fullName  full_name, NOT NULL
 * @param email     email, lower-case; null only for an anonymised member
 * @param phone     phone, optional
 * @param status    status: active | anonymised
 * @param createdAt created_at; set by the database (DEFAULT now()), null before insert
 */
public record Member(
        Long id,
        String fullName,
        String email,
        String phone,
        MemberStatus status,
        OffsetDateTime createdAt) {

    public Member {
        Objects.requireNonNull(fullName, "fullName is required (member.full_name is NOT NULL)");
        Objects.requireNonNull(status, "status is required (member.status is NOT NULL)");
    }

    /** A member not yet saved: no id, no creation time, status active. */
    public static Member newMember(String fullName, String email, String phone) {
        return new Member(null, fullName, normaliseEmail(email), phone, MemberStatus.ACTIVE, null);
    }

    /** Same member (same id, status, creation time) with new contact details. */
    public Member withContactDetails(String newFullName, String newEmail, String newPhone) {
        return new Member(id, newFullName, normaliseEmail(newEmail), newPhone, status, createdAt);
    }

    /**
     * Matches the schema rule CHECK (email = lower(btrim(email))). Public so
     * the DAO looks members up by email with exactly the same rule.
     * Locale.ROOT: lower-casing must not depend on the machine's language
     * (e.g. Turkish turns "I" into a dotless "i").
     */
    public static String normaliseEmail(String email) {
        return email == null ? null : email.strip().toLowerCase(Locale.ROOT);
    }
}
