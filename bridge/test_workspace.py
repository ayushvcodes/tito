"""The repos folder is read only once you approve it in the helper's own dialog (workspace.py)."""
import os
import tempfile
import threading
import time
import unittest

import workspace


class Asker:
    """Stands in for the dialog: answers `answer`, and records what it was asked."""
    def __init__(self, answer):
        self.answer, self.asked, self.done = answer, [], threading.Event()

    def __call__(self, path):
        self.asked.append(path)
        self.done.set()
        return self.answer


class WorkspaceTests(unittest.TestCase):
    def setUp(self):
        self.home = os.path.realpath(tempfile.mkdtemp())
        self.state = os.path.join(self.home, ".tito", "helper-state.json")
        for folder in ("code", "other", "Library/Mail", ".ssh"):
            os.makedirs(os.path.join(self.home, folder))

    def approvals(self, answer, first_run=False):
        if not first_run:
            os.makedirs(os.path.dirname(self.state), exist_ok=True)
            with open(self.state, "w") as f:
                f.write("{}")
        asker = Asker(answer)
        return workspace.Approvals(self.state, self.home, lambda m: None, ask=asker), asker

    def settle(self, approvals, asker):
        asker.done.wait(5)
        for _ in range(100):
            if approvals.asking is None:
                return
            time.sleep(0.01)

    def test_the_rules_refuse_home_library_hidden_and_outside_folders(self):
        h = self.home
        self.assertIsNone(workspace.rule_problem(h + "/code", h))
        for path in (h, h + "/Library/Mail", h + "/.ssh", "/etc", h + "/code/../.ssh"):
            self.assertIsNotNone(workspace.rule_problem(path, h), path)

    def test_a_new_folder_is_used_only_after_you_click_allow(self):
        a, asker = self.approvals(True)
        folder, state = a.resolve(self.home + "/code", 1.0)
        self.assertEqual((folder, state), (None, workspace.WAITING), "nothing read while asking")
        self.settle(a, asker)
        self.assertEqual(asker.asked, [self.home + "/code"])
        self.assertEqual(a.resolve(self.home + "/code", 1.0), (self.home + "/code", None))
        # Kept for the next run, outside the app's reach.
        self.assertEqual(workspace.Approvals(self.state, self.home, lambda m: None).approved(), self.home + "/code")

    def test_dont_allow_keeps_the_old_folder_and_is_not_asked_again_in_a_loop(self):
        a, asker = self.approvals(True)
        a.resolve(self.home + "/code", 1.0)
        self.settle(a, asker)
        a.ask = no = Asker(False)
        self.assertEqual(a.resolve(self.home + "/other", 2.0), (self.home + "/code", workspace.WAITING))
        self.settle(a, no)
        self.assertEqual(a.resolve(self.home + "/other", 2.0), (self.home + "/code", workspace.REFUSED))
        self.assertEqual(a.resolve(self.home + "/other", 2.0), (self.home + "/code", workspace.REFUSED))
        self.assertEqual(len(no.asked), 1, "one dialog per choice, not one per heartbeat")

    def test_choosing_the_folder_again_asks_again(self):
        a, no = self.approvals(False)
        a.resolve(self.home + "/code", 1.0)
        self.settle(a, no)
        a.ask = yes = Asker(True)
        a.resolve(self.home + "/code", time.time() + 10)  # the app wrote its settings again
        self.settle(a, yes)
        self.assertEqual(yes.asked, [self.home + "/code"])

    def test_a_folder_breaking_the_rules_is_never_asked_about(self):
        a, asker = self.approvals(True)
        self.assertEqual(a.resolve(self.home + "/.ssh", 1.0), (None, workspace.NOT_ALLOWED))
        self.assertEqual(a.resolve(self.home, 1.0), (None, workspace.NOT_ALLOWED))
        time.sleep(0.05)
        self.assertEqual(asker.asked, [])

    def test_an_install_from_before_approvals_keeps_its_folder_without_a_dialog(self):
        a, asker = self.approvals(True, first_run=True)
        self.assertEqual(a.resolve(self.home + "/code", 1.0), (self.home + "/code", None))
        self.assertEqual(asker.asked, [])
        self.assertTrue(os.path.exists(self.state))


if __name__ == "__main__":
    unittest.main()
