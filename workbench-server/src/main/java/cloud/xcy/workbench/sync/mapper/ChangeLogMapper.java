package cloud.xcy.workbench.sync.mapper;

import cloud.xcy.workbench.sync.domain.ChangeLog;
import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import org.apache.ibatis.annotations.Mapper;

@Mapper
public interface ChangeLogMapper extends BaseMapper<ChangeLog> {
}
