package cloud.xcy.workbench.resume.vo;

import cloud.xcy.workbench.resume.domain.CandidateScreen;

public record ScreenVO(Long id, Long candidateId, Long jobId, String report, Integer score, String verdict,
                       String interviewReport) {

    public static ScreenVO from(CandidateScreen s) {
        return new ScreenVO(s.getId(), s.getCandidateId(), s.getJobId(), s.getReport(), s.getScore(),
                s.getVerdict(), s.getInterviewReport());
    }
}
