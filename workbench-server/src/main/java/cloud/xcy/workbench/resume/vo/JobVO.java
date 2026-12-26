package cloud.xcy.workbench.resume.vo;

import cloud.xcy.workbench.resume.domain.Job;

public record JobVO(Long id, String title, String dept, String level, Integer headcount, String location,
                    String salary, String status, String jd) {

    public static JobVO from(Job j) {
        return new JobVO(j.getId(), j.getTitle(), j.getDept(), j.getLevel(), j.getHeadcount(),
                j.getLocation(), j.getSalary(), j.getStatus(), j.getJd());
    }
}
