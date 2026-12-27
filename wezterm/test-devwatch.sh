#!/bin/bash
# devwatch.sh の試し。開き方・見分け方を変えたら回す。
# 使い方: bash test-devwatch.sh [devwatch.sh のパス]（省略すると同じフォルダのもの）
# 本物の WezTerm には触れない（wezterm を、引数を記録し、決めた一覧を返すものに差し替える）。

script=${1:-$(cd "$(dirname "$0")" && pwd)/devwatch.sh}
T=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/dw-test.XXXXXX")" && pwd -P)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/proj" "$T/other" "$T/bin"
export WEZTERM_PANE=1 PATH=$T/bin:$PATH HOME=$T
pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
ng() { fail=$((fail + 1)); echo "NG   $1"; }

# list は $T/list.json を返す。spawn・split-pane は 10 から順にペインの ID を返す
cat >"$T/bin/wezterm" <<EOF
#!/bin/bash
echo "\$*" >>"$T/wezterm.log"
case "\$2" in
    list) cat "$T/list.json" ;;
    spawn | split-pane) n=\$(cat "$T/next"); echo \$((n + 1)) >"$T/next"; echo "\$n" ;;
esac
EOF
chmod +x "$T/bin/wezterm"
# $1 = 一覧の JSON、$2 = 打つフォルダ
run() {
    echo "$1" >"$T/list.json"
    echo 10 >"$T/next"
    : >"$T/wezterm.log"
    (cd "${2:-$T/proj}" && bash "$script" </dev/null 2>&1)
}
log() { cat "$T/wezterm.log"; }
# 4分割の画面のペイン。$1 = タブの題、$2 = 最初のペインの ID
board() {
    jq -n --arg t "$1" --argjson p "$2" '[
        {pane_id: $p,       tab_title: $t, left_col: 0,  top_row: 0},
        {pane_id: ($p + 1), tab_title: $t, left_col: 80, top_row: 0},
        {pane_id: ($p + 2), tab_title: $t, left_col: 0,  top_row: 40},
        {pane_id: ($p + 3), tab_title: $t, left_col: 80, top_row: 40}]'
}
mine='[{"pane_id":1,"tab_title":"","left_col":0,"top_row":0}]'
hooks=$(cd "$(dirname "$script")/../claude/hooks" && pwd)

# --- 新しく開く ---
run "$mine" >/dev/null
expect="cli list --format json
cli spawn --new-window --cwd $T/proj -- $hooks/claude-activity.sh
cli set-tab-title --pane-id 10 devwatch ~/proj
cli split-pane --pane-id 10 --right --percent 50 --cwd $T/proj -- lazygit
cli split-pane --pane-id 10 --bottom --percent 50 --cwd $T/proj -- btop
cli split-pane --pane-id 11 --bottom --percent 50 --cwd $T/proj -- $hooks/claude-sessions.sh
cli activate-pane --pane-id 13"
[ "$(log)" = "$expect" ] && ok "新しいウィンドウに 4分割で開き、右下の claude-sessions に移る" || ng "wezterm の引数: $(log)"

# --- 同じフォルダの画面がある ---
run "$(jq -s add <<<"$mine $(board 'devwatch ~/proj' 20)")" >/dev/null
[ "$(log)" = "cli list --format json
cli activate-pane --pane-id 23" ] && ok "同じフォルダの画面があれば、作らずに右下へ移る" || ng "wezterm の引数: $(log)"

# --- フォルダが違う ---
run "$(jq -s add <<<"$mine $(board 'devwatch ~/other' 20)")" >/dev/null
grep -q "^cli spawn --new-window --cwd $T/proj " "$T/wezterm.log" && ! grep -q kill-pane "$T/wezterm.log" \
    && ok "ほかのフォルダの画面には触れず、別のウィンドウに開く" || ng "wezterm の引数: $(log)"
run "$(jq -s add <<<"$mine $(board 'devwatch ~/proj/sub' 20)")" >/dev/null
grep -q "^cli spawn --new-window" "$T/wezterm.log" && ok "下のフォルダの画面とは区別する" || ng "wezterm の引数: $(log)"

# --- 一部が閉じている ---
run "$(jq -s add <<<"$mine $(board 'devwatch ~/proj' 20 | jq 'del(.[1])')")" >/dev/null
[ "$(grep -c '^cli kill-pane' "$T/wezterm.log")" -eq 3 ] && grep -q "^cli spawn --new-window" "$T/wezterm.log" \
    && ok "どれかが閉じていれば、残りを閉じて作り直す" || ng "wezterm の引数: $(log)"

# --- ホームの外・打つ場所 ---
echo "$mine" >"$T/list.json"; echo 10 >"$T/next"; : >"$T/wezterm.log"
(cd / && HOME=/nonexistent bash "$script" "$T/other" </dev/null >/dev/null)
grep -qxF "cli set-tab-title --pane-id 10 devwatch $T/other" "$T/wezterm.log" \
    && grep -q "^cli spawn --new-window --cwd $T/other " "$T/wezterm.log" \
    && ok "引数のフォルダで開き、ホームの外は絶対パスを題にする" || ng "wezterm の引数: $(log)"
: >"$T/wezterm.log"
out=$(WEZTERM_PANE='' bash "$script" 2>&1)
[ $? -ne 0 ] && [ ! -s "$T/wezterm.log" ] && ok "WezTerm の外では動かない" || ng "WezTerm の外: $out / $(log)"
out=$(bash "$script" "$T/nothing" 2>&1)
[ $? -ne 0 ] && [ ! -s "$T/wezterm.log" ] && ok "ないフォルダは開かない" || ng "ないフォルダ: $out / $(log)"

echo
echo "pass $pass / fail $fail"
[ "$fail" -eq 0 ]
