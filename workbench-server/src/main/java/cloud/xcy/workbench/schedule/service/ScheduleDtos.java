package cloud.xcy.workbench.schedule.service;

public final class ScheduleDtos {

    private ScheduleDtos() {
    }

    public record JobCmd(String name, String handler, String cronExpr, Integer enabled) {
    }
}
