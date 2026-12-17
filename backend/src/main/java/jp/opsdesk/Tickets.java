package jp.opsdesk;

import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Statement;
import java.time.Instant;
import java.util.List;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.jdbc.support.GeneratedKeyHolder;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

@RestController
@RequestMapping("/api/tickets")
public class Tickets {
    enum Category { EBS, NETWORK, IAM, EC2, OTHER }
    enum Environment { DEV, STG, PROD }
    enum Status { OPEN, WORKING, DONE }

    record Request(@NotBlank @Size(max = 120) String title, @NotNull Category category,
                   @NotNull Environment environment, @NotBlank @Size(max = 2000) String details) {}
    record Update(@NotNull Status status) {}
    record Ticket(long id, String title, String category, String environment, String requester,
                  String status, Instant updatedAt) {}
    record Event(String actor, String status, Instant occurredAt) {}
    record Detail(Ticket ticket, String details, List<Event> history) {}

    private final JdbcTemplate jdbc;
    private final JdbcClient sql;

    public Tickets(JdbcTemplate jdbc, JdbcClient sql) {
        this.jdbc = jdbc;
        this.sql = sql;
    }

    private boolean operator(Jwt user) {
        return "OPERATOR".equals(user.getClaimAsString("role"));
    }

    private Ticket row(ResultSet rs, int index) throws SQLException {
        return new Ticket(rs.getLong("id"), rs.getString("title"), rs.getString("category"),
                rs.getString("environment"), rs.getString("requester"), rs.getString("status"),
                rs.getTimestamp("updated_at").toInstant());
    }

    @GetMapping
    public List<Ticket> list(@AuthenticationPrincipal Jwt user) {
        return sql.sql("""
                SELECT id, title, category, environment, requester, status, updated_at
                FROM tickets WHERE (? OR requester = ?) ORDER BY updated_at DESC, id DESC
                """).params(operator(user), user.getSubject()).query(this::row).list();
    }

    @GetMapping("/{id}")
    @Transactional(readOnly = true)
    public Detail get(@AuthenticationPrincipal Jwt user, @PathVariable long id) {
        var result = sql.sql("SELECT * FROM tickets WHERE id = ? AND (? OR requester = ?)")
                .params(id, operator(user), user.getSubject())
                .query((rs, n) -> new Detail(row(rs, n), rs.getString("details"), List.of()))
                .optional().orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND));
        var events = sql.sql("SELECT actor, status, occurred_at FROM ticket_history WHERE ticket_id = ? ORDER BY id")
                .param(id).query((rs, n) -> new Event(rs.getString(1), rs.getString(2),
                        rs.getTimestamp(3).toInstant())).list();
        return new Detail(result.ticket(), result.details(), events);
    }

    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    @Transactional
    public Detail create(@AuthenticationPrincipal Jwt user, @Valid @RequestBody Request request) {
        if (operator(user)) throw new ResponseStatusException(HttpStatus.FORBIDDEN);
        var keys = new GeneratedKeyHolder();
        jdbc.update(c -> {
            var st = c.prepareStatement("""
                    INSERT INTO tickets (title, category, environment, details, requester) VALUES (?,?,?,?,?)
                    """, Statement.RETURN_GENERATED_KEYS);
            st.setString(1, request.title().strip());
            st.setString(2, request.category().name());
            st.setString(3, request.environment().name());
            st.setString(4, request.details().strip());
            st.setString(5, user.getSubject());
            return st;
        }, keys);
        long id = keys.getKey().longValue();
        append(id, user, Status.OPEN);
        return get(user, id);
    }

    @PatchMapping("/{id}/status")
    @Transactional
    public Detail change(@AuthenticationPrincipal Jwt user, @PathVariable long id,
                         @Valid @RequestBody Update update) {
        if (!operator(user)) throw new ResponseStatusException(HttpStatus.FORBIDDEN);
        Status expected = switch (update.status()) {
            case WORKING -> Status.OPEN;
            case DONE -> Status.WORKING;
            case OPEN -> throw new ResponseStatusException(HttpStatus.BAD_REQUEST);
        };
        // A concurrent request can win the transition. Only its transaction writes an event.
        int changed = sql.sql("UPDATE tickets SET status = ? WHERE id = ? AND status = ?")
                .params(update.status().name(), id, expected.name()).update();
        if (changed != 1) {
            get(user, id); // keep a missing ticket distinct from a stale transition
            throw new ResponseStatusException(HttpStatus.CONFLICT);
        }
        append(id, user, update.status());
        return get(user, id);
    }

    private void append(long id, Jwt user, Status status) {
        sql.sql("INSERT INTO ticket_history(ticket_id, actor, status) VALUES (?,?,?)")
                .params(id, user.getSubject(), status.name()).update();
    }
}
