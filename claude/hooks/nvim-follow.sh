#!/bin/bash
#
# Claude Code の hook: Claude の作業を nvim に自動で追いかけさせる。
#   nvim-follow.sh open … PostToolUse (Edit/Write): 編集したファイルを開き、変更した行へ移動する
#   nvim-follow.sh view … PostToolUse (Read): プロジェクト内のテキストファイルを読んだら、読んだ位置を開く
#   nvim-follow.sh mark … UserPromptSubmit: ターンの始まりを nvim に記録する
#                         送り先があれば（隣に開いたときも）、ファイルを見せるときは nvim に開くよう Claude に伝える
#                         送り先がなければ、WezTerm の隣で nvim を開く（右がシェルならそこで、なければ分割）
#                         その下に、手で打つためのターミナルも開く（右の列の 1/3）
#                         途中で nvim を閉じたときも、次のメッセージで同じ形に開き直す
#                         開けず、ほかのディレクトリでだけ nvim が動いていれば、プロジェクトで起動するよう知らせる（1つの会話で1回）
#   nvim-follow.sh sync … Stop: 開いているファイルを読み込み直し、Bash などで変わったファイルも開く
#   nvim-follow.sh guard … PreToolUse (Bash): プロジェクト内のファイルを cat などで読むだけなら止め、Read を使わせる
# 送り先の nvim:
# 1. nvim の :terminal 内で動いていれば ($NVIM) その nvim
# 2. それ以外はプロジェクトディレクトリで起動した nvim（nvim/lua/core/claude.lua）
# どちらもなければ（mark を除き）何もしない。hook の失敗で Claude Code を止めないよう常に 0 で終わる。
# nvim が返事をしない（スワップファイルの確認などで入力を待っている）ときも止まらないよう、
# nvim の呼び出しは 1回 2秒までにする（settings.json の timeout 5秒より前に終わるように）。

project_dir=$(realpath "${CLAUDE_PROJECT_DIR:-$PWD}" 2>/dev/null) || exit 0
server="$NVIM"

# 送り先 $1 で式 $2 を評価する。返事が 2秒来なければ 124 で終わる
remote() {
    timeout 2 nvim --server "$1" --remote-expr "$2" 2>/dev/null
}
if [ -z "$server" ]; then
    hash=$(printf '%s' "$project_dir" | shasum -a 256 | cut -c1-12)
    server="${XDG_STATE_HOME:-$HOME/.local/state}/nvim/claude/$hash.sock"
fi

# 会話ごとの記録（noticed: 知らせた / opened: 隣に開いたペインの id）
# noticed はつながったら消し、また外れたときに知らせ直す
session_stamp() {
    local session
    session=$(jq -r '.session_id // empty' <<<"$input" 2>/dev/null)
    [ -n "$session" ] || return 1
    printf '%s/nvim-follow-%s-%s' "${TMPDIR:-/tmp}" "$1" "$session"
}

