package cloud.xcy.workbench.agent.vo;

import cloud.xcy.workbench.kb.vo.SearchHitVO;

import java.util.List;
import java.util.Map;

/**
 * 调试用：返回组装后的模型消息与命中的知识库片段，不调用模型。
 */
public record ContextDebugVO(List<Map<String, Object>> messages, List<SearchHitVO> hits) {
}
