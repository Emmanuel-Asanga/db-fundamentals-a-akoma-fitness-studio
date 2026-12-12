package com.akoma.fitness.demo;

import com.akoma.fitness.config.ConnectionFactory;
import com.akoma.fitness.config.DatabaseConfig;
import com.akoma.fitness.config.EnvSettings;

import java.nio.file.Path;
import java.sql.Connection;
import java.sql.DatabaseMetaData;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;

/**
 * Activity 5 smoke test: proves Java can reach PostgreSQL with the
 * least-privilege login, and shows what that login is allowed to do.
 * Read-only: it changes nothing in the database.
 *
 * Run from the java/ folder:  mvn -q compile exec:java
 */
public final class ConnectionCheck {

    private static final String WHO_AM_I = """
            SELECT current_user,
                   current_database(),
                   current_setting('server_version')                AS server_version,
                   current_setting('TimeZone')                      AS session_time_zone,
                   pg_has_role(current_user, 'akoma_app_role', 'MEMBER') AS is_app_role,
                   has_table_privilege('akoma.booking', 'DELETE')   AS can_delete_booking,
                   (SELECT count(*) FROM akoma.member)              AS member_rows,
                   (SELECT count(*) FROM akoma.class_session)       AS session_rows
            """;

    public static void main(String[] args) {
        DatabaseConfig config = DatabaseConfig.from(EnvSettings.load(Path.of(".env")));
        System.out.println("Connecting with " + config);

        ConnectionFactory factory = new ConnectionFactory(config);
        try (Connection connection = factory.open();
             PreparedStatement statement = connection.prepareStatement(WHO_AM_I);
             ResultSet row = statement.executeQuery()) {

            DatabaseMetaData meta = connection.getMetaData();
            System.out.println("Driver           : " + meta.getDriverName() + " " + meta.getDriverVersion());

            row.next();   // this query always returns exactly one row
            System.out.println("Connected as     : " + row.getString("current_user"));
            System.out.println("Database         : " + row.getString("current_database"));
            System.out.println("Server version   : " + row.getString("server_version"));
            System.out.println("Session time zone: " + row.getString("session_time_zone"));
            System.out.println("In akoma_app_role: " + row.getBoolean("is_app_role"));
            System.out.println("Can DELETE booking: " + row.getBoolean("can_delete_booking"));   // history: always false
            System.out.println("akoma.member rows: " + row.getLong("member_rows"));
            System.out.println("class_session rows: " + row.getLong("session_rows"));
            System.out.println("Autocommit default: " + connection.getAutoCommit());
            System.out.println("RESULT: CONNECTION OK");

        } catch (SQLException e) {
            System.err.println("RESULT: CONNECTION FAILED");
            System.err.println("SQLSTATE " + e.getSQLState() + ": " + e.getMessage());
            System.err.println("Hint: " + hintFor(e));
            System.exit(1);
        }
    }

    /** Turns the most common connection failures into a next step for the user. */
    private static String hintFor(SQLException e) {
        String sqlState = e.getSQLState();
        String message = String.valueOf(e.getMessage());
        if (message.startsWith("No suitable driver")) {
            return "PostgreSQL driver not on the classpath: run through Maven (mvn -q compile exec:java), not plain java.";
        }
        if (sqlState == null) {
            return "No SQLSTATE: check the URL format in java/.env.";
        }
        return switch (sqlState) {
            case "28P01", "28000" -> "Wrong user or password: check AKOMA_DB_USER / AKOMA_DB_PASSWORD in java/.env.";
            case "3D000"          -> "Database does not exist: check the database name at the end of AKOMA_DB_URL.";
            case "08001", "08004" -> "Server not reachable: is PostgreSQL running on the host/port in AKOMA_DB_URL?";
            case "42501"          -> "Logged in, but permission denied: was akoma_app_role granted to this login?";
            default               -> "See the message above.";
        };
    }
}