# 右の列のペインのうち、手前で動いているのがシェルだけのものを上から探し、その id を出す
# （右が上下に分かれていると、get-pane-direction は最後に使ったほうを返す。
#   下のターミナルで nvim を起動しないよう、同じ列を上から見る）
# （ペインの tty の前面のプロセスを見る。ログインシェルは -zsh の形）
right_shell_pane() {
    local right pane tty
    right=$(wezterm cli get-pane-direction Right --pane-id "$WEZTERM_PANE" 2>/dev/null)
    [ -n "$right" ] || return 1
    while read -r pane tty; do
        ps -o stat=,comm= -t "$tty" 2>/dev/null | awk '
            $1 ~ /\+/ { n++; c = $2; sub(/^-/, "", c); sub(/.*\//, "", c); if (c !~ /^(zsh|bash|fish)$/) other = 1 }
            END { exit !(n > 0 && !other) }' || continue
        echo "$pane"
        return 0
    done < <(wezterm cli list --format json 2>/dev/null | jq -r --argjson id "$right" '
        (.[] | select(.pane_id == $id)) as $r
        | map(select(.tab_id == $r.tab_id and .left_col == $r.left_col and .tty_name)) | sort_by(.top_row)[]
        | "\(.pane_id) \(.tty_name)"' 2>/dev/null)
    return 1
}

# 渡したペインの下（同じタブで、横の範囲が重なるところ）にペインがあるかを true / false で出す
# （get-pane-direction は --pane-id ではなく今いるペインから探すので、位置は list で見る）
pane_below() {
    wezterm cli list --format json 2>/dev/null | jq --argjson id "$1" '
        (.[] | select(.pane_id == $id)) as $p
        | any(.[]; .tab_id == $p.tab_id and .top_row > $p.top_row
            and .left_col < $p.left_col + $p.size.cols and .left_col + .size.cols > $p.left_col)' 2>/dev/null
}

# 渡した id のペインがまだあるか
pane_exists() {
    wezterm cli list --format json 2>/dev/null | jq -e --argjson id "$1" 'any(.[]; .pane_id == $id)' >/dev/null 2>&1
}

# 渡したペイン（nvim）の下にペインがなければ、下の 1/3 に会話のフォルダでターミナルを開く
# （nvim のペインは右の列全体なので、列の 1/3 になる）
open_terminal_below() {
    [ "$(pane_below "$1")" = false ] || return 0
    wezterm cli split-pane --pane-id "$1" --bottom --percent 33 --cwd "$project_dir" >/dev/null 2>&1
}

# 送り先の nvim がなければ、WezTerm の隣で、会話のフォルダで nvim を開く。
# 右のペインがシェルならそこで起動し、そうでなければ右に分割する。
# nvim が右側を全部使うと手で打つ場所がなくなるので、その下にターミナルも開く。
# 開いた nvim はまだ待ち受けていないので、このターンの始まりは起動したあとに自分で記録させる。
# nvim を閉じると、次のメッセージでまた開く（分割した nvim は閉じるとペインごと消え、
# 下のターミナルだけが右の列に残るので、そこで起動して同じ形に戻す）。
open_beside() {
    [ -n "$WEZTERM_PANE" ] && [ -z "$NVIM" ] || return 1
    local pane stamp
    stamp=$(session_stamp opened) || stamp=''
    if pane=$(right_shell_pane); then
        # env -C で起動し、右のシェルの cwd は変えない（fish でも同じ書き方で動く）。
        # 先に Ctrl-U で入力途中の文字を消す
        local dir=${project_dir//\'/\'\\\'\'}
        printf "\025env -C '%s' nvim \"+lua require('core.claude').mark()\"\n" "$dir" \
            | wezterm cli send-text --no-paste --pane-id "$pane" >/dev/null 2>&1 || return 1
    else
        # この会話で開いたペインが残っていれば（開いた nvim が待ち受けられずに動いているなど）、
        # メッセージのたびに右へ列を足さないよう、開かない
        [ -s "$stamp" ] && pane_exists "$(cat "$stamp")" && return 1
        # 会話の下に claude-activity の欄などがあると、会話のペインを分割した nvim は上の段だけになる。
        # そのときはタブ全体を分割し、右側を全部使わせる
        local top=()
        [ "$(pane_below "$WEZTERM_PANE")" = true ] && top=(--top-level)
        pane=$(wezterm cli split-pane --pane-id "$WEZTERM_PANE" "${top[@]}" --right --cwd "$project_dir" \
            -- nvim "+lua require('core.claude').mark()" 2>/dev/null) || return 1
    fi
    open_terminal_below "$pane"
    # 分割すると入力が新しいペインに移るので、会話のペインに戻す
    wezterm cli activate-pane --pane-id "$WEZTERM_PANE" >/dev/null 2>&1
    [ -n "$stamp" ] && echo "$pane" >"$stamp"
    return 0
}

# 送り先の nvim がないとき、ほかのディレクトリで nvim が動いていれば、プロジェクトで起動するよう知らせる
# （nvim を ~ などで起動すると、ソケットがそのディレクトリの名前で作られ、合図が届かない。
#   ソケットはディレクトリごとに分かれるので、ほかの nvim は閉じなくてよい）
notice_elsewhere() {
    [ -z "$NVIM" ] || return 0
    local stamp sock cwd=''
    stamp=$(session_stamp noticed) || return 0
    [ -e "$stamp" ] && return 0
    for sock in "${server%/*}"/*.sock; do
        [ -S "$sock" ] || continue
        # 異常終了で残ったソケットは数えない
        cwd=$(remote "$sock" 'getcwd()') && [ -n "$cwd" ] && break
        cwd=''
    done
    [ -n "$cwd" ] || return 0
    : >"$stamp"
    local msg="$project_dir で起動した Neovim がないため、Claude の作業を Neovim で追いかけていません。追いかけるには、$project_dir で nvim を起動してください。$cwd で開いている nvim は閉じなくて構いません（その nvim の中で :cd しても、追いかけるようにはなりません）。"
    jq -n --arg msg "$msg" '{systemMessage: $msg,
        hookSpecificOutput: {hookEventName: "UserPromptSubmit", additionalContext: ("nvim-follow: " + $msg + " このことをユーザーへの返答で一言伝えてください。")}}'
}

# 送り先の nvim があるとき、ファイルを見せるよう頼まれたら nvim に開くよう Claude に伝える
# （伝えないと、Claude は Bash で読んで中身を会話に写してしまう）
hint_show_in_nvim() {
    jq -n '{hookSpecificOutput: {hookEventName: "UserPromptSubmit", additionalContext:
        "nvim-follow: 隣の Neovim が Claude の作業を追いかけています。ファイルを見せて・開いてと頼まれたら、Read で読んで Neovim に開いてください（Bash で読んでも開きません）。中身は会話に書き写さないでください。"}}'
}

# mark は、送り先が待ち受けていなければ（異常終了で残ったソケットも含む）隣に開くか知らせる。
# mark が失敗しても（claude.lua の誤りなど）待ち受けていれば開かない。
# 返事がないときも待ち受けてはいるので、開かない
if [ "$1" = mark ]; then
    input=$(cat)
    remote "$server" "v:lua.require'core.claude'.mark()" >/dev/null
    status=$?
    if [ "$status" -eq 0 ] || [ "$status" -eq 124 ] || remote "$server" 1 >/dev/null; then
        stamp=$(session_stamp noticed) && rm -f "$stamp"
        hint_show_in_nvim
    elif open_beside; then
        hint_show_in_nvim
    else
        notice_elsewhere
    fi
    exit 0
fi

[ -S "$server" ] || exit 0

# Vim script の文字列リテラル用に ' を '' にエスケープして囲む
quote() {
    local escaped=${1//\'/\'\'}
    printf "'%s'" "$escaped"
}

# Bash のコマンドが、プロジェクト内のテキストファイルを読むだけのものか
# （cat・bat・less・more・head・tail・sed -n 'Np' にファイルを渡すだけ。パイプなどがあれば対象外）
reads_project_text() {
    case "$1" in
        '' | *[\|\;\&\<\>\$\`\(\)]* | *$'\n'*) return 1 ;;
    esac
    # 上で区切り文字や置換を除いてあるので、eval はクォートを解くだけになる
    set -f
    eval "set -- $1" 2>/dev/null || return 1
    set +f

    local cmd=$1 arg files=0
    shift
    case "$cmd" in
        cat | bat | less | more | head | tail) ;;
        sed)
            [ "$1" = -n ] && [[ "$2" =~ ^[0-9]+(,[0-9]+)?p$ ]] || return 1
            shift 2
            ;;
        *) return 1 ;;
    esac
    while [ $# -gt 0 ]; do
        arg=$1
        shift
        case "$cmd:$arg" in
            head:-[nc] | tail:-[nc]) shift; continue ;; # 行数・バイト数の引数を飛ばす
            *:-*) continue ;;
        esac
        case "$(realpath "$arg" 2>/dev/null)" in
            "$project_dir"/*) ;;
            *) return 1 ;;
        esac
        [ -f "$arg" ] && grep -Iq . "$arg" 2>/dev/null || return 1
        files=$((files + 1))
    done
    [ "$files" -gt 0 ]
}

case "$1" in
    open)
        input=$(cat)
        file_path=$(jq -r '.tool_input.file_path // empty' <<<"$input" 2>/dev/null)
        [ -n "$file_path" ] || exit 0
        # 移動先の目印: 書き込んだ文字列のうち、空白だけでない最初の行
        needle=$(jq -r '(.tool_input.new_string // .tool_input.edits[0].new_string // "")
            | split("\n") | map(select(test("\\S"))) | .[0] // ""' <<<"$input" 2>/dev/null)
        expr="v:lua.require'core.claude'.open($(quote "$file_path"), $(quote "$needle"))"
        ;;
    view)
        input=$(cat)
        file_path=$(jq -r '.tool_input.file_path // empty' <<<"$input" 2>/dev/null)
        # スキルや設定ファイルまで開かないよう、プロジェクト内のテキストファイルに限る
        # （プロジェクト内でも .claude/ などの隠しディレクトリにあるものは開かない）
        case "$(realpath "$file_path" 2>/dev/null)" in
            "$project_dir"/.* | "$project_dir"/*/.*) exit 0 ;;
            "$project_dir"/*) ;;
            *) exit 0 ;;
        esac
        grep -Iq . "$file_path" 2>/dev/null || exit 0
        line=$(jq -r '.tool_input.offset // 1' <<<"$input" 2>/dev/null)
        [[ "$line" =~ ^[0-9]+$ ]] || line=1
        expr="v:lua.require'core.claude'.view($(quote "$file_path"), $line)"
        ;;
    guard)
        input=$(cat)
        command=$(jq -r '.tool_input.command // empty' <<<"$input" 2>/dev/null)
        cwd=$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null)
        cd "${cwd:-$project_dir}" 2>/dev/null || exit 0
        reads_project_text "$command" || exit 0
        jq -n --arg reason "Neovim が Claude の作業を追いかけているので、プロジェクト内のファイルは Bash ではなく Read ツールで読んでください（Read で読むと Neovim でも開きます）。範囲を絞るときは offset・limit を使ってください。" \
            '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $reason}}'
        exit 0
        ;;
    sync) expr="v:lua.require'core.claude'.sync()" ;;
    *) exit 0 ;;
esac

remote "$server" "$expr" >/dev/null
exit 0
