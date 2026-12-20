"""Runs the real Mudlet 5.1.2 (Linux AppImage, extracted) headless under Xvfb against a scripted server.

A profile is written into a fresh HOME, Mudlet is started with --profile, and the test driver script in the profile
(test/driver.lua) executes typed lines and Lua sent through files.
"""
import os, shutil, socket, subprocess, sys, tempfile, threading, time, sqlite3

# an extracted Mudlet 5.1.2 AppImage (./Mudlet.AppImage --appimage-extract); EK_MUDLET names its AppRun
MUDLET = os.environ.get("EK_MUDLET", os.path.expanduser("~/tools/mudlet/squashfs-root/AppRun"))
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))
import make_profile  # noqa: E402

IAC, DONT, DO, WONT, WILL, SB, GA, SE = 255, 254, 253, 252, 251, 250, 249, 240
MSDP = 69


class Server:
    """A line-based telnet server; subclasses implement on_connect(), handle(cmd) and on_subneg(data)."""

    def __init__(self):
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.sock.bind(("127.0.0.1", 0))
        self.sock.listen(1)
        self.port = self.sock.getsockname()[1]
        self.conn = None
        self.received = []
        self.received_at = []
        self.subnegs = []
        self.lock = threading.RLock()
        self.msdp_on = False
        self.last_was_prompt = False
        threading.Thread(target=self._serve, daemon=True).start()

    # ---- output
    def raw(self, b):
        with self.lock:
            if self.conn:
                try:
                    self.conn.sendall(b)
                except OSError:
                    pass

    def text(self, s):
        self.raw(s.encode("utf-8"))

    def prompt_text(self):
        return "<100/100hp> "

    def send_prompt(self):
        with self.lock:
            self.text(self.prompt_text())
            self.raw(bytes([IAC, GA]))
            self.last_was_prompt = True

    def respond(self, *lines):
        with self.lock:
            for l in lines:
                self.text(l + "\r\n")
            self.send_prompt()

    def push(self, *lines):
        with self.lock:
            if self.last_was_prompt:
                self.text("\r\n")
            for l in lines:
                self.text(l + "\r\n")
            self.send_prompt()

    def send_msdp(self, var, val):
        self.raw(bytes([IAC, SB, MSDP, 1]) + var.encode() + bytes([2]) + val.encode("utf-8") + bytes([IAC, SE]))

    # ---- input
    def _serve(self):
        conn, _ = self.sock.accept()
        self.conn = conn
        self.on_connect()
        buf = bytearray()
        state, sb = 0, bytearray()
        while True:
            try:
                data = conn.recv(4096)
            except OSError:
                return
            if not data:
                return
            for b in data:
                if state == 0:
                    if b == IAC:
                        state = 1
                    elif b == 10:
                        cmd = buf.decode("utf-8", "replace").rstrip("\r")
                        buf.clear()
                        with self.lock:
                            self.received.append(cmd)
                            self.received_at.append(time.time())
                            self.last_was_prompt = False
                            try:
                                self.handle(cmd)
                            except Exception as e:  # noqa: BLE001
                                self.text("FAKE ERROR %r\r\n" % e)
                    else:
                        buf.append(b)
                elif state == 1:
                    if b == SB:
                        sb.clear()
                        state = 3
                    elif b in (WILL, WONT, DONT):
                        state = 2
                    elif b == DO:
                        state = 5
                    else:
                        state = 0
                elif state == 2:
                    state = 0
                elif state == 5:
                    if b == MSDP:
                        self.msdp_on = True
                    state = 0
                elif state == 3:
                    if b == IAC:
                        state = 4
                    else:
                        sb.append(b)
                elif state == 4:
                    if b == SE:
                        with self.lock:
                            self.subnegs.append(bytes(sb))
                            self.on_subneg(bytes(sb))
                        state = 0
                    else:
                        sb.append(b)
                        state = 3

    def on_connect(self):
        self.raw(bytes([IAC, WILL, MSDP]))

    def handle(self, cmd):
        self.respond("Huh?")

    def on_subneg(self, data):
        pass


KIT_DIR = os.path.abspath(os.path.join(ROOT, "..", "src", "scripts", "erionkit"))


def kit_mudlet(server, keep=False, db=None):
    """Mudlet with the real ErionKit profile: the test driver, then the kit's loader script; the kit folder copied in."""
    extra = {"erionkit": KIT_DIR}
    # the community map is not part of the kit: EK_TEST_MAP names it (fake_erion.py serves the same world)
    test_map = os.environ.get("EK_TEST_MAP")
    if test_map and os.path.isfile(test_map):
        extra["erionkit/erion_map.tsv"] = test_map
    if db:
        extra["erionkit.db"] = db
    return Mudlet(server, [("ErionKit loader", make_profile.LOADER)], extra_files=extra, keep=keep)


