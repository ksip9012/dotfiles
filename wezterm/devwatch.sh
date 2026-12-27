#!/bin/bash
#
# 2枚目のモニターで眺める 4分割の画面を、WezTerm の新しいウィンドウに開く（#175）。
#   devwatch [フォルダ] … 左上: claude-activity / 右上: lazygit / 左下: btop / 右下: claude-sessions（時計と会話の一覧）
#                         フォルダを省くと今のフォルダ
# 打つ場所は Claude の横（nvim-follow が nvim の下に開く）にあるので、ここには置かない（#181）。
# 同じフォルダの画面がすでにあれば、新しく作らずにそこへ移る（フォルダが違えば別のウィンドウ）。
# 見分けるため、タブの題を「devwatch <フォルダ>」にする。
# 4つのどれかが閉じていれば（lazygit を q で終えたなど）、残りを閉じて同じ形で作り直す。
# プログラムには、打ったシェルの PATH・LANG などがそのまま渡る（wezterm cli が環境を渡す）。

if [ -z "$WEZTERM_PANE" ]; then
    echo "devwatch: WezTerm の中で動かしてください" >&2
    exit 1
fi
dir=$(realpath "${1:-$PWD}" 2>/dev/null) && [ -d "$dir" ] || {
    echo "devwatch: フォルダがありません: ${1:-$PWD}" >&2
    exit 1
}
case "$dir" in
    "$HOME") title="devwatch ~" ;;
    "$HOME"/*) title="devwatch ~${dir#"$HOME"}" ;;
    *) title="devwatch $dir" ;;
esac
hooks=$(cd "$(dirname "$0")/../claude/hooks" && pwd)

# 見ているウィンドウを前に出す。wezterm cli には別のウィンドウを前に出す命令がないので、
# 打ったペインから wezterm.lua に合図を送り、そちらで出す（端末がなければ送らない）
focus_window() {
    wezterm cli activate-pane --pane-id "$1" >/dev/null 2>&1
    { printf '\e]1337;SetUserVar=devwatch_focus=%s\a' "$(printf '%s' "$1" | base64)" >/dev/tty; } 2>/dev/null
    return 0
}

# すでにある同じフォルダの画面のペイン（右下を最後に）
panes=$(wezterm cli list --format json | jq -r --arg title "$title" '
    [.[] | select(.tab_title == $title)] | sort_by(.left_col, .top_row) | .[].pane_id') || exit 1
if [ "$(wc -w <<<"$panes")" -eq 4 ]; then
    focus_window "$(tail -n 1 <<<"$panes")"
    exit 0
fi
for pane in $panes; do
    wezterm cli kill-pane --pane-id "$pane"
done

top_left=$(wezterm cli spawn --new-window --cwd "$dir" -- "$hooks/claude-activity.sh") || exit 1
wezterm cli set-tab-title --pane-id "$top_left" "$title"
top_right=$(wezterm cli split-pane --pane-id "$top_left" --right --percent 50 --cwd "$dir" -- lazygit) || exit 1
wezterm cli split-pane --pane-id "$top_left" --bottom --percent 50 --cwd "$dir" -- btop >/dev/null || exit 1
bottom_right=$(wezterm cli split-pane --pane-id "$top_right" --bottom --percent 50 --cwd "$dir" \
    -- "$hooks/claude-sessions.sh") || exit 1
focus_window "$bottom_right"
