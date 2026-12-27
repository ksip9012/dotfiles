#!/bin/bash
# claude-sessions.sh の試し。表示を変えたら回す。
# 使い方: bash test-claude-sessions.sh [claude-sessions.sh のパス]（省略すると同じフォルダのもの）
# 本物の会話のログには触れない（CLAUDE_CONFIG_DIR を試し用の場所に替える）。
script=${1:-$(cd "$(dirname "$0")" && pwd)/claude-sessions.sh}
T=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/cs-test.XXXXXX")" && pwd -P)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/my.proj" "$T/other"
export TZ=Asia/Tokyo CLAUDE_CONFIG_DIR=$T/config COMPACT_HINT_THRESHOLD=400000 LINES=30 COLUMNS=200
logs=$T/config/projects/$(printf '%s' "$T/my.proj" | sed 's/[^A-Za-z0-9]/-/g')
mkdir -p "$logs" "$T/config/projects/$(printf '%s' "$T/other" | sed 's/[^A-Za-z0-9]/-/g')"
pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
ng() { fail=$((fail + 1)); echo "NG   $1"; }
# 会話のログを書く。$1 = 会話の ID、$2 = 題（空なら書かない）、$3 = 文脈の大きさ、$4 = モデル
transcript() {
    {
        echo '{"type":"mode"}'
        echo '{"type":"user","timestamp":"2026-12-27T07:46:00.000Z"}'
        [ -n "$2" ] && jq -nc --arg t "$2" '{type: "ai-title", aiTitle: $t}'
        jq -nc --argjson c "$3" --arg m "$4" \
            '{type: "assistant", isSidechain: false, message: {model: $m, usage: {input_tokens: $c}}}'
        # サブエージェントの返事は数えない
        echo '{"type":"assistant","isSidechain":true,"message":{"model":"claude-haiku-4-5-20251001","usage":{"input_tokens":1}}}'
    } >"$logs/$1.jsonl"
}
plain() { (cd "$T/my.proj" && bash "$script" once) | perl -pe 's/\e\[[0-9;]*[mK]//g'; }

out=$(plain)
grep -q 'この 12時間に動いた会話はありません' <<<"$out" && ok "会話がなければそう出す" || ng "会話なし: $out"
[[ "$(sed -n 1p <<<"$out")" =~ ^[0-9]{2}:[0-9]{2}:[0-9]{2}\ \ [0-9]{4}-[0-9]{2}-[0-9]{2}\ \(.\)$ ]] \
    && ok "いちばん上に時計を出す" || ng "時計: $(sed -n 1p <<<"$out")"
grep -q '^my.proj の会話（直近 12時間）$' <<<"$out" && ok "フォルダの名前を見出しにする" || ng "見出し: $out"

transcript old 'きのうの会話' 1000 claude-opus-5-5
touch -t "$(date -v-13H +%Y%m%d%H%M)" "$logs/old.jsonl"
transcript a '前の会話' 50000 claude-sonnet-5-5
touch -t "$(date -v-90M +%Y%m%d%H%M)" "$logs/a.jsonl"
transcript b '今の会話' 350000 claude-opus-5-5
transcript c '' 450000 claude-haiku-4-5-20251001
touch -t "$(date -v-5M +%Y%m%d%H%M)" "$logs/c.jsonl"
jq -nc '{type: "ai-title", aiTitle: "ほかのフォルダの会話"}' >"$T/config/projects/$(printf '%s' "$T/other" | sed 's/[^A-Za-z0-9]/-/g')/x.jsonl"
out=$(plain)
echo "$out" | sed 's/^/     | /'

[ "$(grep -E '^[●○] ' <<<"$out" | sed -E 's/^[●○] //')" = "今の会話
（題はまだありません）
前の会話" ] && ok "直近 12時間の会話を、新しく動いたものから並べる（ほかのフォルダは出さない）" || ng "並び: $out"
grep -A1 '^● 今の会話$' <<<"$out" | grep -q '^  Opus 5.5 · ctx 350k / 400k ▓▓▓▓▓▓▓▓░░ · 16:46 から · 今$' \
    && ok "1分以内に動いた会話: 緑の印・モデル・文脈の大きさ・始めた時刻（サブエージェントは数えない）" || ng "今の会話: $out"
grep -A1 '^○ （題はまだありません）$' <<<"$out" | grep -q '^  Haiku 4.5 · ctx 450k / 400k ▓▓▓▓▓▓▓▓▓▓ · 16:46 から · 5分前$' \
    && ok "モデルの日付は出さず、目安を超えても棒は 10まで" || ng "題なし: $out"
grep -A1 '^○ 前の会話$' <<<"$out" | grep -q ' · 1時間30分前$' && ok "1時間を超えたら時間と分で出す" || ng "前の会話: $out"

raw=$( (cd "$T/my.proj" && bash "$script" once))
grep -q $'\033\\[33mctx 350k' <<<"$raw" && grep -q $'\033\\[31mctx 450k' <<<"$raw" \
    && ok "文脈が目安の 80% 以上で黄、超えたら赤" || ng "色: $(cat -v <<<"$raw")"

out=$( (cd "$T/my.proj" && COLUMNS=30 LINES=4 bash "$script" once) | perl -pe 's/\e\[[0-9;]*[mK]//g')
[ "$(grep -c '' <<<"$out")" -le 4 ] && perl -CSD -ne 'chomp; my $w = 0; $w += /[\p{EA=W}\p{EA=F}]/ ? 2 : 1 for /\X/g; exit 1 if $w > 30' <<<"$out" \
    && ok "窓の高さと幅に収める" || ng "幅・高さ: $out"

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
