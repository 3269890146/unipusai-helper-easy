r"""
UnipusAI-Helper 小白友好版启动器与体检引擎（easy_setup/launcher.py）。

本文件在整个项目中的角色：
1. 解决 Windows 下 PyTorch 与 PySide6 加载顺序冲突（必须先 import torch，避免 c10.dll 报 WinError 1114）；
2. 解决放在中文路径（例如「桌面/U校园助手」）时 PySide6/Qt 找不到界面插件的问题；
3. 自动把项目内 tools/（FFmpeg）挂入当前进程 PATH，并把 Whisper 语音模型缓存固定在项目 cache/ 目录，不污染 C 盘；
4. 提供 main（正常启动）、config（独立配置窗口）、self-check（安装验收）、doctor（大白话体检与脱敏报告）四种模式。
"""
from __future__ import annotations

import json
import os
import platform
import runpy
import shutil
import sys
import traceback
import urllib.request
from datetime import datetime
from pathlib import Path

# 项目根目录（即 easy_setup 的上一级目录）
PROJECT_ROOT = Path(__file__).resolve().parent.parent


def prepare_environment() -> Path:
    """配置 PySide6 插件目录、项目内 FFmpeg 路径和 Whisper 模型缓存路径。"""
    import PySide6
    from PySide6.QtCore import QCoreApplication

    # 显式指定 PySide6 插件目录，防止中文路径下 Qt 自动识别失败
    pyside_dir = Path(PySide6.__file__).resolve().parent
    plugin_dir = pyside_dir / "plugins"
    if plugin_dir.is_dir():
        QCoreApplication.setLibraryPaths([str(plugin_dir)])
        os.environ.setdefault("QT_PLUGIN_PATH", str(plugin_dir))

    # 优先使用项目内自带的 FFmpeg（仅在当前程序运行期间生效，不改动系统环境变量）
    tools_dir = PROJECT_ROOT / "tools"
    if tools_dir.is_dir():
        os.environ["PATH"] = str(tools_dir) + os.pathsep + os.environ.get("PATH", "")

    # 把 Whisper 语音模型缓存保存在项目内 cache 文件夹，不塞满 C 盘
    cache_dir = PROJECT_ROOT / "cache"
    cache_dir.mkdir(parents=True, exist_ok=True)
    os.environ["XDG_CACHE_HOME"] = str(cache_dir)

    if str(PROJECT_ROOT) not in sys.path:
        sys.path.insert(0, str(PROJECT_ROOT))
    os.chdir(PROJECT_ROOT)
    return PROJECT_ROOT


def _verify_qml_components() -> tuple[bool, str]:
    """在不弹出打扰窗口的前提下，离线编译校验全部 QML 界面文件是否正常。"""
    os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
    from PySide6.QtCore import QUrl
    from PySide6.QtGui import QGuiApplication
    from PySide6.QtQml import QQmlComponent, QQmlEngine
    from PySide6.QtQuickControls2 import QQuickStyle
    from unipus_helper.paths import QML_DIR

    QQuickStyle.setStyle("Basic")
    _app = QGuiApplication.instance() or QGuiApplication(sys.argv[:1])
    engine = QQmlEngine()
    engine.addImportPath(str(QML_DIR))

    qml_files = sorted(Path(QML_DIR).glob("*.qml"))
    if not qml_files:
        return False, "未找到界面文件目录（unipus_helper/qml 为空）"

    for qml_file in qml_files:
        component = QQmlComponent(engine, QUrl.fromLocalFile(str(qml_file)))
        errors = [err.toString() for err in component.errors()]
        if errors or component.status() != QQmlComponent.Status.Ready:
            return False, f"{qml_file.name} 加载出错: {'; '.join(errors)}"
    return True, f"全部 {len(qml_files)} 个界面组件加载正常"


