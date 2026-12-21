"""Tests for the twice-a-day refresh. Run: python3 -m unittest discover -s bridge"""
import datetime
import os
import tempfile
import threading
import unittest

import config
import schedule

TIMES = schedule.parse_times(["09:00", "14:00"])


def at(day, hour, minute=0):
    return datetime.datetime(2026, 12, day, hour, minute)


class StampTests(unittest.TestCase):
    def test_two_refreshes_finishing_together_both_record_their_time(self):
        # Clean-account test, 21 Dec: the index and pull-request threads wrote the same .partial
        # file at once; the second found it moved, and its thread died.
        path = os.path.join(tempfile.mkdtemp(), "refresh.json")
        stamps = schedule.Stamps(path)
        errors = []

        def mark(key):
            try:
                for i in range(200):
                    stamps.mark(key, float(i))
            except Exception as error:
                errors.append(error)
        threads = [threading.Thread(target=mark, args=(k,)) for k in ("index", "pipeline")]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        self.assertEqual(errors, [])
        self.assertEqual(schedule.Stamps(path).get("index"), 199.0)
        self.assertEqual(schedule.Stamps(path).get("pipeline"), 199.0)


class ScheduleTests(unittest.TestCase):
    def test_times_are_read_sorted_and_bad_ones_give_the_defaults(self):
        self.assertEqual(schedule.parse_times(["14:00", "09:00"]), [(9, 0), (14, 0)])
        self.assertEqual(schedule.parse_times(["25:00", "nine"]), [(9, 0), (14, 0)])
        self.assertEqual(schedule.parse_times(None), [(9, 0), (14, 0)])

    def test_the_latest_scheduled_time_before_now(self):
        self.assertEqual(schedule.last_slot(at(7, 11), TIMES), at(7, 9))
        self.assertEqual(schedule.last_slot(at(7, 14), TIMES), at(7, 14))
        self.assertEqual(schedule.last_slot(at(7, 8), TIMES), at(6, 14), "before 9: yesterday afternoon's")

    def test_due_once_per_scheduled_time(self):
        ran_at_9 = at(7, 9, 1).timestamp()
        self.assertFalse(schedule.due(ran_at_9, at(7, 13, 59), TIMES), "nothing new until 2 PM")
        self.assertTrue(schedule.due(ran_at_9, at(7, 14, 0), TIMES))
        self.assertTrue(schedule.due(0, at(7, 10), TIMES), "never ran")

    def test_missed_times_are_caught_up_once(self):
        # Closed all of the 6th after 9 AM; opened the 7th at 4 PM: one run, then nothing.
        last = at(6, 9, 5).timestamp()
        self.assertTrue(schedule.due(last, at(7, 16), TIMES))
        self.assertFalse(schedule.due(at(7, 16).timestamp(), at(7, 16, 30), TIMES))

    def test_a_restart_is_no_reason_to_refresh(self):
        path = os.path.join(tempfile.mkdtemp(), "refresh.json")
        schedule.Stamps(path).mark("index", at(7, 9, 2).timestamp())
        again = schedule.Stamps(path)  # the helper restarted at 11
        self.assertFalse(schedule.due(again.get("index"), at(7, 11), TIMES))
        self.assertEqual(again.get("pipeline"), 0.0)

    def test_an_unreadable_stamps_file_counts_as_never(self):
        path = os.path.join(tempfile.mkdtemp(), "refresh.json")
        with open(path, "w") as f:
            f.write("not json")
        self.assertEqual(schedule.Stamps(path).get("index"), 0.0)

    def test_a_check_refreshes_after_an_hour(self):
        self.assertEqual(schedule.CHECK_STALE_AFTER, 3600)


class RefreshTimesConfigTests(unittest.TestCase):
    def test_default_and_from_the_app(self):
        self.assertEqual(config.load({}, home="/h")["refreshTimes"], ["09:00", "14:00"])
        self.assertEqual(config.load({"refreshTimes": ["8:30", "17:00"]}, home="/h")["refreshTimes"], ["08:30", "17:00"])
        self.assertEqual(config.load({"refreshTimes": "soon"}, home="/h")["refreshTimes"], ["09:00", "14:00"])
