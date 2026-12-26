package cloud.xcy.workbench.agent.mapper;

import cloud.xcy.workbench.agent.domain.AiRun;
import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import org.apache.ibatis.annotations.Mapper;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;

import java.time.OffsetDateTime;

@Mapper
public interface AiRunMapper extends BaseMapper<AiRun> {

    /** 配额统计：某组织在时间点之后累计消耗的 token。 */
    @Select("""
            select coalesce(sum(prompt_tokens + completion_tokens), 0)
            from ai_runs
            where org_id = #{orgId} and created_at >= #{since}
            """)
    long sumTokensSince(@Param("orgId") Long orgId, @Param("since") OffsetDateTime since);
}
