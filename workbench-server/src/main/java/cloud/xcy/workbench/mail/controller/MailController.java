package cloud.xcy.workbench.mail.controller;

import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.common.security.OrgGuard;
import cloud.xcy.workbench.mail.dto.MailDtos;
import cloud.xcy.workbench.mail.dto.SendMailCmd;
import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.mail.service.MailAccountService;
import cloud.xcy.workbench.mail.service.MailMessageService;
import cloud.xcy.workbench.mail.service.MailReceiver;
import cloud.xcy.workbench.mail.service.MailSender;
import cloud.xcy.workbench.mail.vo.MailAccountVO;
import cloud.xcy.workbench.mail.vo.MailVO;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

@RestController
@RequestMapping("/api/v1/mail")
@RequiredArgsConstructor
public class MailController {

    private final MailAccountService accountService;
    private final MailMessageService messageService;
    private final MailReceiver receiver;
    private final MailSender sender;
    private final CurrentUser currentUser;
    private final OrgGuard orgGuard;

    @GetMapping("/accounts")
    public Result<List<MailAccountVO>> accounts() {
        return Result.ok(accountService.list());
    }

    @PostMapping("/accounts")
    public Result<MailAccountVO> create(@RequestBody MailDtos.AccountCmd cmd) {
        orgGuard.requireAdmin();
        return Result.ok(accountService.create(cmd));
    }

    @PatchMapping("/accounts/{id}")
    public Result<MailAccountVO> update(@PathVariable Long id, @RequestBody MailDtos.AccountCmd cmd) {
        orgGuard.requireAdmin();
        return Result.ok(accountService.update(id, cmd));
    }

    @DeleteMapping("/accounts/{id}")
    public Result<Void> delete(@PathVariable Long id) {
        orgGuard.requireAdmin();
        accountService.delete(id);
        return Result.ok();
    }

    @GetMapping("/messages")
    public Result<PageResult<MailVO>> messages(@RequestParam(required = false) Long accountId,
                                               @RequestParam(defaultValue = "1") long page,
                                               @RequestParam(defaultValue = "50") long size,
                                               @RequestParam(required = false) String keyword) {
        return Result.ok(messageService.page(page, size, accountId, keyword));
    }

    @PatchMapping("/messages/{id}/read")
    public Result<Void> markRead(@PathVariable Long id) {
        messageService.markRead(id, true);
        return Result.ok();
    }

    /** 发信：服务端 SMTP，发完存「已发送」。 */
    @PostMapping("/send")
    public Result<Void> send(@jakarta.validation.Valid @RequestBody SendMailCmd cmd) {
        sender.send(currentUser.orgId(), cmd);
        return Result.ok();
    }

    /** 手动触发一次收信，返回新增封数。 */
    @PostMapping("/accounts/{id}/sync")
    public Result<Integer> sync(@PathVariable Long id) {
        var account = accountService.requireInOrg(id, currentUser.orgId());
        try {
            return Result.ok(receiver.sync(account, account.getOrgId()));
        } catch (Exception ex) {
            String detail = ex.getMessage() == null ? ex.getClass().getSimpleName() : ex.getMessage();
            accountService.updateSyncState(id, java.time.OffsetDateTime.now(), detail, null);
            throw new cloud.xcy.workbench.common.exception.BizException(
                    cloud.xcy.workbench.common.api.ErrorCode.INVALID_STATE, "收信失败，请检查邮箱配置");
        }
    }
}
