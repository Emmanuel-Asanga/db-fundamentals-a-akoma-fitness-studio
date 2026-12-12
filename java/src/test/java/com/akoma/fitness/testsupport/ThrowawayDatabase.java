package com.akoma.fitness.testsupport;

import com.akoma.fitness.config.ConnectionFactory;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;

/**
 * Guard for the Phase 9 verification tests: they COMMIT rows on purpose, and history can never be deleted,
 * so they must only ever run in the throw-away database {@value #NAME} that the runners and CI create and drop.
 * Each verification class calls {@link #require(ConnectionFactory)} in {@code @BeforeAll}: against any other
 * database (including the real {@code akoma}) the whole class fails before a single test writes anything.
 */
public final class ThrowawayDatabase {

    /** The only database the committing tests may use (run_activity6/7/8.ps1, run_attendance.ps1, CI). */
    public static final String NAME = "akoma_verify";

    private ThrowawayDatabase() {
    }

    /** Fails unless the database the factory connects to is {@value #NAME}. */
    public static void require(ConnectionFactory connections) throws SQLException {
        String database;
        try (Connection connection = connections.open();
             PreparedStatement statement = connection.prepareStatement("SELECT current_database()");
             ResultSet result = statement.executeQuery()) {
            result.next();
            database = result.getString(1);
        }
        if (!NAME.equals(database)) {
            throw new IllegalStateException("Refused: the Phase 9 verification tests commit rows and run only in the "
                    + "throw-away database " + NAME + ", but AKOMA_DB_URL points to '" + database + "'. "
                    + "Use run_activity6.ps1 (or CI), which creates " + NAME + " and drops it afterwards.");
        }
    }
}
