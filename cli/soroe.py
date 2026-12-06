#!/usr/bin/env python3
"""Soroe（揃え）v0.1 の試作 CLI：ルールが育つ、2 か所の同期

組の種類
  双方向     両側がほぼ同じ中身（例：作業フォルダー ⇄ NAS）。片方の変化は相手へ、両方で変わったら聞く
  お気に入り 片方（正）が全部、もう片方はその一部（例：ROMz ⇄ NAS Library）。正にだけ増えたものは流さない
  足すだけ   片方から正へ足していく（例：Mac → NAS）。消さない、上書きは聞く

大原則：自動では消さない・衝突したら聞く（両方残すこともできる）・上書き／削除の前の版は退避する
       相手が見つからないときは何もしない・数が多いときは止める

使い方: soroe add 名前 左 右 --kind 双方向|お気に入り|足すだけ [--main left|right] [--names Mac,NAS]
        soroe check 名前   何が起きるかの一覧（何も変えない）
        soroe run 名前     一覧 → 聞くことに答える → 実行
        soroe list / rules 名前 [--rm 番号] / log 名前 / remove 名前
"""
import argparse
import datetime as dt
import fnmatch
import hashlib
import json
import os
import shutil
import socket
import sys
import unicodedata

VERSION = "0.1.0-dev"
MTIME_SLACK = 2.0          # 日時の差がこれ以下なら同じとみなす（FAT・SMB の丸め）
MASS_COUNT = 50            # 消す・上書きがこれ以上なら止める
MASS_RATIO = 0.10          # または、記録している数の 1 割以上（10 個以上のとき）
EMPTY_MIN = 10             # 前回これ以上あった側が空っぽなら、つながっていないとみなして止める
BACKUP_DIR = "_Soroe_古い版"
DEFAULT_EXCLUDES = [".DS_Store", "._*", "Thumbs.db", "desktop.ini", "@Recycle", "#recycle", "@eaDir",
                    ".soroe-tmp-*", BACKUP_DIR, ".sync.ffs_db", "*.ffs_tmp", ".Trashes", ".fseventsd",
                    ".Spotlight-V100", ".TemporaryItems", ".DocumentRevisions-V100"]
KINDS = {"双方向": "both", "both": "both", "お気に入り": "fav", "fav": "fav", "足すだけ": "add", "add": "add"}
KIND_NAMES = {"both": "双方向", "fav": "お気に入り", "add": "足すだけ"}
SIDES = ("left", "right")


def other(side):
    return "right" if side == "left" else "left"


def nfc(s):
    return unicodedata.normalize("NFC", s)


# ---------------------------------------------------------------- 保存場所
def soroe_home():
    h = os.environ.get("SOROE_HOME")
    if h:
        return h
    if sys.platform == "darwin":
        return os.path.expanduser("~/Library/Application Support/Soroe")
    if os.name == "nt":
        return os.path.join(os.environ["APPDATA"], "Soroe")
    return os.path.join(os.environ.get("XDG_DATA_HOME", os.path.expanduser("~/.local/share")), "soroe")


def load_json(path, default):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except FileNotFoundError:
        return default


def save_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)
    os.replace(tmp, path)


def pairs_path():
    return os.path.join(soroe_home(), "pairs.json")


def state_path(name):
    return os.path.join(soroe_home(), "state", name + ".json")


def rules_path(name):
    return os.path.join(soroe_home(), "rules", name + ".json")


def log_path(name):
    return os.path.join(soroe_home(), "logs", name + ".log")


def get_pair(name):
    pairs = load_json(pairs_path(), {})
    if name not in pairs:
        sys.exit(f"「{name}」という組はありません。soroe list で一覧を見られます")
    p = pairs[name]
    p["name"] = name
    return p


def log(pair, action, path, detail=""):
    os.makedirs(os.path.dirname(log_path(pair["name"])), exist_ok=True)
    with open(log_path(pair["name"]), "a", encoding="utf-8") as f:
        f.write(f"{dt.datetime.now():%Y-%m-%d %H:%M:%S}\t{socket.gethostname()}\t{action}\t{path}\t{detail}\n")


# ---------------------------------------------------------------- 見た目
def human(n):
    for unit in ("B", "KB", "MB", "GB"):
        if n < 1024 or unit == "GB":
            return f"{n:.0f} {unit}" if unit == "B" else f"{n:.1f} {unit}"
        n /= 1024


def when(t):
    return dt.datetime.fromtimestamp(t).strftime("%Y-%m-%d %H:%M")


def label(pair, side):
    return pair["names"][0 if side == "left" else 1]


