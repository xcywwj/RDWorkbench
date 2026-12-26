/* 研发管理工作台 · Web 控制台（零构建，随 jar 发布） */
const state = {
  token: localStorage.getItem('wb_token') || '',
  user: null,
  orgs: [],
  projects: [],
  tasks: [],
  view: 'projects',
  sessionId: null,
  confirmId: null,
  devices: [],
  codeRepos: [],
  codeBusy: {},
  codeMessages: {},
  codeIdeFallback: {},
  codeEditingId: null,
  codeLoaded: false,
};

const $ = (id) => document.getElementById(id);
const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => ({
  '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;',
}[c]));
const fmt = (iso) => (iso ? new Date(iso).toLocaleString('zh-CN', { hour12: false }) : '—');

/* ---------- API ---------- */
async function api(path, { method = 'GET', body, auth = true } = {}) {
  const headers = {};
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  if (auth && state.token) headers['Authorization'] = 'Bearer ' + state.token;
  const res = await fetch('/api/v1' + path, {
    method,
    headers,
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  let data;
  try {
    data = await res.json();
  } catch {
    throw new Error('响应解析失败（HTTP ' + res.status + '）');
  }
  if (data.code === 40100) {
    logout(false);
    throw new Error('登录已过期，请重新登录');
  }
  if (data.code !== 0) throw new Error(data.message || '请求失败');
  return data.data;
}

/* ---------- 登录 ---------- */
function showLogin() {
  $('login').classList.remove('hidden');
  $('app').classList.add('hidden');
}

function showApp() {
  $('login').classList.add('hidden');
  $('app').classList.remove('hidden');
  $('user-line').textContent = (state.user?.nickname || state.user?.username || '') +
    ' · ' + ((state.user?.roles || []).join('/') || '');
}

async function login(username, password, clientType) {
  const data = await api('/auth/login', {
    method: 'POST',
    auth: false,
    body: { username, password, clientType, deviceName: navigator.userAgent.slice(0, 60) },
  });
  state.token = data.token;
  state.user = data.user;
  localStorage.setItem('wb_token', data.token);
  await enterApp();
}

async function enterApp() {
  showApp();
  await Promise.all([loadOrgs(), loadProjects(), loadTasks(), loadKbStats()]);
  $('health').textContent = '在线';
  // 支持从 URL hash 直接进入代码页，例如 /#code（macOS 工作台可直接打开）
  if (location.hash === '#code' || location.hash.startsWith('#code')) {
    switchView('code');
    return;
  }
  if (state.view === 'code') reloadCodeView();
}

function logout(callApi = true) {
  if (callApi && state.token) api('/auth/logout', { method: 'POST' }).catch(() => {});
  state.token = '';
  state.user = null;
  localStorage.removeItem('wb_token');
  showLogin();
}

/* ---------- 工作空间 ---------- */
async function loadOrgs() {
  state.orgs = await api('/orgs');
  const box = $('org-switch');
  const current = state.orgs.find((o) => o.current) || state.orgs[0];
  box.innerHTML = '<select id="org-select">' + state.orgs.map((o) =>
    `<option value="${o.id}" ${o.current ? 'selected' : ''}>${esc(o.name)}</option>`).join('') + '</select>';
  $('org-select').onchange = async (e) => {
    await api('/orgs/' + e.target.value + '/switch', { method: 'POST' });
    state.codeRepos = [];
    state.codeMessages = {};
    state.codeIdeFallback = {};
    await Promise.all([loadOrgs(), loadProjects(), loadTasks(), loadKbStats()]);
    if (state.view === 'code') reloadCodeView();
  };
  if (current) $('user-line').dataset.org = current.name;
}

/* ---------- 项目 ---------- */
async function loadProjects() {
  const keyword = $('project-keyword').value.trim();
  const status = $('project-status').value;
  const q = new URLSearchParams({ page: '1', size: '50' });
  if (keyword) q.set('keyword', keyword);
  if (status) q.set('status', status);
  const page = await api('/work/projects?' + q.toString());
  state.projects = page.items;
  $('projects-list').innerHTML = page.items.length ? page.items.map((p) => `
    <div class="item">
      <div class="title">${esc(p.name)}
        <span class="tag gray">${esc(p.status || '—')}</span>
        <span class="tag">${p.progress || 0}%</span>
      </div>
      <div class="meta"><span>负责人 ${esc(p.owner || '—')}</span><span>更新 ${fmt(p.updatedAt)}</span></div>
      <div class="bar"><i style="width:${Math.max(0, Math.min(100, p.progress || 0))}%"></i></div>
      ${p.summary ? `<div class="muted small">${esc(p.summary)}</div>` : ''}
    </div>`).join('') : '<div class="muted">暂无项目</div>';
}

/* ---------- 任务 ---------- */
async function loadTasks() {
  const keyword = $('task-keyword').value.trim();
  const status = $('task-status').value;
  const q = new URLSearchParams({ page: '1', size: '50' });
  if (keyword) q.set('keyword', keyword);
  if (status) q.set('status', status);
  const page = await api('/work/tasks?' + q.toString());
  state.tasks = page.items;
  $('tasks-list').innerHTML = page.items.length ? page.items.map((t) => `
    <div class="item">
      <div class="title">${esc(t.title)} <span class="tag gray">${esc(t.status || '—')}</span>
        <span class="tag">${esc(t.priority || '中')}</span></div>
      <div class="meta"><span>负责人 ${esc(t.assignee || '—')}</span>
        <span>截止 ${t.dueDate || '—'}</span><span>更新 ${fmt(t.updatedAt)}</span></div>
    </div>`).join('') : '<div class="muted">暂无任务</div>';
}

/* ---------- 知识库 ---------- */
async function loadKbStats() {
  try {
    const s = await api('/kb/stats');
    $('kb-stats').textContent = `文档 ${s.documents} · 切片 ${s.chunks}`;
  } catch { /* 忽略 */ }
}

async function searchKb() {
  const query = $('kb-query').value.trim();
  if (!query) return;
  const hits = await api('/kb/search', { method: 'POST', body: { query, topK: 10 } });
  $('kb-results').innerHTML = hits.length ? hits.map((h) => `
    <div class="item">
      <div class="title">${esc(h.title || '未命名')} <span class="tag gray">score ${(h.score || 0).toFixed(3)}</span></div>
      <div class="hit muted">${esc(h.snippet)}</div>
    </div>`).join('') : '<div class="muted">没有命中</div>';
}

async function createKbDoc(event) {
  event.preventDefault();
  const title = $('kb-title').value.trim();
  const content = $('kb-content').value.trim();
  if (!title || !content) return;
  await api('/kb/documents', { method: 'POST', body: { title, kind: $('kb-kind').value.trim() || 'doc', content } });
  $('kb-form').classList.add('hidden');
  $('kb-title').value = '';
  $('kb-content').value = '';
  await loadKbStats();
  $('kb-query').value = title;
  await searchKb();
}

/* ---------- Agent ---------- */
function addMsg(role, text) {
  const el = document.createElement('div');
  el.className = 'msg ' + role;
  el.textContent = text;
  $('chat-log').appendChild(el);
  $('chat-log').scrollTop = $('chat-log').scrollHeight;
  return el;
}

function showConfirm(id, tool, args) {
  state.confirmId = id;
  $('confirm-box').classList.remove('hidden');
  $('confirm-box').innerHTML = `
    <div class="title">需要确认：${esc(tool)}</div>
    <code>${esc(args)}</code>
    <div class="row">
      <button id="confirm-approve" class="primary">执行</button>
      <button id="confirm-reject" class="ghost">忽略</button>
    </div>`;
  $('confirm-approve').onclick = () => decide(true);
  $('confirm-reject').onclick = () => decide(false);
}

async function decide(approve) {
  const id = state.confirmId;
  if (!id) return;
  try {
    const result = await api(`/agent/confirmations/${id}/decide`, { method: 'POST', body: { approve } });
    addMsg('system', result.result || (approve ? '已执行' : '已忽略'));
    if (approve && String(result.toolName).includes('task')) {
      await loadTasks();
    }
  } catch (e) {
    addMsg('system', '操作失败：' + e.message);
  }
  state.confirmId = null;
  $('confirm-box').classList.add('hidden');
}

async function sendChat(text) {
  addMsg('user', text);
  const wrap = document.createElement('div');
  wrap.className = 'msg assistant';
  const thinking = document.createElement('details');
  thinking.className = 'thinking hidden';
  thinking.innerHTML = '<summary>思考过程</summary><div class="think-body"></div>';
  const body = document.createElement('div');
  body.className = 'answer';
  wrap.append(thinking, body);
  $('chat-log').appendChild(wrap);
  $('chat-log').scrollTop = $('chat-log').scrollHeight;

  const res = await fetch('/api/v1/agent/chat', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'Authorization': 'Bearer ' + state.token },
    body: JSON.stringify({ sessionId: state.sessionId, message: text }),
  });
  if (!res.ok || !res.body) throw new Error('SSE 连接失败（HTTP ' + res.status + '）');

  const reader = res.body.getReader();
  const decoder = new TextDecoder();
  let buffer = '';
  let event = '';
  let data = [];

  const handle = (name, raw) => {
    let payload = {};
    try { payload = raw ? JSON.parse(raw) : {}; } catch { payload = {}; }
    if (name === 'session') {
      state.sessionId = payload.id;
    } else if (name === 'thinking') {
      thinking.classList.remove('hidden');
      thinking.querySelector('.think-body').textContent += payload.text || '';
    } else if (name === 'delta') {
      body.textContent += payload.text || '';
      $('chat-log').scrollTop = $('chat-log').scrollHeight;
    } else if (name === 'tool') {
      const line = document.createElement('div');
      line.className = 'tool-line';
      line.textContent = `调用工具 ${payload.name} · ${payload.ok ? '成功' : '失败'}`;
      wrap.appendChild(line);
    } else if (name === 'confirm.required') {
      showConfirm(payload.id, payload.tool, payload.arguments);
    } else if (name === 'done') {
      if (!body.textContent) body.textContent = '（无正文）';
    } else if (name === 'error') {
      body.textContent = '出错了：' + (payload.message || '未知错误');
    }
  };

  const flush = () => {
    if (!event) return;
    handle(event, data.join('\n'));
    event = '';
    data = [];
  };

  while (true) {
    const { value, done } = await reader.read();
    if (done) break;
    buffer += decoder.decode(value, { stream: true });
    let idx;
    while ((idx = buffer.indexOf('\n')) >= 0) {
      const line = buffer.slice(0, idx).replace(/\r$/, '');
      buffer = buffer.slice(idx + 1);
      if (line === '') { flush(); continue; }
      if (line.startsWith('event:')) event = line.slice(6).trim();
      else if (line.startsWith('data:')) data.push(line.slice(5).trim());
    }
  }
  flush();
}

