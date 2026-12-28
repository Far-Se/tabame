"""Launcher pages: reminder list with quick text entry, the reminder form, and reminder details."""

from datetime import datetime, timedelta
import json
import math
import os
import queue
import re
import sys
import threading
import time

import scheduler
from recurrence import WORKWEEK, Rule
from time_parser import parse


EXAMPLES = [
    "8pm go to gym", "8:30pm water the flowers", "20:30 stretch",
    "8h5m pick up the kids", "tomorrow 10AM schedule the meeting", "2 Nov 12:40 anniversary",
    "every day 9am take vitamins", "every weekday 9:30 standup", "every 45m stand up and stretch",
]
HOME = ("home",)
NEW_REMINDER = {"id": "new", "title": "New reminder", "icon": "add", "shortcut": "ctrl+n"}
DAY_KEYS = ("mon", "tue", "wed", "thu", "fri", "sat", "sun")
REPEATS = (("never", "Never"), ("daily", "Daily"), ("weekdays", "Weekdays"), ("weekly", "Weekly"),
           ("monthly", "Monthly"), ("yearly", "Yearly"), ("custom", "Custom"))
UNITS = (("minutes", "minutely"), ("hours", "hourly"), ("days", "daily"),
         ("weeks", "weekly"), ("months", "monthly"), ("years", "yearly"))
STATUS_COLORS = {"active": "#4FB477", "scheduling": "#D29922", "delivered": "#63A0EA",
                 "cancelled": "#8B949E", "failed": "#E5534B"}
# Queries that try to say when (rather than what) are not used as a form's message.
TIME_LIKE = re.compile(r"(\d|tomorrow\b|every\b|daily\b|weekly\b|monthly\b|yearly\b|hourly\b)", re.IGNORECASE)


def send(frame):
    print(json.dumps(frame, ensure_ascii=True), flush=True)


def command(name, **fields):
    send({"type": "command", "command": name, **fields})


def when(timestamp):
    return datetime.fromtimestamp(timestamp).astimezone().strftime("%a, %d %b %Y · %H:%M:%S %Z")


def short_when(timestamp):
    """Today · 20:00, Tomorrow · 09:30, or Mon 4 Jan · 09:30 (with the year when it differs)."""
    moment, today = datetime.fromtimestamp(timestamp), datetime.now().date()
    if moment.date() == today:
        day = "Today"
    elif moment.date() == today + timedelta(days=1):
        day = "Tomorrow"
    else:
        day = f"{moment:%a} {moment.day} {moment:%b}" + (f" {moment.year}" if moment.year != today.year else "")
    return f"{day} · {moment:%H:%M}"


def countdown(timestamp, seconds=True):
    remaining = int(timestamp - time.time())
    if remaining <= 0:
        return "Due now"
    if not seconds:
        remaining = math.ceil(remaining / 60) * 60
    days, remaining = divmod(remaining, 86400)
    hours, remaining = divmod(remaining, 3600)
    minutes, remaining = divmod(remaining, 60)
    parts = ((days, "d"), (hours, "h"), (minutes, "m"), (remaining if seconds else 0, "s"))
    return "In " + " ".join(f"{value}{unit}" for value, unit in parts if value)


class FormError(ValueError):
    """A problem with one form field."""

    def __init__(self, field, message):
        super().__init__(message)
        self.field = field


def default_start(now=None):
    """The next full hour: a sensible starting point for a new reminder."""
    return ((now or datetime.now()) + timedelta(hours=1)).replace(minute=0, second=0, microsecond=0)


def form_values(message="", start=None, rule=None):
    """Form field values for a reminder at local `start`, repeating by `rule` (which carries its own start)."""
    start = rule.start if rule else (start or default_start())
    values = {"message": message, "date": f"{start:%Y-%m-%d}", "time": f"{start:%H:%M}", "repeat": "never",
              "weekdays": [DAY_KEYS[start.weekday()]], "every": 2, "unit": "hours"}
    if rule:
        unit = next(name for name, freq in UNITS if freq == rule.freq)
        weekly = rule.freq == "weekly" and rule.interval == 1
        if weekly and rule.weekdays == WORKWEEK:
            values["repeat"] = "weekdays"
        elif weekly:
            values.update(repeat="weekly", weekdays=[DAY_KEYS[day] for day in rule.weekdays])
        elif rule.interval == 1 and rule.freq in ("daily", "monthly", "yearly"):
            values["repeat"] = rule.freq
        else:
            values.update(repeat="custom", every=rule.interval, unit=unit)
    return values


