"""Small, deterministic time grammar; all clock times are local Windows time."""

from dataclasses import dataclass
from datetime import datetime, timedelta
import math
import re
from typing import Optional

from recurrence import WEEKEND, WORKWEEK, Rule


MONTHS = {
    name: index
    for index, names in enumerate((
        ("jan", "january"), ("feb", "february"), ("mar", "march"),
        ("apr", "april"), ("may",), ("jun", "june"), ("jul", "july"),
        ("aug", "august"), ("sep", "sept", "september"),
        ("oct", "october"), ("nov", "november"), ("dec", "december"),
    ), 1)
    for name in names
}
WEEKDAYS = {
    name: index
    for index, names in enumerate((
        ("mon", "monday"), ("tue", "tues", "tuesday"), ("wed", "wednesday"),
        ("thu", "thur", "thurs", "thursday"), ("fri", "friday"), ("sat", "saturday"), ("sun", "sunday"),
    ))
    for name in names
}
CLOCK = re.compile(
    r"(?:(\d{1,2})(?::(\d{2}))?\s*(am|pm)|(\d{1,2}):(\d{2}))(?=\s|$)",
    re.IGNORECASE,
)
DURATION = re.compile(r"(?:\d+\s*[dhms]\s*)+", re.IGNORECASE)
REPEAT = re.compile(r"(every|daily|weekly|monthly|yearly|hourly)(?=\s|$)", re.IGNORECASE)
EVERY_UNIT = re.compile(
    r"(?:(\d+)\s*)?(weekday|weekend|minute|min|hour|hr|day|week|month|year)s?(?=\s|$)", re.IGNORECASE)
_DAY = "(?:" + "|".join(sorted(WEEKDAYS, key=len, reverse=True)) + ")s?"
DAY_LIST = re.compile(rf"{_DAY}(?:\s*(?:,|&|\band\b)?\s*{_DAY})*(?=\s|$)", re.IGNORECASE)
CALENDAR = {"day": "daily", "week": "weekly", "month": "monthly", "year": "yearly"}
ELAPSED = {"minute": 60, "min": 60, "hour": 3600, "hr": 3600}
HOW_OFTEN = "Say how often: every day 8pm, every mon, fri 9am, or every 45m."


@dataclass(frozen=True)
class Preview:
    due: float
    message: str
    expression: str
    repeat: Optional[Rule] = None


def clock_prefix(text):
    match = CLOCK.match(text)
    if not match:
        raise ValueError("Finish the time: try 8pm, 8:30pm, or 20:30.")
    hour, minute, meridiem, hour24, minute24 = match.groups()
    if meridiem:
        hour, minute = int(hour), int(minute or 0)
        if not 1 <= hour <= 12:
            raise ValueError("AM/PM hours must be between 1 and 12.")
        hour = hour % 12 + (12 if meridiem.lower() == "pm" else 0)
    else:
        hour, minute = int(hour24), int(minute24)
    if hour > 23 or minute > 59:
        raise ValueError("Use hours 0–23 and minutes 00–59.")
    return hour, minute, match.end()


def leading_duration(text):
    """Seconds and end offset of a leading 8h5m-style duration, or None."""
    duration = DURATION.match(text)
    if not duration or not (duration.end() == len(text) or text[duration.end() - 1].isspace()):
        return None
    parts = re.findall(r"(\d+)\s*([dhms])", duration.group(), re.IGNORECASE)
    units = [unit.lower() for _, unit in parts]
    if len(set(units)) != len(units):
        raise ValueError("Use each duration unit once, for example 8h5m.")
    seconds = sum(int(value) * {"d": 86400, "h": 3600, "m": 60, "s": 1}[unit.lower()] for value, unit in parts)
    return seconds, duration.end()


def parse(text, now=None):
    """Parse a leading time, or a repeat and its first time, leaving the message untouched."""
    now = now or datetime.now()
    text = text.strip()
    repeat = REPEAT.match(text)
    if repeat:
        return parse_repeat(repeat.group(1).lower(), text[repeat.end():].strip(), now)
    return parse_once(text, now)


