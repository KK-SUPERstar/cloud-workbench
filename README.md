# 云电脑工作台（cloud-workbench）v2.0.0

面向所有豆包云电脑用户的自包含、开箱即用原生插件。随包提供按需加载的业务 Skill、隔离运行环境安装器、配置模板、生命周期与修复脚本。插件包内**不包含**任何 Token、Cookie 密钥、运行时目录或个人配置；运行环境完全位于当前用户 `$HOME` 下，与插件代码分离，可独立升级。

## 固定信息

- 展示名称：`云电脑工作台`
- 插件标识：`cloud-workbench`
- 触发指令：`打开云电脑工作台`（兼容 `打开开发工作台`）
- 随包 Skill：`skills/cloud-workbench/SKILL.md`
- 发布包版本：`2.0.0`（原生插件资源 ID 与平台版本由同一插件工程升级，不另建插件）

## 用户只需一个动作

说一句 **「打开云电脑工作台」**。Skill 按需加载后执行 `scripts/ensure.sh`：

- **首次调用**：自动检测环境 → 在 `$HOME/.local/share/cloud-workbench` 建立持久化运行时 → 建立 `$HOME/projects` 工作区（仅空工作区写入 `welcome.ipynb`）→ 生成当前用户独立的 Token 与 Cookie 密钥（600）→ 渲染仅监听 `127.0.0.1` 的配置 → 创建独立 venv 并按 `requirements.txt` 安装 JupyterLab 4.4.5 及内核依赖（不读取系统已安装 JupyterLab）→ 启动并验证 → 用官方 `bu` 浏览器打开、登录，并发起 `browserControl` 用户接管。
- **后续调用**：识别已部署环境；健康则零改动直接打开；已停止则自动启动；权限错误、配置损坏、venv 损坏、陈旧 pid、临时 runtime 丢失自动安全修复；不重复安装、不轮换已有凭证、不覆盖用户项目。
- **容器重建**：`$HOME` 持久层中的运行时、凭证、配置与工作区保留；脚本自动清理陈旧 pid，恢复缺失组件并重启服务。

## 架构

```text
插件包（版本化、可导出/恢复，不含密钥）
└── skills/cloud-workbench/
    ├── SKILL.md                       # 按需加载的触发与浏览器接管流程
    ├── requirements.txt               # 隔离运行时依赖清单
    ├── templates/
    │   ├── jupyter_server_config.py.tmpl
    │   └── welcome.ipynb
    ├── references/recovery.md
    └── scripts/
        ├── lib.sh                     # 动态路径、布局、认证、配置、venv、启停、健康检查
        ├── ensure.sh                  # 唯一常规入口：安装/初始化/启动/修复/恢复 + JSON 输出
        ├── bootstrap.sh               # 仅安装/重建隔离 venv（多 Python 回退）
        ├── init.sh                    # 初始化布局/工作区/凭证/配置（只补缺失，不轮换）
        ├── start.sh                   # ensure 别名
        ├── stop.sh                    # 仅停止自己的 JupyterLab 进程
        ├── status.sh                  # 只读状态（支持 --json）
        ├── doctor.sh                  # 诊断与 --fix 安全修复
        ├── repair.sh                  # doctor --fix + ensure
        └── workbench-ensure.sh        # 旧入口兼容别名

当前用户运行环境（独立于插件代码，仅用户可读，不随包分发）
└── $HOME/
    ├── projects/                      # 持久化工作区（已有内容永不覆盖）
    └── .local/share/cloud-workbench/
        ├── venv/                      # 隔离 JupyterLab 运行时（无系统 site-packages）
        ├── config/jupyter_server_config.py
        ├── config/jupyter_cookie_secret   # 600，首次生成后不轮换
        ├── token                          # 600，首次生成后不轮换
        ├── data/ state/manifest.json
        ├── server.log / server.pid / install.log
        └── ...
```

所有路径由 `$HOME` 推导，可用环境变量覆盖：`CLOUD_WORKBENCH_HOME`、`CLOUD_WORKBENCH_WORKSPACE`、`CLOUD_WORKBENCH_PORT`、`CLOUD_WORKBENCH_URL`、`CLOUD_WORKBENCH_PYTHON`、`CLOUD_WORKBENCH_RUNTIME_DIR`。

### 安全与边界

- 服务仅绑定 `127.0.0.1`，`allow_remote_access=False`，`port_retries=0`。
- 端口被其他进程占用时拒绝杀死对方并返回失败；只管理自己 pid 文件记录的 JupyterLab 进程。
- 不修改平台开关、Caddy、nginx 或鉴权；不使用第三方 VPN、隧道、外部域名或端口映射。
- 插件包、日志、脚本、JSON 输出均不包含 Token/Cookie 密钥；浏览器登录令牌只在内存中读取拼接，不打印。
- 兼容 v1 个人运行时迁移：首次初始化新运行目录时，仅复制旧目录已有 `token`/`cookie_secret` 并停止旧 pid 文件记录的 JupyterLab，保留认证和原有 `~/projects` 项目。

## 维护与发布

```bash
export PATH="/runtime/official-cli/bin:$PATH"
cd <插件工程目录>
dbx status --source personal --json
dbx pull --id 541865479682 --source personal --cwd <空目录>   # 恢复校验
dbx upload --source personal                                   # 更新同一个个人插件
dbx list --source personal --type plugin --json
```

- 版本化：Git 提交 + tag（`v2.0.0`），导出 ZIP 使用同一版本号。
- 导出：仅打包 `plugin.json`、`README.md`、`skills/`、`com.doubao/assets/`；不打包 `.git/`、`.dbx/`、`.agents/`、`project.json`、运行时目录或任何密钥。
- 恢复：空目录 `dbx pull --id <个人插件ID>`，或 `dbx share import "<分享链接>"`（需确认接收账号）。
- 升级：在同一插件工程修改并上传，保留原插件 ID `541865479682` 与版本递增关系。

## 本地验收

`v2.0.0` 已在临时 `HOME` + 独立端口完成零基础隔离测试，覆盖首次安装/初始化/启动、第二次与重复调用零动作、停止后自动启动、凭证不轮换、权限修复、配置损坏修复、venv 损坏重建、陈旧 pid/临时 runtime 清理、端口被占用拒绝误杀、数据保留、隔离内核执行与官方 `bu` 浏览器登录/接管。详见交付时的验收记录。