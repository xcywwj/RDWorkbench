package cloud.xcy.workbench.org.mapper;

import cloud.xcy.workbench.org.domain.Org;
import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import org.apache.ibatis.annotations.Mapper;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;

import java.util.List;

@Mapper
public interface OrgMapper extends BaseMapper<Org> {

    @Select("""
            select o.* from orgs o
            join sys_user_org uo on uo.org_id = o.id
            where uo.user_id = #{userId}
            order by o.sort, o.id
            """)
    List<Org> selectByUser(@Param("userId") Long userId);

    @Select("select count(*) from sys_user_org where user_id = #{userId} and org_id = #{orgId}")
    int countMembership(@Param("userId") Long userId, @Param("orgId") Long orgId);
}
