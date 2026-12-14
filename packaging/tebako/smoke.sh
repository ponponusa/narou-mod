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

# web が応答しないときの手がかりを集める（失敗時だけ）
diagnose_web() { # ポート, ログファイル
  local port="$1" log="$2"
  echo "----- $log"; cat "$log" || true
  echo "----- app log"; cat "$WORK/web-app.log" 2>/dev/null || echo "(なし)"
  echo "----- processes"
  if [ "${OS:-}" = "Windows_NT" ]; then
    tasklist //FI "IMAGENAME eq $(basename "$BIN")" || true
    netstat -ano | grep -i listen | grep -E ":$port\b" || echo "(port $port を listen しているものなし)"
  else
    ps -axo pid,ppid,stat,etime,command | grep -F "$(basename "$BIN")" | grep -v grep || true
    lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | grep -E ":$port\b" || echo "(port $port を listen しているものなし)"
  fi
  echo "----- curl localhost"; curl -sS -m 5 -o /dev/null -w "%{http_code}\n" "http://localhost:$port/" || true
  echo "----- .narou"; ls -la "$WORK/.narou" || true
  echo "----- narou-mod trace（直近のエラーログ）"; (cd "$WORK" && "$BIN" trace 2>&1 | tail -40) || true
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
# server-bind が未設定だと PC のプライベート IP で待ち受ける（LAN から開ける既定動作）。
# ランナーでは 127.0.0.1 に固定して確かめる（setting コマンドの確認も兼ねる）。
"$BIN" setting server-bind=127.0.0.1
# --log-file は付けない（Windows では子プロセスが STDOUT をログに付け替えるところで EACCES になる。tebako 外でも起きるかは未確認）
"$BIN" web -n -p "$PORT" --verbose --backtrace > web.log 2>&1 &
if wait_http "http://127.0.0.1:$PORT/" 90; then
  curl -fsS "http://127.0.0.1:$PORT/api/list" | head -c 300; echo
  summary "- web (Astro UI + /api/list): OK"
  stop_server
else
  diagnose_web "$PORT" web.log
  stop_server
  summary "- web: NG（90秒以内に応答なし）"
  # 子プロセスに渡る引数と同じ並びで直接起動してみる（引数の違いによるものかを見る）
  "$BIN" web --port "$((PORT + 3))" --no-browser --internal-boot > web_childargs.log 2>&1 &
  if wait_http "http://127.0.0.1:$((PORT + 3))/" 60; then
    summary "- web（子と同じ引数で直接起動）: OK"
  else
    diagnose_web "$((PORT + 3))" web_childargs.log
    summary "- web（子と同じ引数で直接起動）: NG"
  fi
  stop_server
  # 自己起動を通さず、子プロセス側の処理（--internal-boot）を直接動かして切り分ける
  "$BIN" web --internal-boot -n -p "$((PORT + 2))" --verbose > web_direct.log 2>&1 &
  if wait_http "http://127.0.0.1:$((PORT + 2))/" 90; then
    summary "- web --internal-boot（自己起動なし）: OK → 自己起動の経路に原因"
  else
    diagnose_web "$((PORT + 2))" web_direct.log
    summary "- web --internal-boot（自己起動なし）: NG → サーバ本体側に原因"
  fi
  stop_server
  FAILED=1
fi

# 5) 旧 UI の scss 実行時コンパイル（sass-embedded が中の dart-sass を子プロセスで起動する）
"$BIN" web -n -l -p "$((PORT + 1))" > web_legacy.log 2>&1 &
if wait_http "http://127.0.0.1:$((PORT + 1))/" 90 && curl -fsS "http://127.0.0.1:$((PORT + 1))/style.css" | head -c 200; then
  echo
  summary "- web --legacy の /style.css（scss コンパイル）: OK"
else
  cat web_legacy.log || true
  summary "- web --legacy の /style.css: NG（ログ参照）"
  FAILED=1
fi
stop_server

if [ "${FAILED:-0}" = 1 ]; then exit 1; fi
summary "- すべて OK"
