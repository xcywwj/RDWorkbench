package cloud.xcy.workbench.auth.service;

import cn.dev33.satoken.stp.SaLoginModel;
import cn.dev33.satoken.stp.StpUtil;
import cloud.xcy.workbench.auth.domain.SysDevice;
import cloud.xcy.workbench.auth.domain.SysLoginLog;
import cloud.xcy.workbench.auth.domain.SysUser;
import cloud.xcy.workbench.auth.dto.LoginCmd;
import cloud.xcy.workbench.auth.dto.PasswordChangeCmd;
import cloud.xcy.workbench.auth.mapper.SysDeviceMapper;
import cloud.xcy.workbench.auth.mapper.SysLoginLogMapper;
import cloud.xcy.workbench.auth.mapper.SysUserMapper;
import cloud.xcy.workbench.auth.mapper.SysUserRoleMapper;
import cloud.xcy.workbench.auth.vo.LoginVO;
import cloud.xcy.workbench.auth.vo.SessionVO;
import cloud.xcy.workbench.auth.vo.UserVO;
import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.exception.BizException;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Duration;
import java.time.OffsetDateTime;
import java.util.List;

@Slf4j
@Service
@RequiredArgsConstructor
public class AuthService {

    /** access token 有效期：7 天（原来 30 天，被窃后窗口太长）。 */
    private static final long TOKEN_TTL_SECONDS = 7L * 24 * 3600;
    /** 同一账号连续失败上限。 */
    private static final int MAX_FAIL = 5;
    /** 同一 IP 在窗口内的失败上限（防单机喷洒）。 */
    private static final int MAX_FAIL_PER_IP = 30;
    /** 同一账号跨 IP 的失败上限：只在真正被集中攻击时触发，正常用户不会碰到。 */
    private static final int MAX_FAIL_GLOBAL_USER = 50;
    private static final Duration LOCK_DURATION = Duration.ofMinutes(15);
    private static final Duration IP_WINDOW = Duration.ofMinutes(10);

    private final SysUserMapper userMapper;
    private final SysUserRoleMapper userRoleMapper;
    private final SysDeviceMapper deviceMapper;
    private final SysLoginLogMapper loginLogMapper;
    private final PasswordEncoder passwordEncoder;
    private final LoginAttemptGuard loginGuard;

    /** 本地单机版：本机免登录（默认关闭，只有本地版 application.yml 打开）。 */
    @Value("${wb.local.enabled:false}")
    private boolean localEnabled;

    /**
     * 本地单机版：本机免登录。只有 wb.local.enabled=true 时可用；
     * 自动以本机管理员（org 1 的第一个用户）登录，不需要登录界面。
     */
    @Transactional
    public LoginVO localLogin() {
        if (!localEnabled) {
            throw BizException.notFound("本机免登录未开启");
        }
        SysUser user = userMapper.selectOne(Wrappers.<SysUser>lambdaQuery()
                .eq(SysUser::getOrgId, 1L)
                .orderByAsc(SysUser::getId)
                .last("limit 1"));
        if (user == null) {
            throw new BizException(ErrorCode.UNAUTHORIZED, "本机用户不存在");
        }
        // 同端只保留一个 token，避免每次启动都堆一个
        StpUtil.logout(user.getId(), "mac");
        SaLoginModel model = new SaLoginModel();
        model.setDevice("mac");
        model.setTimeout(TOKEN_TTL_SECONDS);
        StpUtil.login(user.getId(), model);
        StpUtil.getSession().set("orgId", user.getOrgId());
        log.info("local auto login userId={} orgId={}", user.getId(), user.getOrgId());
        return new LoginVO(StpUtil.getTokenValue(), TOKEN_TTL_SECONDS,
                UserVO.of(user, roles(user.getId())));
    }

