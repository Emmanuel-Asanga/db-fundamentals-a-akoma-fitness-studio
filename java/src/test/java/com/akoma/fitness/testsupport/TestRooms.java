package com.akoma.fitness.testsupport;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.UUID;

/**
 * Test helper: since the evaluation of 2026-12-12 the database refuses a new
 * scheduled in-person session that names no room (AMB-01, SQLSTATE AK014).
 * Tests that create in-person sessions call this for a room of their own, so
 * two test sessions never meet in one room by accident (23P01 on the room).
 * The room is created in the caller's transaction: rolled back with it in the
 * rolled-back DAO tests, kept only in the throw-away akoma_verify otherwise.
 */
public final class TestRooms {

    private static final String CREATE_ROOM = "INSERT INTO akoma.room (name) VALUES (?) RETURNING room_id";

    private TestRooms() {
    }

    /** Creates a new active room with a unique name and returns its id (the connection must have an actor set). */
    public static long create(Connection connection) throws SQLException {
        try (PreparedStatement statement = connection.prepareStatement(CREATE_ROOM)) {
            statement.setString(1, "Test room " + UUID.randomUUID());
            try (ResultSet row = statement.executeQuery()) {
                row.next();
                return row.getLong(1);
            }
        }
    }
}
