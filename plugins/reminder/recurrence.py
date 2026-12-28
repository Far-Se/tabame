"""Repeat rules: when a repeating reminder fires next, in local time."""

from calendar import monthrange
from dataclasses import dataclass
from datetime import date, datetime, timedelta
import json
import math


FREQUENCIES = ("minutely", "hourly", "daily", "weekly", "monthly", "yearly")
UNITS = {"minutely": "minute", "hourly": "hour", "daily": "day", "weekly": "week", "monthly": "month", "yearly": "year"}
MAX_INTERVAL = {"minutely": 9999, "hourly": 9999, "daily": 999, "weekly": 999, "monthly": 999, "yearly": 99}
WEEKDAY_NAMES = ("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
WORKWEEK = (0, 1, 2, 3, 4)
WEEKEND = (5, 6)
EVERY_DAY = tuple(range(7))


def ordinal(number):
    suffix = "th" if 10 <= number % 100 <= 20 else {1: "st", 2: "nd", 3: "rd"}.get(number % 10, "th")
    return f"{number}{suffix}"


@dataclass(frozen=True)
class Rule:
    """A repeat rule anchored at `start`, the earliest possible occurrence.

    `start` is naive local wall-clock time. Day-based rules keep its clock time,
    so a daily 08:00 reminder stays at 08:00 across daylight-saving changes.
    Minute and hour rules count elapsed time from `start` instead. Monthly and
    yearly rules use the month's last day when the start day does not exist.
    """

    freq: str
    start: datetime
    interval: int = 1
    weekdays: tuple = ()

    def __post_init__(self):
        if self.freq not in FREQUENCIES:
            raise ValueError(f"Unknown repeat frequency: {self.freq}.")
        limit = MAX_INTERVAL[self.freq]
        if isinstance(self.interval, bool) or not isinstance(self.interval, int) or not 1 <= self.interval <= limit:
            raise ValueError(f"Repeat every 1 to {limit} {UNITS[self.freq]}s.")
        if self.start.tzinfo is not None:
            raise ValueError("Repeat rules use local wall-clock time.")
        object.__setattr__(self, "start", self.start.replace(microsecond=0))
        days = ()
        if self.freq == "weekly":
            days = tuple(sorted({int(day) for day in self.weekdays}))
            if any(not 0 <= day <= 6 for day in days):
                raise ValueError("Weekdays are numbered 0 (Monday) to 6 (Sunday).")
            days = days or (self.start.weekday(),)
        object.__setattr__(self, "weekdays", days)

    @property
    def elapsed(self):
        """Whether occurrences are a fixed number of seconds apart."""
        return self.freq in ("minutely", "hourly")

    def to_json(self):
        data = {"freq": self.freq, "interval": self.interval, "start": self.start.isoformat(timespec="seconds")}
        if self.start.fold:
            data["fold"] = 1  # The repeated hour after clocks go back.
        if self.weekdays:
            data["weekdays"] = list(self.weekdays)
        return json.dumps(data, separators=(",", ":"))

    @classmethod
    def from_json(cls, text):
        """The stored rule, or None for a one-time reminder."""
        if not text:
            return None
        data = json.loads(text)
        start = datetime.fromisoformat(data["start"]).replace(fold=1 if data.get("fold") else 0)
        return cls(data["freq"], start, int(data.get("interval", 1)), tuple(data.get("weekdays", ())))

    def next_after(self, after):
        """The first occurrence strictly after the `after` timestamp, or None."""
        if self.elapsed:
            step = self.interval * (60 if self.freq == "minutely" else 3600)
            first = self.start.timestamp()
            if first > after:
                return first
            return first + (math.floor((after - first) / step) + 1) * step
        clock = self.start.time()
        scan_from = max(self.start.date(), datetime.fromtimestamp(after).date() - timedelta(days=1))
        try:
            for day in self._days(scan_from):
                candidate = datetime.combine(day, clock)
                if candidate >= self.start:
                    stamp = candidate.timestamp()
                    if stamp > after:
                        return stamp
        except (OverflowError, ValueError):
            pass  # Beyond year 9999.
        return None

    def upcoming(self, after, count):
        """Up to `count` occurrences after the `after` timestamp."""
        stamps = []
        while len(stamps) < count:
            after = self.next_after(after)
            if after is None:
                break
            stamps.append(after)
        return stamps

    def _days(self, first):
        """Candidate dates in order, starting near `first` (never before `start`)."""
        start, step = self.start.date(), self.interval
        if self.freq == "daily":
            day = start + timedelta(days=-(-(first - start).days // step) * step)
            while True:
                yield day
                day += timedelta(days=step)
        if self.freq == "weekly":
            week_zero = start - timedelta(days=start.weekday())
            day = first
            while True:
                if day.weekday() in self.weekdays and (day - week_zero).days // 7 % step == 0:
                    yield day
                day += timedelta(days=1)
        months = step if self.freq == "monthly" else 12 * step
        base = start.year * 12 + start.month - 1
        index = max(0, (first.year * 12 + first.month - 1 - base) // months)
        while True:
            year, month = divmod(base + index * months, 12)
            yield date(year, month + 1, min(start.day, monthrange(year, month + 1)[1]))
            index += 1

    def describe(self):
        """For example: Every weekday at 09:00, Every 2 hours, Every month on the 31st at 08:00."""
        count, unit = self.interval, UNITS[self.freq]
        text = f"Every {unit}" if count == 1 else f"Every {count} {unit}s"
        if self.elapsed:
            return text
        if self.freq == "weekly":
            named = {WORKWEEK: "Every weekday", WEEKEND: "Every weekend", EVERY_DAY: "Every day"}
            if count == 1 and self.weekdays in named:
                text = named[self.weekdays]
            elif len(self.weekdays) == 1:
                day = WEEKDAY_NAMES[self.weekdays[0]]
                text = f"Every {day}" if count == 1 else f"{text} on {day}"
            else:
                days = ", ".join(WEEKDAY_NAMES[day][:3] for day in self.weekdays)
                text = f"Every {days}" if count == 1 else f"{text} on {days}"
        elif self.freq == "monthly":
            text += f" on the {ordinal(self.start.day)}"
        elif self.freq == "yearly":
            text += f" on {self.start.day} {self.start:%b}"
        return f"{text} at {self.start:%H:%M}"

    def note(self):
        """How a start day that some months lack is handled, if that applies."""
        if self.freq == "monthly" and self.start.day > 28:
            return f"Months without a {ordinal(self.start.day)} use their last day."
        if self.freq == "yearly" and (self.start.month, self.start.day) == (2, 29):
            return "Years without 29 Feb use 28 Feb."
        return ""

    def badge(self):
        """A short label for list rows: Daily, Weekdays, Every 2h, Every 3 months."""
        count = self.interval
        if self.freq == "minutely":
            return "Every minute" if count == 1 else f"Every {count}m"
        if self.freq == "hourly":
            return "Hourly" if count == 1 else f"Every {count}h"
        if self.freq == "weekly" and count == 1:
            return {WORKWEEK: "Weekdays", WEEKEND: "Weekends", EVERY_DAY: "Daily"}.get(self.weekdays, "Weekly")
        if count == 1:
            return {"daily": "Daily", "weekly": "Weekly", "monthly": "Monthly", "yearly": "Yearly"}[self.freq]
        return f"Every {count} {UNITS[self.freq]}s"
