package com.smartnote.server.ai;

import java.util.List;
import java.util.Objects;

import org.springframework.stereotype.Service;

@Service
public class AiNoteSummaryService {

    public static final int MAX_TITLE_LENGTH = 120;
    public static final int MAX_MARKDOWN_LENGTH = 50_000;
    private static final int MAX_SUMMARY_LENGTH = 2_000;
    private static final int MAX_KEYWORDS = 8;
    private static final int MAX_KEYWORD_LENGTH = 48;

    private final AiProvider provider;

    public AiNoteSummaryService(AiProvider provider) {
        this.provider = provider;
    }

    public AiNoteSummary summarize(String title, String contentMarkdown) {
        if (title == null || title.isBlank() || title.length() > MAX_TITLE_LENGTH) {
            throw new IllegalArgumentException("Title must contain 1..120 characters.");
        }
        if (contentMarkdown == null || contentMarkdown.isBlank()
                || contentMarkdown.length() > MAX_MARKDOWN_LENGTH) {
            throw new IllegalArgumentException(
                    "Markdown content must contain 1..50000 characters.");
        }

        AiNoteSummary result = Objects.requireNonNull(
                provider.summarize(title.trim(), contentMarkdown),
                "AI provider returned no result.");
        if (result.summary() == null || result.summary().isBlank()
                || result.summary().length() > MAX_SUMMARY_LENGTH
                || result.keywords() == null || result.keywords().size() > MAX_KEYWORDS
                || result.keywords().stream().anyMatch(keyword ->
                        keyword == null || keyword.isBlank()
                                || keyword.length() > MAX_KEYWORD_LENGTH)) {
            throw new IllegalStateException("AI provider returned an invalid summary.");
        }
        return new AiNoteSummary(
                result.summary().trim(),
                result.keywords().stream().map(String::trim).toList());
    }
}
