#!/bin/zsh
#
# README・Zenn・X のスクショ用の「見本モード」。
# 架空の作業フォルダー・資料・見積書・メールで、4 つの種類の組を作って Soroe を起動する。
# 保存場所（SOROE_HOME）を ~/Soroe-見本/.soroe に分けるので、ふだんの Soroe の組・記録には触らない。
# 会社名・本物のパスが写らない（フォルダーの名前は「Mac」「NAS」「OneDrive」「サーバー」）。
#
# 使い方:
#   Scripts/demo.sh setup [ja|en]  見本のフォルダーと組を作る（作り直す）。en は組・フォルダー・ファイルの名前も英語（~/Soroe-demo）
#   Scripts/demo.sh ja          日本語で起動（en なら English）。Soroe は /Applications のものを使う
#   Scripts/demo.sh stop        ミラーの元（メールの控え）を空っぽにする →「止めました」の画面を撮る
#   Scripts/demo.sh unstop      空っぽにしたものを戻す
#   Scripts/demo.sh clean       ~/Soroe-見本 を消す（撮り終わったら）
#
set -euo pipefail

# 名前の表。setup ja|en で作ったほうを、ほかのコマンドは自動で見つける（英語の見本があれば英語）
if [[ ${1:-} == setup && ${2:-ja} == en ]] || { [[ ${1:-} != setup ]] && [[ -d $HOME/Soroe-demo ]]; }; then
    DEMO=$HOME/Soroe-demo
    P_WORK=Work; P_ADD="Archive"; P_MAIL="Mail backup"; P_FAV="Shared docs"
    D_WORK=Work; D_ADD=Archive; D_MAIL=Mail; D_FAV=Shared; SERVER=Server
    F_EST1="Estimates/2026/Estimate_A.xlsx"; F_EST2="Estimates/2026/Estimate_B.xlsx"; F_EST3="Estimates/2025/Estimate_C.xlsx"
    F_MEMO="Planning/Meeting notes.docx"; F_REQ="Planning/Requirements.xlsx"; F_MIN="Planning/Minutes_0830.docx"
    F_T1="Templates/Letterhead.dotx"; F_T2="Templates/Invoice.xltx"; F_PROP="Planning/Proposal.pptx"
    F_S1="Specs/External spec_v3.docx"; F_S2="Specs/Screen list.xlsx"; F_S3="Reports/Weekly_1127.md"; F_S4="Specs/External spec_v4.docx"
    F_I1="Inbox/2026-11.mbox"; F_I2="Inbox/2026-10.mbox"; F_I3="Sent/2026-11.mbox"
    FAV_ALL=("Standards/Standard_ch1.pdf" "Standards/Standard_ch2.pdf" "Standards/Standard_ch3.pdf" "Forms/Travel request.xlsx" "Forms/Expense report.xlsx" "Manuals/New hire guide.pdf")
    FAV_MAC=("Standards/Standard_ch1.pdf" "Forms/Travel request.xlsx")
else
    DEMO=$HOME/Soroe-見本
    P_WORK=仕事; P_ADD=資料の控え; P_MAIL=メールの控え; P_FAV=共有の資料
    D_WORK=仕事; D_ADD=資料の控え; D_MAIL=メール; D_FAV=共有の資料; SERVER=サーバー
    F_EST1="見積/2026/見積書_A社.xlsx"; F_EST2="見積/2026/見積書_B社.xlsx"; F_EST3="見積/2025/見積書_C社.xlsx"
    F_MEMO="資料/会議メモ.docx"; F_REQ="資料/要件一覧.xlsx"; F_MIN="資料/議事録_0830.docx"
    F_T1="テンプレート/社内書式.dotx"; F_T2="テンプレート/請求書.xltx"; F_PROP="資料/提案書.pptx"
    F_S1="仕様書/外部仕様書_v3.docx"; F_S2="仕様書/画面一覧.xlsx"; F_S3="報告/週報_1127.md"; F_S4="仕様書/外部仕様書_v4.docx"
    F_I1="受信トレイ/2026-11.mbox"; F_I2="受信トレイ/2026-10.mbox"; F_I3="送信済み/2026-11.mbox"
    FAV_ALL=("規格/社内規格_第1章.pdf" "規格/社内規格_第2章.pdf" "規格/社内規格_第3章.pdf" "様式/出張申請書.xlsx" "様式/経費精算書.xlsx" "マニュアル/新入社員向け.pdf")
    FAV_MAC=("規格/社内規格_第1章.pdf" "様式/出張申請書.xlsx")
fi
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
        local d=$DEMO/$b/$D_WORK
        put $d "$F_EST1" "見積 1" $old
        put $d "$F_EST2" "見積 B" $old
        put $d "$F_EST3" "見積 C" $old
        put $d "$F_MEMO" "会議メモ" $old
        put $d "$F_REQ" "要件 1" $old
        put $d "$F_MIN" "議事録" $old
        put $d "$F_T1" "書式" $old
        put $d "$F_T2" "請求書" $old
    done
    # --- 資料の控え（足すだけ）：Mac → NAS
    for b in Mac NAS; do
        put $DEMO/$b/$D_ADD "$F_S1" "仕様 v3" $old
        put $DEMO/$b/$D_ADD "$F_S2" "画面" $old
        put $DEMO/$b/$D_ADD "$F_S3" "週報" $old
    done
    # --- メールの控え（ミラー）：Mac → OneDrive
    for b in Mac OneDrive; do
        put $DEMO/$b/$D_MAIL "$F_I1" "mbox 11" $old
        put $DEMO/$b/$D_MAIL "$F_I2" "mbox 10" $old
        put $DEMO/$b/$D_MAIL "$F_I3" "sent" $old
    done
    # --- 共有の資料（お気に入り）：サーバーが正、Mac には一部だけ
    for f in "${FAV_ALL[@]}"; do put $DEMO/$SERVER/$D_FAV "$f" "$f" $old; done
    for f in "${FAV_MAC[@]}"; do put $DEMO/Mac/$D_FAV "$f" "$f" $old; done

    export PYD="$DEMO" PYSH="$SH" P_WORK P_ADD P_MAIL P_FAV D_WORK D_ADD D_MAIL D_FAV SERVER
    python3 - <<'PY'
