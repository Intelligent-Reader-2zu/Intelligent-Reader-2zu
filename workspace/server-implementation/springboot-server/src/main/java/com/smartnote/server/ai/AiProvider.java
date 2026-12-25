package com.smartnote.server.ai;

public interface AiProvider {

    AiNoteSummary summarize(String title, String contentMarkdown);

    AiNoteEdit edit(String title, String contentMarkdown, String instruction);
}
