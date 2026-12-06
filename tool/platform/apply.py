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


def copy_overlay() -> None:
    """只覆盖当前平台已生成的目录，桌面端单独构建时不碰 android/。"""
    for source in OVERLAY.rglob("*"):
        if source.is_dir():
            continue
        relative = source.relative_to(OVERLAY)
        # 只要求平台根目录存在（由 flutter create 生成）；子目录按需创建，
        # 因为 flutter create 不会生成 res/xml 这类自定义目录。
        platform_root = relative.parts[0] if relative.parts else ""
        if platform_root not in ("android", "linux", "windows", "macos"):
            continue
        if not (ROOT / platform_root).exists():
            continue
        target = ROOT / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)
        print(f"overlay: {relative}")


def patch_android_gradle() -> None:
    candidates = [
        ROOT / "android" / "app" / "build.gradle.kts",
        ROOT / "android" / "app" / "build.gradle",
    ]
    for path in candidates:
        if not path.exists():
            continue
        text = path.read_text(encoding="utf-8")
        if ANDROIDX_CORE in text:
            return
        if path.suffix == ".kts":
            text = text.replace(
                "dependencies {",
                f'dependencies {{\n    implementation("{ANDROIDX_CORE}")',
                1,
            )
        else:
            text = text.replace(
                "dependencies {",
                f"dependencies {{\n    implementation '{ANDROIDX_CORE}'",
                1,
            )
        # minSdk 至少 23，FileProvider 与 Dart 的 null safety 都要求足够新的平台
        text = re.sub(r"minSdk(?:Version)?\s*=\s*flutter\.minSdkVersion", "minSdk = 23", text)
        text = re.sub(r"minSdk(?:Version)?\s+flutter\.minSdkVersion", "minSdk 23", text)
        path.write_text(text, encoding="utf-8")
        print(f"patched: {path.relative_to(ROOT)}")
        return
    print("warning: 未找到 android/app/build.gradle(.kts)", file=sys.stderr)


def patch_android_namespace() -> None:
    """确保 namespace / applicationId 与 MainActivity 的包名一致。"""
    for path in (ROOT / "android" / "app" / "build.gradle.kts", ROOT / "android" / "app" / "build.gradle"):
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
    if (ROOT / "windows").exists():
        patch_windows_title()
    else:
        print("skip: 当前构建未包含 android 平台")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
