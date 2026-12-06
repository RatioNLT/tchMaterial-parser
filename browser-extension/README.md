# 智慧教育平台 Token 助手（浏览器扩展）

一键从[国家中小学智慧教育平台](https://basic.smartedu.cn/)读出登录凭据
（`access_token` / `mac_key` / `diff`），复制后粘贴到下载工具里，不用再开控制台。

## 为什么需要它

平台把登录凭据写在浏览器的 `localStorage` 里（键名形如 `ND_UC_AUTH-…&…&token`）。
下载工具的「设置 Token」需要这段 JSON；手动开 F12 控制台执行脚本、再复制结果，
对不熟悉的人容易出错（常见坑：复制成了同前缀的 `sdk_cache` 账号缓存，里面没有 Token）。

## 安装（Chromium 系：Chrome / Edge / Brave）

1. 下载/解压本目录（或从仓库的 CI 产物 `token-extension.zip` 解压）；
2. 打开 `chrome://extensions`，右上角开启「开发者模式」；
3. 点「加载已解压的扩展程序」，选择本目录（含 `manifest.json` 的那一层）。

> Firefox 需要额外声明 `browser_specific_settings`，本版本未做适配。

## 使用

1. 在浏览器里打开 <https://auth.smartedu.cn/uias/login> 并**完成登录**；
2. 点扩展图标，弹窗会显示读取到的凭据；
3. 点「复制 JSON」，到 App 的「设置 Token」里粘贴保存。

## 权限说明

| 权限 | 用途 |
| --- | --- |
| `activeTab` + `scripting` | 只在你点扩展图标时，读取**当前标签页**的 `localStorage` |
| `clipboardWrite` | 把凭据复制到剪贴板 |
| `host_permissions: *.smartedu.cn` | 仅用于判断当前页面是否属于平台 |

扩展**不联网**：没有 `fetch`/上传逻辑，凭据不会离开本机。代码只有
`manifest.json`、`popup.html`、`popup.css`、`popup.js`，可直接审阅。

## 安全提示

`access_token` 等同于你的登录状态（一般 7 天有效），**不要截图、不要发群、不要贴到公开 Issue**。
凭据过期后重新登录、再点一次扩展即可。

## 许可证

GPL-3.0-or-later，与主项目一致。
