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
        return DriverManager.getConnection(config.url(), props);
    }

    public DatabaseConfig config() {
        return config;
    }
}