/* ---------- 代码仓库 ---------- */
const CODE_STATUS_TEXT = { ok: '正常', missing: '本地目录缺失', error: '错误', unknown: '未同步' };
const CODE_POLL_MS = 1500;
const CODE_POLL_LIMIT = { sync: 300, build: 480, ide: 300 };

const codeKey = (id) => String(id);
const findCodeRepo = (id) => state.codeRepos.find((r) => codeKey(r.id) === codeKey(id));
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function codeNum(v) {
  return v === null || v === undefined || v === '' ? 0 : v;
}

function parseJobResult(raw) {
  if (raw === null || raw === undefined) return {};
  if (typeof raw === 'object') return raw;
  const s = String(raw).trim();
  if (!s) return {};
  try {
    const v = JSON.parse(s);
    return v && typeof v === 'object' && !Array.isArray(v) ? v : {};
  } catch {
    return { rawText: s };
  }
}

function jobResultMessage(result, fallback) {
  if (result && typeof result.message === 'string' && result.message.trim()) return result.message.trim();
  if (result && typeof result.rawText === 'string' && result.rawText.length <= 300) return result.rawText;
  return fallback;
}

function setCodeMessage(repoId, text, kind = 'info', url = '') {
  state.codeMessages[codeKey(repoId)] = { text, kind, url };
}

