"""Durable reminder storage and Windows Task Scheduler integration.

Every reminder owns one scheduled task with a one-time trigger at its next due
time and a sign-in trigger for catching up. A repeating reminder keeps its task:
after each delivery the helper moves the one-time trigger to the next
occurrence, so the repeat rule in this database is the only schedule.
"""

import base64
from contextlib import contextmanager
import ctypes
from ctypes import wintypes
from datetime import datetime
import hashlib
import html
import json
import os
from pathlib import Path
import re
import shutil
import sqlite3
import subprocess
import sys
import time
import uuid

from recurrence import Rule


ROOT = Path(__file__).resolve().parent
DATABASE = ROOT / "reminders.sqlite3"
TASK_PREFIX = "Tabame-Reminder-" + hashlib.sha256(str(ROOT).casefold().encode()).hexdigest()[:12] + "-"
ACTIVE = ("active", "scheduling")
# Columns added after version 1.0; older databases gain them on first use.
UPGRADES = (
    ("repeat", "TEXT NOT NULL DEFAULT ''"),
    ("fired", "INTEGER NOT NULL DEFAULT 0"),
    ("last_fired", "REAL"),
)
UI_TIMEOUT = 60  # The first PowerShell run after an update can spend a while preparing modules.
BACKGROUND_TIMEOUT = 120
EARLY_GRACE = 2  # Seconds a run may start before the stored due time and still deliver.
CATCH_UP_GAP = 15  # A repeat is never re-armed for an occurrence this close; it would race the running task.

TASK_SCRIPT = """
$user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$action = New-ScheduledTaskAction -Execute $d.python -Argument $d.arguments -WorkingDirectory $d.root
$at = [DateTimeOffset]::Parse($d.at, [Globalization.CultureInfo]::InvariantCulture).LocalDateTime
$triggers = @((New-ScheduledTaskTrigger -Once -At $at), (New-ScheduledTaskTrigger -AtLogOn -User $user))
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero)
Register-ScheduledTask -TaskName $d.name -Action $action -Trigger $triggers -Principal $principal -Settings $settings -Description 'Tabame reminder' -Force | Out-Null
if ($d.startIfDue -and $at -le (Get-Date)) { Start-ScheduledTask -TaskName $d.name }
"""


@contextmanager
def connect():
    db = sqlite3.connect(DATABASE, timeout=40)
    db.row_factory = sqlite3.Row
    try:
        db.execute("""CREATE TABLE IF NOT EXISTS reminders (
            id TEXT PRIMARY KEY, message TEXT NOT NULL, due REAL NOT NULL,
            created REAL NOT NULL, status TEXT NOT NULL, exe TEXT NOT NULL,
            finished REAL, error TEXT NOT NULL DEFAULT ''
        )""")
        db.execute("CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)")
        columns = {row[1] for row in db.execute("PRAGMA table_info(reminders)")}
        for name, declaration in UPGRADES:
            if name not in columns:
                try:
                    db.execute(f"ALTER TABLE reminders ADD COLUMN {name} {declaration}")
                except sqlite3.OperationalError as error:
                    if "duplicate column" not in str(error).lower():  # Another process upgraded first.
                        raise
        with db:
            yield db
    finally:
        db.close()


def require_windows():
    if os.name != "nt":
        # //TODO: Implement multiplatform
        raise RuntimeError("Scheduling is available on Windows. Linux and macOS are not implemented yet.")


def plain_error(text):
    """Readable text from PowerShell output, which may be CLIXML-encoded."""
    text = (text or "").strip()
    if text.startswith("#< CLIXML"):
        lines = re.findall(r'<S S="Error">(.*?)</S>', text, re.DOTALL)
        text = html.unescape("".join(lines).replace("_x000D__x000A_", "\n"))
    return "\n".join(line.rstrip() for line in text.splitlines() if line.strip()).strip()


