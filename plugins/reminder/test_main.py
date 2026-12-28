"""Tests for repeat rules, the time grammar, the reminder form, and delivery bookkeeping.

Run from this folder: python -m unittest test_main
Nothing here touches Windows Task Scheduler or launches Tabame; those calls are replaced.
"""

from datetime import datetime, timedelta
import io
from pathlib import Path
import sqlite3
import sys
import tempfile
import time
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))

import main  # noqa: E402
import scheduler  # noqa: E402
from recurrence import WEEKEND, WORKWEEK, Rule  # noqa: E402
from time_parser import parse  # noqa: E402

SUNDAY = datetime(2026, 12, 27, 14, 30, 15)


def local(stamp):
    return datetime.fromtimestamp(stamp)


def dst_change():
    """A local midnight-to-midnight day whose UTC offset changes, or None without DST."""
    day = datetime(2027, 1, 1)
    for _ in range(366):
        if day.astimezone().utcoffset() != (day + timedelta(days=1)).astimezone().utcoffset():
            return day
        day += timedelta(days=1)
    return None


class RuleTests(unittest.TestCase):
    def test_daily_keeps_clock_time_and_skips_past(self):
        rule = Rule("daily", datetime(2026, 12, 1, 8, 0))
        self.assertEqual(local(rule.next_after(SUNDAY.timestamp())), datetime(2026, 12, 28, 8, 0))
        self.assertEqual(local(rule.next_after(datetime(2026, 11, 1).timestamp())), datetime(2026, 12, 1, 8, 0))

    def test_interval_days_keep_phase_from_start(self):
        rule = Rule("daily", datetime(2026, 12, 20, 7, 0), 3)
        self.assertEqual([local(t).date().day for t in rule.upcoming(SUNDAY.timestamp(), 3)], [29, 1, 4])

    def test_weekly_days_and_biweekly_phase(self):
        rule = Rule("weekly", datetime(2026, 12, 27, 9, 0), 1, WORKWEEK)
        upcoming = [local(t) for t in rule.upcoming(SUNDAY.timestamp(), 6)]
        self.assertEqual([d.weekday() for d in upcoming], [0, 1, 2, 3, 4, 0])
        biweekly = Rule("weekly", datetime(2026, 12, 28, 9, 0), 2)
        self.assertEqual([local(t).date().isoformat() for t in biweekly.upcoming(SUNDAY.timestamp(), 3)],
                         ["2026-12-28", "2027-01-11", "2027-01-25"])

    def test_monthly_uses_last_day_without_drifting(self):
        rule = Rule("monthly", datetime(2027, 1, 31, 9, 0))
        days = [local(t).date().isoformat() for t in rule.upcoming(SUNDAY.timestamp(), 4)]
        self.assertEqual(days, ["2027-01-31", "2027-02-28", "2027-03-31", "2027-04-30"])
        self.assertIn("last day", rule.note())

    def test_yearly_leap_day(self):
        rule = Rule("yearly", datetime(2028, 2, 29, 10, 0))
        days = [local(t).date().isoformat() for t in rule.upcoming(SUNDAY.timestamp(), 3)]
        self.assertEqual(days, ["2028-02-29", "2029-02-28", "2030-02-28"])

    def test_elapsed_intervals_count_seconds(self):
        rule = Rule("minutely", datetime(2026, 12, 27, 14, 0), 45)
        self.assertEqual(rule.next_after(datetime(2026, 12, 27, 14, 45).timestamp()) - rule.start.timestamp(), 90 * 60)
        self.assertEqual(rule.next_after(rule.start.timestamp() - 1), rule.start.timestamp())

    def test_day_rules_keep_wall_clock_across_dst(self):
        change = dst_change()
        if change is None:
            self.skipTest("The local timezone has no daylight saving time.")
        rule = Rule("daily", change - timedelta(days=2) + timedelta(hours=12))
        times = [local(t).time() for t in rule.upcoming(rule.start.timestamp() - 1, 5)]
        self.assertEqual(set(times), {rule.start.time()})
        hourly = Rule("hourly", change - timedelta(days=1), 24)
        stamps = hourly.upcoming(hourly.start.timestamp() - 1, 4)
        self.assertEqual({b - a for a, b in zip(stamps, stamps[1:])}, {24 * 3600})

    def test_json_round_trip_and_validation(self):
        rule = Rule("weekly", datetime(2026, 12, 28, 18, 0), 1, (4, 0, 2, 0))
        self.assertEqual(rule.weekdays, (0, 2, 4))
        self.assertEqual(Rule.from_json(rule.to_json()), rule)
        folded = Rule("hourly", datetime(2027, 10, 31, 3, 30, fold=1), 2)
        self.assertEqual(Rule.from_json(folded.to_json()).start.fold, 1)
        self.assertIsNone(Rule.from_json(""))
        with self.assertRaises(ValueError):
            Rule("daily", datetime(2026, 1, 1), 0)
        with self.assertRaises(ValueError):
            Rule("yearly", datetime(2026, 1, 1), 100)

    def test_descriptions(self):
        start = datetime(2026, 12, 28, 9, 30)
        self.assertEqual(Rule("weekly", start, 1, WORKWEEK).describe(), "Every weekday at 09:30")
        self.assertEqual(Rule("weekly", start, 1, WEEKEND).badge(), "Weekends")
        self.assertEqual(Rule("weekly", start, 1, (0, 2, 4)).describe(), "Every Mon, Wed, Fri at 09:30")
        self.assertEqual(Rule("weekly", start, 2).describe(), "Every 2 weeks on Monday at 09:30")
        self.assertEqual(Rule("monthly", start).describe(), "Every month on the 28th at 09:30")
        self.assertEqual(Rule("hourly", start, 2).describe(), "Every 2 hours")
        self.assertEqual(Rule("minutely", start, 45).badge(), "Every 45m")


