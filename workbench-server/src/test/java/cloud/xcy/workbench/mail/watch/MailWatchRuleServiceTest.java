package cloud.xcy.workbench.mail.watch;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class MailWatchRuleServiceTest {

    private static MailWatchRuleService.Rule rule(String kind, String value, boolean important, boolean enabled) {
        return new MailWatchRuleService.Rule(1L, "规则", kind, value, important, enabled, "feedback");
    }

    @Test
    void senderDomainMatchesSubdomainsAndIsCaseInsensitive() {
        var r = rule("sender_domain", "supplier.com", false, true);
        assertTrue(MailWatchRuleService.matches(r, "promo@mail.supplier.com", "x"));
        assertTrue(MailWatchRuleService.matches(r, "PROMO@SUPPLIER.COM", "x"));
        assertFalse(MailWatchRuleService.matches(r, "promo@notsupplier.com", "x"));
    }

    @Test
    void subjectKeywordAndDisabledRule() {
        var subj = rule("subject_contains", "优惠", true, true);
        assertTrue(MailWatchRuleService.matches(subj, "a@b.com", "本周优惠活动"));
        assertFalse(MailWatchRuleService.matches(subj, "a@b.com", "会议纪要"));
        assertFalse(MailWatchRuleService.matches(rule("keyword", "优惠", true, false), "a@b.com", "本周优惠活动"));
        assertFalse(MailWatchRuleService.matches(rule("keyword", " ", true, true), "a@b.com", "x"));
    }
}
