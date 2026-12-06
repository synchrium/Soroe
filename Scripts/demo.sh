#!/bin/zsh
#
# README・Zenn・X のスクショ用の「見本モード」。
# 架空の作業フォルダー・資料・見積書・メールで、4 つの種類の組を作って Soroe を起動する。
# 保存場所（SOROE_HOME）を ~/Soroe-見本/.soroe に分けるので、ふだんの Soroe の組・記録には触らない。
# 会社名・本物のパスが写らない（フォルダーの名前は「Mac」「NAS」「OneDrive」「サーバー」）。
#
# 使い方:
#   Scripts/demo.sh setup       見本のフォルダーと組を作る（作り直す）
#   Scripts/demo.sh ja          日本語で起動（en なら English）。Soroe は /Applications のものを使う
#   Scripts/demo.sh stop        ミラーの元（メールの控え）を空っぽにする →「止めました」の画面を撮る
#   Scripts/demo.sh unstop      空っぽにしたものを戻す
#   Scripts/demo.sh clean       ~/Soroe-見本 を消す（撮り終わったら）
#
set -euo pipefail

DEMO=$HOME/Soroe-見本
SH=$DEMO/.soroe
APP=${SOROE_APP:-/Applications/Soroe.app}
HERE=${0:A:h}
PLAN=$HERE/../SoroeCore/.build/release/soroe-plan

put() { # put フォルダー 相対パス 中身 日時(touch -t)
    local f="$1/$2"; mkdir -p "${f:h}"; print -r -- "$3" > "$f"; touch -t "$4" "$f"
}

setup() {
    [[ -x $PLAN ]] || swift build --package-path "$HERE/../SoroeCore" -c release --product soroe-plan
    rm -rf "$DEMO"; mkdir -p "$SH"
    local old=202611180900

    # --- 仕事（双方向）：Mac ⇄ NAS
    for b in Mac NAS; do
        local d=$DEMO/$b/仕事
        put $d "見積/2026/見積書_A社.xlsx" "見積 1" $old
        put $d "見積/2026/見積書_B社.xlsx" "見積 B" $old
        put $d "見積/2025/見積書_C社.xlsx" "見積 C" $old
        put $d "資料/会議メモ.docx" "会議メモ" $old
        put $d "資料/要件一覧.xlsx" "要件 1" $old
        put $d "資料/議事録_0830.docx" "議事録" $old
        put $d "テンプレート/社内書式.dotx" "書式" $old
        put $d "テンプレート/請求書.xltx" "請求書" $old
    done
    # --- 資料の控え（足すだけ）：Mac → NAS
    for b in Mac NAS; do
        put $DEMO/$b/資料の控え "仕様書/外部仕様書_v3.docx" "仕様 v3" $old
        put $DEMO/$b/資料の控え "仕様書/画面一覧.xlsx" "画面" $old
        put $DEMO/$b/資料の控え "報告/週報_1127.md" "週報" $old
    done
    # --- メールの控え（ミラー）：Mac → OneDrive
    for b in Mac OneDrive; do
        put $DEMO/$b/メール "受信トレイ/2026-11.mbox" "mbox 11" $old
        put $DEMO/$b/メール "受信トレイ/2026-10.mbox" "mbox 10" $old
        put $DEMO/$b/メール "送信済み/2026-11.mbox" "sent" $old
    done
    # --- 共有の資料（お気に入り）：サーバーが正、Mac には一部だけ
    for f in "規格/社内規格_第1章.pdf" "規格/社内規格_第2章.pdf" "規格/社内規格_第3章.pdf" "様式/出張申請書.xlsx" "様式/経費精算書.xlsx" "マニュアル/新入社員向け.pdf"; do
        put $DEMO/サーバー/共有の資料 "$f" "$f" $old
    done
    for f in "規格/社内規格_第1章.pdf" "様式/出張申請書.xlsx"; do
        put $DEMO/Mac/共有の資料 "$f" "$f" $old
    done

    python3 - "$DEMO" "$SH" <<'PY'
import json, sys
demo, sh = sys.argv[1], sys.argv[2]
def pair(kind, left, right, names, main, allow, **kw):
    d = {"kind": kind, "left": f"{demo}/{left}", "right": f"{demo}/{right}", "names": names,
         "main": main, "allow_delete": allow, "backup": "side", "exclude": ["~$*", "cache", "*.tmp"], "mounts": {}}
    d.update(kw); return d
pairs = {
  "仕事": pair("both", "Mac/仕事", "NAS/仕事", ["Mac", "NAS"], "right", ["left"]),
  "資料の控え": pair("add", "Mac/資料の控え", "NAS/資料の控え", ["Mac", "NAS"], "right", ["left"]),
  "メールの控え": pair("mirror", "Mac/メール", "OneDrive/メール", ["Mac", "OneDrive"], "left", ["right"]),
  "共有の資料": pair("fav", "Mac/共有の資料", "サーバー/共有の資料", ["Mac", "サーバー"], "right", ["left"]),
}
json.dump(pairs, open(f"{sh}/pairs.json", "w"), ensure_ascii=False, indent=2)
PY

    # いまの中身を「前回そろえた」として記録する（SOROE_HOME を見本に向けて、ふだんの記録には触らない）
    for p in 仕事 資料の控え メールの控え 共有の資料; do SOROE_HOME=$SH "$PLAN" "$p" --run >/dev/null; done

    # そのあとに起きたこと：
    local now=$(date +%Y%m%d%H%M) later=$(date -v-2H +%Y%m%d%H%M)
    #   見積書_A社：Mac でも NAS でも直した（衝突）
    put $DEMO/Mac/仕事 "見積/2026/見積書_A社.xlsx" "見積 2（Mac で直した）" $(date -v-3H +%Y%m%d%H%M)
    put $DEMO/NAS/仕事 "見積/2026/見積書_A社.xlsx" "見積 2（別の PC で直した）!!" $later
    #   会議メモ：Mac で消した（消えた）
    rm "$DEMO/Mac/仕事/資料/会議メモ.docx"
    #   提案書：Mac で増えた（→ NAS）／要件一覧：NAS で直った（← Mac）
    put $DEMO/Mac/仕事 "資料/提案書.pptx" "提案書" $now
    put $DEMO/NAS/仕事 "資料/要件一覧.xlsx" "要件 2（NAS で直った）" $later
    #   資料の控え：Mac で新しい資料が増えた（→ NAS）
    put $DEMO/Mac/資料の控え "仕様書/外部仕様書_v4.docx" "仕様 v4" $now
    echo "✓ 見本を作りました: $DEMO"
    echo "  次: Scripts/demo.sh ja   （English なら en）"
}

