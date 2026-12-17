package jp.opsdesk;

import java.io.IOException;
import java.util.UUID;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.slf4j.MDC;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.context.annotation.Bean;
import org.springframework.core.Ordered;
import org.springframework.core.annotation.Order;
import org.springframework.web.filter.OncePerRequestFilter;

@SpringBootApplication
public class OpsDesk {
    private static final Logger log = LoggerFactory.getLogger(OpsDesk.class);

    public static void main(String[] args) {
        SpringApplication.run(OpsDesk.class, args);
    }

    @Bean
    @Order(Ordered.HIGHEST_PRECEDENCE)
    OncePerRequestFilter accessLog(@Value("${opsdesk.version}") String version) {
        return new OncePerRequestFilter() {
            @Override
            protected void doFilterInternal(HttpServletRequest req, HttpServletResponse res, FilterChain chain)
                    throws ServletException, IOException {
                String id = UUID.randomUUID().toString();
                res.setHeader("X-Request-Id", id);
                long start = System.nanoTime();
                try (var request = MDC.putCloseable("requestId", id)) {
                    try {
                        chain.doFilter(req, res);
                    } finally {
                        if (!req.getRequestURI().equals("/api/health")) {
                            log.info("method={} status={} elapsedMs={} release={}", req.getMethod(),
                                    res.getStatus(), (System.nanoTime() - start) / 1_000_000, version);
                        }
                    }
                }
            }
        };
    }
}
