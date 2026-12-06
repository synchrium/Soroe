"""Soroe の動きのテスト。毎回、一時フォルダーに「クライアント（Mac 役）」と「サーバー（NAS 役）」を作って試す
実行: python3 -m unittest discover -s cli/tests -v
"""
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unicodedata
import unittest

SOROE = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "soroe.py")


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="soroe-test-")
        self.home = os.path.join(self.tmp, "home")
        self.mac = os.path.join(self.tmp, "client")
        self.nas = os.path.join(self.tmp, "server")
        os.makedirs(self.mac)
        os.makedirs(self.nas)

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def soroe(self, *args, answers="", ok=True):
        env = dict(os.environ, SOROE_HOME=self.home)
        r = subprocess.run([sys.executable, SOROE, *args], input=answers, capture_output=True, text=True, env=env)
        out = r.stdout + r.stderr
        if ok and r.returncode != 0:
            self.fail(f"soroe {' '.join(args)} が失敗:\n{out}")
        return out

    def put(self, root, rel, text, age=0):
        p = os.path.join(root, rel)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "w", encoding="utf-8") as f:
            f.write(text)
        t = time.time() - age
        os.utime(p, (t, t))
        return p

    def read(self, root, rel):
        with open(os.path.join(root, rel), encoding="utf-8") as f:
            return f.read()

    def exists(self, root, rel):
        return os.path.exists(os.path.join(root, rel))

    def pair(self, kind="双方向", *extra):
        self.soroe("add", "t", self.mac, self.nas, "--kind", kind, "--names", "Mac,NAS",
                   "--allow-delete", "left,right", *extra)


