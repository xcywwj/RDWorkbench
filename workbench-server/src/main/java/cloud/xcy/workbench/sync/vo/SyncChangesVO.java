package cloud.xcy.workbench.sync.vo;

import java.util.List;

/**
 * 增量变更：changes 按 seq 升序；客户端保存 lastSeq，下次带 since=lastSeq。
 */
public record SyncChangesVO(List<ChangeVO> changes, long lastSeq) {
}
