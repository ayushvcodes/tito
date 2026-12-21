"""When the helper refreshes the repo index and the pull requests: twice a day, at times you
set in Settings › Answers (9:00 AM and 2:00 PM by default), decided 7 Dec. Before, the index
refreshed every 30 minutes and the pull requests every 10 while Tito was open, and both again
whenever the helper restarted (after every rebuild or update).

A time missed while the Mac slept or Tito was closed is caught up once, the next time Tito is
open: several missed times don't add up to several runs. Refresh now, a first index, and a
Check asked more than an hour after the last refresh (see tito_bridge.answer) run outside it.
"""
import datetime
import json
import os
import threading

DEFAULT_TIMES = ["09:00", "14:00"]
# A Check refreshes the repos first if the last refresh is older than this (decided 7 Dec).
CHECK_STALE_AFTER = 3600


def parse_times(raw):
    """["09:00", "14:00"] -> [(9, 0), (14, 0)], sorted; anything unreadable gives the defaults."""
    times = []
    if isinstance(raw, list):
        for item in raw:
            try:
                hour, minute = (int(part) for part in str(item).split(":"))
            except ValueError:
                continue
            if 0 <= hour < 24 and 0 <= minute < 60:
                times.append((hour, minute))
    return sorted(set(times))[:4] or parse_times(DEFAULT_TIMES)


def last_slot(now, times):
    """The latest scheduled time at or before `now` (local time), today's or yesterday's."""
    today = now.replace(second=0, microsecond=0)
    for day in (today, today - datetime.timedelta(days=1)):
        for hour, minute in reversed(times):
            slot = day.replace(hour=hour, minute=minute)
            if slot <= now:
                return slot
    return None


def due(last_run, now, times):
    """Whether a scheduled time has passed since the last run (seconds since 1970, 0 if never)."""
    slot = last_slot(now, times)
    return slot is not None and last_run < slot.timestamp()


class Stamps:
    """When the index and the pull requests last refreshed, kept in a file so a restart of the
    helper doesn't count as a reason to refresh."""

    def __init__(self, path):
        self.path = path
        self._lock = threading.Lock()
        try:
            with open(path) as f:
                self.values = {k: float(v) for k, v in json.load(f).items()}
        except (OSError, ValueError, AttributeError, TypeError):
            self.values = {}

    def get(self, key):
        return self.values.get(key, 0.0)

    def mark(self, key, at):
        # One at a time: the index and pull-request refreshes finished together, both wrote the
        # same .partial file, and the second found it already moved. Its thread died, and the
        # index stopped refreshing until the helper restarted (clean-account test, 21 Dec).
        with self._lock:
            self.values[key] = at
            temp = self.path + ".partial"
            with open(temp, "w") as f:
                json.dump(self.values, f)
            os.replace(temp, self.path)
