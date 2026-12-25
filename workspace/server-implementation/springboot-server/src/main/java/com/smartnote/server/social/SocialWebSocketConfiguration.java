package com.smartnote.server.social;

import java.util.Arrays;
import java.util.Map;

import com.smartnote.server.account.CurrentAccountRepository;
import com.smartnote.server.security.JwtUserId;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.server.ServerHttpRequest;
import org.springframework.http.server.ServerHttpResponse;
import org.springframework.security.oauth2.server.resource.authentication.JwtAuthenticationToken;
import org.springframework.web.socket.WebSocketHandler;
import org.springframework.web.socket.config.annotation.EnableWebSocket;
import org.springframework.web.socket.config.annotation.WebSocketConfigurer;
import org.springframework.web.socket.config.annotation.WebSocketHandlerRegistry;
import org.springframework.web.socket.server.HandshakeInterceptor;

@Configuration
@EnableWebSocket
public class SocialWebSocketConfiguration implements WebSocketConfigurer {

    private final SocialWebSocketHandler handler;
    private final CurrentAccountRepository accounts;
    private final String[] allowedOriginPatterns;

    public SocialWebSocketConfiguration(
            SocialWebSocketHandler handler,
            CurrentAccountRepository accounts,
            @Value("${smartnote.websocket.allowed-origin-patterns:*}") String allowedOrigins) {
        this.handler = handler;
        this.accounts = accounts;
        this.allowedOriginPatterns = Arrays.stream(allowedOrigins.split(","))
                .map(String::trim)
                .filter(value -> !value.isEmpty())
                .toArray(String[]::new);
    }

    @Override
    public void registerWebSocketHandlers(WebSocketHandlerRegistry registry) {
        registry.addHandler(handler, "/api/v1/social/ws/")
                .addInterceptors(new AuthenticatedAccountHandshake(accounts))
                .setAllowedOriginPatterns(allowedOriginPatterns);
    }

    private static final class AuthenticatedAccountHandshake implements HandshakeInterceptor {

        private final CurrentAccountRepository accounts;

        private AuthenticatedAccountHandshake(CurrentAccountRepository accounts) {
            this.accounts = accounts;
        }

        @Override
        public boolean beforeHandshake(
                ServerHttpRequest request,
                ServerHttpResponse response,
                WebSocketHandler wsHandler,
                Map<String, Object> attributes) {
            if (!(request.getPrincipal() instanceof JwtAuthenticationToken authentication)) {
                return false;
            }
            long userId = JwtUserId.require(authentication.getToken().getClaims().get("user_id"));
            if (!accounts.isActiveById(userId)) {
                return false;
            }
            attributes.put("socialUserId", userId);
            return true;
        }

        @Override
        public void afterHandshake(
                ServerHttpRequest request,
                ServerHttpResponse response,
                WebSocketHandler wsHandler,
                Exception exception) {
            // No handshake state needs cleanup.
        }
    }
}