def run_config_window(auto_close_ms: int | None = None) -> None:
    """打开新版 QML 账号与接口配置窗口。"""
    from PySide6.QtCore import QTimer, QUrl
    from PySide6.QtGui import QGuiApplication
    from PySide6.QtQml import QQmlApplicationEngine
    from PySide6.QtQuickControls2 import QQuickStyle
    from shiboken6 import delete as delete_qt_object
    from unipus_helper.native_ui import ConfigEditor, configure_ui_font
    from unipus_helper.paths import QML_DIR

    QQuickStyle.setStyle("Basic")
    app = QGuiApplication.instance() or QGuiApplication(sys.argv[:1])
    configure_ui_font(app)

    editor = ConfigEditor(PROJECT_ROOT / "config.json", first_run=False)
    engine = QQmlApplicationEngine()
    engine.addImportPath(str(QML_DIR))
    engine.rootContext().setContextProperty("configEditor", editor)
    engine.load(QUrl.fromLocalFile(str(QML_DIR / "ConfigEditor.qml")))
    if not engine.rootObjects():
        raise RuntimeError("配置界面加载失败，请先双击「1_点我一键安装环境.bat」修复依赖。")

    if auto_close_ms is not None:
        QTimer.singleShot(auto_close_ms, app.quit)

    app.exec()
    delete_qt_object(engine)


def run_self_check() -> int:
    """安装完成后的快速验收（验证主程序、界面组件、浏览器与 FFmpeg）。"""
    prepare_environment()
    import UnipusAI_Helper  # noqa: F401
    from unipus_helper.environment_checker import EnvironmentChecker

    print("[验收] 主程序模块导入成功")
    qml_ok, qml_msg = _verify_qml_components()
    print(f"[验收] 桌面界面检查: {qml_msg}")
    if not qml_ok:
        return 1

    checker = EnvironmentChecker()
    env_ok = checker.check_all()
    if not env_ok:
        print("[提示] 环境体检存在待处理项（通常是没装 Edge 浏览器），请看上方提示。")
        return 2
    print("[验收] 全部核心组件验收通过！")
    return 0


def _check_config_safe() -> list[str]:
    """检查 config.json 语法和常见填错，绝不打印任何账号密码或 API Key。"""
    cfg_path = PROJECT_ROOT / "config.json"
    notes: list[str] = []
    if not cfg_path.exists():
        notes.append("ℹ️ 配置文件：尚未创建（正常现象，第一次打开软件后会自动弹出窗口让你填写）")
        return notes

    try:
        data = json.loads(cfg_path.read_text(encoding="utf-8-sig"))
    except Exception as exc:
        notes.append(f"❌ 配置文件 config.json 格式损坏：{exc}")
        notes.append("   → 解决办法：删掉文件夹里的 config.json，重新双击「2_点我打开软件.bat」重新填一遍。")
        return notes

    has_user = bool(str(data.get("username", "")).strip())
    has_pwd = bool(str(data.get("password", "")).strip())
    has_key = bool(str(data.get("api_key", "")).strip())
    base_url = str(data.get("base_url", "")).strip()
    model = str(data.get("model", "")).strip()
    browser = str(data.get("browser", "edge")).strip() or "edge"

    notes.append(f"{'✅' if (has_user and has_pwd) else '⚠️'} U校园账号密码：{'已填写' if (has_user and has_pwd) else '未填完整（打开软件后在左侧「配置」里填）'}")
    notes.append(f"ℹ️ 选用浏览器：{browser}")
    if has_key or base_url or model:
        notes.append(f"ℹ️ AI 接口状态：已填 Key={'是' if has_key else '否'}，接口地址={base_url or '未填'}，模型={model or '未填'}")
        # 拦截小白最高频填错：把 DeepSeek 官网首页当成 API 接口地址
        if "www.deepseek.com" in base_url.lower():
            notes.append("❌ 发现常见填错：你把接口地址填成了 DeepSeek 官网首页！")
            notes.append("   → 请改成：https://api.deepseek.com/v1  （模型填 deepseek-chat）")
        elif base_url and not base_url.startswith(("http://", "https://")):
            notes.append("❌ 接口地址格式不对：必须以 https:// 开头，例如 https://api.deepseek.com/v1")
    else:
        notes.append("ℹ️ AI 大模型：未配置（没关系！客观题会自动用官方答案接口；如果要做作文/主观题再去填 DeepSeek）")
    return notes


