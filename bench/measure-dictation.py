#!/usr/bin/env python3
"""Black-box dictation timing for OpenVoice and other dictation apps.

Drives the app the way a person would: plays a recording from the test set
into BlackHole (the default input for the session), presses the app's
shortcut, and reads the text the app inserts into TextEdit. The Swift helper
in harness/ does each dictation; this script picks the recordings, repeats
them, samples the app's memory and writes the results.

    bench/measure-dictation.py --product voxt --reps 5 --out runs/voxt-warm
    bench/measure-dictation.py --product voxt --state process-cold --runs 10 --out runs/voxt-cold

States:
  warm          the app is running and has dictated before (two warm-up runs, not counted)
  process-cold  each run quits the app and every process of its bundle, launches it, and
                dictates the shortest English recording until text appears

The main latency is stop to text: from the shortcut press that ends the recording to
the last change of the inserted text. Speech end to text is reported beside it; it
includes the --stop-after-ms pause and the recording's 500 ms tail.

Needs: BlackHole 2ch, Accessibility for the process that runs this, the app set
up with its defaults, and Xcode's swiftc for the helper. Python 3.9, standard library.
Writes runs.jsonl (every run, failures included), run.json and summary.json under --out.
"""
from __future__ import annotations

import argparse
import ctypes
import difflib
import hashlib
import json
import os
import platform
import plistlib
import random
import signal
import sqlite3
import statistics
import subprocess
import sys
import threading
import time
import unicodedata
from datetime import datetime, timezone
from pathlib import Path
from typing import Dict, List, Optional, Tuple

HERE = Path(__file__).resolve().parent
HELPER_SRC = HERE / "harness/main.swift"
HELPER = HERE / "harness/.build/ovbench"
DEFAULT_TESTSET = Path.home() / "openvoice-bench/testset/v1/manifest.json"
TEXT_FILE = Path.home() / "openvoice-bench/scratch/target.txt"
VIRTUAL_INPUT = "BlackHole 2ch"
SAMPLE_EVERY_S = 0.2

PRODUCTS = {
    "voxt": {
        "app": "/Applications/Voxt.app", "bundle_id": "dev.hehehai.voxtnew", "binary": "Contents/MacOS/Voxt",
        "key": "rightoption", "trigger": "tap",
        "history_db": "~/Library/Application Support/VoxtNew/voxtnew.db",
    },
    "openvoice": {
        "app": "/Applications/OpenVoice.app", "bundle_id": "dev.openvoice.app", "binary": "Contents/MacOS/OpenVoice",
        "key": None, "trigger": "tap", "history_db": None,
        # model servers are told their port on the command line
        "port_roles": {8100: "asr", 8103: "asr_fast", 8101: "llm", 8106: "embed"},
        # what the app itself checks before it lets a dictation start (HostSupervisor.probe)
        "ready_urls": {"host": "http://127.0.0.1:8765/v1/capabilities", "asr": "http://127.0.0.1:8100/v1/models",
                       "asr_fast": "http://127.0.0.1:8103/v1/models", "llm": "http://127.0.0.1:8101/v1/models"},
    },
}

# ---------------------------------------------------------------- libproc


class _RUsageInfoV2(ctypes.Structure):
    _fields_ = [("ri_uuid", ctypes.c_uint8 * 16)] + [(name, ctypes.c_uint64) for name in (
        "ri_user_time", "ri_system_time", "ri_pkg_idle_wkups", "ri_interrupt_wkups", "ri_pageins",
        "ri_wired_size", "ri_resident_size", "ri_phys_footprint", "ri_proc_start_abstime",
        "ri_proc_exit_abstime", "ri_child_user_time", "ri_child_system_time",
        "ri_child_pkg_idle_wkups", "ri_child_interrupt_wkups", "ri_child_pageins",
        "ri_child_elapsed_abstime", "ri_diskio_bytesread", "ri_diskio_byteswritten")]


class _TimebaseInfo(ctypes.Structure):
    _fields_ = [("numer", ctypes.c_uint32), ("denom", ctypes.c_uint32)]


_libsystem = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
_timebase = _TimebaseInfo()
_libsystem.mach_timebase_info(ctypes.byref(_timebase))
_libsystem.mach_absolute_time.restype = ctypes.c_uint64


