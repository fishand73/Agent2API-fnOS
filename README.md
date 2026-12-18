# Agent2API for 飞牛 fnOS（FPK 应用包）

基于 [`aimod-cc/Agent2API`](https://github.com/aimod-cc/Agent2API) 官方 Docker 方案封装的 **飞牛私有云 fnOS `.fpk` 应用包**，管理面板原生接入飞牛官方推荐的 **统一网关（Unified Gateway + Unix Socket）** 代理。

## 架构设计

```text
飞牛桌面 / FN Connect（同源复用系统域名与登录态）
        │  GET /app/agent2api/...
        ▼
┌──────────────────────────────────────────────────────────┐
│  飞牛统一网关（Unified Gateway）                           │
│  • 校验 fnOS 会话并注入 X-Trim-* 身份头                    │
│  • 通过宿主机 Unix Socket 转发: ${TRIM_APPDEST}/app.sock  │
└────────────────────────────┬─────────────────────────────┘
                             │ Unix Domain Socket (0666)
                             ▼
┌──────────────────────────────────────────────────────────┐
│  Docker Compose 项目: agent2api                           │
│                                                          │
│  ┌───────────────────────────────────┐   Docker 内网      │
│  │ agent2api-gateway (nginx:alpine)  │ ────────────┐     │
│  │ • 挂载 ${TRIM_APPDEST} -> /var/run│             │     │
│  │   /fnos-gateway/app.sock          │ /v1/*  :3065│     │
│  │ • 兼容网关保留/剥离前缀两种模式     │ /*     :3066│     │
│  │ • SSE 关闭缓冲 (/api/panel/events)│             ▼     │
│  │ • 子路径资源改写 + fnos-shim.js    │  ┌──────────────┐ │
│  └───────────────────────────────────┘  │  agent2api   │ │
│                                         │  (官方镜像)   │ │
│                                         │  :3065 /v1   │ │
│                                         │  :3066 面板   │ │
│                                         │  /data 持久化 │ │
│                                         └──────┬───────┘ │
└────────────────────────────────────────────────┼─────────┘
                                                 │ TCP :3065（安装向导可改）
                                                 ▼
                         外部 AI 客户端（Cursor / Claude Code / Cherry Studio）
                         Base URL: http://<NAS-IP>:3065/v1
```

### 核心特性

1. **官方统一网关 + Unix Socket 安全代理**：
   - `app/ui/config` 声明 `gatewayPrefix: "/app/agent2api"`、`gatewaySocket: "app.sock"`、`url: "/app/agent2api"` 与 `allUsers: true`。
   - 无需暴露管理面板 TCP 端口，支持局域网同源访问与 **FN Connect（飞牛穿透）** 远程直开。
2. **管理面与 API 面双端口隔离**：
   - 启用上游 `AGENT2API_PANEL_PORT=3066`，将管理面板（UI + `/api/*`）隔离在容器回环，由同网络命名空间（`network_mode: "service:agent2api"`）的 `nginx` 侧车经 Unix Socket 代理。
   - 宿主机仅映射 API 网关端口（默认 `3065`），供外部 AI 客户端调用 `/v1/*` 接口（并由 Agent2API 内置 Gateway Key 保护）。
3. **子路径全兼容与 SSE 流式优化**：
   - `nginx.conf` 同时兼容统一网关保留 `/app/agent2api` 前缀或剥离前缀的转发行为，移除可能阻断 `iframe` 的 `X-Frame-Options` / `CSP` 头并关闭绝对重定向。
   - 对 `/api/panel/events` 与 `/v1/*` 显式关闭 `proxy_buffering` 与 `gzip`，确保实时日志与 LLM 流式响应零卡顿。
   - 内置轻量运行时垫片 `fnos-shim.js` 与 `sub_filter`，自动适配 SPA 静态资源、根路径 `fetch` / `XHR` / `EventSource` / `WebSocket` 请求，以及登录/登出后的根路径整页跳转拦截。
4. **完整生命周期与配置持久化**：
   - 安装向导支持自定义 API 端口、镜像源（Docker Hub / GHCR）、镜像标签（`latest` / `beta`）、可选预设管理员账号、人机验证与自更新开关。
   - 数据持久化在 `${TRIM_PKGVAR}/data`，覆盖升级不丢失账号与配置。

## 目录结构

```text
Agent2API-fnOS/
├── fpk/
│   ├── manifest                          # fnOS 应用元数据
│   ├── ICON.PNG                          # 64x64 图标
│   ├── ICON_256.PNG                      # 256x256 图标
│   ├── config/
│   │   ├── privilege                     # package 非特权运行配置
│   │   └── resource                      # docker-project 声明
│   ├── wizard/
│   │   ├── install                       # 安装向导表单
│   │   └── config                        # 应用设置向导表单
│   ├── cmd/
│   │   ├── main                          # start / stop / status 生命周期控制
│   │   ├── install_init / install_callback
│   │   ├── config_init  / config_callback
│   │   ├── upgrade_init / upgrade_callback
│   │   └── uninstall_init / uninstall_callback
│   └── app/
│       ├── ui/
│       │   ├── config                    # 统一网关入口（gatewayPrefix + gatewaySocket）
│       │   └── images/icon_{64,256}.png
│       └── docker/
│           ├── docker-compose.yaml       # agent2api + nginx Unix Socket 代理编排
│           ├── nginx.conf                # Unix Socket 监听、SSE 优化与子路径转发
│           ├── fnos-shim.js              # SPA 子路径运行时兼容脚本
│           └── gateway-entrypoint.sh     # Socket 清理与 0666 权限保障
├── scripts/
│   ├── build_fpk.ps1                     # Windows 零依赖一键生成图标并打包/校验 .fpk
│   ├── generate_icons.py                 # 零依赖生成 64/256 图标
│   └── build_fpk.py                      # 构建并校验 .fpk（兼容官方 fnpack 与内置打包）
└── dist/
    └── agent2api-3.7.3.fpk               # 构建产物
```

## 本地构建 `.fpk`

### 方式 1：一键构建（推荐）

- **Windows（PowerShell，零外部依赖）**：

```powershell
powershell -ExecutionPolicy Bypass -File scripts\build_fpk.ps1
```

- **Linux / macOS（Python 3）**：脚本会自动检测本机是否安装了飞牛官方 `fnpack`（或通过环境变量 `FNPACK_BIN` 指定）；若未安装则自动使用内置 Python 打包器按飞牛官方规范（`app.tgz` + MD5 `checksum` + POSIX `0755` 权限 + LF 换行）生成并校验 `.fpk`：

```bash
python3 scripts/generate_icons.py
python3 scripts/build_fpk.py
```

产物位于 `dist/agent2api-3.7.3.fpk`。

### 方式 2：使用飞牛官方 `fnpack` 打包

从 [飞牛开发者平台](https://developer.fnnas.com/) 下载对应平台的 `fnpack` 后执行：

```bash
# 使用脚本调用官方 fnpack（自动规范化 LF 换行与脚本权限）
FNPACK_BIN=/path/to/fnpack python scripts/build_fpk.py --use-fnpack --nosign

# 或直接对 fpk 目录执行 fnpack
cd fpk && fnpack build --nosign
```

## 在飞牛 fnOS 上安装与使用

1. 从 [Releases](https://github.com/fishand73/Agent2API-fnOS/releases) 下载最新的 `.fpk`（或本地构建 `dist/agent2api-3.7.3.fpk`），登录飞牛 fnOS 桌面，打开 **应用中心** → 右上角 **手动安装** → 上传安装。
2. 按安装向导确认 `/v1` API 端口（默认 `3065`）及镜像源，等待镜像拉取与容器启动完成。
3. **打开管理面板**：直接点击飞牛桌面上的 **Agent2API** 图标（通过 `/app/agent2api/` 经飞牛统一网关 + Unix Socket 访问），首次进入按页面提示创建管理员账号并在 **Gateway Keys** 中生成 API Key。
4. **连接外部 AI 客户端**：将客户端的 Base URL 指向 `http://<你的NAS-IP>:3065/v1` 并填入刚刚生成的 Gateway Key。

## 注意事项与排障

- **系统版本要求**：统一网关（`gatewayPrefix` / `gatewaySocket`）需要支持统一网关的飞牛 fnOS 版本（`1.1.3100` 及以上）。
- **用户访问控制**：默认 `app/ui/config` 中 `"allUsers": true`（所有系统用户可见图标）；如需仅限管理员可见，可改为 `false` 后重新构建。
- **查看容器日志**：若桌面打开出现 502，可在飞牛 Docker 管理中查看 `agent2api` 与 `agent2api-gateway` 容器日志，并确认 `/var/apps/agent2api/target/app.sock` 已创建且权限为 `srw-rw-rw-`（`0666`）。
