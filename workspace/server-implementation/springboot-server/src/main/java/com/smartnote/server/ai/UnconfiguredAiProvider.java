package com.smartnote.server.ai;

import org.springframework.stereotype.Component;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;

@Component
@ConditionalOnProperty(
        prefix = "smartnote.ai",
        name = "enabled",
        havingValue = "false",
        matchIfMissing = true)
public class UnconfiguredAiProvider implements AiProvider {

    @Override
    public AiNoteSummary summarize(String title, String contentMarkdown) {
        throw new AiProviderUnavailableException();
    }

    @Override
    public AiNoteEdit edit(String title, String contentMarkdown, String instruction) {
        throw new AiProviderUnavailableException();
    }
}
