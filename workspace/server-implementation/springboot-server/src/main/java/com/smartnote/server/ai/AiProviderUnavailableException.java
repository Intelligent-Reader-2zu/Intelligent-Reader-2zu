package com.smartnote.server.ai;

public class AiProviderUnavailableException extends RuntimeException {

    public AiProviderUnavailableException() {
        super("No AI provider has been configured.");
    }
}