def values_from_preview(preview):
    """Prefill the form from a typed reminder; durations round up to the next whole minute."""
    start = None if preview.repeat else datetime.fromtimestamp(math.ceil(preview.due / 60) * 60)
    return form_values(preview.message, start, preview.repeat)


def plan(values, now=None):
    """The (due timestamp, repeat rule or None) the form describes. Raises FormError."""
    now = now or datetime.now()
    try:
        day = datetime.strptime(str(values.get("date") or ""), "%Y-%m-%d")
    except ValueError:
        raise FormError("date", "Choose a date.") from None
    try:
        clock = datetime.strptime(str(values.get("time") or ""), "%H:%M")
    except ValueError:
        raise FormError("time", "Choose a time.") from None
    start = day.replace(hour=clock.hour, minute=clock.minute)
    repeat = values.get("repeat") or "never"
    if repeat == "never":
        due = start.timestamp()
        if datetime.fromtimestamp(due) != start:
            raise FormError("time", "Daylight saving time skips that time. Choose another.")
        if due <= now.timestamp():
            if start.date() < now.date():
                raise FormError("date", "That day has passed. Pick today or a later day.")
            raise FormError("time", "That time has passed. Pick a later time or another day.")
        return due, None
    rule = rule_for(repeat, values, start)
    due = rule.next_after(now.timestamp())
    if due is None:
        raise FormError("date", "This repeat has no future dates.")
    return due, rule


def rule_for(repeat, values, start):
    if repeat == "daily":
        return Rule("daily", start)
    if repeat == "weekdays":
        return Rule("weekly", start, 1, WORKWEEK)
    if repeat == "weekly":
        days = tuple(DAY_KEYS.index(key) for key in values.get("weekdays") or () if key in DAY_KEYS)
        if not days:
            raise FormError("weekdays", "Pick at least one day.")
        return Rule("weekly", start, 1, days)
    if repeat in ("monthly", "yearly"):
        return Rule(repeat, start)
    if repeat == "custom":
        every = values.get("every")
        if isinstance(every, float) and every.is_integer():
            every = int(every)
        if isinstance(every, bool) or not isinstance(every, int) or every < 1:
            raise FormError("every", "Enter a whole number, 1 or more.")
        freq = dict(UNITS).get(values.get("unit"))
        if not freq:
            raise FormError("unit", "Choose minutes, hours, days, weeks, months, or years.")
        try:
            return Rule(freq, start, every)
        except ValueError as error:
            raise FormError("every", str(error)) from None
    raise FormError("repeat", "Choose how often it repeats.")


def summarize(due, rule):
    """What the form will schedule, for the description under the schedule fields."""
    first = f"{short_when(due)} ({countdown(due, seconds=False).lower()})"
    if not rule:
        return f"Reminds you once: {first}."
    then = ", ".join(short_when(stamp) for stamp in rule.upcoming(due, 2))
    note = rule.note()
    return f"{rule.describe()}. Next: {first}" + (f", then {then}" if then else "") + "." + (f" {note}" if note else "")


def page_id(route):
    return "reminders:" + ":".join(route)