def parse_once(text, now):
    duration = leading_duration(text)
    if duration:
        seconds, end = duration
        if not 0 < seconds <= 366 * 10 * 86400:
            raise ValueError("Use a duration greater than zero and no longer than 10 years.")
        # Task Scheduler boundaries use whole seconds. Round upward so its
        # helper never mistakes a truncated trigger for an early logon check.
        return Preview(math.ceil(now.timestamp() + seconds), text[end:].strip(), text[:end].strip())

    tomorrow = re.match(r"tomorrow(?:\s+|$)", text, re.IGNORECASE)
    date = re.match(r"(\d{1,2})\s+([a-z]+)(?:\s+(\d{4}))?(?:\s+|$)", text, re.IGNORECASE)
    if date and date.group(2).lower() in ("am", "pm"):
        date = None
    if tomorrow:
        hour, minute, end = clock_prefix(text[tomorrow.end():])
        due = (now + timedelta(days=1)).replace(hour=hour, minute=minute, second=0, microsecond=0)
        end += tomorrow.end()
    elif date:
        day, month_name, year = date.groups()
        month = MONTHS.get(month_name.lower())
        if not month:
            raise ValueError("Finish the month, for example 2 Nov 12:40.")
        hour, minute, end = clock_prefix(text[date.end():])
        end += date.end()
        # A leap-year template rejects impossible dates while allowing Feb 29.
        try:
            datetime(2000, month, int(day))
        except ValueError:
            raise ValueError("That day does not exist in this month.") from None
        due = None
        for candidate_year in ([int(year)] if year else range(now.year, min(now.year + 9, 10000))):
            try:
                candidate = datetime(candidate_year, month, int(day), hour, minute)
            except ValueError:
                continue
            if candidate > now:
                due = candidate
                break
        if due is None:
            raise ValueError("Choose a valid date and time in the future.")
    else:
        hour, minute, end = clock_prefix(text)
        due = now.replace(hour=hour, minute=minute, second=0, microsecond=0)
        if due <= now:
            due += timedelta(days=1)

    timestamp = due.timestamp()
    if datetime.fromtimestamp(timestamp) != due:
        raise ValueError("That local time is skipped by daylight saving time. Choose another time.")
    return Preview(timestamp, text[end:].strip(), text[:end].strip())


def parse_repeat(word, rest, now):
    """every <how often> <first time> <message>, or daily/weekly/monthly/yearly/hourly."""
    if word == "hourly":
        return repeat_elapsed(3600, rest, now, word)
    if word != "every":
        return repeat_calendar(word, 1, (), rest, now, word)  # daily, weekly, monthly, yearly
    duration = leading_duration(rest)
    if duration:
        seconds, end = duration
        return repeat_elapsed(seconds, rest[end:].strip(), now, "every " + rest[:end].strip())
    unit = EVERY_UNIT.match(rest)
    if unit:
        count, name = unit.group(1), unit.group(2).lower()
        label, rest = "every " + rest[:unit.end()], rest[unit.end():].strip()
        if name in ("weekday", "weekend"):
            if count:
                raise ValueError(f"Use every {name} without a number, or every 2 weeks.")
            return repeat_calendar("weekly", 1, WORKWEEK if name == "weekday" else WEEKEND, rest, now, label)
        interval = int(count) if count else 1
        if name in ELAPSED:
            return repeat_elapsed(interval * ELAPSED[name], rest, now, label)
        return repeat_calendar(CALENDAR[name], interval, (), rest, now, label)
    days = DAY_LIST.match(rest)
    if days:
        names = [name.lower() for name in re.findall(_DAY, days.group(), re.IGNORECASE)]
        indexes = tuple(WEEKDAYS[name if name in WEEKDAYS else name[:-1]] for name in names)  # mondays -> monday
        return repeat_calendar("weekly", 1, indexes, rest[days.end():].strip(), now, "every " + days.group())
    raise ValueError(HOW_OFTEN)


def repeat_elapsed(seconds, message, now, label):
    """Every N minutes, hours, or whole days, counted from now."""
    if seconds < 60 or seconds % 60:
        raise ValueError("Repeat in whole minutes, for example every 45m or every 2h.")
    if seconds % 86400 == 0:
        freq, interval = "daily", seconds // 86400
    elif seconds % 3600 == 0:
        freq, interval = "hourly", seconds // 3600
    else:
        freq, interval = "minutely", seconds // 60
    start = datetime.fromtimestamp(math.ceil(now.timestamp() + seconds))
    rule = Rule(freq, start, interval)
    return Preview(start.timestamp(), message, label, rule)


def repeat_calendar(freq, interval, weekdays, rest, now, label):
    """A day-based repeat; the time after the repeat picks the first occurrence."""
    if not rest or not re.match(r"\d|tomorrow(?:\s|$)", rest, re.IGNORECASE):
        raise ValueError(f"Add a time after “{label}”, for example: {label} 8am take vitamins.")
    if leading_duration(rest):
        raise ValueError(f"Use a clock time after “{label}”, for example: {label} 8am.")
    first = parse_once(rest, now)
    rule = Rule(freq, datetime.fromtimestamp(first.due), interval, weekdays)
    due = rule.next_after(now.timestamp())
    if due is None:
        raise ValueError("That repeat never happens. Choose another time.")
    return Preview(due, first.message, f"{label} {first.expression}", rule)
