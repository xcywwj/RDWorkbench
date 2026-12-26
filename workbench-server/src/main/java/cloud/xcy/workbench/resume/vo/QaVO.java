package cloud.xcy.workbench.resume.vo;

import cloud.xcy.workbench.resume.domain.CandidateInterviewQa;

public record QaVO(Long id, Long candidateId, Long jobId, String question, String answer, String hint,
                   Integer sort) {

    public static QaVO from(CandidateInterviewQa q) {
        return new QaVO(q.getId(), q.getCandidateId(), q.getJobId(), q.getQuestion(), q.getAnswer(),
                q.getHint(), q.getSort());
    }
}
