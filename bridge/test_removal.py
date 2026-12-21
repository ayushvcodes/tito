import os
import plistlib
import tempfile
import unittest

import removal


class Stopped(Exception):
    pass


def write_agent(home, program):
    path = removal.agent_plist(home)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        plistlib.dump({"Label": removal.LABEL, "ProgramArguments": [program]}, f)
    return path


def make_app(root):
    app = os.path.join(root, "Applications", "Tito.app")
    os.makedirs(os.path.join(app, "Contents"))
    open(os.path.join(app, "Contents", "Info.plist"), "w").close()
    return app


class FollowAppTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = os.path.join(self.tmp.name, "home")
        self.app = make_app(self.tmp.name)
        self.stops = []
        self.logs = []

    def tearDown(self):
        self.tmp.cleanup()

    def follow(self, on_sleep):
        def exit(code):
            raise Stopped()
        with self.assertRaises(Stopped):
            removal.follow_app(self.home, self.app, self.logs.append, sleep=on_sleep,
                               stop=lambda: self.stops.append(True), exit=exit)

    def test_when_the_app_is_deleted_the_background_item_goes_and_the_helper_stops(self):
        plist = write_agent(self.home, self.app + "/Contents/MacOS/TitoHelper")
        os.rename(self.app, self.app + "-in-the-bin")
        self.follow(lambda s: None)
        self.assertFalse(os.path.exists(plist))
        kept = [n for n in os.listdir(os.path.join(self.home, ".tito")) if n.startswith(removal.LABEL + ".removed-")]
        self.assertEqual(len(kept), 1, "the file is moved into ~/.tito, not deleted")
        self.assertEqual(self.stops, [True])

    def test_an_app_replaced_by_a_new_build_between_two_checks_keeps_its_helper(self):
        write_agent(self.home, self.app + "/Contents/MacOS/TitoHelper")
        moved = self.app + "-previous"
        checks = []

        def sleep(_):
            checks.append(True)
            if len(checks) == 1:
                os.rename(self.app, moved)  # the old build moved aside...
            elif len(checks) == 2:
                make_app(os.path.join(self.tmp.name, "new"))
                os.rename(os.path.join(self.tmp.name, "new", "Applications", "Tito.app"), self.app)  # ...the new one in
            elif len(checks) == 5:
                raise Stopped()
        with self.assertRaises(Stopped):
            removal.follow_app(self.home, self.app, self.logs.append, sleep=sleep,
                               stop=lambda: self.stops.append(True), exit=lambda c: (_ for _ in ()).throw(Stopped()))
        self.assertTrue(os.path.exists(removal.agent_plist(self.home)))
        self.assertEqual(self.stops, [])

    def test_an_update_restarts_the_helper_on_the_new_version(self):
        # Clean-account test, 21 Dec: the new app ran against the previous version's helper.
        write_agent(self.home, self.app + "/Contents/MacOS/TitoHelper")
        def build(number):
            with open(os.path.join(self.app, "Contents", "Info.plist"), "wb") as f:
                plistlib.dump({"CFBundleVersion": number}, f)
        build("202612210710")
        checks = []

        def sleep(_):
            checks.append(True)
            if len(checks) == 1:
                build("202612210740")  # the update is dragged over the old app
            elif len(checks) > 5:
                raise AssertionError("it should have restarted")
        exits = []

        def exit(code):
            exits.append(code)
            raise Stopped()
        with self.assertRaises(Stopped):
            removal.follow_app(self.home, self.app, self.logs.append, sleep=sleep,
                               stop=lambda: self.stops.append(True), exit=exit)
        self.assertEqual(len(checks), 2, "the new build is seen twice before restarting")
        self.assertEqual(self.stops, [], "no bootout: macOS restarts the job from the new copy")
        self.assertTrue(os.path.exists(removal.agent_plist(self.home)), "the background item stays")
        self.assertIn("updated (202612210710 to 202612210740)", self.logs[-1])

    def test_the_same_build_never_restarts(self):
        with open(os.path.join(self.app, "Contents", "Info.plist"), "wb") as f:
            plistlib.dump({"CFBundleVersion": "202612210740"}, f)
        checks = []

        def sleep(_):
            checks.append(True)
            if len(checks) == 4:
                raise Stopped()
        with self.assertRaises(Stopped):
            removal.follow_app(self.home, self.app, self.logs.append, sleep=sleep,
                               stop=lambda: self.stops.append(True), exit=lambda c: self.fail("restarted"))

    def test_a_background_item_for_another_copy_of_tito_is_left_alone(self):
        plist = write_agent(self.home, "/Users/someone/Applications/Tito.app/Contents/MacOS/TitoHelper")
        os.rename(self.app, self.app + "-gone")
        self.follow(lambda s: None)
        self.assertTrue(os.path.exists(plist))
        self.assertEqual(self.stops, [], "only this helper stops; macOS starts the other copy's")

    def test_a_folder_named_like_the_app_is_not_the_app(self):
        self.assertFalse(removal.belongs_to(write_agent(self.home, self.app + "-other/Contents/MacOS/TitoHelper"), self.app))


class UninstallTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = os.path.join(self.tmp.name, "home")
        self.app = make_app(self.tmp.name)
        self.plist = write_agent(self.home, self.app + "/Contents/MacOS/TitoHelper")
        for sub in ("repos/acme-api", "shared/Bridge", "agent-home"):
            os.makedirs(os.path.join(self.home, ".tito", sub))
        self.meetings = os.path.join(self.home, "Documents", "Tito", "2026-12-09 10.00")
        os.makedirs(self.meetings)
        self.events = []

    def tearDown(self):
        self.tmp.cleanup()

    def fake_trash(self, works=True):
        """Stands in for Tito Helper --trash: moves the path into a fake Bin, as macOS would."""
        self.bin = os.path.join(self.tmp.name, "Bin")
        os.makedirs(self.bin, exist_ok=True)

        def trash(path, app_bundle):
            if not works:
                return False, "The operation couldn't be completed."
            target = os.path.join(self.bin, os.path.basename(path))
            os.rename(path, target)
            return True, target
        return trash

    def run_uninstall(self, remove_data, trash=None):
        removal.uninstall(self.home, self.app, remove_data, lambda m: None,
                          close_agents=lambda: self.events.append("agents closed"),
                          stop=lambda: self.events.append("stopped"), exit=lambda c: self.events.append("exit"),
                          trash=trash or self.fake_trash())

    def test_uninstall_keeps_working_files_unless_asked(self):
        self.run_uninstall(remove_data=False)
        self.assertFalse(os.path.exists(self.plist))
        self.assertTrue(os.path.isdir(os.path.join(self.home, ".tito", "repos", "acme-api")))
        self.assertEqual(self.events, ["agents closed", "stopped", "exit"])

    def test_uninstall_with_working_files_moves_them_to_the_bin_never_deletes(self):
        self.run_uninstall(remove_data=True)
        self.assertFalse(os.path.exists(self.plist))
        self.assertFalse(os.path.exists(os.path.join(self.home, ".tito")))
        binned = os.path.join(self.bin, "Tito working files")
        self.assertTrue(os.path.isdir(os.path.join(binned, "repos", "acme-api")), "everything can be put back")
        self.assertTrue(any(n.startswith(removal.LABEL + ".removed-") for n in os.listdir(binned)),
                        "the background-item file goes to the Bin with the rest")
        self.assertTrue(os.path.isdir(self.meetings), "meetings are never touched")

    def test_when_the_bin_refuses_the_working_files_stay_where_they_are(self):
        self.run_uninstall(remove_data=True, trash=self.fake_trash(works=False))
        self.assertTrue(os.path.isdir(os.path.join(self.home, ".tito", "repos", "acme-api")))
        self.assertFalse(os.path.exists(self.plist), "the helper still stops starting")
        self.assertEqual(self.events, ["agents closed", "stopped", "exit"])

    def test_a_tito_folder_that_is_a_link_moves_as_a_link(self):
        elsewhere = os.path.join(self.tmp.name, "elsewhere")
        os.makedirs(os.path.join(elsewhere, "keep"))
        os.rename(os.path.join(self.home, ".tito"), os.path.join(self.tmp.name, "old-tito"))
        os.symlink(elsewhere, os.path.join(self.home, ".tito"))
        removal.move_working_files_to_bin(self.home, self.app, lambda m: None, trash=self.fake_trash())
        self.assertFalse(os.path.lexists(os.path.join(self.home, ".tito")))
        self.assertTrue(os.path.islink(os.path.join(self.bin, "Tito working files")))
        self.assertTrue(os.path.isdir(os.path.join(elsewhere, "keep")))

    def test_a_folder_already_named_like_it_in_home_is_left_alone(self):
        mine = os.path.join(self.home, "Tito working files")
        os.makedirs(mine)
        removal.move_working_files_to_bin(self.home, self.app, lambda m: None, trash=self.fake_trash())
        self.assertTrue(os.path.isdir(mine))
        self.assertTrue(os.path.isdir(os.path.join(self.bin, "Tito working files 2")))

    def test_nothing_in_removal_deletes(self):
        with open(removal.__file__) as f:
            code = f.read()
        for call in ("os.remove(", "os.unlink(", "rmtree(", "os.rmdir("):
            self.assertNotIn(call, code)


if __name__ == "__main__":
    unittest.main()
