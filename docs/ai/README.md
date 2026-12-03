# 给 AI 编码助手的接入约定

这个目录不参与构建，也不随 `pub publish` 发出去（`.pubignore` 已排除）。它是给**用到 `fl_page_lifecycle` 的业务项目**准备的一份 AI 助手约定：放进你的项目，助手改页面生命周期相关代码时就会按正确方式接入，而不是自己臆造 API 或手写一套 `RouteAware` + `isCurrent`。

**本目录要求 fl_page_lifecycle 最低 0.0.6。** 助手开工前先看 `pubspec.lock` 里记的版本号——pub、git、path 三种依赖都会记在那里——0.0.6 或更高就继续，更低则停下问用户。只有文档用到了新版本才有的 API 时，才需要把这个最低版本号往上提。内容跟随本仓库当前的 `lib/` 源码，库的公开 API 变了要同步更新这里。

之所以需要：`fl_page_lifecycle` 是 2026 年 9 月才发布的新包，AI 模型对它没有任何训练先验。实测三个真实需求在没有这份约定时，助手 100% 会编造出 `PageLifecycleMixin`、`onPageShow` / `onPageHide`、`pauseOnOverlay:` 这类不存在的名字，代码一行都编译不过；有了则全部用对。

## 目录内容

```
AGENTS.md                 主文件：版本门禁、注册、页面命名规则、入口选型、resume/pause 判断、时序、全部公开 API 签名、自检
references/
├── sc-page.md            场景：视频音频 / 曝光与停留时长埋点 / 轮询 WebSocket / App 前后台
├── sc-index.md           场景：PageView·TabBarView 懒加载 / 嵌套容器 / onPageIndexChanged / IndexedStack
├── sc-route.md           场景：各路由框架注册位置 / 路由栈批量操作 / 转场动画 / tab 内独立栈 / 监听路由事件
├── sc-arch.md            场景：事件总线 / 局部子树观测 / Controller·ViewModel / 统一埋点 / FlPageTracker 统一出口 / 停留时长统一上报 / 回调里 setState
└── pitfalls.md           排错表（28 条症状 → 原因 → 改法）+ 选型
scripts/
├── check_gate.py         排错用：版本对得上、名字却报未定义时，查装的那份源码与本文差在哪
└── verify_api_names.py   扫 dart 文件：① 不存在的标识符 ② 十几种高频接错方式
```

**分层是为了省上下文**：`AGENTS.md` 常驻助手上下文，只留决策规则和接口签名（约 9 千字），写代码时不必再读别的文件；`references/` 每个文件 2–4 千字，主文件里写明了什么情况下读哪一个，助手一次只读一个。

两个脚本都只依赖 Python，不需要能跑起来的 Flutter 环境。`verify_api_names.py`：

```bash
python3 docs/ai/scripts/verify_api_names.py lib/pages/
```

一次传整个目录（只传单文件会误报项目自己的类）。除了校验名字是否存在，它还查十几种「编译得过、`analyze` 也不报、但回调静默不来」的接错方式（漏注册、observer 实例复用、给普通 Widget 而不是页面接入、Scope 只做一半、开关非常量、漏 `super`、`observeEvent` 位置、全局销毁、叠加入口 mixin、Controller 没转发或签名错…），每条给出原因、改法和文档位置；`--only-diagnose` 只跑这部分。参数顺序、类型仍要靠 `flutter analyze`。已用库自己的 `example/`（14 个文件的真实正确代码）对照测过：0 误报；16 类误用的故障样本 16/16 命中。后加的两条「在 `events` 的监听里等停留事件」「从 `toMap()` 里取 `result` / `arguments`」各用正反样本验证过：误用命中，改成正确写法后不再报。

## 怎么放进你的项目

整个目录复制过去，然后在项目根 `AGENTS.md` 里加一行指针：

```markdown
## Flutter 页面生命周期
本项目用 fl_page_lifecycle 处理页面可见性、App 前后台，以及页面切换与停留时长的统一上报。改动涉及这些时，
先读 `docs/ai/fl_page_lifecycle/AGENTS.md`。
```

保持目录结构完整——主文件里指向 `references/` 的是相对路径。

## 哪些工具会读

`AGENTS.md` 是目前的跨工具事实标准，OpenAI Codex、Cursor、Zed、Jules、Aider 等会自动读取项目根目录的这个文件。用别的约定的工具，内容不用改，换文件名/位置即可：

| 工具 | 放这里 |
|---|---|
| Claude Code / Cowork | `CLAUDE.md`，或装成 skill（本仓库 `.claude/skills/fl-page-lifecycle/`） |
| Cursor | `.cursor/rules/fl-page-lifecycle.mdc`，加 `description` / `globs: ["**/*.dart"]` 前言 |
| GitHub Copilot | `.github/copilot-instructions.md` |
| Windsurf | `.windsurf/rules/fl-page-lifecycle.md` |
| Cline | `.clinerules/fl-page-lifecycle.md` |
| Gemini CLI | `GEMINI.md` |

## 维护

内容都照 `lib/` 源码核对过，包括每个回调的精确签名。**改了库的公开 API 就要同步改这里**，尤其 `AGENTS.md` 第 7 节的接口签名——它的价值全部建立在名字和签名对得上源码之上。新增一块能力时，还要在 `check_gate.py` 的 `FEATURES` 里加一组对应的名字，装着旧版的项目才会被正确提示「这一块不可用」。
