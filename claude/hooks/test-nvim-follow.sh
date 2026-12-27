#!/bin/bash
# nvim-follow.sh mark の「ほかのディレクトリの nvim を知らせる」「WezTerm で隣に開く」
# 「つながっていれば、ファイルを nvim に開くよう Claude に伝える」と、
# 送り先が返事をしないときもすぐ終わることを試す。
# 使い方: bash test-nvim-follow.sh [nvim-follow.sh のパス]（省略すると同じフォルダのもの）
# 普段の nvim には触れない（XDG_STATE_HOME を試し用の場所に替える）。
# 本物の WezTerm には触れない（wezterm を、渡された引数を記録するだけのものに差し替える）。
# 右のペインは $NF_RIGHT（get-pane-direction が返す id）、上のペイン 8 の前面のプロセスは $NF_PS（ps の出力）で決める。
# $NF_BELOW があれば、右の列の下にもペイン 10（前面はシェル）がある。右に分割すると、ペイン 9 ができる。
# $NF_UNDER があれば、会話のペイン 7 の下にペイン 12（claude-activity の欄）がある。
# $NF_OPENED があれば、前に右に分割したペイン 9 が残っている。
hook=${1:-$(dirname "$0")/nvim-follow.sh}
T=/tmp/nf-test.$$
mkdir -p "$T/state/nvim/claude" "$T/home" "$T/proj" "$T/bin"
cat >"$T/bin/wezterm" <<EOF
#!/bin/sh
echo "\$*" >>"$T/wezterm.log"
case "\$2" in
    get-pane-direction) [ -n "\$NF_RIGHT" ] && echo "\$NF_RIGHT" ;;
    split-pane) case "\$*" in *--right*) echo 9 ;; *) echo 11 ;; esac ;;
    list)
        pane() { printf '{"tab_id":%s,"pane_id":%s,"left_col":%s,"top_row":%s,"size":{"cols":90,"rows":25},"tty_name":"/dev/ttys00%s"}' "\$@"; }
        # ほかのタブのペイン 20 は、下にあるとも右の列にあるとも数えない
        printf '['; pane 1 20 91 30 9; printf ','; pane 0 7 0 0 1
        [ -n "\$NF_RIGHT" ] && { printf ','; pane 0 8 91 0 2; }
        [ -n "\$NF_BELOW" ] && { printf ','; pane 0 10 91 26 3; }
        [ -n "\$NF_UNDER" ] && { printf ','; pane 0 12 0 26 5; }
        { grep -q -e --right "$T/wezterm.log" || [ -n "\$NF_OPENED" ]; } && { printf ','; pane 0 9 "\$([ -n "\$NF_RIGHT" ] && echo 46 || echo 91)" 0 4; }
        echo ']'
        ;;
    send-text) cat >"$T/sent" ;;
esac
EOF
cat >"$T/bin/ps" <<EOF
#!/bin/sh
case "\$*" in
    "-o stat=,comm= -t /dev/ttys002") printf '%b' "\$NF_PS" ;;
    "-o stat=,comm= -t /dev/ttys003") echo 'Ss+  -zsh' ;;
esac
EOF
chmod +x "$T/bin/wezterm" "$T/bin/ps"
export XDG_STATE_HOME=$T/state TMPDIR=$T CLAUDE_PROJECT_DIR=$T/proj PATH=$T/bin:$PATH
unset NVIM WEZTERM_PANE NF_RIGHT NF_PS NF_BELOW NF_UNDER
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
    grep -q '^cli split-pane .*--right' "$T/wezterm.log" && got=yes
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
split "同じ会話でも、閉じたあと（待ち受けていなければ）また開く" yes '{"session_id":"w1"}'
NF_OPENED=1 split "開いたペインが残っていれば（nvim が待ち受けていなくても）、もう1列足さない" no '{"session_id":"w1"}'
split "別の会話では開く" yes '{"session_id":"w2"}'
NVIM=$T/none.sock split "\$NVIM の中では開かない" no '{"session_id":"w3"}'

python3 -c "import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])" "$sockdir/$h.sock"
split "残骸のソケットだけなら開く" yes '{"session_id":"w4"}'
rm -f "$sockdir/$h.sock"

start "$T/proj" "$sockdir/$h.sock"
split "プロジェクトの nvim が待ち受けていれば開かない" no '{"session_id":"w5"}'
check "  （待ち受けているときも伝える）" hint "$out"
start "$T/proj" "$sockdir/$h.sock"
: >"$T/wezterm.log"
out=$(echo '{"session_id":"w1"}' | bash "$hook" mark)
if grep -qe '^cli split-pane' -e '^cli send-text' "$T/wezterm.log"; then
    fail=$((fail + 1)); echo "NG   開いた会話でも、nvim が動いている間は何も足さない: $(cat "$T/wezterm.log")"