function deviceIsOnline(d) {
  return Number(d && d.status) === 1;
}

function renderDeviceOptions() {
  const dl = $('code-device-list');
  if (dl) {
    dl.innerHTML = (state.devices || []).map((d) => {
      const id = d.deviceId || d.id || '';
      const label = (d.name || id || '设备') + (deviceIsOnline(d) ? '（在线）' : '（离线）');
      return `<option value="${esc(id)}">${esc(label)}</option>`;
    }).join('');
  }
  updateDeviceHint();
}

function updateDeviceHint() {
  const el = $('code-device-hint');
  if (!el) return;
  const devices = state.devices || [];
  if (!devices.length) {
    el.textContent = '暂无设备记录，可手动填写设备 ID。';
    return;
  }
  const online = devices.filter(deviceIsOnline);
  if (!online.length) {
    el.textContent = '当前没有在线设备，可手动填写设备 ID；待设备上线后再同步。';
    return;
  }
  el.textContent = '在线设备：' + online.map((d) => `${d.name || '设备'}（${d.deviceId || d.id}）`).join('、') +
    '；也可手动填写设备 ID。';
}

function updateCodeHint() {
  const el = $('code-hint');
  if (!el) return;
  const devices = state.devices || [];
  el.textContent = `共 ${state.codeRepos.length} 个仓库 · 设备 ${devices.length} 台（${devices.filter(deviceIsOnline).length} 在线）`;
}

async function loadCode() {
  const hint = $('code-hint');
  if (hint) hint.textContent = '加载中…';
  const [reposRes, devicesRes] = await Promise.all([
    api('/code/repos').catch((e) => ({ __error: e })),
    api('/devices').catch(() => null),
  ]);
  const deviceList = Array.isArray(devicesRes) ? devicesRes
    : (devicesRes && Array.isArray(devicesRes.items) ? devicesRes.items : null);
  if (deviceList) state.devices = deviceList;
  renderDeviceOptions();
  if (reposRes && reposRes.__error) {
    if (hint) hint.textContent = '';
    $('code-repos').innerHTML =
      `<div class="item code-error-box">加载仓库失败：${esc(reposRes.__error.message || '未知错误')}</div>`;
    return;
  }
  state.codeRepos = Array.isArray(reposRes) ? reposRes
    : (reposRes && Array.isArray(reposRes.items) ? reposRes.items : []);
  state.codeLoaded = true;
  updateCodeHint();
  renderCodeRepos();
}

