package com.smartnote.server.ai;

import java.util.List;

import org.springframework.stereotype.Service;

@Service
public class AiNoteSummaryService {

    public static final int MAX_TITLE_LENGTH = 120;
    public static final int MAX_MARKDOWN_LENGTH = 50_000;
    static final int MAX_SUMMARY_LENGTH = 2_000;
    static final int MAX_KEYWORDS = 8;
    static final int MAX_KEYWORD_LENGTH = 48;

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

        AiNoteSummary result = provider.summarize(title.trim(), contentMarkdown);
        if (result == null || result.summary() == null || result.summary().isBlank()
                || result.summary().trim().length() > MAX_SUMMARY_LENGTH
                || result.keywords() == null) {
            throw new InvalidSummaryException();
        }
        return new AiNoteSummary(
                result.summary().trim(),
                result.keywords().stream()
                        .filter(keyword -> keyword != null && !keyword.isBlank())
                        .map(String::trim)
                        .filter(keyword -> keyword.length() <= MAX_KEYWORD_LENGTH)
                        .distinct()
                        .limit(MAX_KEYWORDS)
                        .toList());
    }

    static final class InvalidSummaryException extends IllegalStateException {
        InvalidSummaryException() {
            super("AI provider returned an invalid summary.");
        }
    }
}