class GrammarTests(unittest.TestCase):
    def test_one_time_grammar_is_unchanged(self):
        self.assertEqual(local(parse("8pm go to gym", SUNDAY).due), datetime(2026, 12, 27, 20, 0))
        self.assertEqual(local(parse("8:30am x", SUNDAY).due), datetime(2026, 12, 28, 8, 30))
        self.assertEqual(parse("8h5m pick kids", SUNDAY).due, SUNDAY.timestamp() + 8 * 3600 + 300)
        self.assertEqual(local(parse("2 Nov 12:40 anniversary", SUNDAY).due), datetime(2027, 11, 2, 12, 40))
        self.assertIsNone(parse("tomorrow 10AM meeting", SUNDAY).repeat)
        with self.assertRaises(ValueError):
            parse("8", SUNDAY)

    def test_repeats(self):
        cases = {
            "every day 9am take vitamins": ("daily", 1, (), datetime(2026, 12, 28, 9, 0), "take vitamins"),
            "daily 8pm x": ("daily", 1, (), datetime(2026, 12, 27, 20, 0), "x"),
            "every weekday 9:30 standup": ("weekly", 1, WORKWEEK, datetime(2026, 12, 28, 9, 30), "standup"),
            "every weekend 10am brunch": ("weekly", 1, WEEKEND, datetime(2027, 1, 2, 10, 0), "brunch"),
            "every mon, wed and fri 6pm gym": ("weekly", 1, (0, 2, 4), datetime(2026, 12, 28, 18, 0), "gym"),
            "every mondays 7am trash": ("weekly", 1, (0,), datetime(2026, 12, 28, 7, 0), "trash"),
            "every 2 weeks 9am sprint": ("weekly", 2, (0,), datetime(2026, 12, 28, 9, 0), "sprint"),
            "monthly 9am pay": ("monthly", 1, (), datetime(2026, 12, 28, 9, 0), "pay"),
            "every year 2 Nov 12:40 anniversary": ("yearly", 1, (), datetime(2027, 11, 2, 12, 40), "anniversary"),
            "every 3 days 7am plants": ("daily", 3, (), datetime(2026, 12, 28, 7, 0), "plants"),
        }
        for text, (freq, interval, weekdays, due, message) in cases.items():
            with self.subTest(text=text):
                preview = parse(text, SUNDAY)
                self.assertEqual((preview.repeat.freq, preview.repeat.interval), (freq, interval))
                if weekdays:
                    self.assertEqual(preview.repeat.weekdays, weekdays)
                self.assertEqual((local(preview.due), preview.message), (due, message))

    def test_elapsed_repeats_start_from_now(self):
        for text, freq, interval, seconds in (("every 45m stretch", "minutely", 45, 2700),
                                              ("every 2 hours drink", "hourly", 2, 7200),
                                              ("every 1h30m look away", "minutely", 90, 5400),
                                              ("hourly move", "hourly", 1, 3600), ("every 1d water", "daily", 1, 86400)):
            with self.subTest(text=text):
                preview = parse(text, SUNDAY)
                self.assertEqual((preview.repeat.freq, preview.repeat.interval), (freq, interval))
                self.assertEqual(preview.due, SUNDAY.timestamp() + seconds)

    def test_repeat_errors(self):
        for text in ("every day", "every day take pills", "every day 2h x", "every 30s x",
                     "every 2 weekdays 9am", "every blah", "every monkey 9am", "every 10001m x"):
            with self.subTest(text=text), self.assertRaises(ValueError):
                parse(text, SUNDAY)