function reloadCodeView() {
  loadCode().catch((e) => {
    const box = $('code-repos');
    if (box) box.innerHTML = `<div class="item code-error-box">加载仓库失败：${esc((e && e.message) || '未知错误')}</div>`;
  });
}

async function loadCodeRepos() {
  const data = await api('/code/repos');
  state.codeRepos = Array.isArray(data) ? data : (data && Array.isArray(data.items) ? data.items : []);
  state.codeLoaded = true;
  renderCodeRepos();
  return state.codeRepos;
}

async function loadCodeDevices() {
  try {
    const devices = await api('/devices');
    const list = Array.isArray(devices) ? devices
      : (devices && Array.isArray(devices.items) ? devices.items : null);
    if (list) {
      state.devices = list;
      renderDeviceOptions();
    }
  } catch { /* 设备列表失败时保留旧列表，仍允许手填 */ }
}

function codeRepoCard(r) {
  const key = codeKey(r.id);
  const busy = state.codeBusy[key];
  const msg = state.codeMessages[key];
  const ideUrl = r.ideUrl || state.codeIdeFallback[key] || '';
  const project = r.projectId !== null && r.projectId !== undefined
    ? (state.projects || []).find((p) => codeKey(p.id) === codeKey(r.projectId)) : null;
  const projectText = r.projectId === null || r.projectId === undefined
    ? '未归属项目' : (project ? project.name : '项目 #' + r.projectId);
  const device = (state.devices || []).find((d) => codeKey(d.deviceId || d.id) === codeKey(r.deviceId));
  const deviceText = device && device.name ? device.name : (r.deviceId || '—');
  const deviceExtra = device && device.name && device.deviceId && device.name !== device.deviceId
    ? `（${esc(r.deviceId)}）` : '';
  const status = r.status || 'unknown';
  const statusText = CODE_STATUS_TEXT[status] || status;
  const sha = r.headSha ? String(r.headSha) : '';
  const shaShort = sha ? sha.slice(0, 8) : '—';
  const disabled = busy ? ' disabled' : '';
  const buildOk = r.lastBuildOk === true ? '<span class="code-ok">成功</span>'
    : (r.lastBuildOk === false ? '<span class="code-bad">失败</span>' : '—');
  const missing = status === 'missing' ? `
    <div class="code-missing">
      <div class="code-missing-title">本地目录不存在：<code>${esc(r.localPath || '—')}</code> —— 添加新目录后同步</div>
      <div class="code-dir-row">
        <input data-role="dir-input" placeholder="新的本地目录（绝对路径）" aria-label="新的本地目录" autocomplete="off"${disabled}>
        <button type="button" class="primary" data-action="add-dir" data-id="${esc(r.id)}"${disabled}>添加新目录</button>
      </div>
    </div>` : '';
  const ideAction = ideUrl
    ? `<a class="btn-link" href="${esc(ideUrl)}" target="_blank" rel="noopener">打开 OpenIDEA</a>
       <button type="button" class="ghost" data-action="ide" data-id="${esc(r.id)}"${disabled}>重新启动 IDE</button>`
    : `<button type="button" data-action="ide" data-id="${esc(r.id)}"${disabled}>打开 OpenIDEA</button>`;
  const output = r.lastBuildOutput ? `
    <details class="code-build">
      <summary>构建输出（最近一次）</summary>
      <pre data-role="build-output" data-repo-id="${esc(r.id)}"></pre>
    </details>` : '';
  const message = msg
    ? `<div class="code-msg ${esc(msg.kind || 'info')}">${esc(msg.text)}${msg.url ? ` <a href="${esc(msg.url)}" target="_blank" rel="noopener">打开 IDE ↗</a>` : ''}</div>`
    : '';
  return `
    <div class="item code-item" data-repo-id="${esc(r.id)}">
      <div class="title">
        <span class="code-name">${esc(r.name || '未命名仓库')}</span>
        <span class="code-status st-${esc(status)}">${esc(statusText)}</span>
        <span class="tag gray">${esc(projectText)}</span>
      </div>
      <div class="meta">
        <span>仓库地址 ${r.repoUrl ? `<code>${esc(r.repoUrl)}</code>` : '—'}</span>
        <span>默认分支 ${esc(r.defaultBranch || '—')}</span>
        <span>设备 ${esc(deviceText)}${deviceExtra}</span>
      </div>
      <div class="meta">
        <span>本地目录 ${r.localPath ? `<code>${esc(r.localPath)}</code>` : '—'}</span>
      </div>
      <div class="code-git">
        <span>分支 <b>${esc(r.branch || '—')}</b></span>
        <span title="${esc(sha)}">HEAD <code>${esc(shaShort)}</code></span>
        <span class="code-subject">${esc(r.headSubject || '—')}</span>
        <span>改动 <b>${esc(codeNum(r.dirtyCount))}</b></span>
        <span title="ahead">领先 <b>${esc(codeNum(r.ahead))}</b></span>
        <span title="behind">落后 <b>${esc(codeNum(r.behind))}</b></span>
      </div>
      <div class="meta">
        <span>最近同步 ${fmt(r.lastSyncAt)}${r.lastSyncMessage ? ` · ${esc(r.lastSyncMessage)}` : ''}</span>
      </div>
      <div class="meta">
        <span>最近编译 ${fmt(r.lastBuildAt)} · ${buildOk}${r.lastBuildMessage ? ` · ${esc(r.lastBuildMessage)}` : ''}</span>
        ${r.buildCmd ? `<span>编译命令 <code>${esc(r.buildCmd)}</code></span>` : '<span>编译命令 —</span>'}
      </div>
      ${missing}
      ${message}
      ${busy ? `<div id="code-job-${esc(key)}" class="code-job">⏳ ${esc(busy.label || '处理中…')}</div>` : ''}
      ${output}
      <div class="code-actions">
        <button type="button" data-action="sync" data-id="${esc(r.id)}"${disabled}>同步</button>
        <button type="button" data-action="build" data-id="${esc(r.id)}"${disabled}${r.buildCmd ? '' : ' title="未配置编译命令，请先点「编辑」填写 buildCmd"'}>编译</button>
        ${ideAction}
        <button type="button" class="ghost" data-action="edit" data-id="${esc(r.id)}"${disabled}>编辑</button>
        <button type="button" class="ghost danger" data-action="delete" data-id="${esc(r.id)}"${disabled}>删除</button>
      </div>
    </div>`;
}

