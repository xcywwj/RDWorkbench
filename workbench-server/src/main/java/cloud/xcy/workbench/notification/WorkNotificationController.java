package cloud.xcy.workbench.notification;

import cloud.xcy.workbench.common.api.Result;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.*;

import java.util.List;

@RestController
@RequiredArgsConstructor
@RequestMapping("/api/v1/notifications")
public class WorkNotificationController {
    private final WorkNotificationService notifications;
    private final org.springframework.beans.factory.ObjectProvider<cloud.xcy.workbench.mail.watch.MailWatchJob> mailWatchJob;
    private final cloud.xcy.workbench.common.security.CurrentUser user;

    @PostMapping("/mail-watch/{mailId}/review")
    public Result<WorkNotificationService.MailDelivery> reviewMail(@PathVariable long mailId) throws Exception {
        notifications.requireMailWatchOwner();
        var job = mailWatchJob.getIfAvailable();
        if (job == null) {
            throw new cloud.xcy.workbench.common.exception.BizException(
                    cloud.xcy.workbench.common.api.ErrorCode.INVALID_STATE, "邮件值守未启用");
        }
        job.reviewOne(user.orgId(), mailId);
        return Result.ok(notifications.deliverReviewedMail(mailId));
    }

    @GetMapping
    public Result<List<WorkNotificationService.Item>> list() {
        return Result.ok(notifications.list());
    }

    @GetMapping("/mail-watch")
    public Result<List<WorkNotificationService.MailWatchStatus>> mailWatch() {
        return Result.ok(notifications.mailWatchStatus());
    }

    @GetMapping("/mail-watch/rules")
    public Result<List<cloud.xcy.workbench.mail.watch.MailWatchRuleService.Rule>> mailRules() {
        return Result.ok(notifications.mailWatchRules());
    }

    public record MailRuleUpdate(String ruleText, Boolean important, Boolean enabled) {
    }

    @PatchMapping("/mail-watch/rules/{id}")
    public Result<Void> updateMailRule(@PathVariable long id, @RequestBody MailRuleUpdate body) {
        notifications.updateMailRule(id, body.ruleText(), body.important(), body.enabled());
        return Result.ok();
    }

    @DeleteMapping("/mail-watch/rules/{id}")
    public Result<Void> deleteMailRule(@PathVariable long id) {
        notifications.deleteMailRule(id);
        return Result.ok();
    }

    public record ProposalDecide(@jakarta.validation.constraints.NotNull Boolean accept) {
    }

    @PostMapping("/{id}/proposal-decide")
    public Result<Void> proposalDecide(@PathVariable long id,
                                       @jakarta.validation.Valid @RequestBody ProposalDecide body) {
        notifications.decideProposal(id, body.accept());
        return Result.ok();
    }

    public record MailFeedback(@jakarta.validation.constraints.NotNull Boolean important) {}

    @PostMapping("/{id}/mail-feedback")
    public Result<Void> mailFeedback(@PathVariable long id, @jakarta.validation.Valid @RequestBody MailFeedback body) {
        notifications.mailFeedback(id, body.important());
        return Result.ok();
    }

    @PostMapping("/{id}/open")
    public Result<WorkNotificationService.Detail> open(@PathVariable long id) {
        return Result.ok(notifications.open(id));
    }
}