class FormTests(unittest.TestCase):
    def values(self, **changes):
        values = main.form_values("water plants", datetime(2026, 12, 27, 20, 0))
        values.update(changes)
        return values

    def test_once_and_past_times(self):
        due, rule = main.plan(self.values(), SUNDAY)
        self.assertEqual((local(due), rule), (datetime(2026, 12, 27, 20, 0), None))
        for changes, field in (({"time": "09:00"}, "time"), ({"date": "2026-12-26", "time": "23:00"}, "date")):
            with self.subTest(changes=changes), self.assertRaises(main.FormError) as raised:
                main.plan(self.values(**changes), SUNDAY)
            self.assertEqual(raised.exception.field, field)

    def test_repeating_start_in_the_past_picks_next_occurrence(self):
        due, rule = main.plan(self.values(time="09:00", repeat="daily"), SUNDAY)
        self.assertEqual((local(due), rule.freq), (datetime(2026, 12, 28, 9, 0), "daily"))
        due, rule = main.plan(self.values(repeat="weekly", weekdays=["tue", "thu"]), SUNDAY)
        self.assertEqual((local(due), rule.weekdays), (datetime(2026, 12, 29, 20, 0), (1, 3)))
        due, rule = main.plan(self.values(repeat="custom", every=3.0, unit="months"), SUNDAY)
        self.assertEqual((rule.freq, rule.interval), ("monthly", 3))

    def test_field_errors(self):
        for changes, field in (({"repeat": "weekly", "weekdays": []}, "weekdays"),
                               ({"repeat": "custom", "every": None}, "every"),
                               ({"repeat": "custom", "every": 5000, "unit": "days"}, "every"),
                               ({"date": ""}, "date")):
            with self.subTest(changes=changes), self.assertRaises(main.FormError) as raised:
                main.plan(self.values(**changes), SUNDAY)
            self.assertEqual(raised.exception.field, field)

    def test_rules_round_trip_through_the_form(self):
        start = datetime(2026, 12, 28, 9, 30)
        for rule in (Rule("daily", start), Rule("weekly", start, 1, WORKWEEK), Rule("weekly", start, 1, (5, 6)),
                     Rule("monthly", start), Rule("yearly", start), Rule("minutely", start, 45),
                     Rule("weekly", start, 2), Rule("daily", start, 3)):
            with self.subTest(rule=rule.describe()):
                _, planned = main.plan(main.form_values("x", None, rule), SUNDAY)
                self.assertEqual(planned, rule)


