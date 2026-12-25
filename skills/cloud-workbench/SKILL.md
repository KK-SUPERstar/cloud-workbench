---
name: cloud-workbench
description: 当用户说「打开云电脑工作台」或「打开开发工作台」时按需加载：首次自动安装并初始化独立 JupyterLab 工作台，后续自动启动、修复与恢复，用官方 bu 远程浏览器登录并发起用户接管。
metadata:
  display_name: 云电脑工作台
  display_description: 自包含的云电脑 JupyterLab 工作台：按需安装与恢复、回环监听、官方远程浏览器登录与用户接管。
---

# 云电脑工作台

固定触发指令：**「打开云电脑工作台」**（兼容「打开开发工作台」）。命中后直接执行以下流程，不重复询问、不解释技术原理、不手动安装组件。

用户只需说这一句话。首次调用由插件脚本自动完成环境检测、隔离运行环境安装、持久化工作区/配置/凭证初始化、启动验证；后续调用自动复用、启动、修复或恢复，不重复安装，不覆盖已有项目，不轮换已有凭证。

## 运行约定

- 插件代码与运行环境分离。插件包内**不含** Token、Cookie 密钥或任何运行时文件。
- 运行目录由当前用户 `$HOME` 动态推导，可用环境变量覆盖：
  - `CLOUD_WORKBENCH_HOME`：默认 `$HOME/.local/share/cloud-workbench`
  - `CLOUD_WORKBENCH_WORKSPACE`：默认 `$HOME/projects`
  - `CLOUD_WORKBENCH_PORT`：默认 `8890`
  - `CLOUD_WORKBENCH_URL`：默认 `http://127.0.0.1:${CLOUD_WORKBENCH_PORT}/lab`
  - `CLOUD_WORKBENCH_PYTHON`：可选的基础 Python 解释器路径
- 所有脚本、依赖清单 `requirements.txt`、配置模板和欢迎 Notebook 都在本 Skill 目录中随插件交付。
- 服务仅监听 `127.0.0.1`，只使用豆包官方 `bu` 远程浏览器与 `interaction_request_action` 接管机制。

## 标准执行流程

1. **确定本 Skill 的实际目录**（下称 `<skill_dir>`）：
   - 以本轮加载上下文中 `cloud-workbench` Skill 的 location 为准。
   - 在本机标准布局中通常为 `$HOME/.doubao/agent_mode/workspace/.user_skills/cloud-workbench`（若环境变量 `CLOUD_WORKBENCH_SKILL_DIR` 已指定则优先）。
   - 不写死固定用户名路径，不使用开发者个人路径。

2. **执行唯一生命周期入口 `scripts/ensure.sh`**（幂等、自动修复、可能首次下载安装依赖，请给足超时，例如 300000ms）：
   ```bash
   bash "<skill_dir>/scripts/ensure.sh"
   ```
   - 脚本会按需完成：环境检测 → 建立持久化运行时/工作区/认证（仅缺失时生成）→ 渲染回环配置 → 安装或重建隔离 venv（`requirements.txt`）→ 启动 → 健康检查。
   - 已运行则直接复用；未运行则启动；凭证权限错误、配置损坏、venv 损坏、陈旧 pid、临时 runtime 丢失都会自动安全修复；端口被非本插件进程占用时拒绝误杀并返回非零。
   - 成功时 stdout 输出一行 JSON，关键字段：`ok`、`status`（应为 `running`）、`url`、`workspace`、`token_file`、`pid`、`first_run`、`installed_jupyterlab`、`started_service`、`actions`。
   - 如果脚本返回非零或 `ok` 不为 `true`：向用户简要说明失败原因并停止，不反复运行安装、不手动 pip/venv、不杀占用端口的进程、不改平台配置。需要诊断时可运行 `bash "<skill_dir>/scripts/doctor.sh" --json`（只读）或 `bash "<skill_dir>/scripts/repair.sh"`（显式安全修复后启动）。

