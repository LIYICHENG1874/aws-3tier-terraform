package jp.opsdesk;

import java.time.Instant;
import java.util.Map;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.security.oauth2.jose.jws.MacAlgorithm;
import org.springframework.security.oauth2.jwt.*;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

@RestController
class Accounts {
    private final JwtEncoder encoder;
    private final JdbcClient sql;
    private final BCryptPasswordEncoder passwords;
    private final String version;
    private final String dummyHash;

    Accounts(JdbcClient sql, JwtEncoder encoder, BCryptPasswordEncoder passwords,
             @Value("${opsdesk.employee}") String employee,
             @Value("${opsdesk.operator}") String operator,
             @Value("${opsdesk.version}") String version) {
        this.sql = sql;
        this.encoder = encoder;
        this.passwords = passwords;
        this.version = version;
        dummyHash = passwords.encode("unused");
        seed("employee", "EMPLOYEE", employee);
        seed("operator", "OPERATOR", operator);
    }

    private void seed(String name, String role, String secret) {
        if (secret.length() < 12 || secret.getBytes(java.nio.charset.StandardCharsets.UTF_8).length > 72)
            throw new IllegalArgumentException("Use 12–72 byte account passwords");
        sql.sql("INSERT INTO users(username, user_role, password_hash) VALUES (?, ?, ?) " +
                "ON DUPLICATE KEY UPDATE username = username")
                .params(name, role, passwords.encode(secret)).update();
    }

    @GetMapping("/api/health")
    Map<String, String> health() {
        // Do not recycle the entire ASG during a shared database outage.
        return Map.of("status", "UP", "version", version);
    }

    record Login(@NotBlank @Size(max = 32) String username, @NotBlank @Size(max = 72) String password) {}
    record Account(String username, String role, String hash) {}
    record Session(String username, String role, String token) {}

    @PostMapping("/api/auth/login")
    Session login(@Valid @RequestBody Login login) {
        var account = sql.sql("SELECT username, user_role, password_hash FROM users WHERE username = ?")
                .param(login.username()).query((rs, n) ->
                        new Account(rs.getString(1), rs.getString(2), rs.getString(3))).optional();
        if (login.password().getBytes(java.nio.charset.StandardCharsets.UTF_8).length > 72 ||
                !passwords.matches(login.password(), account.map(Account::hash).orElse(dummyHash))
                || account.isEmpty()) throw new ResponseStatusException(HttpStatus.UNAUTHORIZED);
        var user = account.get();
        var now = Instant.now();
        var claims = JwtClaimsSet.builder().issuer(SecurityConfig.ISSUER)
                .subject(user.username()).claim("role", user.role())
                .issuedAt(now).expiresAt(now.plusSeconds(1800)).build();
        var header = JwsHeader.with(MacAlgorithm.HS256).build();
        String jwt = encoder.encode(JwtEncoderParameters.from(header, claims)).getTokenValue();
        return new Session(user.username(), user.role(), jwt);
    }
}
