#!/bin/bash
#
# Claude Code が今何をしているかを記録し、別のペインで見る（focus mode では途中のツールの呼び出しが見えないため）。
#   claude-activity.sh log   … hook: 依頼の始まり・終わりと、ツールの開始・終了を記録する
#   claude-activity.sh       … 今のフォルダで一番新しい会話の作業を表示し、1秒ごとに更新する（Ctrl-C で終わる）
#   claude-activity.sh once  … 表示を 1回だけ出して終わる（高さと幅は $LINES・$COLUMNS、なければ端末から）
#   claude-activity.sh split … 同じタブの会話のペインの下に 8行の欄を開いて表示する。入力は打ったペインに残す
# 記録は会話ごとに $XDG_STATE_HOME/claude-activity/<フォルダの cksum>-<会話の ID>.jsonl へ 1行ずつ足す。
# 残すのは時刻・会話の ID・フォルダ・WezTerm のペインの ID・出来事・ツール名・ファイルのパス・Bash の説明文だけ。
# 依頼の文、ファイルの中身、コマンドの全文、ツールの出力は残さない。7日より古い記録は依頼の始まりに消す。

log_dir=${XDG_STATE_HOME:-$HOME/.local/state}/claude-activity

folder_key() {
    printf '%s' "$1" | cksum | cut -d' ' -f1
}

