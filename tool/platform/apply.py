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


LINUX_ICON_SNIPPET = """
  {
    // 窗口图标：从可执行文件所在目录加载打包时附带的 app_icon.png
    gchar exe_path[PATH_MAX];
    ssize_t len = readlink("/proc/self/exe", exe_path, sizeof(exe_path) - 1);
    if (len > 0) {
      exe_path[len] = '\\0';
      gchar* dir = g_path_get_dirname(exe_path);
      gchar* icon = g_build_filename(dir, "app_icon.png", NULL);
      gtk_window_set_icon_from_file(window, icon, NULL);
      g_free(icon);
      g_free(dir);
    }
  }
"""


def patch_linux_icon() -> None:
    """给 Linux 窗口设置图标；同时保证打包时会带上 app_icon.png。"""
    path = ROOT / "linux" / "my_application.cc"
    if not path.exists():
        return
    text = path.read_text(encoding="utf-8")
    if "app_icon.png" in text:
        return
    anchor = "  gtk_window_set_default_size(window, "
    index = text.find(anchor)
    if index < 0:
        print("warning: 未找到 gtk_window_set_default_size，跳过 Linux 图标", file=sys.stderr)
        return
    line_end = text.find("\n", index)
    if line_end < 0:
        return
    text = text[: line_end + 1] + LINUX_ICON_SNIPPET + text[line_end + 1 :]
    if "#include <unistd.h>" not in text:
        text = text.replace("#include <gtk/gtk.h>", "#include <gtk/gtk.h>\n#include <limits.h>\n#include <unistd.h>", 1)
    path.write_text(text, encoding="utf-8")
    print("patched: linux/my_application.cc (window icon)")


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
    # 覆盖文件对所有平台都生效（copy_overlay 自己会按已存在的平台目录过滤）；
    # 之前只在 android 存在时调用，导致 Windows/Linux 单独构建时图标没被复制。
    copy_overlay()
    if (ROOT / "android").exists():
        patch_android_gradle()
        patch_android_namespace()
    else:
        print("skip: 当前构建未包含 android 平台")
    if (ROOT / "windows").exists():
        patch_windows_title()
    if (ROOT / "linux").exists():
        patch_linux_icon()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