class TestBoth(Base):
    def first_sync(self):
        self.put(self.mac, "a.txt", "A")
        self.put(self.nas, "a.txt", "A")
        self.pair()
        self.soroe("run", "t")

    def test_first_same_content_is_just_recorded(self):
        self.first_sync()
        self.assertIn("そろっています", self.soroe("check", "t"))

    def test_first_only_one_side_asks(self):
        self.put(self.mac, "only.txt", "M")
        self.pair()
        out = self.soroe("check", "t")
        self.assertIn("初めての同期", out)
        self.assertIn("聞くこと", out)
        self.soroe("run", "t", answers="c\ny\n")
        self.assertEqual(self.read(self.nas, "only.txt"), "M")

    def test_skipped_first_only_is_asked_again(self):
        # 初回に「飛ばす」と答えたものは、次の回に「増えた」と見て勝手にコピーしない（11-18 に見つけた不具合）
        self.put(self.mac, "a.txt", "A")
        self.put(self.nas, "a.txt", "A")
        self.put(self.nas, "only.txt", "N")
        self.pair()
        self.soroe("run", "t", answers="s\n")
        out = self.soroe("check", "t")
        self.assertIn("聞くこと", out)
        self.assertNotIn("へコピー", out)
        self.assertFalse(self.exists(self.mac, "only.txt"))
        self.soroe("run", "t", answers="c\ny\n")
        self.assertTrue(self.exists(self.mac, "only.txt"))
        self.assertIn("そろっています", self.soroe("check", "t"))

    def test_change_on_one_side_flows(self):
        self.first_sync()
        self.put(self.mac, "a.txt", "A2")
        self.put(self.nas, "new.txt", "N")
        self.soroe("run", "t", answers="y\n")
        self.assertEqual(self.read(self.nas, "a.txt"), "A2")
        self.assertEqual(self.read(self.mac, "new.txt"), "N")
        # 上書きした NAS の前の版は退避されている
        backups = [os.path.join(dp, f) for dp, _, fs in os.walk(os.path.join(self.nas, "_Soroe_古い版")) for f in fs]
        self.assertEqual(len(backups), 1)
        self.assertIn("そろっています", self.soroe("check", "t"))

    def test_conflict_keep_both(self):
        self.first_sync()
        self.put(self.mac, "a.txt", "from mac", age=100)
        self.put(self.nas, "a.txt", "from nas")
        self.soroe("run", "t", answers="b\ny\n")
        self.assertEqual(self.read(self.mac, "a.txt"), "from nas")   # 新しい方が元の名前
        alts = [f for f in os.listdir(self.mac) if f.startswith("a (Mac ")]
        self.assertEqual(len(alts), 1)
        self.assertEqual(self.read(self.nas, alts[0]), "from mac")   # 古い方も両側に残る
        self.assertIn("そろっています", self.soroe("check", "t"))

    def test_deleted_on_one_side_is_asked_and_skip_keeps(self):
        self.first_sync()
        os.remove(os.path.join(self.mac, "a.txt"))
        out = self.soroe("run", "t", answers="s\n")
        self.assertIn("Mac で消えた", out)
        self.assertTrue(self.exists(self.nas, "a.txt"))
        self.assertIn("聞くこと", self.soroe("check", "t"))          # 飛ばしたので次も聞く

    def test_deleted_then_delete_goes_to_backup(self):
        self.first_sync()
        os.remove(os.path.join(self.mac, "a.txt"))
        self.soroe("run", "t", answers="d\ny\n")
        self.assertFalse(self.exists(self.nas, "a.txt"))
        self.assertTrue(any("a.txt" in fs for _, _, fs in os.walk(os.path.join(self.nas, "_Soroe_古い版"))))

    def test_server_missing_does_nothing(self):
        self.first_sync()
        os.rename(self.nas, self.nas + "_off")                      # NAS がつながっていない
        out = self.soroe("run", "t", ok=False)
        self.assertIn("見つかりません", out)
        self.assertTrue(self.exists(self.mac, "a.txt"))

    def test_server_empty_mount_does_nothing(self):
        for i in range(12):
            self.put(self.mac, f"f{i}.txt", str(i))
            self.put(self.nas, f"f{i}.txt", str(i))
        self.put(self.mac, "a.txt", "A")
        self.put(self.nas, "a.txt", "A")
        self.pair()
        self.soroe("run", "t")
        shutil.rmtree(self.nas)
        os.makedirs(self.nas)                                        # マウントポイントだけ残った状態
        out = self.soroe("run", "t", ok=False)
        self.assertIn("空っぽ", out)
        self.assertTrue(self.exists(self.mac, "a.txt"))

    def test_unmounted_volume_does_nothing(self):
        self.first_sync()
        import json
        pairs_file = os.path.join(self.home, "pairs.json")
        with open(pairs_file, encoding="utf-8") as f:
            pairs = json.load(f)
        pairs["t"]["mounts"] = {"right": os.path.join(self.tmp, "not-mounted")}   # 外れたマウントのふり
        with open(pairs_file, "w", encoding="utf-8") as f:
            json.dump(pairs, f)
        out = self.soroe("run", "t", ok=False)
        self.assertIn("つながっていません", out)

    def test_mtime_drift_is_not_a_change(self):
        self.first_sync()
        p = os.path.join(self.nas, "a.txt")
        os.utime(p, (time.time() + 3600, time.time() + 3600))      # 中身は同じで日時だけずれた（SMB）
        out = self.soroe("run", "t")
        self.assertNotIn("へコピー", out)
        self.assertIn("日時だけ違った", out)
        self.assertIn("そろっています", self.soroe("check", "t"))

    def test_nfd_names_are_the_same_file(self):
        name = "自動保存.txt"
        self.put(self.mac, unicodedata.normalize("NFC", name), "X")
        self.put(self.nas, unicodedata.normalize("NFD", name), "X")
        self.pair()
        self.soroe("run", "t")
        self.assertIn("そろっています", self.soroe("check", "t"))
        os.makedirs(os.path.join(self.nas, unicodedata.normalize("NFD", "保存")))
        self.put(self.mac, os.path.join(unicodedata.normalize("NFC", "保存"), "s.txt"), "S")
        self.soroe("run", "t", answers="y\n")
        self.assertEqual(os.listdir(self.nas).count(unicodedata.normalize("NFD", "保存")), 1)  # フォルダーが増えない

    def test_rule_is_remembered_and_applied(self):
        self.put(self.mac, "Docs/x/1.dat", "m1", age=100)
        self.put(self.nas, "Docs/x/1.dat", "m1", age=100)
        self.put(self.mac, "Docs/y/2.dat", "m2", age=100)
        self.put(self.nas, "Docs/y/2.dat", "m2", age=100)
        self.pair()
        self.soroe("run", "t")
        self.put(self.mac, "Docs/x/1.dat", "mac new")
        self.put(self.nas, "Docs/x/1.dat", "nas old", age=50)
        self.put(self.mac, "Docs/y/2.dat", "mac new2")
        self.put(self.nas, "Docs/y/2.dat", "nas old2", age=50)
        # 1 件目で「新しい方」+ 今後もこうする → フォルダーは 2 番目（Docs）→ 2 件目は自動
        out = self.soroe("run", "t", answers="n!\n2\ny\n")
        self.assertIn("ルールにしました", out)
        self.assertEqual(self.read(self.nas, "Docs/y/2.dat"), "mac new2")
        self.assertIn("「Docs」で両方で変わったとき → 新しい方を使う", self.soroe("rules", "t"))
        self.put(self.nas, "Docs/x/1.dat", "nas newest")
        self.put(self.mac, "Docs/x/1.dat", "mac older", age=30)
        self.assertIn("ルールで自動", self.soroe("check", "t"))

    def test_mass_delete_needs_hai(self):
        for i in range(60):
            self.put(self.mac, f"f{i}.txt", str(i))
            self.put(self.nas, f"f{i}.txt", str(i))
        self.put(self.nas, "keep.txt", "k")
        self.put(self.mac, "keep.txt", "k")
        self.pair()
        self.soroe("run", "t")
        for i in range(60):
            os.remove(os.path.join(self.mac, f"f{i}.txt"))
        self.soroe("run", "t", answers="d!\n1\ny\n", ok=False)       # 「y」だけでは進まない
        self.assertTrue(self.exists(self.nas, "f0.txt"))

    def test_protected_side_never_deleted(self):
        self.put(self.mac, "a.txt", "A")
        self.put(self.nas, "a.txt", "A")
        self.soroe("add", "t", self.mac, self.nas, "--names", "Mac,NAS", "--allow-delete", "left")
        self.soroe("run", "t")
        os.remove(os.path.join(self.mac, "a.txt"))
        out = self.soroe("run", "t", answers="d\nr\ny\n")
        self.assertIn("消さない設定", out)
        self.assertTrue(self.exists(self.mac, "a.txt"))              # 戻した
        self.assertTrue(self.exists(self.nas, "a.txt"))

    def test_local_backup_keeps_server_clean(self):
        self.put(self.mac, "a.txt", "A")
        self.put(self.nas, "a.txt", "A")
        self.pair("双方向", "--backup", "local")
        self.soroe("run", "t")
        self.put(self.mac, "a.txt", "A2")
        self.soroe("run", "t", answers="y\n")
        self.assertFalse(self.exists(self.nas, "_Soroe_古い版"))
        self.assertTrue(os.path.isdir(os.path.join(self.home, "backups")))