def _probe_url(url: str, timeout: int = 6) -> tuple[bool, str]:
    """测试目标网址是否能连通（仅看能否握手，不发敏感信息）。"""
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "UnipusAI-Helper-Doctor"})
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return True, f"通畅（HTTP {resp.status}）"
    except urllib.error.HTTPError as exc:
        # 401/403/404 说明网络其实已经连上服务器，只是接口需要登录或路径不同
        return True, f"网络可达（服务器返回 {exc.code}）"
    except Exception as exc:
        return False, f"连不上（{type(exc).__name__}: {str(exc)[:80]}）"


def run_doctor() -> int:
    """运行面向小白的一键体检，并生成脱敏报告文件方便截图求助。"""
    lines: list[str] = []

    def log(text: str = "") -> None:
        print(text)
        lines.append(text)

    log("=" * 64)
    log("          UnipusAI-Helper 小白一键体检报告（已自动隐藏密码）")
    log("=" * 64)
    log(f"体检时间：{datetime.now().strftime('%Y-%m-%d %H:%M:%S')}")
    log(f"电脑系统：{platform.system()} {platform.release()} ({platform.machine()})")
    log(f"Python 版本：{platform.python_version()}")
    log(f"软件所在位置：{PROJECT_ROOT}")
    log("")

    # 1. 检查是否误在压缩包临时目录运行
    path_lower = str(PROJECT_ROOT).lower()
    if any(mark in path_lower for mark in ("\\appdata\\local\\temp\\", "\\rar$", "\\7zo", "\\temp1_")):
        log("❌ 位置异常：你好像直接在压缩包里打开了程序，没有先解压！")
        log("   → 解决办法：把压缩包右键点「全部解压缩」到桌面或 D 盘，再去新文件夹里运行。")
    else:
        log("✅ 存放位置：正常（已解压到本地硬盘）")

    # 2. 准备环境并检查核心零件
    has_error = False
    try:
        prepare_environment()
        log("✅ 基础运行环境：PySide6 界面库加载正常")
    except Exception as exc:
        has_error = True
        log(f"❌ 基础运行环境加载失败：{exc}")

    # 检查关键 Python 依赖包
    packages = [
        ("PySide6", "桌面窗口界面"),
        ("torch", "本地语音识别底层引擎"),
        ("whisper", "本地音频转文字"),
        ("selenium", "浏览器自动控制"),
        ("openai", "AI 大模型接口"),
        ("edge_tts", "口语配音合成"),
        ("Crypto", "官方答案解密组件"),
        ("requests", "网络请求组件"),
    ]
    missing_pkgs: list[str] = []
    for mod_name, desc in packages:
        try:
            __import__(mod_name)
        except Exception:
            missing_pkgs.append(f"{mod_name}（{desc}）")
    if missing_pkgs:
        has_error = True
        log("❌ 缺少以下零件：" + "、".join(missing_pkgs))
        log("   → 解决办法：重新双击「1_点我一键安装环境.bat」补齐。")
    else:
        log(f"✅ 核心零件：全部 {len(packages)} 项依赖齐全")

    # 3. 检查 QML 界面文件
    if not has_error:
        qml_ok, qml_msg = _verify_qml_components()
        log(f"{'✅' if qml_ok else '❌'} 窗口界面校验：{qml_msg}")
        if not qml_ok:
            has_error = True

    # 4. 检查浏览器与 FFmpeg
    try:
        from unipus_helper.browser import get_spec

        edge_path = get_spec("edge").detect_install_path()
        chrome_path = get_spec("chrome").detect_install_path()
        if edge_path:
            log(f"✅ Edge 浏览器：已检测到（{edge_path}）")
        elif chrome_path:
            log(f"✅ Chrome 浏览器：已检测到（{chrome_path}，请在软件配置里把浏览器改成 chrome）")
        else:
            has_error = True
            log("❌ 浏览器：没找到 Microsoft Edge 或 Google Chrome，请先安装 Edge 浏览器！")
    except Exception as exc:
        has_error = True
        log(f"❌ 浏览器检查出错：{exc}")

    ffmpeg_path = shutil.which("ffmpeg")
    if ffmpeg_path:
        log(f"✅ 语音工具 FFmpeg：就绪（{ffmpeg_path}）")
    else:
        has_error = True
        log("❌ 语音工具 FFmpeg：缺失，请重新双击「1_点我一键安装环境.bat」自动补齐。")

    # 5. 检查配置文件（脱敏）
    log("")
    log("--- 账号与配置检查（不会显示密码和密钥） ---")
    for note in _check_config_safe():
        log(note)

    # 6. 网络连通性检查
    log("")
    log("--- 网络连通性检查 ---")
    ok_u, msg_u = _probe_url("https://ucloud.unipus.cn/")
    log(f"{'✅' if ok_u else '❌'} U校园网站连通性：{msg_u}")
    ok_ds, msg_ds = _probe_url("https://api.deepseek.com/")
    log(f"{'✅' if ok_ds else '⚠️'} DeepSeek 接口连通性：{msg_ds}")

    log("")
    if has_error:
        log("【体检结论】发现需要修复的问题（看上面带 ❌ 的项），按提示处理后再试。")
    else:
        log("【体检结论】🎉 全部核心项目体检通过！可以直接双击「2_点我打开软件.bat」使用。")
    log("=" * 64)

    # 保存脱敏报告，方便小白直接发给朋友排查
    report_path = PROJECT_ROOT / "体检报告_可截图发给朋友.txt"
    try:
        report_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
        print(f"\n（已同步生成脱敏报告：{report_path.name}，不含任何密码，可放心发给朋友求助）")
    except Exception:
        pass
    return 1 if has_error else 0


