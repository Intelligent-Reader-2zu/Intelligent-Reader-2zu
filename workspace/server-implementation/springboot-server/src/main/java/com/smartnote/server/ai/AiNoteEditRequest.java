package com.smartnote.server.ai;

public record AiNoteEditRequest(
        String title,
        String contentMarkdown,
        String instruction) {
}