class TestFav(Base):
    def test_main_only_does_not_flow_and_unfav_does_not_delete(self):
        self.put(self.nas, "lib/a.csv", "a")
        self.put(self.nas, "lib/b.csv", "b")
        self.put(self.mac, "lib/a.csv", "a")
        self.pair("お気に入り", "--main", "right")
        self.soroe("run", "t")
        self.assertFalse(self.exists(self.mac, "lib/b.csv"))          # 正にだけあるものは流さない
        os.remove(os.path.join(self.mac, "lib/a.csv"))                 # お気に入りから外した
        self.soroe("run", "t")
        self.assertTrue(self.exists(self.nas, "lib/a.csv"))           # 正は消さない
        self.put(self.mac, "lib/c.csv", "c")                           # Mac で増えた → 正へ
        self.soroe("run", "t", answers="y\n")
        self.assertEqual(self.read(self.nas, "lib/c.csv"), "c")


class TestAdd(Base):
    def test_add_never_deletes_and_asks_overwrite(self):
        self.put(self.mac, "a.txt", "A")
        self.pair("足すだけ", "--main", "right")
        self.soroe("run", "t", answers="y\n")
        self.assertEqual(self.read(self.nas, "a.txt"), "A")
        os.remove(os.path.join(self.mac, "a.txt"))
        self.soroe("run", "t")
        self.assertTrue(self.exists(self.nas, "a.txt"))               # 足すだけなので消さない
        self.put(self.mac, "a.txt", "A2")
        out = self.soroe("run", "t", answers="k\n")                    # 今のままにする
        self.assertIn("上書き", out)
        self.assertEqual(self.read(self.nas, "a.txt"), "A")
        self.assertIn("そろっています", self.soroe("check", "t"))     # 次からは聞かれない