# ---------------------------------------------------------------- 調べる
class Side:
    """片側のフォルダーの中身。名前は NFC で引き、実際の名前（NFD のこともある）を覚えておく"""

    def __init__(self, pair, side):
        self.pair, self.side = pair, side
        self.root = pair[side]
        self.files = {}   # nfc の相対パス → (実際の相対パス, サイズ, 日時)
        self.dirs = {}    # nfc の相対パス → 実際の相対パス
        self.unreadable = []  # 読めなかったフォルダー（nfc の相対パス、"" は一番上）。この中は何も判断しない
        self._sha = {}

    def excluded(self, rel, name):
        pats = DEFAULT_EXCLUDES + self.pair.get("exclude", [])
        return any(fnmatch.fnmatch(name, p) or fnmatch.fnmatch(rel, p) for p in pats)

    def in_unreadable(self, p):
        return any(u == "" or p == u or p.startswith(u + os.sep) for u in self.unreadable)

    def scan(self):
        def onerror(e):
            rel = os.path.relpath(e.filename, self.root) if e.filename else ""
            self.unreadable.append(nfc("" if rel == "." else rel))
        for dp, dn, fn in os.walk(self.root, onerror=onerror):
            rd = os.path.relpath(dp, self.root)
            rd = "" if rd == "." else rd
            keep = []
            for d in dn:
                rel = os.path.join(rd, d)
                if self.excluded(nfc(rel), d) or os.path.islink(os.path.join(dp, d)):
                    continue
                keep.append(d)
                self.dirs[nfc(rel)] = rel
            dn[:] = keep
            for f in fn:
                rel = os.path.join(rd, f)
                full = os.path.join(dp, f)
                if self.excluded(nfc(rel), f) or os.path.islink(full):
                    continue
                st = os.stat(full)
                self.files[nfc(rel)] = (rel, st.st_size, st.st_mtime)
        return self

    def full(self, p):
        return os.path.join(self.root, self.files[p][0])

    def sha(self, p):
        if p not in self._sha:
            self._sha[p] = sha_file(self.full(p))
        return self._sha[p]

    def real_dir(self, nfc_dir):
        """相手側にある今の名前に合わせたフォルダーのパス（無い部分は NFC で作る）"""
        if not nfc_dir:
            return self.root
        parts, real = nfc_dir.split(os.sep), []
        for i in range(len(parts)):
            key = os.sep.join(parts[: i + 1])
            real.append(os.path.basename(self.dirs[key]) if key in self.dirs else parts[i])
        return os.path.join(self.root, *real)

    def target(self, p):
        """p を書くときの実際のパス（既にあればその名前、無ければ NFC）"""
        if p in self.files:
            return self.full(p)
        return os.path.join(self.real_dir(os.path.dirname(p)), os.path.basename(p))


def sha_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()


def find_mount(path):
    """path が乗っている外付け・ネットワークのマウントポイント（/Volumes/NAS など）。本体のディスクなら None"""
    p = os.path.abspath(path)
    parts = p.split(os.sep)
    if len(parts) >= 3 and parts[1] in ("Volumes", "media", "mnt"):   # つながっていなくても名前で分かる
        return os.sep.join(parts[:3])
    while not os.path.ismount(p):
        parent = os.path.dirname(p)
        if parent == p:
            return None
        p = parent
    return None if p in ("/", "/System/Volumes/Data") else p


def check_reachable(pair, state):
    """相手が見つからない・マウントが外れているときは止める（NAS がつながっていないのを「全部消えた」と見ない）"""
    for side in SIDES:
        root = pair[side]
        mount = pair.get("mounts", {}).get(side)
        if mount and not os.path.ismount(mount):
            sys.exit(f"⛔ {label(pair, side)} の {mount} がつながっていません（マウントされていません）。何もしていません")
        if not os.path.isdir(root):
            sys.exit(f"⛔ {label(pair, side)}（{root}）が見つかりません。"
                     f"NAS やサーバーがつながっていないかもしれません。何もしていません")


def check_not_empty(pair, sides, state):
    if len(state["files"]) < EMPTY_MIN:
        return   # 少ないときは、消えたものを 1 個ずつ聞くので気づける
    for side in SIDES:
        if not sides[side].files:
            sys.exit(f"⛔ {label(pair, side)}（{pair[side]}）が空っぽです。前回は {len(state['files'])} 個ありました。"
                     f"つながっていないか、場所が違うかもしれないので止めました。何もしていません")


# ---------------------------------------------------------------- 決める
class Item:
    """1 つのファイルについてやること。kind: copy / delete / record / forget / ask / both_keep"""

    def __init__(self, path, kind, why, **kw):
        self.path, self.kind, self.why = path, kind, why
        self.frm = kw.get("frm")        # copy の元の側
        self.on = kw.get("on")          # delete の側、ask の主語の側
        self.q = kw.get("q")            # ask の種類：conflict / only / gone / overwrite
        self.by_rule = kw.get("by_rule")
        self.answer = None
        self.remember = False


def status(side, p, s):
    """前回の記録と比べた、この側の状態：none / new / same / touched / changed / gone"""
    ent = side.files.get(p)
    if ent is None:
        return "gone" if s else "none"
    if s is None:
        return "new"
    e = s[side.side]
    if ent[1] != e["size"]:
        return "changed"
    if abs(ent[2] - e["m"]) <= MTIME_SLACK:
        return "same"
    # サイズが同じで日時だけ違う → 中身で確かめる（SMB で日時がずれることがある）
    return "touched" if e.get("sha") and side.sha(p) == e["sha"] else "changed"


