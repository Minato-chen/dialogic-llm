# dialogic-llm

纯 GDScript 实现的 **Dialogic 2**（Godot 4.x）本地轻量大模型扩展插件，自动托管 `llama-server`（`llama.cpp`）生命周期，也支持接入外部 OpenAI 兼容 HTTP 服务（如 Ollama、vLLM 或远程 API）。

> 本仓库仅包含独立插件本体 `addons/dialogic_additions/DialogicLLM/`，**不包含 Dialogic 2 原版源码与 GGUF 模型权重**，可直接安装到已有 Dialogic 2 的项目中。

## 核心特性

- **零侵入 Dialogic 2 核心**：严格遵循 Dialogic 2 `DialogicIndexer` 扩展规范（`res://addons/dialogic_additions/DialogicLLM/index.gd`），无需改动 `addons/dialogic/`，也不需要额外启用 Godot 插件；删除该目录即可无痕卸载。
- **默认关闭 + 优雅降级 + 按需懒启动**：默认关闭以保证传统预设对话零性能开销；无模型、低配设备或服务异常时自动回退至预设兜底台词；GPU 启动失败自动降级纯 CPU（`--gpu-layers 0`），关闭游戏自动清理子进程。支持开启 **`按需懒启动`**（`lazy_start`），配合 `LLMChat.warm_up()` / `unload_server()` 在进出场景时按需加载与释放内存。
- **统一三层约束体系（Global → Group → Character）**：
  - 全局约束、角色分组（单组归属）、单个角色全部采用统一结构：**总体设定（纯文本）+ 自定义词条列表 + 结束语**，并支持 `{Dialogic 变量}` 实时替换。
  - 同名词条按「角色 > 分组 > 全局」自动覆盖；空值骨架词条不污染 Prompt 也不覆盖上层。
  - 支持单个角色按需覆盖生成参数（`max_tokens`、`temperature`、`default_max_turns`、`max_history_turns`）。
- **可视化编辑器与工作流**：
  - Dialogic 顶栏独立 **`LLM`** 工作台：文件夹树导航（支持拖拽角色跨组移动）、全高分页编辑与 72% 专注放大弹窗、模板系统（安全补全缺失词条 / 覆盖套用 / 骨架另存 / JSON 导入导出）、继承约束查看、Prompt 预览与 Token 估算，以及多轮沙盒试聊。
  - 与原生 **`Character`** 面板双向联动：`Character` 侧边栏展示紧凑摘要卡与所属分组下拉框，一键直达 `LLM` 面板编辑或试聊；保存时仅合并写入 `group` 字段，避免双入口互相覆盖。
- **可控流式协议与对话护栏**：
  - 支持 `llama.cpp` 动态 GBNF 强约束第一行 `[CONTINUE|立绘名]` / `[END|立绘名]`，正文按 UTF-8 安全 SSE 流式输出并自动切换角色立绘。
  - 输入字数上限、回复 Token 上限、最大轮数上限、历史记忆滑窗、防小模型误退守卫，以及随时可用的硬退出按钮与 `Esc` 快捷键；支持通过 `dialogic_llm/input_bar_scene_path` 替换为自定义风格输入条场景。
- **隐私与安全**：外部服务 API Key 仅保存于本机 `user://dialogic_llm/user_settings.cfg`，不会明文写入 `project.godot`；模型输出渲染前自动转义 BBCode。
- **剧情动态事实注入**：通过 `[llm_fact]` 事件在剧情推进时动态增删/覆盖世界、分组或角色级词条，并自动随 Dialogic 存档系统保存与读取。

## 安装方式

