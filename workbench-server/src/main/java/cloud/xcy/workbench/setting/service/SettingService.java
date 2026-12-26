package cloud.xcy.workbench.setting.service;

import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.setting.domain.SysSetting;
import cloud.xcy.workbench.setting.mapper.SysSettingMapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.OffsetDateTime;
import java.util.LinkedHashMap;
import java.util.Map;

@Service
@RequiredArgsConstructor
public class SettingService {

    private final SysSettingMapper mapper;
    private final CurrentUser currentUser;

    public Map<String, String> all(String scope) {
        Map<String, String> result = new LinkedHashMap<>();
        for (SysSetting s : mapper.selectList(Wrappers.<SysSetting>lambdaQuery()
                .eq(SysSetting::getOrgId, currentUser.orgId())
                .eq(SysSetting::getScope, scope)
                .orderByAsc(SysSetting::getId))) {
            result.put(s.getSkey(), s.getSvalue());
        }
        return result;
    }

    @Transactional
    public void put(String scope, String key, String value) {
        upsert(currentUser.orgId(), scope, key, value);
    }

    @Transactional
    public int bulk(String scope, Map<String, String> items) {
        Long orgId = currentUser.orgId();
        items.forEach((k, v) -> upsert(orgId, scope, k, v));
        return items.size();
    }

    private void upsert(Long orgId, String scope, String key, String value) {
        SysSetting existing = mapper.selectOne(Wrappers.<SysSetting>lambdaQuery()
                .eq(SysSetting::getOrgId, orgId)
                .eq(SysSetting::getScope, scope)
                .eq(SysSetting::getSkey, key));
        if (existing == null) {
            SysSetting s = new SysSetting();
            s.setOrgId(orgId);
            s.setScope(scope);
            s.setSkey(key);
            s.setSvalue(value == null ? "" : value);
            s.setUpdatedAt(OffsetDateTime.now());
            mapper.insert(s);
        } else {
            existing.setSvalue(value == null ? "" : value);
            existing.setUpdatedAt(OffsetDateTime.now());
            mapper.updateById(existing);
        }
    }
}