else
    pass=$((pass + 1)); echo "ok   開いた会話でも、nvim が動いている間は何も足さない"
fi
check "  （nvim に開くよう伝える）" hint "$out"
stop "$sockdir/$h.sock"

# --- 右のペインがシェルなら、分割せずそこで起動する ---
sent() { # 名前 期待(split|send) 入力
    : >"$T/wezterm.log"
    rm -f "$T/sent"
    out=$(echo "$3" | bash "$hook" mark)
    local got=none
    grep -q '^cli split-pane .*--right' "$T/wezterm.log" && got='split'
    grep -q '^cli send-text' "$T/wezterm.log" && got='send'
    if [ "$got" = "$2" ]; then pass=$((pass + 1)); echo "ok   $1"; else fail=$((fail + 1)); echo "NG   $1（期待 $2 / 実際 ${got}）: $(cat "$T/wezterm.log")"; fi
}

NF_RIGHT=8 NF_PS='Ss+  -zsh\n' sent "右がシェル（ログインシェル）→ そこで起動" send '{"session_id":"r1"}'
expected=$(printf "\025env -C '%s' nvim \"+lua require('core.claude').mark()\"\n" "$(realpath "$T/proj")")
if [ "$(cat "$T/sent")" = "$expected" ] && grep -qxF "cli send-text --no-paste --pane-id 8" "$T/wezterm.log" \
    && [ "$(tail -n 1 "$T/wezterm.log")" = "cli activate-pane --pane-id 7" ]; then
    pass=$((pass + 1)); echo "ok   右のペインに会話のフォルダで起動するコマンドを送り、会話のペインに戻す"
else
    fail=$((fail + 1)); echo "NG   送った文字: $(cat -v "$T/sent") / wezterm の引数: $(cat "$T/wezterm.log")"
fi
NF_RIGHT=8 NF_PS='Ss+  /bin/bash\n' sent "同じ会話でも、閉じたあとはまた送る" send '{"session_id":"r1"}'
NF_RIGHT=8 NF_PS='Ss   -zsh\nS+   /opt/homebrew/bin/nvim\n' sent "右で vim などが動いていれば分割" split '{"session_id":"r2"}'
NF_RIGHT=8 NF_PS='Ss   fish\nS+   fish\n' sent "右がシェルの中のシェル → そこで起動" send '{"session_id":"r3"}'
NF_RIGHT='' sent "右にペインがなければ分割" split '{"session_id":"r4"}'

# --- nvim の下にターミナルを開く ---
below() { # 名前 期待(下に分割するペインの id。足さないなら none) nvim を起動するペイン(split|id) 入力
    : >"$T/wezterm.log"
    echo "$4" | bash "$hook" mark >/dev/null
    local got nvim_at want=none
    got=$(grep '^cli split-pane .*--bottom' "$T/wezterm.log")
    nvim_at=$(sed -n 's/^cli send-text .*--pane-id //p' "$T/wezterm.log")
    grep -q '^cli split-pane .*--right' "$T/wezterm.log" && nvim_at='split'
    [ "$2" = none ] || want="cli split-pane --pane-id $2 --bottom --percent 33 --cwd $(realpath "$T/proj")"
    if [ "${got:-none}" = "$want" ] && [ "$nvim_at" = "$3" ] \
        && [ "$(tail -n 1 "$T/wezterm.log")" = "cli activate-pane --pane-id 7" ]; then
        pass=$((pass + 1)); echo "ok   $1"
    else
        fail=$((fail + 1)); echo "NG   $1（期待 $want / nvim は $3）: $(cat "$T/wezterm.log")"
    fi
}

below "右に分割したとき、nvim の下に開いて会話に戻る" 9 split '{"session_id":"b1"}'
NF_RIGHT=8 NF_PS='Ss+  -zsh\n' below "右のシェルで起動したとき、その下に開いて会話に戻る" 8 8 '{"session_id":"b2"}'
NF_BELOW=1 below "右に分割したとき、下にペインがあれば足さない" none split '{"session_id":"b3"}'
NF_RIGHT=8 NF_BELOW=1 NF_PS='Ss+  -zsh\n' below "右のシェルで起動したとき、下にペインがあれば足さない" none 8 '{"session_id":"b4"}'
NF_RIGHT=10 NF_BELOW=1 NF_PS='Ss+  -zsh\n' below "右が上下ともシェルで、最後に使ったのが下でも、上で起動する" none 8 '{"session_id":"b5"}'
# 分割した nvim を閉じるとペインごと消え、下のターミナルだけが右に残る
NF_RIGHT=8 NF_PS='Ss+  -zsh\n' below "nvim を閉じたあと（右がターミナルだけ）、新しい会話で同じ形に戻る" 8 8 '{"session_id":"b6"}'
# 同じ会話で閉じたあと、次のメッセージで開き直す（b1 で右に分割して開いた会話）
NF_RIGHT=8 NF_PS='Ss+  -zsh\n' below "同じ会話で nvim を閉じたあと（右がターミナルだけ）、増やさずにそこで起動し、下に 1/3 で開く" 8 8 '{"session_id":"b1"}'
# 右のシェルで起動した nvim を閉じると、上はシェルに戻り、下のターミナルも残る（b2 の会話）
NF_RIGHT=8 NF_BELOW=1 NF_PS='Ss+  -zsh\n' below "同じ会話で、右のシェルの nvim を閉じたあと、上で起動し直し、下は足さない" none 8 '{"session_id":"b2"}'