def powershell(script, data, timeout=UI_TIMEOUT):
    require_windows()
    # User text and paths travel as JSON on stdin, never as PowerShell source.
    source = ("$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'\n"
              "try {\n$d = [Console]::In.ReadToEnd() | ConvertFrom-Json\n" + script +
              "\n} catch { [Console]::Out.WriteLine($_.Exception.Message); exit 1 }")
    encoded = base64.b64encode(source.encode("utf-16-le")).decode("ascii")
    try:
        result = subprocess.run(
            ["powershell.exe", "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-EncodedCommand", encoded],
            input=json.dumps(data), text=True, encoding="utf-8", errors="replace",
            capture_output=True, creationflags=subprocess.CREATE_NO_WINDOW, timeout=timeout,
        )
    except subprocess.TimeoutExpired:
        raise RuntimeError(f"Windows Task Scheduler did not respond within {timeout} seconds.") from None
    if result.returncode:
        raise RuntimeError(plain_error(result.stdout) or plain_error(result.stderr) or "Windows Task Scheduler failed.")


def tabame_executable():
    require_windows()
    config_path = ROOT / "config.json"
    config = json.loads(config_path.read_text(encoding="utf-8-sig")) if config_path.exists() else {}
    configured = config.get("tabamePath") or os.environ.get("TABAME_EXE")
    if configured:
        path = Path(os.path.expandvars(configured)).expanduser()
        if path.is_file() and path.suffix.lower() == ".exe":
            return str(path.resolve())
        raise RuntimeError("tabamePath in config.json must point to an existing Tabame.exe.")

    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
    kernel.OpenProcess.restype = wintypes.HANDLE
    kernel.QueryFullProcessImageNameW.argtypes = [wintypes.HANDLE, wintypes.DWORD, wintypes.LPWSTR, ctypes.POINTER(wintypes.DWORD)]
    kernel.QueryFullProcessImageNameW.restype = wintypes.BOOL
    kernel.CloseHandle.argtypes = [wintypes.HANDLE]
    kernel.CloseHandle.restype = wintypes.BOOL
    handle = kernel.OpenProcess(0x1000, False, os.getppid())
    if handle:
        try:
            buffer = ctypes.create_unicode_buffer(32768)
            length = wintypes.DWORD(len(buffer))
            if kernel.QueryFullProcessImageNameW(handle, 0, buffer, ctypes.byref(length)):
                parent = Path(buffer.value)
                if parent.name.lower() == "tabame.exe":
                    return str(parent)
        finally:
            kernel.CloseHandle(handle)
    found = shutil.which("tabame.exe")
    if found:
        return found
    raise RuntimeError("Cannot locate Tabame.exe. Copy config.example.json to config.json and set tabamePath.")


def pythonw_executable():
    pythonw = Path(sys.executable).with_name("pythonw.exe")
    if not pythonw.is_file():
        raise RuntimeError("pythonw.exe is required beside python.exe to deliver reminders without a console.")
    return pythonw


def register(reminder_id, due, start_if_due=True, timeout=UI_TIMEOUT):
    """Create or replace the reminder's task so its one-time trigger is `due`."""
    powershell(TASK_SCRIPT, {
        "name": TASK_PREFIX + reminder_id, "python": str(pythonw_executable()), "root": str(ROOT),
        "arguments": subprocess.list2cmdline([str(ROOT / "main.py"), "--fire", reminder_id]),
        "at": datetime.fromtimestamp(due).astimezone().isoformat(), "startIfDue": start_if_due,
    }, timeout)


def unregister(reminder_id, timeout=UI_TIMEOUT):
    powershell("""
$task = Get-ScheduledTask -TaskName $d.name -ErrorAction SilentlyContinue
if ($task) { $task | Unregister-ScheduledTask -Confirm:$false }
""", {"name": TASK_PREFIX + reminder_id}, timeout)


def load_rule(row):
    """The row's repeat rule; unreadable rules behave like one-time reminders."""
    try:
        return Rule.from_json(row["repeat"])
    except (ValueError, KeyError, TypeError):
        return None


def validate(message, due):
    message = message.strip()
    if not message:
        raise ValueError("Add a reminder message.")
    if due <= time.time():
        raise ValueError("That time has passed. Choose a later time.")
    return message


