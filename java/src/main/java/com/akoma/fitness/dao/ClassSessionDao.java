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
 * <p>Two kinds of delete, because the business has two situations:
 * <ul>
 *   <li>{@link #delete(long)} - a real SQL DELETE, for a session created by
 *       mistake: still scheduled, not started and never booked. Nothing that
 *       the business needs is lost, and the database audits the delete.</li>
 *   <li>{@link #cancel(long, long)} - the everyday "delete" of a session that
 *       is already history (booked, started or cancelled). The row is kept so
 *       Q1/Q2 and booking disputes stay answerable (SCH-05). Bookings of a
 *       cancelled session are left unchanged; "cancelled by the studio" is
 *       derived from the session status (MODEL.md).</li>
 * </ul>
 * The database decides which one is allowed (trg_class_session_delete_rules),
 * so a delete of a session that is history is refused with AK009 whatever the
 * caller does.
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
     * capacity, delivery mode, join details and room. Class type, status,
     * cancellation and creation columns are never changed here.
     *
     * @return true if updated, false if no session has that id
     * @throws IllegalArgumentException if {@code session.id()} is null
     * @throws com.akoma.fitness.exception.BusinessRuleException
     *         the session is cancelled or has already started - a class that
     *         has started is history (AK003), the new start is in the past
     *         (AK003), capacity would fall below the active bookings (AK004),
     *         or the new trainer is not active (AK010)
     * @throws com.akoma.fitness.exception.ConstraintViolationException
     *         overlap (23P01), unknown trainer (23503), invalid values (23514)
     */
    boolean update(ClassSession session);

    /**
     * The everyday "delete" of a session that is history: marks it cancelled, records who
     * cancelled it, and lets the database set the time (a trigger stamps now(), whatever
     * the client sends). Final.
     *
     * @param sessionId          the session to cancel
     * @param cancelledByStaffId the staff member cancelling it (FK to staff)
     * @return true if cancelled, false if no session has that id
     * @throws com.akoma.fitness.exception.BusinessRuleException
     *         the session is already cancelled (AK003)
     */
    boolean cancel(long sessionId, long cancelledByStaffId);

    /**
     * Physically deletes a session created by mistake. The database allows it
     * only while the session is scheduled, has not started and has never had a
     * booking (active or cancelled); it writes an audit row naming the acting
     * staff member and keeping the deleted values.
     *
     * @param sessionId the session to delete
     * @return true if deleted, false if no session has that id
     * @throws com.akoma.fitness.exception.BusinessRuleException
     *         the session is history - booked, started or cancelled (AK009);
     *         use {@link #cancel(long, long)} instead
     */
    boolean delete(long sessionId);
}