def now_ns() -> int:
    """mach_absolute_time in ns: the helper's clock (DispatchTime uptime). time.monotonic_ns is not."""
    return _libsystem.mach_absolute_time() * _timebase.numer // _timebase.denom


def all_pids() -> List[int]:
    buf = (ctypes.c_int * 16384)()
    count = _libsystem.proc_listallpids(buf, ctypes.sizeof(buf))
    return [pid for pid in buf[:max(0, count)] if pid > 0]


def pid_path(pid: int) -> str:
    buf = ctypes.create_string_buffer(4096)
    length = _libsystem.proc_pidpath(pid, buf, len(buf))
    return buf.raw[:length].decode("utf-8", "replace") if length > 0 else ""


def pid_usage(pid: int) -> Optional[Tuple[int, int]]:
    """(phys_footprint bytes, CPU time ns), or None when the process is gone."""
    info = _RUsageInfoV2()
    if _libsystem.proc_pid_rusage(pid, 2, ctypes.byref(info)) != 0:
        return None
    return info.ri_phys_footprint, (info.ri_user_time + info.ri_system_time) * _timebase.numer // _timebase.denom


def mib(n: int) -> float:
    return round(n / 2**20, 1)


# ---------------------------------------------------------------- the product


class Product:
    def __init__(self, name: str, app: Optional[str], key: Optional[str], trigger: Optional[str]):
        spec = PRODUCTS[name]
        self.name = name
        self.app = Path(app or spec["app"]).resolve()
        if not (self.app / "Contents/Info.plist").is_file():
            sys.exit(f"{self.app}: not an app bundle")
        self.bundle_id = spec["bundle_id"]
        self.binary = os.path.realpath(self.app / spec["binary"])
        self.prefix = os.path.realpath(self.app) + "/"
        self.key = key or spec["key"]
        if not self.key:
            sys.exit(f"--key is needed for {name}: the shortcut that starts and stops a dictation")
        self.trigger = trigger or spec["trigger"]
        self.port_roles = spec.get("port_roles", {})
        self.ready_urls: Dict[str, str] = spec.get("ready_urls", {})
        self.history_db = Path(os.path.expanduser(spec["history_db"])) if spec.get("history_db") else None
        self.roles: Dict[int, str] = {}

    def owns(self, path: str) -> bool:
        return path.startswith(self.prefix)

    def pids(self) -> List[int]:
        me = os.getpid()
        return [pid for pid in all_pids() if pid != me and self.owns(pid_path(pid))]

    def running(self) -> bool:
        return any(pid_path(p) == self.binary for p in all_pids())

    def role(self, pid: int, path: str) -> str:
        if pid not in self.roles:
            if path == self.binary:
                role = "app"
            else:
                fields = subprocess.run(["ps", "-o", "ppid=,command=", "-p", str(pid)],
                                        capture_output=True, text=True).stdout.strip().split(None, 1)
                ppid, command = (int(fields[0]), fields[1]) if len(fields) == 2 else (0, "")
                role = os.path.basename(path)
                # the Python host, or the Rust one bundled beside it (#318)
                if "host.sessions" in command or role == "openvoice-host":
                    role = "host"
                for port, name in self.port_roles.items():
                    if f"--port {port}" in command or f"--port={port}" in command:
                        role = name
                # A helper a server spawned (a resource tracker, an engine core) counts as that server.
                parent = pid_path(ppid) if ppid > 1 else ""
                if role == os.path.basename(path) and self.owns(parent) and parent != self.binary:
                    role = self.role(ppid, parent)
            self.roles[pid] = role
        return self.roles[pid]

    def host_impl(self) -> Optional[str]:
        """OpenVoice only: which host runs now, the Python one or the Rust one (#318); None if neither."""
        for p in self.pids():
            if pid_path(p).endswith("/rust-host/openvoice-host"):
                return "rust"
            if "host.sessions" in subprocess.run(["ps", "-o", "command=", "-p", str(p)],
                                                 capture_output=True, text=True).stdout:
                return "python"
        return None

    def describe(self) -> dict:
        info = plistlib.loads((self.app / "Contents/Info.plist").read_bytes())
        out = {"product": self.name, "app": str(self.app), "bundle_id": self.bundle_id,
               "version": info.get("CFBundleShortVersionString", ""), "build": info.get("CFBundleVersion", ""),
               "binary_sha256": sha256(Path(self.binary)), "key": self.key, "trigger": self.trigger}
        if self.name == "openvoice":
            # Only settings changed from their default are stored; an empty dict means all defaults.
            prefs = Path.home() / f"Library/Preferences/{self.bundle_id}.plist"
            try:
                raw = plistlib.loads(prefs.read_bytes()) if prefs.exists() else {}
                out["settings"] = {k: v for k, v in raw.items() if not k.startswith("NSWindow")}
            except Exception as e:
                out["settings"] = {"unreadable": str(e)}
            out["servers"] = sorted({" ".join(subprocess.run(["ps", "-o", "command=", "-p", str(p)], capture_output=True,
                                                             text=True).stdout.split()[2:6]) for p in self.pids()} - {""})
            out["host"] = self.host_impl()
        if self.name == "voxt" and self.history_db and self.history_db.exists():
            try:   # read-only needs the app running: its WAL index exists only then
                with sqlite3.connect(f"file:{self.history_db}?mode=ro", uri=True) as db:
                    row = db.execute("select doc from documents where key='settings:app'").fetchone()
                out["settings"] = json.loads(row[0]) if row else None
            except sqlite3.Error as e:
                out["settings"] = {"unreadable": str(e)}
            models = Path.home() / "Library/Application Support/SGLang Omni/models"
            out["models"] = {d.name[8:].replace("--", "/", 1): (d / "refs/main").read_text().strip()
                             for d in sorted(models.glob("models--*")) if (d / "refs/main").exists()}
        return out

    def quit(self, wait_s: float = 20) -> List[int]:
        """Quits the app, then ends whatever of its bundle is still running. Returns pids it had to kill."""
        if self.running():
            subprocess.run(["osascript", "-e", f'quit app id "{self.bundle_id}"'], capture_output=True)
        deadline = time.monotonic() + wait_s
        while self.pids() and time.monotonic() < deadline:
            time.sleep(0.2)
        left = self.pids()
        for sig in (signal.SIGTERM, signal.SIGKILL):
            for pid in self.pids():
                try:
                    os.kill(pid, sig)
                except ProcessLookupError:
                    pass
            time.sleep(1.0)
        if self.pids():
            raise RuntimeError(f"{self.name} processes would not exit: {self.pids()}")
        return left

    def launch(self) -> None:
        subprocess.run(["open", "-a", str(self.app)], check=True)

    def history_since(self, wall_ms: int) -> Optional[dict]:
        """Voxt keeps its own timing for each dictation; the newest one since wall_ms."""
        if not (self.history_db and self.history_db.exists()):
            return None
        try:
            with sqlite3.connect(f"file:{self.history_db}?mode=ro", uri=True, timeout=2) as db:
                db.row_factory = sqlite3.Row
                row = db.execute("select created_at, status, asr_provider, asr_model, llm_provider, llm_model, "
                                 "audio_ms, asr_ms, llm_ms, sent_ms, total_ms, delivery, result from history "
                                 "where created_at >= ? order by created_at desc limit 1", (wall_ms,)).fetchone()
        except sqlite3.Error as e:
            return {"error": str(e)}
        return dict(row) if row else None


