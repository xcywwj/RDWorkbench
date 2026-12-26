package cloud.xcy.workbench.work.service;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.audit.Audit;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.work.domain.Member;
import cloud.xcy.workbench.work.dto.MemberDtos;
import cloud.xcy.workbench.work.mapper.MemberMapper;
import cloud.xcy.workbench.work.vo.MemberVO;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

@Service
@RequiredArgsConstructor
public class MemberService {

    private final MemberMapper memberMapper;
    private final CurrentUser currentUser;

    public PageResult<MemberVO> page(long page, long size, String keyword, String status) {
        Page<Member> query = new Page<>(Math.max(page, 1), Math.min(Math.max(size, 1), 100));
        LambdaQueryWrapper<Member> wrapper = Wrappers.<Member>lambdaQuery()
                .eq(Member::getOrgId, currentUser.orgId())
                .eq(StringUtils.hasText(status), Member::getStatus, status)
                .like(StringUtils.hasText(keyword), Member::getName, keyword)
                .orderByDesc(Member::getUpdatedAt);
        return PageResult.of(memberMapper.selectPage(query, wrapper), MemberVO::from);
    }

    public MemberVO get(Long id) {
        return MemberVO.from(require(id));
    }

    @Audit("member.create")
    @Transactional
    public MemberVO create(MemberDtos.Create cmd) {
        Member entity = new Member();
        entity.setOrgId(currentUser.orgId());
        entity.setName(cmd.name());
        entity.setRole(value(cmd.role()));
        entity.setEmail(value(cmd.email()));
        entity.setStatus(StringUtils.hasText(cmd.status()) ? cmd.status() : "在岗");
        entity.setLoad(cmd.load() == null ? 0 : cmd.load());
        entity.setNote(value(cmd.note()));
        memberMapper.insert(entity);
        return MemberVO.from(entity);
    }

    @Audit("member.update")
    @Transactional
    public MemberVO update(Long id, MemberDtos.Update cmd) {
        Member entity = require(id);
        if (cmd.name() != null) {
            entity.setName(cmd.name());
        }
        if (cmd.role() != null) {
            entity.setRole(cmd.role());
        }
        if (cmd.email() != null) {
            entity.setEmail(cmd.email());
        }
        if (cmd.status() != null) {
            entity.setStatus(cmd.status());
        }
        if (cmd.load() != null) {
            entity.setLoad(cmd.load());
        }
        if (cmd.note() != null) {
            entity.setNote(cmd.note());
        }
        memberMapper.updateById(entity);
        return MemberVO.from(memberMapper.selectById(id));
    }

    @Audit("member.delete")
    @Transactional
    public void delete(Long id) {
        require(id);
        memberMapper.deleteById(id);
    }

    private Member require(Long id) {
        Member entity = memberMapper.selectById(id);
        if (entity == null) {
            throw BizException.notFound("成员");
        }
        if (!entity.getOrgId().equals(currentUser.orgId())) {
            throw new BizException(ErrorCode.FORBIDDEN);
        }
        return entity;
    }

    private static String value(String source) {
        return source == null ? "" : source;
    }
}