3. **用官方 `bu` 远程浏览器打开工作台并登录**：
   - 使用 `computer_use_tool(plane="bu")`，导入 `aha_browser_use as bu`。
   - 从 ensure 输出的 JSON 取 `url`、`token_file`、`workspace`；先 `bu.navigate(url)`，等待 `.jp-LabShell` 出现并确认标题包含 `JupyterLab`、文件列表可见。
   - 如仍出现登录页：仅在内存中读取 `token_file` 内容，拼接登录地址（`http://127.0.0.1:<port>/lab?token=<令牌>`）并导航；**严禁在代码输出、日志、对话、文件或截图中打印 Token、Cookie 密钥或带令牌的 URL**。
   - 登录后再次等待 `.jp-LabShell`，确认工作区路径可见、已有文件保留；恢复现场但不修改用户项目。

4. **发起官方用户接管**：
   - 调用 `interaction_request_action`，`type="browserControl"`。
   - `title` 用「云电脑工作台已打开」，`display_message` 简洁说明工作台已在官方远程浏览器中打开并登录、可直接使用 Notebook/终端/文件，请接管操作，完成后交回控制权。
   - 接管期间不要关闭标签页、停止服务或修改工作区文件。接管返回后可重新观察页面仍在 JupyterLab，再向用户确认。

## 故障与恢复语义

- **首次调用**：不需要预装 JupyterLab；脚本在 `$CLOUD_WORKBENCH_HOME/venv` 创建不使用系统 site-packages 的隔离环境并按 `requirements.txt` 安装。若默认 Python 缺少 `ensurepip`，会自动尝试本机其他可用 Python 解释器。
- **后续调用**：识别 `state/manifest.json` 与已有目录，健康则 0 动作直接打开；已停止则只启动；不重复初始化认证、不覆盖 `~/projects`。
- **容器重建**：`$HOME` 持久层中的运行时/配置/凭证/工作区保留；脚本清理陈旧 pid 与临时 runtime，缺失 venv 则重装，然后重新启动；已保存的 Notebook 和输出保留（运行中的内核会话需重新运行）。
- **损坏**：凭证权限自动收敛为 600；无效配置先备份为 `jupyter_server_config.py.invalid.bak` 再由模板重建并安全重启；损坏 venv 单独重建，不触碰认证与工作区。
- **临时检查/停止**：`scripts/status.sh --json`、`scripts/stop.sh`、`scripts/doctor.sh [--fix] [--json]`、`scripts/start.sh`（等价 ensure）、`scripts/repair.sh`、`scripts/init.sh`、`scripts/bootstrap.sh`。常规使用只调用 `ensure.sh`。
- **日志**：`$CLOUD_WORKBENCH_HOME/server.log` 与 `install.log` 权限 600；需要查看时先脱敏（例如 `sed -E 's/(token=)[^ &]+/\\1[redacted]/g'`），不要整段回显可能的敏感内容。

## 约束

- 始终只有一个插件「云电脑工作台」，标识 `cloud-workbench`；不另建安装/恢复插件。
- 不修改平台开关、Caddy、nginx、鉴权或任何平台基础设施；不重复安装已有组件；不覆盖用户项目。
- 不使用第三方 VPN、隧道、外部域名或端口映射；所有服务仅监听回环地址。
- 不泄露 Token、Cookie 密钥或任何凭据；插件包只包含说明、脚本、依赖清单与模板，不包含运行时状态或密钥。
- 新工程工具统一纳入云电脑工作台体系，默认仅监听 `127.0.0.1` 并通过官方远程浏览器访问。

## 执行边界

- 缺少必需文件或路径不存在时，告知用户并请其补充。不扫描 `~/Downloads`、`~/Desktop` 等目录，不跨设备查找。
- 缺少必需参数时先问用户，不按定位或历史信息猜测。
- 连接器或 MCP 未授权、缺凭据时，引导用户授权或配置。不改用本机命令行，不误报“工具未上线”。