class Sampler(threading.Thread):
    """phys_footprint and CPU time of the product's processes, by role, every 200 ms."""

    def __init__(self, product: Product):
        super().__init__(daemon=True)
        self.product = product
        self.samples: List[Tuple[int, Dict[int, Tuple[str, int, int]]]] = []
        self.lock = threading.Lock()
        self.halt = threading.Event()

    def take(self) -> Dict[int, Tuple[str, int, int]]:
        now = {}
        for pid in all_pids():
            path = pid_path(pid)
            if self.product.owns(path):
                usage = pid_usage(pid)
                if usage:
                    now[pid] = (self.product.role(pid, path), usage[0], usage[1])
        return now

    def run(self) -> None:
        while not self.halt.is_set():
            t = now_ns()
            s = self.take()
            with self.lock:
                self.samples.append((t, s))
            self.halt.wait(max(0.0, SAMPLE_EVERY_S - (now_ns() - t) / 1e9))

    def stop(self) -> None:
        self.halt.set()
        self.join(timeout=5)

    @staticmethod
    def by_role(sample) -> Dict[str, int]:
        totals: Dict[str, int] = {}
        for role, footprint, _ in sample.values():
            totals[role] = totals.get(role, 0) + footprint
        totals["total"] = sum(totals.values())
        return totals

    def window(self, a_ns: int, b_ns: int):
        with self.lock:
            return [(t, s) for t, s in self.samples if a_ns <= t <= b_ns]

    def peak(self, a_ns: int, b_ns: int) -> Dict[str, float]:
        totals = [self.by_role(s) for _, s in self.window(a_ns, b_ns)]
        roles = {r for t in totals for r in t}
        return {r: mib(max(t.get(r, 0) for t in totals)) for r in sorted(roles)} if totals else {}

    def cpu_ms(self, a_ns: int, b_ns: int) -> Dict[str, int]:
        first: Dict[int, int] = {}
        last: Dict[int, Tuple[str, int]] = {}
        for _, s in self.window(a_ns, b_ns):
            for pid, (role, _, cpu) in s.items():
                first.setdefault(pid, cpu)
                last[pid] = (role, cpu)
        totals: Dict[str, float] = {}
        for pid, (role, cpu) in last.items():
            totals[role] = totals.get(role, 0.0) + (cpu - first[pid]) / 1e6
        totals["total"] = sum(totals.values())
        return {r: round(v) for r, v in sorted(totals.items())}