def same_content(L, R, p):
    return L.files[p][1] == R.files[p][1] and L.sha(p) == R.sha(p)


def decide(pair, p, sides, s, first):
    L, R = sides["left"], sides["right"]
    st = {"left": status(L, p, s), "right": status(R, p, s)}
    kind = pair["kind"]
    main = pair.get("main", "right")
    sub = other(main)

    if st["left"] in ("gone", "none") and st["right"] in ("gone", "none"):
        return Item(p, "forget", "両方で消えた") if s else None

    # 両方にある
    if st["left"] not in ("gone", "none") and st["right"] not in ("gone", "none"):
        changed = [x for x in SIDES if st[x] in ("new", "changed")]
        if not changed:
            return Item(p, "record", "中身は同じ（日時だけ違った）") if "touched" in st.values() else None
        if len(changed) == 2 or s is None:
            if same_content(L, R, p):
                return Item(p, "record", "両方にあって中身は同じ")
            if kind == "add":
                return Item(p, "ask", f"{label(pair, sub)} と {label(pair, main)} で中身が違う", q="overwrite")
            # 前回の記録が無い（初めての同期・両方で新しく作った）なら「変わった」ではない
            return Item(p, "ask", "両方で変わった" if s else "両方にあって中身が違う", q="conflict")
        x = changed[0]
        if kind == "add":
            if x == main:
                return Item(p, "record", f"{label(pair, main)} だけで変わった（足すだけなので戻さない）")
            return Item(p, "ask", f"{label(pair, sub)} で変わった（上書きは聞く）", q="overwrite")
        return Item(p, "copy", f"{label(pair, x)} で変わった", frm=x)

    # 片方にだけある
    has = "left" if st["left"] not in ("gone", "none") else "right"
    lost = other(has)
    if st[lost] == "none":   # 前回の記録が無い → 新しく増えた
        if kind == "fav" and has == main:
            return None      # 正にだけあるものは流さない
        if kind == "add":
            if has == main:
                return None
            return Item(p, "copy", f"{label(pair, has)} で増えた", frm=has)
        if first:
            return Item(p, "ask", f"初めての同期で、{label(pair, has)} にだけある", q="only", on=has)
        return Item(p, "copy", f"{label(pair, has)} で増えた", frm=has)
    # 前回はあったのに、lost の側で消えた
    if kind == "fav" and lost == sub:
        return Item(p, "forget", f"{label(pair, sub)} から外した（{label(pair, main)} は消さない）")
    if kind == "add" and lost == sub:
        return Item(p, "forget", f"{label(pair, sub)} で消えた（足すだけなので {label(pair, main)} は消さない）")
    why = f"{label(pair, lost)} で消えた" + ("（もう片方では変わっている）" if st[has] == "changed" else "")
    return Item(p, "ask", why, q="gone", on=lost)


def make_plan(pair, sides, state, rules):
    first = not state["files"] and not state.get("synced_at")
    paths = set(sides["left"].files) | set(sides["right"].files) | set(state["files"])
    undecided = set(state.get("undecided", []))   # 初回に「飛ばす」と答えたもの → 決めるまで聞き続ける
    items = []
    for p in sorted(paths):
        # 読めなかったフォルダーの中は、あるのか無いのか分からない →「消えた」と見ないよう、何もしない
        if sides["left"].in_unreadable(p) or sides["right"].in_unreadable(p):
            continue
        it = decide(pair, p, sides, state["files"].get(p), first or p in undecided)
        if it is None:
            continue
        if it.kind == "ask":
            r = match_rule(rules, it)
            if r:
                it.answer, it.by_rule = r["a"], r
        items.append(it)
    return items, first


# ---------------------------------------------------------------- ルール
ANSWERS = {
    "conflict": [("l", "{L} を使う"), ("r", "{R} を使う"), ("n", "新しい方を使う"), ("b", "両方残す"), ("s", "今回は飛ばす")],
    "only": [("c", "{Y} にもコピー"), ("d", "{X} から消す（古い版へ）"), ("s", "今回は飛ばす")],
    "gone": [("d", "{Y} からも消す（古い版へ）"), ("r", "{X} に戻す"), ("s", "今回は飛ばす")],
    "overwrite": [("o", "{M} を上書き"), ("k", "{M} の今のままにする"), ("b", "両方残す"), ("s", "今回は飛ばす")],
}
Q_NAMES = {"conflict": "両方で変わった", "only": "初回で片方にだけある", "gone": "片方で消えた", "overwrite": "上書き"}


def match_rule(rules, it):
    best = None
    for r in rules:
        if r["q"] != it.q:
            continue
        if r["folder"] == "" or it.path == r["folder"] or it.path.startswith(r["folder"] + os.sep):
            if best is None or len(r["folder"]) > len(best["folder"]):
                best = r
    return best


