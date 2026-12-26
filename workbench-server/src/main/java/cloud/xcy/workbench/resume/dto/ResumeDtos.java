package cloud.xcy.workbench.resume.dto;

import java.util.List;

public final class ResumeDtos {

    private ResumeDtos() {
    }

    public record CandidateCmd(String name, String position, String phone, String email, String source,
                               String status, String years, String expect, Integer rating, String tags,
                               String resumeText, String note, String aiReport, String interviewAt) {
    }

    public record JobCmd(String title, String dept, String level, Integer headcount, String location,
                         String salary, String status, String jd) {
    }

    /** 迁移用：clientId 是本地 SQLite 的 id，返回用它映射服务端新 id。 */
    public record CandidateImport(Long clientId, String name, String position, String phone, String email,
                                  String source, String status, String years, String expect, Integer rating,
                                  String tags, String resumeText, String note, String aiReport,
                                  String interviewAt) {
    }

    public record QaImport(Long clientCandidateId, Long jobId, String question, String answer, String hint,
                           Integer sort) {
    }

    public record FileImport(Long clientCandidateId, String fileName, String relPath, String kind, Long size) {
    }

    public record BulkResult(int imported, java.util.Map<Long, Long> idMap) {
    }

    public record CandidateList(List<CandidateImport> candidates) {
    }
}
