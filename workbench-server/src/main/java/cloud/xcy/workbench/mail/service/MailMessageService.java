package cloud.xcy.workbench.mail.service;

import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.mail.domain.Mail;
import cloud.xcy.workbench.mail.mapper.MailMapper;
import cloud.xcy.workbench.mail.vo.MailVO;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;
import cloud.xcy.workbench.common.exception.BizException;
import java.util.Collection;

@Service
@RequiredArgsConstructor
public class MailMessageService {

    private final MailMapper mailMapper;
    private final CurrentUser currentUser;

    public PageResult<MailVO> page(long page, long size, Long accountId, String keyword) {
        Page<Mail> query = new Page<>(Math.max(page, 1), Math.min(Math.max(size, 1), 200));
        LambdaQueryWrapper<Mail> wrapper = Wrappers.<Mail>lambdaQuery()
                .eq(Mail::getOrgId, currentUser.orgId())
                .eq(accountId != null, Mail::getAccountId, accountId)
                .like(StringUtils.hasText(keyword), Mail::getSubject, keyword)
                .orderByDesc(Mail::getMailDate)
                .orderByDesc(Mail::getId);
        return PageResult.of(mailMapper.selectPage(query, wrapper), MailVO::from);
    }

    @Transactional
    public void markRead(Long id, boolean read) {
        Mail mail = mailMapper.selectById(id);
        if (mail == null || !mail.getOrgId().equals(currentUser.orgId())) {
            return;
        }
        mail.setIsRead(read ? 1 : 0);
        mailMapper.updateById(mail);
    }

    public int markRead(Collection<Long> ids) {
        long orgId = currentUser.orgId();
        Long matched = mailMapper.selectCount(Wrappers.<Mail>lambdaQuery()
                .eq(Mail::getOrgId, orgId).eq(Mail::getFolder, "收件箱").in(Mail::getId, ids));
        if (matched != ids.size()) { throw BizException.notFound("部分收件箱邮件"); }
        return mailMapper.update(null, Wrappers.<Mail>lambdaUpdate()
                .eq(Mail::getOrgId, orgId).eq(Mail::getFolder, "收件箱")
                .eq(Mail::getIsRead, 0).in(Mail::getId, ids).set(Mail::getIsRead, 1));
    }
}
