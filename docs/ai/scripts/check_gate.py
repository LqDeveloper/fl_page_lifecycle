#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""fl_page_lifecycle 的接入门禁：项目里装的那一份，能不能按这份文档来用。

为什么不看版本号：业务项目可能通过 pub、git 或 path 依赖本库，后两种没有可比的
版本号（git 依赖的 pubspec 版本可以几个月不变，源码却一直在动）。所以这里看的是
**实际解析到的那份源码**——`.dart_tool/package_config.json` 指向哪，就查哪，
三种依赖方式走的是同一条路径。

查什么：文档里写的 API 在那份源码里是否真的存在。分两档：

- 核心 API（生命周期 mixin、观察者、Scope……）缺了 → 不兼容，别按文档写；
- 后加的能力（FlPageTracker、停留时长、子页名字）缺了 → 其余照常可用，只是这几样不能用。

只校验一次：结果连同源码指纹写进 `.dart_tool/fl_page_lifecycle_gate.json`。之后
再跑，指纹没变就直接复用上次的结论（毫秒级，不重新解析）；依赖一旦更新——
`pub upgrade`、git ref 变了、path 依赖的源码被改了——指纹就变，自动重新校验。
这份文档自己的 API 清单变了也会重验。`.dart_tool/` 本来就不进版本库，
所以缓存是每台机器各自的，不会把别人的结论带过来。

用法：
    python3 check_gate.py [项目目录]     # 默认当前目录，会向上找 pubspec.yaml
    python3 check_gate.py --force       # 忽略缓存，强制重新校验
    python3 check_gate.py --json        # 机器可读输出

退出码：0 = 可用（可能带「以下能力不可用」的限制，照着输出办）
        1 = 没装，或装了但还没 `flutter pub get`
        2 = 装的那一份与本文档不兼容（缺核心 API），以它的源码为准
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path
from urllib.parse import unquote, urlparse

PACKAGE = "fl_page_lifecycle"
STAMP_NAME = "fl_page_lifecycle_gate.json"

# ---------------------------------------------------------------- 文档依赖的 API
#
# 维护提示：这两份清单要跟着文档走。文档第 7 节新增了哪一块能力，就在 FEATURES 里
# 加一组；CORE 只放「没有它整份文档都不成立」的名字，别把后加的能力塞进来——
# 那会让装着旧版的项目被整个挡在门外，而它们本来能正常用其余部分。

CORE_TYPES = [
    "FlPageLifecycleMixin", "FlRouteObserver", "FlRouteObserverProxy",
    "FlPageIndexScope", "FlPageLifecycleView", "FlPageControllerMixin",
    "FlLifecycleState", "FlLifecycleManager",
    "FlPageRouteMixin", "FlAppLifecycleMixin", "FlAnimationLifecycleMixin",
    "FlStateEventBusMixin", "FlGlobalEventBus",
]
CORE_MEMBERS = [
    "observePageIndex", "observeAppLifecycle", "isPageAppeared", "isPageResumed",
    "onPageStart", "onPageResume", "onPagePause", "onPageStop",
    "onLifecycleStateChanged", "wrapChildren", "wrapItemBuilder",
]

FEATURES = [
    {
        "key": "tracker",
        "title": "页面切换统一出口 FlPageTracker（主文件第 7 节、sc-arch.md §18、sc-route.md §19）",
        "types": [
            "FlPageTracker", "FlPageEvent", "FlRouteChangeEvent", "FlPageRouteChangeEvent", "FlPopupRouteChangeEvent", "FlPageIndexChangeEvent",
            "FlRouteInfo", "FlIndexedPageInfo", "FlPageKind", "FlRouteAction",
        ],
        "members": ["routeNameResolver", "routeKindResolver", "routeOnTop", "emit"],
    },
    {
        "key": "route_result",
        "title": "路由事件的返回值 FlRouteChangeEvent.result（主文件第 7 节、sc-route.md §19）",
        "types": ["FlRouteChangeEvent"],
        "members": ["result"],
    },
    {
        "key": "stay",
        "title": "停留时长 FlPageStayEvent（主文件第 7 节、sc-arch.md §20）",
        "types": [
            "FlTrackEvent", "FlPageStayEvent", "FlRouteStayEvent", "FlPageRouteStayEvent", "FlPopupRouteStayEvent",
            "FlPageIndexStayEvent", "FlPageStayEndReason",
        ],
        "members": ["debugStayClock", "debugResetStays", "changeEventsEnabled", "stayEventsEnabled"],
    },
    {
        "key": "page_names",
        "title": "子页名字：wrapChildren(names:) / wrapItemBuilder(nameBuilder:) / pageName",
        "types": [],
        "members": ["pageName", "pagePath", "nameBuilder", "pathBuilder", "containerName"],
    },
]


def _api_digest() -> str:
    """文档 API 清单的指纹：清单改了，旧缓存就不再作数。"""
    # 末尾的数字是校验逻辑的版本：逻辑改了（如 2 = 开始跟进 `part` 文件）就加一，
    # 让旧逻辑写下的缓存失效。
    blob = json.dumps([CORE_TYPES, CORE_MEMBERS, FEATURES, 2], ensure_ascii=False, sort_keys=True)
    return hashlib.sha256(blob.encode("utf-8")).hexdigest()[:16]


