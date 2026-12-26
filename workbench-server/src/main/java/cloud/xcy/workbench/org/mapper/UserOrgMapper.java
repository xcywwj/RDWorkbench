package cloud.xcy.workbench.org.mapper;

import org.apache.ibatis.annotations.Insert;
import org.apache.ibatis.annotations.Mapper;
import org.apache.ibatis.annotations.Param;

@Mapper
public interface UserOrgMapper {

    @Insert("insert into sys_user_org(user_id, org_id, role) values(#{userId}, #{orgId}, #{role}) on conflict do nothing")
    int insertIgnore(@Param("userId") Long userId, @Param("orgId") Long orgId, @Param("role") String role);
}
