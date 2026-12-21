#!/usr/bin/python3
"""Tests for bin/oma-gami against a stand-in age (tests/fakebin).

    python3 -m unittest discover -s tests

Set OMA_GAMI_REAL_AGE=1 to run them against the real age on PATH instead.
"""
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
            "LANG": "C",
        })
        if not os.environ.get("OMA_GAMI_REAL_AGE"):
            self.env["PATH"] = FAKEBIN + os.pathsep + self.env.get("PATH", "")
        for key in ("store", "run", "home"):
            os.makedirs(os.path.join(self.tmp, key), mode=0o700)
        self.setup_store()

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def cli(self, *args, input=None, check=True):
        proc = subprocess.run([sys.executable, CLI] + list(args), env=self.env, input=input,
                              capture_output=True, text=True, timeout=60)
        if check and proc.returncode != 0:
            self.fail("oma-gami %s failed (%d): %s" % (" ".join(args), proc.returncode, proc.stderr))
        return proc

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
        self.cli("grace", "9999999999")
        self.cli("passwd", "--stdin", input=PASSWORD + "\nnuevaclave1\n")
        self.assertFalse(os.path.exists(os.path.join(self.env["XDG_RUNTIME_DIR"], ".ogm", "grace")),
                         "a new password ends the grace time")
        self.assertFalse(os.path.exists(key + ".part"))
        self.cli("lock")
        self.assertEqual(self.cli("unlock", input=PASSWORD + "\n", check=False).returncode, 1)
        self.cli("unlock", input="nuevaclave1\n")
        dest = os.path.join(self.tmp, "home", "out")
        os.makedirs(dest)
        restored = json.loads(self.cli("restore", "--json", "--dest", dest, meta["id"]).stdout)[0]
        with open(restored) as fh:
            self.assertEqual(fh.read(), "secreto", "files put in before still open")

    def on_terminal(self, args, answers):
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
        code = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
        self.assertEqual(answers, [], "unanswered prompts; got: " + text)
        self.assertEqual(code, 0, text)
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


if __name__ == "__main__":
    unittest.main()
