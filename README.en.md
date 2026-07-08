# fnos-publish · fnOS App Publishing Assistant

[简体中文](./README.md) · **English** · [日本語](./README.ja.md)

A [Claude Code](https://claude.com/claude-code) **Skill** that packages any fnOS project into an installable `.fpk` app bundle with a single command and pushes the image to Docker Hub. It supports both the **domestic fnOS** and **overseas Fygo OS** platforms, with a built-in automatic bypass for when pushing from within mainland China is blocked.

## What it does

- **Generic**: introspects the `appname` from `fnos/manifest`, so one script adapts to every isomorphic fnOS project — no code changes required.
- **Dual platform**:
  - Domestic fnOS — a registry `.fpk` plus an offline `.fpk`, installable with `appcenter-cli`.
  - Overseas Fygo OS — a registry `.fpk` (the image goes through Docker Hub, unblocked overseas), submitted by email to `app-review@fygo.io`.
- **Image push**: `--push` auto-detects a local proxy and pushes directly with [`crane`](https://github.com/google/go-containerregistry), sidestepping two pitfalls — "a direct Docker Hub connection from China gets an `EOF` on large-layer uploads" and "the Docker Desktop daemon can't see the host proxy".
- **i18n**: overseas bundles automatically inject `APP_LOCALE=en-US` and override the English manifest / desktop entry; missing English assets trigger an explicit warning.

## Requirements

- `bash`, `ssh`/`scp`/`rsync`, `docker`
- Optional: `sshpass` (non-interactive NAS password entry), `crane` (image push; the script auto-installs it via `brew install crane` when it detects a proxy)
- An x86_64 fnOS NAS (the image must be built on the NAS architecture)

## Prerequisite: fnOS project structure

The script expects the current directory to look like:

```
<project>/
├── Dockerfile
└── fnos/
    ├── manifest                      # contains appname / version / display_name
    ├── cmd/ config/                  # lifecycle scripts + privilege/resource
    ├── ICON.PNG  ICON_256.PNG
    └── app/
        ├── docker/docker-compose.yaml   # image: <appname>:latest
        └── ui/config                    # desktop entry
```

## Install

Drop this directory into Claude Code's skills folder:

```bash
cp -r fnos-publish ~/.claude/skills/
chmod +x ~/.claude/skills/fnos-publish/fnos_publish.sh
```

## Configuration (environment variables)

| Variable | Required | Description |
|----------|----------|-------------|
| `DOCKER_USER` | Yes | Docker Hub username (repo reference = `<DOCKER_USER>/<appname>`); or provide `REGISTRY_REF` directly |
| `NAS_HOST` | When building/uploading | fnOS NAS IP |
| `NAS_USER` | No | NAS SSH user (default `fnos`) |
| `NAS_PORT` | No | Default `22` |
| `NAS_DIR` | No | Build directory on the NAS (default `/home/<NAS_USER>/<project-name>`) |
| `NAS_PASS` | No | NAS password (with `sshpass` for non-interactive use) |
| `PROXY` | No | Local proxy for image push; auto-detects `7897/7890/7891/1087/1080` by default |

## Usage

```bash
cd /path/to/your/fnos-project

# Domestic: build on NAS + registry .fpk
DOCKER_USER=you NAS_HOST=192.168.x.x NAS_PASS='****' \
  bash ~/.claude/skills/fnos-publish/fnos_publish.sh --target inland

# Domestic + overseas, and push the image to Docker Hub
DOCKER_USER=you NAS_HOST=192.168.x.x NAS_PASS='****' \
  bash ~/.claude/skills/fnos-publish/fnos_publish.sh --target both --push --offline

# Reuse an existing image tar — only rebuild the .fpk / only push
DOCKER_USER=you bash ~/.claude/skills/fnos-publish/fnos_publish.sh --target inland --no-build --push
```

| Flag | Effect |
|------|--------|
| `--target inland\|oversea\|both` | Target platform (default `inland`) |
| `--no-build` | Reuse the existing image tar in `dist/`, skip rebuilding on the NAS |
| `--offline` | Additionally produce an offline `.fpk` for domestic use (`pull_policy:never` + local image) |
| `--push` | Push the image to Docker Hub (auto proxy + crane) |
| `--upload` | Upload the registry `.fpk` back to the NAS |

All artifacts land under the project's `dist/`. When used as a Claude Code Skill, just tell Claude "publish the fnOS app / package and list it" and it will interactively let you pick the app, platform, and actions.

## Overseas i18n convention

The same Docker image reads the `APP_LOCALE` environment variable (default `zh-CN`) to decide the language, so the domestic Chinese and overseas English builds share one image. The front end / back end should pick the default language accordingly and provide:
- `fnos/manifest.oversea` (English `display_name` / `desc`)
- `fnos/app/ui/config.oversea` (English `title` for the desktop entry)

See `SKILL.md` for details.

## License

MIT
