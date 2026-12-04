#!/bin/bash
#
# Claude Code のステータスライン: どこで開いた会話か・今のモデル・今の会話の文脈の大きさを 1行で出す。
# 例: .dotfiles (main) · Opus 5.5 · ctx 182k / 400k ▓▓▓▓░░░░░░
# - リポジトリ名は git の本体のディレクトリ名（worktree の中でも元のリポジトリの名前を出す）。git の外ではディレクトリ名だけ
# - ブランチが main 以外のときはブランチ名に色を付ける。detached HEAD のときは短いハッシュを出す
# - 文脈の大きさは目安の 80% 以上で黄色、目安を超えたら赤。計算と目安は compact-hint.sh と同じ（context-size.sh）
#   /clear や /compact を勧めるのはフックの係で、ここは数字を見せるだけ
# どれかの部分が取れなくても、行を消さずに残りの部分を出す。
# 試し: bash test-statusline.sh

WIDTH=10
WARN_PERCENT=80
BRANCH_COLOR=$'\033[36m' # main 以外のブランチ（ctx の黄・赤と見分けるためシアン）
YELLOW=$'\033[33m' RED=$'\033[31m' RESET=$'\033[0m'

input=$(cat)
field() { jq -r "$1 // empty" <<<"$input" 2>/dev/null; }

# どこで開いた会話か: 「リポジトリ (ブランチ)」、git の外では「ディレクトリ」
location() {
    local dir top common name branch
    dir=$(field '.workspace.current_dir // .cwd')
    [[ -n "$dir" ]] || dir=$PWD
    if top=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) && [[ -n "$top" ]]; then
        name=${top##*/}
        common=$(git -C "$dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
        if [[ "$common" == */.git ]]; then name=${common%/.git}; name=${name##*/}; fi
        branch=$(git -C "$dir" symbolic-ref --short -q HEAD 2>/dev/null) \
            || branch=$(git -C "$dir" rev-parse --short HEAD 2>/dev/null) || branch=
        if [[ -z "$branch" ]]; then printf '%s' "$name"
        elif [[ "$branch" == main ]]; then printf '%s (%s)' "$name" "$branch"
        else printf '%s (%s%s%s)' "$name" "$BRANCH_COLOR" "$branch" "$RESET"; fi
    else
        dir=${dir%/}
        printf '%s' "${dir##*/}"
    fi
}

# 文脈の大きさ: 「ctx 182k / 400k ▓▓▓▓░░░░░░」。目安が読めないときは何も出さない
context() {
    # shellcheck source-path=SCRIPTDIR source=context-size.sh
    source "$(dirname "$0")/context-size.sh" 2>/dev/null || return
    local transcript ctx=0 threshold=$CONTEXT_THRESHOLD filled bar='' color='' reset='' i
    [[ "$threshold" =~ ^[0-9]+$ ]] && ((threshold > 0)) || return
    transcript=$(field '.transcript_path')
    [[ -f "$transcript" ]] && { ctx=$(context_size "$transcript") || ctx=0; }

    filled=$((ctx * WIDTH / threshold))
    ((filled > WIDTH)) && filled=$WIDTH
    for ((i = 0; i < WIDTH; i++)); do
        if ((i < filled)); then bar+='▓'; else bar+='░'; fi
    done
    if ((ctx > threshold)); then color=$RED
    elif ((ctx * 100 >= threshold * WARN_PERCENT)); then color=$YELLOW; fi
    [[ -n "$color" ]] && reset=$RESET
    printf '%sctx %dk / %dk %s%s' "$color" $((ctx / 1000)) $((threshold / 1000)) "$bar" "$reset"
}

line=
for part in "$(location)" "$(field '.model.display_name')" "$(context)"; do
    [[ -n "$part" ]] || continue
    line+="${line:+ · }$part"
done
printf '%s\n' "$line"
exit 0
