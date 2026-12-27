#!/bin/bash
# nvim-follow で Claude の作業から開くとき、送り先の nvim が入力を待って止まらないことを試す。
# - 終了した nvim が保存しなかった変更を残したスワップファイルがあっても、確認を出さず読み取り専用で開く
# - 動いている nvim のスワップファイルなら、今までどおり（Neovim の既定の設定で）そのまま開く
# - 長い通知でも「Press ENTER」を出さない
# 使い方: bash test-nvim-follow-prompts.sh
# 確認の文は画面（UI）がないと出ないので、script で端末を与えて nvim を起動する。
# 普段の nvim には触れない（XDG_STATE_HOME を試し用の場所に替え、--clean で claude.lua だけ読む）。
dir=$(cd "$(dirname "$0")" && pwd)
hook=$dir/nvim-follow.sh
T=$(realpath "$(mktemp -d /tmp/nf-prompt.XXXXXX)")
mkdir -p "$T/proj"
export XDG_STATE_HOME=$T/state CLAUDE_PROJECT_DIR=$T/proj TMPDIR=$T
unset NVIM WEZTERM_PANE
server=$T/state/nvim/claude/$(printf '%s' "$T/proj" | shasum -a 256 | cut -c1-12).sock
pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
ng() { fail=$((fail + 1)); echo "NG   $1"; }
ask() { timeout 2 nvim --server "$server" --remote-expr "$1" 2>/dev/null; }
send() { # サブコマンド ファイル
    echo "{\"tool_input\":{\"file_path\":\"$2\",\"new_string\":\"hello\"}}" | timeout 5 bash "$hook" "$1"
    sleep 0.5
}

cd "$T/proj" || exit 1
git init -q .
echo hello >a.txt
echo hello >b.txt
long=$(printf 'x%.0s' $(seq 120)).txt
echo hello >"$long"

# a.txt: 終了した nvim が保存しなかった変更を残したスワップファイル
nvim --clean --headless a.txt +'normal! ihi' +preserve >/dev/null 2>&1 &
pid=$!
sleep 1
kill -9 "$pid"
wait "$pid" 2>/dev/null
# b.txt: 動いている nvim が開いている
nvim --clean --headless --listen "$T/other.sock" b.txt >/dev/null 2>&1 &
other=$!

(sleep 60 | script -q /dev/null nvim --clean --listen "$T/ui.sock" --cmd "set rtp^=$dir/../../nvim" \
    -c "lua require('core.claude').setup()" >/dev/null 2>&1 &)
for _ in $(seq 20); do [ -S "$server" ] && break; sleep 0.2; done
[ -S "$server" ] || { echo "NG   送り先の nvim が起動しない"; exit 1; }

send open "$T/proj/a.txt"
got=$(ask 'fnamemodify(bufname(), ":t") .. " " .. &readonly .. " " .. mode(1)')
[ "$got" = "a.txt 1 n" ] && ok "保存しなかった変更のスワップファイルがあっても、入力を待たず読み取り専用で開く" \
    || ng "保存しなかった変更のスワップファイル（期待 'a.txt 1 n' / 実際 '$got'）"
ask 'execute("messages")' | grep -q '読み取り専用で開きました' && ok "  （読み取り専用で開いたと知らせる）" \
    || ng "  読み取り専用で開いたと知らせていない"

send open "$T/proj/b.txt"
got=$(ask 'fnamemodify(bufname(), ":t") .. " " .. &readonly .. " " .. mode(1)')
[ "$got" = "b.txt 0 n" ] && ok "動いている nvim のスワップファイルなら、今までどおり開く" \
    || ng "動いている nvim のスワップファイル（期待 'b.txt 0 n' / 実際 '$got'）"

got=$(ask 'len(nvim_get_autocmds({"event": "SwapExists"}))')
[ "$got" = 1 ] && ok "開いたあとは、確認を出さない設定を外す（自分で開くときは今までどおり確認が出る）" \
    || ng "SwapExists の自動コマンドが残っている（数 '$got'）"

# Claude が編集したファイル（b.txt）を出しているときに読んだファイルは、開かず通知だけにする
send view "$T/proj/$long"
got=$(ask 'mode(1)')
[ "$got" = n ] && ok "長い名前のファイルの通知でも「Press ENTER」を出さない" \
    || ng "長い通知（期待 'n' / 実際 '$got'）"
ask 'execute("messages")' | grep -q '…' && ok "  （1行に収まるよう切る）" || ng "  通知を切っていない"

ask 'execute("qa!")' >/dev/null
nvim --server "$T/other.sock" --remote-expr 'execute("qa!")' >/dev/null 2>&1
kill "$other" 2>/dev/null
wait "$other" 2>/dev/null
pkill -f "listen $T/ui.sock" 2>/dev/null
rm -rf "$T"
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