if __name__ == "__main__":
    unittest.main()


class TestDestructive(unittest.TestCase):
    def test_conflict_right_counts_as_overwrite(self):
        # 衝突で「NAS を使う」（r）も Mac を上書きするので、多いときの歯止めに数える（11-19 に直した）
        sys.path.insert(0, os.path.dirname(SOROE))
        import soroe
        for q, a, want in (("conflict", "l", True), ("conflict", "r", True), ("conflict", "n", True),
                           ("conflict", "b", False), ("gone", "r", False), ("gone", "d", True),
                           ("only", "c", False), ("overwrite", "o", True), ("overwrite", "k", False)):
            it = soroe.Item("a.txt", "ask", "", q=q, on="left")
            it.answer = a
            self.assertEqual(soroe.destructive({}, it, {}), want, (q, a))


class TestKeepBothTwice(Base):
    def test_keep_both_twice_same_day(self):
        # 11-19 にアプリで見つけた：同じ日に 2 回「両方残す」と 2 回目が「同じ名前が既にあります」で止まった
        self.put(self.mac, "a.dat", "A", age=1000)
        self.put(self.nas, "a.dat", "A", age=1000)
        self.pair()
        self.soroe("run", "t")
        for k in (1, 2):
            self.put(self.mac, "a.dat", f"mac{k}", age=300 - k * 100)
            self.put(self.nas, "a.dat", f"nas{k}", age=250 - k * 100)
            out = self.soroe("run", "t", answers="b\ny\n")
            self.assertIn("エラー 0", out)
        for side in (self.mac, self.nas):
            alts = sorted(f for f in os.listdir(side) if f.startswith("a (Mac "))
            self.assertEqual(len(alts), 2, alts)
            self.assertTrue(any(a.endswith(" 2).dat") for a in alts), alts)
        self.assertIn("そろっています", self.soroe("check", "t"))


class TestAddChecks(Base):
    def test_nested_folders_are_refused(self):
        os.makedirs(os.path.join(self.mac, "inner"))
        out = self.soroe("add", "t", self.mac, os.path.join(self.mac, "inner"), ok=False)
        self.assertIn("もう片方の中", out)
        self.assertIn("組はまだありません", self.soroe("list"))


class UnreadableTest(unittest.TestCase):
    def test_読めないフォルダーの中は消えたと見ない(self):
        import importlib.util
        spec = importlib.util.spec_from_file_location("soroe", SOROE)
        soroe = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(soroe)
        root = tempfile.mkdtemp(prefix="soroe-test-")
        self.addCleanup(shutil.rmtree, root, True)
        mac, nas = os.path.join(root, "mac"), os.path.join(root, "nas")
        for base in (mac, nas):
            for rel in ("ok/a.txt", "locked/b.txt"):
                os.makedirs(os.path.dirname(os.path.join(base, rel)), exist_ok=True)
                with open(os.path.join(base, rel), "w") as f:
                    f.write(rel)
        pair = {"name": "t", "left": mac, "right": nas, "kind": "both", "main": "right",
                "names": ["Mac", "NAS"], "allow_delete": ["left", "right"], "exclude": []}
        state = {"files": {}, "synced_at": None}   # 初回：NAS の locked が読めないと Mac にだけあるように見える
        os.chmod(os.path.join(nas, "locked"), 0)
        try:
            sides = {s: soroe.Side(pair, s).scan() for s in soroe.SIDES}
            self.assertEqual(sides["right"].unreadable, ["locked"])
            items, _ = soroe.make_plan(pair, sides, state, [])
            self.assertNotIn("locked/b.txt", [i.path for i in items])
        finally:
            os.chmod(os.path.join(nas, "locked"), 0o755)
