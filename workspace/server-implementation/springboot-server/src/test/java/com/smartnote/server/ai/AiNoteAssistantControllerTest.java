package com.smartnote.server.ai;

import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.util.Base64;
import java.util.List;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

import com.smartnote.server.account.CurrentAccountRepository;
import com.smartnote.server.security.SecurityConfiguration;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.http.MediaType;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

@WebMvcTest(AiNoteAssistantController.class)
@Import(SecurityConfiguration.class)
class AiNoteAssistantControllerTest {

    private static final String SUMMARY_URL = "/api/v1/ai/notes/summary/";

    @Autowired
    private MockMvc mockMvc;

    @MockitoBean
    private CurrentAccountRepository accounts;

    @MockitoBean
    private AiNoteSummaryService summaries;

    @MockitoBean
    private AiNoteEditService edits;

    @Value("${smartnote.auth.jwt-secret}")
    private String jwtSecret;

    @Test
    void requiresAnAuthenticatedActiveAccount() throws Exception {
        mockMvc.perform(post(SUMMARY_URL))
                .andExpect(status().isUnauthorized());
        mockMvc.perform(post("/api/v1/ai/notes/edit/"))
                .andExpect(status().isUnauthorized());

        verifyNoInteractions(accounts, summaries, edits);
    }

    @Test
    void returnsProviderSummaryAndKeywordsWithoutPersistingNoteData() throws Exception {
        when(accounts.isActiveById(7L)).thenReturn(true);
        when(summaries.summarize("Research", "# Topic\n\nMarkdown body"))
                .thenReturn(new AiNoteSummary("Short summary.", List.of("topic", "research")));

        mockMvc.perform(post(SUMMARY_URL)
                        .header("Authorization", "Bearer " + token())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"title":"Research","contentMarkdown":"# Topic\\n\\nMarkdown body"}
                                """))
                .andExpect(status().isOk())
                .andExpect(content().json("""
                        {
                          "summary": "Short summary.",
                          "keywords": ["topic", "research"]
                        }
                        """));

        verify(accounts).isActiveById(7L);
        verify(summaries).summarize("Research", "# Topic\n\nMarkdown body");
    }

    @Test
    void reportsAnUnconfiguredProviderWithoutReturningSyntheticContent() throws Exception {
        when(accounts.isActiveById(7L)).thenReturn(true);
        when(summaries.summarize("Research", "Markdown body"))
                .thenThrow(new AiProviderUnavailableException());

        mockMvc.perform(post(SUMMARY_URL)
                        .header("Authorization", "Bearer " + token())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"title":"Research","contentMarkdown":"Markdown body"}
                                """))
                .andExpect(status().isServiceUnavailable())
                .andExpect(jsonPath("$.detail").value(
                        "AI 模型尚未配置，暂时无法生成摘要。"));
    }

    @Test
    void reportsInvalidSummaryOutputAsBadGateway() throws Exception {
        when(accounts.isActiveById(7L)).thenReturn(true);
        when(summaries.summarize("Research", "Markdown body"))
                .thenThrow(new AiNoteSummaryService.InvalidSummaryException());

        mockMvc.perform(post(SUMMARY_URL)
                        .header("Authorization", "Bearer " + token())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"title":"Research","contentMarkdown":"Markdown body"}
                                """))
                .andExpect(status().isBadGateway())
                .andExpect(jsonPath("$.detail").value(
                        "AI 模型返回的摘要不符合格式或长度要求，请重试。"));
    }

    @Test
    void returnsAnEditedDraftWithoutPersistingIt() throws Exception {
        when(accounts.isActiveById(7L)).thenReturn(true);
        when(edits.edit("Research", "# Existing note", "修正标题层级"))
                .thenReturn(new AiNoteEdit("Research notes", "## Research\n\nEdited body"));

        mockMvc.perform(post("/api/v1/ai/notes/edit/")
                        .header("Authorization", "Bearer " + token())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "title":"Research",
                                  "contentMarkdown":"# Existing note",
                                  "instruction":"修正标题层级"
                                }
                                """))
                .andExpect(status().isOk())
                .andExpect(content().json("""
                        {
                          "title": "Research notes",
                          "contentMarkdown": "## Research\\n\\nEdited body"
                        }
                        """));

        verify(accounts).isActiveById(7L);
        verify(edits).edit("Research", "# Existing note", "修正标题层级");
    }

    @Test
    void reportsAnUnavailableEditProviderWithoutReturningSyntheticChanges() throws Exception {
        when(accounts.isActiveById(7L)).thenReturn(true);
        when(edits.edit("Research", "Markdown body", "Fix formatting"))
                .thenThrow(new AiProviderUnavailableException());

        mockMvc.perform(post("/api/v1/ai/notes/edit/")
                        .header("Authorization", "Bearer " + token())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "title":"Research",
                                  "contentMarkdown":"Markdown body",
                                  "instruction":"Fix formatting"
                                }
                                """))
                .andExpect(status().isServiceUnavailable())
                .andExpect(jsonPath("$.detail").value(
                        "AI 模型尚未配置或暂时不可用，未修改笔记。"));
    }

    @Test
    void rejectsRequestsForInactiveAccountsBeforeCallingProvider() throws Exception {
        when(accounts.isActiveById(7L)).thenReturn(false);

        mockMvc.perform(post(SUMMARY_URL)
                        .header("Authorization", "Bearer " + token())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"title":"Research","contentMarkdown":"Markdown body"}
                                """))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("token_not_valid"));

        verify(accounts).isActiveById(7L);
        verifyNoInteractions(summaries);
    }

    private String token() throws Exception {
        Instant now = Instant.now();
        String header = encode("{\"alg\":\"HS256\",\"typ\":\"JWT\"}");
        String payload = """
                {"token_type":"access","user_id":"7","jti":"ai-summary-test",
                 "iat":%d,"exp":%d}
                """.formatted(now.getEpochSecond(), now.plusSeconds(300).getEpochSecond())
                .replaceAll("\\s+", "");
        String signingInput = header + "." + encode(payload);

        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(jwtSecret.getBytes(StandardCharsets.UTF_8), "HmacSHA256"));
        String signature = Base64.getUrlEncoder().withoutPadding()
                .encodeToString(mac.doFinal(signingInput.getBytes(StandardCharsets.US_ASCII)));
        return signingInput + "." + signature;
    }

    private String encode(String value) {
        return Base64.getUrlEncoder().withoutPadding()
                .encodeToString(value.getBytes(StandardCharsets.UTF_8));
    }
}
