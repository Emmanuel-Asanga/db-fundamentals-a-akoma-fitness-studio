package com.akoma.fitness.testsupport;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.SQLException;

/**
 * Test helper: since 2026-12-12 the database refuses a booking when the member
 * has no membership plan on the day it is made (PLN-09, SQLSTATE AK012).
 * Tests that create a fresh member and book them call this first.
 */
public final class TestPlans {

    // Adds an open PAY_AS_YOU_GO period from today (studio date) unless a period already COVERS today.
    // The guard uses the same test as trigger AK012 (13_booking_rules.sql): [start_date, end_date) contains today.
    private static final String ENSURE_PLAN_TODAY =
            "INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) "
            + "SELECT ?, plan_id, (now() AT TIME ZONE 'Africa/Accra')::date, ? "
            + "FROM akoma.membership_plan WHERE plan_code = 'PAY_AS_YOU_GO' "
            + "AND NOT EXISTS (SELECT 1 FROM akoma.membership_period WHERE member_id = ? "
            + "AND daterange(start_date, end_date, '[)') @> (now() AT TIME ZONE 'Africa/Accra')::date)";

    private TestPlans() {
    }

    /**
     * Gives {@code memberId} a plan from today, recorded by {@code staffId}, unless a period already covers today.
     * A member whose latest period starts after today cannot be given one: the database refuses a period that
     * starts before the latest start (AK006, AMB-35), and this helper lets that error through.
     */
    public static void ensurePlanToday(Connection connection, long memberId, long staffId) throws SQLException {
        try (PreparedStatement statement = connection.prepareStatement(ENSURE_PLAN_TODAY)) {
            statement.setLong(1, memberId);
            statement.setLong(2, staffId);
            statement.setLong(3, memberId);
            statement.executeUpdate();
        }
    }
}
