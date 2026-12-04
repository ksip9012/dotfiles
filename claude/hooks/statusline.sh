#!/bin/bash
#
# Claude Code のステータスライン: 今の会話の文脈の大きさを、目安に対するバーで出す。
# 例: ctx 182k / 400k ▓▓▓▓░░░░░░（目安の 80% 以上で黄色、目安を超えたら赤）
# 計算と目安は compact-hint.sh と同じ（context-size.sh）。/clear や /compact を勧めるのはフックの係で、ここは数字を見せるだけ。
# 試し: bash test-statusline.sh

WIDTH=10
WARN_PERCENT=80

# shellcheck source-path=SCRIPTDIR source=context-size.sh
source "$(dirname "$0")/context-size.sh" 2>/dev/null || exit 0

input=$(cat) || exit 0
transcript=$(jq -r '.transcript_path // empty' <<<"$input" 2>/dev/null) || exit 0
ctx=0
[[ -f "$transcript" ]] && { ctx=$(context_size "$transcript") || ctx=0; }

threshold=$CONTEXT_THRESHOLD
[[ "$threshold" =~ ^[0-9]+$ ]] && ((threshold > 0)) || exit 0
filled=$((ctx * WIDTH / threshold))
((filled > WIDTH)) && filled=$WIDTH
bar=
for ((i = 0; i < WIDTH; i++)); do
    if ((i < filled)); then bar+='▓'; else bar+='░'; fi
done

if ((ctx > threshold)); then color='\033[31m'
elif ((ctx * 100 >= threshold * WARN_PERCENT)); then color='\033[33m'
else color=''; fi
reset=; [[ -n "$color" ]] && reset='\033[0m'

printf "${color}ctx %dk / %dk %s${reset}\n" $((ctx / 1000)) $((threshold / 1000)) "$bar"
exit 0
