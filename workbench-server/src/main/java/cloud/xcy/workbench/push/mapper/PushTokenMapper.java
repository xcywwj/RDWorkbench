package cloud.xcy.workbench.push.mapper;

import cloud.xcy.workbench.push.domain.PushToken;
import org.apache.ibatis.annotations.Delete;
import org.apache.ibatis.annotations.Insert;
import org.apache.ibatis.annotations.Mapper;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;
import org.apache.ibatis.annotations.Update;

import java.util.List;

@Mapper
public interface PushTokenMapper {

    @Insert("""
            insert into push_tokens (org_id, user_id, device_id, token, platform, enabled, updated_at)
            values (#{orgId}, #{userId}, #{deviceId}, #{token}, #{platform}, 1, datetime('now'))
            on conflict (device_id) do update
            set org_id = excluded.org_id,
                user_id = excluded.user_id,
                token = excluded.token,
                platform = excluded.platform,
                enabled = 1,
                updated_at = datetime('now')
            """)
    int upsert(@Param("orgId") Long orgId, @Param("userId") Long userId,
               @Param("deviceId") String deviceId, @Param("token") String token,
               @Param("platform") String platform);

    @Delete("delete from push_tokens where device_id = #{deviceId} and user_id = #{userId}")
    int delete(@Param("deviceId") String deviceId, @Param("userId") Long userId);

    @Select("select * from push_tokens where org_id = #{orgId} and user_id = #{userId} and enabled = 1")
    List<PushToken> listByUser(@Param("orgId") Long orgId, @Param("userId") Long userId);

    @Update("update push_tokens set enabled = 0, updated_at = datetime('now') where token = #{token}")
    int disable(@Param("token") String token);
}