# --- 会話の下に欄（claude-activity）があっても、右に nvim、その下にターミナルの形にする ---
NF_UNDER=1 below "会話の下に欄があれば、タブ全体を右に分割し、nvim の下にターミナルを開く" 9 split '{"session_id":"u1"}'
if grep -qxF "cli split-pane --pane-id 7 --top-level --right --cwd $(realpath "$T/proj") -- nvim +lua require('core.claude').mark()" "$T/wezterm.log"; then
    pass=$((pass + 1)); echo "ok   （タブ全体を分割する）"
else
    fail=$((fail + 1)); echo "NG   wezterm の引数: $(cat "$T/wezterm.log")"
fi
: >"$T/wezterm.log"
echo '{"session_id":"u2"}' | bash "$hook" mark >/dev/null
if grep -q -e --top-level "$T/wezterm.log"; then
    fail=$((fail + 1)); echo "NG   会話の下に欄がなければ、タブ全体は分割しない: $(cat "$T/wezterm.log")"
else
    pass=$((pass + 1)); echo "ok   会話の下に欄がなければ、タブ全体は分割しない"
fi
NF_UNDER=1 NF_RIGHT=8 NF_PS='Ss+  -zsh\n' below "会話の下に欄があっても、右のシェルで起動するときはそのまま" 8 8 '{"session_id":"u3"}'
NF_UNDER=1 NF_RIGHT=8 NF_PS='Ss+  -zsh\n' below "会話の下に欄があり、同じ会話で閉じたあとも、右の列で起動し直し、下に 1/3 で開く" 8 8 '{"session_id":"u1"}'

# --- 送り先が返事をしない（確認の文で入力を待っているなど）ときも、すぐ終わる ---
# 待ち受けて受け付けるが、何も返さない送り先
python3 -c "import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); s.listen(8); held=[]
while True: held.append(s.accept())" "$sockdir/$h.sock" &
hung=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -S "$sockdir/$h.sock" ] && break; sleep 0.2; done
echo hello >"$T/proj/a.txt"
quick() { # 名前 サブコマンド 入力。5秒より前に 0 で終われば ok。出力は $out に残す
    : >"$T/wezterm.log"
    local begin rc took
    begin=$(date +%s)
    out=$(echo "$3" | bash "$hook" "$2")
    rc=$?
    took=$(($(date +%s) - begin))
    if [ "$rc" -eq 0 ] && [ "$took" -lt 5 ]; then pass=$((pass + 1)); echo "ok   $1（${took}秒）"; else fail=$((fail + 1)); echo "NG   $1（終了 $rc / ${took}秒）"; fi
}
quick "返事がなくても mark はすぐ終わる" mark '{"session_id":"h1"}'
check "  （待ち受けてはいるので、nvim に開くよう伝える）" hint "$out"
if grep -q '^cli split-pane' "$T/wezterm.log"; then
    fail=$((fail + 1)); echo "NG   返事がないとき、隣にもう1つ開かない: $(cat "$T/wezterm.log")"
else
    pass=$((pass + 1)); echo "ok   返事がないとき、隣にもう1つ開かない"
fi
quick "返事がなくても open はすぐ終わる" open "{\"session_id\":\"h1\",\"tool_input\":{\"file_path\":\"$T/proj/a.txt\",\"new_string\":\"hello\"}}"
quick "返事がなくても view はすぐ終わる" view "{\"session_id\":\"h1\",\"tool_input\":{\"file_path\":\"$T/proj/a.txt\"}}"
quick "返事がなくても sync はすぐ終わる" sync '{"session_id":"h1"}'
quick "返事がなくても guard はすぐ終わる" guard "{\"session_id\":\"h1\",\"cwd\":\"$T/proj\",\"tool_input\":{\"command\":\"cat a.txt\"}}"
kill "$hung" 2>/dev/null; wait "$hung" 2>/dev/null
rm -f "$sockdir/$h.sock"

stop "$sockdir/home.sock"
rm -rf "$T"
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
