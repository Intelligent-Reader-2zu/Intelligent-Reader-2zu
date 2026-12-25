package com.smartnote.server.social;

import java.io.IOException;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;

import org.springframework.stereotype.Component;
import org.springframework.web.socket.CloseStatus;
import org.springframework.web.socket.TextMessage;
import org.springframework.web.socket.WebSocketSession;
import org.springframework.web.socket.handler.TextWebSocketHandler;

@Component
public class SocialWebSocketHandler extends TextWebSocketHandler implements SocialRealtimePublisher {

    private final ConcurrentHashMap<Long, Set<WebSocketSession>> sessionsByUser =
            new ConcurrentHashMap<>();

    @Override
    public void afterConnectionEstablished(WebSocketSession session) {
        Long userId = userId(session);
        if (userId == null) {
            closeQuietly(session, CloseStatus.POLICY_VIOLATION);
            return;
        }
        sessionsByUser.computeIfAbsent(userId, ignored -> ConcurrentHashMap.newKeySet())
                .add(session);
    }

    @Override
    protected void handleTextMessage(WebSocketSession session, TextMessage message) {
        closeQuietly(session, CloseStatus.NOT_ACCEPTABLE.withReason("Receive-only channel"));
    }

    @Override
    public void afterConnectionClosed(WebSocketSession session, CloseStatus status) {
        remove(session);
    }

    @Override
    public void handleTransportError(WebSocketSession session, Throwable exception) {
        remove(session);
        closeQuietly(session, CloseStatus.SERVER_ERROR);
    }

    @Override
    public void publish(long userId, String eventJson) {
        Set<WebSocketSession> sessions = sessionsByUser.get(userId);
        if (sessions == null) {
            return;
        }
        TextMessage message = new TextMessage(eventJson);
        for (WebSocketSession session : sessions) {
            try {
                synchronized (session) {
                    if (session.isOpen()) {
                        session.sendMessage(message);
                    } else {
                        remove(session);
                    }
                }
            } catch (IOException exception) {
                remove(session);
                closeQuietly(session, CloseStatus.SERVER_ERROR);
            }
        }
    }

    private void remove(WebSocketSession session) {
        Long userId = userId(session);
        if (userId == null) {
            return;
        }
        Set<WebSocketSession> sessions = sessionsByUser.get(userId);
        if (sessions != null) {
            sessions.remove(session);
            if (sessions.isEmpty()) {
                sessionsByUser.remove(userId, sessions);
            }
        }
    }

    private static Long userId(WebSocketSession session) {
        Object value = session.getAttributes().get("socialUserId");
        return value instanceof Long userId ? userId : null;
    }

    private static void closeQuietly(WebSocketSession session, CloseStatus status) {
        try {
            if (session.isOpen()) {
                session.close(status);
            }
        } catch (IOException ignored) {
            // The connection is already unusable.
        }
    }
}
