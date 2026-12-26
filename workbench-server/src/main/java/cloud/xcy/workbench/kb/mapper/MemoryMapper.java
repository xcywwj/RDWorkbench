package cloud.xcy.workbench.kb.mapper;

import cloud.xcy.workbench.kb.domain.Memory;
import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import org.apache.ibatis.annotations.Mapper;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;
import org.apache.ibatis.annotations.Update;

import java.util.List;

@Mapper
public interface MemoryMapper extends BaseMapper<Memory> {

    /** 本地单机版：embedding 是 SQLite BLOB（float32 小端）。 */
    @Update("update memories set embedding = #{vec} where id = #{id}")
    int updateEmbedding(@Param("id") Long id, @Param("vec") byte[] vector);

    /** 语义召回的候选集：未过期、已有向量的记忆；余弦排序在 Java 里做（单机量小）。 */
    @Select("""
            select * from memories
            where org_id = #{orgId}
              and embedding is not null
              and (expires_at is null or expires_at > datetime('now'))
            """)
    List<Memory> selectEmbedded(@Param("orgId") Long orgId);

    @Update("update memories set last_used_at = datetime('now'), use_count = use_count + 1 where id = #{id}")
    int touch(@Param("id") Long id);

    @Select("select id from memories where org_id = #{orgId} and embedding is null limit #{limit}")
    List<Long> idsWithoutEmbedding(@Param("orgId") Long orgId, @Param("limit") int limit);
}
