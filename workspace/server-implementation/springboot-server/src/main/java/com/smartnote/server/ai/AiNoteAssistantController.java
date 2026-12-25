package com.smartnote.server.ai;

import java.util.Map;

import com.smartnote.server.account.CurrentAccountRepository;
import com.smartnote.server.security.JwtUserId;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RestController;

@RestController
public class AiNoteAssistantController {

    private final CurrentAccountRepository accounts;
    private final AiNoteSummaryService summaries;
    private final AiNoteEditService edits;

    public AiNoteAssistantController(
            CurrentAccountRepository accounts,
            AiNoteSummaryService summaries,
            AiNoteEditService edits) {
        this.accounts = accounts;
        this.summaries = summaries;
        this.edits = edits;
    }

    @PostMapping("/api/v1/ai/notes/summary/")
    public ResponseEntity<?> summarize(
            @AuthenticationPrincipal Jwt jwt,
            @RequestBody(required = false) AiNoteSummaryRequest request) {
        long accountId = JwtUserId.require(jwt.getClaims().get("user_id"));
        if (!accounts.isActiveById(accountId)) {
            return ResponseEntity.status(HttpStatus.UNAUTHORIZED)
                    .body(Map.of(
                            "detail", "Given token not valid for any token type",
                            "code", "token_not_valid"));
        }
        if (request == null) {
            return badRequest("标题和 Markdown 正文不能为空。");
        }

        try {
            return ResponseEntity.ok(
                    summaries.summarize(request.title(), request.contentMarkdown()));
        } catch (IllegalArgumentException exception) {
            return badRequest(exception.getMessage());
        } catch (AiNoteSummaryService.InvalidSummaryException exception) {
            return ResponseEntity.status(HttpStatus.BAD_GATEWAY)
                    .body(Map.of("detail", "AI 模型返回的摘要不符合格式或长度要求，请重试。"));
        } catch (AiProviderUnavailableException exception) {
            return ResponseEntity.status(HttpStatus.SERVICE_UNAVAILABLE)
                    .body(Map.of("detail", "AI 模型尚未配置，暂时无法生成摘要。"));
        }
    }

    @PostMapping("/api/v1/ai/notes/edit/")
    public ResponseEntity<?> edit(
            @AuthenticationPrincipal Jwt jwt,
            @RequestBody(required = false) AiNoteEditRequest request) {
        long accountId = JwtUserId.require(jwt.getClaims().get("user_id"));
        if (!accounts.isActiveById(accountId)) {
            return ResponseEntity.status(HttpStatus.UNAUTHORIZED)
                    .body(Map.of(
                            "detail", "Given token not valid for any token type",
                            "code", "token_not_valid"));
        }
        if (request == null) {
            return badRequest("标题、Markdown 正文和修改指令不能为空。");
        }

        try {
            return ResponseEntity.ok(edits.edit(
                    request.title(),
                    request.contentMarkdown(),
                    request.instruction()));
        } catch (IllegalArgumentException exception) {
            return badRequest(exception.getMessage());
        } catch (AiProviderUnavailableException exception) {
            return ResponseEntity.status(HttpStatus.SERVICE_UNAVAILABLE)
                    .body(Map.of(
                            "detail", "AI 模型尚未配置或暂时不可用，未修改笔记。"));
        }
    }

    private ResponseEntity<Map<String, String>> badRequest(String detail) {
        return ResponseEntity.badRequest().body(Map.of("detail", detail));
    }
}
