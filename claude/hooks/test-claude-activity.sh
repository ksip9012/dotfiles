#!/bin/bash
# claude-activity.sh の試し。記録・表示・split を変えたら回す。
# 使い方: bash test-claude-activity.sh [claude-activity.sh のパス]（省略すると同じフォルダのもの）
# 普段の記録には触れない（XDG_STATE_HOME を試し用の場所に替える）。
# 本物の WezTerm には触れない（wezterm を、渡された引数を記録するだけのものに差し替える）。

script=${1:-$(cd "$(dirname "$0")" && pwd)/claude-activity.sh}
T=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/ca-test.XXXXXX")" && pwd -P)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/proj" "$T/other" "$T/bin"
export XDG_STATE_HOME=$T/state CLAUDE_PROJECT_DIR=$T/proj WEZTERM_PANE=7 PATH=$T/bin:$PATH
logs=$T/state/claude-activity
pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
ng() { fail=$((fail + 1)); echo "NG   $1"; }
# 名前 期待する文字列 実際（含んでいれば ok）
has() { case "$3" in *"$2"*) ok "$1" ;; *) ng "$1（「$2」がない）: $3" ;; esac; }
hasnt() { case "$3" in *"$2"*) ng "$1（「$2」がある）: $3" ;; *) ok "$1" ;; esac; }

# hook に渡す入力。$1 = 会話の ID、$2 = 出来事、$3 = 足す JSON
ev() {
    local extra=${3:-'{}'}
    jq -cn --arg s "$1" --arg e "$2" --argjson x "$extra" '{session_id: $s, hook_event_name: $e} + $x' | bash "$script" log
}
# 表示から色の指定を除いたもの。$1 = 高さ、$2 = 幅、$3 = フォルダ
show() { (cd "${3:-$T/proj}" && LINES=$1 COLUMNS=$2 bash "$script" once) | perl -pe 's/\e\[[0-9;]*[mK]//g'; }
# 一番広い行の表示の幅（全角は 2桁）
widest() { perl -CSD -ne 's/\e\[[0-9;]*[mK]//g; chomp; my $n = 0; $n += /[\p{EA=W}\p{EA=F}]/ ? 2 : 1 for /\X/g; $m = $n if $n > $m; END { print $m + 0 }'; }

