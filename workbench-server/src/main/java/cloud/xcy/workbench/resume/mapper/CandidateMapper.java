package cloud.xcy.workbench.resume.mapper;

import cloud.xcy.workbench.resume.domain.Candidate;
import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import org.apache.ibatis.annotations.Mapper;

@Mapper
public interface CandidateMapper extends BaseMapper<Candidate> {
}