class PageFlowTests(unittest.TestCase):
    def setUp(self):
        self.sent = []
        patches = [mock.patch.object(main, "send", self.sent.append),
                   mock.patch.object(scheduler, "reminders", return_value=[]),
                   mock.patch.object(scheduler, "get", return_value=None)]
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)
        self.plugin = main.Plugin()
        self.plugin.handle({"type": "init", "query": ""})

    def frames(self):
        return [frame for frame in self.sent if frame.get("type") == "render"]

    def test_home_offers_the_new_reminder_button(self):
        frame = self.frames()[-1]
        self.assertEqual(frame["floatingAction"]["id"], "new")
        self.assertEqual(frame["page"]["id"], "reminders:home")

    def test_button_opens_form_prefilled_from_the_query(self):
        self.plugin.handle({"type": "query", "text": "every weekday 9:30 standup", "rev": 2})
        self.plugin.handle({"type": "action", "id": "", "action": "new"})
        frame = self.frames()[-1]
        self.assertEqual((frame["view"], frame["page"]["id"]), ("form", "reminders:new"))
        fields = {field["id"]: field for field in frame["form"]["fields"]}
        self.assertEqual((fields["message"]["value"], fields["repeat"]["value"]), ("standup", "weekdays"))
        self.assertIn("Every weekday at 09:30", fields["repeat"]["description"])
        self.assertIn({"type": "command", "command": "setQuery", "text": ""}, self.sent)
        # The emptied search field must not close the form.
        self.plugin.handle({"type": "query", "text": "", "rev": 3})
        self.assertEqual(self.frames()[-1]["view"], "form")

    def test_untimed_query_becomes_the_message(self):
        self.plugin.handle({"type": "query", "text": "buy milk", "rev": 2})
        self.plugin.handle({"type": "action", "id": "hint", "action": "default"})
        fields = {field["id"]: field for field in self.frames()[-1]["form"]["fields"]}
        self.assertEqual(fields["message"]["value"], "buy milk")

    def test_change_updates_summary_and_submit_creates(self):
        self.plugin.handle({"type": "action", "id": "", "action": "new"})
        values = dict(self.plugin.form["values"], message="stretch", repeat="custom", every=45, unit="minutes")
        self.plugin.handle({"type": "change", "id": "unit", "values": values, "pageId": "reminders:new"})
        fields = {field["id"]: field for field in self.frames()[-1]["form"]["fields"]}
        self.assertIn("Every 45 minutes", fields["unit"]["description"])
        with mock.patch.object(scheduler, "create", return_value="abc") as create:
            self.plugin.handle({"type": "submit", "values": values, "pageId": "reminders:new"})
        message, due, rule = create.call_args.args
        self.assertEqual((message, rule.freq, rule.interval), ("stretch", "minutely", 45))
        self.assertGreater(due, time.time())
        self.assertEqual((self.frames()[-1]["page"]["id"], self.frames()[-1]["selectId"]), ("reminders:home", "abc"))

    def test_submit_problems_stay_on_the_form(self):
        self.plugin.handle({"type": "action", "id": "", "action": "new"})
        self.plugin.handle({"type": "submit", "values": dict(self.plugin.form["values"], message=" ")})
        fields = {field["id"]: field for field in self.frames()[-1]["form"]["fields"]}
        self.assertIn("error", fields["message"])
        with mock.patch.object(scheduler, "create", side_effect=RuntimeError("Task Scheduler is off")), \
                mock.patch("sys.stderr", io.StringIO()):
            self.plugin.handle({"type": "submit", "values": dict(self.plugin.form["values"], message="x")})
        self.assertEqual(self.frames()[-1]["form"]["error"], "Task Scheduler is off")

    def test_escape_returns_to_the_list(self):
        self.plugin.handle({"type": "action", "id": "", "action": "new"})
        self.plugin.handle({"type": "back", "fromPageId": "reminders:new", "toPageId": "reminders:home"})
        self.assertEqual(self.frames()[-1]["page"]["id"], "reminders:home")
        self.assertIsNone(self.plugin.form)


class DeliveryTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        patches = [mock.patch.object(scheduler, "DATABASE", Path(folder.name) / "reminders.sqlite3"),
                   mock.patch.object(scheduler, "launch"), mock.patch.object(scheduler, "register"),
                   mock.patch.object(scheduler, "unregister"), mock.patch.object(scheduler.time, "sleep")]
        self.mocks = [patch.start() for patch in patches]
        for patch in patches:
            self.addCleanup(patch.stop)
        self.launch, self.register, self.unregister = self.mocks[1:4]

    def add(self, due, rule=None, status="active", error=""):
        with scheduler.connect() as db:
            db.execute("INSERT INTO reminders (id,message,due,created,status,exe,repeat,error) VALUES (?,?,?,?,?,?,?,?)",
                       ("r1", "stretch", due, time.time(), status, "Tabame.exe", rule.to_json() if rule else "", error))

    def test_old_databases_are_upgraded(self):
        with sqlite3.connect(scheduler.DATABASE) as db:
            db.execute("""CREATE TABLE reminders (id TEXT PRIMARY KEY, message TEXT NOT NULL, due REAL NOT NULL,
                created REAL NOT NULL, status TEXT NOT NULL, exe TEXT NOT NULL, finished REAL, error TEXT NOT NULL DEFAULT '')""")
            db.execute("INSERT INTO reminders (id,message,due,created,status,exe) VALUES ('old','hi',1,1,'active','t.exe')")
        db.close()
        row = scheduler.get("old")
        self.assertEqual((row["repeat"], row["fired"], row["last_fired"]), ("", 0, None))
        self.assertEqual(scheduler.deliver("old"), ("done", None))
        self.assertEqual(scheduler.get("old")["status"], "delivered")

    def test_one_time_reminder_is_delivered_once(self):
        self.add(time.time() - 1)
        scheduler.fire("r1")
        row = scheduler.get("r1")
        self.assertEqual((row["status"], row["fired"]), ("delivered", 1))
        self.unregister.assert_called_once()
        scheduler.fire("r1")
        self.launch.assert_called_once()

    def test_repeat_moves_to_next_occurrence_and_keeps_task(self):
        rule = Rule("minutely", datetime.now().replace(microsecond=0) - timedelta(minutes=30), 10)
        due = rule.next_after(time.time() - 600)
        self.add(due, rule)
        scheduler.fire("r1")
        row = scheduler.get("r1")
        self.assertEqual((row["status"], row["fired"], row["error"]), ("active", 1, ""))
        self.assertGreater(row["due"], time.time() + scheduler.CATCH_UP_GAP)
        self.assertEqual(row["due"], rule.next_after(row["due"] - 1))  # An occurrence, not now + 10 minutes.
        self.register.assert_called_once_with("r1", row["due"], start_if_due=False, timeout=scheduler.BACKGROUND_TIMEOUT)
        self.unregister.assert_not_called()

    def test_early_runs_wait_unless_arming_failed(self):
        rule = Rule("daily", datetime.now().replace(microsecond=0) + timedelta(hours=1))
        self.add(time.time() + 3600, rule)
        scheduler.fire("r1")
        self.launch.assert_not_called()
        self.register.assert_not_called()
        with scheduler.connect() as db:
            db.execute("UPDATE reminders SET error='The next reminder could not be scheduled: timeout'")
        scheduler.fire("r1")
        self.launch.assert_not_called()
        self.register.assert_called_once()
        self.assertEqual(scheduler.get("r1")["error"], "")

    def test_failed_arming_is_recorded_and_cancel_during_arming_cleans_up(self):
        rule = Rule("hourly", datetime.now().replace(microsecond=0) - timedelta(hours=5))
        self.add(time.time() - 5, rule)
        self.register.side_effect = RuntimeError("Access is denied.")
        scheduler.fire("r1")
        row = scheduler.get("r1")
        self.assertEqual((row["status"], self.register.call_count), ("active", 3))
        self.assertIn("Access is denied.", row["error"])

        def cancel_meanwhile(*args, **kwargs):
            with scheduler.connect() as db:
                db.execute("UPDATE reminders SET status='cancelled'")
        self.register.side_effect = cancel_meanwhile
        scheduler.arm("r1", row["due"])
        self.unregister.assert_called_once()

    def test_cleaning_text(self):
        clixml = '#< CLIXML\r\n<Objs><S S="Error">Register-ScheduledTask : The parameter is incorrect._x000D__x000A_</S></Objs>'
        self.assertEqual(scheduler.plain_error(clixml), "Register-ScheduledTask : The parameter is incorrect.")


if __name__ == "__main__":
    unittest.main()