def idle_memory(product: Product, samples: int = 5) -> Dict[str, float]:
    taker = Sampler(product)
    seen = []
    for _ in range(samples):
        seen.append(Sampler.by_role(taker.take()))
        time.sleep(SAMPLE_EVERY_S)
    roles = {r for s in seen for r in s}
    return {r: mib(int(statistics.median(s.get(r, 0) for s in seen))) for r in sorted(roles)}


# ---------------------------------------------------------------- helper


def build_helper() -> None:
    if HELPER.exists() and HELPER.stat().st_mtime >= HELPER_SRC.stat().st_mtime:
        return
    HELPER.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["swiftc", "-O", "-swift-version", "5", "-suppress-warnings", "-o", str(HELPER), str(HELPER_SRC)],
                   check=True)


def helper(*args: str, timeout: float = 120) -> dict:
    try:   # run() kills the helper when it times out
        out = subprocess.run([str(HELPER), *args], capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return {"status": "error", "error": f"helper {args[0]} did not finish in {timeout:.0f} s"}
    try:
        return json.loads(out.stdout.strip().splitlines()[-1])
    except (IndexError, json.JSONDecodeError):
        return {"status": "error", "error": (out.stderr or out.stdout).strip()[-500:]}


class InputDevice:
    """Makes BlackHole the default input for the session and puts the old one back."""

    def __enter__(self):
        r = helper("input", "set", VIRTUAL_INPUT)
        if r.get("status") == "error":
            sys.exit(f"could not switch the default input: {r['error']}")
        self.previous = r["was"]
        for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            signal.signal(sig, self._signal)
        return self

    def _signal(self, signum, _frame):
        raise KeyboardInterrupt(f"signal {signum}")

    def __exit__(self, *exc):
        if self.previous and self.previous != VIRTUAL_INPUT:
            helper("input", "set", self.previous)


# ---------------------------------------------------------------- one dictation


def normalized(text: str, lang: str) -> str:
    text = unicodedata.normalize("NFKC", text).lower()
    keep = "".join(c for c in text if c.isalnum() or c.isspace())
    return "".join(keep.split()) if lang == "zh" else " ".join(keep.split())


def similarity(got: str, want: str, lang: str) -> float:
    return round(difflib.SequenceMatcher(None, normalized(got, lang), normalized(want, lang)).ratio(), 3)


def dictate(product: Product, item: dict, testset_dir: Path, args, timeout_ms: Optional[float] = None) -> dict:
    wall_ms = int(time.time() * 1000)
    timeout_ms = timeout_ms or args.timeout_ms
    # the helper runs for the whole recording, then up to timeout_ms after the stop press
    helper_s = (item["duration_ms"] + args.press_lead_ms + args.stop_after_ms + timeout_ms) / 1000 + 30
    r = helper("dictate", "--wav", str(testset_dir / item["file"]), "--speech-end-ms", str(item["speech_end_ms"]),
               "--key", product.key, "--trigger", product.trigger, "--press-lead-ms", str(args.press_lead_ms),
               "--stop-after-ms", str(args.stop_after_ms), "--settle-ms", str(args.settle_ms),
               "--timeout-ms", str(timeout_ms), timeout=max(120, helper_s))
    status = r.get("status", "error")
    text = r.get("text", "")
    sim = similarity(text, item["text"], item["lang"]) if text else 0.0
    if status == "ok" and sim < args.min_similarity:
        status = "wrong_text"
    row = {"item": item["id"], "lang": item["lang"], "tier": item["tier"], "status": status,
           "stop_to_text_ms": r.get("final_text_after_stop_ms"),
           "speech_end_to_text_ms": r.get("final_text_after_speech_end_ms"),
           "speech_end_to_first_text_ms": r.get("first_text_after_speech_end_ms"),
           "text": text, "similarity": sim, "change_count": r.get("change_count"),
           "t_press_ns": r.get("t_press_ns"), "t_stop_ns": r.get("t_stop_ns"),
           "t_final_text_ns": r.get("t_final_text_ns"),
           "front": [r.get("front_at_press"), r.get("front_at_stop"), r.get("front_at_end")],
           "change_times_after_stop_ms": [round(t) for t in r.get("change_times_after_stop_ms") or []],
           "leftover": r.get("leftover", "")}
    if status != "ok":
        row["changes"] = (r.get("changes") or [])[:10]
    if status == "error":
        row["error"] = r.get("error")
    if product.history_db:
        time.sleep(0.3)
        row["app_record"] = product.history_since(wall_ms)
    return row


# ---------------------------------------------------------------- states


def run_warm(product: Product, items: List[dict], testset_dir: Path, args, out: Path, sampler: Sampler) -> List[dict]:
    if not product.running():
        product.launch()
        time.sleep(5)
    open_textedit()
    rows = []
    shortest = min(items, key=lambda i: i["duration_ms"])
    for w in range(args.warmup):
        r = dictate(product, shortest, testset_dir, args)
        print(f"warm-up {w + 1}: {r['status']} {r['stop_to_text_ms']}")
        time.sleep(args.gap_s)
    rng = random.Random(args.seed)
    n = 0
    for rep in range(1, args.reps + 1):
        order = items[:]
        rng.shuffle(order)
        for item in order:
            n += 1
            a = now_ns()
            row = dictate(product, item, testset_dir, args)
            b = now_ns()
            row.update(run=n, rep=rep, state="warm", memory_peak_mib=sampler.peak(a, b), cpu_ms=sampler.cpu_ms(a, b))
            if product.name == "openvoice":
                row["host"] = product.host_impl()
            save(out, row)
            rows.append(row)
            print(f"{n:4} {item['id']:12} {row['status']:10} stop→text {fmt(row['stop_to_text_ms'])}"
                  f"  sim {row['similarity']:.2f}  {row['text'][:50]}")
            if len(rows) >= 3 and all(r["status"] == "error" for r in rows[-3:]):
                print(f"stopping: three errors in a row ({row.get('error')})")
                return rows
            if row["status"] == "error":
                print(f"     error: {row.get('error')}; reopening TextEdit")
                open_textedit(restart=True)
            time.sleep(args.gap_s)
    return rows


class ReadyWatcher(threading.Thread):
    """From launch, asks each of the app's servers every 50 ms whether it answers; keeps the first time each did."""

    def __init__(self, urls: Dict[str, str], t0_ns: int, timeout_s: float):
        super().__init__(daemon=True)
        self.urls, self.t0, self.deadline = urls, t0_ns, time.monotonic() + timeout_s
        self.ready_ms: Dict[str, Optional[int]] = {name: None for name in urls}

    def run(self):
        import urllib.request
        while time.monotonic() < self.deadline and any(v is None for v in self.ready_ms.values()):
            for name, url in self.urls.items():
                if self.ready_ms[name] is None:
                    try:
                        with urllib.request.urlopen(url, timeout=0.5) as r:
                            if r.status == 200:
                                self.ready_ms[name] = round((now_ns() - self.t0) / 1e6)
                    except Exception:
                        pass
            time.sleep(0.05)


def run_cold(product: Product, items: List[dict], testset_dir: Path, args, out: Path, sampler: Sampler) -> List[dict]:
    item = min((i for i in items if i["lang"] == "en"), key=lambda i: i["duration_ms"])
    rows = []
    for n in range(1, args.runs + 1):
        killed = product.quit()
        time.sleep(args.settle_cold_s)
        open_textedit()
        t_launch = now_ns()
        product.launch()
        watcher = ReadyWatcher(product.ready_urls, t_launch, args.cold_timeout_s) if product.ready_urls else None
        if watcher:
            watcher.start()
        attempts = []
        first_ok = None
        while now_ns() - t_launch < args.cold_timeout_s * 1e9:
            r = dictate(product, item, testset_dir, args, timeout_ms=args.cold_attempt_timeout_ms)
            attempts.append({k: r.get(k) for k in ("status", "stop_to_text_ms", "similarity", "text", "t_press_ns",
                                                   "t_final_text_ns", "error", "front", "changes")})
            if r["status"] == "ok":
                first_ok = r
                break
            # A refused start leaves the stop tap to start a session instead: Esc ends any such
            # session, so the next attempt's first tap starts one again rather than stopping it.
            helper("key", "escape", timeout=10)
            time.sleep(1.0)
        end = now_ns()
        status = "ok" if first_ok else "timeout"
        row = {"run": n, "state": "process-cold", "item": item["id"], "status": status,
               "launch_to_text_ms": round((first_ok["t_final_text_ns"] - t_launch) / 1e6) if first_ok else None,
               "launch_to_ok_press_ms": round((first_ok["t_press_ns"] - t_launch) / 1e6) if first_ok else None,
               "stop_to_text_ms": first_ok["stop_to_text_ms"] if first_ok else None,
               "attempts": attempts, "killed_leftovers": killed,
               "server_ready_ms": dict(watcher.ready_ms) if watcher else None,
               "app_record": first_ok.get("app_record") if first_ok else None,
               "memory_peak_mib": sampler.peak(t_launch, end), "cpu_ms": sampler.cpu_ms(t_launch, end)}
        time.sleep(args.idle_wait_s)
        if watcher:   # a server still loading at the first text (the LLM, say) may be ready by now
            row["server_ready_ms"] = dict(watcher.ready_ms)
        row["memory_idle_mib"] = idle_memory(product)
        if product.name == "openvoice":
            row["host"] = product.host_impl()
        save(out, row)
        rows.append(row)
        print(f"{n:3} {status:8} launch→text {fmt(row['launch_to_text_ms'])}  attempts {len(attempts)}"
              f"  idle {row['memory_idle_mib'].get('total')} MiB")
    return rows


def run_first_press(product: Product, items: List[dict], testset_dir: Path, args, out: Path, sampler: Sampler) -> List[dict]:
    """Process-cold, one press per launch at a set delay after launch: the shortest delay whose press
    always gives the text is when the app first takes a dictation, measured with the hotkey itself."""
    item = min((i for i in items if i["lang"] == "en"), key=lambda i: i["duration_ms"])
    delays = [float(d) for d in args.press_at_ms.split(",") if d.strip()]
    rows = []
    for rep in range(1, args.runs + 1):
        for delay in delays:
            product.quit()
            time.sleep(args.settle_cold_s)
            open_textedit()
            t_launch = now_ns()
            product.launch()
            watcher = ReadyWatcher(product.ready_urls, t_launch, args.cold_timeout_s) if product.ready_urls else None
            if watcher:
                watcher.start()
            time.sleep(max(0.0, delay / 1000 - (now_ns() - t_launch) / 1e9))
            r = dictate(product, item, testset_dir, args, timeout_ms=args.cold_attempt_timeout_ms)
            if r["status"] != "ok":
                helper("key", "escape", timeout=10)
            row = {"rep": rep, "state": "first-press", "item": item["id"], "press_at_ms": delay,
                   "actual_press_ms": round((r["t_press_ns"] - t_launch) / 1e6) if r.get("t_press_ns") else None,
                   "status": r["status"], "stop_to_text_ms": r["stop_to_text_ms"], "text": r["text"],
                   "similarity": r["similarity"],
                   "server_ready_ms": dict(watcher.ready_ms) if watcher else None}
            if product.name == "openvoice":
                row["host"] = product.host_impl()
            save(out, row)
            rows.append(row)
            print(f"rep {rep}  press at {delay:6.0f} ms (actual {row['actual_press_ms']})  {r['status']}", flush=True)
    return rows


TEXTEDIT_PID: Optional[int] = None


def open_textedit(restart: bool = False) -> None:
    """Opens the target document. restart: first ends the TextEdit this script opened, which can stop
    answering (no window, Apple events time out) after a dictation goes wrong."""
    global TEXTEDIT_PID
    TEXT_FILE.parent.mkdir(parents=True, exist_ok=True)
    for attempt in range(2):
        if (restart or attempt) and TEXTEDIT_PID:
            try:
                os.kill(TEXTEDIT_PID, signal.SIGKILL)
            except ProcessLookupError:
                pass
            time.sleep(2)
        r = helper("textedit", str(TEXT_FILE), timeout=30)
        if r.get("status") != "error":
            TEXTEDIT_PID = r.get("textedit_pid")
            return
        # the TextEdit that hung may be a newer one than the pid on record
        TEXTEDIT_PID = next((p for p in all_pids() if pid_path(p).endswith("TextEdit.app/Contents/MacOS/TextEdit")), None)
    sys.exit(f"TextEdit: {r['error']}")


# ---------------------------------------------------------------- output


def fmt(v) -> str:
    return "—" if v is None else f"{v:7.0f} ms"


def save(out: Path, row: dict) -> None:
    with open(out / "runs.jsonl", "a") as f:
        f.write(json.dumps(row, ensure_ascii=False) + "\n")


def describe_values(values: List[float]) -> dict:
    if not values:
        return {"n": 0}
    s = sorted(values)
    return {"n": len(s), "median": round(statistics.median(s)), "p90": round(s[min(len(s) - 1, int(0.9 * len(s)))]),
            "min": round(s[0]), "max": round(s[-1])}


def summarize(rows: List[dict], state: str) -> dict:
    if state == "first-press":
        by: Dict[float, List[dict]] = {}
        for r in rows:
            by.setdefault(r["press_at_ms"], []).append(r)
        table = {f"{d:.0f}": {"runs": len(g), "ok": sum(r["status"] == "ok" for r in g)} for d, g in sorted(by.items())}
        always = [d for d, g in sorted(by.items()) if all(r["status"] == "ok" for r in g)
                  and all(all(x["status"] == "ok" for x in by[e]) for e in by if e >= d)]
        return {"by_press_at_ms": table, "first_always_ok_ms": always[0] if always else None}
    if state == "process-cold":
        ok = [r for r in rows if r["status"] == "ok"]
        return {"runs": len(rows), "ok": len(ok),
                "launch_to_text_ms": describe_values([r["launch_to_text_ms"] for r in ok]),
                "memory_idle_mib_total": describe_values([r["memory_idle_mib"].get("total", 0) for r in rows])}
    groups: Dict[str, List[dict]] = {"all": rows}
    for r in rows:
        groups.setdefault(r["lang"], []).append(r)
        groups.setdefault(f"{r['lang']}-{r['tier']}", []).append(r)
    out = {}
    for name, g in sorted(groups.items()):
        ok = [r for r in g if r["status"] == "ok"]
        out[name] = {"runs": len(g), "ok": len(ok),
                     "statuses": {s: sum(r["status"] == s for r in g) for s in sorted({r["status"] for r in g})},
                     "stop_to_text_ms": describe_values([r["stop_to_text_ms"] for r in ok]),
                     "speech_end_to_text_ms": describe_values([r["speech_end_to_text_ms"] for r in ok])}
    return out


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def machine() -> dict:
    def sysctl(name):
        return subprocess.run(["sysctl", "-n", name], capture_output=True, text=True).stdout.strip()
    return {"model": sysctl("hw.model"), "chip": sysctl("machdep.cpu.brand_string"),
            "ram_gib": int(sysctl("hw.memsize") or 0) // 2**30, "cpus": int(sysctl("hw.ncpu") or 0),
            "os": platform.mac_ver()[0],
            "os_build": subprocess.run(["sw_vers", "-buildVersion"], capture_output=True, text=True).stdout.strip()}


# ---------------------------------------------------------------- main


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    p.add_argument("--product", choices=sorted(PRODUCTS), required=True)
    p.add_argument("--app", help="the app bundle, if not in /Applications")
    p.add_argument("--key", help="shortcut, e.g. rightoption or control+option+space")
    p.add_argument("--trigger", choices=["tap", "hold"], help="press to start and again to stop, or hold")
    p.add_argument("--state", choices=["warm", "process-cold"], default="warm",
                   help="--press-at-ms makes it a first-press sweep (process-cold)")
    p.add_argument("--testset", type=Path, default=DEFAULT_TESTSET)
    p.add_argument("--items", default="", help="comma-separated ids or prefixes, e.g. en-short,zh-medium-1")
    p.add_argument("--reps", type=int, default=5, help="warm: times each recording is dictated")
    p.add_argument("--runs", type=int, default=10, help="process-cold: launches")
    p.add_argument("--warmup", type=int, default=2)
    p.add_argument("--seed", type=int, default=20261218)
    p.add_argument("--press-lead-ms", type=float, default=500, help="shortcut press to the recording's first sample")
    p.add_argument("--stop-after-ms", type=float, default=0, help="end of the recording to the stop press")
    p.add_argument("--settle-ms", type=float, default=2000, help="text unchanged this long counts as final")
    p.add_argument("--timeout-ms", type=float, default=30000)
    p.add_argument("--gap-s", type=float, default=1.0, help="pause between dictations")
    p.add_argument("--min-similarity", type=float, default=0.5, help="below this the text counts as wrong")
    p.add_argument("--cold-timeout-s", type=float, default=180)
    p.add_argument("--cold-attempt-timeout-ms", type=float, default=8000)
    p.add_argument("--settle-cold-s", type=float, default=3)
    p.add_argument("--idle-wait-s", type=float, default=10)
    p.add_argument("--press-at-ms", default="", help="process-cold: comma-separated delays after launch; each launch"
                   " presses once at one of them (--runs launches per delay) instead of retrying until text")
    p.add_argument("--out", type=Path, required=True)
    args = p.parse_args()
    if args.press_at_ms:
        args.state = "first-press"
    for name in ("timeout_ms", "cold_attempt_timeout_ms"):
        if getattr(args, name) < args.settle_ms + 500:   # text must also stay unchanged for --settle-ms
            p.error(f"--{name.replace('_', '-')} must be at least --settle-ms + 500")

    build_helper()
    product = Product(args.product, args.app, args.key, args.trigger)
    manifest = json.loads(args.testset.read_text())
    items = manifest["items"]
    if args.items:
        wanted = [w.strip() for w in args.items.split(",") if w.strip()]
        items = [i for i in items if any(i["id"] == w or i["id"].startswith(w + "-") or i["id"].startswith(w)
                                         for w in wanted)]
    if not items:
        sys.exit("no recordings match --items")
    if args.state == "warm" and not product.running():
        product.launch()
        time.sleep(5)
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "run.json").write_text(json.dumps({
        "started": datetime.now(timezone.utc).isoformat(timespec="seconds"), "machine": machine(),
        "product": product.describe(), "state": args.state,
        "testset": {"name": manifest.get("name"), "manifest_sha256": sha256(args.testset), "items": [i["id"] for i in items]},
        "options": {k: (str(v) if isinstance(v, Path) else v) for k, v in vars(args).items()},
    }, indent=1, ensure_ascii=False))

    sampler = Sampler(product)
    sampler.start()
    rows: List[dict] = []
    try:
        with InputDevice():
            run = {"process-cold": run_cold, "first-press": run_first_press}.get(args.state, run_warm)
            rows = run(product, items, args.testset.parent, args, args.out, sampler)
    except KeyboardInterrupt:
        print("interrupted; the default input is restored")
    finally:
        sampler.stop()
    runs_file = args.out / "runs.jsonl"
    all_rows = [json.loads(l) for l in open(runs_file)] if runs_file.exists() else []
    summary = summarize(all_rows, args.state) if all_rows else {}
    (args.out / "summary.json").write_text(json.dumps(summary, indent=1))
    print(json.dumps(summary.get("all", summary), indent=1))


if __name__ == "__main__":
    main()
