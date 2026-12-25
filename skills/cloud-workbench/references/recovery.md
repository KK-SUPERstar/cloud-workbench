# 故障恢复、升级与迁移参考

## 入口与检查

常规使用只执行：

```bash
bash "<skill_dir>/scripts/ensure.sh"
```

只读诊断与显式修复：

```bash
bash "<skill_dir>/scripts/status.sh --json"
bash "<skill_dir>/scripts/doctor.sh --json"
bash "<skill_dir>/scripts/repair.sh"
```

所有路径均从 `$HOME` 动态推导；默认运行时在 `$HOME/.local/share/cloud-workbench`，工作区在 `$HOME/projects`。不要写死固定用户名路径。

## 生命周期行为

1. **首次调用**：建立目录 → 仅空工作区写入 `welcome.ipynb` → 生成缺失的 `token` 与 `config/jupyter_cookie_secret`（600）→ 渲染回环配置 → 创建隔离 venv 并按 `requirements.txt` 安装 → 启动 → 校验 `http://127.0.0.1:<port>/login` 与托管 pid → 输出 JSON。若首选 Python 缺少 `ensurepip`（如部分 Debian 镜像），会自动尝试其他可用 Python 解释器。
2. **后续调用**：已有健康服务直接复用，`actions=[]`；已停止只执行启动；不重新安装、不轮换凭证、不修改已有项目。
3. **安全修复**：
   - 凭证权限非 600 → 仅 `chmod 600`，内容不变。
   - 配置缺失或语法/参数错误 → 旧文件备份为 `config/jupyter_server_config.py.invalid.bak`，按模板重建；若自己的服务在运行则安全重启加载新配置。
   - venv 缺失/损坏 → 仅重建 `$CLOUD_WORKBENCH_HOME/venv`，认证、配置、工作区不动。
   - 陈旧 pid / 容器重建后的临时 runtime → 清理并重新启动；`$HOME` 持久层中的 Notebook、输出、凭证保留。
   - 端口被非本插件进程占用 → 拒绝杀死对方，`ensure.sh` 返回非零；需释放端口后再调用。
4. **v1 迁移**：新运行目录 `$HOME/.local/share/cloud-workbench` 首次初始化时，若旧目录 `$HOME/.local/share/jupyterlab` 存在 `token` 与 `cookie_secret`，会复制到新目录并停止旧 pid 文件记录的 JupyterLab 进程，保留认证与已有 `~/projects`。若设置了 `CLOUD_WORKBENCH_HOME` 覆盖，则不自动迁移旧目录。

## 日志脱敏

`server.log` 与 `install.log` 权限为 600；不要直接回显可能含敏感信息的完整内容，先脱敏：

```bash
sed -E 's/(token=)[^ &]+/\1[redacted]/g' "$CLOUD_WORKBENCH_HOME/server.log" | tail -30
```

## 版本升级（同一个原生插件）

1. 在插件工程根目录运行 `dbx pull --id <个人插件ID> --source personal --cwd <临时空目录>` 可校验线上文件；不要覆盖本地未提交改动。
2. 修改 `skills/cloud-workbench/` 或 `plugin.json`，提交 Git 并打 tag（如 `v2.0.0`）。
3. `dbx upload --source personal` 更新同一个个人插件；在 `dbx status` / `dbx list --type plugin` 核对资源 ID、版本与启用状态。
4. 导出 ZIP 仅包含 `plugin.json`、`README.md`、`skills/`、`com.doubao/assets/`；对包扫描确认无 Token/Cookie 密钥或运行时文件。

## 导出与恢复

- 导出包不含 `.git/`、`.dbx/`、`.agents/`、`project.json`、`$HOME/.local/share/cloud-workbench`、`$HOME/projects` 或任何密钥。
- 恢复：空目录 `dbx pull --id <个人插件ID> --source personal`；或 `dbx share import "<分享链接>"`（需确认接收账号）。
- 运行时数据独立于插件：换机器/换用户后首次调用会按当前 `$HOME` 自动重新安装与初始化，不依赖开发者的运行环境。