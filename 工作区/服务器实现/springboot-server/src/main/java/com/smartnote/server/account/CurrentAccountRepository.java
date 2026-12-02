package com.smartnote.server.account;

import java.sql.Timestamp;
import java.util.List;
import java.util.Optional;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

@Repository
public class CurrentAccountRepository {

    private static final String FIND_ACTIVE_ACCOUNT = """
            SELECT id, username, email, date_joined
            FROM accounts_user
            WHERE id = ? AND is_active = TRUE
            """;

    private final JdbcTemplate jdbcTemplate;

    public CurrentAccountRepository(JdbcTemplate jdbcTemplate) {
        this.jdbcTemplate = jdbcTemplate;
    }

    public boolean isActiveById(long accountId) {
        Boolean active = jdbcTemplate.queryForObject(
                "SELECT EXISTS (SELECT 1 FROM accounts_user WHERE id = ? AND is_active = TRUE)",
                Boolean.class,
                accountId);
        return Boolean.TRUE.equals(active);
    }

    public Optional<AccountProfile> findActiveById(long accountId) {
        List<AccountProfile> accounts = jdbcTemplate.query(
                FIND_ACTIVE_ACCOUNT,
                (resultSet, rowNumber) -> {
                    Timestamp dateJoined = resultSet.getTimestamp("date_joined");
                    return new AccountProfile(
                            resultSet.getLong("id"),
                            resultSet.getString("username"),
                            resultSet.getString("email"),
                            dateJoined.toInstant().toString());
                },
                accountId);
        return accounts.stream().findFirst();
    }
}
