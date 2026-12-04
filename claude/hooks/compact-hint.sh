#!/bin/bash
#
# Claude Code の hook（UserPromptSubmit）: 文脈が大きくなったら、1つの会話で 1回だけ /compact を勧める。
# 目安（既定は 40万トークン）と計算は context-size.sh にまとめている。どのリポジトリの会話にも効かせるため ~/.claude に置く。
# プロジェクトに自分の .claude/hooks/compact-hint.sh があるときは、そちらに任せて何もしない（二重に知らせない）。
# hook の失敗で Claude Code を止めないよう常に 0 で終わる（2 で終わるとユーザーの発言が止まるため）。
# 試し: bash test-compact-hint.sh

# shellcheck source-path=SCRIPTDIR source=context-size.sh
source "$(dirname "$0")/context-size.sh" 2>/dev/null || exit 0
THRESHOLD=$CONTEXT_THRESHOLD
STATE_DIR=${COMPACT_HINT_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/claude-hooks/compact-hint}

[[ -n "$CLAUDE_PROJECT_DIR" && -e "$CLAUDE_PROJECT_DIR/.claude/hooks/compact-hint.sh" ]] && exit 0

input=$(cat) || exit 0
session=$(jq -r '.session_id // empty' <<<"$input" 2>/dev/null) || exit 0
transcript=$(jq -r '.transcript_path // empty' <<<"$input" 2>/dev/null) || exit 0
[[ -n "$session" && -f "$transcript" ]] || exit 0
[[ -e "$STATE_DIR/$session" ]] && exit 0

ctx=$(context_size "$transcript") || exit 0
((ctx > THRESHOLD)) || exit 0

mkdir -p "$STATE_DIR" 2>/dev/null && : >"$STATE_DIR/$session" 2>/dev/null

cat <<EOF
【要約のフック】この会話の文脈が $((ctx / 1000))k トークンになり、目安の $((THRESHOLD / 1000))k を超えました（この会話で 1回だけ出します）。
返事の文末で、一言だけ次を勧めてください:
- 話題が変わった、またはひと区切りしたなら /clear（その前に、決めたことや残りの作業が Issue・コミット・ファイルに残っているかを確かめる）
- 同じ話題が続くなら /compact と、残してほしいことの文案
EOF
exit 0
