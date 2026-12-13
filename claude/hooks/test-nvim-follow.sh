#!/bin/bash
# nvim-follow.sh mark の「ほかのディレクトリの nvim を知らせる」「WezTerm で隣に開く」
# 「つながっていれば、ファイルを nvim に開くよう Claude に伝える」を試す。
# 使い方: bash test-nvim-follow.sh [nvim-follow.sh のパス]（省略すると同じフォルダのもの）
# 普段の nvim には触れない（XDG_STATE_HOME を試し用の場所に替える）。
# 本物の WezTerm には触れない（wezterm を、渡された引数を記録するだけのものに差し替える）。
# 右のペインは $NF_RIGHT（id）、そのペインの前面のプロセスは $NF_PS（ps の出力）で決める。
hook=${1:-$(dirname "$0")/nvim-follow.sh}
T=/tmp/nf-test.$$
mkdir -p "$T/state/nvim/claude" "$T/home" "$T/proj" "$T/bin"
cat >"$T/bin/wezterm" <<EOF
#!/bin/sh
echo "\$*" >>"$T/wezterm.log"
case "\$2" in
    get-pane-direction) [ -n "\$NF_RIGHT" ] && echo "\$NF_RIGHT" ;;
    list) echo '[{"pane_id":7,"tty_name":"/dev/ttys001"},{"pane_id":8,"tty_name":"/dev/ttys002"}]' ;;
    send-text) cat >"$T/sent" ;;
esac
EOF
cat >"$T/bin/ps" <<EOF
#!/bin/sh
[ "\$*" = "-o stat=,comm= -t /dev/ttys002" ] && printf '%b' "\$NF_PS"
EOF
chmod +x "$T/bin/wezterm" "$T/bin/ps"
export XDG_STATE_HOME=$T/state TMPDIR=$T CLAUDE_PROJECT_DIR=$T/proj PATH=$T/bin:$PATH
unset NVIM WEZTERM_PANE NF_RIGHT NF_PS
sockdir=$T/state/nvim/claude
h=$(printf '%s' "$(realpath "$T/proj")" | shasum -a 256 | cut -c1-12)
pass=0 fail=0
check() { # 名前 期待(empty|notice|hint) 出力
    local got=empty
    if jq -e .systemMessage <<<"$3" >/dev/null 2>&1; then
        got=notice
    elif jq -e '.hookSpecificOutput.additionalContext | startswith("nvim-follow: 隣の Neovim")' <<<"$3" >/dev/null 2>&1; then
        got=hint
    elif [ -n "$3" ]; then
        got="other"
    fi
    if [ "$got" = "$2" ]; then pass=$((pass + 1)); echo "ok   $1"; else fail=$((fail + 1)); echo "NG   $1（期待 $2 / 実際 ${got}）: $3"; fi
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
check "プロジェクトの nvim がある → nvim に開くよう伝える" hint "$(echo '{"session_id":"a"}' | bash "$hook" mark)"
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
    if [ "$got" = "$2" ]; then pass=$((pass + 1)); echo "ok   $1"; else fail=$((fail + 1)); echo "NG   $1（期待 $2 / 実際 ${got}）"; fi
}

split "送り先がなければ隣に開く" yes '{"session_id":"w1"}'
if grep -qxF "cli split-pane --pane-id 7 --right --cwd $(realpath "$T/proj") -- nvim +lua require('core.claude').mark()" "$T/wezterm.log" \
    && grep -qxF "cli activate-pane --pane-id 7" "$T/wezterm.log"; then
    pass=$((pass + 1)); echo "ok   隣に会話のフォルダで開き、会話のペインに戻す"
else
    fail=$((fail + 1)); echo "NG   wezterm の引数: $(cat "$T/wezterm.log")"
fi
check "開いたときは知らせず、nvim に開くよう伝える（ほかのディレクトリに nvim があっても）" hint "$out"
split "同じ会話の 2回目（閉じたあと）は開かない" no '{"session_id":"w1"}'
split "別の会話では開く" yes '{"session_id":"w2"}'
split "session_id がなければ開かない" no '{}'
NVIM=$T/none.sock split "\$NVIM の中では開かない" no '{"session_id":"w3"}'

python3 -c "import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])" "$sockdir/$h.sock"
split "残骸のソケットだけなら開く" yes '{"session_id":"w4"}'
rm -f "$sockdir/$h.sock"

start "$T/proj" "$sockdir/$h.sock"
split "プロジェクトの nvim が待ち受けていれば開かない" no '{"session_id":"w5"}'
check "  （待ち受けているときも伝える）" hint "$out"
stop "$sockdir/$h.sock"

# --- 右のペインがシェルなら、分割せずそこで起動する ---
sent() { # 名前 期待(split|send) 入力
    : >"$T/wezterm.log"
    rm -f "$T/sent"
    out=$(echo "$3" | bash "$hook" mark)
    local got=none
    grep -q '^cli split-pane' "$T/wezterm.log" && got='split'
    grep -q '^cli send-text' "$T/wezterm.log" && got='send'
    if [ "$got" = "$2" ]; then pass=$((pass + 1)); echo "ok   $1"; else fail=$((fail + 1)); echo "NG   $1（期待 $2 / 実際 ${got}）: $(cat "$T/wezterm.log")"; fi
}

NF_RIGHT=8 NF_PS='Ss+  -zsh\n' sent "右がシェル（ログインシェル）→ そこで起動" send '{"session_id":"r1"}'
expected=$(printf "\025env -C '%s' nvim \"+lua require('core.claude').mark()\"\n" "$(realpath "$T/proj")")
if [ "$(cat "$T/sent")" = "$expected" ] && grep -qxF "cli send-text --no-paste --pane-id 8" "$T/wezterm.log" \
    && ! grep -q '^cli activate-pane' "$T/wezterm.log"; then
    pass=$((pass + 1)); echo "ok   右のペインに会話のフォルダで起動するコマンドを送り、ペインは移らない"
else
    fail=$((fail + 1)); echo "NG   送った文字: $(cat -v "$T/sent") / wezterm の引数: $(cat "$T/wezterm.log")"
fi
NF_RIGHT=8 NF_PS='Ss+  /bin/bash\n' sent "同じ会話の 2回目は送らない" none '{"session_id":"r1"}'
NF_RIGHT=8 NF_PS='Ss   -zsh\nS+   /opt/homebrew/bin/nvim\n' sent "右で vim などが動いていれば分割" split '{"session_id":"r2"}'
NF_RIGHT=8 NF_PS='Ss   fish\nS+   fish\n' sent "右がシェルの中のシェル → そこで起動" send '{"session_id":"r3"}'
NF_RIGHT='' sent "右にペインがなければ分割" split '{"session_id":"r4"}'

stop "$sockdir/home.sock"
rm -rf "$T"
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
