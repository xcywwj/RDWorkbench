package cloud.xcy.workbench.kb.mapper;

import cloud.xcy.workbench.kb.domain.KbChunk;
import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import org.apache.ibatis.annotations.Delete;
import org.apache.ibatis.annotations.Mapper;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Update;

@Mapper
public interface KbChunkMapper extends BaseMapper<KbChunk> {

    @Delete("delete from kb_chunk where document_id = #{documentId}")
    int deleteByDocument(@Param("documentId") Long documentId);

    /** 本地单机版：向量以 float32 小端 BLOB 存 SQLite（不再是 pgvector 的 vector 文本）。 */
    @Update("update kb_chunk set embedding = #{vec} where id = #{id}")
    int updateEmbedding(@Param("id") Long id, @Param("vec") byte[] vector);
}
