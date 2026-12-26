package cloud.xcy.workbench.mail.service;

import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.mail.domain.MailDraft;
import cloud.xcy.workbench.mail.domain.MailOutbox;
import cloud.xcy.workbench.mail.mapper.MailDraftMapper;
import cloud.xcy.workbench.mail.mapper.MailOutboxMapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.time.OffsetDateTime;
import java.time.ZoneId;
import java.util.List;

@Service
@RequiredArgsConstructor
public class MailComposeService {

    private final MailDraftMapper draftMapper;
    private final MailOutboxMapper outboxMapper;
    private final CurrentUser currentUser;

    public record DraftCmd(Long accountId, String toAddr, String subject, String body, String tone, String status) {
    }

    public record OutboxCmd(Long draftId, Long accountId, String toAddr, String subject, String body,
                            String sendAt, String status) {
    }

    public List<MailDraft> drafts() {
        return draftMapper.selectList(Wrappers.<MailDraft>lambdaQuery()
                .eq(MailDraft::getOrgId, currentUser.orgId())
                .orderByDesc(MailDraft::getId));
    }

    private MailDraft requireDraft(Long id) {
        MailDraft d = draftMapper.selectById(id);
        if (d == null || !d.getOrgId().equals(currentUser.orgId())) {
            throw cloud.xcy.workbench.common.exception.BizException.notFound("草稿");
        }
        return d;
    }

    private MailOutbox requireOutbox(Long id) {
        MailOutbox o = outboxMapper.selectById(id);
        if (o == null || !o.getOrgId().equals(currentUser.orgId())) {
            throw cloud.xcy.workbench.common.exception.BizException.notFound("发件箱记录");
        }
        return o;
    }

    @Transactional
    public MailDraft saveDraft(Long id, DraftCmd cmd) {
        MailDraft d = id != null ? requireDraft(id) : null;
        if (d == null) {
            d = new MailDraft();
            d.setOrgId(currentUser.orgId());
            d.setCreatedAt(OffsetDateTime.now());
        }
        if (cmd.accountId() != null) d.setAccountId(cmd.accountId());
        if (cmd.toAddr() != null) d.setToAddr(cmd.toAddr());
        if (cmd.subject() != null) d.setSubject(cmd.subject());
        if (cmd.body() != null) d.setBody(cmd.body());
        if (cmd.tone() != null) d.setTone(cmd.tone());
        if (cmd.status() != null) d.setStatus(cmd.status());
        if (d.getId() == null) draftMapper.insert(d); else draftMapper.updateById(d);
        return d;
    }

    public void deleteDraft(Long id) {
        draftMapper.delete(com.baomidou.mybatisplus.core.toolkit.Wrappers.<MailDraft>lambdaQuery()
                .eq(MailDraft::getId, id)
                .eq(MailDraft::getOrgId, currentUser.orgId()));
    }

    public List<MailOutbox> outbox() {
        return outboxMapper.selectList(Wrappers.<MailOutbox>lambdaQuery()
                .eq(MailOutbox::getOrgId, currentUser.orgId())
                .orderByDesc(MailOutbox::getId));
    }

    @Transactional
    public MailOutbox saveOutbox(Long id, OutboxCmd cmd) {
        MailOutbox o = id != null ? requireOutbox(id) : null;
        if (o == null) {
            o = new MailOutbox();
            o.setOrgId(currentUser.orgId());
            o.setCreatedAt(OffsetDateTime.now());
        }
        if (cmd.draftId() != null) o.setDraftId(cmd.draftId());
        if (cmd.accountId() != null) o.setAccountId(cmd.accountId());
        if (cmd.toAddr() != null) o.setToAddr(cmd.toAddr());
        if (cmd.subject() != null) o.setSubject(cmd.subject());
        if (cmd.body() != null) o.setBody(cmd.body());
        if (cmd.sendAt() != null && !cmd.sendAt().isBlank()) {
            o.setSendAt(LocalDateTime.parse(cmd.sendAt().replace(" ", "T"))
                    .atZone(ZoneId.systemDefault()).toOffsetDateTime());
        }
        if (cmd.status() != null) o.setStatus(cmd.status());
        if (o.getId() == null) outboxMapper.insert(o); else outboxMapper.updateById(o);
        return o;
    }

    @Transactional
    public void setOutboxStatus(Long id, String status) {
        MailOutbox o = requireOutbox(id);
        o.setStatus(status);
        outboxMapper.updateById(o);
    }
}
