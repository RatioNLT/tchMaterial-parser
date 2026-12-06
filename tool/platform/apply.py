#!/usr/bin/env python3
"""在 `flutter create` 之后套用本仓库的原生定制。

之所以不在仓库里直接放整套 android/ 工程：Flutter 的脚手架随 SDK 版本变化，
让 CI 用当前 SDK 生成、再覆盖我们需要的几个文件，可以避免工程文件过期。
"""
import pathlib
import re
import shutil
import sys

# Windows 的默认控制台编码是 cp1252，打印中文会直接抛 UnicodeEncodeError
for stream in (sys.stdout, sys.stderr):
    try:
        stream.reconfigure(encoding="utf-8", errors="replace")
    except (AttributeError, ValueError):
        pass

ROOT = pathlib.Path(__file__).resolve().parents[2]
OVERLAY = ROOT / "tool" / "platform"

APPLICATION_ID = "com.rationlt.tchmaterial_parser"
ANDROIDX_CORE = "androidx.core:core:1.13.1"

# 发布签名的默认别名；密钥材料只从环境变量读取，不落仓库
DEFAULT_KEY_ALIAS = "tchmaterial"

SIGN_FLAGS_KTS = [
    "                enableV1Signing = true",
    "                enableV2Signing = true",
    "                enableV3Signing = true",
    "                enableV4Signing = false",
    '                println("[signing] 使用正式密钥: $keystorePath")',
]

SIGN_FLAGS_GROOVY = [
    "                enableV1Signing true",
    "                enableV2Signing true",
    "                enableV3Signing true",
    "                enableV4Signing false",
    '                println "[signing] 使用正式密钥: ${keystorePath}"',
]

KOTLIN_SIGNING = "\n".join([
    "",
    "    signingConfigs {",
    '        create("release") {',
    '            val keystorePath = System.getenv("ANDROID_KEYSTORE_PATH")',
    "            if (keystorePath != null && file(keystorePath).exists()) {",
    "                storeFile = file(keystorePath)",
    '                storePassword = System.getenv("ANDROID_STORE_PASSWORD")',
    f'                keyAlias = System.getenv("ANDROID_KEY_ALIAS") ?: "{DEFAULT_KEY_ALIAS}"',
    '                keyPassword = System.getenv("ANDROID_KEY_PASSWORD")',
    *SIGN_FLAGS_KTS,
    "            } else {",
    '                println("[signing] 未提供密钥，使用 debug 签名")',
    "            }",
    "        }",
    "    }",
    "",
])

KOTLIN_RELEASE_CONFIG = "\n".join([
    '            signingConfig =',
    '                if (System.getenv("ANDROID_KEYSTORE_PATH") != null) {',
    '                    signingConfigs.getByName("release")',
    "                } else {",
    '                    signingConfigs.getByName("debug")',
    "                }",
])

GROOVY_SIGNING = "\n".join([
    "",
    "    signingConfigs {",
    "        release {",
    '            def keystorePath = System.getenv("ANDROID_KEYSTORE_PATH")',
    "            if (keystorePath != null && file(keystorePath).exists()) {",
    "                storeFile file(keystorePath)",
    '                storePassword System.getenv("ANDROID_STORE_PASSWORD")',
    f'                keyAlias System.getenv("ANDROID_KEY_ALIAS") ?: "{DEFAULT_KEY_ALIAS}"',
    '                keyPassword System.getenv("ANDROID_KEY_PASSWORD")',
    *SIGN_FLAGS_GROOVY,
    "            } else {",
    '                println "[signing] 未提供密钥，使用 debug 签名"',
    "            }",
    "        }",
    "    }",
    "",
])

# Groovy 不适合写三元表达式（容易被解析成两条语句），用显式 if 块
GROOVY_RELEASE_CONFIG = "\n".join([
    '            if (System.getenv("ANDROID_KEYSTORE_PATH") != null) {',
    "                signingConfig signingConfigs.release",
    "            } else {",
    "                signingConfig signingConfigs.debug",
    "            }",
])


def copy_overlay() -> None:
    """只覆盖当前平台已生成的目录，桌面端单独构建时不碰 android/。"""
    for source in OVERLAY.rglob("*"):
        if source.is_dir():
            continue
        relative = source.relative_to(OVERLAY)
        platform_root = relative.parts[0] if relative.parts else ""
        if platform_root not in ("android", "linux", "windows", "macos"):
            continue
        # 只要求平台根目录存在（由 flutter create 生成）；
        # 子目录按需创建，因为 flutter create 不会生成 res/xml 这类自定义目录。
        if not (ROOT / platform_root).exists():
            continue
        target = ROOT / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)
        print(f"overlay: {relative}")