import json, os
e = os.environ; demo, sh = e["PYD"], e["PYSH"]
def pair(kind, left, right, names, main, allow, **kw):
    d = {"kind": kind, "left": f"{demo}/{left}", "right": f"{demo}/{right}", "names": names,
         "main": main, "allow_delete": allow, "backup": "side", "exclude": ["~$*", "cache", "*.tmp"], "mounts": {}}
    d.update(kw); return d
pairs = {
  e["P_WORK"]: pair("both", "Mac/"+e["D_WORK"], "NAS/"+e["D_WORK"], ["Mac", "NAS"], "right", ["left"]),
  e["P_ADD"]: pair("add", "Mac/"+e["D_ADD"], "NAS/"+e["D_ADD"], ["Mac", "NAS"], "right", ["left"]),
  e["P_MAIL"]: pair("mirror", "Mac/"+e["D_MAIL"], "OneDrive/"+e["D_MAIL"], ["Mac", "OneDrive"], "left", ["right"]),
  e["P_FAV"]: pair("fav", "Mac/"+e["D_FAV"], e["SERVER"]+"/"+e["D_FAV"], ["Mac", e["SERVER"]], "right", ["left"]),
}
json.dump(pairs, open(f"{sh}/pairs.json", "w"), ensure_ascii=False, indent=2)
PY

    # いまの中身を「前回そろえた」として記録する（SOROE_HOME を見本に向けて、ふだんの記録には触らない）
    for p in $P_WORK $P_ADD $P_MAIL $P_FAV; do SOROE_HOME=$SH "$PLAN" "$p" --run >/dev/null; done

    # そのあとに起きたこと：
    local now=$(date +%Y%m%d%H%M) later=$(date -v-2H +%Y%m%d%H%M)
    #   見積書_A社：Mac でも NAS でも直した（衝突）
    put $DEMO/Mac/$D_WORK "$F_EST1" "見積 2（Mac で直した）" $(date -v-3H +%Y%m%d%H%M)
    put $DEMO/NAS/$D_WORK "$F_EST1" "見積 2（別の PC で直した）!!" $later
    #   会議メモ：Mac で消した（消えた）
    rm "$DEMO/Mac/$D_WORK/$F_MEMO"
    #   提案書：Mac で増えた（→ NAS）／要件一覧：NAS で直った（← Mac）
    put $DEMO/Mac/$D_WORK "$F_PROP" "提案書" $now
    put $DEMO/NAS/$D_WORK "$F_REQ" "要件 2（NAS で直った）" $later
    #   資料の控え：Mac で新しい資料が増えた（→ NAS）
    put $DEMO/Mac/$D_ADD "$F_S4" "仕様 v4" $now
    echo "✓ 見本を作りました: $DEMO"
    echo "  次: Scripts/demo.sh ja または en"
}

launch() {
    local lang=${1:-ja}
    [[ -d $DEMO ]] || { echo "先に Scripts/demo.sh setup を実行してください"; exit 1; }
    open -n --env SOROE_HOME="$SH" --env SOROE_LANG="$lang" "$APP"
    echo "✓ 見本で起動しました（$lang）。Soroe の保存場所は $SH（ふだんの組には触りません）"
}

stop() {
    mkdir -p "$DEMO/.stash"; [[ -e $DEMO/.stash/mail ]] && { echo "もう空にしています"; return; }
    mv "$DEMO/Mac/$D_MAIL" "$DEMO/.stash/mail"; mkdir -p "$DEMO/Mac/$D_MAIL"
    echo "✓ ミラーの元（Mac/$D_MAIL）を空にしました。Soroe で「$P_MAIL」を見なおすと止まります"
}
unstop() {
    [[ -e $DEMO/.stash/mail ]] || { echo "戻すものがありません"; return; }
    rmdir "$DEMO/Mac/$D_MAIL" 2>/dev/null || true; mv "$DEMO/.stash/mail" "$DEMO/Mac/$D_MAIL"; echo "✓ 戻しました"
}

clean() {
    # 日本語・英語の両方の見本を消す
    pgrep -x Soroe >/dev/null && echo "※ Soroe が起動中です。見本の窓を閉じてから消してください" || true
    rm -rf "$HOME/Soroe-見本" "$HOME/Soroe-demo" && echo "✓ 見本（Soroe-見本・Soroe-demo）を消しました"
}

case "${1:-}" in
    setup) setup ;;
    ja|en) launch "$1" ;;
    stop) stop ;;
    unstop) unstop ;;
    clean) clean ;;
    *) sed -n '2,16p' "$0"; exit 1 ;;
esac
