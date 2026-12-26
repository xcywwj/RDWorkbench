package cloud.xcy.workbench.schedule.mapper;

import cloud.xcy.workbench.schedule.domain.ScheduledJob;
import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import org.apache.ibatis.annotations.Mapper;

@Mapper
public interface ScheduledJobMapper extends BaseMapper<ScheduledJob> {
}
