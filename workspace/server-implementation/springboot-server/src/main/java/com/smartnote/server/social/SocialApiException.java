package com.smartnote.server.social;

import org.springframework.http.HttpStatus;

public class SocialApiException extends RuntimeException {

    private final HttpStatus status;
    private final String code;

    public SocialApiException(HttpStatus status, String code, String message) {
        super(message);
        this.status = status;
        this.code = code;
    }

    public HttpStatus status() {
        return status;
    }

    public String code() {
        return code;
    }

    public static SocialApiException badRequest(String message) {
        return new SocialApiException(HttpStatus.BAD_REQUEST, "invalid_request", message);
    }

    public static SocialApiException forbidden(String message) {
        return new SocialApiException(HttpStatus.FORBIDDEN, "permission_denied", message);
    }

    public static SocialApiException notFound(String message) {
        return new SocialApiException(HttpStatus.NOT_FOUND, "not_found", message);
    }

    public static SocialApiException conflict(String message) {
        return new SocialApiException(HttpStatus.CONFLICT, "conflict", message);
    }
}
