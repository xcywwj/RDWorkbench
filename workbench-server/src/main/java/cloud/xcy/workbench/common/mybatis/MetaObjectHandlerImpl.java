package cloud.xcy.workbench.common.mybatis;

import com.baomidou.mybatisplus.core.handlers.MetaObjectHandler;
import org.apache.ibatis.reflection.MetaObject;
import org.springframework.stereotype.Component;

import java.time.OffsetDateTime;

/**
 * 时间字段统一由服务端填充，避免客户端传时间造成时区与篡改问题。
 */
@Component
public class MetaObjectHandlerImpl implements MetaObjectHandler {

    @Override
    public void insertFill(MetaObject metaObject) {
        OffsetDateTime now = OffsetDateTime.now();
        strictInsertFill(metaObject, "createdAt", OffsetDateTime.class, now);
        strictInsertFill(metaObject, "updatedAt", OffsetDateTime.class, now);
    }

    @Override
    public void updateFill(MetaObject metaObject) {
        // 更新时强制覆盖：实体从库里查出来 updatedAt 已非空，strictUpdateFill 会跳过
        setFieldValByName("updatedAt", OffsetDateTime.now(), metaObject);
    }
}
