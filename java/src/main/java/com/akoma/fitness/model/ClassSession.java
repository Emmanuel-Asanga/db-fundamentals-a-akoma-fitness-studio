package com.akoma.fitness.model;

import java.time.OffsetDateTime;
import java.util.Objects;

/**
 * One row of {@code akoma.class_session} (db/schema/09_class_session.sql).
 *
 * <p>Foreign keys are kept as ids, exactly like the row: the DAO maps one
 * table and never loads related objects. Business rules (ends after starts,
 * capacity >= 1, join details only for virtual, no overlapping sessions per
 * trainer or room, capacity not below active bookings) are enforced by the database.
 *
 * @param id                  session_id; null until generated
 * @param classTypeId         class_type_id (FK, NOT NULL)
 * @param trainerId           trainer_id (FK, NOT NULL)
 * @param startsAt            starts_at, absolute instant
 * @param endsAt              ends_at, absolute instant
 * @param capacity            places for this session
 * @param deliveryMode        in_person | virtual
 * @param joinDetails         link/access code; required for virtual, null for in person
 * @param status              scheduled | cancelled
 * @param cancelledAt         set when cancelled, otherwise null
 * @param cancelledByStaffId  set when cancelled, otherwise null
 * @param createdByStaffId    who scheduled it (FK, NOT NULL)
 * @param createdAt           set by the database, null before insert
 * @param roomId              room_id (FK): in person only, null for virtual. A new scheduled
 *                            in-person session must name an active room (AK014, AMB-01);
 *                            sessions migrated without one keep null. The database refuses
 *                            a room that is already booked for an overlapping session
 *                            (ex_class_session_room_no_overlap)
 */
public record ClassSession(
        Long id,
        long classTypeId,
        long trainerId,
        OffsetDateTime startsAt,
        OffsetDateTime endsAt,
        int capacity,
        DeliveryMode deliveryMode,
        String joinDetails,
        SessionStatus status,
        OffsetDateTime cancelledAt,
        Long cancelledByStaffId,
        long createdByStaffId,
        OffsetDateTime createdAt,
        Long roomId) {

    public ClassSession {
        Objects.requireNonNull(startsAt, "startsAt is required");
        Objects.requireNonNull(endsAt, "endsAt is required");
        Objects.requireNonNull(deliveryMode, "deliveryMode is required (no default on purpose, schema Q4)");
        Objects.requireNonNull(status, "status is required");
    }

    /** A new in-person session in room {@code roomId}, not yet saved (the database requires the room, AK014). */
    public static ClassSession newInPerson(long classTypeId, long trainerId,
                                           OffsetDateTime startsAt, OffsetDateTime endsAt,
                                           int capacity, long roomId, long createdByStaffId) {
        return new ClassSession(null, classTypeId, trainerId, startsAt, endsAt, capacity,
                DeliveryMode.IN_PERSON, null, SessionStatus.SCHEDULED, null, null, createdByStaffId, null, roomId);
    }

    /** A new virtual session (the brief's coming change), not yet saved. */
    public static ClassSession newVirtual(long classTypeId, long trainerId,
                                          OffsetDateTime startsAt, OffsetDateTime endsAt,
                                          int capacity, String joinDetails, long createdByStaffId) {
        return new ClassSession(null, classTypeId, trainerId, startsAt, endsAt, capacity,
                DeliveryMode.VIRTUAL, joinDetails, SessionStatus.SCHEDULED, null, null, createdByStaffId, null, null);
    }

    /** Same session moved to a new time slot. */
    public ClassSession withSchedule(OffsetDateTime newStartsAt, OffsetDateTime newEndsAt) {
        return new ClassSession(id, classTypeId, trainerId, newStartsAt, newEndsAt, capacity,
                deliveryMode, joinDetails, status, cancelledAt, cancelledByStaffId, createdByStaffId, createdAt, roomId);
    }

    /** Same session with a different number of places. */
    public ClassSession withCapacity(int newCapacity) {
        return new ClassSession(id, classTypeId, trainerId, startsAt, endsAt, newCapacity,
                deliveryMode, joinDetails, status, cancelledAt, cancelledByStaffId, createdByStaffId, createdAt, roomId);
    }

    /**
     * Same session switched between in person and virtual (joinDetails null for in person).
     * Going virtual drops the room (a virtual session has none); going in person keeps the
     * current room, so add {@link #withRoom(Long)} when the session had none (AK014 otherwise).
     */
    public ClassSession withDelivery(DeliveryMode newMode, String newJoinDetails) {
        Long newRoomId = newMode == DeliveryMode.VIRTUAL ? null : roomId;
        return new ClassSession(id, classTypeId, trainerId, startsAt, endsAt, capacity,
                newMode, newJoinDetails, status, cancelledAt, cancelledByStaffId, createdByStaffId, createdAt, newRoomId);
    }

    /** Same session held in a different room (null = no room; a virtual session must have none). */
    public ClassSession withRoom(Long newRoomId) {
        return new ClassSession(id, classTypeId, trainerId, startsAt, endsAt, capacity,
                deliveryMode, joinDetails, status, cancelledAt, cancelledByStaffId, createdByStaffId, createdAt, newRoomId);
    }

    /** Same session led by a different trainer. */
    public ClassSession withTrainer(long newTrainerId) {
        return new ClassSession(id, classTypeId, newTrainerId, startsAt, endsAt, capacity,
                deliveryMode, joinDetails, status, cancelledAt, cancelledByStaffId, createdByStaffId, createdAt, roomId);
    }
}
