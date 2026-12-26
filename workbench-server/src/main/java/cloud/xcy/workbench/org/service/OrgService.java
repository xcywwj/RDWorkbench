package cloud.xcy.workbench.org.service;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.audit.Audit;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.org.domain.Org;
import cloud.xcy.workbench.org.dto.OrgCreateCmd;
import cloud.xcy.workbench.org.dto.OrgUpdateCmd;
import cloud.xcy.workbench.org.mapper.OrgMapper;
import cloud.xcy.workbench.org.mapper.UserOrgMapper;
import cloud.xcy.workbench.org.vo.OrgVO;
import cn.dev33.satoken.stp.StpUtil;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;

@Service
@RequiredArgsConstructor
public class OrgService {

    private final OrgMapper orgMapper;
    private final UserOrgMapper userOrgMapper;
    private final CurrentUser currentUser;

    public List<OrgVO> list() {
        Long userId = currentUser.id();
        Long currentOrgId = currentUser.orgId();
        return orgMapper.selectByUser(userId).stream()
                .map(org -> OrgVO.of(org, currentOrgId))
                .toList();
    }

    public OrgVO current() {
        Long orgId = currentUser.orgId();
        Org org = orgMapper.selectById(orgId);
        if (org == null) {
            throw BizException.notFound("工作空间");
        }
        return OrgVO.of(org, orgId);
    }

    @Audit("org.create")
    @Transactional
    public OrgVO create(OrgCreateCmd cmd) {
        Long userId = currentUser.id();
        Org org = new Org();
        org.setName(cmd.name());
        org.setKind(cmd.kind() == null || cmd.kind().isBlank() ? "company" : cmd.kind());
        org.setNote(cmd.note() == null ? "" : cmd.note());
        org.setSort(0);
        org.setEnabled(true);
        org.setOwnerUserId(userId);
        orgMapper.insert(org);
        userOrgMapper.insertIgnore(userId, org.getId(), "OWNER");
        return OrgVO.of(org, currentUser.orgId());
    }

    @Audit("org.update")
    @Transactional
    public OrgVO update(Long id, OrgUpdateCmd cmd) {
        Org org = requireOwned(id);
        if (cmd.name() != null) {
            org.setName(cmd.name());
        }
        if (cmd.note() != null) {
            org.setNote(cmd.note());
        }
        if (cmd.sort() != null) {
            org.setSort(cmd.sort());
        }
        if (cmd.enabled() != null) {
            org.setEnabled(cmd.enabled());
        }
        orgMapper.updateById(org);
        return OrgVO.of(org, currentUser.orgId());
    }

    /**
     * 切换当前工作空间：只改当前 token 的会话，不影响同一账号其他端。
     */
    @Audit("org.switch")
    @Transactional
    public OrgVO switchTo(Long id) {
        Long userId = currentUser.id();
        if (orgMapper.countMembership(userId, id) == 0) {
            throw new BizException(ErrorCode.FORBIDDEN);
        }
        Org org = orgMapper.selectById(id);
        if (org == null) {
            throw BizException.notFound("工作空间");
        }
        if (!Boolean.TRUE.equals(org.getEnabled())) {
            throw new BizException(ErrorCode.INVALID_STATE, "工作空间已停用");
        }
        StpUtil.getSession().set("orgId", id);
        return OrgVO.of(org, id);
    }

    private Org requireOwned(Long id) {
        Org org = orgMapper.selectById(id);
        if (org == null) {
            throw BizException.notFound("工作空间");
        }
        if (!currentUser.id().equals(org.getOwnerUserId())) {
            throw new BizException(ErrorCode.FORBIDDEN);
        }
        return org;
    }
}
