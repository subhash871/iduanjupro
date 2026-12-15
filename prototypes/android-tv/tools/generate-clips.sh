#!/usr/bin/env bash
# 重新生成 media/ 下的三段演示片段（抽象渐变动画，无音轨，每段 96 秒）。需要 ffmpeg（含 libx264）。
# 评审要求控制仓库体积：640x360 @ 12fps / crf 36，三段合计约 300-500 KB。
# 用法：tools/generate-clips.sh [输出目录，默认 media]
set -euo pipefail

readonly OUT_DIR="${1:-$(dirname "$0")/../media}"
readonly SIZE="640x360"
readonly FPS=12
readonly DURATION_SECONDS=96

# 参数为一行配置：<渐变类型> <颜色0> <颜色1> <颜色2> <随机种子> <输出文件名>
generate_clip() {
  local type c0 c1 c2 seed name
  read -r type c0 c1 c2 seed name <<< "$1"
  ffmpeg -hide_banner -loglevel error -y -f lavfi \
    -i "gradients=s=${SIZE}:r=${FPS}:duration=${DURATION_SECONDS}:speed=0.015:nb_colors=3:type=${type}:c0=${c0}:c1=${c1}:c2=${c2}:seed=${seed}" \
    -c:v libx264 -pix_fmt yuv420p -crf 36 -preset slow -movflags +faststart -an "${OUT_DIR}/${name}"
}

mkdir -p "$OUT_DIR"
generate_clip "radial 0x2a1424 0xd0643c 0x141c36 7 clip-ember.mp4"
generate_clip "linear 0x0d1f33 0x3f8fd6 0x1a1238 11 clip-tide.mp4"
generate_clip "spiral 0x1a0f2e 0x9a4fd1 0x2b1a12 23 clip-aurora.mp4"
