# 智慧教育平台 Token 助手（用户脚本）

适用于 **Via 浏览器**、Kiwi、Firefox + Tampermonkey 等支持用户脚本的浏览器。
登录平台后，页面右下角会出现「获取 Token」悬浮按钮，点开即可复制凭据 JSON。

## 安装

**Via 浏览器**：复制脚本内容 → 菜单「脚本」→ 新建脚本 → 粘贴 → 保存
（或直接打开下面的原始文件地址，Via 会提示安装）

```
https://raw.githubusercontent.com/RatioNLT/tchMaterial-parser/flutter/userscript/token-helper.user.js
```

## 用法

1. 打开 <https://auth.smartedu.cn/uias/login> 并**完成登录**；
2. 点右下角「获取 Token」；
3. 点「复制 JSON」，粘贴到 App 的「设置 Token」。

脚本会在 `*.smartedu.cn` 生效；用的是 `localStorage` 里的
`ND_UC_AUTH-…&…&token`，不会误取 `sdk_cache`（账号缓存，没有 Token）。

## 权限

| 声明 | 用途 |
| --- | --- |
| `@grant GM_setClipboard` | 复制凭据到剪贴板 |
| `@grant GM_addStyle` | 注入悬浮按钮与弹窗样式 |
| `@grant GM_registerMenuCommand` | 菜单里也能触发 |

不申请 `GM_xmlhttpRequest`，脚本**不联网**，凭据不会离开本机。

## 许可证

GPL-3.0-or-later。