launch() {
    local lang=${1:-ja}
    [[ -d $DEMO ]] || { echo "先に Scripts/demo.sh setup を実行してください"; exit 1; }
    open -n --env SOROE_HOME="$SH" --env SOROE_LANG="$lang" "$APP"
    echo "✓ 見本で起動しました（$lang）。Soroe の保存場所は $SH（ふだんの組には触りません）"
}

stop() {
    mkdir -p "$DEMO/.stash"; [[ -e $DEMO/.stash/メール ]] && { echo "もう空にしています"; return; }
    mv "$DEMO/Mac/メール" "$DEMO/.stash/メール"; mkdir -p "$DEMO/Mac/メール"
    echo "✓ ミラーの元（Mac/メール）を空にしました。Soroe で「メールの控え」を見なおすと止まります"
}
unstop() {
    [[ -e $DEMO/.stash/メール ]] || { echo "戻すものがありません"; return; }
    rmdir "$DEMO/Mac/メール" 2>/dev/null || true; mv "$DEMO/.stash/メール" "$DEMO/Mac/メール"; echo "✓ 戻しました"
}

clean() {
    pgrep -x Soroe >/dev/null && echo "※ Soroe が起動中です。見本の窓を閉じてから消してください" || true
    rm -rf "$DEMO" && echo "✓ $DEMO を消しました"
}

case "${1:-}" in
    setup) setup ;;
    ja|en) launch "$1" ;;
    stop) stop ;;
    unstop) unstop ;;
    clean) clean ;;
    *) sed -n '2,16p' "$0"; exit 1 ;;
esac
