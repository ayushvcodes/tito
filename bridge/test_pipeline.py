"""Tests for the pull-request pipeline. Run: python3 -m unittest discover -s bridge"""
import datetime
import unittest

import pipeline

NOW = datetime.datetime(2026, 11, 26, 12, 0, tzinfo=datetime.timezone.utc)


class StageTests(unittest.TestCase):
    def test_open_prs_are_draft_ready_or_approved(self):
        self.assertEqual(pipeline.stage({"isDraft": True, "reviewDecision": "APPROVED"}), "draft")
        self.assertEqual(pipeline.stage({"isDraft": False, "reviewDecision": "APPROVED"}), "approved")
        self.assertEqual(pipeline.stage({"isDraft": False, "reviewDecision": "REVIEW_REQUIRED"}), "ready")
        self.assertEqual(pipeline.stage({"isDraft": False, "reviewDecision": ""}), "ready")
        self.assertEqual(pipeline.stage({"isDraft": False, "reviewDecision": "CHANGES_REQUESTED"}), "changes")


class WindowTests(unittest.TestCase):
    def test_the_window_rolls_back_from_now(self):
        self.assertTrue(pipeline.within("2026-11-13T12:00:00Z", NOW, days=14))
        self.assertFalse(pipeline.within("2026-11-11T12:00:00Z", NOW, days=14))
        self.assertFalse(pipeline.within(None, NOW, days=14))

    def test_search_date_is_the_start_of_the_window(self):
        self.assertEqual(pipeline.since(NOW, days=14), "2026-11-12")


class RecordTests(unittest.TestCase):
    def test_a_record_keeps_what_the_app_shows(self):
        raw = {"number": 1204, "title": "Use the PayLedger gateway", "author": {"login": "someone"},
               "isDraft": False, "reviewDecision": "APPROVED", "createdAt": "2026-11-20T10:00:00Z",
               "updatedAt": "2026-11-24T10:00:00Z", "mergedAt": None, "closedAt": None,
               "baseRefName": "dev", "headRefName": "feat/gateway", "url": "https://github.com/o/r/pull/1204"}
        r = pipeline.record("acme-api", "open", raw)
        self.assertEqual(r["repo"], "acme-api")
        self.assertEqual(r["state"], "open")
        self.assertEqual(r["stage"], "approved")
        self.assertEqual(r["author"], "someone")
        self.assertEqual(r["base"], "dev")
        self.assertEqual(r["number"], 1204)

    def test_a_record_keeps_the_authors_display_name_for_speech(self):
        named = pipeline.record("r", "open", {"author": {"login": "arjunmehta", "name": "Arjun  Mehta"}})
        self.assertEqual(named["authorName"], "Arjun  Mehta")
        unnamed = pipeline.record("r", "open", {"author": {"login": "meera-acmedev", "name": None}})
        self.assertEqual(unnamed["authorName"], "")

    def test_merged_and_closed_records_have_no_stage(self):
        raw = {"number": 1, "title": "x", "author": None, "mergedAt": "2026-11-25T10:00:00Z",
               "baseRefName": "dev", "url": "u"}
        r = pipeline.record("r", "merged", raw)
        self.assertIsNone(r["stage"])
        self.assertEqual(r["author"], "")
        self.assertEqual(r["mergedAt"], "2026-11-25T10:00:00Z")


class SummaryTests(unittest.TestCase):
    def test_answers_get_a_short_list_of_work_in_flight_and_recently_landed(self):
        prs = [
            {"repo": "acme-web", "number": 1066, "title": "Invoices endpoint", "state": "open", "stage": "draft",
             "author": "a", "base": "dev", "updatedAt": "2026-11-25T10:00:00Z"},
            {"repo": "acme-api", "number": 1204, "title": "Use the gateway", "state": "merged", "stage": None,
             "author": "b", "base": "dev", "mergedAt": "2026-11-24T10:00:00Z"},
            {"repo": "acme-mobile", "number": 77, "title": "Dropped idea", "state": "closed", "stage": None,
             "author": "c", "base": "dev", "closedAt": "2026-11-23T10:00:00Z"},
        ]
        text = pipeline.summary(prs, limit=50)
        self.assertIn("Open: acme-web #1066 (draft, into dev) Invoices endpoint", text)
        self.assertIn("Merged 2026-11-24: acme-api #1204 (into dev) Use the gateway", text)
        self.assertIn("Closed without merging 2026-11-23: acme-mobile #77 Dropped idea", text)

    def test_bot_prs_are_kept_but_left_out_of_what_answers_see(self):
        raw = {"number": 1345, "title": "bump source-map-js", "author": {"login": "app/dependabot", "is_bot": True},
               "isDraft": False, "reviewDecision": "", "baseRefName": "dev", "updatedAt": "2026-11-25T10:00:00Z", "url": "u"}
        r = pipeline.record("acme-api", "open", raw)
        self.assertTrue(r["bot"])
        human = dict(r, number=1312, title="Report storage", bot=False)
        text = pipeline.summary([r, human])
        self.assertIn("#1312", text)
        self.assertNotIn("#1345", text)

    def test_the_summary_is_capped(self):
        prs = [{"repo": "r", "number": i, "title": "t", "state": "open", "stage": "ready", "author": "",
                "base": "dev", "updatedAt": "2026-11-25T10:00:00Z"} for i in range(500)]
        self.assertLessEqual(len(pipeline.summary(prs, limit=40).splitlines()), 41)


if __name__ == "__main__":
    unittest.main()


class KeepOnFailureTests(unittest.TestCase):
    def test_a_repo_that_fails_keeps_its_last_prs(self):
        # 26 Nov review: gh offline or signed out wrote an empty pipeline over the good one.
        import datetime
        previous = [{"repo": "acme-web", "number": 1}, {"repo": "acme-mobile", "number": 2}]
        real = pipeline.gh_list

        def fake(slug, state, fields, search=None, limit=1000):
            if slug.endswith("acme-web"):
                raise RuntimeError("gh failed: not logged in")
            return []
        pipeline.gh_list = fake
        try:
            now = datetime.datetime(2026, 11, 26, tzinfo=datetime.timezone.utc)
            prs = pipeline.fetch(["o/acme-web", "o/acme-mobile"], 14, now, lambda m: None, previous)
        finally:
            pipeline.gh_list = real
        self.assertEqual(prs, [{"repo": "acme-web", "number": 1}])
