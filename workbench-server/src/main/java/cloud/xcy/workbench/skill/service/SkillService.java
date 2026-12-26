package cloud.xcy.workbench.skill.service;

import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.skill.domain.Skill;
import cloud.xcy.workbench.skill.mapper.SkillMapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.OffsetDateTime;
import java.util.List;

@Service
@RequiredArgsConstructor
public class SkillService {

    private final SkillMapper mapper;
    private final CurrentUser currentUser;

    public record Cmd(String slug, String name, String summary, String whenToUse, String steps,
                      String source, Integer enabled, String scope, String tools,
                      Integer allowLocal, String template) {
    }

    public List<Skill> list() {
        return mapper.selectList(Wrappers.<Skill>lambdaQuery()
                .eq(Skill::getOrgId, currentUser.orgId())
                .orderByDesc(Skill::getUpdatedAt));
    }

    /** Called by the confirmed agent action, within its existing transaction. */
    public Skill createProcedure(String slug, String name, String summary, String steps) {
        if (!slug.matches("[a-z0-9][a-z0-9-]{1,63}") || name.isBlank() || name.length() > 128 ||
                summary.isBlank() || summary.length() > 512 || steps.isBlank() || steps.length() > 8000) {
            throw new BizException(ErrorCode.BAD_REQUEST, "技能名称、标识或步骤格式无效");
        }
        if (mapper.selectCount(Wrappers.<Skill>lambdaQuery().eq(Skill::getOrgId, currentUser.orgId())
                .eq(Skill::getSlug, slug)) > 0) {
            throw new BizException(ErrorCode.DUPLICATED, "已有同标识技能");
        }
        return save(null, new Cmd(slug, name, summary, "", steps, "ai", 1, "general", "", 0, ""));
    }

    @Transactional
    public Skill save(Long id, Cmd cmd) {
        Skill s = id != null ? require(id) : null;
        if (s == null) {
            s = new Skill();
            s.setOrgId(currentUser.orgId());
            s.setCreatedAt(OffsetDateTime.now());
            s.setUses(0);
        }
        if (cmd.slug() != null) s.setSlug(cmd.slug());
        if (cmd.name() != null) s.setName(cmd.name());
        if (cmd.summary() != null) s.setSummary(cmd.summary());
        if (cmd.whenToUse() != null) s.setWhenToUse(cmd.whenToUse());
        if (cmd.steps() != null) s.setSteps(cmd.steps());
        if (cmd.source() != null) s.setSource(cmd.source());
        if (cmd.enabled() != null) s.setEnabled(cmd.enabled());
        if (cmd.scope() != null) s.setScope(cmd.scope());
        if (cmd.tools() != null) s.setTools(cmd.tools());
        if (cmd.allowLocal() != null) s.setAllowLocal(cmd.allowLocal());
        if (cmd.template() != null) s.setTemplate(cmd.template());
        s.setUpdatedAt(OffsetDateTime.now());
        if (s.getId() == null) mapper.insert(s); else mapper.updateById(s);
        return s;
    }

    public void delete(Long id) {
        mapper.delete(Wrappers.<Skill>lambdaQuery()
                .eq(Skill::getId, id)
                .eq(Skill::getOrgId, currentUser.orgId()));
    }

    public void incUse(Long id) {
        Skill s = mapper.selectById(id);
        if (s == null || !s.getOrgId().equals(currentUser.orgId())) return;
        s.setUses((s.getUses() == null ? 0 : s.getUses()) + 1);
        mapper.updateById(s);
    }

    private Skill require(Long id) {
        Skill s = mapper.selectById(id);
        if (s == null || !s.getOrgId().equals(currentUser.orgId())) {
            throw cloud.xcy.workbench.common.exception.BizException.notFound("技能");
        }
        return s;
    }
}