def explain_common_error(exc: BaseException) -> None:
    """把常见 Python 报错翻译成大白话提示，减少小白恐慌。"""
    msg = f"{type(exc).__name__}: {exc}"
    print("\n" + "!" * 64)
    print("  哎呀，软件启动遇到了一点小问题：")
    print(f"  技术原因：{msg}")
    print("-" * 64)
    if isinstance(exc, ModuleNotFoundError):
        print("  大白话原因：软件还少装了零件。")
        print("  解决办法：关闭这个窗口，重新双击「1_点我一键安装环境.bat」等它装完即可。")
    elif "1114" in msg or "c10.dll" in msg.lower():
        print("  大白话原因：电脑缺少微软运行库（VC++）或被杀毒软件拦住了核心组件。")
        print("  解决办法：安装微软 VC++ 运行库（README 常见问题里有下载链接），并把本文件夹加入杀毒白名单。")
    elif "json" in msg.lower() and "config" in msg.lower():
        print("  大白话原因：配置文件 config.json 里的符号写错了。")
        print("  解决办法：删掉文件夹里的 config.json，再重新双击「2_点我打开软件.bat」。")
    else:
        print("  解决办法：请双击文件夹里的「3_遇到问题点我体检.bat」，把结果截图发给朋友帮你看。")
    print("!" * 64)


def main() -> None:
    """入口调度。"""
    mode = sys.argv[1] if len(sys.argv) > 1 else "main"
    extra_args = sys.argv[2:]

    # 必须在导入 PySide6/Qt 之前先导入 torch，防止 Windows 报 c10.dll WinError 1114
    if mode in ("main", "self-check", "doctor"):
        try:
            import torch  # noqa: F401
        except Exception:
            # doctor 模式允许在缺包的情况下继续汇报具体缺了什么
            if mode != "doctor":
                raise

    if mode == "self-check":
        raise SystemExit(run_self_check())

    if mode == "doctor":
        raise SystemExit(run_doctor())

    if mode == "config":
        prepare_environment()
        run_config_window(auto_close_ms=None)
        return

    if mode == "main":
        try:
            prepare_environment()
            target = str(PROJECT_ROOT / "UnipusAI_Helper.py")
            sys.argv = [target, *extra_args]
            runpy.run_path(target, run_name="__main__")
        except KeyboardInterrupt:
            print("\n已安全停止程序。")
        except SystemExit:
            raise
        except Exception as exc:
            explain_common_error(exc)
            traceback.print_exc()
            raise SystemExit(1)
        return

    raise SystemExit("启动器参数仅支持：main、config、self-check、doctor")


if __name__ == "__main__":
    main()
