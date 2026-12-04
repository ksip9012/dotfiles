#!/bin/bash
#
# 会話の文脈の大きさの計算と目安を 1か所にまとめたもの。compact-hint.sh と statusline.sh が source する。
# 目安を変えるときはここの CONTEXT_THRESHOLD だけを直す（試しや一時的な変更は環境変数 COMPACT_HINT_THRESHOLD で上書きできる）。

# shellcheck disable=SC2034 # source した側で使う
CONTEXT_THRESHOLD=${COMPACT_HINT_THRESHOLD:-400000}

# 直前のメインの返事の文脈の大きさ（入力＋キャッシュの作成＋キャッシュの読み込み）を出す。
# $1 = 会話のログ（transcript）。返事がまだないときは 0。読めないときは何も出さず 1 で終わる。
context_size() {
    local ctx
    ctx=$(tail -n 200 "$1" 2>/dev/null \
        | jq -s 'map(select(.type == "assistant" and (.isSidechain | not) and .message.usage != null))
                 | last | .message.usage
                 | if . == null then 0 else
                     (.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0)
                   end' 2>/dev/null) || return 1
    [[ "$ctx" =~ ^[0-9]+$ ]] || return 1
    echo "$ctx"
}