function renderCodeRepos() {
  const box = $('code-repos');
  if (!box) return;
  const repos = state.codeRepos || [];
  if (!repos.length) {
    box.innerHTML = state.codeLoaded
      ? '<div class="item muted">暂无仓库配置。点「新增仓库」添加第一个代码仓库。</div>'
      : '<div class="item muted">正在加载仓库…</div>';
    return;
  }
  box.innerHTML = repos.map(codeRepoCard).join('');
  // 构建日志是用户内容，统一用 textContent 写入，避免当成 HTML 解析
  box.querySelectorAll('pre[data-role="build-output"]').forEach((pre) => {
    const repo = findCodeRepo(pre.dataset.repoId);
    pre.textContent = repo && repo.lastBuildOutput ? repo.lastBuildOutput : '';
  });
}

function updateCodeRepoLocal(repo) {
  if (!repo || repo.id === null || repo.id === undefined) return;
  const i = state.codeRepos.findIndex((r) => codeKey(r.id) === codeKey(repo.id));
  if (i >= 0) state.codeRepos[i] = { ...state.codeRepos[i], ...repo };
  renderCodeRepos();
}

async function waitForJob(jobId, { limit = 300, onTick } = {}) {
  let errors = 0;
  for (let i = 0; i < limit; i++) {
    if (!state.token) throw new Error('登录已过期，请重新登录');
    let job;
    try {
      job = await api('/devices/jobs/' + encodeURIComponent(jobId));
      errors = 0;
    } catch (e) {
      if (!state.token) throw e;
      errors += 1;
      if (errors >= 3) throw e;
      await sleep(CODE_POLL_MS);
      continue;
    }
    const st = String((job && job.status) || 'pending').toLowerCase();
    if (!['pending', 'running', 'queued'].includes(st)) return job;
    if (onTick) onTick(i + 1, job);
    await sleep(CODE_POLL_MS);
  }
  throw new Error('等待设备返回结果超时（超过 ' + Math.round(limit * CODE_POLL_MS / 1000) + ' 秒）');
}

