package cloud.xcy.workbench.common.mybatis;

import org.apache.ibatis.type.BaseTypeHandler;
import org.apache.ibatis.type.JdbcType;
import org.apache.ibatis.type.MappedTypes;

import java.sql.CallableStatement;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.LocalDateTime;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.time.format.DateTimeParseException;

/**
 * SQLite 里的时间列是 TEXT（UTC 的 yyyy-MM-dd HH:mm:ss.SSS）；在线版 PG 返回的是 OffsetDateTime。
 * 统一在这里做双向转换，业务代码不用改。
 */
@MappedTypes(OffsetDateTime.class)
public class SQLiteOffsetDateTimeTypeHandler extends BaseTypeHandler<OffsetDateTime> {

    private static final DateTimeFormatter FMT_MS = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss.SSS");
    private static final DateTimeFormatter FMT_SEC = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss");

    @Override
    public void setNonNullParameter(PreparedStatement ps, int i, OffsetDateTime parameter, JdbcType jdbcType)
            throws SQLException {
        ps.setString(i, parameter.withOffsetSameInstant(ZoneOffset.UTC).format(FMT_MS));
    }

    @Override
    public OffsetDateTime getNullableResult(ResultSet rs, String columnName) throws SQLException {
        return parse(rs.getString(columnName));
    }

    @Override
    public OffsetDateTime getNullableResult(ResultSet rs, int columnIndex) throws SQLException {
        return parse(rs.getString(columnIndex));
    }

    @Override
    public OffsetDateTime getNullableResult(CallableStatement cs, int columnIndex) throws SQLException {
        return parse(cs.getString(columnIndex));
    }

    public static OffsetDateTime parse(String s) {
        if (s == null || s.isEmpty()) {
            return null;
        }
        String t = s.trim();
        try {
            if (t.indexOf('T') > 0) {
                return OffsetDateTime.parse(t);
            }
            LocalDateTime local = t.length() > 19 ? LocalDateTime.parse(t, FMT_MS) : LocalDateTime.parse(t, FMT_SEC);
            return local.atOffset(ZoneOffset.UTC);
        } catch (DateTimeParseException ex) {
            throw new IllegalArgumentException("bad SQLite timestamp: " + s, ex);
        }
    }
}