def answer_text(pair, it, a):
    X = label(pair, it.on) if it.on else ""
    Y = label(pair, other(it.on)) if it.on else ""
    words = dict(L=label(pair, "left"), R=label(pair, "right"), X=X, Y=Y, M=label(pair, pair.get("main", "right")))
    for k, t in ANSWERS[it.q]:
        if k == a:
            return t.format(**words)
    return a


def allowed(pair, it):
    """消してはいけない側（ネットワーク上の場所など）を消す答えは出さない"""
    keys = []
    for k, _ in ANSWERS[it.q]:
        if it.q == "only" and k == "d" and not can_delete(pair, it.on):
            continue
        if it.q == "gone" and k == "d" and not can_delete(pair, other(it.on)):
            continue
        keys.append(k)
    return keys


def can_delete(pair, side):
    return side in pair.get("allow_delete", [])


# ---------------------------------------------------------------- 一覧
def describe(pair, it):
    if it.kind == "copy":
        return f"→ {label(pair, other(it.frm))} へコピー"
    if it.kind == "record":
        return "記録だけ"
    if it.kind == "forget":
        return "記録から外す"
    if it.answer:
        return answer_text(pair, it, it.answer)
    return "（聞きます）"


def show_plan(pair, items, first, limit=40):
    auto = [i for i in items if i.kind in ("copy",)]
    quiet = [i for i in items if i.kind in ("record", "forget")]
    ruled = [i for i in items if i.kind == "ask" and i.by_rule]
    asks = [i for i in items if i.kind == "ask" and not i.by_rule]
    print(f"組「{pair['name']}」（{KIND_NAMES[pair['kind']]}）  {label(pair, 'left')}: {pair['left']}")
    print(f"{' ' * (len(pair['name']) + 14)}{label(pair, 'right')}: {pair['right']}")
    if first:
        print("※ 初めての同期です（前回の記録が無いので、片方にしかないものは聞きます）")
    if not items:
        print("\n✓ そろっています。することはありません")
        return
    for title, group in (("自動でやること", auto), ("ルールで自動", ruled), ("聞くこと", asks), ("記録だけ", quiet)):
        if not group:
            continue
        print(f"\n■ {title}（{len(group)} 件）")
        for it in group[:limit]:
            extra = f"  ← ルール「{it.by_rule['folder'] or '全体'}」" if it.by_rule else ""
            print(f"  {describe(pair, it):<20} {it.path}  （{it.why}）{extra}")
        if len(group) > limit:
            print(f"  …ほか {len(group) - limit} 件")


# ---------------------------------------------------------------- 聞く
def prompt(msg):
    """入力が途中で切れたら（Ctrl+D など）、何も変えずに止める"""
    try:
        return input(msg)
    except EOFError:
        sys.exit("\n止めました。何も変えていません")


def ask_all(pair, items, sides, rules):
    asks = [i for i in items if i.kind == "ask" and not i.by_rule]
    for n, it in enumerate(asks, 1):
        if it.by_rule:   # 途中で作ったルールに当てはまった
            print(f"\n[{n}/{len(asks)}] {it.path} → ルール「{it.by_rule['folder'] or '全体'}」で {answer_text(pair, it, it.answer)}")
            continue
        print(f"\n[{n}/{len(asks)}] {it.path}  （{it.why}）")
        for side in SIDES:
            ent = sides[side].files.get(it.path)
            print(f"   {label(pair, side):<6} " + (f"{human(ent[1]):>9}  {when(ent[2])}" if ent else "（無い）"))
        keys = allowed(pair, it)
        for k in keys:
            print(f"   {k}) {answer_text(pair, it, k)}")
        if it.q in ("only", "gone") and len(keys) < len(ANSWERS[it.q]):
            print(f"   （{label(pair, other(it.on) if it.q == 'gone' else it.on)} では消さない設定なので、消す答えは出していません）")
        while True:
            a = prompt("   どうしますか？（後ろに ! を付けると「今後もこうする」）> ").strip().lower()
            remember = a.endswith("!")
            a = a.rstrip("!")
            if a in keys:
                break
            print("   ↑ の記号から選んでください")
        it.answer = a
        if remember and a != "s":
            r = add_rule(pair, rules, it, a)
            for later in asks[n:]:
                if not later.by_rule and later.answer is None and match_rule([r], later) and a in allowed(pair, later):
                    later.answer, later.by_rule = a, r


def add_rule(pair, rules, it, a):
    parts = os.path.dirname(it.path).split(os.sep) if os.path.dirname(it.path) else []
    levels = [os.sep.join(parts[:i]) for i in range(len(parts), 0, -1)] + [""]
    print("   どのフォルダーのルールにしますか？")
    for i, f in enumerate(levels, 1):
        print(f"     {i}) {f or '全体'}")
    while True:
        c = prompt("   番号 > ").strip()
        if c.isdigit() and 1 <= int(c) <= len(levels):
            break
    r = {"folder": levels[int(c) - 1], "q": it.q, "a": a}
    rules[:] = [x for x in rules if not (x["folder"] == r["folder"] and x["q"] == r["q"])] + [r]
    save_json(rules_path(pair["name"]), rules)
    log(pair, "ルールを作った", r["folder"] or "全体", f"{Q_NAMES[it.q]}とき → {answer_text(pair, it, a)}（{it.path} で）")
    print(f"   ✓ ルールにしました：「{r['folder'] or '全体'}」で{Q_NAMES[it.q]}とき → {answer_text(pair, it, a)}")
    return r


