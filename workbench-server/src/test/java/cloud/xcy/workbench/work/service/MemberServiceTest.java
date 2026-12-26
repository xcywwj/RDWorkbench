package cloud.xcy.workbench.work.service;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.work.domain.Member;
import cloud.xcy.workbench.work.dto.MemberDtos;
import cloud.xcy.workbench.work.mapper.MemberMapper;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class MemberServiceTest {

    @Mock
    private MemberMapper memberMapper;

    @Mock
    private CurrentUser currentUser;

    @InjectMocks
    private MemberService memberService;

    @Test
    void createBindsOrgAndDefaults() {
        when(currentUser.orgId()).thenReturn(3L);

        memberService.create(new MemberDtos.Create("张三", "后端", null, null, null, null));

        ArgumentCaptor<Member> captor = ArgumentCaptor.forClass(Member.class);
        verify(memberMapper).insert(captor.capture());
        Member saved = captor.getValue();
        assertEquals(3L, saved.getOrgId());
        assertEquals("在岗", saved.getStatus());
        assertEquals(0, saved.getLoad());
        assertEquals("张三", saved.getName());
    }

    @Test
    void crossOrgReadIsForbidden() {
        Member other = new Member();
        other.setId(1L);
        other.setOrgId(99L);
        when(memberMapper.selectById(1L)).thenReturn(other);
        when(currentUser.orgId()).thenReturn(3L);

        BizException ex = assertThrows(BizException.class, () -> memberService.get(1L));

        assertEquals(ErrorCode.FORBIDDEN.getCode(), ex.getCode());
    }
}
