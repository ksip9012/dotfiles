#!/bin/bash
# statusline.sh の試し。表示や色の境目を変えたら回す。
# 使い方: bash test-statusline.sh [statusline.sh のパス]（省略すると同じフォルダのもの）

set -uo pipefail
script=${1:-$(cd "$(dirname "$0")" && pwd)/statusline.sh}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/statusline.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
unset COMPACT_HINT_THRESHOLD
fail=0

# 返事 1つ分のログの行。$1 = キャッシュの読み込み、$2 = サブエージェントか
line() {
    jq -cn --argjson r "$1" --argjson sc "${2:-false}" \
        '{type:"assistant",isSidechain:$sc,message:{usage:{input_tokens:2,cache_creation_input_tokens:1000,cache_read_input_tokens:$r,output_tokens:500}}}'
}

# $1 = 期待する表示（色の付け方を含む）、$2 = 名前、$3 = ログ
t() {
    local expect="$1" name="$2" transcript="$3" got
    got=$(jq -cn --arg t "$transcript" '{session_id:"s",transcript_path:$t}' | bash "$script" 2>&1)
    if [[ "$got" == "$expect" ]]; then printf 'ok    %s\n' "$name"
    else printf 'NG    %s（期待 %q、実際 %q）\n' "$name" "$expect" "$got"; fail=1; fi
}

y=$'\033[33m' r=$'\033[31m' z=$'\033[0m'
{ line 181000; echo '{"type":"user"}'; } >"$tmp/mid.jsonl"
{ line 319000; } >"$tmp/warn.jsonl"
{ line 318000; } >"$tmp/below-warn.jsonl"
{ line 398998; } >"$tmp/edge.jsonl"
{ line 100000; line 899000; } >"$tmp/over.jsonl"
{ line 100000; line 900000 true; } >"$tmp/sidechain.jsonl"
printf 'not json\n' >"$tmp/broken.jsonl"

t "ctx 182k / 400k ▓▓▓▓░░░░░░"            "目安の半分ほど"                 "$tmp/mid.jsonl"
t "ctx 319k / 400k ▓▓▓▓▓▓▓░░░"            "80% の手前は色なし"              "$tmp/below-warn.jsonl"
t "${y}ctx 320k / 400k ▓▓▓▓▓▓▓▓░░${z}"    "80% から黄色"                   "$tmp/warn.jsonl"
t "${y}ctx 400k / 400k ▓▓▓▓▓▓▓▓▓▓${z}"    "目安ちょうど（40万）は黄色のまま"   "$tmp/edge.jsonl"
t "${r}ctx 900k / 400k ▓▓▓▓▓▓▓▓▓▓${z}"    "目安を超えたら赤、バーは満杯で止める" "$tmp/over.jsonl"
t "ctx 101k / 400k ▓▓░░░░░░░░"            "サブエージェントは数えない"         "$tmp/sidechain.jsonl"
t "ctx 0k / 400k ░░░░░░░░░░"              "ログが壊れていても 0 として出す"     "$tmp/broken.jsonl"
t "ctx 0k / 400k ░░░░░░░░░░"              "ログがない（会話の始め）"          "$tmp/none.jsonl"
COMPACT_HINT_THRESHOLD=200000 t "${y}ctx 182k / 200k ▓▓▓▓▓▓▓▓▓░${z}" "目安は環境変数で上書きできる" "$tmp/mid.jsonl"

exit $fail