class Mudlet:
    """One headless Mudlet with one profile."""

    def __init__(self, server, scripts, profile="Erion", extra_files=None, keep=False):
        if os.name == "nt":
            # A hidden startup flag cannot stop Qt from later opening a dialog.
            # Require an offscreen platform before starting a test client.
            if not os.path.isfile(os.path.join(os.environ["EK_WINDOWS_CLIENT"], "platforms", "qoffscreen.dll")):
                raise RuntimeError("Offscreen Qt plugin missing. Use the Lua-only tests on this host.")
        self.server = server
        self.tmp = tempfile.mkdtemp(prefix="ekm-")
        self.home = os.path.join(self.tmp, "home")
        self.io = os.path.join(self.tmp, "io")
        os.makedirs(os.path.join(self.io, "out"))
        open(os.path.join(self.io, "cmd.txt"), "w").close()
        profiles = os.path.join(self.home, ".config", "mudlet", "profiles")
        driver = open(os.path.join(HERE, "driver.lua"), encoding="utf-8").read()
        self.pdir = make_profile.write_profile(profiles, profile, "127.0.0.1", server.port,
                                               [("test driver", driver)] + list(scripts))
        for rel, src in (extra_files or {}).items():
            dest = os.path.join(self.pdir, rel)
            if os.path.isdir(src):
                shutil.copytree(src, dest, dirs_exist_ok=True)
            else:
                os.makedirs(os.path.dirname(dest), exist_ok=True)
                shutil.copy(src, dest)
        env = dict(os.environ, HOME=self.home, XDG_CONFIG_HOME=os.path.join(self.home, ".config"),
                   EKTEST_DIR=self.io, MUDLET_TEST_MODE="1", LANG="C.UTF-8", LC_ALL="C.UTF-8")
        self.stdout = open(os.path.join(self.tmp, "stdout.txt"), "w")
        if os.name == "nt":
            env["QT_QPA_PLATFORM"] = "offscreen"
            # Use a private portable client, never a real profile or its running process.
            client = os.path.join(self.tmp, "client")
            shutil.copytree(os.environ["EK_WINDOWS_CLIENT"], client,
                            ignore=shutil.ignore_patterns("portable.txt", "data"))
            with open(os.path.join(client, "portable.txt"), "w", encoding="utf-8") as out:
                out.write(os.path.dirname(profiles))
            startup = subprocess.STARTUPINFO()
            startup.dwFlags |= subprocess.STARTF_USESHOWWINDOW
            startup.wShowWindow = subprocess.SW_HIDE
            self.proc = subprocess.Popen([os.path.join(client, "Mudlet.exe"), "--profile", profile, "--mirror"],
                                         cwd=client, env=env, startupinfo=startup, creationflags=subprocess.CREATE_NO_WINDOW,
                                         stdout=self.stdout, stderr=subprocess.STDOUT)
        else:
            self.proc = subprocess.Popen(["xvfb-run", "-a", "-s", "-screen 0 1600x1200x24", MUDLET, "--profile", profile,
                                          "--mirror"], env=env, stdout=self.stdout, stderr=subprocess.STDOUT,
                                         cwd=os.path.dirname(MUDLET), start_new_session=True)
        self.n = 0
        self.keep = keep

    # ---- driving
    def _cmd(self, kind, text):
        self.n += 1
        cid = "c%d" % self.n
        with open(os.path.join(self.io, "cmd.txt"), "a", encoding="utf-8") as f:
            f.write("%s %s %s\n" % (kind, cid, text.replace("\n", " ")))
        return cid

    def _result(self, cid, timeout=15):
        path = os.path.join(self.io, "out", cid + ".txt")
        end = time.time() + timeout
        while time.time() < end:
            if os.path.exists(path):
                return open(path, encoding="utf-8").read()
            time.sleep(0.02)
        raise TimeoutError("no answer for " + cid + "\n" + self.tail())

    def type(self, text):
        self._result(self._cmd("T", text))

    def lua(self, code):
        r = self._result(self._cmd("L", code))
        if r.startswith("ERR "):
            raise RuntimeError("Lua error: " + r[4:])
        return r[3:]

    def wait(self, cond, what, timeout=15):
        end = time.time() + timeout
        last = None
        while time.time() < end:
            try:
                if cond():
                    return
            except Exception as e:  # noqa: BLE001
                last = e
            time.sleep(0.05)
        raise TimeoutError("timed out waiting for %s (%s)\n%s" % (what, last, self.tail()))

    def lines(self):
        p = os.path.join(self.io, "lines.txt")
        return open(p, encoding="utf-8", errors="replace").read().splitlines() if os.path.exists(p) else []

    def shown(self):
        # The Windows GUI build has no console mirror. Read its actual main buffer.
        if os.name == "nt" and self.proc.poll() is None and not getattr(self, "_reading", False):
            self._reading = True
            try:
                return self.lua(r"return table.concat(getLines(0,getLineNumber()), '\n')")
            finally:
                self._reading = False
        self.stdout.flush()
        return open(os.path.join(self.tmp, "stdout.txt"), encoding="utf-8", errors="replace").read()

    def tail(self, n=60):
        return "\n".join(self.shown().splitlines()[-n:])

    def sql(self, query, db="erionkit.db"):
        self.lua("EK.db.flush() return true")
        con = sqlite3.connect("file:%s?mode=ro" % os.path.join(self.pdir, db), uri=True)
        try:
            row = con.execute(query).fetchone()
            return row[0] if row else None
        finally:
            con.close()

    def close(self):
        try:
            if os.name == "nt": self.proc.terminate()
            else: os.killpg(self.proc.pid, 15)
        except OSError:
            pass
        try:
            self.proc.wait(10)
        except subprocess.TimeoutExpired:
            if os.name == "nt": self.proc.kill()
            else: os.killpg(self.proc.pid, 9)
            self.proc.wait(10)
        self.stdout.close()
        if not self.keep:
            shutil.rmtree(self.tmp, ignore_errors=True)
