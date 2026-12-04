#!/bin/bash
# statusline.sh の試し。表示や色の境目を変えたら回す。
# 使い方: bash test-statusline.sh [statusline.sh のパス]（省略すると同じフォルダのもの）

set -uo pipefail
script=${1:-$(cd "$(dirname "$0")" && pwd)/statusline.sh}
tmp=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/statusline.XXXXXX")" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
unset COMPACT_HINT_THRESHOLD
export GIT_CEILING_DIRECTORIES=$tmp # 試しのフォルダの外の git を拾わない
fail=0

# 返事 1つ分のログの行。$1 = キャッシュの読み込み、$2 = サブエージェントか
line() {
    jq -cn --argjson r "$1" --argjson sc "${2:-false}" \
        '{type:"assistant",isSidechain:$sc,message:{usage:{input_tokens:2,cache_creation_input_tokens:1000,cache_read_input_tokens:$r,output_tokens:500}}}'
}

# $1 = 期待する表示（色の付け方を含む）、$2 = 名前、$3 = ステータスラインへの入力（JSON）
t() {
    local expect="$1" name="$2" input="$3" got
    got=$(bash "$script" <<<"$input" 2>&1)
    if [[ "$got" == "$expect" ]]; then printf 'ok    %s\n' "$name"
    else printf 'NG    %s（期待 %q、実際 %q）\n' "$name" "$expect" "$got"; fail=1; fi
}

# 文脈の大きさの試し用の入力: git の外のフォルダ plain で、モデル名なし。$1 = ログ
ctx_input() { jq -cn --arg t "$1" --arg d "$tmp/plain" '{session_id:"s",transcript_path:$t,cwd:$d}'; }

# 場所とモデルの試し用の入力。$1 = 作業ディレクトリ、$2 = モデル名（空なら入れない）
loc_input() {
    jq -cn --arg t "$tmp/mid.jsonl" --arg d "$1" --arg m "${2-}" \
        '{session_id:"s",transcript_path:$t,workspace:{current_dir:$d}} + (if $m == "" then {} else {model:{display_name:$m}} end)'
}

y=$'\033[33m' r=$'\033[31m' c=$'\033[36m' z=$'\033[0m'
mkdir -p "$tmp/plain"
{ line 181000; echo '{"type":"user"}'; } >"$tmp/mid.jsonl"
{ line 319000; } >"$tmp/warn.jsonl"
{ line 318000; } >"$tmp/below-warn.jsonl"
{ line 398998; } >"$tmp/edge.jsonl"
{ line 100000; line 899000; } >"$tmp/over.jsonl"
{ line 100000; line 900000 true; } >"$tmp/sidechain.jsonl"
printf 'not json\n' >"$tmp/broken.jsonl"

echo '# 文脈の大きさ'
t "plain · ctx 182k / 400k ▓▓▓▓░░░░░░"            "目安の半分ほど"                 "$(ctx_input "$tmp/mid.jsonl")"
t "plain · ctx 319k / 400k ▓▓▓▓▓▓▓░░░"            "80% の手前は色なし"              "$(ctx_input "$tmp/below-warn.jsonl")"
t "plain · ${y}ctx 320k / 400k ▓▓▓▓▓▓▓▓░░${z}"    "80% から黄色"                   "$(ctx_input "$tmp/warn.jsonl")"
t "plain · ${y}ctx 400k / 400k ▓▓▓▓▓▓▓▓▓▓${z}"    "目安ちょうど（40万）は黄色のまま"   "$(ctx_input "$tmp/edge.jsonl")"
t "plain · ${r}ctx 900k / 400k ▓▓▓▓▓▓▓▓▓▓${z}"    "目安を超えたら赤、バーは満杯で止める" "$(ctx_input "$tmp/over.jsonl")"
t "plain · ctx 101k / 400k ▓▓░░░░░░░░"            "サブエージェントは数えない"         "$(ctx_input "$tmp/sidechain.jsonl")"
t "plain · ctx 0k / 400k ░░░░░░░░░░"              "ログが壊れていても 0 として出す"     "$(ctx_input "$tmp/broken.jsonl")"
t "plain · ctx 0k / 400k ░░░░░░░░░░"              "ログがない（会話の始め）"          "$(ctx_input "$tmp/none.jsonl")"
COMPACT_HINT_THRESHOLD=200000 t "plain · ${y}ctx 182k / 200k ▓▓▓▓▓▓▓▓▓░${z}" "目安は環境変数で上書きできる" "$(ctx_input "$tmp/mid.jsonl")"
COMPACT_HINT_THRESHOLD=abc t "plain" "目安が読めないときは ctx だけを外す" "$(ctx_input "$tmp/mid.jsonl")"

# 試しのリポジトリ dotfiles（main と feat/x、worktree の issue-1）
g() { git -C "$tmp/dotfiles" -c user.name=t -c user.email=t@example.invalid "$@" >/dev/null 2>&1; }
git init -q -b main "$tmp/dotfiles"
g commit -q --allow-empty -m init
g branch feat/x
g worktree add -q "$tmp/wt/issue-1" feat/x
git clone -q "$tmp/dotfiles" "$tmp/detached" 2>/dev/null
git -C "$tmp/detached" checkout -q --detach
hash=$(git -C "$tmp/detached" rev-parse --short HEAD)
mkdir -p "$tmp/dotfiles/sub"
ctx="ctx 182k / 400k ▓▓▓▓░░░░░░"

echo '# 場所とモデル'
t "dotfiles (main) · Opus 5.5 · $ctx"         "main にいる会話"                  "$(loc_input "$tmp/dotfiles" "Opus 5.5")"
t "dotfiles (main) · Opus 5.5 · $ctx"         "リポジトリの下のフォルダでもトップの名前" "$(loc_input "$tmp/dotfiles/sub" "Opus 5.5")"
t "dotfiles (${c}feat/x${z}) · Opus 5.5 · $ctx" "worktree でも元のリポジトリ名、main 以外は色" "$(loc_input "$tmp/wt/issue-1" "Opus 5.5")"
t "detached (${c}${hash}${z}) · Opus 5.5 · $ctx" "detached HEAD は短いハッシュ"      "$(loc_input "$tmp/detached" "Opus 5.5")"
t "plain · Opus 5.5 · $ctx"                   "git の外はディレクトリ名だけ"        "$(loc_input "$tmp/plain" "Opus 5.5")"
t "dotfiles (main) · $ctx"                    "モデル名がなければ外す"             "$(loc_input "$tmp/dotfiles")"

# 入力が壊れているとき: 場所は今のフォルダから出し、モデルと ctx（0）は出せる分だけ
got=$(cd "$tmp/plain" && printf 'not json' | bash "$script" 2>&1)
if [[ "$got" == "plain · ctx 0k / 400k ░░░░░░░░░░" ]]; then echo 'ok    入力が壊れていても行を出す'
else printf 'NG    入力が壊れていても行を出す（実際 %q）\n' "$got"; fail=1; fi

# git が失敗するとき（コマンドが必ず失敗する git を前に置く）
mkdir -p "$tmp/bin"; printf '#!/bin/sh\nexit 1\n' >"$tmp/bin/git"; chmod +x "$tmp/bin/git"
PATH="$tmp/bin:$PATH" t "dotfiles · Opus 5.5 · $ctx" "git が失敗してもディレクトリ名で出す" "$(loc_input "$tmp/dotfiles" "Opus 5.5")"

exit $fail
