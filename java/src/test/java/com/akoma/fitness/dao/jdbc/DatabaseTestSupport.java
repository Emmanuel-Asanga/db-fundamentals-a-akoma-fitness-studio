package com.akoma.fitness.dao.jdbc;

import com.akoma.fitness.config.ConnectionFactory;
import com.akoma.fitness.config.DatabaseConfig;
import com.akoma.fitness.config.EnvSettings;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;

import java.nio.file.Path;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.SQLException;

/**
 * Integration-test base: every test gets its own real PostgreSQL transaction
 * that is ROLLED BACK afterwards, so tests leave no rows behind. (Identity
 * numbers are still used up: sequences never roll back.)
 *
 * <p>Runs as the least-privilege login from java/.env, exactly like the app.
 */
abstract class DatabaseTestSupport {

    protected static final EnvSettings SETTINGS = EnvSettings.load(Path.of(".env"));
    protected static final ConnectionFactory CONNECTIONS =
            new ConnectionFactory(DatabaseConfig.from(SETTINGS));

    protected Connection connection;
    protected long actorStaffId;

    @BeforeEach
    void beginTransactionAsActor() throws SQLException {
        actorStaffId = Long.parseLong(SETTINGS.require("AKOMA_DEMO_ACTOR_STAFF_ID"));
        connection = CONNECTIONS.open();
        connection.setAutoCommit(false);                       // one transaction per test
        setActor(connection, actorStaffId);                    // audit rule AUD-08
    }

    @AfterEach
    void rollBackAndClose() throws SQLException {
        if (connection != null) {
            try {
                connection.rollback();                         // nothing the test did survives
            } finally {
                connection.close();
            }
        }
    }

    protected static void setActor(Connection c, long staffId) throws SQLException {
        try (PreparedStatement statement = c.prepareStatement("SELECT akoma.set_actor_staff(?)")) {
            statement.setLong(1, staffId);
            statement.execute();
        }
    }

    /** A clearly fake, unique address in the reserved-looking akoma.test domain. */
    protected static String uniqueEmail(String tag) {
        return "it." + tag + "." + System.nanoTime() + "@akoma.test";
    }
}
