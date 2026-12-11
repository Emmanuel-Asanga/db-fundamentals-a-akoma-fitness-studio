package com.akoma.fitness.config;

import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;
import java.util.Optional;

/**
 * Reads settings from real environment variables first, then from a local
 * {@code .env} file (KEY=VALUE lines). Keeps secrets out of source code.
 *
 * <p>Precedence: an environment variable always wins over the .env value,
 * so the same code works on a developer machine (.env) and on a server
 * (real environment variables) without changes.
 *
 * <p>Deliberately small instead of a library: about 40 lines we can
 * explain line by line in a review.
 */
public final class EnvSettings {

    private final Map<String, String> fileValues;

    private EnvSettings(Map<String, String> fileValues) {
        this.fileValues = Collections.unmodifiableMap(fileValues);
    }

    /** Loads {@code envFile} if it exists; a missing file is fine (environment only). */
    public static EnvSettings load(Path envFile) {
        Map<String, String> values = new HashMap<>();
        if (Files.isRegularFile(envFile)) {
            try {
                for (String rawLine : Files.readAllLines(envFile, StandardCharsets.UTF_8)) {
                    parseLine(rawLine, values);
                }
            } catch (IOException e) {
                throw new UncheckedIOException("Could not read settings file " + envFile.toAbsolutePath(), e);
            }
        }
        return new EnvSettings(values);
    }

    /** Value of {@code key}, or empty if neither the environment nor the .env file has it. */
    public Optional<String> get(String key) {
        String fromEnvironment = System.getenv(key);
        if (fromEnvironment != null && !fromEnvironment.isBlank()) {
            return Optional.of(fromEnvironment);
        }
        return Optional.ofNullable(fileValues.get(key)).filter(v -> !v.isBlank());
    }

    /** Value of {@code key}; fails with a clear message naming the key (never a value). */
    public String require(String key) {
        return get(key).orElseThrow(() -> new IllegalStateException(
                "Missing setting " + key + ": add it to java/.env (see java/.env.example) "
                        + "or set it as an environment variable."));
    }

    private static void parseLine(String rawLine, Map<String, String> values) {
        String line = rawLine.strip();
        if (line.isEmpty() || line.startsWith("#")) {
            return;                                   // blank line or comment
        }
        int equals = line.indexOf('=');
        if (equals <= 0) {
            return;                                   // not KEY=VALUE: ignore
        }
        String key = line.substring(0, equals).strip();
        String value = line.substring(equals + 1).strip();
        // Allow KEY="value with spaces" or KEY='value'
        if (value.length() >= 2
                && (value.startsWith("\"") && value.endsWith("\"")
                    || value.startsWith("'") && value.endsWith("'"))) {
            value = value.substring(1, value.length() - 1);
        }
        values.put(key, value);
    }
}
