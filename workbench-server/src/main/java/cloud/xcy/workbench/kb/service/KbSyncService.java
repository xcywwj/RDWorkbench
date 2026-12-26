package cloud.xcy.workbench.kb.service;

import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.kb.domain.Memory;
import cloud.xcy.workbench.kb.domain.Talk;
import cloud.xcy.workbench.kb.mapper.MemoryMapper;
import cloud.xcy.workbench.kb.mapper.TalkMapper;
import cloud.xcy.workbench.kb.vo.SyncResultVO;
import cloud.xcy.workbench.work.domain.Meeting;
import cloud.xcy.workbench.work.domain.Report;
import cloud.xcy.workbench.work.mapper.MeetingMapper;
import cloud.xcy.workbench.work.mapper.ReportMapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/**
 * 多源语料接入：把日志、会议、员工沟通、AI 记忆同步为知识库文档。
 * 用 source_type + source_id 去重；内容不变跳过，变了重建切片。
 */
@Service
@RequiredArgsConstructor
public class KbSyncService {

    private final ReportMapper reportMapper;
    private final MeetingMapper meetingMapper;
    private final TalkMapper talkMapper;
    private final MemoryMapper memoryMapper;
    private final KbDocumentService documentService;
    private final CurrentUser currentUser;

    @Transactional
    public SyncResultVO sync() {
        return sync(currentUser.orgId());
    }

    /** 定时任务/后台线程用：显式传 orgId，不依赖登录上下文。 */
    @Transactional
    public SyncResultVO sync(Long orgId) {
        int count = 0;

        for (Report report : reportMapper.selectList(Wrappers.<Report>lambdaQuery().eq(Report::getOrgId, orgId))) {
            documentService.upsertFromSource(orgId, "report", report.getId(),
                    defaultTitle(report.getTitle(), "汇报 " + report.getId()),
                    "report", report.getContent());
            count++;
        }
        for (Meeting meeting : meetingMapper.selectList(Wrappers.<Meeting>lambdaQuery().eq(Meeting::getOrgId, orgId))) {
            documentService.upsertFromSource(orgId, "meeting", meeting.getId(),
                    defaultTitle(meeting.getTitle(), "会议 " + meeting.getId()),
                    "meeting", meeting.getMinutes());
            count++;
        }
        for (Talk talk : talkMapper.selectList(Wrappers.<Talk>lambdaQuery().eq(Talk::getOrgId, orgId))) {
            documentService.upsertFromSource(orgId, "talk", talk.getId(),
                    defaultTitle(talk.getTitle(), "沟通 " + talk.getId()),
                    "talk", talk.getContent());
            count++;
        }
        for (Memory memory : memoryMapper.selectList(Wrappers.<Memory>lambdaQuery().eq(Memory::getOrgId, orgId))) {
            documentService.upsertFromSource(orgId, "memory", memory.getId(),
                    defaultTitle(null, "记忆 " + memory.getId()),
                    "memory", memory.getContent());
            count++;
        }
        return new SyncResultVO(count);
    }

    private static String defaultTitle(String title, String fallback) {
        return title == null || title.isBlank() ? fallback : title;
    }
}