    @Transactional
    public LoginVO login(LoginCmd cmd, String ip, String userAgent) {
        String username = cmd.username() == null ? "" : cmd.username().trim();
        LoginCmd safeCmd = new LoginCmd(username, cmd.password(), cmd.clientType(), cmd.deviceName());
        // 账号锁定按「IP + 账号」维度：避免攻击者用 5 次错密码把别人的账号锁死；
        // 另设较高的账号级阈值，只在被集中攻击时兜底。
        String pairKey = "wb:login:pair:" + (ip == null ? "" : ip) + ":" + username;
        String userKey = "wb:login:user:" + username;
        String ipKey = "wb:login:ip:" + (ip == null ? "" : ip);

        if (loginGuard.isLocked(pairKey, MAX_FAIL) || loginGuard.isLocked(ipKey, MAX_FAIL_PER_IP)
                || loginGuard.isLocked(userKey, MAX_FAIL_GLOBAL_USER)) {
            // 与密码错误同一文案：不暴露「账号存在且被锁」这一差异
            writeLoginLog(null, safeCmd, ip, userAgent, false, "失败次数过多");
            throw new BizException(ErrorCode.LOGIN_FAILED);
        }

        SysUser user = userMapper.selectOne(Wrappers.<SysUser>lambdaQuery()
                .eq(SysUser::getUsername, username));
        if (user == null || !passwordEncoder.matches(cmd.password(), user.getPasswordHash())) {
            // 不存在的账号也计数，避免通过「是否被锁」枚举用户名
            loginGuard.increaseFail(pairKey, LOCK_DURATION);
            loginGuard.increaseFail(userKey, LOCK_DURATION);
            loginGuard.increaseFail(ipKey, IP_WINDOW);
            writeLoginLog(user != null ? user.getId() : null, safeCmd, ip, userAgent, false, "用户名或密码错误");
            throw new BizException(ErrorCode.LOGIN_FAILED);
        }
        if (!Integer.valueOf(1).equals(user.getStatus())) {
            writeLoginLog(user.getId(), safeCmd, ip, userAgent, false, "账号已禁用");
            throw new BizException(ErrorCode.ACCOUNT_DISABLED);
        }

        loginGuard.clear(pairKey);
        loginGuard.clear(userKey);

        SaLoginModel model = new SaLoginModel();
        model.setDevice(cmd.clientType());
        model.setTimeout(TOKEN_TTL_SECONDS);
        StpUtil.login(user.getId(), model);
        // 登录即快照组织与角色，后续请求不再查用户表
        StpUtil.getSession().set("orgId", user.getOrgId());

        touchDevice(user.getId(), safeCmd);
        writeLoginLog(user.getId(), safeCmd, ip, userAgent, true, "ok");
        log.info("login ok userId={} clientType={}", user.getId(), cmd.clientType());

        return new LoginVO(StpUtil.getTokenValue(), TOKEN_TTL_SECONDS,
                UserVO.of(user, roles(user.getId())));
    }

    public void logout() {
        StpUtil.logout();
    }

    /**
     * 改密后强制该账号所有端下线，要求重新登录。
     */
    @Transactional
    public void changePassword(PasswordChangeCmd cmd) {
        Long userId = StpUtil.getLoginIdAsLong();
        SysUser user = userMapper.selectById(userId);
        if (user == null) {
            throw new BizException(ErrorCode.UNAUTHORIZED);
        }
        if (!passwordEncoder.matches(cmd.oldPassword(), user.getPasswordHash())) {
            throw new BizException(ErrorCode.BAD_REQUEST, "原密码不正确");
        }
        if (passwordEncoder.matches(cmd.newPassword(), user.getPasswordHash())) {
            throw new BizException(ErrorCode.BAD_REQUEST, "新密码不能与原密码相同");
        }
        user.setPasswordHash(passwordEncoder.encode(cmd.newPassword()));
        userMapper.updateById(user);
        StpUtil.logout(userId);
    }

    public UserVO me() {
        Long userId = StpUtil.getLoginIdAsLong();
        SysUser user = userMapper.selectById(userId);
        if (user == null) {
            throw new BizException(ErrorCode.UNAUTHORIZED);
        }
        return UserVO.of(user, roles(userId));
    }

    public List<SessionVO> sessions() {
        Long userId = StpUtil.getLoginIdAsLong();
        String current = StpUtil.getLoginDevice();
        return deviceMapper.selectList(Wrappers.<SysDevice>lambdaQuery()
                        .eq(SysDevice::getUserId, userId)
                        .orderByDesc(SysDevice::getLastSeen))
                .stream()
                .map(device -> SessionVO.of(device, current))
                .toList();
    }

    public void kick(String clientType) {
        Long userId = StpUtil.getLoginIdAsLong();
        StpUtil.logout(userId, clientType);
        deviceMapper.update(null, Wrappers.<SysDevice>lambdaUpdate()
                .eq(SysDevice::getUserId, userId)
                .eq(SysDevice::getClientType, clientType)
                .set(SysDevice::getStatus, 0));
    }

    private List<String> roles(Long userId) {
        return userRoleMapper.selectRoleCodes(userId);
    }

    private void touchDevice(Long userId, LoginCmd cmd) {
        SysDevice device = deviceMapper.selectOne(Wrappers.<SysDevice>lambdaQuery()
                .eq(SysDevice::getUserId, userId)
                .eq(SysDevice::getClientType, cmd.clientType()));
        String name = cmd.deviceName() == null || cmd.deviceName().isBlank()
                ? cmd.clientType() : cmd.deviceName();
        if (device == null) {
            device = new SysDevice();
            device.setUserId(userId);
            device.setClientType(cmd.clientType());
            device.setDeviceName(name);
            device.setLastSeen(OffsetDateTime.now());
            device.setStatus(1);
            device.setCreatedAt(OffsetDateTime.now());
            deviceMapper.insert(device);
            return;
        }
        device.setDeviceName(name);
        device.setLastSeen(OffsetDateTime.now());
        device.setStatus(1);
        deviceMapper.updateById(device);
    }

    private void writeLoginLog(Long userId, LoginCmd cmd, String ip, String userAgent, boolean success,
                               String message) {
        SysLoginLog entity = new SysLoginLog();
        entity.setUserId(userId);
        entity.setUsername(cmd.username());
        entity.setClientType(cmd.clientType());
        entity.setIp(ip);
        entity.setUserAgent(userAgent == null ? "" : userAgent.substring(0, Math.min(500, userAgent.length())));
        entity.setSuccess(success);
        entity.setMessage(message);
        entity.setCreatedAt(OffsetDateTime.now());
        loginLogMapper.insert(entity);
    }
}
