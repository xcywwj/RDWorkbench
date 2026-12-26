package cloud.xcy.workbench.resume.vo;

import cloud.xcy.workbench.resume.domain.Candidate;

public record CandidateVO(Long id, String name, String position, String phone, String email, String source,
                          String status, String years, String expect, Integer rating, String tags,
                          String resumeText, String note, String aiReport, String interviewAt) {

    public static CandidateVO from(Candidate c) {
        return new CandidateVO(c.getId(), c.getName(), c.getPosition(), c.getPhone(), c.getEmail(),
                c.getSource(), c.getStatus(), c.getYears(), c.getExpect(), c.getRating(), c.getTags(),
                c.getResumeText(), c.getNote(), c.getAiReport(), c.getInterviewAt());
    }
}
