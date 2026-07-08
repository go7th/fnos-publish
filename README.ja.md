# fnos-publish · 飛牛（fnOS）App 公開アシスタント

[简体中文](./README.md) · [English](./README.en.md) · **日本語**

任意の飛牛（fnOS）プロジェクトをワンコマンドでインストール可能な `.fpk` アプリパッケージにビルドし、イメージを Docker Hub へプッシュする [Claude Code](https://claude.com/claude-code) **Skill** です。**国内向け fnOS** と**海外向け Fygo OS** の両プラットフォームに対応し、中国国内からのプッシュがブロックされた場合の自動迂回機能を内蔵しています。

## できること

- **汎用**：`fnos/manifest` の `appname` を自動検出するため、1 つのスクリプトで同一構成のすべての飛牛プロジェクトに対応でき、コード変更は不要です。
- **デュアルプラットフォーム**：
  - 国内 fnOS —— registry 版 + オフライン版 `.fpk`。`appcenter-cli` でインストール。
  - 海外 Fygo OS —— registry 版 `.fpk`（イメージは Docker Hub 経由、海外ではブロックなし）。`app-review@fygo.io` へメールで申請。
- **イメージプッシュ**：`--push` はローカルプロキシを自動検出し、[`crane`](https://github.com/google/go-containerregistry) で直接プッシュします。「中国から Docker Hub へ直接接続すると大きなレイヤーのアップロードが `EOF` で中断される」「Docker Desktop デーモンがホストのプロキシを認識できない」という 2 つの落とし穴を回避します。
- **i18n**：海外パッケージには自動的に `APP_LOCALE=en-US` が注入され、英語の manifest / デスクトップエントリを上書きします。英語素材が欠けている場合は明示的に警告します。

## 依存関係

- `bash`、`ssh`/`scp`/`rsync`、`docker`
- 任意：`sshpass`（NAS パスワードの非対話入力）、`crane`（イメージプッシュ。プロキシを検出すると `brew install crane` で自動インストール）
- x86_64 の飛牛 NAS 1 台（イメージは NAS のアーキテクチャ上でビルドする必要があります）

## 前提：飛牛プロジェクトの構成

スクリプトはカレントディレクトリに以下の構成を要求します：

```
<project>/
├── Dockerfile
└── fnos/
    ├── manifest                      # appname / version / display_name を含む
    ├── cmd/ config/                  # ライフサイクルスクリプト + privilege/resource
    ├── ICON.PNG  ICON_256.PNG
    └── app/
        ├── docker/docker-compose.yaml   # image: <appname>:latest
        └── ui/config                    # デスクトップエントリ
```

## インストール

このディレクトリを Claude Code の skills フォルダに配置します：

```bash
cp -r fnos-publish ~/.claude/skills/
chmod +x ~/.claude/skills/fnos-publish/fnos_publish.sh
```

## 設定（環境変数）

| 変数 | 必須 | 説明 |
|------|------|------|
| `DOCKER_USER` | はい | Docker Hub ユーザー名（リポジトリ参照 = `<DOCKER_USER>/<appname>`）。または `REGISTRY_REF` を直接指定 |
| `NAS_HOST` | ビルド/アップロード時 | 飛牛 NAS の IP |
| `NAS_USER` | いいえ | NAS の SSH ユーザー（デフォルト `fnos`） |
| `NAS_PORT` | いいえ | デフォルト `22` |
| `NAS_DIR` | いいえ | NAS 上のビルドディレクトリ（デフォルト `/home/<NAS_USER>/<プロジェクト名>`） |
| `NAS_PASS` | いいえ | NAS パスワード（`sshpass` と併用で非対話化） |
| `PROXY` | いいえ | イメージプッシュ用のローカルプロキシ。デフォルトで `7897/7890/7891/1087/1080` を自動検出 |

## 使い方

```bash
cd /path/to/your/fnos-project

# 国内：NAS でビルド + registry .fpk
DOCKER_USER=you NAS_HOST=192.168.x.x NAS_PASS='****' \
  bash ~/.claude/skills/fnos-publish/fnos_publish.sh --target inland

# 国内 + 海外、さらにイメージを Docker Hub へプッシュ
DOCKER_USER=you NAS_HOST=192.168.x.x NAS_PASS='****' \
  bash ~/.claude/skills/fnos-publish/fnos_publish.sh --target both --push --offline

# 既存のイメージ tar を再利用し、.fpk の再生成のみ / プッシュのみ
DOCKER_USER=you bash ~/.claude/skills/fnos-publish/fnos_publish.sh --target inland --no-build --push
```

| オプション | 効果 |
|------|------|
| `--target inland\|oversea\|both` | ターゲットプラットフォーム（デフォルト `inland`） |
| `--no-build` | `dist/` の既存イメージ tar を再利用し、NAS での再ビルドをスキップ |
| `--offline` | 国内向けにオフライン版 `.fpk` を追加生成（`pull_policy:never` + ローカルイメージ） |
| `--push` | イメージを Docker Hub へプッシュ（プロキシ + crane 自動） |
| `--upload` | registry `.fpk` を NAS へアップロード |

生成物はすべてプロジェクトの `dist/` 配下に出力されます。Claude Code Skill として使う場合は、Claude に「飛牛 app を公開 / パッケージして申請」と伝えるだけで、アプリ・プラットフォーム・アクションを対話的に選択できます。

## 海外 i18n の規約

同一の Docker イメージが環境変数 `APP_LOCALE`（デフォルト `zh-CN`）を読み取って言語を決定するため、国内の中国語版と海外の英語版は 1 つのイメージを共有します。フロントエンド / バックエンドはこれに従ってデフォルト言語を選択し、以下を用意する必要があります：
- `fnos/manifest.oversea`（英語の `display_name` / `desc`）
- `fnos/app/ui/config.oversea`（デスクトップエントリの英語 `title`）

詳細は `SKILL.md` を参照してください。

## ライセンス

MIT