async function finishRepoJob(repoId, kind, job) {
  const key = codeKey(repoId);
  const status = String((job && job.status) || '').toLowerCase();
  const ok = status === 'succeeded';
  const result = parseJobResult(job ? job.result : '');
  if (kind === 'ide' && ok) {
    const url = (result && (result.url || (result.data && result.data.url))) || '';
    if (url) state.codeIdeFallback[key] = url;
  }
  state.codeBusy[key] = null;
  try {
    await loadCodeRepos();
  } catch { /* 列表刷新失败保留旧数据，下面仍按当前 state 提示结果 */ }
  const latest = findCodeRepo(repoId) || null;
  if (kind === 'sync') {
    const msg = jobResultMessage(result, (latest && latest.lastSyncMessage) || (ok ? '同步完成' : '同步失败'));
    setCodeMessage(key, (ok ? '同步完成：' : '同步失败：') + msg, ok ? 'ok' : 'error');
  } else if (kind === 'build') {
    const msg = jobResultMessage(result, (latest && latest.lastBuildMessage) || (ok ? '编译成功' : '编译失败'));
    setCodeMessage(key, (ok ? '编译完成：' : '编译失败：') + msg, ok ? 'ok' : 'error');
  } else if (kind === 'ide') {
    if (ok) {
      const url = (result && (result.url || (result.data && result.data.url))) ||
        (latest && latest.ideUrl) || state.codeIdeFallback[key] || '';
      if (url) {
        state.codeIdeFallback[key] = url;
        try { window.open(url, '_blank', 'noopener'); } catch { /* 被拦截时用卡片上的链接 */ }
        setCodeMessage(key, '已请求在新标签页打开 OpenIDEA；若未弹出，请点击卡片上的「打开 OpenIDEA」链接。', 'ok', url);
      } else {
        setCodeMessage(key, 'IDE 已启动，但未返回打开地址。', 'warn');
      }
    } else {
      setCodeMessage(key, '打开 IDE 失败：' + jobResultMessage(result, '未知错误'), 'error');
    }
  }
  renderCodeRepos();
}

async function runRepoJob(repoId, kind) {
  const key = codeKey(repoId);
  const repo = findCodeRepo(repoId);
  if (!repo || state.codeBusy[key]) return;
  const labels = { sync: '同步', build: '编译', ide: '开启 IDE' };
  if (kind === 'build' && !String(repo.buildCmd || '').trim()) {
    setCodeMessage(key, '该仓库未配置编译命令，请先点「编辑」填写 buildCmd。', 'error');
    renderCodeRepos();
    return;
  }
  state.codeBusy[key] = { op: kind, label: labels[kind] + '中…' };
  state.codeMessages[key] = null;
  renderCodeRepos();
  try {
    const data = await api(`/code/repos/${encodeURIComponent(repoId)}/${kind}`, { method: 'POST' });
    const jobId = data && (data.jobId !== null && data.jobId !== undefined ? data.jobId
      : (data.job && data.job.id !== null && data.job.id !== undefined ? data.job.id : data.id));
    if (jobId === null || jobId === undefined) throw new Error('服务端未返回 jobId');
    if (data.repo) updateCodeRepoLocal(data.repo);
    state.codeBusy[key] = { op: kind, jobId, label: labels[kind] + '中…（任务 #' + jobId + '）' };
    renderCodeRepos();
    const job = await waitForJob(jobId, {
      limit: CODE_POLL_LIMIT[kind] || 300,
      onTick: (n) => {
        const el = $('code-job-' + key);
        if (el) el.textContent = `${labels[kind]}中… 任务 #${jobId}（已等待 ${Math.round(n * CODE_POLL_MS / 1000)} 秒）`;
      },
    });
    await finishRepoJob(repoId, kind, job);
  } catch (e) {
    state.codeBusy[key] = null;
    setCodeMessage(key, (labels[kind] || '操作') + '失败：' + ((e && e.message) || '未知错误'), 'error');
    renderCodeRepos();
  }
}

async function addCodeDir(repoId) {
  const key = codeKey(repoId);
  const repo = findCodeRepo(repoId);
  if (!repo || state.codeBusy[key]) return;
  const card = Array.from(document.querySelectorAll('#code-repos .code-item'))
    .find((el) => el.dataset.repoId === key);
  const input = card ? card.querySelector('[data-role="dir-input"]') : null;
  const localPath = input ? input.value.trim() : '';
  if (!localPath) {
    setCodeMessage(key, '请先填写新的本地目录（绝对路径）。', 'error');
    renderCodeRepos();
    return;
  }
  if (!localPath.startsWith('/')) {
    setCodeMessage(key, '新的本地目录必须是绝对路径（以 / 开头）。', 'error');
    renderCodeRepos();
    return;
  }
  state.codeBusy[key] = { op: 'dir', label: '正在添加新目录…' };
  state.codeMessages[key] = null;
  renderCodeRepos();
  try {
    const updated = await api(`/code/repos/${encodeURIComponent(repoId)}/dirs`, {
      method: 'POST',
      body: { deviceId: repo.deviceId, localPath },
    });
    if (updated && updated.id !== null && updated.id !== undefined) {
      const i = state.codeRepos.findIndex((r) => codeKey(r.id) === key);
      if (i >= 0) state.codeRepos[i] = { ...state.codeRepos[i], ...updated };
    }
    state.codeBusy[key] = null;
    try { await loadCodeRepos(); } catch { /* 继续同步 */ }
    await runRepoJob(repoId, 'sync');
  } catch (e) {
    state.codeBusy[key] = null;
    setCodeMessage(key, '添加新目录失败：' + ((e && e.message) || '未知错误'), 'error');
    renderCodeRepos();
  }
}

