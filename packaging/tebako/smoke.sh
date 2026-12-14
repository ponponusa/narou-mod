#!/usr/bin/env bash
# tebako でパッケージした narou-mod の動作確認（ネット接続なしで済む範囲）。
#   使い方: smoke.sh <バイナリの絶対パス> <narou-mod ソースの絶対パス> <make_fixture_novel.rb>
#   Linux / macOS / Windows（Git Bash）で同じスクリプトを使う。
set -euo pipefail
BIN="$1"; SRC="$2"; FIXTURE="$3"
PORT=${SMOKE_PORT:-4567}
summary() { [ -n "${GITHUB_STEP_SUMMARY:-}" ] && echo "$*" >> "$GITHUB_STEP_SUMMARY"; echo "$*"; }

stop_server() {
  if [ "${OS:-}" = "Windows_NT" ]; then
    taskkill //F //T //IM "$(basename "$BIN")" >/dev/null 2>&1 || true
  else
    pkill -f "$BIN" 2>/dev/null || true
  fi
  sleep 2
}

wait_http() { # URL, 秒
  local url="$1" limit="$2" i
  for ((i = 0; i < limit; i++)); do
    curl -fsS -o /dev/null "$url" 2>/dev/null && return 0
    sleep 1
  done
  return 1
}

summary "#### smoke: $(basename "$BIN")"

# 1) 起動時間（初回はランタイム展開を含む、2回目が通常の起動）
for n in 1 2; do
  s=$(date +%s%N 2>/dev/null || date +%s000000000)
  "$BIN" version
  e=$(date +%s%N 2>/dev/null || date +%s000000000)
  summary "- version ${n}回目: $(( (e - s) / 1000000 )) ms"
done

# 2) init（対話なし）
WORK="$(mktemp -d)"
cd "$WORK"
"$BIN" init --non-interactive
summary "- init: OK"

# 3) 合成小説を登録して convert（テキストのみ。AozoraEpub3 は使わない）
ruby "$FIXTURE" "$SRC" "$WORK" > fixture_dir.txt
"$BIN" convert 0 --no-epub --no-open
NOVEL_DIR="$(cat fixture_dir.txt | tr -d '\r')"
ls "$NOVEL_DIR"
ls "$NOVEL_DIR"/*.txt >/dev/null
summary "- convert (text): OK"

# 4) 新 Web UI（自己起動の子プロセス経由で動く）
"$BIN" web -n -p "$PORT" > web.log 2>&1 &
if wait_http "http://127.0.0.1:$PORT/" 90; then
  curl -fsS "http://127.0.0.1:$PORT/api/list" | head -c 300; echo
  summary "- web (Astro UI + /api/list): OK"
else
  cat web.log
  stop_server
  summary "- web: NG（90秒以内に応答なし）"
  exit 1
fi
stop_server

# 5) 旧 UI の scss 実行時コンパイル（sass-embedded が中の dart-sass を子プロセスで起動する）
"$BIN" web -n -l -p "$((PORT + 1))" > web_legacy.log 2>&1 &
if wait_http "http://127.0.0.1:$((PORT + 1))/" 90 && curl -fsS "http://127.0.0.1:$((PORT + 1))/style.css" | head -c 200; then
  echo
  summary "- web --legacy の /style.css（scss コンパイル）: OK"
else
  cat web_legacy.log || true
  summary "- web --legacy の /style.css: NG（ログ参照）"
  stop_server
  exit 1
fi
stop_server

summary "- すべて OK"
