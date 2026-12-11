package com.akoma.fitness.config;

/**
 * Where and as whom to connect. Built from settings, never hard-coded.
 *
 * @param url      JDBC URL, e.g. jdbc:postgresql://localhost:5432/akoma
 * @param user     database login (akoma_java, member of akoma_app_role)
 * @param password that login's password (only ever read from settings)
 */
public record DatabaseConfig(String url, String user, String password) {

    public static final String URL_KEY = "AKOMA_DB_URL";
    public static final String USER_KEY = "AKOMA_DB_USER";

    public DatabaseConfig {
        if (url == null || !url.startsWith("jdbc:postgresql://")) {
            throw new IllegalArgumentException(URL_KEY + " must start with jdbc:postgresql://");
        }
    }

    public static DatabaseConfig from(EnvSettings settings) {
        return new DatabaseConfig(
                settings.require(URL_KEY),
                settings.require(USER_KEY),
                settings.require("AKOMA_DB_PASSWORD"));
    }

    /** Records print every field by default: override so the password can never reach a log. */
    @Override
    public String toString() {
        return "DatabaseConfig[url=" + url + ", user=" + user + ", password=****]";
    }
}