# hook。失敗しても Claude Code を止めないよう常に 0 で終わる（settings.json でも timeout を短くしている）
log_event() {
    local input project line session
    input=$(cat)
    project=$(realpath "${CLAUDE_PROJECT_DIR:-$PWD}" 2>/dev/null) || return 0
    line=$(jq -r --arg dir "$project" --arg pane "${WEZTERM_PANE:-}" --argjson t "$(date +%s)" '
        {UserPromptSubmit: "prompt", PreToolUse: "start", PostToolUse: "end", PostToolUseFailure: "end",
         Stop: "stop", StopFailure: "stop"}[.hook_event_name // ""] as $event
        | select($event and (.session_id | type == "string" and test("^[A-Za-z0-9_-]+$")))
        | {t: $t, session: .session_id, dir: $dir, pane: $pane, event: $event}
            + if .tool_name then {tool: .tool_name} else {} end
            + ((.tool_input.file_path // .tool_input.notebook_path) as $p
                | if $p | type == "string" then {path: $p} else {} end)
            + (.tool_input.description as $d
                | if .tool_name == "Bash" and ($d | type == "string") then {desc: $d} else {} end)
        | "\(.session)\t\(tojson)"' <<<"$input" 2>/dev/null) || return 0
    [ -n "$line" ] || return 0
    session=${line%%$'\t'*}
    mkdir -p "$log_dir" 2>/dev/null || return 0
    printf '%s\n' "${line#*$'\t'}" >>"$log_dir/$(folder_key "$project")-$session.jsonl" 2>/dev/null
    case "$line" in
        *'"event":"prompt"'*) find "$log_dir" -name '*.jsonl' -type f -mmin +10080 -delete 2>/dev/null ;;
    esac
    return 0
}

# 記録から表示の行を作る。$1 = 記録のファイル（空なら記録なし）、$2 = フォルダ、$3 = 高さ、$4 = 幅
render() {
    local file=$1 dir=$2 rows=$3 cols=$4
    {
        if [ -n "$file" ]; then
            cat "$file"
        fi
    } | jq -rRn --arg dir "$dir" --arg home "$HOME" --argjson rows "$rows" --argjson now "$(date +%s)" '
        def rel: if startswith($dir + "/") then .[($dir | length) + 1:]
            elif startswith($home + "/") then "~" + .[($home | length):] else . end;
        def dur: if . < 60 then "\(.)秒"
            elif . < 3600 then "\(. / 60 | floor)分\(. % 60 | tostring | if length < 2 then "0" + . else . end)秒"
            else "\(. / 3600 | floor)時間\(. % 3600 / 60 | floor | tostring | if length < 2 then "0" + . else . end)分" end;
        def clock: strflocaltime("%H:%M:%S");
        def what: [.tool, ((.path // empty) | rel), (.desc // empty)] | map(select(. != null)) | join("  ");
        # 触ったファイルを、新しいものから重ねずに並べる
        def files($tools): [.[] | select(.event == "start" and .path and IN(.tool; $tools[])) | .path | rel]
            | reverse | reduce .[] as $p ([]; if any(.[]; . == $p) then . else . + [$p] end);
        [inputs | fromjson? | select(type == "object")] as $all
        | ($dir | split("/") | last) as $name
        | if $all == [] then
            "\u001b[2m○ 記録なし\u001b[0m  \($name)",
            "  このフォルダの Claude Code の会話を待っています（\($dir)）"
          else
            ([$all | to_entries[] | select(.value.event == "prompt") | .key] | last // 0) as $from
            | $all[$from:] as $cur
            | $all[-1] as $last
            | ([$cur[] | select(.event == "start")] | length) as $starts
            | ([$cur[] | select(.event == "end")] | length) as $ends
            | (if $last.event == "stop" then "done" elif $starts > $ends then "run" else "think" end) as $state
            | ($cur[0].t) as $t0
            | (if $state == "done" then
                "\u001b[32m● 終わった\u001b[0m  \($last.t - $t0 | dur)  \($last.t | clock) に終了  \($name)"
              elif $state == "run" then
                "\u001b[33m● 実行中\u001b[0m  \($now - $t0 | dur)  \($name)"
              else
                "\u001b[36m● 考え中\u001b[0m  \($now - $t0 | dur)  \($name)" end),
              (if $state == "run" then "  " + ([$cur[] | select(.event == "start")] | last | what)
               elif $state == "think" then
                 ([$cur[] | select(.event == "start")] | last) as $prev
                 | if $prev then "  \u001b[2m直前:\u001b[0m " + ($prev | what) else "  \u001b[2m依頼を読んでいます\u001b[0m" end
               else "  \u001b[2m次の依頼を待っています\u001b[0m" end),
              ($cur | files(["Edit", "Write", "MultiEdit", "NotebookEdit"]) as $f
                | "\u001b[1m編集 \($f | length)\u001b[0m  " + ($f | join("  "))),
              ($cur | files(["Read"]) as $f
                | "\u001b[1m読んだ \($f | length)\u001b[0m  " + ($f | join("  "))),
              (if $rows > 4 then [$all[] | select(.event != "end")] | .[-($rows - 4):][] else empty end
                | "\u001b[2m\(.t | clock)\u001b[0m  "
                  + if .event == "prompt" then "── 依頼"
                    elif .event == "stop" then "── 終わった"
                    else what end)
          end' 2>/dev/null \
        | head -n "$rows" \
        | perl -CSD -ne '
            # 1行を幅に収める。全角（East Asian Width が W・F）は 2桁で数え、色の指定は数えない
            BEGIN { $w = shift }
            chomp;
            my @tok = /(\e\[[0-9;]*m|\X)/g;
            my ($n, $out, $cut) = (0, "", 0);
            my $total = 0;
            for (@tok) { $total += /^\e/ ? 0 : /^[\p{EA=W}\p{EA=F}]/ ? 2 : 1 }
            my $limit = $total > $w ? $w - 1 : $w;
            for (@tok) {
                if (/^\e/) { $out .= $_; next }
                my $cw = /^[\p{EA=W}\p{EA=F}]/ ? 2 : 1;
                if ($n + $cw > $limit) { $cut = 1; last }
                $out .= $_; $n += $cw;
            }
            $out .= "\x{2026}" if $cut;
            print $out, "\e[0m\e[K", (eof ? "" : "\n");
        ' "$cols"
}

# 今のフォルダの記録のうち、一番新しく書かれたもの（/clear で会話が替わると、次の依頼から新しいほうになる）
latest_file() {
    ls -t "$log_dir/$(folder_key "$1")"-*.jsonl 2>/dev/null | head -n 1
}

term_size() {
    local size
    { size=$(stty size </dev/tty); } 2>/dev/null
    rows=${LINES:-${size% *}} cols=${COLUMNS:-${size#* }}
    [[ "$rows" =~ ^[0-9]+$ ]] || rows=24
    [[ "$cols" =~ ^[0-9]+$ ]] || cols=80
}

view_once() {
    local dir rows cols
    dir=$(realpath "$PWD")
    term_size
    render "$(latest_file "$dir")" "$dir" "$rows" "$cols"
    echo
}

view() {
    local dir rows cols frame
    dir=$(realpath "$PWD")
    # split が「すでに開いているか」を見分けられるよう、ペインの題を付ける
    printf '\e]2;claude-activity\a\e[?25l\e[2J'
    trap 'printf "\e[?25h\e[0m\n"; exit 0' INT TERM HUP
    trap : WINCH
    while :; do
        term_size
        frame=$(render "$(latest_file "$dir")" "$dir" "$rows" "$cols")
        printf '\e[H%s\e[J' "$frame"
        # 窓の大きさが変わったら（WINCH）待たずに描き直す
        sleep 1 &
        wait $! 2>/dev/null
    done
}

# 同じタブの会話のペインの下に欄を開く
split() {
    if [ -z "$WEZTERM_PANE" ]; then
        echo "claude-activity split: WezTerm の中で動かしてください" >&2
        return 1
    fi
    local panes tab file last pane dir self
    panes=$(wezterm cli list --format json) || return 1
    tab=$(jq --argjson me "$WEZTERM_PANE" '.[] | select(.pane_id == $me) | .tab_id' <<<"$panes")
    if jq -e --argjson tab "${tab:-null}" 'any(.[]; .tab_id == $tab and .title == "claude-activity")' \
        <<<"$panes" >/dev/null; then
        echo "claude-activity split: このタブにはもう開いています"
        return 0
    fi
    # 新しく書かれた記録から順に、ペインがこのタブにある会話を探す
    while IFS= read -r file; do
        last=$(tail -n 1 "$file")
        pane=$(jq -r '.pane // empty' <<<"$last" 2>/dev/null)
        [[ "$pane" =~ ^[0-9]+$ ]] || continue
        jq -e --argjson tab "${tab:-null}" --argjson id "$pane" \
            'any(.[]; .tab_id == $tab and .pane_id == $id)' <<<"$panes" >/dev/null || continue
        dir=$(jq -r .dir <<<"$last")
        break
    done < <(ls -t "$log_dir"/*.jsonl 2>/dev/null)
    if [ -z "$dir" ]; then
        echo "claude-activity split: このタブに Claude Code の会話が見つかりません（依頼を 1つ送ると見つかります）" >&2
        return 1
    fi
    self=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
    wezterm cli split-pane --pane-id "$pane" --bottom --cells 8 --cwd "$dir" -- "$self" >/dev/null || return 1
    # 分割すると入力が新しいペインに移るので、打ったペインに戻す
    wezterm cli activate-pane --pane-id "$WEZTERM_PANE"
}

case "$1" in
    log) log_event; exit 0 ;;
    once) view_once ;;
    split) split ;;
    '') view ;;
    *)
        echo "使い方: claude-activity [split]" >&2
        exit 2
        ;;
esac
