package cloud.xcy.workbench.common.api;

import com.baomidou.mybatisplus.core.metadata.IPage;

import java.util.List;
import java.util.function.Function;

/**
 * 分页响应。数据库分页统一用 page/size，邮件等大表后续再引入 cursor。
 */
public record PageResult<T>(List<T> items, long total, long page, long size) {

    public static <T> PageResult<T> of(IPage<T> source) {
        return new PageResult<>(source.getRecords(), source.getTotal(), source.getCurrent(), source.getSize());
    }

    public static <S, T> PageResult<T> of(IPage<S> source, Function<S, T> mapper) {
        return new PageResult<>(
                source.getRecords().stream().map(mapper).toList(),
                source.getTotal(),
                source.getCurrent(),
                source.getSize());
    }
}
