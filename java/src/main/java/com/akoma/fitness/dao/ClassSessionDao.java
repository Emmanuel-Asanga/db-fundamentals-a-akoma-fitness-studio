package com.akoma.fitness.dao;

import com.akoma.fitness.model.ClassSession;

import java.time.OffsetDateTime;
import java.util.List;
import java.util.Optional;

/**
 * Data access for {@code akoma.class_session}.
 *
 * <p>Every method runs inside the caller's transaction, which must already
 * have identified the acting staff member (audit rule AUD-08).
 *
 * <p>"Delete" is {@link #cancel(long, long)}: sessions are never physically
 * deleted (SCH-05). Bookings of a cancelled session are left unchanged;
 * "cancelled by the studio" is derived from the session status (MODEL.md).
 */
public interface ClassSessionDao {

    /**
     * Inserts a new scheduled session and returns it as stored, with the
     * generated {@code id} and the database's {@code createdAt}.
     *
     * @throws IllegalArgumentException if {@code session.id()} is not null
     * @throws com.akoma.fitness.exception.ConstraintViolationException
     *         trainer already leads an overlapping session (23P01), unknown
     *         class type / trainer / staff (23503), ends before it starts,
     *         capacity below 1, virtual without join details or in person
     *         with them (23514)
     */
    ClassSession create(ClassSession session);

    /** The session with this id, or empty if there is none. */
    Optional<ClassSession> findById(long id);

    /**
     * Sessions starting in the half-open window {@code [from, to)}, ordered
     * by start time. Cancelled sessions are included (they are history).
     */
    List<ClassSession> findStartingBetween(OffsetDateTime from, OffsetDateTime to);

    /**
     * Updates the schedulable details of a session: trainer, start, end,
     * capacity, delivery mode and join details. Class type, status,
     * cancellation and creation columns are never changed here.
     *
     * @return true if updated, false if no session has that id
     * @throws IllegalArgumentException if {@code session.id()} is null
     * @throws com.akoma.fitness.exception.BusinessRuleException
     *         the session is cancelled (AK003), or capacity would fall below
     *         the active bookings (AK004)
     * @throws com.akoma.fitness.exception.ConstraintViolationException
     *         overlap (23P01), unknown trainer (23503), invalid values (23514)
     */
    boolean update(ClassSession session);

    /**
     * The "delete" of this entity: marks the session cancelled, records who
     * cancelled it, and lets the database set the time. Final.
     *
     * @param sessionId          the session to cancel
     * @param cancelledByStaffId the staff member cancelling it (FK to staff)
     * @return true if cancelled, false if no session has that id
     * @throws com.akoma.fitness.exception.BusinessRuleException
     *         the session is already cancelled (AK003)
     */
    boolean cancel(long sessionId, long cancelledByStaffId);
}
