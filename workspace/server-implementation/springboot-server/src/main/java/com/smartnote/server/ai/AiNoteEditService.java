package com.smartnote.server.ai;

import java.util.Objects;

import org.springframework.stereotype.Service;

@Service
public class AiNoteEditService {

    public static final int MAX_TITLE_LENGTH = 120;
    public static final int MAX_MARKDOWN_LENGTH = 50_000;
    public static final int MAX_INSTRUCTION_LENGTH = 2_000;

    private final AiProvider provider;

    public AiNoteEditService(AiProvider provider) {
        this.provider = provider;
    }

    public AiNoteEdit edit(String title, String contentMarkdown, String instruction) {
        if (title == null || title.isBlank() || title.length() > MAX_TITLE_LENGTH) {
            throw new IllegalArgumentException("标题长度须为 1 至 120 个字符。");
        }
        if (contentMarkdown == null || contentMarkdown.isBlank()
                || contentMarkdown.length() > MAX_MARKDOWN_LENGTH) {
            throw new IllegalArgumentException("Markdown 正文长度须为 1 至 50000 个字符。");
        }
        if (instruction == null || instruction.isBlank()
                || instruction.length() > MAX_INSTRUCTION_LENGTH) {
            throw new IllegalArgumentException("修改指令长度须为 1 至 2000 个字符。");
        }

        AiNoteEdit result = Objects.requireNonNull(
                provider.edit(title.trim(), contentMarkdown, instruction.trim()),
                "AI provider returned no edit.");
        if (result.title() == null || result.title().isBlank()
                || result.title().length() > MAX_TITLE_LENGTH
                || result.contentMarkdown() == null
                || result.contentMarkdown().isBlank()
                || result.contentMarkdown().length() > MAX_MARKDOWN_LENGTH) {
            throw new IllegalStateException("AI provider returned an invalid note edit.");
        }
        return new AiNoteEdit(result.title().trim(), result.contentMarkdown());
    }
}
