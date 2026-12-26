package cloud.xcy.workbench.common.audit;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import org.apache.ibatis.annotations.Insert;
import org.apache.ibatis.annotations.Mapper;
import org.apache.ibatis.annotations.Param;

@Mapper
public interface AuditLogMapper extends BaseMapper<AuditLog> {

    @Insert("""
            insert into audit_log(user_id, org_id, action, target, detail, ip)
            values(#{userId}, COALESCE(#{orgId}, 1), #{action}, #{target}, #{detail}, #{ip})
            """)
    int insertRecord(@Param("userId") Long userId,
                     @Param("orgId") Long orgId,
                     @Param("action") String action,
                     @Param("target") String target,
                     @Param("detail") String detail,
                     @Param("ip") String ip);
}
