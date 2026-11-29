#!/bin/bash
#
# Claude Code の hook（UserPromptSubmit）: 文脈が大きくなったら、1つの会話で 1回だけ /compact を勧める。
# 目安は 40万トークン。どのリポジトリの会話にも効かせるため ~/.claude に置く。
# プロジェクトに自分の .claude/hooks/compact-hint.sh があるときは、そちらに任せて何もしない（二重に知らせない）。
# hook の失敗で Claude Code を止めないよう常に 0 で終わる（2 で終わるとユーザーの発言が止まるため）。
# 試し: bash test-compact-hint.sh

THRESHOLD=${COMPACT_HINT_THRESHOLD:-400000}
STATE_DIR=${COMPACT_HINT_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/claude-hooks/compact-hint}

[[ -n "$CLAUDE_PROJECT_DIR" && -e "$CLAUDE_PROJECT_DIR/.claude/hooks/compact-hint.sh" ]] && exit 0

input=$(cat) || exit 0
session=$(jq -r '.session_id // empty' <<<"$input" 2>/dev/null) || exit 0
transcript=$(jq -r '.transcript_path // empty' <<<"$input" 2>/dev/null) || exit 0
[[ -n "$session" && -f "$transcript" ]] || exit 0
[[ -e "$STATE_DIR/$session" ]] && exit 0

# 直前のメインの返事の文脈の大きさ（入力＋キャッシュの作成＋キャッシュの読み込み）
ctx=$(tail -n 200 "$transcript" 2>/dev/null \
    | jq -s 'map(select(.type == "assistant" and (.isSidechain | not) and .message.usage != null))
             | last | .message.usage
             | if . == null then 0 else
                 (.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0)
               end' 2>/dev/null) || exit 0
[[ "$ctx" =~ ^[0-9]+$ ]] || exit 0
((ctx > THRESHOLD)) || exit 0

mkdir -p "$STATE_DIR" 2>/dev/null && : >"$STATE_DIR/$session" 2>/dev/null

cat <<EOF
【要約のフック】この会話の文脈が $((ctx / 1000))k トークンになり、目安の $((THRESHOLD / 1000))k を超えました（この会話で 1回だけ出します）。
返事の文末で、一言だけ次を勧めてください:
- 話題が変わった、またはひと区切りしたなら /clear（その前に、決めたことや残りの作業が Issue・コミット・ファイルに残っているかを確かめる）
- 同じ話題が続くなら /compact と、残してほしいことの文案
EOF
exit 0