# ---------------------------------------------------------------- 実行
class Runner:
    def __init__(self, pair, sides, state):
        self.pair, self.sides, self.state = pair, sides, state
        self.stamp = dt.datetime.now().strftime("%Y-%m-%d_%H%M%S")
        self.done = {"copy": 0, "delete": 0, "keep": 0, "record": 0}
        self.reason = ""

    def backup(self, side, p):
        """上書き・削除の前の版を退避（その側の _Soroe_古い版、または自分の PC）"""
        src = self.sides[side].full(p)
        if self.pair.get("backup") == "local":
            dst = os.path.join(soroe_home(), "backups", self.pair["name"], self.stamp, label(self.pair, side), p)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy2(src, dst)
            if sha_file(dst) != self.sides[side].sha(p):
                raise RuntimeError(f"退避したものが元と一致しません: {dst}")
            os.remove(src)
        else:
            dst = os.path.join(self.pair[side], BACKUP_DIR, self.stamp, self.sides[side].files[p][0])
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            os.replace(src, dst)
        return dst

    def where(self, side, path):
        """記録に書く短い場所：「Mac の _Soroe_古い版/…」"""
        root = self.pair[side]
        if path.startswith(root + os.sep):
            return f"{label(self.pair, side)} の {os.path.relpath(path, root)}"
        return path.replace(os.path.expanduser("~"), "~")

    def copy(self, frm, p, dest_name=None):
        """一時ファイルに書く → 中身を確かめる → 日時を付ける → 前の版を退避 → 入れ替える"""
        to = other(frm)
        S, D = self.sides[frm], self.sides[to]
        src = S.full(p)
        target = D.target(p) if dest_name is None else os.path.join(D.real_dir(os.path.dirname(p)), dest_name)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        tmp = os.path.join(os.path.dirname(target), f".soroe-tmp-{os.getpid()}-{os.path.basename(target)}")
        h = hashlib.sha256()
        with open(src, "rb") as fi, open(tmp, "wb") as fo:
            for b in iter(lambda: fi.read(1 << 20), b""):
                h.update(b)
                fo.write(b)
            fo.flush()
            os.fsync(fo.fileno())
        sst = os.stat(src)
        os.utime(tmp, (sst.st_atime, sst.st_mtime))   # ファイルを閉じたあとで日時を付ける
        digest = h.hexdigest()
        if sha_file(tmp) != digest:
            os.remove(tmp)
            raise RuntimeError(f"コピーしたものが元と一致しません: {target}")
        bk = None
        if dest_name is None and p in D.files:
            bk = self.backup(to, p)
        os.replace(tmp, target)
        if abs(os.stat(target).st_mtime - sst.st_mtime) > MTIME_SLACK:
            os.utime(target, (sst.st_atime, sst.st_mtime))
        log(self.pair, "コピー", p, f"{label(self.pair, frm)} → {label(self.pair, to)}" + (f"、前の版は {self.where(to, bk)}" if bk else "") + self.reason)
        self.done["copy"] += 1
        return target, digest, sst

    def remember(self, p):
        """前回の状態として、左右それぞれのサイズ・日時・中身（分かっていれば）を覚える"""
        ent = {}
        for side in SIDES:
            S = self.sides[side]
            st = os.stat(S.target(p))
            ent[side] = {"size": st.st_size, "m": st.st_mtime, "sha": S._sha.get(p)}
        self.state["files"][p] = ent

    def refresh(self, side, p, real_target):
        rel = os.path.relpath(real_target, self.pair[side])
        st = os.stat(real_target)
        self.sides[side].files[p] = (rel, st.st_size, st.st_mtime)

    def do_copy(self, frm, p):
        target, digest, _ = self.copy(frm, p)
        self.refresh(other(frm), p, target)
        self.sides["left"]._sha[p] = self.sides["right"]._sha[p] = digest
        self.remember(p)

    def do_delete(self, side, p):
        if not can_delete(self.pair, side):
            raise RuntimeError(f"{label(self.pair, side)} では消さない設定です: {p}")
        bk = self.backup(side, p)
        del self.sides[side].files[p]
        self.state["files"].pop(p, None)
        log(self.pair, "削除", p, f"{label(self.pair, side)} から、古い版は {self.where(side, bk)}" + self.reason)
        self.done["delete"] += 1

    def keep_both(self, p, winner, alt_to_other=True):
        """勝った方を元の名前に、負けた方は「名前 (Mac 2026-11-18).拡張子」で両側に残す"""
        loser = other(winner)
        ent = self.sides[loser].files[p]
        stem, ext = os.path.splitext(os.path.basename(p))
        day = f"{dt.datetime.fromtimestamp(ent[2]):%Y-%m-%d}"
        src = self.sides[loser].full(p)
        # 同じ日に同じファイルで 2 回「両方残す」と名前がぶつかるので、両側で空いている名前になるまで番号を足す
        for n in range(1, 1000):
            alt = f"{stem} ({label(self.pair, loser)} {day}{'' if n == 1 else f' {n}'}){ext}"
            alt_p = os.path.join(os.path.dirname(p), alt)
            alt_full = os.path.join(os.path.dirname(src), alt)
            W = self.sides[winner]
            if not os.path.exists(alt_full) and not os.path.exists(W.target(alt_p)) \
                    and alt_p not in self.sides[loser].files and alt_p not in W.files:
                break
        else:
            raise RuntimeError(f"同じ名前が既にあります: {alt_full}")
        os.replace(src, alt_full)                   # 負けた方を別名に（同じ側の中なので速い）
        del self.sides[loser].files[p]
        self.refresh(loser, alt_p, alt_full)
        log(self.pair, "別名で残す", p, f"{label(self.pair, loser)} の版を {alt}" + self.reason)
        self.do_copy(winner, p)                      # 勝った方を相手へ
        if alt_to_other:
            self.do_copy(loser, alt_p)               # 別名の版も相手へ（足すだけのときは正の側だけに残す）
        self.done["keep"] += 1

    def accept(self, p):
        self.remember(p)
        self.done["record"] += 1

    def apply(self, it):
        p, a, pair = it.path, it.answer, self.pair
        if it.kind == "ask" and a:
            who = f"ルール「{it.by_rule['folder'] or '全体'}」で自動" if it.by_rule else "あなたが選んだ"
            self.reason = f"（{it.why} → {answer_text(pair, it, a)}、{who}）"
            if a in ("s", "k"):
                log(pair, "飛ばした" if a == "s" else "今のままにした", p, self.reason.strip("（）"))
        else:
            self.reason = f"（{it.why}）"
        und = self.state.setdefault("undecided", [])
        if it.kind == "ask" and it.q == "only":
            if a == "s":
                if p not in und:
                    und.append(p)
                return
            if p in und:
                und.remove(p)
        if it.kind == "copy":
            return self.do_copy(it.frm, p)
        if it.kind == "record":
            return self.accept(p)
        if it.kind == "forget":
            self.state["files"].pop(p, None)
            return
        if a == "s" or a is None:
            return
        if it.q == "conflict":
            if a == "n":
                a = "l" if self.sides["left"].files[p][2] >= self.sides["right"].files[p][2] else "r"
            if a in ("l", "r"):
                return self.do_copy("left" if a == "l" else "right", p)
            if a == "b":
                newer = "left" if self.sides["left"].files[p][2] >= self.sides["right"].files[p][2] else "right"
                return self.keep_both(p, newer)
        if it.q == "only":
            if a == "c":
                return self.do_copy(it.on, p)
            if a == "d":
                return self.do_delete(it.on, p)
        if it.q == "gone":
            if a == "d":
                return self.do_delete(other(it.on), p)
            if a == "r":
                return self.do_copy(other(it.on), p)
        if it.q == "overwrite":
            main = pair.get("main", "right")
            if a == "o":
                return self.do_copy(other(main), p)
            if a == "k":
                return self.accept(p)
            if a == "b":
                return self.keep_both(p, other(main), alt_to_other=False)
        raise RuntimeError(f"分からない答え {a}: {p}")


