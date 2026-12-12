package com.akoma.fitness.testsupport;

import com.akoma.fitness.config.ConnectionFactory;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import org.junit.jupiter.api.extension.ConditionEvaluationResult;
import org.junit.jupiter.api.extension.ExecutionCondition;
import org.junit.jupiter.api.extension.ExtensionContext;

/**
 * Guard for the Phase 9 verification tests: they COMMIT rows on purpose, and history can never be deleted,
 * so they must only ever run in the throw-away database {@value #NAME} that the runners and CI create and drop.
 * Each verification class calls {@link #require(ConnectionFactory)} in {@code @BeforeAll} and is annotated
 * {@code @ExtendWith(ThrowawayDatabase.SkipOutsideThrowaway.class)}, so against any other database (including
 * the real {@code akoma}) no test of the class runs:
 * <ul>
 *   <li>plain {@code mvn test} (evaluation fix, 2026-12-12: it now includes these classes): every test is
 *       reported SKIPPED with the reason (the condition is checked before {@code @BeforeEach}, so no test code
 *       runs), and the 58 rollback-only tests still run safely on {@code akoma};</li>
 *   <li>{@code mvn -Pverification test} (run_activity6.ps1, CI), which sets the system property
 *       {@value #STRICT_PROPERTY}: the class FAILS, because a run that asked for these tests must not pass
 *       without them.</li>
 * </ul>
 */
public final class ThrowawayDatabase {

    /** The only database the committing tests may use (run_activity6/7/8.ps1, run_attendance.ps1, CI). */
    public static final String NAME = "akoma_verify";

    /** Set to {@code true} by the {@code verification} Maven profile: a wrong database fails instead of skipping. */
    public static final String STRICT_PROPERTY = "akoma.verification.strict";

    /** Why the verification tests are skipped in this run; null while the database is {@value #NAME} or unchecked. */
    private static volatile String skipReason;

    private ThrowawayDatabase() {
    }

    /** Skips the calling class (or, with {@value #STRICT_PROPERTY}, fails it) unless the database is {@value #NAME}. */
    public static void require(ConnectionFactory connections) throws SQLException {
        String database;
        try (Connection connection = connections.open();
             PreparedStatement statement = connection.prepareStatement("SELECT current_database()");
             ResultSet result = statement.executeQuery()) {
            result.next();
            database = result.getString(1);
        }
        if (NAME.equals(database)) {
            skipReason = null;
            return;
        }
        String reason = "the Phase 9 verification tests commit rows and run only in the throw-away database " + NAME
                + ", but AKOMA_DB_URL points to '" + database + "'. "
                + "Use run_activity6.ps1 (or CI), which creates " + NAME + " and drops it afterwards.";
        if (Boolean.getBoolean(STRICT_PROPERTY)) {
            throw new IllegalStateException("Refused: " + reason);
        }
        skipReason = "Skipped: " + reason;
    }

    /**
     * Disables every test method of a verification class while {@link #require} has found the wrong database.
     * Containers stay enabled, so {@code @BeforeAll} (the check itself) always runs first.
     */
    public static class SkipOutsideThrowaway implements ExecutionCondition {
        @Override
        public ConditionEvaluationResult evaluateExecutionCondition(ExtensionContext context) {
            String reason = skipReason;
            if (context.getTestMethod().isPresent() && reason != null) {
                return ConditionEvaluationResult.disabled(reason);
            }
            return ConditionEvaluationResult.enabled("database checked by ThrowawayDatabase.require");
        }
    }
}
