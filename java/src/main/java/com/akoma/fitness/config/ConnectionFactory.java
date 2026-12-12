package com.akoma.fitness.config;

import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.SQLException;
import java.util.Properties;

/**
 * Opens new JDBC connections. The ONLY class that calls DriverManager.
 *
 * <p>Ownership: whoever calls {@link #open()} owns the returned Connection
 * and must close it (try-with-resources). In this project that caller is
 * the transaction runner, never a DAO.
 *
 * <p>A connection pool would replace this one class and nothing else.
 */
public final class ConnectionFactory {

    /**
     * Bounded waits (OBS-17), sent as server settings for every application connection:
     * a statement waiting for another transaction's row lock (for example a booking for a
     * class someone else is booking) gives up after LOCK_TIMEOUT with SQLSTATE 55P03, and any
     * single statement is cancelled after STATEMENT_TIMEOUT with 57014. Measured on
     * 2026-12-12: the full Java suite (99 tests) passes with both set to 1 s, except R-D03,
     * which blocks a call for 3 s on purpose.
     */
    static final String LOCK_TIMEOUT = "5s";
    static final String STATEMENT_TIMEOUT = "30s";

    private final DatabaseConfig config;

    public ConnectionFactory(DatabaseConfig config) {
        this.config = config;
    }

    public Connection open() throws SQLException {
        Properties props = new Properties();
        props.setProperty("user", config.user());
        props.setProperty("password", config.password());
        // Shows up in pg_stat_activity, so a DBA can see which program holds a connection.
        props.setProperty("ApplicationName", "akoma-dal");
        // Fail within 10 s instead of hanging if the server is unreachable.
        props.setProperty("connectTimeout", "10");
        // A held lock or a runaway statement can no longer block a caller indefinitely.
        props.setProperty("options", "-c lock_timeout=" + LOCK_TIMEOUT + " -c statement_timeout=" + STATEMENT_TIMEOUT);
        return DriverManager.getConnection(config.url(), props);
    }

    public DatabaseConfig config() {
        return config;
    }
}
