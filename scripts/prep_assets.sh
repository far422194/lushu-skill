#!/usr/bin/env bash
# 素材预处理：压缩、转 JPG、重命名为英文、清理 macOS 垃圾文件
#
# 用法：
#   prep_assets.sh <素材目录> <输出目录> [最大边长=1600] [JPEG质量=82]
#
# 说明：
#   - 原图保持不动，只写输出目录。
#   - 输出文件名 = 原文件名（去掉扩展名）。中文名建议先在素材目录里改成英文，
#     或用 --rename 传入 "原名=新名" 映射（可重复）。
#   - 证书/聘书类图片不要放大：脚本不会放大超过原尺寸的图。
set -euo pipefail

SRC="${1:?用法: prep_assets.sh <素材目录> <输出目录> [最大边长] [质量]}"
OUT="${2:?用法: prep_assets.sh <素材目录> <输出目录> [最大边长] [质量]}"
MAX="${3:-1600}"
QUALITY="${4:-82}"
shift $(( $# >= 4 ? 4 : $# ))
declare -a RENAMES=()
while [ $# -gt 0 ]; do
  case "$1" in
    --rename) RENAMES+=("$2"); shift 2 ;;
    *) echo "未知参数: $1" >&2; exit 1 ;;
  esac
done

[ -d "$SRC" ] || { echo "素材目录不存在: $SRC" >&2; exit 1; }
mkdir -p "$OUT"

# 选择图像工具：优先 sips（macOS），其次 ffmpeg
if command -v sips >/dev/null 2>&1; then
  TOOL=sips
elif command -v ffmpeg >/dev/null 2>&1; then
  TOOL=ffmpeg
else
  echo "需要 sips（macOS）或 ffmpeg" >&2; exit 1
fi

apply_rename() {
  local name="$1"
  for pair in ${RENAMES[@]+"${RENAMES[@]}"}; do
    local from="${pair%%=*}" to="${pair#*=}"
    if [ "$name" = "$from" ]; then echo "$to"; return; fi
  done
  echo "$name"
}

count=0
while IFS= read -r -d '' file; do
  base="$(basename "$file")"
  stem="${base%.*}"
  ext="${base##*.}"
  case "$(echo "$ext" | tr '[:upper:]' '[:lower:]')" in
    png|jpg|jpeg|webp|gif|bmp|tiff|heic) ;;
    *) continue ;;
  esac

  target="$(apply_rename "$stem")"
  dest="$OUT/$target.jpg"

  if [ "$TOOL" = sips ]; then
    # sips -Z 会把小于目标值的图也放大，必须先判断原图尺寸。
    # 证书/聘书类图片放大只增加体积不增加清晰度。
    read -r ow oh <<<"$(sips -g pixelWidth -g pixelHeight "$file" 2>/dev/null \
      | awk '/pixelWidth/{w=$2} /pixelHeight/{h=$2} END{print w, h}')"
    if [ -n "${ow:-}" ] && [ "$ow" -gt 0 ] && [ "$oh" -gt 0 ] \
       && [ "$ow" -le "$MAX" ] && [ "$oh" -le "$MAX" ]; then
      # 原图已足够小：只转格式，不缩放
      sips -s format jpeg -s formatOptions "$QUALITY" "$file" --out "$dest" >/dev/null 2>&1
    else
      sips -s format jpeg -s formatOptions "$QUALITY" -Z "$MAX" "$file" --out "$dest" >/dev/null 2>&1
    fi
  else
    ffmpeg -loglevel error -y -i "$file" \
      -vf "scale='if(gt(iw,ih),min($MAX,iw),-2)':'if(gt(iw,ih),-2,min($MAX,ih))'" \
      -q:v 4 "$dest"
  fi

  dims="$(sips -g pixelWidth -g pixelHeight "$dest" 2>/dev/null | awk '/pixel/{printf "%s ", $2}')"
  printf '  %-28s -> %-24s %s\n' "$base" "$target.jpg" "${dims:-}"
  count=$((count + 1))
done < <(find "$SRC" -type f -print0)

# macOS tar/拷贝会产生 ._* 与 .DS_Store，部署前必须清掉
find "$OUT" -name '._*' -delete 2>/dev/null || true
find "$OUT" -name '.DS_Store' -delete 2>/dev/null || true

echo "完成：$count 张 -> $OUT （合计 $(du -sh "$OUT" | cut -f1)）"
