#!/bin/bash
#
# 時計と、今のフォルダの Claude Code の会話の一覧を出す（devwatch の右下、#181）。
#   claude-sessions.sh      … 時計を半秒ごとに描き直し、会話の一覧は 5秒ごとに読み直す（Ctrl-C で終わる）
#   claude-sessions.sh once … 1回だけ出して終わる（高さと幅は $LINES・$COLUMNS、なければ端末から）
# 会話ごとに、題・モデル・文脈の大きさ・始めた時刻・最後に動いた時刻を出す。
# 出すのは直近 12時間に動いた会話で、新しく動いたものから。1分以内に動いた会話の印は緑にする。
# 会話のログは ~/.claude/projects/<フォルダの英数字以外を - にした名前>/<会話の ID>.jsonl（Claude Code の決めごと）。
# 文脈の大きさの計算と目安はステータスラインと同じ（context-size.sh）。
# 試し: bash test-claude-sessions.sh

HOURS=12
REFRESH=5 # 会話の一覧を読み直す間隔（秒）。ログは大きくなるので毎秒は読まない
WIDTH=10
WARN_PERCENT=80
GREEN=$'\033[32m' YELLOW=$'\033[33m' RED=$'\033[31m' DIM=$'\033[2m' BOLD=$'\033[1m' RESET=$'\033[0m'

# shellcheck source-path=SCRIPTDIR source=context-size.sh
source "$(dirname "$0")/context-size.sh" || exit 1

# 秒数を「3分」「1時間05分」の形に
duration() {
    local s=$1
    if ((s < 3600)); then printf '%d分' $((s / 60))
    else printf '%d時間%02d分' $((s / 3600)) $((s % 3600 / 60)); fi
}

# 会話 1つの 2行。$1 = 会話のログ、$2 = 今の時刻
session() {
    local file=$1 now=$2 mtime title start model ctx filled bar='' mark color='' i ago
    mtime=$(stat -f %m "$file" 2>/dev/null) || return
    title=$(grep -F '"type":"ai-title"' "$file" 2>/dev/null | tail -n 1 | jq -r '.aiTitle // empty' 2>/dev/null)
    start=$(head -n 100 "$file" | jq -r 'select(.timestamp) | .timestamp
        | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 | strflocaltime("%H:%M")' 2>/dev/null | head -n 1)
    model=$(tail -n 200 "$file" | jq -r 'select(.type == "assistant" and (.isSidechain | not)) | .message.model // empty
        | ltrimstr("claude-") | sub("-[0-9]{8}$"; "") | split("-")
        | (.[0][:1] | ascii_upcase) + .[0][1:] + (if length > 1 then " " + (.[1:] | join(".")) else "" end)' \
        2>/dev/null | tail -n 1)
    ctx=$(context_size "$file") || ctx=0

    filled=$((ctx * WIDTH / CONTEXT_THRESHOLD))
    ((filled > WIDTH)) && filled=$WIDTH
    for ((i = 0; i < WIDTH; i++)); do
        if ((i < filled)); then bar+='▓'; else bar+='░'; fi
    done
    if ((ctx > CONTEXT_THRESHOLD)); then color=$RED
    elif ((ctx * 100 >= CONTEXT_THRESHOLD * WARN_PERCENT)); then color=$YELLOW; fi
    if ((now - mtime < 60)); then mark="${GREEN}●${RESET}" ago='今'
    else mark="${DIM}○${RESET}" ago="$(duration $((now - mtime)))前"; fi

    printf '%s %s\n' "$mark" "${title:-（題はまだありません）}"
    printf '  %s · %sctx %dk / %dk %s%s · %s から · %s\n' "${model:-?}" "$color" $((ctx / 1000)) \
        $((CONTEXT_THRESHOLD / 1000)) "$bar" "${color:+$RESET}" "${start:-?}" "$ago"
}

# 会話の一覧（見出しを含む）。$1 = フォルダ
sessions() {
    local dir=$1 logs now file files=()
    logs=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/$(printf '%s' "$dir" | sed 's/[^A-Za-z0-9]/-/g')
    now=$(date +%s)
    printf '%s の会話%s（直近 %d時間）%s\n' "${dir##*/}" "$DIM" "$HOURS" "$RESET"
    while IFS= read -r -d '' file; do files+=("$file"); done \
        < <(find "$logs" -maxdepth 1 -name '*.jsonl' -mmin -$((HOURS * 60)) -print0 2>/dev/null)
    if [ ${#files[@]} -gt 0 ]; then
        while IFS= read -r file; do session "$file" "$now"; done < <(ls -t "${files[@]}")
    fi
    [ ${#files[@]} -gt 0 ] || printf '  %sこの %d時間に動いた会話はありません%s\n' "$DIM" "$HOURS" "$RESET"
}

clock() {
    printf '%s%s%s\n\n' "$BOLD" "$(LC_TIME=ja_JP.UTF-8 date '+%H:%M:%S  %Y-%m-%d (%a)')" "$RESET"
}

# 1行を幅に収める。全角（East Asian Width が W・F）は 2桁で数え、色の指定は数えない
fit() {
    head -n "$1" | perl -CSD -ne '
        BEGIN { $w = shift }
        chomp;
        my @tok = /(\e\[[0-9;]*m|\X)/g;
        my ($n, $out, $cut, $total) = (0, "", 0, 0);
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
    ' "$2"
}

term_size() {
    local size
    { size=$(stty size </dev/tty); } 2>/dev/null
    rows=${LINES:-${size% *}} cols=${COLUMNS:-${size#* }}
    [[ "$rows" =~ ^[1-9][0-9]*$ ]] || rows=24
    [[ "$cols" =~ ^[1-9][0-9]*$ ]] || cols=80
}

dir=$(realpath "$PWD")
case "$1" in
    once)
        term_size
        { clock; sessions "$dir"; } | fit "$rows" "$cols"
        echo
        ;;
    '')
        printf '\e]2;claude-sessions\a\e[?25l\e[2J'
        trap 'printf "\e[?25h\e[0m\n"; exit 0' INT TERM HUP
        trap : WINCH
        read_at=0 list=
        while :; do
            term_size
            if (($(date +%s) - read_at >= REFRESH)); then
                list=$(sessions "$dir")
                read_at=$(date +%s)
            fi
            printf '\e[H%s\e[J' "$({ clock; printf '%s\n' "$list"; } | fit "$rows" "$cols")"
            # 描くのに時間がかかっても秒が飛ばないよう、半秒ごとに描く。
            # 窓の大きさが変わったら（WINCH）待たずに描き直す
            sleep 0.5 &
            wait $! 2>/dev/null
        done
        ;;
    *)
        echo "使い方: claude-sessions.sh [once]" >&2
        exit 2
        ;;
esac
