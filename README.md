# tchMaterial-parser · Flutter 重写版

[国家中小学智慧教育平台](https://basic.smartedu.cn/) 电子课本下载工具的 **Flutter 重写**（仓库：<https://github.com/RatioNLT/tchMaterial-parser>），
目标平台 **Android / Linux / Windows**。

功能与交互参考自原项目 [happycola233/tchMaterial-parser](https://github.com/happycola233/tchMaterial-parser)（Python + tkinter，MIT），
本项目为完全重写，未复制其源码。

与原 Python + tkinter 版本功能对齐，但安装包更小、无 Python 运行时依赖。

## 功能

- **批量下载**：一次粘贴多个页面网址（每行一个），自动解析并下载；已存在的同名文件自动跳过。
- **资源目录**：左侧资源树可搜索、勾选；勾选即写入网址框，取消即移除。
- **自动命名与分类**：按课本名称命名，并按「学段 / 学科 / 版别」建子目录；同名教材用版别前缀区分。
- **PDF 书签**：下载完成后写入章节书签，阅读器里可直接跳转章节（默认开启）。
- **Access Token**：按平台规则对**每个地址现算** `X-ND-AUTH` 签名，提高私有资源成功率；凭据仅存本机。
- **下载管理**：查看进度、速度、大小与错误详情，支持停止、重新下载、清除记录。
- **主题**：跟随系统，或手动切换浅色 / 深色 / **OLED 纯黑**（四档循环）。

## 平台适配

## 获取 Token 的两种方式

### 用户脚本（Via 浏览器 / Tampermonkey）

`userscript/token-helper.user.js`：登录平台后，页面右下角出现「获取 Token」按钮，
点开即可复制凭据 JSON。安装方式见 [userscript/README.md](./userscript/README.md)。

### 浏览器扩展（Chromium）

`browser-extension/` 是一个 Manifest V3 扩展：登录平台后点一下扩展图标，
即可读出 `access_token / mac_key / diff` 并复制成 App 可直接粘贴的 JSON，
不用再开 F12 控制台。安装与权限说明见 [browser-extension/README.md](./browser-extension/README.md)。

CI 会把扩展打包成 `token-extension.zip` 作为构建产物。

### Android 保存位置策略

1. **首次启动就申请**「所有文件访问」（写入公共文档目录需要它）；
2. 授权成功 → 保存到 `/storage/emulated/0/Documents/Textbooks`；
3. 用户想换位置 → 用系统目录选择器（SAF）自己选，权限持久化；
4. 拒绝授权 → 改用 MediaStore 写入 `Download/Textbooks`（不需要敏感权限）。

主界面底部显示当前保存位置，点“更改”可随时切换。

| 平台 | 默认下载目录 | 打开文件 |
| --- | --- | --- |
| Android | `/storage/emulated/0/Documents/Textbooks`（需「所有文件访问」；不可用时退回应用外部目录） | FileProvider 交给系统默认应用（浏览器 / 阅读器） |
| Linux | `~/Documents/Textbooks`（无 Documents 时用 `~/Downloads`） | `xdg-open` |
| Windows | `%USERPROFILE%\Documents\Textbooks` | 系统默认程序 |

Android 首次下载前会提示授予「所有文件访问」，否则无法写入公共文档目录。

## 体积

- 无 Python 运行时、无 PDFium；PDF 书签是纯 Dart 实现（约 700 行），不引入渲染库。
- 发布构建使用 `--obfuscate --split-debug-info`，Android 按 ABI 拆分 APK；
  Material 图标按需裁剪。
- 依赖只有 `crypto`（哈希 / HMAC）、`pointycastle`（仅 AES 块加密）、`path_provider`（目录）。

## 开发

本仓库只包含 Dart 代码与原生定制文件；平台工程由 CI 用当前 Flutter SDK 生成后覆盖：

```bash
flutter create --platforms=android,linux,windows --org com.rationlt --project-name tchmaterial_parser .
python3 tool/platform/apply.py     # 覆盖 AndroidManifest / MainActivity / FileProvider
flutter pub get
flutter test
flutter run
```

`flutter create` 生成的 `android/ linux/ windows/` 已在 `.gitignore` 中忽略——
这样可以避免脚手架的 Gradle / CMake 文件随 SDK 版本过期。

### 测试

```bash
flutter test
```

`test/fixtures/` 下的 PDF 覆盖：普通文件、对象流（`/ObjStm`）、RC4-128、AES-128、AES-256，
以及一个需要打开密码的文件（应明确报错）。样本由 pypdf / qpdf 生成，作为实现的对照基准。

## Android 签名

发布版需要自己的密钥库。**密钥别名固定为 `tchmaterial`**，密钥材料只放在 GitHub Secrets，
构建时临时解码、构建后删除。

```bash
# 在任一台装了 JDK 的电脑上生成（一次即可，务必备份）
keytool -genkeypair -v -storetype PKCS12 -keystore release.jks \
  -alias tchmaterial -keyalg RSA -keysize 2048 -validity 10000
base64 -w0 release.jks     # macOS: base64 -i release.jks
```

在仓库 Settings → Secrets and variables → Actions 中添加：

| Secret | 值 |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | 上面 base64 的整段输出 |
| `ANDROID_STORE_PASSWORD` | keystore 口令 |
| `ANDROID_KEY_ALIAS` | `tchmaterial` |
| `ANDROID_KEY_PASSWORD` | 密钥口令 |

注意事项：

- **同一把 key 必须永久保存**：换 key 后无法覆盖安装，只能卸载重装；APK 签名密钥无法轮换。
- 有效期建议 25 年以上；算法用 RSA 2048，兼容性最好。
- 未配置 Secret 时 CI 会用 debug 签名，方便自测，但**不能用于长期分发**。
- `versionCode`（`pubspec.yaml` 里 `version: x.y.z+N` 的 `N`）必须递增，否则覆盖安装会被拒。

## 构建

`.github/workflows/flutter.yml` 会在 push 时执行：`flutter analyze` → `flutter test` →
构建 Android（分 ABI）、Linux、Windows，并上传产物。

> 发布到应用商店需要自己的签名密钥；CI 默认使用 debug 签名，便于直接安装验证。

## PDF 书签实现说明

采用**增量更新**写法：原文件字节完全不动，只在末尾追加 `/Outlines`、书签对象、新版 Catalog
和一个带 `/Prev` 的 xref 段。

- 原有页面内容不会被重新编码，陌生结构也能保持原样；
- 加密与 owner 密码保持不变（新增字符串用原密钥按新对象号加密）；
- 失败时最坏情况只是多出一段无人引用的对象，不会破坏课本。

支持的加密：RC4-40/128、AES-128（V4）、AES-256（V5）。

书签写入策略：

- 平台自带的书签会**保留**，新书签接在原有目录末尾；
- 加密正常解开的文件，书签**直接写回原文件**（先写临时文件，成功才改名，失败不会留下半截文件）；
- 需要打开密码等无法安全处理的情况，**保留原文件**、跳过书签，并在任务详情里说明原因，下载本身仍然成功。

## 许可证

**GNU General Public License v3.0 or later**（GPL-3.0-or-later）。

本仓库是 **完全重写** 的实现（未复制上游 Python 代码），因此许可证可独立选择；
上游 `tchMaterial-parser`（MIT）与 pypdf（BSD-3-Clause）均为 GPL 兼容许可，
详见 [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md)。

在遵守 GPL-3.0 的前提下，你可以自由使用、修改与再分发；分发修改版时必须同样以 GPL 开源。

## 声明

本工具仅提供下载上的便利，不存储、不托管、不分发任何资源内容；所有资源均直接来自
国家中小学智慧教育平台，版权归原平台及相关权利人所有。请仅用于个人学习与教学参考。
