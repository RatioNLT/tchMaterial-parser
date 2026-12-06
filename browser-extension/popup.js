// 在页面上下文里读取平台登录凭据。
// 注意：这个函数会被 chrome.scripting.executeScript 序列化后注入页面，
// 因此不能引用外部的任何变量或函数。
function readPlatformCredentials() {
  // 平台把凭据写在 ND_UC_AUTH-{...}&{...}&token 里；
  // 同前缀还有 sdk_cache（账号资料缓存，不含 Token），必须用这条正则精确匹配。
  const AUTH_KEY = /^ND_UC_AUTH-[^&]+&[^&]+&token$/;

  const keys = Object.keys(localStorage);
  const authKey = keys.find((key) => AUTH_KEY.test(key));
  if (!authKey) {
    return {
      ok: false,
      reason: keys.some((key) => key.startsWith('ND_UC_AUTH'))
        ? 'localStorage 里只有账号缓存，没有 Token —— 请确认已经登录（而不是只打开过登录页）'
        : '没有找到登录凭据，请先登录平台账号',
    };
  }

  let outer;
  try {
    outer = JSON.parse(localStorage.getItem(authKey) || 'null');
  } catch (error) {
    return { ok: false, reason: '凭据格式无法解析，请重新登录后再试' };
  }
  if (!outer) return { ok: false, reason: '凭据为空，请重新登录后再试' };

  // 平台可能存成 { value: "{...}" } 或直接是 {...}
  let inner = outer;
  if (typeof outer.value === 'string') {
    try {
      inner = JSON.parse(outer.value);
    } catch (error) {
      return { ok: false, reason: '凭据内容无法解析，请重新登录后再试' };
    }
  }

  const accessToken = inner.access_token;
  const macKey = inner.mac_key;
  const diff = inner.diff;
  if (!accessToken) {
    return { ok: false, reason: '凭据里没有 access_token，请重新登录后再试' };
  }

  let account = '';
  for (const key of keys) {
    if (key.indexOf('sdk_cache') < 0) continue;
    try {
      const raw = localStorage.getItem(key);
      if (!raw) continue;
      const cache = JSON.parse(raw);
      const value = typeof cache.value === 'string' ? JSON.parse(cache.value) : cache.value;
      account = (value && (value.nick_name || value.nickname || value.phone || value.user_name)) || '';
      if (account) break;
    } catch (error) {
      // 缓存格式变化时忽略即可
    }
  }

  return {
    ok: true,
    credentials: {
      access_token: accessToken,
      mac_key: macKey || '',
      diff: Number.parseInt(diff, 10) || 0,
    },
    account: account,
    hasMacKey: Boolean(macKey),
    origin: location.origin,
  };
}

const el = (id) => document.getElementById(id);
let currentCredentials = null;

function setState(kind, text) {
  const box = el('state');
  box.className = `state state--${kind}`;
  el('state-text').textContent = text;
}

function showResult(data) {
  el('result').hidden = false;
  el('empty').hidden = true;
  el('account').textContent = data.account || '（未获取到昵称）';
  const token = data.credentials.access_token;
  el('token-short').textContent = token;
  el('token-short').title = token;
  el('mackey-state').textContent = data.hasMacKey
    ? '已获取（用于按地址签名）'
    : '缺失：只能下载公开资源，建议重新登录';
  el('json').textContent = JSON.stringify(data.credentials, null, 2);
  currentCredentials = data.credentials;
  setState(data.hasMacKey ? 'ok' : 'warn', data.hasMacKey ? '已读取到完整凭据' : '已读取 Token，但缺少 mac_key');
}

function showEmpty(text) {
  el('result').hidden = true;
  el('empty').hidden = false;
  el('empty-text').textContent = text;
  setState('error', text);
}

async function copyText(text, doneText) {
  try {
    await navigator.clipboard.writeText(text);
    setState('ok', doneText);
  } catch (error) {
    // 某些环境禁用了 clipboard API，退回旧接口
    const area = document.createElement('textarea');
    area.value = text;
    document.body.appendChild(area);
    area.select();
    document.execCommand('copy');
    area.remove();
    setState('ok', doneText);
  }
}

async function readFromActiveTab() {
  setState('loading', '正在读取…');
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (!tab || !tab.id || !tab.url) {
    showEmpty('当前没有可读取的页面');
    return;
  }
  if (!/^https:\/\/([a-z0-9-]+\.)*smartedu\.cn\//i.test(tab.url)) {
    showEmpty('当前页面不是智慧教育平台，请先打开并登录 basic.smartedu.cn 或 auth.smartedu.cn');
    return;
  }

  try {
    const results = await chrome.scripting.executeScript({
      target: { tabId: tab.id },
      func: readPlatformCredentials,
    });
    const data = results && results[0] && results[0].result;
    if (!data) {
      showEmpty('页面没有返回结果，请刷新页面后重试');
      return;
    }
    if (!data.ok) {
      showEmpty(data.reason || '未找到登录凭据');
      return;
    }
    showResult(data);
  } catch (error) {
    showEmpty(`无法读取该页面：${error.message || error}`);
  }
}

el('copy').addEventListener('click', () => {
  if (!currentCredentials) return;
  copyText(JSON.stringify(currentCredentials), '已复制凭据 JSON，粘贴到 App 即可');
});

el('copy-token').addEventListener('click', () => {
  if (!currentCredentials) return;
  copyText(currentCredentials.access_token, '已复制 access_token');
});

el('retry').addEventListener('click', readFromActiveTab);

el('version').textContent = `v${chrome.runtime.getManifest().version}`;

readFromActiveTab();
