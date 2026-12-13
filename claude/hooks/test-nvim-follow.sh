#!/bin/bash
# nvim-follow.sh mark の「ほかのディレクトリの nvim を知らせる」と「WezTerm で隣に開く」を試す。
# 使い方: bash test-nvim-follow.sh [nvim-follow.sh のパス]（省略すると同じフォルダのもの）
# 普段の nvim には触れない（XDG_STATE_HOME を試し用の場所に替える）。
# 本物の WezTerm は分割しない（wezterm を、渡された引数を記録するだけのものに差し替える）。
hook=${1:-$(dirname "$0")/nvim-follow.sh}
T=/tmp/nf-test.$$
mkdir -p "$T/state/nvim/claude" "$T/home" "$T/proj" "$T/bin"
printf '#!/bin/sh\necho "$*" >>"%s/wezterm.log"\n' "$T" >"$T/bin/wezterm"
chmod +x "$T/bin/wezterm"
export XDG_STATE_HOME=$T/state TMPDIR=$T CLAUDE_PROJECT_DIR=$T/proj PATH=$T/bin:$PATH
unset NVIM WEZTERM_PANE
sockdir=$T/state/nvim/claude
h=$(printf '%s' "$(realpath "$T/proj")" | shasum -a 256 | cut -c1-12)
pass=0 fail=0
check() { # 名前 期待(empty|notice) 出力
    local got=empty
    [ -n "$3" ] && got=notice
    if [ "$got" = "$2" ]; then pass=$((pass + 1)); echo "ok   $1"; else fail=$((fail + 1)); echo "NG   $1（期待 $2 / 実際 $got）: $3"; fi
}
start() { (cd "$1" && nvim --clean --headless --listen "$2" >/dev/null 2>&1 &); for _ in 1 2 3 4 5 6 7 8 9 10; do [ -S "$2" ] && return; sleep 0.2; done; }
stop() { nvim --server "$1" --remote-expr 'execute("qa!")' >/dev/null 2>&1; rm -f "$1"; }

check "nvim なし" empty "$(echo '{"session_id":"a"}' | bash "$hook" mark)"

python3 -c "import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])" "$sockdir/stale.sock"
check "残骸のソケットだけ" empty "$(echo '{"session_id":"a"}' | bash "$hook" mark)"
rm -f "$sockdir/stale.sock"

start "$T/home" "$sockdir/home.sock"
out=$(echo '{"session_id":"a"}' | bash "$hook" mark)
check "別ディレクトリの nvim" notice "$out"
echo "     systemMessage: $(jq -r .systemMessage <<<"$out")"
jq -e '.hookSpecificOutput.hookEventName == "UserPromptSubmit"' <<<"$out" >/dev/null || { fail=$((fail + 1)); echo "NG   JSON の形"; }
check "同じ会話の 2回目" empty "$(echo '{"session_id":"a"}' | bash "$hook" mark)"
check "別の会話" notice "$(echo '{"session_id":"b"}' | bash "$hook" mark)"
check "open では出さない" empty "$(echo '{"session_id":"c","tool_input":{"file_path":"x"}}' | bash "$hook" open)"

start "$T/proj" "$sockdir/$h.sock"
check "プロジェクトの nvim がある" empty "$(echo '{"session_id":"a"}' | bash "$hook" mark)"
stop "$sockdir/$h.sock"
check "つながったあとにまた外れたら知らせ直す" notice "$(echo '{"session_id":"a"}' | bash "$hook" mark)"

check "WezTerm の外では開かない" empty "$(cat "$T/wezterm.log" 2>/dev/null)"

# --- WezTerm で隣に開く ---
export WEZTERM_PANE=7
split() { # 名前 期待(yes|no) 入力。結果の出力は $out に残す
    : >"$T/wezterm.log"
    out=$(echo "$3" | bash "$hook" mark)
    local got=no
    grep -q '^cli split-pane' "$T/wezterm.log" && got=yes
    if [ "$got" = "$2" ]; then pass=$((pass + 1)); echo "ok   $1"; else fail=$((fail + 1)); echo "NG   $1（期待 $2 / 実際 $got）"; fi
}

split "送り先がなければ隣に開く" yes '{"session_id":"w1"}'
if grep -qxF "cli split-pane --pane-id 7 --right --cwd $(realpath "$T/proj") -- nvim +lua require('core.claude').mark()" "$T/wezterm.log" \
    && grep -qxF "cli activate-pane --pane-id 7" "$T/wezterm.log"; then
    pass=$((pass + 1)); echo "ok   隣に会話のフォルダで開き、会話のペインに戻す"
else
    fail=$((fail + 1)); echo "NG   wezterm の引数: $(cat "$T/wezterm.log")"
fi
check "開いたときは知らせない（ほかのディレクトリに nvim があっても）" empty "$out"
split "同じ会話の 2回目（閉じたあと）は開かない" no '{"session_id":"w1"}'
split "別の会話では開く" yes '{"session_id":"w2"}'
split "session_id がなければ開かない" no '{}'
NVIM=$T/none.sock split "\$NVIM の中では開かない" no '{"session_id":"w3"}'

python3 -c "import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])" "$sockdir/$h.sock"
split "残骸のソケットだけなら開く" yes '{"session_id":"w4"}'
rm -f "$sockdir/$h.sock"

start "$T/proj" "$sockdir/$h.sock"
split "プロジェクトの nvim が待ち受けていれば開かない" no '{"session_id":"w5"}'
stop "$sockdir/$h.sock"

stop "$sockdir/home.sock"
rm -rf "$T"
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
