#!/usr/bin/env bash
# ============================================================================
# 飞牛 App 发布助手 —— 通用打包 + 推镜像（国内 fnOS + 海外 Fygo OS）
#
# 在任意飞牛项目根目录（含 fnos/manifest + Dockerfile + fnos/app/docker/docker-compose.yaml）运行。
# 按 manifest 的 appname 自省，无需改脚本即可用于任意同构的飞牛项目。
#
# 产物（dist/）：
#   国内: <app>-<ver>.fpk(registry) / <app>-<ver>-offline.fpk / <app>-image-<ver>.tar.gz / 安装说明-*.txt
#   海外: <app>-<ver>-oversea.fpk(registry, image 走 Docker Hub) / 发布说明-海外.txt
#
# 用法：
#   NAS_PASS=****  fnos_publish.sh --target inland            # 国内：NAS 构建 + registry .fpk
#   NAS_PASS=****  fnos_publish.sh --target inland --offline  # additionally 出离线版 + 镜像 tar
#   NAS_PASS=****  fnos_publish.sh --target both --push       # 国内+海外 .fpk，并推镜像到 Docker Hub
#                  fnos_publish.sh --target inland --no-build --push   # 复用镜像只推
#
# 参数：
#   --target inland|oversea|both  目标平台（默认 inland）
#   --no-build                    复用 dist/ 已有镜像 tar，不在 NAS 重新构建
#   --offline                     国内额外出离线版 .fpk（本地镜像 + pull_policy:never）
#   --push                        推镜像到 Docker Hub（REGISTRY_REF，国内直连被墙时自动走 crane+代理）
#   --upload                      把 registry .fpk 传到 NAS
#
# 环境变量（必填 DOCKER_USER；构建/上传需 NAS_HOST）：
#   DOCKER_USER   Docker Hub 用户名（镜像仓库引用 = <DOCKER_USER>/<appname>；或直接给 REGISTRY_REF）
#   NAS_HOST/NAS_USER/NAS_PORT/NAS_DIR/NAS_PASS   飞牛 NAS 构建/上传（NAS_USER 默认 fnos）
#   PROXY         推镜像用的本地代理，默认自动探测 7897/7890/7891/1087/1080
# ============================================================================
set -euo pipefail
export LC_ALL="${LC_ALL:-en_US.UTF-8}" LANG="${LANG:-en_US.UTF-8}"  # 保证 shell 按 UTF-8 解析中文
ROOT="$(pwd)"
die(){ echo "✗ $*" >&2; exit 1; }

[ -f fnos/manifest ] || die "当前目录不是飞牛项目（缺 fnos/manifest）。请 cd 到项目根目录再运行。"
[ -f Dockerfile ]    || die "缺 Dockerfile（镜像构建需要）。"
COMPOSE="fnos/app/docker/docker-compose.yaml"
[ -f "$COMPOSE" ]    || die "缺 ${COMPOSE}。"

# ── 参数 ─────────────────────────────────────────────────────────────────────
TARGET=inland; DO_BUILD=1; DO_PUSH=0; DO_OFFLINE=0; DO_UPLOAD=0
while [ $# -gt 0 ]; do case "$1" in
  --target) TARGET="${2:-}"; shift 2 ;;
  --no-build) DO_BUILD=0; shift ;;
  --offline)  DO_OFFLINE=1; shift ;;
  --push)     DO_PUSH=1; shift ;;
  --upload)   DO_UPLOAD=1; shift ;;
  *) die "未知参数：$1" ;;
esac; done
case "$TARGET" in inland|oversea|both) ;; *) die "--target 只能是 inland|oversea|both";; esac

# ── 项目自省 ─────────────────────────────────────────────────────────────────
APP="$(grep -E '^appname'  fnos/manifest | awk -F'=' '{print $2}' | xargs)"
VER="$(grep -E '^version'  fnos/manifest | awk -F'=' '{print $2}' | xargs)"
DISP="$(grep -E '^display_name' fnos/manifest | awk -F'=' '{print $2}' | xargs)"
[ -n "$APP" ] && [ -n "$VER" ] || die "manifest 缺 appname / version。"
PROJ="$(basename "$ROOT")"
PORT="$(grep -oE '[0-9]{4,5}:[0-9]{4,5}' "$COMPOSE" | head -1 | cut -d: -f1)"; PORT="${PORT:-未知}"

