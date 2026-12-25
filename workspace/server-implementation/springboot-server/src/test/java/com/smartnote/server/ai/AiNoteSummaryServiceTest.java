package com.smartnote.server.ai;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

import java.util.List;

import org.junit.jupiter.api.Test;
import org.mockito.Mockito;

class AiNoteSummaryServiceTest {

    @Test
    void delegatesMarkdownWithoutChangingItsContent() {
        AiProvider provider = Mockito.mock(AiProvider.class);
        AiNoteSummary expected = new AiNoteSummary(
                "A concise summary.", List.of("study", "design"));
        when(provider.summarize("Research", "# Title\n\n**Keep Markdown**"))
                .thenReturn(expected);
        AiNoteSummaryService service = new AiNoteSummaryService(provider);

        AiNoteSummary result = service.summarize(
                "  Research  ", "# Title\n\n**Keep Markdown**");

        assertEquals(expected, result);
        verify(provider).summarize("Research", "# Title\n\n**Keep Markdown**");
    }

    @Test
    void rejectsInvalidInputBeforeCallingProvider() {
        AiProvider provider = Mockito.mock(AiProvider.class);
        AiNoteSummaryService service = new AiNoteSummaryService(provider);

        assertThrows(IllegalArgumentException.class, () -> service.summarize(" ", "body"));
        assertThrows(
                IllegalArgumentException.class,
                () -> service.summarize("Title", " ".repeat(
                        AiNoteSummaryService.MAX_MARKDOWN_LENGTH + 1)));
        verifyNoInteractions(provider);
    }

    @Test
    void rejectsMalformedProviderOutput() {
        AiProvider provider = Mockito.mock(AiProvider.class);
        when(provider.summarize("Title", "body"))
                .thenReturn(new AiNoteSummary(" ", List.of("tag")));
        AiNoteSummaryService service = new AiNoteSummaryService(provider);

        assertThrows(
                AiNoteSummaryService.InvalidSummaryException.class,
                () -> service.summarize("Title", "body"));
    }

    @Test
    void keepsValidSummaryDespiteExcessOrMalformedKeywords() {
        AiProvider provider = Mockito.mock(AiProvider.class);
        when(provider.summarize("Title", "body"))
                .thenReturn(new AiNoteSummary("Summary", List.of(
                        " ", "x".repeat(49), " one ", "one", "two", "three",
                        "four", "five", "six", "seven", "eight", "nine")));

        AiNoteSummary result = new AiNoteSummaryService(provider).summarize("Title", "body");

        assertEquals(new AiNoteSummary("Summary", List.of(
                "one", "two", "three", "four", "five", "six", "seven", "eight")), result);
    }

    @Test
    void unconfiguredProviderDoesNotReturnPlaceholderSuggestions() {
        AiNoteSummaryService service = new AiNoteSummaryService(new UnconfiguredAiProvider());

        assertThrows(
                AiProviderUnavailableException.class,
                () -> service.summarize("Title", "Markdown body"));
    }
}