class Plugin:
    def __init__(self):
        self.query = ""
        self.preview = None
        self.problem = ""
        self.rev = 0
        self.stack = [HOME]
        self.form = None  # {"id": reminder id or None, "values": {...}}
        self.select_id = None
        self.visible_ids = set()

    @property
    def route(self):
        return self.stack[-1]

    # Navigation -----------------------------------------------------------

    def go(self, route):
        self.stack.append(route)
        command("setQuery", text="")
        self.render()

    def go_back(self, target=None):
        ids = [page_id(route) for route in self.stack]
        if target in ids:
            del self.stack[ids.index(target) + 1:]
        elif len(self.stack) > 1:
            self.stack.pop()
        if self.route[0] not in ("new", "edit"):
            self.form = None
        self.render()

    def open_form(self, values, reminder_id=None):
        self.form = {"id": reminder_id, "values": values}
        self.go(("edit", reminder_id) if reminder_id else ("new",))

    def new_form_values(self):
        """A new form, prefilled from whatever is typed in the search field."""
        if self.query and self.preview:
            return values_from_preview(self.preview)
        if self.query and not TIME_LIKE.match(self.query):
            return form_values(self.query)
        return form_values()

    def title(self, route):
        if route[0] == "item":
            row = scheduler.get(route[1])
            message = row["message"] if row else "Reminder"
            return message if len(message) <= 40 else message[:39].rstrip() + "…"
        return {"home": "Reminders", "new": "New reminder", "edit": "Edit reminder"}[route[0]]

    def page(self, title, history="push"):
        page = {"id": page_id(self.route), "title": title, "history": history}
        if len(self.stack) > 1:
            page["breadcrumbs"] = [{"id": page_id(route), "label": self.title(route)} for route in self.stack[:-1]]
        return page

    # Pages ----------------------------------------------------------------

    def render(self, rev=0):
        kind = self.route[0]
        if kind in ("new", "edit") and self.form:
            self.render_form(rev)
        elif kind == "item" and scheduler.get(self.route[1]):
            self.render_item(rev)
        else:
            self.stack, self.form = [HOME], None
            self.render_home(rev)

    def ticking(self):
        """Pages whose countdowns refresh every second."""
        return self.route[0] == "item" or (self.route == HOME and (not self.query or self.preview))

    def render_home(self, rev=0):
        frame = {
            "type": "render", "rev": rev, "view": "list", "page": self.page("Reminders", "replace"),
            "placeholder": "8pm go wash clothes · Enter to set reminder",
            "actions": [{"id": "refresh", "title": "Refresh", "icon": "refresh"}],
            "floatingAction": NEW_REMINDER,
        }
        if self.query:
            frame["items"] = self.preview_items()
        else:
            rows = scheduler.reminders()
            frame["items"] = [self.row_item(row) for row in rows] or [
                {"id": "hint", "title": "Set your first reminder", "icon": "bell", "lines": 2,
                 "subtitle": "Type reminder <time> <message> and press Enter, or press Ctrl+N to fill in a form. "
                             "Choose an example below to start."},
                *self.examples()]
        if self.select_id:
            frame["selectId"], self.select_id = self.select_id, None
        self.visible_ids = {item["id"] for item in frame["items"]}
        send(frame)

    def preview_items(self):
        if not self.preview:
            return [{"id": "hint", "title": self.problem, "icon": "clock", "lines": 2,
                     "subtitle": "Keep typing to preview the trigger time, or press Enter to finish it in the form."},
                    *self.examples()]
        rule, due = self.preview.repeat, self.preview.due
        ready = bool(self.preview.message) and due > time.time() and os.name == "nt"
        actions = [{"id": "create", "title": "Set reminder", "icon": "add"}] if ready else []
        return [{
            "id": "create", "title": self.preview.message or "Add a message after the time",
            "subtitle": when(due) + (" · " + rule.describe() if rule else ""), "icon": "sync" if rule else "bell",
            "lines": 2, "accessories": [countdown(due), *([{"text": rule.badge(), "icon": "sync"}] if rule else [])],
            "actions": [*actions, {"id": "customize", "title": "Open in form", "icon": "edit"}],
        }, {
            "id": "hint", "icon": "info",
            "title": "Press Enter to set this reminder" if ready else
            ("Scheduling requires Windows" if os.name != "nt" else "Type a message and a future time"),
            "subtitle": "Clock times use your local timezone. Ctrl+N opens it in the form to change the date or repeat.",
        }]

    def row_item(self, row):
        active = row["status"] in scheduler.ACTIVE
        rule = scheduler.load_rule(row)
        if active:
            subtitle = when(row["due"]) + (" · " + rule.describe() if rule else "")
        elif rule:
            fired = row["fired"] or 0
            subtitle = f"{rule.describe()} · delivered {fired} time{'s' if fired != 1 else ''}"
        else:
            subtitle = when(row["due"])
        if row["error"]:
            subtitle += " · " + row["error"]
        badge = [{"text": rule.badge(), "icon": "sync"}] if rule and active else []
        return {
            "id": row["id"], "title": row["message"], "subtitle": subtitle, "lines": 2,
            "icon": ("sync" if rule else "bell") if active else "clock",
            "section": "Active reminders" if active else "Past reminders",
            "accessories": [countdown(row["due"]) if active else row["status"].capitalize(), *badge],
            "actions": self.actions(row, rule),
        }

    @staticmethod
    def examples():
        return [{"id": f"example:{i}", "title": "reminder " + example, "icon": "sync" if example.startswith("every") else "clock",
                 "section": "Examples"} for i, example in enumerate(EXAMPLES)]

    @staticmethod
    def actions(row, rule):
        active = row["status"] in scheduler.ACTIVE
        actions = [{"id": "edit", "title": "Edit reminder", "icon": "edit", "shortcut": "ctrl+e"} if active else
                   {"id": "again", "title": "Remind me again", "icon": "add"},
                   {"id": "copy", "title": "Copy message", "icon": "copy"}]
        if active and row["error"]:
            actions.append({"id": "retry", "title": "Retry scheduling", "icon": "refresh"})
        if active:
            title = "Stop repeating" if rule else "Cancel reminder"
            actions.append({"id": "cancel", "title": title, "icon": "close", "destructive": True, "confirm": {
                "title": "Stop this repeating reminder?" if rule else "Cancel this reminder?",
                "message": "It will not fire again. It stays in your reminder history.", "confirmLabel": title}})
        return actions

    def render_item(self, rev=0):
        row = scheduler.get(self.route[1])
        rule = scheduler.load_rule(row)
        active = row["status"] in scheduler.ACTIVE
        metadata = [{"label": "Next" if rule and active else "Scheduled for", "text": when(row["due"])}]
        if active:
            metadata.append({"label": "Countdown", "text": countdown(row["due"]), "icon": "timer"})
        if rule:
            note = rule.note()
            metadata.append({"label": "Repeats", "text": rule.describe() + (f". {note}" if note else ""), "icon": "sync"})
            upcoming = rule.upcoming(row["due"], 3) if active else []
            if upcoming:
                metadata.append({"label": "Then", "text": ", ".join(short_when(stamp) for stamp in upcoming)})
            fired = row["fired"] or 0
            last = f" · last {short_when(row['last_fired'])}" if row["last_fired"] else ""
            metadata.append({"label": "Delivered", "text": f"{fired} time{'s' if fired != 1 else ''}{last}" if fired else "Not yet"})
        metadata.append({"label": "Status", "text": row["status"].capitalize(), "color": STATUS_COLORS.get(row["status"], "#8B949E")})
        if row["error"]:
            metadata.append({"label": "Problem" if active else "Error", "text": row["error"], "color": "#E5534B"})
        metadata.append({"label": "Created", "text": when(row["created"])})
        primary = ({"id": "edit", "title": "Edit", "icon": "edit", "shortcut": "ctrl+e"} if active else
                   {"id": "again", "title": "Remind me again", "icon": "add"})
        send({
            "type": "render", "rev": rev, "view": "detail", "page": self.page(self.title(self.route)),
            "canGoBack": True, "detail": {"markdown": row["message"], "metadata": metadata},
            "floatingAction": primary,
            "actions": [{"id": "back", "title": "Back to reminders", "icon": "reply"}, *self.actions(row, rule)],
        })

    def render_form(self, rev=0, errors=None, form_error=None):
        values = self.form["values"]
        repeat = values.get("repeat") or "never"
        errors = dict(errors or {})
        summary = ""
        try:
            summary = summarize(*plan(values))
        except FormError as error:
            errors.setdefault(error.field, str(error))
        summary_field = {"weekly": "weekdays", "custom": "unit"}.get(repeat, "repeat")
        fields = [
            {"id": "message", "type": "text", "label": "Remind me to", "placeholder": "Take the laundry out",
             "required": True, "maxLength": 500, "value": values.get("message", "")},
            {"id": "date", "type": "date", "label": "Starts" if repeat != "never" else "Date",
             "value": values.get("date", ""), "watch": True},
            {"id": "time", "type": "time", "label": "Time", "value": values.get("time", ""), "watch": True},
            {"id": "repeat", "type": "radio", "label": "Repeat", "value": repeat, "watch": True,
             "options": [{"value": value, "label": label} for value, label in REPEATS]},
            {"id": "weekdays", "type": "multiselect", "label": "On", "value": values.get("weekdays", []), "watch": True,
             "options": [{"value": key, "label": key.capitalize()} for key in DAY_KEYS],
             "visibleWhen": {"field": "repeat", "equals": "weekly"}},
            {"id": "every", "type": "number", "label": "Every", "value": values.get("every"), "min": 1, "max": 9999,
             "watch": True, "visibleWhen": {"field": "repeat", "equals": "custom"}},
            {"id": "unit", "type": "radio", "label": "Unit", "value": values.get("unit", "hours"), "watch": True,
             "options": [{"value": name, "label": name.capitalize()} for name, _ in UNITS],
             "visibleWhen": {"field": "repeat", "equals": "custom"}},
        ]
        for field in fields:
            if field["id"] in errors:
                field["error"] = errors[field["id"]]
            if field["id"] == summary_field and summary:
                field["description"] = summary
        editing = self.form["id"] is not None
        form = {"submitLabel": "Save changes" if editing else "Set reminder", "fields": fields}
        if form_error:
            form["error"] = form_error
        send({"type": "render", "rev": rev, "view": "form", "canGoBack": True, "form": form,
              "page": {**self.page("Edit reminder" if editing else "New reminder"), "preserveState": False}})

    # Events ---------------------------------------------------------------

    def handle(self, event):
        kind = event.get("type")
        if kind in ("init", "query"):
            self.rev = event.get("rev", 0)
            self.query = event.get("text", event.get("query", "")).strip()
            self.preview = None
            if self.query:
                try:
                    self.preview = parse(self.query)
                    self.problem = ""
                except (ValueError, OverflowError, OSError) as error:
                    self.problem = str(error)
            if self.query or kind == "init":
                # Typing returns to the list. Clearing the field (setQuery "" when a
                # page opens) must not close that page.
                self.stack, self.form = [HOME], None
            self.render(self.rev)
        elif kind == "back":
            self.go_back(event.get("toPageId"))
        elif kind == "navigate":
            self.go_back(event.get("targetPageId") or page_id(HOME))
        elif kind == "change":
            if self.form and event.get("pageId") in (None, page_id(self.route)):
                self.form["values"].update(event.get("values") or {})
                self.render_form()
        elif kind == "submit":
            if self.form and event.get("pageId") in (None, page_id(self.route)):
                self.submit(event.get("values") or {})
        elif kind == "action":
            self.act(event.get("action", "default"), event.get("id", ""))

    def act(self, action, item_id):
        if action == "refresh":
            self.render()
        elif action == "back":
            self.go_back()
        elif action == "new":
            self.open_form(self.new_form_values())
        elif item_id.startswith("example:") and item_id in self.visible_ids:
            command("setQuery", text=EXAMPLES[int(item_id.split(":")[1])])
        elif item_id == "create" and action == "customize" and self.preview:
            self.open_form(values_from_preview(self.preview))
        elif item_id == "create" and action in ("default", "create") and self.preview:
            if self.preview.message and self.preview.due > time.time():
                self.quick_create()
            else:
                self.open_form(values_from_preview(self.preview))  # Add the missing message there.
        elif item_id == "hint" and action == "default" and self.query and not self.preview:
            self.open_form(self.new_form_values())
        else:
            row_id = item_id or (self.route[1] if self.route[0] == "item" else "")
            row = scheduler.get(row_id) if row_id else None
            if row:
                self.act_on(row, action)

    def act_on(self, row, action):
        rule = scheduler.load_rule(row)
        active = row["status"] in scheduler.ACTIVE
        if action == "copy":
            command("copy", text=row["message"])
        elif action == "edit" and active:
            start = datetime.fromtimestamp(math.ceil(row["due"] / 60) * 60)
            self.open_form(form_values(row["message"], start, rule), row["id"])
        elif action == "again" or (action == "edit" and not active):
            self.open_form(form_values(row["message"], None, rule))
        elif action == "cancel" and active:
            command("background", timeout=60)
            scheduler.cancel(row["id"])
            command("toast", text="Repeating reminder stopped" if rule else "Reminder cancelled")
            self.render()
        elif action == "retry" and active:
            command("background", timeout=60)
            command("toast", text="Scheduling…", style="progress")
            scheduler.retry(row["id"])
            command("toast", text="Reminder scheduled", style="success")
            self.render()
        elif action == "default" and self.route == HOME:
            self.go(("item", row["id"]))
        else:
            self.render()

    def quick_create(self):
        preview = self.preview
        command("background", timeout=60)
        command("toast", text="Setting reminder…", style="progress")
        self.select_id = scheduler.create(preview.message, preview.due, preview.repeat)
        self.preview = None  # Repeated Enter cannot create a duplicate.
        self.query = ""
        command("setQuery", text="")
        command("toast", text=self.saved_text(preview.due, preview.repeat), style="success")
        self.render()

    def submit(self, values):
        self.form["values"].update(values)
        values = self.form["values"]
        if not str(values.get("message") or "").strip():
            self.render_form(errors={"message": "Add what to remind you about."})
            return
        try:
            due, rule = plan(values)
        except FormError as error:
            self.render_form(errors={error.field: str(error)})
            return
        reminder_id = self.form["id"]
        command("background", timeout=60)
        command("toast", text="Saving reminder…", style="progress")
        try:
            if reminder_id:
                scheduler.update(reminder_id, values["message"], due, rule)
            else:
                reminder_id = scheduler.create(values["message"], due, rule)
        except Exception as error:
            print(str(error), file=sys.stderr)
            command("toast", text="Could not save the reminder", style="error")
            self.render_form(form_error=str(error))
            return
        command("toast", text="Reminder updated" if self.form["id"] else self.saved_text(due, rule), style="success")
        self.select_id = reminder_id
        self.go_back()

    @staticmethod
    def saved_text(due, rule):
        return f"Repeating reminder set · next {short_when(due)}" if rule else f"Reminder set · {short_when(due)}"


def remove_stale_tasks():
    try:
        scheduler.remove_stale_tasks()
    except Exception as error:
        print(f"Could not remove finished reminder tasks: {error}", file=sys.stderr)


def main():
    plugin = Plugin()
    events = queue.Queue()

    def read_input():
        for line in sys.stdin:
            try:
                event = json.loads(line)
                if isinstance(event, dict):
                    events.put(event)
            except ValueError as error:
                print(str(error), file=sys.stderr)
        events.put({"type": "close"})

    threading.Thread(target=read_input, daemon=True).start()
    if os.name == "nt":
        threading.Thread(target=remove_stale_tasks, daemon=True).start()
    while True:
        try:
            event = events.get(timeout=1)
        except queue.Empty:
            event = None
        if event and event.get("type") == "close":
            break
        try:
            if event:
                plugin.handle(event)
            elif plugin.ticking():
                # Refresh delivery status/countdown without changing the preview
                # deadline. Echo the last revision so stale ticks get dropped.
                plugin.render(plugin.rev)
        except Exception as error:
            print(str(error), file=sys.stderr)
            command("toast", text=str(error), style="error")


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--fire":
        scheduler.fire(sys.argv[2])
    else:
        main()
