package cloud.xcy.workbench.work.mapper;

import cloud.xcy.workbench.work.domain.TaskItem;
import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import org.apache.ibatis.annotations.Mapper;

@Mapper
public interface TaskMapper extends BaseMapper<TaskItem> {
}
