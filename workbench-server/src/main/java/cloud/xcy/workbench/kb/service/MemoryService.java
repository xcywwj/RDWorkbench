package cloud.xcy.workbench.kb.service;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.audit.Audit;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.kb.domain.Memory;
import cloud.xcy.workbench.kb.dto.MemoryDtos;
import cloud.xcy.workbench.kb.mapper.MemoryMapper;
import cloud.xcy.workbench.kb.vo.MemoryVO;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

@Service
@RequiredArgsConstructor
public class MemoryService {

    private final MemoryMapper memoryMapper;
    private final CurrentUser currentUser;
    private final MemoryRecallService memoryRecallService;

    public PageResult<MemoryVO> page(long page, long size, String kind, String keyword) {
        Page<Memory> query = new Page<>(Math.max(page, 1), Math.min(Math.max(size, 1), 100));
        LambdaQueryWrapper<Memory> wrapper = Wrappers.<Memory>lambdaQuery()
                .eq(Memory::getOrgId, currentUser.orgId())
                .eq(StringUtils.hasText(kind), Memory::getKind, kind)
                .like(StringUtils.hasText(keyword), Memory::getContent, keyword)
                .orderByDesc(Memory::getId);
        return PageResult.of(memoryMapper.selectPage(query, wrapper), MemoryVO::from);
    }

    public MemoryVO get(Long id) {
        return MemoryVO.from(require(id));
    }

    @Audit("memory.create")
    @Transactional
    public MemoryVO create(MemoryDtos.Create cmd) {
        Memory entity = new Memory();
        entity.setOrgId(currentUser.orgId());
        entity.setKind(StringUtils.hasText(cmd.kind()) ? cmd.kind() : "fact");
        entity.setContent(cmd.content());
        entity.setSource(StringUtils.hasText(cmd.source()) ? cmd.source() : "manual");
        entity.setSourceType(StringUtils.hasText(cmd.source()) ? cmd.source() : "manual");
        entity.setConfidence(1.0f);
        entity.setUseCount(0);
        memoryMapper.insert(entity);
        // 写入后异步生成向量（失败不影响落库，检索自动降级关键词）
        memoryRecallService.embedAsync(entity.getId(), entity.getContent());
        return MemoryVO.from(entity);
    }

    @Audit("memory.update")
    @Transactional
    public MemoryVO update(Long id, MemoryDtos.Update cmd) {
        Memory entity = require(id);
        if (cmd.kind() != null) {
            entity.setKind(cmd.kind());
        }
        if (cmd.content() != null && !cmd.content().equals(entity.getContent())) {
            entity.setContent(cmd.content());
            memoryRecallService.embedAsync(entity.getId(), cmd.content());
        }
        if (cmd.source() != null) {
            entity.setSource(cmd.source());
        }
        memoryMapper.updateById(entity);
        return MemoryVO.from(memoryMapper.selectById(id));
    }

    @Audit("memory.delete")
    @Transactional
    public void delete(Long id) {
        require(id);
        memoryMapper.deleteById(id);
    }

    private Memory require(Long id) {
        Memory entity = memoryMapper.selectById(id);
        if (entity == null) {
            throw BizException.notFound("记忆");
        }
        if (!entity.getOrgId().equals(currentUser.orgId())) {
            throw new BizException(ErrorCode.FORBIDDEN);
        }
        return entity;
    }
}
