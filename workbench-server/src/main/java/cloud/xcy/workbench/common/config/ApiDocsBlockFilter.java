package cloud.xcy.workbench.common.config;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.core.Ordered;
import org.springframework.core.annotation.Order;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;

/**
 * 生产环境默认关闭接口文档：springdoc 关掉后静态资源仍可能被直接访问，
 * 这里对文档相关路径统一返回 404，避免暴露接口清单。
 * 本地调试可通过 WB_API_DOCS_ENABLED=true 放开。
 */
@Component
@Order(Ordered.HIGHEST_PRECEDENCE + 30)
public class ApiDocsBlockFilter extends OncePerRequestFilter {

    @Value("${wb.api-docs.enabled:false}")
    private boolean enabled;

    @Override
    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response, FilterChain chain)
            throws ServletException, IOException {
        if (!enabled && isDocsPath(request.getRequestURI())) {
            response.setStatus(HttpServletResponse.SC_NOT_FOUND);
            response.setContentType("application/json;charset=UTF-8");
            response.getWriter().write("{\"code\":40400,\"message\":\"资源不存在\",\"data\":null}");
            return;
        }
        chain.doFilter(request, response);
    }

    private static boolean isDocsPath(String uri) {
        if (uri == null) {
            return false;
        }
        return uri.equals("/doc.html")
                || uri.startsWith("/v3/api-docs")
                || uri.startsWith("/swagger-ui")
                || uri.equals("/swagger-resources")
                || uri.startsWith("/webjars/springdoc");
    }
}
