package cloud.xcy.workbench.push.vo;

/** 测试推送结果：有多少设备、是否发送成功。 */
public record PushTestVO(int devices, boolean sent, String detail) {
}