# ---------------------------------------------------------------- 找到装的那一份


def find_project_root(start: Path) -> Path | None:
    for d in [start, *start.parents]:
        if (d / "pubspec.yaml").is_file():
            return d
    return None


def declared_in_pubspec(root: Path) -> bool:
    """pubspec.yaml 里有没有声明这个依赖（任何写法）。只用于给出准确的提示。"""
    try:
        text = (root / "pubspec.yaml").read_text(encoding="utf-8")
    except OSError:
        return False
    return re.search(rf"^\s+{PACKAGE}\s*:", text, re.MULTILINE) is not None


def resolve_package_root(root: Path) -> tuple[Path | None, str]:
    """返回 (包根目录, 说明)。包根目录为 None 时，说明里是原因。"""
    config = root / ".dart_tool" / "package_config.json"
    if not config.is_file():
        return None, "no_package_config"
    try:
        data = json.loads(config.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None, "bad_package_config"
    for pkg in data.get("packages", []):
        if pkg.get("name") != PACKAGE:
            continue
        uri = pkg.get("rootUri", "")
        if uri.startswith("file:"):
            path = Path(unquote(urlparse(uri).path))
            # Windows 的 file:///C:/... 解析出来是 /C:/...
            if re.match(r"^/[A-Za-z]:", str(path).replace("\\", "/")):
                path = Path(str(path)[1:])
        else:
            # 相对路径是相对 package_config.json 所在目录（.dart_tool/）的。
            path = (config.parent / unquote(uri)).resolve()
        return path, uri
    return None, "not_in_package_config"


def source_kind(pkg_root: Path, uri: str) -> str:
    """pub / git / path。只用于展示，校验逻辑不区分。"""
    parts = pkg_root.as_posix().lower()
    in_pub_cache = "pub-cache" in parts or "pub/cache" in parts
    if in_pub_cache and "/hosted/" in parts:
        return "pub"
    if in_pub_cache and "/git/" in parts:
        return "git"
    return "path"


def installed_version(pkg_root: Path) -> str | None:
    try:
        text = (pkg_root / "pubspec.yaml").read_text(encoding="utf-8")
    except OSError:
        return None
    m = re.search(r"^version:\s*(\S+)", text, re.MULTILINE)
    return m.group(1) if m else None


# ---------------------------------------------------------------- 指纹与校验


def exported_files(lib_dir: Path) -> list[Path]:
    entry = lib_dir / f"{PACKAGE}.dart"
    files = [entry]
    try:
        text = entry.read_text(encoding="utf-8")
    except OSError:
        return []
    for m in re.finditer(r"export\s+'([^']+)'", text):
        f = lib_dir / m.group(1)
        if f.is_file():
            files.append(f)
            files.extend(_part_files(f))
    return files


def _part_files(f: Path) -> list[Path]:
    """[f] 用 `part '...'` 拆出去的文件：它们与 [f] 是同一个库，声明同样随它导出。"""
    try:
        text = f.read_text(encoding="utf-8")
    except OSError:
        return []
    parts = (f.parent / m.group(1) for m in re.finditer(r"^part\s+'([^']+)'\s*;", text, re.M))
    return [p for p in parts if p.is_file()]


def fingerprint(lib_dir: Path) -> str:
    """装的那份源码的内容指纹，覆盖 lib/ 下全部 dart 文件。

    用内容而不是版本号 / 锁文件：path 依赖改了源码锁文件不会变，git 依赖换了
    ref 版本号也可能不变，只有内容是三种依赖方式下都靠得住的判据。
    二十几个文件，耗时是毫秒级。
    """
    h = hashlib.sha256()
    h.update(_api_digest().encode())
    for f in sorted(lib_dir.rglob("*.dart")):
        h.update(f.relative_to(lib_dir).as_posix().encode())
        h.update(b"\0")
        try:
            h.update(f.read_bytes())
        except OSError:
            h.update(b"<unreadable>")
        h.update(b"\0")
    return h.hexdigest()


def verify(lib_dir: Path) -> dict:
    files = exported_files(lib_dir)
    if not files:
        return {"status": "incompatible", "missing_core": [f"lib/{PACKAGE}.dart"], "missing_features": []}
    source = "\n".join(f.read_text(encoding="utf-8", errors="replace") for f in files)

    types = {
        m.group(1)
        for m in re.finditer(r"\b(?:mixin|class|typedef|enum)\s+([A-Za-z0-9_]+)", source)
    }

    def has_member(name: str) -> bool:
        return re.search(rf"\b{re.escape(name)}\b", source) is not None

    missing_core = [t for t in CORE_TYPES if t not in types]
    missing_core += [m for m in CORE_MEMBERS if not has_member(m)]

    missing_features = []
    for feature in FEATURES:
        lacking = [t for t in feature["types"] if t not in types]
        lacking += [m for m in feature["members"] if not has_member(m)]
        if lacking:
            missing_features.append({"key": feature["key"], "title": feature["title"], "missing": lacking})

    if missing_core:
        status = "incompatible"
    elif missing_features:
        status = "limited"
    else:
        status = "ok"
    return {"status": status, "missing_core": missing_core, "missing_features": missing_features}


# ---------------------------------------------------------------- 输出


def render(result: dict) -> str:
    lines: list[str] = []
    status = result["status"]
    where = f"{result.get('source', '?')} 依赖"
    if result.get("version"):
        where += f"，pubspec 版本 {result['version']}"
    cached = "（沿用上次校验结果，依赖未变）" if result.get("cached") else "（已重新校验）"

    if status == "not_installed":
        lines.append(f"❌ 项目里没有 {PACKAGE} 这个依赖。")
        lines.append("   停下问用户要不要加，别自己装。加法由用户定：")
        lines.append(f"     flutter pub add {PACKAGE}")
        lines.append("     或在 pubspec.yaml 里写 git / path 依赖，然后 flutter pub get")
    elif status == "needs_pub_get":
        lines.append(f"❌ pubspec.yaml 里声明了 {PACKAGE}，但还没解析出来（{result['detail']}）。")
        lines.append("   请用户先跑一次 flutter pub get，再重新执行本脚本。")
    elif status == "incompatible":
        lines.append(f"❌ 装的这一份与本文档不兼容 {cached}")
        lines.append(f"   来源：{where}")
        lines.append(f"   位置：{result['root']}")
        lines.append("   缺少文档依赖的核心 API：" + "、".join(result["missing_core"]))
        lines.append("   别按本文档的签名写。读上面那个目录里的源码，以它为准，并告诉用户版本对不上。")
    else:
        if status == "ok" and result.get("cached"):
            # 最常见的情况：依赖没变、上次已通过。一行说完，不占上下文。
            return f"✅ {PACKAGE} 可用（{where}，依赖未变，沿用上次校验）"
        mark = "✅" if status == "ok" else "⚠️"
        head = "可以按本文档使用" if status == "ok" else "可以使用，但有限制"
        lines.append(f"{mark} {PACKAGE} {head} {cached}")
        lines.append(f"   来源：{where}")
        lines.append(f"   位置：{result['root']}")
        for feature in result.get("missing_features", []):
            lines.append(f"   ✗ 不可用：{feature['title']}")
            lines.append("       装的这一份里没有：" + "、".join(feature["missing"]))
        if status == "limited":
            lines.append("   上面标 ✗ 的能力别用；用户确实需要时，告诉他要先升级这个依赖。其余照文档来。")
    return "\n".join(lines)


EXIT_CODES = {"ok": 0, "limited": 0, "not_installed": 1, "needs_pub_get": 1, "incompatible": 2}


def main() -> int:
    ap = argparse.ArgumentParser(description=f"{PACKAGE} 接入门禁")
    ap.add_argument("project", nargs="?", default=".", help="项目目录，默认当前目录")
    ap.add_argument("--force", action="store_true", help="忽略缓存，强制重新校验")
    ap.add_argument("--json", action="store_true", help="输出 JSON")
    args = ap.parse_args()

    start = Path(args.project).resolve()
    root = find_project_root(start)
    if root is None:
        print(f"在 {start} 及其上级目录里找不到 pubspec.yaml，这不是一个 Dart / Flutter 项目。", file=sys.stderr)
        return 1

    pkg_root, detail = resolve_package_root(root)
    if pkg_root is None or not (pkg_root / "lib").is_dir():
        declared = declared_in_pubspec(root)
        result = {
            "status": "needs_pub_get" if declared else "not_installed",
            "detail": {
                "no_package_config": "没有 .dart_tool/package_config.json",
                "bad_package_config": ".dart_tool/package_config.json 读不了",
                "not_in_package_config": "package_config.json 里还没有它",
            }.get(detail, "解析到的目录不存在"),
        }
    else:
        lib_dir = pkg_root / "lib"
        stamp_path = root / ".dart_tool" / STAMP_NAME
        fp = fingerprint(lib_dir)

        result = None
        if not args.force and stamp_path.is_file():
            try:
                stamp = json.loads(stamp_path.read_text(encoding="utf-8"))
                if stamp.get("fingerprint") == fp:
                    result = stamp["result"]
                    result["cached"] = True
            except (OSError, ValueError, KeyError):
                result = None  # 缓存坏了就当没有，重新校验

        if result is None:
            result = verify(lib_dir)
            result.update(
                root=str(pkg_root),
                source=source_kind(pkg_root, detail),
                version=installed_version(pkg_root),
            )
            try:
                stamp_path.write_text(
                    json.dumps({"fingerprint": fp, "result": result}, ensure_ascii=False, indent=2),
                    encoding="utf-8",
                )
            except OSError:
                pass  # 写不了缓存不影响本次结论，只是下次还得重验
            result["cached"] = False

    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(render(result))
    return EXIT_CODES[result["status"]]


if __name__ == "__main__":
    sys.exit(main())
