package cloud.xcy.workbench.agent.brief;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import org.apache.ibatis.annotations.Insert;
import org.apache.ibatis.annotations.Mapper;
import org.apache.ibatis.annotations.Param;

import java.time.OffsetDateTime;

@Mapper
public interface BriefArchiveMapper extends BaseMapper<BriefArchive> {

    /** 幂等占位：同一份报告并发归档时只有一条能插入成功。 */
    @Insert("""
            insert into brief_archive(report_id, org_id, session_id, message_id, created_at)
            values(#{reportId}, #{orgId}, #{sessionId}, #{messageId}, #{createdAt})
            on conflict (report_id) do nothing
            """)
    int insertIgnore(@Param("reportId") Long reportId,
                     @Param("orgId") Long orgId,
                     @Param("sessionId") Long sessionId,
                     @Param("messageId") Long messageId,
                     @Param("createdAt") OffsetDateTime createdAt);
}
