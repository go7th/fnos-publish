# fnos-publish · 飞牛 App 发布助手

**简体中文** · [English](./README.en.md) · [日本語](./README.ja.md)

一个 [Claude Code](https://claude.com/claude-code) **Skill**：把任意飞牛（fnOS）项目一键打成可安装的 `.fpk` 应用包并把镜像推到 Docker Hub，同时支持**国内 fnOS** 与**海外 Fygo OS** 双平台，内置国内推送被墙时的自动绕行方案。

## 能做什么

- **通用**：按 `fnos/manifest` 的 `appname` 自省，一份脚本适配所有同构飞牛项目，无需改代码。
- **双平台**：
  - 国内 fnOS —— registry 版 + 离线版 `.fpk`，配 `appcenter-cli` 安装。
  - 海外 Fygo OS —— registry 版 `.fpk`（镜像走 Docker Hub，海外无墙），邮件提交 `app-review@fygo.io`。
- **推镜像**：`--push` 自动探测本地代理并用 [`crane`](https://github.com/google/go-containerregistry) 直推，绕开「国内直连 Docker Hub 上传大层被 `EOF` 阻断」和「Docker Desktop daemon 吃不到宿主代理」两个坑。
- **i18n**：海外包自动注入 `APP_LOCALE=en-US`，并覆盖英文 manifest / 桌面入口；缺英文素材会明确告警。

## 依赖

- `bash`、`ssh`/`scp`/`rsync`、`docker`
- 可选：`sshpass`（免交互输 NAS 密码）、`crane`（推镜像；脚本会在检测到代理时用 `brew install crane` 自动装）
- 一台 x86_64 的飞牛 NAS（镜像必须在 NAS 架构上构建）

## 前置：飞牛项目结构

脚本对当前目录要求：

```
<project>/
├── Dockerfile
└── fnos/
    ├── manifest                      # 含 appname / version / display_name
    ├── cmd/ config/                  # 生命周期脚本 + privilege/resource
    ├── ICON.PNG  ICON_256.PNG
    └── app/
        ├── docker/docker-compose.yaml   # image: <appname>:latest
        └── ui/config                    # 桌面入口
```

## 安装

把本目录放到 Claude Code 的 skills 目录：

```bash
cp -r fnos-publish ~/.claude/skills/
chmod +x ~/.claude/skills/fnos-publish/fnos_publish.sh
```

## 配置（环境变量）

| 变量 | 必填 | 说明 |
|------|------|------|
| `DOCKER_USER` | 是 | Docker Hub 用户名（仓库引用 = `<DOCKER_USER>/<appname>`）；或直接给 `REGISTRY_REF` |
| `NAS_HOST` | 构建/上传时 | 飞牛 NAS IP |
| `NAS_USER` | 否 | NAS SSH 用户（默认 `fnos`） |
| `NAS_PORT` | 否 | 默认 `22` |
| `NAS_DIR` | 否 | NAS 上的构建目录（默认 `/home/<NAS_USER>/<项目名>`） |
| `NAS_PASS` | 否 | NAS 密码（配 `sshpass` 免交互） |
| `PROXY` | 否 | 推镜像用的本地代理，默认自动探测 `7897/7890/7891/1087/1080` |

## 用法

```bash
cd /path/to/your/fnos-project

# 国内：NAS 构建 + registry .fpk
DOCKER_USER=you NAS_HOST=192.168.x.x NAS_PASS='****' \
  bash ~/.claude/skills/fnos-publish/fnos_publish.sh --target inland

# 国内 + 海外，并推镜像到 Docker Hub
DOCKER_USER=you NAS_HOST=192.168.x.x NAS_PASS='****' \
  bash ~/.claude/skills/fnos-publish/fnos_publish.sh --target both --push --offline

# 复用已有镜像 tar，只重出 .fpk / 只推送
DOCKER_USER=you bash ~/.claude/skills/fnos-publish/fnos_publish.sh --target inland --no-build --push
```

| 参数 | 作用 |
|------|------|
| `--target inland\|oversea\|both` | 目标平台（默认 `inland`） |
| `--no-build` | 复用 `dist/` 已有镜像 tar，不在 NAS 重新构建 |
| `--offline` | 国内额外出离线版 `.fpk`（`pull_policy:never` + 本地镜像） |
| `--push` | 推镜像到 Docker Hub（自动走代理 + crane） |
| `--upload` | 把 registry `.fpk` 传回 NAS |

产物都在项目的 `dist/` 下。作为 Claude Code Skill 使用时，直接对 Claude 说「发布飞牛 app / 打包上架」，它会交互式让你勾选 App、平台与动作。

## 海外 i18n 约定

同一个 Docker 镜像读环境变量 `APP_LOCALE`（缺省 `zh-CN`）决定语言，国内中文 / 海外英文共用一份镜像。前端/后端需据此选默认语言，并提供：
- `fnos/manifest.oversea`（英文 `display_name`/`desc`）
- `fnos/app/ui/config.oversea`（桌面入口英文 `title`）

详见 `SKILL.md`。

## License

MIT
