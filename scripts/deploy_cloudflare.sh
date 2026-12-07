#!/usr/bin/env bash
# 场景 A：把静态站发布到 Cloudflare Workers（Static Assets，无需服务器）
#
# 用法：
#   deploy_cloudflare.sh <站点目录> <Worker名> [自定义域名] [校验URL]
#   deploy_cloudflare.sh --dry-run <站点目录> <Worker名> [自定义域名]
#
# 例：
#   ./deploy_cloudflare.sh ./site my-site
#   ./deploy_cloudflare.sh ./site my-site www.example.com
#   ./deploy_cloudflare.sh --dry-run ./site my-site www.example.com
#
# --dry-run：只做暂存与生成配置、打印结果，不执行部署（用于上线前确认配置正确）。
#
# 认证（二选一，脚本不内置任何凭据）：
#   交互式：  npx wrangler login
#   非交互：  export CLOUDFLARE_API_TOKEN=<token>
#             export CLOUDFLARE_ACCOUNT_ID=<account id>
#
# 说明：
#   - 纯静态站不需要 Worker 脚本，因此不写 main：请求命中静态文件时
#     不调用 Worker 代码，也就不计费。
#   - 脚本会把站点复制到一个干净的暂存目录再上传，避免把 node_modules、
#     .DS_Store、._* 一起发到线上（也可能撞上免费版 20,000 文件上限）。
#   - 自定义域名必须属于已激活的 Cloudflare zone，且该主机名上不能有 CNAME 记录。
set -euo pipefail

DRY_RUN=0
if [ "${1:-}" = "--dry-run" ]; then DRY_RUN=1; shift; fi

SRC="${1:?用法: deploy_cloudflare.sh [--dry-run] <站点目录> <Worker名> [自定义域名] [校验URL]}"
NAME="${2:?需要 Worker 名}"
DOMAIN="${3:-}"
VERIFY="${4:-${DOMAIN:+https://$DOMAIN/}}"

[ -d "$SRC" ] || { echo "站点目录不存在: $SRC" >&2; exit 1; }
command -v npx >/dev/null 2>&1 || { echo "需要 Node.js / npx" >&2; exit 1; }

if [ -z "${CLOUDFLARE_API_TOKEN:-}" ] && [ -z "${CLOUDFLARE_API_KEY:-}" ]; then
  echo "提示：未检测到 CLOUDFLARE_API_TOKEN，若尚未登录请先执行 npx wrangler login"
fi

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/cf-deploy.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

echo "==> 准备暂存目录 $STAGE"
mkdir -p "$STAGE/site"
# 只复制要发布的文件，排除 macOS 垃圾与常见不该上线的东西
if command -v rsync >/dev/null 2>&1; then
  rsync -a \
    --exclude='.DS_Store' \
    --exclude='._*' \
    --exclude='node_modules' \
    --exclude='.git' \
    "$SRC"/ "$STAGE/site"/
else
  tar cf - -C "$SRC" \
    --exclude='.DS_Store' \
    --exclude='._*' \
    --exclude='node_modules' \
    --exclude='.git' \
    . | tar xf - -C "$STAGE/site"
fi
find "$STAGE/site" -name '._*' -delete
find "$STAGE/site" -name '.DS_Store' -delete

FILES="$(find "$STAGE/site" -type f | wc -l | tr -d ' ')"
SIZE="$(du -sh "$STAGE/site" | cut -f1)"
echo "    文件数 $FILES ，体积 $SIZE"
if [ "$FILES" -gt 20000 ]; then
  echo "⚠️  超过免费版每个 Worker 版本 20,000 个文件的上限，部署可能失败" >&2
fi

cat > "$STAGE/.assetsignore" <<'EOF'
node_modules
.DS_Store
._*
*.map
EOF

COMPAT_DATE="$(date +%Y-%m-%d)"
{
  echo '{'
  echo '  "$schema": "./node_modules/wrangler/config-schema.json",'
  printf '  "name": "%s",\n' "$NAME"
  printf '  "compatibility_date": "%s",\n' "$COMPAT_DATE"
  echo '  "assets": {'
  echo '    "directory": "./site"'
  if [ -n "$DOMAIN" ]; then
    echo '  },'
    echo '  "routes": ['
    echo '    {'
    printf '      "pattern": "%s",\n' "$DOMAIN"
    echo '      "custom_domain": true'
    echo '    }'
    echo '  ]'
  else
    echo '  }'
  fi
  echo '}'
} > "$STAGE/wrangler.jsonc"

echo "==> wrangler.jsonc"
sed 's/^/    /' "$STAGE/wrangler.jsonc"

if [ "$DRY_RUN" = 1 ]; then
  echo "==> dry-run：未执行部署"
  echo "    暂存目录内容："
  find "$STAGE" -maxdepth 2 -not -path '*/site/*' | sed 's/^/      /'
  echo "    站点文件数 $FILES ，体积 $SIZE"
  [ -n "$DOMAIN" ] && echo "    将绑定自定义域名: $DOMAIN"
  exit 0
fi

echo "==> 部署"
( cd "$STAGE" && npx --yes wrangler@latest deploy )

if [ -n "$VERIFY" ]; then
  echo "==> 校验 $VERIFY"
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 30 "$VERIFY" || echo 000)"
  echo "    HTTP $code"
  if [ "$code" != "200" ]; then
    echo "校验未通过（期望 200）。若刚部署完，可能是版本传播需要几秒，稍后重试。" >&2
    exit 1
  fi
fi

echo "==> 完成"
[ -n "$DOMAIN" ] && echo "    自定义域名: https://$DOMAIN/"
echo "    后续更新：改动 $SRC 后重新执行本脚本即可"