def _gradle_files() -> list[pathlib.Path]:
    return [
        ROOT / "android" / "app" / "build.gradle.kts",
        ROOT / "android" / "app" / "build.gradle",
    ]


def patch_android_gradle() -> None:
    for path in _gradle_files():
        if not path.exists():
            continue
        text = path.read_text(encoding="utf-8")
        if ANDROIDX_CORE not in text:
            if path.suffix == ".kts":
                text = text.replace("dependencies {", f'dependencies {{\n    implementation("{ANDROIDX_CORE}")', 1)
            else:
                text = text.replace("dependencies {", f"dependencies {{\n    implementation '{ANDROIDX_CORE}'", 1)
            # minSdk 至少 23，FileProvider 与 Dart 的 null safety 都要求足够新的平台
            text = re.sub(r"minSdk(?:Version)?\s*=\s*flutter\.minSdkVersion", "minSdk = 23", text)
            text = re.sub(r"minSdk(?:Version)?\s+flutter\.minSdkVersion", "minSdk 23", text)
            path.write_text(text, encoding="utf-8")
        print(f"patched: {path.relative_to(ROOT)} (dependencies)")
        return
    print("warning: 未找到 android/app/build.gradle(.kts)", file=sys.stderr)


def patch_android_namespace() -> None:
    """确保 namespace / applicationId 与 MainActivity 的包名一致。"""
    for path in _gradle_files():
        if not path.exists():
            continue
        text = path.read_text(encoding="utf-8")
        text = re.sub(r'namespace\s*=\s*"[^"]+"', f'namespace = "{APPLICATION_ID}"', text)
        text = re.sub(r'namespace\s+"[^"]+"', f'namespace "{APPLICATION_ID}"', text)
        text = re.sub(r'applicationId\s*=\s*"[^"]+"', f'applicationId = "{APPLICATION_ID}"', text)
        text = re.sub(r'applicationId\s+"[^"]+"', f'applicationId "{APPLICATION_ID}"', text)
        path.write_text(text, encoding="utf-8")
        print(f"namespace: {path.relative_to(ROOT)}")
        return


def patch_android_signing() -> None:
    """注入 release 签名配置：有 keystore 就用它，没有就回退 debug 签名。"""
    for path in _gradle_files():
        if not path.exists():
            continue
        text = path.read_text(encoding="utf-8")
        # 用环境变量名判断是否已注入，避免和脚手架自带的 signingConfigs.getByName("debug") 混淆
        if "ANDROID_KEYSTORE_PATH" in text:
            return

        if path.suffix == ".kts":
            text = text.replace("    buildTypes {", KOTLIN_SIGNING + "    buildTypes {", 1)
            text = re.sub(
                r'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)',
                KOTLIN_RELEASE_CONFIG,
                text,
                count=1,
            )
        else:
            text = text.replace("    buildTypes {", GROOVY_SIGNING + "    buildTypes {", 1)
            text = re.sub(
                r"signingConfig\s+signingConfigs\.debug",
                GROOVY_RELEASE_CONFIG,
                text,
                count=1,
            )
        path.write_text(text, encoding="utf-8")
        print(f"patched: {path.relative_to(ROOT)} (signing, alias={DEFAULT_KEY_ALIAS})")
        return
    print("warning: 未找到 android/app/build.gradle，跳过签名配置", file=sys.stderr)


def patch_windows_title() -> None:
    """Windows 窗口标题默认取自工程名，改成可读的应用名。"""
    path = ROOT / "windows" / "runner" / "main.cpp"
    if not path.exists():
        return
    text = path.read_text(encoding="utf-8")
    if "Textbook Downloader" in text:
        return
    text = text.replace('L"tchmaterial_parser"', 'L"Textbook Downloader"')
    path.write_text(text, encoding="utf-8")
    print("patched: windows/runner/main.cpp")


def main() -> int:
    if not any((ROOT / name).exists() for name in ("android", "linux", "windows", "macos")):
        print("error: 请先执行 flutter create --platforms=... .", file=sys.stderr)
        return 1
    if (ROOT / "android").exists():
        copy_overlay()
        patch_android_gradle()
        patch_android_namespace()
        patch_android_signing()
    else:
        print("skip: 当前构建未包含 android 平台")
    if (ROOT / "windows").exists():
        patch_windows_title()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