NAS_HOST="${NAS_HOST:-}"; NAS_USER="${NAS_USER:-fnos}"
NAS_PORT="${NAS_PORT:-22}"; NAS_DIR="${NAS_DIR:-/home/$NAS_USER/$PROJ}"
DOCKER_USER="${DOCKER_USER:-}"
REGISTRY_REF="${REGISTRY_REF:-${DOCKER_USER:+$DOCKER_USER/$APP}}"
[ -n "$REGISTRY_REF" ] || die "请设置 DOCKER_USER（Docker Hub 用户名）或 REGISTRY_REF —— 镜像仓库引用需 <user>/<app>"
IMAGE="$APP:latest"; REF="$REGISTRY_REF:$VER"
DIST="$ROOT/dist"; mkdir -p "$DIST"
IMG_TAR="$DIST/$APP-image-$VER.tar.gz"

SSHPASS=(); [ -n "${NAS_PASS:-}" ] && command -v sshpass >/dev/null && SSHPASS=(sshpass -p "$NAS_PASS")
SSH()  { "${SSHPASS[@]}" ssh -o StrictHostKeyChecking=no -p "$NAS_PORT" "$NAS_USER@$NAS_HOST" "$@"; }
SCP()  { "${SSHPASS[@]}" scp -o StrictHostKeyChecking=no -P "$NAS_PORT" "$@"; }
RSYNC(){ "${SSHPASS[@]}" rsync -az -e "ssh -o StrictHostKeyChecking=no -p $NAS_PORT" "$@"; }
NSUDO(){ if [ -n "${NAS_PASS:-}" ]; then SSH "echo '$NAS_PASS' | sudo -S $*"; else SSH "sudo $*"; fi; }

echo "▶ 发布 ${DISP}（${APP}） v${VER}  target=${TARGET}  →  dist/"
echo "  registry=$REGISTRY_REF  port=$PORT  NAS=$NAS_USER@$NAS_HOST:$NAS_DIR"

