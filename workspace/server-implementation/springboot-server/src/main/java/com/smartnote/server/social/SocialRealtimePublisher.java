package com.smartnote.server.social;

public interface SocialRealtimePublisher {

    void publish(long userId, String eventJson);
}
