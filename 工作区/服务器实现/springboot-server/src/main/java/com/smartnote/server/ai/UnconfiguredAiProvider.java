package com.smartnote.server.ai;

import org.springframework.stereotype.Component;

@Component
public class UnconfiguredAiProvider implements AiProvider {

    @Override
    public AiNoteSummary summarize(String title, String contentMarkdown) {
        throw new AiProviderUnavailableException();
    }
}
