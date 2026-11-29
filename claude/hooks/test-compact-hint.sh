#!/bin/bash
# compact-hint.sh の試し。目安や判定を変えたら回す。
# 使い方: bash test-compact-hint.sh [compact-hint.sh のパス]（省略すると同じフォルダのもの）
# hint = 勧める文が出る、pass = 何も出さない

set -uo pipefail
hook=${1:-$(cd "$(dirname "$0")" && pwd)/compact-hint.sh}
# 置き場所は $TMPDIR に明示する（sandbox の中では macOS の mktemp の既定の場所に書けないため）
tmp=$(mktemp -d "${TMPDIR:-/tmp}/compact-hint.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
export COMPACT_HINT_STATE_DIR=$tmp/state
mkdir -p "$tmp/proj" "$tmp/own/.claude/hooks"
: >"$tmp/own/.claude/hooks/compact-hint.sh"
fail=0

# 返事 1つ分のログの行。$1 = キャッシュの読み込み、$2 = サブエージェントか
line() {
    jq -cn --argjson r "$1" --argjson sc "${2:-false}" \
        '{type:"assistant",isSidechain:$sc,message:{usage:{input_tokens:2,cache_creation_input_tokens:1000,cache_read_input_tokens:$r,output_tokens:500}}}'
}

# $1 = 期待、$2 = 名前、$3 = 会話、$4 = ログ、$5 = プロジェクト（省略すると自分のフックのないもの）
t() {
    local expect="$1" name="$2" session="$3" transcript="$4" proj="${5:-$tmp/proj}" out rc got
    out=$(jq -cn --arg s "$session" --arg t "$transcript" '{session_id:$s,transcript_path:$t,prompt:"x"}' \
        | CLAUDE_PROJECT_DIR=$proj bash "$hook" 2>&1)
    rc=$?
    if [[ $rc -ne 0 ]]; then got="exit$rc"
    elif [[ -z "$out" ]]; then got=pass
    elif [[ "$out" == *"要約のフック"* ]]; then got=hint
    else got="?:$out"; fi
    if [[ "$got" == "$expect" ]]; then printf 'ok    %s\n' "$name"
    else printf 'NG    %s（期待 %s、実際 %s）\n' "$name" "$expect" "$got"; fail=1; fi
}

{ line 100000; echo '{"type":"user"}'; } >"$tmp/small.jsonl"
{ line 100000; line 450000; echo '{"type":"user"}'; } >"$tmp/big.jsonl"
{ line 450000; line 100000; } >"$tmp/after-compact.jsonl"
{ line 100000; line 900000 true; } >"$tmp/sidechain.jsonl"
{ line 398998; } >"$tmp/edge.jsonl"
printf 'not json\n' >"$tmp/broken.jsonl"

t pass "40万より小さい"                       s1 "$tmp/small.jsonl"
t hint "40万を超えた"                         s2 "$tmp/big.jsonl"
t pass "同じ会話の 2回目は出さない"             s2 "$tmp/big.jsonl"
t hint "別の会話なら出す"                     s3 "$tmp/big.jsonl"
t pass "要約のあとで小さくなった"               s4 "$tmp/after-compact.jsonl"
t pass "サブエージェントの大きな文脈は数えない"     s5 "$tmp/sidechain.jsonl"
t pass "目安ちょうど（40万）は出さない"           s6 "$tmp/edge.jsonl"
t pass "ログが壊れていても 0 で終わる"           s7 "$tmp/broken.jsonl"
t pass "ログがない"                         s8 "$tmp/none.jsonl"
t pass "プロジェクトに自分のフックがあれば任せる"   s9 "$tmp/big.jsonl" "$tmp/own"
t hint "任せたあとも、別のプロジェクトでは出す"     s9 "$tmp/big.jsonl"

exit $fail