def destructive(pair, it, sides):
    """消す・上書きする（前の版がなくなる側がある）かどうか"""
    if it.kind == "copy":
        return it.path in sides[other(it.frm)].files
    if it.kind != "ask":
        return False
    # 衝突の l・r・n は片方を上書き、d は消す、o は正を上書き（r は「戻す」のときだけ上書きでない）
    return (it.q, it.answer) in {("conflict", "l"), ("conflict", "r"), ("conflict", "n"),
                                 ("only", "d"), ("gone", "d"), ("overwrite", "o")}


# ---------------------------------------------------------------- コマンド
def load_state(name):
    return load_json(state_path(name), {"files": {}, "synced_at": None})


def prepare(name):
    pair = get_pair(name)
    state = load_state(name)
    check_reachable(pair, state)
    sides = {s: Side(pair, s).scan() for s in SIDES}
    check_not_empty(pair, sides, state)
    rules = load_json(rules_path(name), [])
    items, first = make_plan(pair, sides, state, rules)
    for sd in SIDES:
        for u in sides[sd].unreadable:
            print(f"⚠ {label(pair, sd)} の {u or 'いちばん上'} が読めませんでした。その中は今回は何もしません（権限・つながりを確かめてください）")
    return pair, state, sides, rules, items, first


def cmd_check(a):
    pair, state, sides, rules, items, first = prepare(a.name)
    show_plan(pair, items, first)
    print("\n（check は見るだけです。何も変えていません）")


