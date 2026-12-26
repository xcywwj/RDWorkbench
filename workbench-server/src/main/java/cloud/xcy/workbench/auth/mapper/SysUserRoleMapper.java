package cloud.xcy.workbench.auth.mapper;

import org.apache.ibatis.annotations.Insert;
import org.apache.ibatis.annotations.Mapper;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;

import java.util.List;

/**
 * 复合主键关联表，不继承 BaseMapper，只暴露需要的语义方法。
 */
@Mapper
public interface SysUserRoleMapper {

    @Insert("insert into sys_user_role(user_id, role_id) values(#{userId}, #{roleId}) on conflict do nothing")
    int insertIgnore(@Param("userId") Long userId, @Param("roleId") Long roleId);

    @Select("select role_id from sys_user_role where user_id = #{userId}")
    List<Long> selectRoleIds(@Param("userId") Long userId);

    @Select("""
            select r.code from sys_role r
            join sys_user_role ur on ur.role_id = r.id
            where ur.user_id = #{userId}
            order by r.id
            """)
    List<String> selectRoleCodes(@Param("userId") Long userId);
}