# --- 記録 ---
ev s1 UserPromptSubmit '{"prompt":"ひみつの依頼"}'
ev s1 PreToolUse "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$T/proj/a.txt\"}}"
ev s1 PostToolUse "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$T/proj/a.txt\"},\"tool_response\":{\"content\":\"ひみつの中身\"}}"
ev s1 PreToolUse '{"tool_name":"Bash","tool_input":{"command":"echo ひみつのコマンド","description":"テストを実行する"}}'
file=$(ls "$logs"/*-s1.jsonl 2>/dev/null)
[ "$(wc -l <"$file" 2>/dev/null)" -eq 4 ] && ok "会話ごとのファイルに 1行ずつ記録する" || ng "記録の行数: $(cat "$file")"
jq -se 'all(.[]; keys - ["t", "session", "dir", "pane", "event", "tool", "path", "desc"] == [])' "$file" >/dev/null \
    && ok "決めた項目だけを残す" || ng "余計な項目: $(cat "$file")"
hasnt "依頼の文・中身・コマンドの全文・出力は残さない" ひみつ "$(cat "$file")"
has "ペインの ID とフォルダを残す" "\"dir\":\"$T/proj\",\"pane\":\"7\"" "$(cat "$file")"
has "Bash の説明文を残す" '"desc":"テストを実行する"' "$(cat "$file")"

before=$(cat "$logs"/* | wc -l)
echo 'こわれた入力' | bash "$script" log; s1=$?
ev s1 Notification
ev '../x' UserPromptSubmit
[ "$s1" -eq 0 ] && [ "$(cat "$logs"/* | wc -l)" -eq "$before" ] && [ ! -e "$T/state/x.jsonl" ] \
    && ok "こわれた入力・ほかの出来事・おかしな会話の ID は記録せず、0 で終わる" || ng "終了コード $s1 / $(ls -R "$T/state")"
echo '{"session_id":"s9","hook_event_name":"Stop"}' | XDG_STATE_HOME=/dev/null/x bash "$script" log 2>&1
[ $? -eq 0 ] && ok "書けない場所でも 0 で終わる" || ng "書けない場所での終了コード"
start=$(perl -MTime::HiRes=time -e 'print time')
ev s1 PostToolUse '{"tool_name":"Bash","tool_input":{"description":"テストを実行する"}}'
took=$(perl -MTime::HiRes=time -e "print int((time - $start) * 1000)")
[ "$took" -lt 500 ] && ok "hook は待たせない（${took}ms）" || ng "hook が遅い（${took}ms）"

touch -t "$(date -v-8d +%Y%m%d%H%M)" "$logs/123-old.jsonl"
touch -t "$(date -v-6d +%Y%m%d%H%M)" "$logs/123-recent.jsonl"
ev s1 UserPromptSubmit
[ ! -e "$logs/123-old.jsonl" ] && [ -e "$logs/123-recent.jsonl" ] && ok "7日より古い記録を消す" || ng "古い記録: $(ls "$logs")"
rm -f "$logs/123-recent.jsonl"

# --- 表示 ---
rm -f "${logs:?}"/*
has "記録がなければ待つ" "記録なし" "$(show 8 80)"

ev s1 UserPromptSubmit
out=$(show 8 80)
has "依頼を受けたら考え中" "● 考え中" "$out"
ev s1 PreToolUse "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$T/proj/src/main.sh\"}}"
out=$(show 8 80)
has "ツールが動いていれば実行中" "● 実行中" "$out"
has "  （今の作業をフォルダからの位置で出す）" "  Edit  src/main.sh" "$(sed -n 2p <<<"$out")"
ev s1 PostToolUseFailure "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$T/proj/src/main.sh\"}}"
out=$(show 8 80)
has "ツールが失敗しても終わったと数え、考え中に戻る" "● 考え中" "$out"
has "  （直前の作業を出す）" "直前: Edit  src/main.sh" "$out"
ev s1 PreToolUse "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$T/proj/README.md\"}}"
ev s1 PreToolUse "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$T/proj/src/main.sh\"}}"
ev s1 PostToolUse '{"tool_name":"Read"}'
ev s1 PostToolUse '{"tool_name":"Read"}'
ev s1 PreToolUse "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$HOME/.claude-activity-test\"}}"
ev s1 PostToolUse '{"tool_name":"Write"}'
ev s1 PreToolUse "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$T/proj/src/main.sh\"}}"
ev s1 PostToolUse '{"tool_name":"Edit"}'
ev s1 Stop
out=$(show 8 80)
has "依頼が終われば終わった" "● 終わった" "$out"
has "編集したファイルを新しい順に重ねずに出す（フォルダの外は ~ から）" "編集 2  src/main.sh  ~/.claude-activity-test" "$out"
has "読んだファイルを出す" "読んだ 2  src/main.sh  README.md" "$out"
has "履歴に依頼の終わりを出す" "── 終わった" "$(tail -n 1 <<<"$out")"

# 経過時間: 1分5秒前に始まった依頼
rm -f "${logs:?}"/*
mkdir -p "$logs"
key=$(printf '%s' "$T/proj" | cksum | cut -d' ' -f1)
now=$(date +%s)
jq -cn --argjson t "$((now - 65))" --arg d "$T/proj" '{t: $t, session: "s2", dir: $d, pane: "7", event: "prompt"}' >"$logs/$key-s2.jsonl"
has "経過時間を出す" "1分0" "$(show 8 80 | head -n 1)"
jq -cn --argjson t "$((now - 3))" --arg d "$T/proj" '{t: $t, session: "s2", dir: $d, pane: "7", event: "stop"}' >>"$logs/$key-s2.jsonl"
has "終わったら、かかった時間を出す" "1分02秒" "$(show 8 80 | head -n 1)"

# 同じフォルダの一番新しい会話（/clear で会話が替わる）
touch -t "$(date -v-1M +%Y%m%d%H%M)" "$logs/$key-s2.jsonl"
CLAUDE_PROJECT_DIR=$T/other ev o1 UserPromptSubmit
CLAUDE_PROJECT_DIR=$T/other ev o1 PreToolUse '{"tool_name":"Bash","tool_input":{"description":"ほかのフォルダの作業"}}'
hasnt "ほかのフォルダの会話は出さない" "ほかのフォルダ" "$(show 8 80)"
has "  （そのフォルダでは出す）" "ほかのフォルダの作業" "$(show 8 80 "$T/other")"
has "/clear の前の会話" "● 終わった" "$(show 8 80)"
ev s3 UserPromptSubmit
has "/clear のあとは新しい会話に切り替わる" "● 考え中" "$(show 8 80)"

# 高さと幅
for i in $(seq 1 60); do ev s3 PreToolUse "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$T/proj/とても長い名前のファイル-$i.md\"}}"; done
ev s3 PreToolUse '{"tool_name":"Bash","tool_input":{"description":"日本語のとても長い説明文で、画面の幅を超えるかどうかを確かめるためのもの"}}'
for size in "8 40" "8 80" "3 20" "50 200" "8 7"; do
    set -- $size
    out=$(cd "$T/proj" && LINES=$1 COLUMNS=$2 bash "$script" once)
    lines=$(printf '%s\n' "$out" | wc -l | tr -d ' ')
    width=$(printf '%s\n' "$out" | widest)
    [ "$lines" -eq "$1" ] && [ "$width" -le "$2" ] && ok "高さ $1・幅 $2 に収まる（$lines 行・最大 $width 桁）" \
        || ng "高さ $1・幅 $2 に収まらない（$lines 行・最大 $width 桁）: $out"
done
# 依頼・Read 60回・Bash の 62件のうち、新しい 46件（Read の 16回目から）
has "  （高さ 50 なら履歴を 46 行出す）" "-16.md" "$(show 50 200 | sed -n 5p)"
has "  （幅に収まらないところは … で切る）" "…" "$(show 8 40 | sed -n 2p)"

# --- split ---
cat >"$T/bin/wezterm" <<EOF
#!/bin/sh
echo "\$*" >>"$T/wezterm.log"
case "\$2" in
    list)
        # タブ 0: 会話 7・nvim 8・ターミナル 9 / タブ 1: ペイン 20
        printf '[{"tab_id":0,"pane_id":7,"title":"claude"},{"tab_id":0,"pane_id":8,"title":"nvim"},{"tab_id":0,"pane_id":9,"title":"zsh"},{"tab_id":1,"pane_id":20,"title":"zsh"}'
        [ -n "\$CA_OPEN" ] && printf ',{"tab_id":0,"pane_id":11,"title":"claude-activity"}'
        echo ']'
        ;;
    split-pane) echo 12 ;;
esac
EOF
chmod +x "$T/bin/wezterm"
split() { : >"$T/wezterm.log"; (cd "$T/other" && WEZTERM_PANE=$1 bash "$script" split 2>&1); }

out=$(split 9)
if grep -qxF "cli split-pane --pane-id 7 --bottom --cells 8 --cwd $T/proj -- $script" "$T/wezterm.log" \
    && [ "$(tail -n 1 "$T/wezterm.log")" = "cli activate-pane --pane-id 9" ]; then
    ok "同じタブの会話のペインの下に 8行で開き、打ったペインに戻る"
else
    ng "wezterm の引数: $(cat "$T/wezterm.log") / $out"
fi
CA_OPEN=1 split 9 >/dev/null
grep -q '^cli split-pane' "$T/wezterm.log" && ng "すでに開いていても足した" || ok "すでに開いていれば足さない"
split 20 >/dev/null
grep -q '^cli split-pane' "$T/wezterm.log" && ng "ほかのタブの会話の下に開いた" || ok "ほかのタブの会話の下には開かない"
(unset WEZTERM_PANE; cd "$T/proj" && bash "$script" split >/dev/null 2>&1) && ng "WezTerm の外で 0 で終わった" || ok "WezTerm の外では開かない"

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