def cmd_run(a):
    pair, state, sides, rules, items, first = prepare(a.name)
    show_plan(pair, items, first)
    if not items:
        state["synced_at"] = dt.datetime.now().isoformat(timespec="seconds")
        save_json(state_path(pair["name"]), state)
        return
    ask_all(pair, items, sides, rules)
    work = [i for i in items if not (i.kind == "ask" and i.answer == "s" and i.q != "only")]
    risky = [i for i in work if destructive(pair, i, sides)]
    total = max(len(state["files"]), len(sides["left"].files), len(sides["right"].files), 1)
    quiet_only = all(i.kind in ("record", "forget") or (i.kind == "ask" and i.answer in ("k", "s")) for i in work)
    shown = [i for i in work if not (i.kind == "ask" and i.answer == "s")]
    print(f"\n■ これからやること：{len(shown)} 件（うち消す・上書き {len(risky)} 件、上書き・削除の前の版は退避します）")
    if len(risky) >= MASS_COUNT or (len(risky) >= 10 and len(risky) > total * MASS_RATIO):
        print(f"⚠ 消す・上書きが {len(risky)} 件あります（記録している {total} 個の {len(risky) * 100 // total}%）。"
              "思っていたより多くないか確かめてください")
        if prompt("  本当に進めるなら「はい」と入力 > ").strip() != "はい":
            log(pair, "中止", "", f"消す・上書きが {len(risky)} 件で多いので止めた")
            sys.exit("止めました。何も変えていません")
    elif not quiet_only and prompt("実行しますか？ [y/N] > ").strip().lower() != "y":
        log(pair, "中止", "", "実行の確認で止めた")
        sys.exit("止めました。何も変えていません")
    log(pair, "同期を始めた", "", f"{len(shown)} 件（消す・上書き {len(risky)} 件）")
    r = Runner(pair, sides, state)
    errors = 0
    try:
        for it in work:
            try:
                r.apply(it)
            except (OSError, RuntimeError) as e:
                errors += 1
                log(pair, "エラー", it.path, str(e))
                print(f"  ✗ {it.path}: {e}")
    finally:
        state["synced_at"] = dt.datetime.now().isoformat(timespec="seconds")
        save_json(state_path(pair["name"]), state)
    d = r.done
    summary = f"コピー {d['copy']}・削除 {d['delete']}・両方残す {d['keep']}・記録 {d['record']}・エラー {errors}"
    log(pair, "同期が終わった" if not errors else "同期が終わった（エラーあり）", "", summary)
    print(f"\n{'✓ そろいました' if not errors else '△ 終わりました（エラーあり）'}：{summary}")
    print(f"  何をしたかは「soroe log {pair['name']}」で見られます")


def default_names(left, right):
    def nm(p):
        p = os.path.abspath(p)
        if p.startswith("/Volumes/") or p.startswith("//") or p.startswith("\\\\"):
            return "NAS"
        return "Mac" if sys.platform == "darwin" else "PC"
    a, b = nm(left), nm(right)
    return ["左", "右"] if a == b else [a, b]


def is_network(path):
    p = os.path.abspath(path)
    return p.startswith(("/Volumes/", "/mnt/", "/media/", "//", "\\\\"))


def cmd_add(a):
    pairs = load_json(pairs_path(), {})
    if a.name in pairs and not a.force:
        sys.exit(f"「{a.name}」は既にあります（作り直すなら --force）")
    kind = KINDS.get(a.kind)
    if not kind:
        sys.exit("--kind は 双方向・お気に入り・足すだけ のどれか")
    l, r = os.path.abspath(a.left), os.path.abspath(a.right)
    if l == r:
        sys.exit("左右が同じフォルダーです")
    if l.startswith(r + os.sep) or r.startswith(l + os.sep):
        # 片方がもう片方の中にあると、そろえるたびに自分の中へコピーが増えていく
        sys.exit("片方のフォルダーが、もう片方の中にあります。別々の場所を選んでください")
    names = a.names.split(",") if a.names else default_names(a.left, a.right)
    allow = [s for s, path in (("left", a.left), ("right", a.right)) if not is_network(path)]
    if a.allow_delete is not None:
        allow = [s for s in a.allow_delete.split(",") if s in SIDES]
    pairs[a.name] = {"left": os.path.abspath(a.left), "right": os.path.abspath(a.right), "kind": kind,
                     "main": a.main, "names": names, "allow_delete": allow, "backup": a.backup,
                     "exclude": a.exclude or [],
                     "mounts": {s: m for s, m in (("left", find_mount(a.left)), ("right", find_mount(a.right))) if m}}
    save_json(pairs_path(), pairs)
    p = pairs[a.name]
    p_named = dict(p, name=a.name)
    # アプリ（Swift）と同じ形で履歴に残す
    log(p_named, "組を作った", "", f"{KIND_NAMES[kind]}：{names[0]} {p['left']} ⇄ {names[1]} {p['right']}、"
        f"消してよい側 {'・'.join(label(p, s) for s in allow) if allow else 'なし'}")
    print(f"✓ 組「{a.name}」を作りました（{KIND_NAMES[kind]}）")
    for s in SIDES:
        if not os.path.isdir(p[s]):
            print(f"  ⚠ {label(p, s)}（{p[s]}）は今は見つかりません。つながってから check してください")
    print(f"  {names[0]}: {p['left']}\n  {names[1]}: {p['right']}")
    if kind != "both":
        print(f"  正: {label(dict(p), p['main'])}")
    for s in SIDES:
        print(f"  {label(p, s)} で消すこと: {'あり（古い版へ退避）' if s in allow else 'しない'}")
    print(f"  古い版の置き場所: {'自分の PC（' + soroe_home() + '/backups）' if a.backup == 'local' else 'それぞれの側の ' + BACKUP_DIR}")
    print(f"\n次に: soroe check {a.name}")


