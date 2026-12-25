package com.smartnote.server.social;

import java.util.Map;

import org.springframework.http.ResponseEntity;
import org.springframework.http.converter.HttpMessageNotReadableException;
import org.springframework.validation.FieldError;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;

@RestControllerAdvice
public class SocialExceptionHandler {

    @ExceptionHandler(SocialApiException.class)
    ResponseEntity<Map<String, String>> handleSocialException(SocialApiException exception) {
        return ResponseEntity.status(exception.status())
                .body(Map.of("detail", exception.getMessage(), "code", exception.code()));
    }

    @ExceptionHandler(MethodArgumentNotValidException.class)
    ResponseEntity<Map<String, String>> handleValidation(MethodArgumentNotValidException exception) {
        FieldError fieldError = exception.getBindingResult().getFieldErrors().stream()
                .findFirst()
                .orElse(null);
        String detail = fieldError == null
                ? "请求参数不正确。"
                : fieldError.getField() + "：" + fieldError.getDefaultMessage();
        return ResponseEntity.badRequest()
                .body(Map.of("detail", detail, "code", "invalid_request"));
    }

    @ExceptionHandler(HttpMessageNotReadableException.class)
    ResponseEntity<Map<String, String>> handleUnreadableBody(
            HttpMessageNotReadableException exception) {
        return ResponseEntity.badRequest()
                .body(Map.of("detail", "请求内容格式不正确。", "code", "invalid_request"));
    }
}
