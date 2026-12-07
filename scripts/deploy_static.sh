#!/usr/bin/env bash
# 静态站同步到服务器：打包 -> SSH 传输 -> 清理 macOS 垃圾 -> 可选后置命令
#
# 用法（全部用环境变量传参，避免把敏感信息写进命令行历史）：
#   DEPLOY_HOST=<服务器地址> DEPLOY_PORT=<SSH端口> DEPLOY_USER=<用户名> \
#   DEPLOY_KEY=<私钥路径> DEPLOY_DIR=<远端站点目录> \
#   ./deploy_static.sh ./site
#
# 可选：
#   DEPLOY_POST='docker cp /srv/my-site/. my-caddy:/srv/my-site/'   # 容器内需再拷一次时
#   DEPLOY_VERIFY='https://example.com/'                             # 传完自动 curl 校验
#
# 信息安全约定：
#   - 私钥路径必须显式传入（DEPLOY_KEY），本脚本不内置任何默认密钥名。
#   - 脚本只使用私钥的「路径」，绝不读取、打印或复制私钥内容。
#   - 不要把私钥、服务器地址、账号写进脚本文件、配置文件或提交到版本库。
#   - 优先使用普通用户 + sudo；只有在确实需要时才用 root。
#
# 说明：
#   - 不依赖服务器装 rsync（很多精简镜像没有），用 tar over ssh。
#   - macOS 的 tar 会带出 ._* AppleDouble 文件和 .DS_Store，必须清掉，
#     否则会被当静态资源发出去。
#   - 同步是「覆盖式」：远端目录里多余的旧文件不会被删除。
#     需要精确镜像时在服务器上手动清理，或改用 rsync --delete。
set -euo pipefail

SRC="${1:?用法: deploy_static.sh <本地站点目录>}"
: "${DEPLOY_HOST:?需要 DEPLOY_HOST}"
: "${DEPLOY_DIR:?需要 DEPLOY_DIR}"
: "${DEPLOY_KEY:?需要 DEPLOY_KEY（私钥路径，如 ~/.ssh/<你的私钥>）}"
DEPLOY_PORT="${DEPLOY_PORT:-22}"
DEPLOY_USER="${DEPLOY_USER:-$(whoami)}"

[ -d "$SRC" ] || { echo "本地目录不存在: $SRC" >&2; exit 1; }
[ -f "$DEPLOY_KEY" ] || { echo "私钥文件不存在（只检查路径，不读取内容）" >&2; exit 1; }
case "$DEPLOY_KEY" in
  /*) ;;
  *) echo "DEPLOY_KEY 建议用绝对路径，避免相对路径在不同工作目录下失效" >&2 ;;
esac

SSH_OPTS=(-i "$DEPLOY_KEY" -p "$DEPLOY_PORT" -o BatchMode=yes -o ConnectTimeout=20)
# 老服务器可能报 post-quantum 警告，过滤掉以免刷屏
FILTER='post-quantum|store now|may need to be upgraded|WARNING: connection|extended header'

echo "==> 预检"
ssh "${SSH_OPTS[@]}" "$DEPLOY_USER@$DEPLOY_HOST" 'echo "  已连接: $(hostname)  用户: $(whoami)"' 2>&1 | grep -Ev "$FILTER" || true

echo "==> 传输 $SRC -> $DEPLOY_USER@$DEPLOY_HOST:$DEPLOY_DIR"
tar czf - --exclude='.DS_Store' --exclude='._*' -C "$SRC" . \
  | ssh "${SSH_OPTS[@]}" "$DEPLOY_USER@$DEPLOY_HOST" "set -e
      mkdir -p '$DEPLOY_DIR'
      tar xzf - -C '$DEPLOY_DIR' 2>/dev/null
      find '$DEPLOY_DIR' -name '._*' -delete
      find '$DEPLOY_DIR' -name '.DS_Store' -delete
      echo '  远端文件数: '\$(find '$DEPLOY_DIR' -type f | wc -l)
      echo '  远端体积:   '\$(du -sh '$DEPLOY_DIR' | cut -f1)" 2>&1 | grep -Ev "$FILTER"

if [ -n "${DEPLOY_POST:-}" ]; then
  echo "==> 后置命令"
  ssh "${SSH_OPTS[@]}" "$DEPLOY_USER@$DEPLOY_HOST" "$DEPLOY_POST" 2>&1 | grep -Ev "$FILTER" || true
fi

if [ -n "${DEPLOY_VERIFY:-}" ]; then
  echo "==> 校验 $DEPLOY_VERIFY"
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 20 "$DEPLOY_VERIFY" || echo 000)"
  echo "  HTTP $code"
  [ "$code" = "200" ] || { echo "校验未通过（期望 200）" >&2; exit 1; }
fi

echo "==> 完成"
