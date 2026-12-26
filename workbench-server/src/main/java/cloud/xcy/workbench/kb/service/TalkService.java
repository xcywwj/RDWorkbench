package cloud.xcy.workbench.kb.service;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.audit.Audit;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.kb.domain.Talk;
import cloud.xcy.workbench.kb.dto.TalkDtos;
import cloud.xcy.workbench.kb.mapper.TalkMapper;
import cloud.xcy.workbench.kb.vo.TalkVO;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

import java.time.LocalDate;

@Service
@RequiredArgsConstructor
public class TalkService {

    private final TalkMapper talkMapper;
    private final CurrentUser currentUser;

    public PageResult<TalkVO> page(long page, long size, String keyword) {
        Page<Talk> query = new Page<>(Math.max(page, 1), Math.min(Math.max(size, 1), 100));
        LambdaQueryWrapper<Talk> wrapper = Wrappers.<Talk>lambdaQuery()
                .eq(Talk::getOrgId, currentUser.orgId())
                .and(StringUtils.hasText(keyword), w -> w
                        .like(Talk::getTitle, keyword)
                        .or()
                        .like(Talk::getContent, keyword))
                .orderByDesc(Talk::getTalkDate)
                .orderByDesc(Talk::getId);
        return PageResult.of(talkMapper.selectPage(query, wrapper), TalkVO::from);
    }

    public TalkVO get(Long id) {
        return TalkVO.from(require(id));
    }

    @Audit("talk.create")
    @Transactional
    public TalkVO create(TalkDtos.Create cmd) {
        Talk entity = new Talk();
        entity.setOrgId(currentUser.orgId());
        entity.setMemberId(cmd.memberId() == null ? 0L : cmd.memberId());
        entity.setTitle(cmd.title());
        entity.setContent(cmd.content() == null ? "" : cmd.content());
        entity.setTalkDate(cmd.talkDate() == null ? LocalDate.now() : cmd.talkDate());
        talkMapper.insert(entity);
        return TalkVO.from(entity);
    }

    @Audit("talk.update")
    @Transactional
    public TalkVO update(Long id, TalkDtos.Update cmd) {
        Talk entity = require(id);
        if (cmd.memberId() != null) {
            entity.setMemberId(cmd.memberId());
        }
        if (cmd.title() != null) {
            entity.setTitle(cmd.title());
        }
        if (cmd.content() != null) {
            entity.setContent(cmd.content());
        }
        if (cmd.talkDate() != null) {
            entity.setTalkDate(cmd.talkDate());
        }
        talkMapper.updateById(entity);
        return TalkVO.from(talkMapper.selectById(id));
    }

    @Audit("talk.delete")
    @Transactional
    public void delete(Long id) {
        require(id);
        talkMapper.deleteById(id);
    }

    private Talk require(Long id) {
        Talk entity = talkMapper.selectById(id);
        if (entity == null) {
            throw BizException.notFound("沟通记录");
        }
        if (!entity.getOrgId().equals(currentUser.orgId())) {
            throw new BizException(ErrorCode.FORBIDDEN);
        }
        return entity;
    }
}