def create(message, due, rule=None):
    """Save and schedule a reminder; returns its id."""
    require_windows()
    message = validate(message, due)
    exe = tabame_executable()
    pythonw_executable()
    reminder_id = uuid.uuid4().hex
    with connect() as db:
        # Persist before registration: even an interrupted UI process cannot
        # leave a registered task without its message. Failed setup is visible.
        db.execute("INSERT INTO reminders (id,message,due,created,status,exe,repeat) VALUES (?,?,?,?,?,?,?)",
                   (reminder_id, message, due, time.time(), "scheduling", exe, rule.to_json() if rule else ""))
    try:
        register(reminder_id, due)
    except Exception as error:
        with connect() as db:
            db.execute("UPDATE reminders SET status='failed',finished=?,error=? WHERE id=? AND status='scheduling'",
                       (time.time(), str(error), reminder_id))
        # Registration can succeed just before a timeout; failed rows never fire.
        try:
            unregister(reminder_id)
        except Exception:
            pass
        raise
    with connect() as db:
        db.execute("UPDATE reminders SET status='active' WHERE id=? AND status='scheduling'", (reminder_id,))
    return reminder_id


def update(reminder_id, message, due, rule=None):
    """Change an active reminder's message, time, or repeat in place."""
    require_windows()
    message = validate(message, due)
    exe = tabame_executable()
    repeat = rule.to_json() if rule else ""
    with connect() as db:
        db.execute("BEGIN IMMEDIATE")
        old = db.execute("SELECT * FROM reminders WHERE id=?", (reminder_id,)).fetchone()
        if not old or old["status"] not in ACTIVE:
            raise ValueError("This reminder already finished. Set a new one instead.")
        db.execute("UPDATE reminders SET message=?,due=?,repeat=?,exe=?,error='' WHERE id=?",
                   (message, due, repeat, exe, reminder_id))
    try:
        register(reminder_id, due)
    except Exception:
        # The old trigger is still registered: keep the row in step with it.
        with connect() as db:
            db.execute("UPDATE reminders SET message=?,due=?,repeat=?,exe=?,error=? WHERE id=? AND due=? AND repeat=?",
                       (old["message"], old["due"], old["repeat"], old["exe"], old["error"], reminder_id, due, repeat))
        raise


def cancel(reminder_id):
    # Serialize with delivery so cancelled reminders cannot launch afterwards.
    with connect() as db:
        db.execute("BEGIN IMMEDIATE")
        db.execute("UPDATE reminders SET status='cancelled',finished=? WHERE id=? AND status IN ('active','scheduling')",
                   (time.time(), reminder_id))
    unregister(reminder_id)


def launch(row):
    # Tabame treats leading '-' as a flag; an invisible prefix keeps arbitrary
    # message text (including '-title') a literal value.
    message = row["message"]
    if message.startswith("-"):
        message = "\u200b" + message
    subprocess.Popen(
        [row["exe"], "-msgbox", "-title", "Reminder", "-message", message, "-speak", message],
        cwd=str(Path(row["exe"]).parent), stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        creationflags=subprocess.DETACHED_PROCESS | subprocess.CREATE_NEW_PROCESS_GROUP,
        close_fds=True,
    )


def fire(reminder_id):
    """Run by the scheduled task: deliver if due, then re-arm a repeat or remove the task."""
    require_windows()
    outcome, due = deliver(reminder_id)
    if outcome == "wait":
        return
    if outcome == "repeat":
        arm(reminder_id, due)
        return
    try:
        unregister(reminder_id, BACKGROUND_TIMEOUT)
    except Exception:
        # A leftover task is harmless: terminal rows are never delivered twice.
        pass


def deliver(reminder_id):
    """Deliver under the database lock. Returns ('wait'|'repeat'|'done', due to arm)."""
    with connect() as db:
        db.execute("BEGIN IMMEDIATE")
        row = db.execute("SELECT * FROM reminders WHERE id=?", (reminder_id,)).fetchone()
        if not row or row["status"] not in ACTIVE:
            return "done", None
        rule = load_rule(row)
        if row["due"] > time.time() + EARLY_GRACE:
            # A sign-in before the due time must not deliver early. It does
            # retry arming a repeat whose last scheduling attempt failed.
            return ("repeat" if rule and row["error"] else "wait"), row["due"]
        now = time.time()
        try:
            launch(row)
        except Exception as error:
            db.execute("UPDATE reminders SET status='failed',finished=?,error=? WHERE id=?", (now, str(error), reminder_id))
            return "done", None
        next_due = rule.next_after(max(now + CATCH_UP_GAP, row["due"])) if rule else None
        if next_due is None:
            db.execute("UPDATE reminders SET status='delivered',finished=?,fired=fired+1,last_fired=?,error='' WHERE id=?",
                       (now, now, reminder_id))
            return "done", None
        # Missed occurrences (sleep, shutdown) are skipped: one late delivery, then the next future one.
        db.execute("UPDATE reminders SET status='active',due=?,fired=fired+1,last_fired=?,error='' WHERE id=?",
                   (next_due, now, reminder_id))
        return "repeat", next_due