### 前置依赖
- **Godot 4.x**（已在 Godot 4.7.2 验证）
- **Dialogic 2**（已安装并启用在 `res://addons/dialogic/`）
- **推理后端二选一**：
  - **推荐（自动托管）**：安装或随游戏附带 [`llama.cpp`](https://github.com/ggml-org/llama.cpp) 的 `llama-server` 可执行文件，并准备一个本地 `.gguf` 模型（例如 `Qwen2.5-3B-Instruct Q4_K_M`）。
  - **外部 HTTP 服务**：任意 OpenAI 兼容接口（如 Ollama、手动运行的 `llama-server`、vLLM 等）。

### 安装步骤
1. 下载或克隆本仓库，将 `addons/dialogic_additions/DialogicLLM/` 复制到你项目的 `addons/dialogic_additions/DialogicLLM/` 路径下（与 Dialogic 默认的 `dialogic/extensions_folder` 一致）。
2. 在 Godot 中重新加载项目（`Project -> Reload Current Project`）。
3. 打开 Dialogic 编辑器，顶部标签栏将自动出现 **`LLM`** 选项卡，Timeline 事件列表将新增 **`LLM Free Chat`**（`[llm_chat]`）与 **`LLM Update Fact`**（`[llm_fact]`）。

## 快速上手

1. **配置模型与后端**：进入 Dialogic 顶部 **`LLM`** 选项卡 → 点击 **`参数设置`**，选择 GGUF 模型路径（或切换到外部 HTTP 模式填写 URL / 模型名 / API Key，API Key 仅保存在本机 `user://dialogic_llm/user_settings.cfg`），开启顶部总开关。
   - 如需节省内存，可在「高级推理参数」中勾选 **按需懒启动**，或在场景切换脚本中调用 `Dialogic.get_subsystem("LLMChat").warm_up()` / `unload_server()`。
   - 如需替换游戏美术风格的输入条，可在「高级推理参数」中填写 **自定义输入条场景**（需提供与内置 `llm_chat_input_bar.gd` 相同的信号与方法）。
2. **编写三层约束**：
   - 在 **全局约束** 填写所有 NPC 共享的世界观、语言风格与默认结束语。
   - 在左侧树新建 **角色分组**，将同类型 NPC 拖入对应分组文件夹共享设定。
   - 选中具体 `.dch` 角色填写个性词条或套用模板，切换到 **`试聊`** 页签即可在编辑器内多轮测试。
3. **在 Timeline 中接入**：
   - 在剧情里插入 `[llm_chat]` 事件（可作为重要 NPC 的“随便聊聊”分支，或路人 NPC 的主对话，并填写关闭 LLM 时的兜底台词 `fallback`）。
   - 关键事件触发后插入 `[llm_fact]`，动态更新世界/分组/角色词条，让 NPC 在不同剧情阶段掌握新情报。

## 打包导出说明

由于导出的 `.pck` 无法被外部原生进程 `llama-server` 直接读取，发布正式版时可将可执行文件与 `.gguf` 模型放在游戏目录外侧，插件会自动探测：

- **`llama-server` 自动搜索顺序**：显式配置路径 → `<exe_dir>/llm/<platform>/llama-server` → `<exe_dir>/llm/llama-server` → `user://dialogic_llm/bin/` → 系统 PATH（macOS/Linux）。
- **`.gguf` 模型自动回退顺序**（当 `res://models/...` 在导出包中磁盘不可见时）：`<exe_dir>/models/<文件名>` → `<exe_dir>/../Resources/models/<文件名>`（macOS `.app`）→ `user://dialogic_llm/models/<文件名>`。

## 目录结构

```text
addons/dialogic_additions/DialogicLLM/
├── index.gd                        # DialogicIndexer 扩展注册入口
├── core/                           # 零 Dialogic 依赖的纯 Godot 4 核心引擎
│   ├── llm_config.gd               # 配置、三层数据模型、模板与导出路径发现
│   ├── prompt_composer.gd          # 三层 Prompt 组装、变量解析与 GBNF 生成
│   ├── stream_protocol_parser.gd   # [CONTINUE|portrait]/[END|portrait] 流式解析
│   ├── llama_http_client.gd        # 非阻塞 UTF-8 安全 SSE 客户端
│   └── llama_process_manager.gd    # llama-server 托管、健康探测与 GPU→CPU 回退
├── dialogic/                       # Dialogic 2 运行时桥接层
│   ├── subsystem_llm_chat.gd       # LLMChat 子系统（存档状态、暂停联动、会话控制）
│   ├── event_llm_chat.gd           # [llm_chat] 自由对话事件
│   ├── event_llm_fact.gd           # [llm_fact] 动态事实更新事件
│   └── ui/                         # 玩家自由对话浮动输入条
└── editor/                         # Dialogic 编辑器集成
    ├── llm_editor.tscn/.gd         # 顶栏 LLM 工作台（树导航、模板管理、沙盒试聊）
    ├── constraint_block_editor.*   # 全局/分组/角色复用约束块组件
    ├── character_section_llm.*     # Character 面板紧凑摘要卡与快捷跳转
    └── settings_llm_chat.*         # Dialogic Settings 概览与快捷入口
```

## 开源协议

[MIT License](LICENSE)
