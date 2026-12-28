# Reminders

A Windows launcher plugin with the keyword `reminder`. Requires Python 3.8+
(including `pythonw.exe`) on PATH and Windows Task Scheduler. No pip packages.

Copy this folder to `%LOCALAPPDATA%\Tabame\plugins\reminder\`, then reopen the
launcher. When launched by Tabame, the plugin finds its parent Tabame.exe.
If discovery fails, copy `config.example.json` to `config.json` and set
`tabamePath` to the full executable path. `TABAME_EXE` is also supported.

## Usage

There are two ways to set a reminder: type it, or fill in a form.

**Type it.** Type a time followed by the message. The trigger date, local time,
timezone, and countdown appear while typing. **Enter** saves the displayed
reminder. When the message is missing or the time is unfinished, Enter opens
the form with what you typed instead.

| Input | Meaning |
| --- | --- |
| `reminder 8pm go wash clothes` | Next 20:00 |
| `reminder 8:30pm go wash clothes` | Next 20:30 |
| `reminder 20:30 go wash clothes` | Next 20:30 |
| `reminder 8h5m go wash clothes` | 8 hours and 5 minutes from now |
| `reminder tomorrow 10AM go wash clothes` | Tomorrow at 10:00 |
| `reminder 2 Nov 12:40 go wash clothes` | Next November 2 at 12:40 |

**Fill in the form.** Press **New reminder** at the bottom right of the list
(or **Ctrl+N**). Write the message, pick the date and time, and choose how it
repeats. The line under the schedule shows when it fires next and the two
times after that. Whatever is typed in the search field fills the form, so
typing `reminder every weekday 9:30 standup` and pressing Ctrl+N opens a form
set to weekdays at 09:30. **Esc** returns to the list without saving.

AM/PM and English month names are case-insensitive. Full month names and an
explicit year (`2 November 2027 12:40`) work too. Durations accept `d`, `h`, `m`,
and `s`, joined or separated by spaces (`8h 5m`). Each unit may appear once.
Bare hours such as `8` need AM/PM or minutes before they become a valid preview.
Invalid/incomplete times never create a reminder.

Clock-only times that have passed roll to tomorrow; dates without a year roll
to their next occurrence. Explicit past dates are rejected. Durations count
elapsed seconds across daylight-saving changes. Clock times use the computer's
local timezone at creation; nonexistent spring-forward times are rejected and
ambiguous fall-back times use the operating system's default interpretation.
The preview includes the timezone. The displayed instant is saved on Enter;
editing the query recalculates relative times.

## Repeating reminders

In the form, **Repeat** offers Never, Daily, Weekdays (Monday to Friday),
Weekly (on the days you pick), Monthly, Yearly, and Custom (every N minutes,
hours, days, weeks, months, or years). The date is when the repeat starts. A
start date in the past is fine: the first reminder is the next matching time.

Repeats can also be typed. Start with `every`, `daily`, `weekly`, `monthly`,
`yearly`, or `hourly`, then the first time, then the message:

| Input | Meaning |
| --- | --- |
| `reminder every day 9am take vitamins` | Every day at 09:00 |
| `reminder daily 8pm water the plants` | Every day at 20:00 |
| `reminder every weekday 9:30 standup` | Monday to Friday at 09:30 |
| `reminder every weekend 10am long run` | Saturday and Sunday at 10:00 |
| `reminder every mon, wed and fri 6pm gym` | Those days at 18:00 |
| `reminder every 2 weeks tomorrow 9am sprint review` | Every other week, starting tomorrow |
| `reminder every 3 days 7am water the cactus` | Every third day at 07:00 |
| `reminder monthly 1 Jan 9am pay rent` | The 1st of every month, starting 1 January |
| `reminder every year 2 Nov 12:40 anniversary` | Every 2 November at 12:40 |
| `reminder every 45m stand up and stretch` | Every 45 minutes, starting 45 minutes from now |
| `reminder every 2 hours drink water` | Every 2 hours, starting 2 hours from now |
| `reminder hourly check the oven` | Every hour, starting an hour from now |

Day-based repeats need a clock time after the repeat (`9am`, `tomorrow 9am`,
`2 Nov 12:40`); that time sets the first reminder, and the repeat keeps its
weekday or date. Minute and hour repeats use whole minutes and count from now.

Daily and longer repeats keep their clock time when daylight saving time
changes; minute and hour repeats count elapsed time. Monthly repeats on the
29th, 30th, or 31st use the last day of shorter months, and yearly repeats on
29 February use 28 February in other years. If the computer was asleep or off,
a repeating reminder is delivered once when Windows catches up, then continues
from its next future time. Missed times are not replayed one by one.

## Managing reminders

Type just `reminder` to see active reminders first (earliest first), then past
reminders (most recently finished first). Repeating reminders show how often
they repeat. If none exist, usage examples appear; Enter on an example fills
the query. Enter on a reminder opens its details: the next time and the ones
after it, how often it repeats, how many times it was delivered, and its status.

On an active reminder, **Ctrl+E** opens it in the form to change the message,
time, or repeat. Ctrl+K also offers Copy message and Cancel reminder (Stop
repeating for repeats). Cancelling asks for confirmation and keeps the
reminder in history. Past reminders offer Remind me again, which opens a
prefilled form. Delivery failures appear in history with their error.

## Background delivery

Each saved reminder registers a per-user Windows scheduled task named
`Tabame-Reminder-<installation hash>-<reminder id>`. It invokes a hidden Python
helper, which launches:

```text
Tabame.exe -msgbox -title Reminder -message "go wash clothes" -speak "go wash clothes"
```

The reminder message appears in the Tabame message box and is spoken aloud.
Messages are passed as single process arguments, never evaluated by a shell.
Closing the launcher or exiting Tabame does not cancel scheduled reminders.
The task runs in your interactive Windows session without storing a password.
It also checks at sign-in so overdue reminders can be delivered after reboot.
Future reminders are not fired early at sign-in. Sleeping/offline computers
cannot show the dialog on time; missed reminders run when Windows allows them
after waking or signing in. The plugin does not wake the computer.

A repeating reminder keeps one task. After each delivery the helper moves the
task's one-time trigger to the next occurrence, so the repeat rule stored in
the database is the only schedule. If moving the trigger fails three times in
a row, the reminder shows "The next reminder could not be scheduled" and Ctrl+K
offers Retry scheduling. Signing in to Windows also retries it.

Settings use Windows Task Scheduler's
[StartWhenAvailable and battery options](https://learn.microsoft.com/en-us/powershell/module/scheduledtasks/new-scheduledtasksettingsset)
and an [interactive principal](https://learn.microsoft.com/en-us/powershell/module/scheduledtasks/new-scheduledtaskprincipal).
Task registration failures (including restricted Task Scheduler access) are
reported in the launcher. Completed/cancelled tasks are removed automatically;
if removing one fails, the plugin removes it the next time it starts.
History lives in `reminders.sqlite3` beside the scripts; SQLite serializes
delivery, editing, and cancellation. Databases from version 1.0 gain the repeat
columns on first use. “Delivered” means Tabame was successfully launched, not
that the dialog was acknowledged. A crash between process launch and the
database commit can cause a duplicate on recovery.

Keep the plugin folder, Python, and Tabame executable at their original paths
while reminders are active. Cancel active reminders before moving/uninstalling
the plugin. To remove orphaned tasks, find the matching installation prefix in
Windows Task Scheduler and delete those tasks. Do not delete the database while
reminders are active. Linux/macOS provide parsing and preview only; native
scheduling remains a placeholder.

## Tests

Run `python -m unittest test_main` in this folder. The tests replace Task
Scheduler and Tabame with stand-ins, so they create no tasks and show nothing.
