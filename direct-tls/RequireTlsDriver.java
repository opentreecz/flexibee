package cz.opentree.flexibee;

import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.SQLException;
import java.util.Properties;

/**
 * FlexiBee 2026.8.5 puts sslmode=disable in its server JDBC URLs. URL
 * parameters take precedence over pgjdbc's defaults and connection properties.
 * Register through JDBC's service loader, only on the server classpath.
 */
public final class RequireTlsDriver extends org.postgresql.Driver {
    static {
        if (!"0".equals(System.getenv("REQUIRE_TLS"))) {
            try {
                org.postgresql.Driver.deregister();
                DriverManager.registerDriver(new RequireTlsDriver());
            } catch (SQLException e) {
                throw new ExceptionInInitializerError(e);
            }
        }
    }

    @Override
    public Connection connect(String url, Properties info) throws SQLException {
        if (url == null || !url.startsWith("jdbc:postgresql:")) {
            return null;
        }
        // Keep stricter modes (verify-ca / verify-full) intact.
        String secure = url.replaceAll("([?&])sslmode=(disable|allow|prefer)(?=&|$)", "$1sslmode=require");
        if (!secure.matches(".*[?&]sslmode=.*")) {
            secure += (secure.contains("?") ? "&" : "?") + "sslmode=require";
        }
        return super.connect(secure, info);
    }
}