function renderProjectOptions(selectedId) {
  const sel = $('code-project');
  if (!sel) return;
  const projects = state.projects || [];
  const seen = new Set();
  const opts = ['<option value="">不归属项目</option>'];
  projects.forEach((p) => {
    const sid = String(p.id);
    seen.add(sid);
    opts.push(`<option value="${esc(sid)}">${esc(p.name)}</option>`);
  });
  if (selectedId !== '' && selectedId !== null && selectedId !== undefined && !seen.has(String(selectedId))) {
    opts.push(`<option value="${esc(selectedId)}">项目 #${esc(selectedId)}</option>`);
  }
  sel.innerHTML = opts.join('');
  sel.value = selectedId === null || selectedId === undefined ? '' : String(selectedId);
}

function openRepoDialog(repoId) {
  const repo = repoId === null || repoId === undefined ? null : findCodeRepo(repoId);
  state.codeEditingId = repo ? repo.id : null;
  $('code-dialog-title').textContent = repo ? '编辑仓库' : '新增仓库';
  $('code-form-error').textContent = '';
  $('code-name').value = repo ? (repo.name || '') : '';
  renderProjectOptions(repo && repo.projectId !== null && repo.projectId !== undefined ? repo.projectId : '');
  $('code-device').value = repo ? (repo.deviceId || '') : '';
  $('code-local-path').value = repo ? (repo.localPath || '') : '';
  $('code-repo-url').value = repo ? (repo.repoUrl || '') : '';
  $('code-default-branch').value = repo ? (repo.defaultBranch || '') : 'main';
  $('code-build-cmd').value = repo ? (repo.buildCmd || '') : '';
  renderDeviceOptions();
  const dlg = $('code-dialog');
  if (typeof dlg.showModal === 'function') {
    if (!dlg.open) dlg.showModal();
  } else {
    dlg.setAttribute('open', '');
  }
  try { $('code-name').focus(); } catch { /* ignore */ }
  loadCodeDevices();
}

function codeFormValue(id) {
  const el = $(id);
  return el ? String(el.value || '').trim() : '';
}

async function submitRepoForm(event) {
  if (event) event.preventDefault();
  const errEl = $('code-form-error');
  errEl.textContent = '';
  const name = codeFormValue('code-name');
  const deviceId = codeFormValue('code-device');
  const localPath = codeFormValue('code-local-path');
  const repoUrl = codeFormValue('code-repo-url');
  const defaultBranch = codeFormValue('code-default-branch');
  const buildCmd = codeFormValue('code-build-cmd');
  const projectRaw = codeFormValue('code-project');
  if (!name) { errEl.textContent = '请填写仓库名称'; return; }
  if (!deviceId) { errEl.textContent = '请填写或选择设备 ID'; return; }
  if (!localPath) { errEl.textContent = '请填写本地目录'; return; }
  if (!localPath.startsWith('/')) { errEl.textContent = '本地目录必须是绝对路径（以 / 开头）'; return; }
  const editing = state.codeEditingId !== null && state.codeEditingId !== undefined
    ? findCodeRepo(state.codeEditingId) : null;
  // 后端约定：PATCH 时 projectId=null 表示不改；编辑态选「不归属项目」发 0 才会清空归属
  const projectId = projectRaw === '' ? (editing ? 0 : null)
    : (/^\d+$/.test(projectRaw) ? Number(projectRaw) : projectRaw);
  const body = { name, projectId, repoUrl, defaultBranch, deviceId, localPath, buildCmd };
  const saveBtn = $('code-form-save');
  saveBtn.disabled = true;
  try {
    if (editing) {
      body.version = editing.version;
      await api(`/code/repos/${encodeURIComponent(editing.id)}`, { method: 'PATCH', body });
    } else {
      await api('/code/repos', { method: 'POST', body });
    }
    $('code-dialog').close();
    await loadCode();
  } catch (err) {
    errEl.textContent = (err && err.message) || '保存失败';
  } finally {
    saveBtn.disabled = false;
  }
}

async function deleteRepo(repoId) {
  const key = codeKey(repoId);
  const repo = findCodeRepo(repoId);
  if (!repo || state.codeBusy[key]) return;
  if (!window.confirm(`确认删除仓库「${repo.name || ''}」？\n只删除服务端配置，不会删除本地目录。`)) return;
  state.codeBusy[key] = { op: 'delete', label: '正在删除…' };
  renderCodeRepos();
  try {
    await api(`/code/repos/${encodeURIComponent(repoId)}`, { method: 'DELETE' });
    delete state.codeBusy[key];
    delete state.codeMessages[key];
    delete state.codeIdeFallback[key];
    await loadCodeRepos();
  } catch (e) {
    delete state.codeBusy[key];
    setCodeMessage(key, '删除失败：' + ((e && e.message) || '未知错误'), 'error');
    renderCodeRepos();
  }
}