# ── .fpk 组包（复刻官方 .fpk 结构）：$1=compose  $2=输出  $3=manifest ─────────
build_fpk() {
  local compose="$1" out="$2" mf="$3" uic="${4:-}" STAGE APPSTAGE
  STAGE="$(mktemp -d)"; APPSTAGE="$(mktemp -d)"
  mkdir -p "$APPSTAGE/docker"; cp "$compose" "$APPSTAGE/docker/docker-compose.yaml"
  cp -R fnos/app/ui "$APPSTAGE/ui"
  [ -n "$uic" ] && [ -f "$uic" ] && cp "$uic" "$APPSTAGE/ui/config"   # 覆盖桌面入口（海外英文标题）
  cp -R fnos/config "$APPSTAGE/config"
  tar czf "$STAGE/app.tgz" -C "$APPSTAGE" docker ui config
  cp "$mf" "$STAGE/manifest"; cp fnos/ICON.PNG fnos/ICON_256.PNG "$STAGE/"
  cp -R fnos/cmd fnos/config "$STAGE/"
  tar czf "$out" -C "$STAGE" app.tgz cmd config manifest ICON.PNG ICON_256.PNG
  rm -rf "$STAGE" "$APPSTAGE"
}
# 生成 registry 版 compose（image → REF）
reg_compose(){ sed -E "s#^([[:space:]]*image:).*#\\1 ${REF}#" "$COMPOSE"; }
# 生成离线版 compose（本地 image + pull_policy:never）
off_compose(){ sed -E "s#^([[:space:]]*)(image:[[:space:]]*${APP}:latest.*)#\\1\\2\n\\1pull_policy: never#" "$COMPOSE"; }
# 海外 compose：registry 引用 + 在 environment 块注入默认语言 APP_LOCALE=en-US（前端/后端据此默认英文）
oversea_compose(){ reg_compose | awk '
  /^[[:space:]]*environment:[[:space:]]*$/ && !done {
    print; match($0,/^[[:space:]]*/); ind=substr($0,1,RLENGTH);
    print ind "  APP_LOCALE: en-US"; print ind "  LANG: en_US.UTF-8"; done=1; next } { print }'; }

# ── 1) NAS 原生构建镜像(x86_64) + 取回 tar ───────────────────────────────────
if [ "$DO_BUILD" = 1 ]; then
  echo "▶ 1) NAS 构建镜像 $IMAGE + 取回 tar"
  [ -n "$NAS_HOST" ] || die "请设置 NAS_HOST（飞牛 NAS IP，用于在 NAS 上构建 x86_64 镜像）；或用 --no-build 复用已有镜像 tar"
  SSH "mkdir -p '$NAS_DIR'"
  RSYNC --delete \
    --exclude '.git' --exclude 'backend/.venv' --exclude 'backend/data' \
    --exclude 'web/node_modules' --exclude 'web/dist' --exclude 'web/src/.umi*' \
    --exclude 'dist' --exclude 'node_modules' \
    ./ "$NAS_USER@$NAS_HOST:$NAS_DIR/" || true
  NSUDO "sh -c 'cd $NAS_DIR && docker build -t $IMAGE .'"
  NSUDO "sh -c 'docker save $IMAGE | gzip > /tmp/${APP}-image.tgz && chmod 644 /tmp/${APP}-image.tgz'"
  SCP "$NAS_USER@$NAS_HOST:/tmp/${APP}-image.tgz" "$IMG_TAR"; NSUDO "rm -f /tmp/${APP}-image.tgz"
else
  echo "▶ 1) --no-build：复用 $(basename "$IMG_TAR")"
  [ -f "$IMG_TAR" ] || die "缺 ${IMG_TAR}，请先不带 --no-build 跑一次"
fi

# ── 2) 组包 ──────────────────────────────────────────────────────────────────
made=()
if [ "$TARGET" = inland ] || [ "$TARGET" = both ]; then
  echo "▶ 2) 国内 registry 版 .fpk（image ${REF}）"
  RC="$(mktemp)"; reg_compose > "$RC"
  build_fpk "$RC" "$DIST/$APP-$VER.fpk" fnos/manifest; rm -f "$RC"; made+=("$DIST/$APP-$VER.fpk")
  if [ "$DO_OFFLINE" = 1 ]; then
    echo "▶ 2b) 国内离线版 .fpk"
    OC="$(mktemp)"; off_compose > "$OC"
    build_fpk "$OC" "$DIST/$APP-$VER-offline.fpk" fnos/manifest; rm -f "$OC"; made+=("$DIST/$APP-$VER-offline.fpk")
  fi
fi
if [ "$TARGET" = oversea ] || [ "$TARGET" = both ]; then
  echo "▶ 2c) 海外(Fygo OS) registry 版 .fpk（image ${REF}，走 Docker Hub）"
  # i18n：manifest 英文 / 桌面入口英文 / compose 注入 APP_LOCALE=en-US
  MF=fnos/manifest; UIC=""; miss=()
  if [ -f fnos/manifest.oversea ]; then MF=fnos/manifest.oversea; else miss+=("fnos/manifest.oversea（英文 display_name/desc）"); fi
  if [ -f fnos/app/ui/config.oversea ]; then UIC=fnos/app/ui/config.oversea; else miss+=("fnos/app/ui/config.oversea（桌面入口英文 title）"); fi
  RC="$(mktemp)"; oversea_compose > "$RC"
  build_fpk "$RC" "$DIST/$APP-$VER-oversea.fpk" "$MF" "$UIC"; rm -f "$RC"; made+=("$DIST/$APP-$VER-oversea.fpk")
  echo "   ── i18n 检查 ──────────────────────────────────────────────"
  echo "   ✔ compose 已注入 APP_LOCALE=en-US / LANG=en_US.UTF-8（前端须据此默认英文）"
  if [ ${#miss[@]} -gt 0 ]; then
    echo "   ⚠️ 缺以下英文素材，海外包会退回中文，Fygo 审核前请补齐："
    for m in "${miss[@]}"; do echo "      - $m"; done
  fi
  echo "   ⚠️ 前端 UI 必须已接 i18n（Umi locale / react-i18next）并有 en-US 词条；"
  echo "      否则容器里跑的仍是中文界面——这是应用侧前置条件，打包改不了。"
  echo "   ────────────────────────────────────────────────────────────"
fi

# ── 3) 推镜像到 Docker Hub（国内直连常被墙 → 优先走本地代理 + crane）──────────
detect_proxy(){ local p; for p in ${PROXY:+${PROXY##*:}} 7897 7890 7891 1087 1080; do
  nc -z -G1 127.0.0.1 "$p" 2>/dev/null && { echo "http://127.0.0.1:$p"; return 0; }; done; return 1; }
docker_logged_in(){ python3 - <<'PY' 2>/dev/null
import json,os,sys
p=os.path.expanduser("~/.docker/config.json")
try:
    a=json.load(open(p)).get("auths",{})
    sys.exit(0 if any("docker.io" in k or "index.docker" in k for k in a) else 1)
except Exception: sys.exit(1)
PY
}
push_image(){
  echo "▶ 3) 推镜像 → $REF 与 $REGISTRY_REF:latest"
  docker_logged_in || die "Docker 未登录 Docker Hub。先：echo '<token>' | docker login -u ${REGISTRY_REF%%/*} --password-stdin"
  local proxy=""; proxy="$(detect_proxy || true)"
  if [ -n "$proxy" ]; then
    echo "   检测到本地代理 $proxy → 用 crane 直推（绕开 daemon，国内可靠）"
    command -v crane >/dev/null || { echo "   安装 crane…"; HTTPS_PROXY=$proxy HTTP_PROXY=$proxy brew install crane >/dev/null; }
    local raw="${IMG_TAR%.gz}"; [ -f "$raw" ] || gunzip -kf "$IMG_TAR"
    HTTPS_PROXY=$proxy HTTP_PROXY=$proxy crane push "$raw" "$REF"
    HTTPS_PROXY=$proxy HTTP_PROXY=$proxy crane tag "$REF" latest
    rm -f "$raw"
    echo "   ✅ crane 推送完成"
  else
    echo "   未检测到本地代理 → 直接 docker push（若在国内无代理，遇 EOF 属正常网络阻断，请开代理重试）"
    docker load -i "$IMG_TAR"
    docker tag "$IMAGE" "$REF"; docker tag "$IMAGE" "$REGISTRY_REF:latest"
    docker push "$REF"; docker push "$REGISTRY_REF:latest"
  fi
  echo "   ⚠️ 首次推送后到 Docker Hub 把 $REGISTRY_REF 仓库设为 Public，别人才能免登录拉。"
}
[ "$DO_PUSH" = 1 ] && push_image

# ── 4) 说明文档 ──────────────────────────────────────────────────────────────
if [ "$TARGET" = inland ] || [ "$TARGET" = both ]; then
  cat > "$DIST/安装说明-默认.txt" <<TXT
$DISP / $APP —— 飞牛 fnOS 安装（默认版）
只需一个文件：$APP-$VER.fpk
  sudo appcenter-cli manual-install enable
  sudo appcenter-cli install-fpk $APP-$VER.fpk
或：应用中心 → 手动安装 → 选该 .fpk。镜像自动从 Docker Hub 拉 ${REF}（公开仓库）。
装好访问 http://<NAS_IP>:$PORT
TXT
  [ "$DO_OFFLINE" = 1 ] && cat > "$DIST/安装说明-离线.txt" <<TXT
$DISP / $APP —— 飞牛 fnOS 安装（离线版）
两个文件同目录：$APP-$VER-offline.fpk + $APP-image-$VER.tar.gz
  sudo docker load < $APP-image-$VER.tar.gz
  sudo appcenter-cli manual-install enable
  sudo appcenter-cli install-fpk $APP-$VER-offline.fpk
装好访问 http://<NAS_IP>:$PORT
TXT
fi
if [ "$TARGET" = oversea ] || [ "$TARGET" = both ]; then
  cat > "$DIST/发布说明-海外.txt" <<TXT
$DISP / $APP —— Fygo OS（海外版）发布
产物：${APP}-${VER}-oversea.fpk（image=${REF}，海外用户从 Docker Hub 直拉，无墙）
上架：邮件提交至 app-review@fygo.io，附 .fpk + 应用说明（英文）。
官方打包工具：fygopack（fygopack create / fygopack pack）——若需官方校验，在装有 fygopack 的机器上跑一次核对字段。
开发者门户：https://developer.fygonas.com/ （文档 /cn|/en|/ja/docs/）
建议：manifest.oversea 提供英文 display_name/desc；Docker Hub 仓库设 Public。
TXT
fi

echo
echo "✅ 产物（dist/）："
ls -lh "${made[@]}" "$DIST"/*说明*.txt 2>/dev/null | awk '{print "   "$5"\t"$9}'
echo "🏁 完成 ${DISP} v${VER}（target=${TARGET}）"
