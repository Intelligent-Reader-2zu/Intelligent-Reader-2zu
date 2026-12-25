package com.smartnote.server.ai;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

import org.junit.jupiter.api.Test;
import org.mockito.Mockito;

class AiNoteEditServiceTest {

    @Test
    void delegatesTheOriginalMarkdownAndTrimmedInstruction() {
        AiProvider provider = Mockito.mock(AiProvider.class);
        AiNoteEdit expected = new AiNoteEdit("Revised title", "## Revised Markdown");
        when(provider.edit("Research", "# Heading\n\nBody", "Fix formatting"))
                .thenReturn(expected);
        AiNoteEditService service = new AiNoteEditService(provider);

        AiNoteEdit result = service.edit(
                "  Research  ", "# Heading\n\nBody", "  Fix formatting  ");

        assertEquals(expected, result);
        verify(provider).edit("Research", "# Heading\n\nBody", "Fix formatting");
    }

    @Test
    void rejectsInvalidRequestsBeforeCallingProvider() {
        AiProvider provider = Mockito.mock(AiProvider.class);
        AiNoteEditService service = new AiNoteEditService(provider);

        assertThrows(IllegalArgumentException.class, () -> service.edit("", "body", "Fix"));
        assertThrows(
                IllegalArgumentException.class,
                () -> service.edit(
                        "Title",
                        "x".repeat(AiNoteEditService.MAX_MARKDOWN_LENGTH + 1),
                        "Fix"));
        assertThrows(
                IllegalArgumentException.class,
                () -> service.edit("Title", "body", " "));
        assertThrows(
                IllegalArgumentException.class,
                () -> service.edit(
                        "Title",
                        "body",
                        "x".repeat(AiNoteEditService.MAX_INSTRUCTION_LENGTH + 1)));
        verifyNoInteractions(provider);
    }

    @Test
    void rejectsMalformedProviderOutput() {
        AiProvider provider = Mockito.mock(AiProvider.class);
        when(provider.edit("Title", "body", "Fix"))
                .thenReturn(new AiNoteEdit("", " "));
        AiNoteEditService service = new AiNoteEditService(provider);

        assertThrows(
                IllegalStateException.class,
                () -> service.edit("Title", "body", "Fix"));
    }

    @Test
    void unconfiguredProviderDoesNotReturnPlaceholderEdits() {
        AiProvider provider = new UnconfiguredAiProvider();
        AiNoteEditService service = new AiNoteEditService(provider);

        assertThrows(
                AiProviderUnavailableException.class,
                () -> service.edit("Title", "Markdown body", "Fix formatting"));
    }
}