def cmd_list(a):
    pairs = load_json(pairs_path(), {})
    if not pairs:
        print("組はまだありません。soroe add で作ります")
    for n, p in pairs.items():
        st = load_state(n)
        print(f"{n}（{KIND_NAMES[p['kind']]}）  {p['left']}  ⇄  {p['right']}  "
              f"記録 {len(st['files'])} 個・前回 {st.get('synced_at') or 'まだ'}")


def cmd_rules(a):
    pair = get_pair(a.name)
    rules = load_json(rules_path(a.name), [])
    if a.rm:
        i = a.rm - 1
        if not 0 <= i < len(rules):
            sys.exit("その番号のルールはありません")
        r = rules.pop(i)
        save_json(rules_path(a.name), rules)
        print(f"✓ 消しました：{r['folder'] or '全体'} / {Q_NAMES[r['q']]}")
    if not rules:
        print("ルールはまだありません（聞かれたときに答えの後ろへ ! を付けると覚えます）")
    for i, r in enumerate(rules, 1):
        dummy = Item(r["folder"], "ask", "", q=r["q"], on="left")
        print(f"{i}) 「{r['folder'] or '全体'}」で{Q_NAMES[r['q']]}とき → {answer_text(pair, dummy, r['a'])}")


def cmd_log(a):
    get_pair(a.name)
    try:
        with open(log_path(a.name), encoding="utf-8") as f:
            lines = f.readlines()
    except FileNotFoundError:
        lines = []
    last_day = None
    for line in lines[-a.n:]:
        f = line.rstrip("\n").split("\t")
        if len(f) < 5:
            continue
        day, tm = f[0].split(" ")
        if day != last_day:
            print(f"\n── {day}（{f[1]}）")
            last_day = day
        what = f"{f[2]}" + (f"  {f[3]}" if f[3] else "")
        print(f"  {tm[:5]}  {what}" + (f"\n          {f[4]}" if f[4] else ""))
    if not lines:
        print("まだ記録はありません")


def cmd_remove(a):
    pairs = load_json(pairs_path(), {})
    if a.name not in pairs:
        sys.exit(f"「{a.name}」という組はありません")
    del pairs[a.name]
    save_json(pairs_path(), pairs)
    for p in (state_path(a.name), rules_path(a.name)):
        if os.path.exists(p):
            os.remove(p)
    print(f"✓ 組「{a.name}」を外しました（フォルダーの中身には触っていません。ログは残しています）")


def main(argv=None):
    ap = argparse.ArgumentParser(prog="soroe", description="Soroe（揃え）：ルールが育つ、2 か所の同期")
    ap.add_argument("--version", action="version", version=VERSION)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("add", help="組を作る")
    p.add_argument("name")
    p.add_argument("left")
    p.add_argument("right")
    p.add_argument("--kind", default="双方向")
    p.add_argument("--main", default="right", choices=SIDES, help="正の側（お気に入り・足すだけ）")
    p.add_argument("--names", help="表示名 例: Mac,NAS")
    p.add_argument("--allow-delete", help="消してよい側 例: left,right（既定はネットワーク上でない側）")
    p.add_argument("--backup", default="side", choices=("side", "local"), help="古い版の置き場所")
    p.add_argument("--exclude", action="append", help="外すもの（何回でも）")
    p.add_argument("--force", action="store_true")
    p.set_defaults(fn=cmd_add)
    for name, fn, h in (("check", cmd_check, "何が起きるかの一覧"), ("run", cmd_run, "同期する"),
                        ("remove", cmd_remove, "組を外す")):
        p = sub.add_parser(name, help=h)
        p.add_argument("name")
        p.set_defaults(fn=fn)
    p = sub.add_parser("rules", help="ルールの一覧・消す")
    p.add_argument("name")
    p.add_argument("--rm", type=int)
    p.set_defaults(fn=cmd_rules)
    p = sub.add_parser("log", help="何をしたかの記録")
    p.add_argument("name")
    p.add_argument("-n", type=int, default=30)
    p.set_defaults(fn=cmd_log)
    p = sub.add_parser("list", help="組の一覧")
    p.set_defaults(fn=cmd_list)
    a = ap.parse_args(argv)
    a.fn(a)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit("\n止めました")
