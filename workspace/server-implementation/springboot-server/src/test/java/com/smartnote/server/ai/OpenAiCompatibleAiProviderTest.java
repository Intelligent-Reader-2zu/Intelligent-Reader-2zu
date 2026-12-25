package com.smartnote.server.ai;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.springframework.test.web.client.match.MockRestRequestMatchers.content;
import static org.springframework.test.web.client.match.MockRestRequestMatchers.header;
import static org.springframework.test.web.client.match.MockRestRequestMatchers.method;
import static org.springframework.test.web.client.match.MockRestRequestMatchers.requestTo;
import static org.springframework.test.web.client.response.MockRestResponseCreators.withSuccess;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;
import org.springframework.http.HttpMethod;
import org.springframework.http.MediaType;
import org.springframework.test.web.client.MockRestServiceServer;
import org.springframework.web.client.RestClient;

class OpenAiCompatibleAiProviderTest {

    private final ObjectMapper objectMapper = new ObjectMapper();

    @Test
    void sendsAnAuthenticatedEditRequestAndParsesTheDraft() throws Exception {
        RestClient.Builder builder = RestClient.builder();
        MockRestServiceServer server = MockRestServiceServer.bindTo(builder).build();
        server.expect(requestTo("http://model.test/v1/chat/completions"))
                .andExpect(method(HttpMethod.POST))
                .andExpect(header("Authorization", "Bearer test-key"))
                .andExpect(content().string(org.hamcrest.Matchers.containsString("test-model")))
                .andExpect(content().string(org.hamcrest.Matchers.containsString("Fix heading levels")))
                .andRespond(withSuccess(
                        objectMapper.writeValueAsString(java.util.Map.of(
                                "choices", java.util.List.of(java.util.Map.of(
                                        "message", java.util.Map.of(
                                                "content",
                                                "{\"title\":\"Edited\",\"contentMarkdown\":\"## New\"}"))))),
                        MediaType.APPLICATION_JSON));
        AiProvider provider = new OpenAiCompatibleAiProvider(
                builder,
                objectMapper,
                "http://model.test/v1",
                "test-key",
                "test-model");

        AiNoteEdit result = provider.edit("Source", "# Old", "Fix heading levels");

        assertEquals(new AiNoteEdit("Edited", "## New"), result);
        server.verify();
    }

    @Test
    void canUseTheConfiguredModelForSummarySuggestions() throws Exception {
        RestClient.Builder builder = RestClient.builder();
        MockRestServiceServer server = MockRestServiceServer.bindTo(builder).build();
        server.expect(requestTo("http://model.test/v1/chat/completions"))
                .andExpect(method(HttpMethod.POST))
                .andRespond(withSuccess(
                        objectMapper.writeValueAsString(java.util.Map.of(
                                "choices", java.util.List.of(java.util.Map.of(
                                        "message", java.util.Map.of(
                                                "content",
                                                "{\"summary\":\"Short summary\","
                                                        + "\"keywords\":[\"study\"]}"))))),
                        MediaType.APPLICATION_JSON));
        AiProvider provider = new OpenAiCompatibleAiProvider(
                builder,
                objectMapper,
                "http://model.test/v1",
                "",
                "test-model");

        AiNoteSummary result = provider.summarize("Source", "# Body");

        assertEquals(new AiNoteSummary("Short summary", java.util.List.of("study")), result);
        server.verify();
    }

    @Test
    void returnsUnavailableWhenModelEndpointIsNotConfigured() {
        AiProvider provider = new OpenAiCompatibleAiProvider(
                RestClient.builder(), objectMapper, "", "", "");

        assertThrows(
                AiProviderUnavailableException.class,
                () -> provider.edit("Source", "# Old", "Fix heading levels"));
    }
}
