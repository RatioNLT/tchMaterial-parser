// ==UserScript==
// @name         智慧教育平台 Token 助手
// @namespace    https://github.com/RatioNLT/tchMaterial-parser
// @version      1.0.0
// @description  一键读取国家中小学智慧教育平台的登录凭据（access_token / mac_key / diff），复制后粘贴到教材下载工具
// @author       RatioNLT
// @run-at       document-idle
// @match        https://basic.smartedu.cn/*
// @match        https://auth.smartedu.cn/*
// @match        https://*.smartedu.cn/*
// @grant        GM_setClipboard
// @grant        GM_registerMenuCommand
// @grant        GM_addStyle
// @homepageURL  https://github.com/RatioNLT/tchMaterial-parser
// @supportURL   https://github.com/RatioNLT/tchMaterial-parser/issues
// @downloadURL  https://raw.githubusercontent.com/RatioNLT/tchMaterial-parser/flutter/userscript/token-helper.user.js
// ==/UserScript==

(function () {
  'use strict';

  // 平台把凭据写在 ND_UC_AUTH-{sdpAppId}&{...}&token 里。
  // 同前缀还有 sdk_cache（账号资料缓存，不含 Token），必须用这条正则精确匹配。
  var AUTH_KEY = /^ND_UC_AUTH-[^&]+&[^&]+&token$/;
  var PANEL_ID = 'tch-token-helper-panel';

  // ---------------------------------------------------------------- 读取凭据

  function parseMaybeJson(value) {
    if (typeof value !== 'string') return value;
    try {
      return JSON.parse(value);
    } catch (error) {
      return null;
    }
  }

  function readCredentials() {
    var keys;
    try {
      keys = Object.keys(localStorage);
    } catch (error) {
      return { ok: false, reason: '浏览器禁止读取本页存储，请检查脚本权限' };
    }

    var authKey = null;
    for (var i = 0; i < keys.length; i++) {
      if (AUTH_KEY.test(keys[i])) {
        authKey = keys[i];
        break;
      }
    }

    if (!authKey) {
      var hasAuthPrefix = keys.some(function (key) {
        return key.indexOf('ND_UC_AUTH') === 0;
      });
      return {
        ok: false,
        reason: hasAuthPrefix
          ? '只找到账号缓存（sdk_cache），没有 Token —— 请确认已真正登录，而不是只打开过登录页'
          : '没有找到登录凭据，请先登录平台账号',
      };
    }

    var outer = parseMaybeJson(localStorage.getItem(authKey));
    if (!outer) return { ok: false, reason: '凭据格式无法解析，请重新登录后再试' };

    // 平台可能存成 { value: "{...}" }，也可能直接是 {...}
    var inner = outer;
    if (typeof outer.value === 'string') {
      inner = parseMaybeJson(outer.value);
      if (!inner) return { ok: false, reason: '凭据内容无法解析，请重新登录后再试' };
    }

    if (!inner.access_token) {
      return { ok: false, reason: '凭据里没有 access_token，请重新登录后再试' };
    }

    return {
      ok: true,
      credentials: {
        access_token: String(inner.access_token),
        mac_key: inner.mac_key ? String(inner.mac_key) : '',
        diff: parseInt(inner.diff, 10) || 0,
      },
      account: readAccountName(keys),
    };
  }

  function readAccountName(keys) {
    for (var i = 0; i < keys.length; i++) {
      if (keys[i].indexOf('sdk_cache') < 0) continue;
      var cache = parseMaybeJson(localStorage.getItem(keys[i]));
      if (!cache) continue;
      var value = typeof cache.value === 'string' ? parseMaybeJson(cache.value) : cache.value;
      if (!value) continue;
      var name = value.nick_name || value.nickname || value.user_name || value.phone;
      if (name) return String(name);
    }
    return '';
  }

  // ---------------------------------------------------------------- 复制

  function copyText(text, onDone) {
    function fallback() {
      var area = document.createElement('textarea');
      area.value = text;
      area.setAttribute('readonly', 'readonly');
      area.style.cssText = 'position:fixed;left:-9999px;top:0;';
      document.body.appendChild(area);
      area.select();
      var ok = false;
      try {
        ok = document.execCommand('copy');
      } catch (error) {
        ok = false;
      }
      document.body.removeChild(area);
      onDone(ok);
    }

    try {
      if (typeof GM_setClipboard === 'function') {
        GM_setClipboard(text, 'text');
        onDone(true);
        return;
      }
    } catch (error) {
      // 交给下面的回退方案
    }

    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(
        function () {
          onDone(true);
        },
        function () {
          fallback();
        }
      );
      return;
    }
    fallback();
  }

  // ---------------------------------------------------------------- 界面

  var STYLE = [
    '#tch-token-btn{position:fixed;right:14px;bottom:88px;z-index:2147483000;',
    'display:flex;align-items:center;gap:6px;padding:9px 13px;border:0;border-radius:999px;',
    'background:#2f60d8;color:#fff;font:13px/1.2 system-ui,-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;',
    'box-shadow:0 6px 18px rgba(0,0,0,.24);cursor:pointer;opacity:.92;}',
    '#tch-token-btn:active{transform:translateY(1px);opacity:1;}',
    '#tch-token-btn .tch-dot{width:7px;height:7px;border-radius:50%;background:#9be15d;box-shadow:0 0 0 3px rgba(155,225,93,.25);}',
    '.tch-mask{position:fixed;inset:0;z-index:2147483001;background:rgba(0,0,0,.42);display:flex;',
    'align-items:center;justify-content:center;padding:16px;}',
    '.tch-card{width:100%;max-width:420px;max-height:82vh;overflow:auto;border-radius:14px;background:#fff;color:#1b1b1b;',
    'font:13px/1.55 system-ui,-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;box-shadow:0 18px 50px rgba(0,0,0,.3);}',
    '@media (prefers-color-scheme:dark){.tch-card{background:#16181c;color:#eceff3;}}',
    '.tch-head{display:flex;align-items:center;justify-content:space-between;padding:13px 16px;border-bottom:1px solid rgba(128,128,128,.22);}',
    '.tch-title{font-weight:600;font-size:14px;}',
    '.tch-close{border:0;background:transparent;color:inherit;font-size:20px;line-height:1;cursor:pointer;opacity:.6;}',
    '.tch-body{padding:14px 16px 16px;}',
    '.tch-state{margin:0 0 12px;padding:8px 10px;border-radius:8px;font-size:12px;background:rgba(47,96,216,.1);}',
    '.tch-state.warn{background:rgba(161,82,0,.14);}',
    '.tch-state.error{background:rgba(179,38,30,.13);}',
    '.tch-row{display:flex;gap:8px;padding:5px 0;border-bottom:1px solid rgba(128,128,128,.18);font-size:12px;}',
    '.tch-label{flex:0 0 88px;opacity:.62;}',
    '.tch-val{flex:1;min-width:0;font-family:ui-monospace,Consolas,monospace;font-size:11px;word-break:break-all;}',
    '.tch-btns{display:flex;gap:8px;margin-top:12px;flex-wrap:wrap;}',
    '.tch-btns button{flex:1 1 120px;padding:9px 12px;border-radius:9px;border:1px solid rgba(128,128,128,.35);',
    'background:transparent;color:inherit;font:inherit;cursor:pointer;}',
    '.tch-btns button.primary{border-color:transparent;background:#2f60d8;color:#fff;}',
    '.tch-note{margin:10px 0 0;font-size:11px;opacity:.66;}',
    '.tch-mono{margin:10px 0 0;padding:9px;border-radius:8px;border:1px solid rgba(128,128,128,.25);',
    'max-height:120px;overflow:auto;font:11px/1.5 ui-monospace,Consolas,monospace;white-space:pre-wrap;word-break:break-all;}',
  ].join('');

  function injectStyle() {
    if (typeof GM_addStyle === 'function') {
      GM_addStyle(STYLE);
      return;
    }
    var style = document.createElement('style');
    style.textContent = STYLE;
    (document.head || document.documentElement).appendChild(style);
  }

  function el(tag, className, text) {
    var node = document.createElement(tag);
    if (className) node.className = className;
    if (text) node.textContent = text;
    return node;
  }

  function closePanel() {
    var panel = document.getElementById(PANEL_ID);
    if (panel) panel.parentNode.removeChild(panel);
  }

  function openPanel() {
    closePanel();
    injectStyle();

    var mask = el('div', 'tch-mask');
    mask.id = PANEL_ID;
    var card = el('div', 'tch-card');

    var head = el('div', 'tch-head');
    head.appendChild(el('span', 'tch-title', '智慧教育平台 Token'));
    var close = el('button', 'tch-close', '\u00d7');
    close.addEventListener('click', closePanel);
    head.appendChild(close);
    card.appendChild(head);

    var body = el('div', 'tch-body');
    var state = el('p', 'tch-state', '正在读取…');
    body.appendChild(state);

    var result = readCredentials();
    if (!result.ok) {
      state.className = 'tch-state error';
      state.textContent = result.reason;
    } else {
      var hasMacKey = Boolean(result.credentials.mac_key);
      state.className = hasMacKey ? 'tch-state' : 'tch-state warn';
      state.textContent = hasMacKey
        ? '已读取到完整凭据，复制后粘贴到 App 的「设置 Token」'
        : '已读取 Token，但缺少 mac_key：只能下载公开资源，建议退出后重新登录';

      addRow(body, '账号', result.account || '（未获取到昵称）');
      addRow(body, 'access_token', result.credentials.access_token);
      addRow(body, 'mac_key', hasMacKey ? '已获取（用于按地址签名）' : '缺失');

      var json = el('pre', 'tch-mono', JSON.stringify(result.credentials, null, 2));
      body.appendChild(json);

      var buttons = el('div', 'tch-btns');
      var copyJson = el('button', 'primary', '复制 JSON');
      copyJson.addEventListener('click', function () {
        copyText(JSON.stringify(result.credentials), function (ok) {
          state.className = ok ? 'tch-state' : 'tch-state error';
          state.textContent = ok ? '已复制凭据 JSON，粘贴到 App 即可' : '复制失败，请长按选中上面的 JSON 手动复制';
        });
      });
      var copyToken = el('button', '', '只复制 token');
      copyToken.addEventListener('click', function () {
        copyText(result.credentials.access_token, function (ok) {
          state.className = ok ? 'tch-state' : 'tch-state error';
          state.textContent = ok ? '已复制 access_token' : '复制失败，请手动复制';
        });
      });
      buttons.appendChild(copyJson);
      buttons.appendChild(copyToken);
      body.appendChild(buttons);

      body.appendChild(el('p', 'tch-note', '凭据相当于登录状态（一般 7 天有效），请勿截图或分享。'));
    }

    card.appendChild(body);
    mask.appendChild(card);
    mask.addEventListener('click', function (event) {
      if (event.target === mask) closePanel();
    });
    document.body.appendChild(mask);
  }

  function addRow(parent, label, value) {
    var row = el('div', 'tch-row');
    row.appendChild(el('span', 'tch-label', label));
    var val = el('span', 'tch-val', value);
    val.title = value;
    row.appendChild(val);
    parent.appendChild(row);
  }

  function injectButton() {
    if (document.getElementById('tch-token-btn')) return;
    injectStyle();
    var button = el('button', '', '');
    button.id = 'tch-token-btn';
    button.title = '读取当前登录凭据（仅本机）';
    button.appendChild(el('span', 'tch-dot', ''));
    button.appendChild(el('span', '', '获取 Token'));
    button.addEventListener('click', openPanel);
    document.body.appendChild(button);
  }

  // ---------------------------------------------------------------- 启动

  injectButton();

  // 单页应用切换路由后按钮可能被移除，定期补回
  var timer = setInterval(function () {
    if (!document.body) return;
    injectButton();
  }, 3000);
  window.addEventListener('beforeunload', function () {
    clearInterval(timer);
  });

  if (typeof GM_registerMenuCommand === 'function') {
    GM_registerMenuCommand('获取 Access Token', openPanel);
  }
})();
