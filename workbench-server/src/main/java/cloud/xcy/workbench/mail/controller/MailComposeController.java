package cloud.xcy.workbench.mail.controller;

import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.mail.domain.MailDraft;
import cloud.xcy.workbench.mail.domain.MailOutbox;
import cloud.xcy.workbench.mail.service.MailComposeService;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

@RestController
@RequestMapping("/api/v1/mail")
@RequiredArgsConstructor
public class MailComposeController {

    private final MailComposeService composeService;

    @GetMapping("/drafts")
    public Result<List<MailDraft>> drafts() {
        return Result.ok(composeService.drafts());
    }

    @PostMapping("/drafts")
    public Result<MailDraft> createDraft(@RequestBody MailComposeService.DraftCmd cmd) {
        return Result.ok(composeService.saveDraft(null, cmd));
    }

    @PatchMapping("/drafts/{id}")
    public Result<MailDraft> updateDraft(@PathVariable Long id, @RequestBody MailComposeService.DraftCmd cmd) {
        return Result.ok(composeService.saveDraft(id, cmd));
    }

    @DeleteMapping("/drafts/{id}")
    public Result<Void> deleteDraft(@PathVariable Long id) {
        composeService.deleteDraft(id);
        return Result.ok();
    }

    @GetMapping("/outbox")
    public Result<List<MailOutbox>> outbox() {
        return Result.ok(composeService.outbox());
    }

    @PostMapping("/outbox")
    public Result<MailOutbox> createOutbox(@RequestBody MailComposeService.OutboxCmd cmd) {
        return Result.ok(composeService.saveOutbox(null, cmd));
    }

    @PatchMapping("/outbox/{id}/status")
    public Result<Void> setOutboxStatus(@PathVariable Long id, @RequestBody java.util.Map<String, String> body) {
        composeService.setOutboxStatus(id, body.getOrDefault("status", "待发送"));
        return Result.ok();
    }
}