function bindCode() {
  const refresh = $('code-refresh');
  if (!refresh) return;
  refresh.onclick = reloadCodeView;
  $('code-new').onclick = () => openRepoDialog(null);
  const list = $('code-repos');
  list.addEventListener('click', (e) => {
    const btn = e.target && e.target.closest ? e.target.closest('[data-action]') : null;
    if (!btn || !list.contains(btn)) return;
    const id = btn.dataset.id;
    const action = btn.dataset.action;
    if (action === 'sync' || action === 'build' || action === 'ide') runRepoJob(id, action);
    else if (action === 'edit') openRepoDialog(id);
    else if (action === 'delete') deleteRepo(id);
    else if (action === 'add-dir') addCodeDir(id);
  });
  list.addEventListener('keydown', (e) => {
    if (e.key !== 'Enter' || !e.target || !e.target.matches || !e.target.matches('[data-role="dir-input"]')) return;
    e.preventDefault();
    const card = e.target.closest('.code-item');
    if (card && card.dataset.repoId) addCodeDir(card.dataset.repoId);
  });
  $('code-form').onsubmit = submitRepoForm;
  $('code-form-cancel').onclick = () => $('code-dialog').close();
  const dlg = $('code-dialog');
  dlg.addEventListener('close', () => { state.codeEditingId = null; });
  dlg.addEventListener('click', (e) => { if (e.target === dlg) dlg.close(); });
  renderDeviceOptions();
}

/* ---------- 视图切换 ---------- */
function switchView(view, options = {}) {
  state.view = view;
  document.querySelectorAll('.nav').forEach((b) => b.classList.toggle('active', b.dataset.view === view));
  document.querySelectorAll('.view').forEach((s) => s.classList.add('hidden'));
  $('view-' + view).classList.remove('hidden');
  $('view-title').textContent = { projects: '项目', tasks: '任务', code: '代码', kb: '知识库', agent: 'AI 助手' }[view];
  if (view === 'kb') loadKbStats();
  if (view === 'code') reloadCodeView();
  if (view === 'code' && location.hash !== '#code') {
    try {
      history.replaceState(null, '', location.pathname + location.search + '#code');
    } catch { /* ignore */ }
  }
  // 离开代码页时清理 #code 深链 hash（启动时保留，等 enterApp 读完 hash 再路由）
  if (view !== 'code' && !options.keepHash &&
    (location.hash === '#code' || location.hash.startsWith('#code'))) {
    try {
      history.replaceState(null, '', location.pathname + location.search);
    } catch {
      location.hash = '';
    }
  }
}

/* ---------- 绑定 ---------- */
function bind() {
  $('login-form').onsubmit = async (e) => {
    e.preventDefault();
    $('login-error').textContent = '';
    try {
      await login($('username').value.trim(), $('password').value, $('clientType').value);
    } catch (err) {
      $('login-error').textContent = err.message;
    }
  };
  $('logout').onclick = () => logout();
  document.querySelectorAll('.nav').forEach((b) => b.onclick = () => switchView(b.dataset.view));
  bindCode();
  window.addEventListener('hashchange', () => {
    if (!state.token) return;
    const h = location.hash;
    if (h === '#code' || h.startsWith('#code')) {
      if (state.view !== 'code') switchView('code');
    } else if (state.view === 'code') {
      switchView('projects');
    }
  });

  $('project-refresh').onclick = loadProjects;
  $('project-keyword').onkeydown = (e) => { if (e.key === 'Enter') loadProjects(); };
  $('project-status').onchange = loadProjects;

  $('task-refresh').onclick = loadTasks;
  $('task-keyword').onkeydown = (e) => { if (e.key === 'Enter') loadTasks(); };
  $('task-status').onchange = loadTasks;

  $('kb-search').onclick = searchKb;
  $('kb-query').onkeydown = (e) => { if (e.key === 'Enter') searchKb(); };
  $('kb-new').onclick = () => $('kb-form').classList.toggle('hidden');
  $('kb-cancel').onclick = () => $('kb-form').classList.add('hidden');
  $('kb-form').onsubmit = createKbDoc;

  $('chat-form').onsubmit = async (e) => {
    e.preventDefault();
    const input = $('chat-input');
    const text = input.value.trim();
    if (!text) return;
    input.value = '';
    try {
      await sendChat(text);
    } catch (err) {
      addMsg('system', '发送失败：' + err.message);
    }
  };
}

async function boot() {
  bind();
  if (!state.token) {
    switchView('projects', { keepHash: true });
    showLogin();
    return;
  }
  switchView('projects', { keepHash: true });
  try {
    state.user = await api('/auth/me');
    await enterApp();
  } catch {
    state.token = '';
    localStorage.removeItem('wb_token');
    showLogin();
  }
}

boot();
