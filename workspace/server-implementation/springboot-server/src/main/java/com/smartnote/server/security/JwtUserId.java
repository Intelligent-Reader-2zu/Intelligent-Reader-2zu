package com.smartnote.server.security;

import java.math.BigDecimal;
import java.util.OptionalLong;

public final class JwtUserId {

    private JwtUserId() {}

    public static boolean isValid(Object claim) {
        return parse(claim).isPresent();
    }

    public static long require(Object claim) {
        return parse(claim).orElseThrow(() ->
                new IllegalArgumentException("JWT user_id must be a positive integer."));
    }

    private static OptionalLong parse(Object claim) {
        try {
            BigDecimal value;
            if (claim instanceof Number number) {
                value = new BigDecimal(number.toString());
            } else if (claim instanceof String text && text.matches("[0-9]+")) {
                value = new BigDecimal(text);
            } else {
                return OptionalLong.empty();
            }
            long userId = value.longValueExact();
            return userId > 0 ? OptionalLong.of(userId) : OptionalLong.empty();
        } catch (ArithmeticException | NumberFormatException exception) {
            return OptionalLong.empty();
        }
    }
}
