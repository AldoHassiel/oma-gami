#!/usr/bin/python3
"""Tests for bin/oma-gami against a stand-in age (tests/fakebin).

    python3 -m unittest discover -s tests

Set OMA_GAMI_REAL_AGE=1 to run them against the real age on PATH instead.
"""
import contextlib
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
import importlib.util
from importlib.machinery import SourceFileLoader

HERE = os.path.dirname(os.path.abspath(__file__))
CLI = os.path.join(HERE, "..", "bin", "oma-gami")
FAKEBIN = os.path.join(HERE, "fakebin")
PASSWORD = "correct horse battery"


class CliTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="oma-gami-test-")
        self.env = dict(os.environ)
        self.env.update({
            "OMA_GAMI_STORE": os.path.join(self.tmp, "store"),
            "XDG_RUNTIME_DIR": os.path.join(self.tmp, "run"),
            "HOME": os.path.join(self.tmp, "home"),
            "XDG_CACHE_HOME": os.path.join(self.tmp, "home", ".cache"),
            "XDG_DATA_HOME": os.path.join(self.tmp, "home", ".local", "share"),
            "XDG_STATE_HOME": os.path.join(self.tmp, "home", ".local", "state"),
            "LANG": "C",
        })
        if not os.environ.get("OMA_GAMI_REAL_AGE"):
            self.env["PATH"] = FAKEBIN + os.pathsep + self.env.get("PATH", "")
        for key in ("store", "run", "home"):
            os.makedirs(os.path.join(self.tmp, key), mode=0o700)
        self.setup_store()

    def tearDown(self):
        self.reboot()
        shutil.rmtree(self.tmp, ignore_errors=True)

    def reboot(self):
        """Forget all that is in memory."""
        run = os.path.join(self.tmp, "run")
        for folder, _, _ in os.walk(run):
            os.chmod(folder, 0o700)
        shutil.rmtree(run)
        os.makedirs(run, mode=0o700)

    def cli(self, *args, input=None, check=True):
        proc = subprocess.run([sys.executable, CLI] + list(args), env=self.env, input=input,
                              capture_output=True, text=True, timeout=60)
        if check and proc.returncode != 0:
            self.fail("oma-gami %s failed (%d): %s" % (" ".join(args), proc.returncode, proc.stderr))
        return proc

    @contextlib.contextmanager
    def backend(self):
        """The backend loaded in this process, to change files at the exact
        moment a race would."""
        old = dict(os.environ)
        os.environ.update(self.env)
        try:
            loader = SourceFileLoader("omagami_race", CLI)
            mod = importlib.util.module_from_spec(importlib.util.spec_from_loader("omagami_race", loader))
            loader.exec_module(mod)
            yield mod
        finally:
            os.environ.clear()
            os.environ.update(old)

    def put_racing(self, mod, path, code=0):
        err = io.StringIO()
        with contextlib.redirect_stderr(err), contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(mod.main(["put", path]), code, err.getvalue())
        return err.getvalue()

    def write(self, path, text):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as fh:
            fh.write(text)
        return path

    def read(self, path):
        with open(path) as fh:
            return fh.read()

    def blobs(self):
        return sorted(os.listdir(os.path.join(self.env["OMA_GAMI_STORE"], "d")) +
                      os.listdir(os.path.join(self.env["OMA_GAMI_STORE"], "i")))

    # --------------------------------------------- nothing is deleted unstored

    def test_file_created_during_directory_import_survives(self):
        tree = os.path.join(self.tmp, "home", "tree")
        self.write(os.path.join(tree, "sub", "a.txt"), "a")
        with self.backend() as mod:
            commit = mod.commit_store
            mod.commit_store = lambda: (commit(), self.write(os.path.join(tree, "sub", "late.txt"), "late"))
            err = self.put_racing(mod, tree)
        self.assertEqual(self.read(os.path.join(tree, "sub", "late.txt")), "late")
        self.assertFalse(os.path.exists(os.path.join(tree, "sub", "a.txt")), "what was stored is gone")
        self.assertIn("still in place", err)

    def test_replaced_or_edited_original_survives(self):
        def replace(path):
            os.replace(self.write(path + ".new", "newer"), path)
        def edit(path):
            self.write(path, "newer")
        for change in (replace, edit):
            path = self.write(os.path.join(self.tmp, "home", change.__name__ + ".txt"), "older")
            with self.backend() as mod:
                commit = mod.commit_store
                mod.commit_store = lambda: (commit(), change(path))
                self.assertIn("still in place", self.put_racing(mod, path))
            self.assertEqual(self.read(path), "newer")

    def test_file_swapped_right_before_the_delete_survives(self):
        path = self.write(os.path.join(self.tmp, "home", "swap.txt"), "older")
        with self.backend() as mod:
            rename = os.rename
            def racing(src, dst):
                if src == path:
                    os.replace(self.write(path + ".new", "newer"), path)
                rename(src, dst)
            mod.os.rename = racing
            try:
                self.assertIn("still in place", self.put_racing(mod, path))
            finally:
                mod.os.rename = rename
        self.assertEqual(self.read(path), "newer")
        self.assertEqual([n for n in os.listdir(os.path.dirname(path)) if n.startswith(".oma-gami")], [])

    def test_failed_commit_keeps_originals_and_stores_nothing(self):
        tree = os.path.join(self.tmp, "home", "tree")
        self.write(os.path.join(tree, "a.txt"), "a")
        def fail(*args):
            raise OSError("disk full")
        for name in ("commit_store", "write_meta"):
            with self.backend() as mod:
                setattr(mod, name, fail)
                self.put_racing(mod, tree, code=2)
            self.assertEqual(self.read(os.path.join(tree, "a.txt")), "a")
            self.assertEqual(self.blobs(), [], name)

    def test_contents_reach_the_disk_before_the_original_goes(self):
        path = self.write(os.path.join(self.tmp, "home", "a.txt"), "a")
        events = []
        with self.backend() as mod:
            fsync, unlink = os.fsync, os.unlink
            def spy_fsync(fd):
                events.append("dir" if os.path.isdir("/proc/self/fd/%d" % fd) else "file")
                fsync(fd)
            def spy_unlink(p, **kw):
                if os.path.dirname(p) == os.path.dirname(path):
                    events.append("delete")
                unlink(p, **kw)
            mod.os.fsync, mod.os.unlink = spy_fsync, spy_unlink
            try:
                self.put_racing(mod, path)
            finally:
                mod.os.fsync, mod.os.unlink = fsync, unlink
        self.assertEqual(events, ["file", "file", "dir", "dir", "dir", "delete"])

    def test_file_changing_while_it_is_read_is_not_stored(self):
        path = self.write(os.path.join(self.tmp, "home", "log.txt"), "one")
        with self.backend() as mod:
            put = mod.put_stream
            def racing(source, *args, **kw):
                meta = put(source, *args, **kw)
                with open(path, "a") as fh:
                    fh.write(" two")
                return meta
            mod.put_stream = racing
            self.assertIn("changed while", self.put_racing(mod, path, code=2))
        self.assertEqual(self.read(path), "one two")
        self.assertEqual(self.blobs(), [])

    def test_restore_never_overwrites_nor_loses(self):
        path = self.write(os.path.join(self.tmp, "home", "a.txt"), "mine")
        self.cli("put", path)
        self.write(path, "other")
        self.write(path + ".part", "download")
        self.cli("unlock", input=PASSWORD + "\n")
        item = self.items()["a.txt"]["id"]
        with self.backend() as mod:
            def fail(fd):
                raise OSError("disk full")
            fsync, mod.os.fsync = os.fsync, fail
            try:
                with contextlib.redirect_stderr(io.StringIO()):
                    self.assertEqual(mod.main(["restore", item]), 2)
            finally:
                mod.os.fsync = fsync
        self.assertIn("a.txt", self.items(), "the drawer keeps what did not get out")
        target = json.loads(self.cli("restore", "--json", item).stdout)[0]
        self.assertEqual(self.read(target), "mine")
        self.assertEqual(os.path.basename(target), "a (2).txt")
        self.assertEqual(self.read(path), "other")
        self.assertEqual(self.read(path + ".part"), "download")

    # ------------------------------------------------------- from the audit

    def unlock(self):
        self.cli("unlock", input=PASSWORD + "\n")

    def put_text(self, name, text, *args):
        return json.loads(self.cli("put", "-", "--name=" + name, "--json", *args, input=text).stdout)[0]["id"]

    def path_of(self, item):
        return json.loads(self.cli("path", "--json", item).stdout)[0]

    def run_dir(self):
        with self.backend() as mod:
            return mod.runtime_dir()

    def test_lock_waits_for_a_running_unlock(self):
        run = self.run_dir()
        for delay in (0, 0.05, 0.1, 0.2):
            unlock = subprocess.Popen([sys.executable, CLI, "unlock"], env=self.env, stdin=subprocess.PIPE)
            unlock.stdin.write(PASSWORD.encode() + b"\n")
            unlock.stdin.close()
            with open(run + ".lock", "a") as fh:  # until it holds the lock
                import fcntl
                import time
                end = time.time() + 10
                while time.time() < end and unlock.poll() is None:
                    try:
                        fcntl.flock(fh, fcntl.LOCK_EX | fcntl.LOCK_NB)
                        fcntl.flock(fh, fcntl.LOCK_UN)
                        time.sleep(0.002)
                    except BlockingIOError:
                        break
            time.sleep(delay)
            self.cli("lock")
            unlock.wait()
            self.assert_locked()

    def test_lock_beside_running_decrypts_leaves_nothing(self):
        ids = [self.put_text("f%d.txt" % n, "x" * 200000) for n in range(6)]
        for _ in range(3):
            self.unlock()
            busy = [subprocess.Popen([sys.executable, CLI] + command, env=self.env,
                                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                    for command in (["path"] + ids, ["list", "--previews"], ["sync"], ["path"] + ids[::-1])]
            self.cli("lock")
            for proc in busy:
                proc.wait()
            self.assert_locked()

    def test_any_file_name_survives_being_opened(self):
        self.unlock()
        for name in (".stamp", "-x.txt", "\u00f1" * 118 + ".txt", "a#b?c%41.txt", "<img src=x>.txt"):
            item = self.put_text(name, "precious")
            path = self.path_of(item)
            self.cli("sync")
            self.cli("lock")
            self.unlock()
            self.assertEqual(self.read(self.path_of(item)), "precious", name)
            self.assertTrue(path.endswith(name))

    def test_name_that_is_not_utf8(self):
        raw = os.fsencode(os.path.join(self.tmp, "home")) + b"/caf\xe9.txt"
        with open(raw, "w") as fh:
            fh.write("x")
        self.cli("put", os.fsdecode(raw))
        self.assertFalse(os.path.exists(raw))
        self.unlock()
        item = self.items()["caf\ufffd.txt"]["id"]
        self.assertEqual(self.read(self.path_of(item)), "x")
        self.cli("restore", "--json", item)
        self.assertTrue(os.path.exists(raw), "back under its very name")

    def test_restore_keeps_mode_and_date_and_the_last_edit(self):
        path = self.write(os.path.join(self.tmp, "home", "run.sh"), "old")
        os.chmod(path, 0o755)
        os.utime(path, (10**9, 10**9))
        self.cli("put", path)
        self.unlock()
        self.cli("restore", self.items()["run.sh"]["id"])
        self.assertEqual((os.stat(path).st_mode & 0o777, int(os.stat(path).st_mtime)), (0o755, 10**9))
        self.cli("put", path)
        item = self.items()["run.sh"]["id"]
        self.write(self.path_of(item), "edited")
        self.cli("restore", item)
        self.assertEqual(self.read(path), "edited")

    def test_power_cut_during_sync_leaves_one_whole_version(self):
        for step in ("write_meta", "commit_store"):
            item = self.put_text(step, "short")
            self.unlock()
            self.write(self.path_of(item), "much longer than it was")
            with self.backend() as mod:
                def cut(*args):
                    os._exit(9)
                pid = os.fork()
                if pid == 0:
                    setattr(mod, step, cut)
                    mod.main(["sync"])
                    os._exit(0)
                self.assertEqual(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]), 9)
            self.reboot()
            self.unlock()
            self.assertIn(self.read(self.path_of(item)), ("short", "much longer than it was"))

    def test_file_saved_beside_an_opened_one_goes_in(self):
        item = self.put_text("a.txt", "a")
        self.unlock()
        folder = os.path.dirname(self.path_of(item))
        self.write(os.path.join(folder, "export.pdf"), "new")
        # Whatever it is called: it could be the only copy of something.
        for name in (".a.txt.swp", "a.txt~", "b.tmp", "sub/deep.bak"):
            self.write(os.path.join(folder, name), name)
        os.symlink("/etc/hostname", os.path.join(folder, "link"))
        self.cli("lock")
        self.assert_locked()
        self.unlock()
        items = self.items()
        self.assertEqual(set(items), {"a.txt", "export.pdf", ".a.txt.swp", "a.txt~", "b.tmp", "deep.bak"})
        self.assertEqual(self.read(self.path_of(items["deep.bak"]["id"])), "sub/deep.bak")
        self.cli("lock")
        self.assertEqual(len(self.blobs()), 12, "opening them does not make more")

    # --------------------------------------------- locking: all or nothing

    def memory(self):
        """What is in memory: {path: contents}."""
        found = {}
        for folder, _, files in os.walk(self.run_dir()):
            for name in files:
                with open(os.path.join(folder, name), "rb") as fh:
                    found[os.path.join(folder, name)] = fh.read()
        return found

    def assert_locked(self):
        """Nothing decrypted, and nowhere to leave it."""
        self.assertEqual(self.memory(), {})
        self.assertEqual(os.listdir(self.run_dir()), ["open"])
        with self.assertRaises(PermissionError):
            os.makedirs(os.path.join(self.run_dir(), "open", "0123456789abcdef", "a" * 20))

    def assert_unlocked(self):
        self.assertTrue(os.path.isfile(os.path.join(self.run_dir(), "id")))
        self.assertFalse(os.path.exists(os.path.join(self.run_dir(), "closing")))

    def texts(self):
        self.unlock()
        return sorted(self.read(self.path_of(m["id"])) for m in json.loads(self.cli("list", "--json").stdout))

    def empty_drawer(self):
        self.cli("delete", *[m["id"] for m in json.loads(self.cli("list", "--json").stdout)])
        self.cli("lock")

    @staticmethod
    def full(*args, **kw):
        raise OSError(28, "No space left on device")

    def opened_with_work(self):
        """An opened item with an edit, and two new files beside it."""
        item = self.put_text("a.txt", "old")
        self.unlock()
        path = self.path_of(item)
        self.write(path, "edit")
        self.write(os.path.join(os.path.dirname(path), "new.txt"), "new")
        self.write(os.path.join(os.path.dirname(path), "other~"), "other")
        return item

    def test_a_lock_that_cannot_store_changes_nothing(self):
        def one_file(mod):
            put = mod.put_stream
            mod.put_stream = lambda source, name, *a, **k: (
                self.full() if name == "new.txt" else put(source, name, *a, **k))
        broken = [lambda mod: setattr(mod, "encrypt_stream", self.full), one_file,
                  lambda mod: setattr(mod, "load_index", self.full),
                  lambda mod: setattr(mod, "sync_one", self.full),
                  lambda mod: setattr(mod, "exchange", self.full)]
        for number, breaks in enumerate(broken):
            with self.subTest(number=number):
                item = self.opened_with_work()
                for _ in range(2):
                    with self.backend() as mod, contextlib.redirect_stderr(io.StringIO()) as err:
                        breaks(mod)
                        self.assertEqual(mod.main(["lock"]), 2)
                        self.assertIn("No space", err.getvalue())
                    self.assert_unlocked()
                self.assertEqual(self.read(self.path_of(item)), "edit", "under its own name, ready to go on")
                self.cli("lock")
                self.assert_locked()
                self.assertEqual(self.texts(), ["edit", "new", "other"], "once each")
                self.assertEqual(self.items()["a.txt"]["id"], item)
                self.assertEqual(len(self.blobs()), 6)
                self.empty_drawer()

    def lock_racing(self, step, act, before=True, nth=0):
        """Lock, acting right before or after the nth time of a step of it."""
        with self.backend() as mod:
            real = getattr(mod, step)
            left = [nth]
            def racing(*args, **kw):
                mine = left[0] == 0
                left[0] -= 1
                if mine and before:
                    act()
                result = real(*args, **kw)
                if mine and not before:
                    act()
                return result
            setattr(mod, step, racing)
            with contextlib.redirect_stderr(io.StringIO()):
                return mod.main(["lock"])

    def test_editor_saving_at_any_step_of_the_lock(self):
        """Whichever way it saves. If it managed to, that is what is in the
        drawer; if not it was told. There is one item either way."""
        def in_place(path):
            with open(path, "r+") as fh:
                fh.truncate()
                fh.write("newest")
        def by_rename(path):
            os.replace(self.write(os.path.join(self.tmp, "home", "tmp"), "newest"), path)
        def making_the_folder(path):
            os.makedirs(os.path.dirname(path), exist_ok=True)
            self.write(path, "newest")
        steps = [(step, before) for before in (True, False) for step in (
            "in_use", "exchange", "store_opened", "sync_one", "write_stamp", "wipe_exact", "prune", "wipe_tree", "scrub_traces")]
        outcomes = set()
        item = self.put_text("a.txt", "old")
        for save in (in_place, by_rename, making_the_folder):
            for step, before in steps:
                with self.subTest(save=save.__name__, step=step, before=before):
                    self.unlock()
                    path = self.path_of(item)
                    edited = "edited before %s %s %s" % (save.__name__, step, before)
                    self.write(path, edited)
                    saved = []
                    def act():
                        try:
                            save(path)
                            saved.append(True)
                        except OSError:
                            saved.append(False)
                    self.assertEqual(self.lock_racing(step, act, before), 0)
                    self.assertEqual(len(saved), 1)
                    self.assert_locked()
                    outcomes.add(saved[0])
                    self.assertEqual(self.texts(), ["newest" if saved[0] else edited])
                    self.cli("lock")
        self.assertEqual(len(self.blobs()), 2)
        self.assertEqual(outcomes, {True, False})

    def test_killed_at_any_step_of_the_lock(self):
        """The next command puts everything back, and the next lock stores
        each thing once."""
        steps = ("in_use", "make_sealed", "exchange", "store_opened", "sync_one", "put_stream", "write_meta",
                 "commit_store", "change_index", "write_stamp", "wipe_exact", "wipe_file", "overwrite", "prune", "wipe_tree")
        killed = 0
        often = ("in_use", "make_sealed", "write_meta", "commit_store", "write_stamp", "wipe_exact", "wipe_file")
        for step in steps:
            for nth in (0, 1) if step in often else (0,):
                for before in (True, False):
                    with self.subTest(step=step, nth=nth, before=before):
                        item = self.put_text("a.txt", "old")
                        self.unlock()
                        path = self.path_of(item)
                        self.write(path, "edit")
                        self.write(os.path.join(os.path.dirname(path), "new.txt"), "new")
                        pid = os.fork()
                        if pid == 0:
                            self.lock_racing(step, lambda: os._exit(9), before, nth)
                            os._exit(0)
                        killed += os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]) == 9
                        if self.status()["unlocked"]:
                            self.cli("sync")
                            self.assert_unlocked()
                            self.assertEqual(self.read(self.path_of(item)), "edit")
                        self.cli("lock")
                        self.assert_locked()
                        self.assertEqual(self.texts(), ["edit", "new"])
                        self.assertEqual(set(self.items()), {"a.txt", "new.txt"})
                        self.empty_drawer()
        self.assertGreater(killed, 35)

    @contextlib.contextmanager
    def app(self, code, *args, cwd=None):
        """Some other program, that runs until the block ends."""
        proc = subprocess.Popen([sys.executable, "-c", code + "\nprint(flush=True)\ninput()", *args], cwd=cwd,
                                stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        proc.stdout.readline()
        try:
            yield proc
        finally:
            proc.communicate(b"\n")

    def test_it_does_not_lock_while_an_app_has_a_file_open(self):
        item = self.put_text("a.txt", "old")
        self.put_text("b.txt", "b")
        reads = "import sys\nfh = open(sys.stdin.readline().strip())"
        ways = {
            "started with its path": lambda path: self.app("", path),
            "started with its address": lambda path: self.app("", "file://" + path),
            "works in its folder": lambda path: self.app("", cwd=os.path.dirname(path)),
        }
        for way, start in ways.items():
            with self.subTest(way=way):
                self.unlock()
                path = self.path_of(item)
                self.path_of(self.items()["b.txt"]["id"])
                with start(path):
                    self.write(path, way)
                    proc = self.cli("lock", "--json", check=False)
                    self.assertEqual(proc.returncode, 6)
                    self.assertEqual(json.loads(proc.stdout), {"open": ["a.txt"]})
                    self.assert_unlocked()
                    self.assertEqual(self.read(path), way, "untouched")
                    self.assertEqual(json.loads(self.cli("sync", "--json").stdout), [], "and already stored")
                self.cli("lock")
                self.assert_locked()
        self.unlock()
        path = self.path_of(item)
        proc = subprocess.Popen([sys.executable, "-c", reads + "\nprint(flush=True)\ninput()"],
                                stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        proc.stdin.write(path.encode() + b"\n")
        proc.stdin.flush()
        proc.stdout.readline()
        self.assertEqual(self.cli("lock", check=False).returncode, 6, "it holds the file, to read it")
        self.cli("lock", "--anyway")
        self.assert_locked()
        self.unlock()
        self.path_of(item)
        self.cli("lock")  # what it holds is a copy long gone
        proc.communicate(b"\n")

    def test_an_app_writing_stops_even_lock_anyway(self):
        item = self.put_text("a.txt", "old")
        self.unlock()
        beside = self.write(os.path.join(os.path.dirname(self.path_of(item)), ".~lock.a.txt#"), "me")
        with open(self.path_of(item), "r+") as app:
            for _ in range(2):
                proc = self.cli("lock", "--anyway", check=False)
                self.assertEqual(proc.returncode, 6)
                self.assertIn("a.txt", proc.stderr)
                self.assert_unlocked()
                self.assertTrue(os.path.exists(beside))
                self.assertEqual(len(self.blobs()), 2, "nothing went in")
            app.write("saved late")
        os.unlink(beside)
        self.cli("lock")
        self.assertEqual(self.texts(), ["saved late"])
        self.assertEqual(list(self.items()), ["a.txt"])

    def test_unreadable_file_does_not_keep_it_from_locking(self):
        item = self.put_text("a.txt", "a")
        self.unlock()
        os.chmod(self.write(os.path.join(os.path.dirname(self.path_of(item)), "b.txt"), "b"), 0)
        self.cli("lock")
        self.assertEqual(self.texts(), ["a", "b"])

    def test_what_older_versions_could_not_store_goes_in(self):
        edited, moved, plain = (self.put_text(n, "old") for n in ("a.txt", "b.txt", "c.txt"))
        old = self.run_dir() + ".unsaved"
        with self.backend() as mod:
            for number, (item, base, name) in enumerate((
                    (edited, edited, "a.txt"), (moved, "x" * 20, "b.txt"), ("", "", "new.txt"))):
                entry = os.path.join(old, "%s.%s.%s" % (str(number + 2) * 20, item, base))
                os.makedirs(entry)
                text = ("kept " + name).encode()
                mod.encrypt_bytes(text, os.path.join(entry, "data"))
                mod.encrypt_bytes(json.dumps({"name": name, "size": len(text)}).encode(), os.path.join(entry, "meta"))
        self.write(os.path.join(old, "%s.%s.%s" % ("7" * 20, plain, plain), "plain", "c.txt"), "kept c.txt")
        # And one left decrypted where they were opened.
        self.write(os.path.join(self.run_dir(), "open", "k" * 20, "d.txt"), "kept d.txt")
        self.unlock()
        self.assertFalse(os.path.exists(old))
        self.cli("lock")
        self.assert_locked()
        self.assertEqual(self.texts(), sorted(["old", "kept a.txt", "kept b.txt", "kept c.txt", "kept d.txt", "kept new.txt"]))
        self.assertEqual(self.read(self.path_of(edited)), "kept a.txt", "the same item")
        self.assertEqual(self.read(self.path_of(moved)), "old", "it had changed since")

    def test_an_app_just_launched_counts_as_open(self):
        item = self.put_text("a.txt", "old")
        self.unlock()
        self.cli("open", item, "--app", "/nowhere.desktop")
        self.assertEqual(self.cli("lock", check=False).returncode, 6)
        mark = os.path.join(self.run_dir(), "launched", item)
        os.utime(mark, (1, 1))
        self.cli("lock")

    def test_window_from_before_a_lock_cannot_touch_the_new_copy(self):
        item = self.put_text("a.txt", "old")
        self.unlock()
        before = self.path_of(item)
        with self.app("", before):
            self.cli("lock", "--anyway")
            self.unlock()
            path = self.path_of(item)
            self.assertNotEqual(path, before)
            self.write(path, "newer")
            with self.assertRaises(OSError):
                self.write(before, "from the old window")
            self.cli("lock")  # the old window does not count
        self.assertEqual(self.texts(), ["newer"])

    def test_nothing_goes_out_while_an_app_has_it_open(self):
        path = self.write(os.path.join(self.tmp, "home", "a.txt"), "old")
        self.cli("put", path)
        self.unlock()
        item = self.items()["a.txt"]["id"]
        with self.app("", self.path_of(item)):
            proc = self.cli("restore", item, check=False)
            self.assertEqual(proc.returncode, 6)
            self.assertIn("a.txt", proc.stderr)
        self.assertFalse(os.path.exists(path))
        self.cli("restore", item)
        self.assertEqual(self.read(path), "old")

    def test_edit_saved_while_it_is_being_restored(self):
        path = os.path.join(self.tmp, "home", "a.txt")
        for step in ("let_go", "remove_item"):
            self.cli("put", self.write(path, "old"))
            self.unlock()
            item = self.items()["a.txt"]["id"]
            opened = self.path_of(item)
            with self.backend() as mod, contextlib.redirect_stdout(io.StringIO()):
                real = getattr(mod, step)
                setattr(mod, step, lambda *a, **k: (self.write(opened, "newest"), real(*a, **k)))
                self.assertEqual(mod.main(["restore", item]), 0)
            self.assertEqual(self.read(path), "old")
            self.cli("lock")
            self.assertEqual(self.texts(), ["newest"], step)
            self.empty_drawer()

    def test_original_still_open_for_writing_is_kept(self):
        path = self.write(os.path.join(self.tmp, "home", "log.txt"), "one")
        with open(path, "a") as app:
            self.assertIn("still in place", self.cli("put", path).stderr)
            app.write(" two")
        self.assertEqual(self.read(path), "one two")

    def test_nothing_is_deleted_if_writers_cannot_be_ruled_out(self):
        """Some filesystems, and files of other users, give no answer."""
        path = self.write(os.path.join(self.tmp, "home", "a.txt"), "original")
        with self.backend() as mod:
            mod.no_writers = lambda fd: None
            self.assertIn("still in place", self.put_racing(mod, path))
        self.assertEqual(self.read(path), "original")
        self.assertEqual(os.listdir(os.path.dirname(path)), ["a.txt"])
        self.unlock()
        item = self.items()["a.txt"]["id"]
        self.assertEqual(self.read(self.path_of(item)), "original", "and it was stored")

        opened = self.path_of(item)
        self.write(opened, "edit")
        for command in (["lock"], ["lock", "--anyway"]):
            with self.backend() as mod, contextlib.redirect_stderr(io.StringIO()) as err:
                mod.no_writers = lambda fd: None
                self.assertEqual(mod.main(command), 2)
            self.assertIn("cannot be ruled out", err.getvalue())
            self.assert_unlocked()
            self.assertEqual(self.read(opened), "edit", "under its own name")
        self.cli("lock")
        self.assertEqual(self.texts(), ["edit"])

    def test_deleting_or_restoring_leaves_files_beside_alone(self):
        for command in ("delete", "restore"):
            item = self.put_text("a.txt", "a")
            self.unlock()
            self.write(os.path.join(os.path.dirname(self.path_of(item)), command + ".txt"), command)
            self.cli(command, item)
            self.cli("lock")
        self.unlock()
        self.assertEqual({n: self.read(self.path_of(m["id"])) for n, m in self.items().items()},
                         {"delete.txt": "delete", "restore.txt": "restore"})

    def test_restore_stops_if_the_last_edit_cannot_be_saved(self):
        item = self.put_text("a.txt", "old")
        self.unlock()
        path = self.path_of(item)
        self.write(path, "edit")
        with self.backend() as mod, contextlib.redirect_stderr(io.StringIO()):
            mod.sync_one = self.full
            self.assertEqual(mod.main(["restore", item]), 2)
        self.assertEqual(self.read(path), "edit")

    def test_uninstall_stops_if_it_cannot_lock(self):
        item = self.put_text("a.txt", "old")
        self.unlock()
        path = self.path_of(item)
        self.fake_system()
        with self.app("", path):
            self.assertIn("nothing was removed", self.on_terminal(["uninstall"], [("[y/N]", "y")], code=2))
        self.assertEqual(self.read(path), "old")

    def test_own_copy_pasted_back_restores_outside_the_runtime(self):
        self.unlock()
        path = self.path_of(self.put_text("a.txt", "a"))
        copy = json.loads(self.cli("put", "--json", path).stdout)[0]["id"]
        self.assertTrue(os.path.exists(path))
        target = json.loads(self.cli("restore", "--json", copy).stdout)[0]
        self.assertEqual(target, os.path.join(self.tmp, "home", "Downloads", "a.txt"))

    def test_the_drawer_does_not_go_into_itself(self):
        for path in (self.tmp, self.env["OMA_GAMI_STORE"], os.path.join(self.env["OMA_GAMI_STORE"], "key")):
            self.assertEqual(self.cli("put", path, check=False).returncode, 2)
        self.assertTrue(os.path.exists(os.path.join(self.env["OMA_GAMI_STORE"], "key")))

    def test_one_bad_path_does_not_hide_the_good_ones(self):
        path = self.write(os.path.join(self.tmp, "home", "a.txt"), "a")
        proc = self.cli("put", "--json", os.path.join(self.tmp, "nope"), path, check=False)
        self.assertEqual(proc.returncode, 2)
        self.assertEqual([m["name"] for m in json.loads(proc.stdout)], ["a.txt"])
        self.assertFalse(os.path.exists(path))

    def test_item_in_a_folder_that_is_gone_shows_at_the_top(self):
        self.unlock()
        folder = json.loads(self.cli("mkdir", "--json", "--", "-F").stdout)[0]["id"]
        self.put_text("a.txt", "a", "--folder", folder)
        for sub in ("d", "i"):
            os.unlink(os.path.join(self.env["OMA_GAMI_STORE"], sub, folder))
        self.assertEqual(self.items()["a.txt"]["parent"], "")

    def test_setup_never_replaces_a_key_with_files(self):
        self.fake_system()
        item = self.put_text("a.txt", "a")
        store = self.env["OMA_GAMI_STORE"]
        with open(os.path.join(store, "pub")) as fh:
            pub = fh.read()
        os.unlink(os.path.join(store, "pub"))
        rest = [("Move it to the bottom?", "n"), ("screenshot", "n")]
        self.on_terminal(["setup"], [("Current password", "wrong one"), ("Current password", PASSWORD)] + rest)
        with open(os.path.join(store, "pub")) as fh:
            self.assertEqual(fh.read().strip(), pub.strip())
        self.unlock()
        self.assertEqual(self.read(self.path_of(item)), "a")
        self.cli("lock")
        os.unlink(os.path.join(store, "key"))
        self.assertEqual(self.cli("setup", check=False).returncode, 2)
        self.assertFalse(os.path.exists(os.path.join(store, "key")))

    def test_second_setup_does_not_replace_the_first(self):
        store = self.env["OMA_GAMI_STORE"]
        shutil.rmtree(store)
        os.makedirs(store)
        with self.backend() as mod, contextlib.redirect_stdout(io.StringIO()):
            def meanwhile():
                mod.choose_password = lambda: "the second one"
                with mod.session():
                    mod.make_key(PASSWORD)
                return "the second one"
            mod.choose_password = meanwhile
            mod.create_drawer()
        self.unlock()

    def test_traces_of_names_glib_leaves_unescaped(self):
        path = self.write(os.path.join(self.tmp, "home", "a (1), b & c.txt"), "a")
        recent = self.write(os.path.join(self.tmp, "home", ".local", "share", "recently-used.xbel"),
                            '<xbel><bookmark href="file://%s/home/a%%20(1),%%20b%%20&amp;%%20c.txt"/>'
                            '<bookmark href="file:///keep"/></xbel>' % self.tmp)
        os.chmod(recent, 0o600)
        import hashlib
        uri = "file://%s/home/a%%20(1),%%20b%%20&%%20c.txt" % self.tmp
        thumb = self.write(os.path.join(self.tmp, "home", ".cache", "thumbnails", "normal",
                                        hashlib.md5(uri.encode()).hexdigest() + ".png"), "")
        self.cli("put", path)
        self.assertFalse(os.path.exists(thumb))
        self.assertNotIn("(1)", self.read(recent))
        self.assertIn("keep", self.read(recent))
        self.assertEqual(os.stat(recent).st_mode & 0o777, 0o600)

    def test_a_download_that_fails_stores_nothing(self):
        self.assertEqual(self.cli("put-url", "http://127.0.0.1:9/x", check=False).returncode, 2)
        self.assertEqual(self.blobs(), [])

    def test_terminated_put_takes_back_what_went_in(self):
        import signal
        path = self.write(os.path.join(self.tmp, "home", "a.txt"), "a")
        with self.backend() as mod:
            pid = os.fork()
            if pid == 0:
                mod.commit_store = lambda: os.kill(os.getpid(), signal.SIGTERM)
                try:
                    mod.main(["put", path])
                finally:
                    os._exit(0)
            os.waitpid(pid, 0)
        self.assertEqual(self.read(path), "a")
        self.assertEqual(self.blobs(), [])

    def restore_racing(self, prepare):
        """Restore a.txt while someone else takes its name after the check."""
        path = self.write(os.path.join(self.tmp, "home", "a.txt"), "mine")
        self.cli("put", path)
        self.unlock()
        item = self.items()["a.txt"]["id"]
        with self.backend() as mod:
            free = mod.unique_path
            raced = []
            def racing(name):
                target = free(name)
                if not raced:
                    raced.append(self.write(target, "theirs"))
                return target
            mod.unique_path = racing
            undo = prepare(mod)
            try:
                with contextlib.redirect_stderr(io.StringIO()), contextlib.redirect_stdout(io.StringIO()):
                    code = mod.main(["restore", item])
            finally:
                undo()
        self.assertEqual(self.read(path), "theirs")
        self.assertEqual([n for n in os.listdir(os.path.dirname(path)) if n.startswith(".oma-gami")], [])
        return code, os.path.join(self.tmp, "home", "a (2).txt")

    def test_restore_race_never_replaces(self):
        import errno
        def native(mod):
            return lambda: None
        def by_link(mod):
            def refuse(*args):
                raise OSError(errno.EINVAL, "no such flag here")
            mod.rename_noreplace = refuse
            return lambda: None
        for way in (native, by_link):
            code, second = self.restore_racing(way)
            self.assertEqual(code, 0)
            self.assertEqual(self.read(second), "mine", way.__name__)
            os.unlink(second)

    def test_restore_fails_where_replacing_cannot_be_ruled_out(self):
        import errno
        def neither(mod):
            def refuse(*args, **kw):
                raise OSError(errno.EINVAL, "not on this filesystem")
            link, mod.rename_noreplace, os.link = os.link, refuse, refuse
            return lambda: setattr(os, "link", link)
        code, second = self.restore_racing(neither)
        self.assertEqual(code, 2)
        self.assertFalse(os.path.exists(second))
        self.assertIn("a.txt", self.items(), "still in the drawer")

    def test_restore_syncs_every_folder_before_the_drawer_lets_go(self):
        base = os.path.join(self.tmp, "home")
        path = self.write(os.path.join(base, "one", "two", "three", "a.txt"), "a")
        self.cli("put", path)
        shutil.rmtree(os.path.join(base, "one"))
        self.unlock()
        item = self.items()["a.txt"]["id"]
        events = []
        with self.backend() as mod:
            fsync, remove = os.fsync, mod.remove_item
            def spy(fd):
                events.append(os.readlink("/proc/self/fd/%d" % fd))
                fsync(fd)
            mod.remove_item = lambda meta, **kw: (events.append("let go"), remove(meta, **kw))
            os.fsync = spy
            try:
                with contextlib.redirect_stdout(io.StringIO()):
                    self.assertEqual(mod.main(["restore", item]), 0)
            finally:
                os.fsync = fsync
        before = events[:events.index("let go")]
        for folder in (base, base + "/one", base + "/one/two", base + "/one/two/three"):
            self.assertIn(folder, before)
        self.assertEqual(before[-1], base + "/one/two/three", "last, with the file's own name in it")

    def test_screenshot_key_leaves_a_file_of_the_users_alone(self):
        self.fake_system()
        extra = self.write(os.path.join(self.tmp, "home", ".config", "hypr", "oma-gami.lua"), "-- mine\n")
        self.on_terminal(["setup"], [("Move it to the bottom?", "n")])
        self.assertEqual(self.read(extra), "-- mine\n")

    def setup_store(self):
        # `setup` asks twice on the terminal; drive its pieces instead.
        old = dict(os.environ)
        os.environ.update(self.env)
        try:
            loader = SourceFileLoader("omagami", CLI)
            spec = importlib.util.spec_from_loader("omagami", loader)
            mod = importlib.util.module_from_spec(spec)
            loader.exec_module(mod)
            ident = os.path.join(self.tmp, "run", "id-setup")
            subprocess.check_call(["age-keygen", "-o", ident], env=self.env, stderr=subprocess.DEVNULL)
            pub = subprocess.check_output(["age-keygen", "-y", ident], env=self.env).decode().strip()
            mod.set_password(ident, PASSWORD)
            with open(mod.p_store("pub"), "w") as fh:
                fh.write(pub + "\n")
            os.unlink(ident)
        finally:
            os.environ.clear()
            os.environ.update(old)

    def status(self):
        return json.loads(self.cli("status").stdout)

    # ---------------------------------------------------------------- tests

    def test_status_after_setup(self):
        s = self.status()
        self.assertTrue(s["configured"])
        self.assertFalse(s["unlocked"])
        self.assertEqual(s["count"], 0)

    def test_wrong_password_stays_locked(self):
        proc = self.cli("unlock", "--quiet", input="nope\n", check=False)
        self.assertEqual(proc.returncode, 1)
        self.assertFalse(self.status()["unlocked"])

    def test_put_needs_no_password_and_hides_names(self):
        src = os.path.join(self.tmp, "home", "secret plans.txt")
        with open(src, "w") as fh:
            fh.write("top secret")
        out = json.loads(self.cli("put", "--json", src).stdout)
        self.assertEqual(out[0]["name"], "secret plans.txt")
        self.assertFalse(os.path.exists(src), "the original is deleted")
        store = self.env["OMA_GAMI_STORE"]
        listing = os.listdir(os.path.join(store, "d")) + os.listdir(os.path.join(store, "i"))
        for name in listing:
            self.assertNotIn("secret", name)
            with open(os.path.join(store, "d" if name in os.listdir(os.path.join(store, "d")) else "i", name), "rb") as fh:
                self.assertNotIn(b"top secret", fh.read())
        # Listing needs the password.
        self.assertEqual(self.cli("list", "--json", check=False).returncode, 3)

    def test_padding_hides_size(self):
        small = os.path.join(self.tmp, "home", "a")
        with open(small, "wb") as fh:
            fh.write(b"x" * 10)
        bigger = os.path.join(self.tmp, "home", "b")
        with open(bigger, "wb") as fh:
            fh.write(b"y" * 40000)
        self.cli("put", small, bigger)
        sizes = {os.path.getsize(os.path.join(self.env["OMA_GAMI_STORE"], "d", n))
                 for n in os.listdir(os.path.join(self.env["OMA_GAMI_STORE"], "d"))}
        self.assertEqual(len(sizes), 1, "both pad to the same 64 KiB bucket")

    def test_round_trip(self):
        src = os.path.join(self.tmp, "home", "photo.png")
        payload = b"\x89PNG\r\n\x1a\n" + os.urandom(5000)
        with open(src, "wb") as fh:
            fh.write(payload)
        self.cli("put", src)
        self.cli("put", "-", "--name", "note.txt", input="hello")
        self.cli("unlock", input=PASSWORD + "\n")
        items = json.loads(self.cli("list", "--json", "--previews").stdout)
        self.assertEqual(sorted(i["name"] for i in items), ["note.txt", "photo.png"])
        photo = next(i for i in items if i["name"] == "photo.png")
        self.assertEqual(photo["mime"], "image/png")
        self.assertEqual(photo["size"], len(payload))
        with open(photo["preview"], "rb") as fh:
            self.assertEqual(fh.read(), payload)

        path = json.loads(self.cli("path", "--json", photo["id"]).stdout)[0]
        self.assertTrue(path.startswith(self.env["XDG_RUNTIME_DIR"]))
        with open(path, "rb") as fh:
            self.assertEqual(fh.read(), payload, "padding is cut off")

        restored = json.loads(self.cli("restore", "--json", photo["id"]).stdout)[0]
        self.assertEqual(restored, src, "back to its original path")
        with open(restored, "rb") as fh:
            self.assertEqual(fh.read(), payload)
        names = [i["name"] for i in json.loads(self.cli("list", "--json").stdout)]
        self.assertEqual(names, ["note.txt"])

        self.cli("lock")
        self.assertFalse(self.status()["unlocked"])
        self.assertFalse(os.path.exists(path), "decrypted copies are wiped on lock")

    def test_restore_never_overwrites(self):
        src = os.path.join(self.tmp, "home", "doc.txt")
        with open(src, "w") as fh:
            fh.write("v1")
        self.cli("put", src)
        with open(src, "w") as fh:
            fh.write("v2")
        self.cli("unlock", input=PASSWORD + "\n")
        item = json.loads(self.cli("list", "--json").stdout)[0]
        restored = json.loads(self.cli("restore", "--json", item["id"]).stdout)[0]
        self.assertEqual(os.path.basename(restored), "doc (2).txt")
        with open(src) as fh:
            self.assertEqual(fh.read(), "v2")

    def test_delete(self):
        self.cli("put", "-", "--name", "x.txt", input="x")
        self.cli("unlock", input=PASSWORD + "\n")
        item = json.loads(self.cli("list", "--json").stdout)[0]
        self.cli("delete", item["id"])
        self.assertEqual(json.loads(self.cli("list", "--json").stdout), [])
        self.assertEqual(os.listdir(os.path.join(self.env["OMA_GAMI_STORE"], "d")), [])

    def test_new_empty_file_edited_and_synced(self):
        self.cli("unlock", input=PASSWORD + "\n")
        meta = json.loads(self.cli("put", "-", "--name", "nota.md", "--kind", "created", "--json", input="").stdout)[0]
        self.assertEqual(meta["size"], 0)
        self.assertEqual(meta["mime"], "text/markdown")
        path = json.loads(self.cli("path", "--json", meta["id"]).stdout)[0]
        with open(path) as fh:
            self.assertEqual(fh.read(), "")
        self.assertEqual(json.loads(self.cli("sync", "--json").stdout), [], "nothing changed yet")

        with open(path, "w") as fh:
            fh.write("# Hola\n")
        self.assertEqual(json.loads(self.cli("sync", "--json").stdout), [meta["id"]])
        self.assertEqual(json.loads(self.cli("sync", "--json").stdout), [], "synced once")
        item = json.loads(self.cli("list", "--json").stdout)[0]
        self.assertEqual(item["size"], 7)
        self.assertIn("modified", item)

        # An edit not synced yet is saved by lock, before the copy is wiped.
        with open(path, "w") as fh:
            fh.write("# Hola\nmundo\n")
        self.cli("lock")
        self.assertFalse(os.path.exists(path))
        self.cli("unlock", input=PASSWORD + "\n")
        again = json.loads(self.cli("path", "--json", meta["id"]).stdout)[0]
        with open(again) as fh:
            self.assertEqual(fh.read(), "# Hola\nmundo\n")

    def items(self):
        return {i["name"]: i for i in json.loads(self.cli("list", "--json").stdout)}

    def test_folders(self):
        self.cli("unlock", input=PASSWORD + "\n")
        docs = json.loads(self.cli("mkdir", "Docs", "--json").stdout)[0]
        self.assertEqual(docs["kind"], "folder")
        sub = json.loads(self.cli("mkdir", "Sub", "--folder", docs["id"], "--json").stdout)[0]
        self.cli("put", "-", "--name", "a.txt", "--folder", docs["id"], input="A")
        self.cli("put", "-", "--name", "b.txt", "--folder", sub["id"], input="B")
        self.cli("put", "-", "--name", "top.txt", input="T")
        items = self.items()
        self.assertEqual(items["a.txt"]["parent"], docs["id"])
        self.assertEqual(items["b.txt"]["parent"], sub["id"])
        self.assertEqual(items["top.txt"]["parent"], "")

        # Folders hold no contents to open.
        self.assertNotEqual(self.cli("path", docs["id"], check=False).returncode, 0)

        self.cli("move", items["top.txt"]["id"], "--to", sub["id"])
        self.assertEqual(self.items()["top.txt"]["parent"], sub["id"])
        self.cli("move", items["top.txt"]["id"], "--to", "root")
        self.assertEqual(self.items()["top.txt"]["parent"], "")
        bad = self.cli("move", docs["id"], "--to", sub["id"], check=False)
        self.assertNotEqual(bad.returncode, 0, "a folder cannot go inside itself")

        dest = os.path.join(self.tmp, "home", "out")
        os.makedirs(dest)
        restored = json.loads(self.cli("restore", "--json", "--dest", dest, docs["id"]).stdout)[0]
        with open(os.path.join(restored, "a.txt")) as fh:
            self.assertEqual(fh.read(), "A")
        with open(os.path.join(restored, "Sub", "b.txt")) as fh:
            self.assertEqual(fh.read(), "B")
        self.assertEqual(sorted(self.items()), ["top.txt"], "the folder and its contents left the drawer")

    def test_place_and_move_clears_position(self):
        self.cli("unlock", input=PASSWORD + "\n")
        docs = json.loads(self.cli("mkdir", "Docs", "--json").stdout)[0]
        a = json.loads(self.cli("put", "-", "--name", "a.txt", "--json", input="A").stdout)[0]
        b = json.loads(self.cli("put", "-", "--name", "b.txt", "--json", input="B").stdout)[0]
        self.cli("place", "%s=3,1" % a["id"], "%s=0,0" % b["id"])
        items = self.items()
        self.assertEqual(items["a.txt"]["pos"], [3, 1])
        self.assertEqual(items["b.txt"]["pos"], [0, 0])
        self.cli("place", "%s=" % b["id"])
        self.assertNotIn("pos", self.items()["b.txt"])
        self.assertNotEqual(self.cli("place", "%s=x,1" % a["id"], check=False).returncode, 0)
        self.cli("move", a["id"], "--to", docs["id"])
        self.assertNotIn("pos", self.items()["a.txt"], "a new folder means a new place")

    def test_delete_folder_deletes_contents(self):
        self.cli("unlock", input=PASSWORD + "\n")
        docs = json.loads(self.cli("mkdir", "Docs", "--json").stdout)[0]
        self.cli("put", "-", "--name", "a.txt", "--folder", docs["id"], input="A")
        self.cli("delete", docs["id"])
        self.assertEqual(self.items(), {})
        self.assertEqual(os.listdir(os.path.join(self.env["OMA_GAMI_STORE"], "d")), [])

    def test_put_directory_tree(self):
        tree = os.path.join(self.tmp, "home", "Proyecto")
        os.makedirs(os.path.join(tree, "src"))
        with open(os.path.join(tree, "README"), "w") as fh:
            fh.write("r")
        with open(os.path.join(tree, "src", "main.py"), "w") as fh:
            fh.write("m")
        self.cli("put", tree)
        self.assertFalse(os.path.exists(tree), "the original tree is removed")
        self.cli("unlock", input=PASSWORD + "\n")
        items = self.items()
        self.assertEqual(items["Proyecto"]["kind"], "folder")
        self.assertEqual(items["README"]["parent"], items["Proyecto"]["id"])
        self.assertEqual(items["main.py"]["parent"], items["src"]["id"])
        self.assertEqual(items["src"]["parent"], items["Proyecto"]["id"])
        restored = json.loads(self.cli("restore", "--json", items["Proyecto"]["id"]).stdout)[0]
        self.assertEqual(restored, tree, "back where it came from")
        with open(os.path.join(tree, "src", "main.py")) as fh:
            self.assertEqual(fh.read(), "m")

    def test_open_empty_file_uses_recorded_type(self):
        # xdg-open sees an empty file as inode/x-empty, which no app opens;
        # open must go by the type the drawer recorded from the name.
        bindir = os.path.join(self.tmp, "bin")
        os.makedirs(bindir)
        calls = os.path.join(self.tmp, "calls")
        with open(os.path.join(bindir, "xdg-mime"), "w") as fh:
            fh.write('#!/bin/sh\n[ "$3" = text/markdown ] && echo writer.desktop\n')
        with open(os.path.join(bindir, "gio"), "w") as fh:
            fh.write('#!/bin/sh\necho "$@" >> %s\n' % calls)
        for name in ("xdg-mime", "gio"):
            os.chmod(os.path.join(bindir, name), 0o755)
        apps = os.path.join(self.env["XDG_DATA_HOME"], "applications")
        os.makedirs(apps)
        with open(os.path.join(apps, "writer.desktop"), "w") as fh:
            fh.write("[Desktop Entry]\nType=Application\nName=W\nExec=true %f\n")
        self.env["PATH"] = bindir + os.pathsep + self.env["PATH"]

        self.cli("unlock", input=PASSWORD + "\n")
        meta = json.loads(self.cli("put", "-", "--name", "nota.md", "--json", input="").stdout)[0]
        path = self.cli("open", meta["id"]).stdout.strip()
        import time
        for _ in range(50):
            if os.path.exists(calls):
                break
            time.sleep(0.05)
        with open(calls) as fh:
            self.assertEqual(fh.read().split(), ["launch", os.path.join(apps, "writer.desktop"), path])

    def test_change_password(self):
        meta = json.loads(self.cli("put", "-", "--name", "a.txt", "--json", input="secreto").stdout)[0]
        key = os.path.join(self.env["OMA_GAMI_STORE"], "key")
        with open(key, "rb") as fh:
            before = fh.read()

        wrong = self.cli("passwd", "--stdin", input="nope\nnuevaclave1\n", check=False)
        self.assertEqual(wrong.returncode, 1)
        short = self.cli("passwd", "--stdin", input=PASSWORD + "\ncorta\n", check=False)
        self.assertEqual(short.returncode, 5)
        same = self.cli("passwd", "--stdin", input=PASSWORD + "\n" + PASSWORD + "\n", check=False)
        self.assertEqual(same.returncode, 5)
        with open(key, "rb") as fh:
            self.assertEqual(fh.read(), before, "a refused change leaves the key alone")

        self.cli("unlock", input=PASSWORD + "\n")
        self.cli("passwd", "--stdin", input=PASSWORD + "\nnuevaclave1\n")
        self.assertFalse(os.path.exists(key + ".part"))
        self.cli("lock")
        self.assertEqual(self.cli("unlock", input=PASSWORD + "\n", check=False).returncode, 1)
        self.cli("unlock", input="nuevaclave1\n")
        dest = os.path.join(self.tmp, "home", "out")
        os.makedirs(dest)
        restored = json.loads(self.cli("restore", "--json", "--dest", dest, meta["id"]).stdout)[0]
        with open(restored) as fh:
            self.assertEqual(fh.read(), "secreto", "files put in before still open")

    def on_terminal(self, args, answers, code=0):
        """Run a command on a terminal, answering each prompt in turn."""
        import pty, select, time
        pid, fd = pty.fork()
        if pid == 0:
            os.execve(sys.executable, [sys.executable, CLI] + args, self.env)
        text, seen, end = "", 0, time.time() + 60
        answers = list(answers)
        while time.time() < end:
            if not select.select([fd], [], [], 0.2)[0]:
                continue
            try:
                chunk = os.read(fd, 4096)
            except OSError:
                break
            if not chunk:
                break
            text += chunk.decode(errors="replace")
            if answers and answers[0][0] in text[seen:]:
                seen = len(text)
                time.sleep(0.1)  # getpass drops what is typed before it asks
                os.write(fd, (answers.pop(0)[1] + "\n").encode())
        status = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
        self.assertEqual(answers, [], "unanswered prompts; got: " + text)
        self.assertEqual(status, code, text)
        return text

    def fake_system(self):
        """Stand-ins for the commands that would change the real desktop."""
        bindir = os.path.join(self.tmp, "sysbin")
        os.makedirs(bindir)
        self.calls = os.path.join(self.tmp, "calls")
        for name, body in (("omarchy", 'echo "omarchy $@" >> %s' % self.calls),
                           ("sudo", 'echo "sudo $@" >> %s; exec "$@"' % self.calls),
                           ("hyprctl", "echo '[]'")):
            with open(os.path.join(bindir, name), "w") as fh:
                fh.write("#!/bin/sh\n%s\n" % body)
            os.chmod(os.path.join(bindir, name), 0o755)
        self.env["PATH"] = bindir + os.pathsep + self.env["PATH"]
        home = self.env["HOME"]
        os.makedirs(os.path.join(home, ".config", "omarchy"))
        os.makedirs(os.path.join(home, ".config", "hypr"))
        with open(os.path.join(home, ".config", "omarchy", "shell.json"), "w") as fh:
            fh.write('{"bar": {"position": "top"}}')
        self.hyprland = os.path.join(home, ".config", "hypr", "hyprland.lua")
        with open(self.hyprland, "w") as fh:
            fh.write('require("hypr.mine")\n')
        self.extra = os.path.join(home, ".config", "hypr", "oma-gami.lua")
        self.link = os.path.join(home, ".local", "bin", "oma-gami")

    def test_setup_and_uninstall(self):
        self.fake_system()
        shutil.rmtree(self.env["OMA_GAMI_STORE"])
        self.on_terminal(["setup"], [("Choose [1]", ""), ("New drawer password", PASSWORD), ("Repeat it", PASSWORD),
                                     ("Move it to the bottom?", "y"), ("screenshot", "y")])
        self.assertTrue(self.status()["configured"])
        self.cli("unlock", input=PASSWORD + "\n")
        self.assertTrue(os.path.islink(self.link))
        with open(self.calls) as fh:
            calls = fh.read()
        self.assertIn("omarchy bar position bottom", calls)
        self.assertIn("sudo install -d", calls)
        with open(self.hyprland) as fh:
            self.assertEqual(fh.read(), 'require("hypr.mine")\nrequire("hypr.oma-gami")\n')

        self.on_terminal(["uninstall"], [("Uninstall oma-gami?", "y"), ("Delete them too?", "")])
        self.assertFalse(os.path.lexists(self.link))
        self.assertFalse(os.path.exists(self.extra))
        with open(self.hyprland) as fh:
            self.assertEqual(fh.read(), 'require("hypr.mine")\n', "hyprland.lua is as it was")
        self.assertTrue(self.status()["configured"], "the drawer stays by default")
        self.on_terminal(["uninstall"], [("Uninstall oma-gami?", "y"), ("Delete them too?", "y")])
        self.assertFalse(os.path.exists(self.env["OMA_GAMI_STORE"]))

    def chkpwd(self, body):
        path = os.path.join(self.tmp, "sysbin", "unix_chkpwd")
        with open(path, "w") as fh:
            fh.write("#!/bin/sh\n%s\n" % body)
        os.chmod(path, 0o755)

    def test_setup_with_the_sudo_password(self):
        self.fake_system()
        self.chkpwd('[ "$(tr -d "\\000")" = "login pw" ] || exit 7')
        rest = [("Move it to the bottom?", "n"), ("screenshot", "n")]
        shutil.rmtree(self.env["OMA_GAMI_STORE"])
        text = self.on_terminal(["setup"], [("Choose [1]", "2"), ("Your sudo password", "a typo"),
                                            ("not your sudo password", "login pw")] + rest)
        self.assertNotIn("Repeat it", text, "the system confirmed it, so once is enough")
        self.assertNotIn("login pw", text)
        self.cli("unlock", input="login pw\n")

        # If the system cannot tell, it asks twice.
        self.cli("lock")
        self.chkpwd("exit 9")
        shutil.rmtree(self.env["OMA_GAMI_STORE"])
        self.on_terminal(["setup"], [("Choose [1]", "2"), ("Your sudo password", "login pw"),
                                     ("Repeat it", "login pw")] + rest)
        self.cli("unlock", input="login pw\n")

    def test_setup_changes_no_config_without_a_yes(self):
        self.fake_system()
        self.on_terminal(["setup"], [("Move it to the bottom?", "n"), ("screenshot", "n")])
        self.assertFalse(os.path.exists(self.calls))
        self.assertFalse(os.path.exists(self.extra))
        with open(self.hyprland) as fh:
            self.assertEqual(fh.read(), 'require("hypr.mine")\n')

    def test_rejects_bad_ids(self):
        self.cli("unlock", input=PASSWORD + "\n")
        proc = self.cli("path", "../../etc/passwd", check=False)
        self.assertNotEqual(proc.returncode, 0)

    def test_scrub_traces(self):
        home = self.env["HOME"]
        thumbs = os.path.join(home, ".cache", "thumbnails", "normal")
        os.makedirs(thumbs)
        os.makedirs(os.path.join(home, ".local", "share"))
        src = os.path.join(home, "leak.txt")
        with open(src, "w") as fh:
            fh.write("x")
        import hashlib
        import urllib.parse
        uri = "file://" + urllib.parse.quote(src)
        thumb = os.path.join(thumbs, hashlib.md5(uri.encode()).hexdigest() + ".png")
        with open(thumb, "wb") as fh:
            fh.write(b"png")
        recent = os.path.join(home, ".local", "share", "recently-used.xbel")
        with open(recent, "w") as fh:
            fh.write('<?xml version="1.0" encoding="UTF-8"?>\n<xbel version="1.0">'
                     '<bookmark href="%s" added="x"/><bookmark href="file:///keep.txt" added="y"/></xbel>' % uri)
        self.cli("put", src)
        self.assertFalse(os.path.exists(thumb))
        with open(recent) as fh:
            text = fh.read()
        self.assertNotIn("leak.txt", text)
        self.assertIn("keep.txt", text)

    def test_undo_history_that_nvim_keeps_of_opened_files(self):
        undo = os.path.join(self.env["XDG_STATE_HOME"], "nvim", "undo")
        item = self.put_text("a.txt", "x")
        self.unlock()
        ours = self.write(os.path.join(undo, self.path_of(item).replace("/", "%")), "text")
        other = self.write(os.path.join(undo, "%home%me%b.txt"), "text")
        self.cli("lock")
        self.assertFalse(os.path.exists(ours))
        self.assertTrue(os.path.exists(other))


if __name__ == "__main__":
    unittest.main()
