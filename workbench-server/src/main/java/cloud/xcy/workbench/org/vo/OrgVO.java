package cloud.xcy.workbench.org.vo;

import cloud.xcy.workbench.org.domain.Org;

public record OrgVO(Long id, String name, String kind, String note, Integer sort, Boolean enabled,
                    Long ownerUserId, boolean current) {

    public static OrgVO of(Org org, Long currentOrgId) {
        return new OrgVO(org.getId(), org.getName(), org.getKind(), org.getNote(), org.getSort(),
                org.getEnabled(), org.getOwnerUserId(), org.getId().equals(currentOrgId));
    }
}
