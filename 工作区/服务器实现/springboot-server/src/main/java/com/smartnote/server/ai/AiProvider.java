package com.smartnote.server.ai;

public interface AiProvider {

    AiNoteSummary summarize(String title, String contentMarkdown);
}