def arm(reminder_id, due):
    """Move the running task's trigger to `due`, then reconcile with edits or cancels made meanwhile."""
    failure = None
    for attempt in range(3):
        try:
            # Never start immediately: this task is running, so a new run would be ignored.
            register(reminder_id, due, start_if_due=False, timeout=BACKGROUND_TIMEOUT)
            failure = None
            break
        except Exception as error:
            failure = error
            time.sleep(5 * (attempt + 1))
    with connect() as db:
        db.execute("BEGIN IMMEDIATE")
        row = db.execute("SELECT status, due, repeat FROM reminders WHERE id=?", (reminder_id,)).fetchone()
        if row and row["status"] in ACTIVE and row["due"] == due:
            error = f"The next reminder could not be scheduled: {failure}" if failure else ""
            db.execute("UPDATE reminders SET error=? WHERE id=?", (error, reminder_id))
            return
    try:
        if row and row["status"] in ACTIVE:
            # Edited while arming: this registration may have replaced the edit's trigger.
            register(reminder_id, row["due"], timeout=BACKGROUND_TIMEOUT)
        else:
            unregister(reminder_id, BACKGROUND_TIMEOUT)  # Cancelled while arming.
    except Exception:
        pass


def retry(reminder_id):
    """Arm an active reminder whose last scheduling attempt failed (from the launcher)."""
    with connect() as db:
        row = db.execute("SELECT * FROM reminders WHERE id=?", (reminder_id,)).fetchone()
    if not row or row["status"] not in ACTIVE:
        raise ValueError("This reminder already finished.")
    register(reminder_id, row["due"])
    with connect() as db:
        db.execute("UPDATE reminders SET error='' WHERE id=? AND due=?", (reminder_id, row["due"]))


def remove_stale_tasks():
    """Delete tasks left behind when removing a finished reminder's task failed.

    Only reminders that finished since the previous clean-up are checked, so
    most launcher sessions start no PowerShell at all. The hour of slack covers
    a task that a slow re-arm re-created after its reminder was cancelled.
    """
    started = time.time()
    with connect() as db:
        marker = db.execute("SELECT value FROM meta WHERE key='tasks_cleaned'").fetchone()
        since = float(marker["value"]) - 3600 if marker else 0.0
        names = [TASK_PREFIX + row["id"] for row in db.execute(
            "SELECT id FROM reminders WHERE status NOT IN ('active','scheduling') AND COALESCE(finished,created) >= ?",
            (since,))]
    if names:
        powershell("""
$names = @($d.names)
Get-ScheduledTask -TaskName ($d.prefix + '*') -ErrorAction SilentlyContinue |
    Where-Object { $names -contains $_.TaskName } | Unregister-ScheduledTask -Confirm:$false
""", {"prefix": TASK_PREFIX, "names": names}, BACKGROUND_TIMEOUT)
    with connect() as db:
        db.execute("INSERT OR REPLACE INTO meta (key,value) VALUES ('tasks_cleaned',?)", (repr(started),))


def get(reminder_id):
    with connect() as db:
        row = db.execute("SELECT * FROM reminders WHERE id=?", (reminder_id,)).fetchone()
        return dict(row) if row else None


def reminders():
    with connect() as db:
        return [dict(row) for row in db.execute("""SELECT * FROM reminders
            ORDER BY CASE WHEN status IN ('active','scheduling') THEN 0 ELSE 1 END,
            CASE WHEN status IN ('active','scheduling') THEN due END ASC,
            COALESCE(finished,created) DESC""")]
