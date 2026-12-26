package cloud.xcy.workbench.mail.watch;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;

import java.util.List;

import static org.junit.jupiter.api.Assertions.*;

class MailWatchJobTest {
    private final ObjectMapper json = new ObjectMapper();
    private final List<MailWatchJob.Candidate> samples = List.of(
            new MailWatchJob.Candidate(101, "test@example.test", "发布阻塞待确认", "请确认今天的回滚决策"),
            new MailWatchJob.Candidate(102, "ads@example.test", "全场优惠", "立即购买"));

    @Test
    void acceptsOnlyTheReviewedMessagesAndKeepsTheModelDecision() throws Exception {
        var reviews = MailWatchJob.parse(json, """
                ```json
                {"reviews":[{"id":101,"important":true,"reason":"需要今天确认回滚"},{"id":102,"important":false}]}
                ```
                """, samples);
        assertEquals(List.of(true, false), reviews.stream().map(MailWatchJob.Review::important).toList());
    }

    @Test
    void rejectsDuplicateUnknownAndIncompleteReviewsBeforeMarkingAnyAsProcessed() {
        assertThrows(IllegalArgumentException.class, () -> MailWatchJob.parse(json,
                "{\"reviews\":[{\"id\":101,\"important\":false},{\"id\":101,\"important\":false}]}", samples));
        assertThrows(IllegalArgumentException.class, () -> MailWatchJob.parse(json,
                "{\"reviews\":[{\"id\":999,\"important\":false}]}", samples));
        assertThrows(IllegalArgumentException.class, () -> MailWatchJob.parse(json,
                "{\"reviews\":[{\"id\":101,\"important\":false}]}", samples));
    }
}
