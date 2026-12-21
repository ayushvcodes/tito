"""Adapters installed with pnpm (adapters.py) and agent homes emptied before each start."""
import os
import tempfile
import unittest
from unittest import mock

import adapters
import agent_runner
import agents
import sandbox


class AdapterTests(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.mkdtemp()

    NPM = [p for p, spec in agents.PROVIDERS.items() if spec.get("npm")]

    def test_each_providers_project_turns_on_pnpms_supply_chain_settings(self):
        self.assertEqual(sorted(self.NPM), sorted(os.listdir(adapters.SOURCES)))
        for provider in self.NPM:
            with open(os.path.join(adapters.source(provider), "pnpm-workspace.yaml")) as f:
                text = f.read()
            for setting in ("minimumReleaseAge:", "strictDepBuilds: true", "blockExoticSubdeps: true",
                            "trustPolicy: no-downgrade"):
                self.assertIn(setting, text, provider)
            if "allowBuilds:" in text:
                self.assertNotIn(": true", text.split("allowBuilds:")[1], "no install script may run: " + provider)

    def test_each_pinned_adapter_is_in_its_own_lockfile_at_that_version(self):
        for provider in self.NPM:
            with open(os.path.join(adapters.source(provider), "pnpm-lock.yaml")) as f:
                lock = f.read()
            name, version = agents.PROVIDERS[provider]["npm"].rsplit("@", 1)
            self.assertIn("{}@{}".format(name, version), lock, provider)

    def test_nothing_counts_as_installed_until_this_lockfile_is(self):
        self.assertFalse(adapters.installed(self.home, "codex"))
        os.makedirs(adapters.folder(self.home, "codex"))
        with open(os.path.join(adapters.folder(self.home, "codex"), adapters.STAMP), "w") as f:
            f.write("an older lockfile")
        self.assertFalse(adapters.installed(self.home, "codex"))
        with open(os.path.join(adapters.folder(self.home, "codex"), adapters.STAMP), "w") as f:
            f.write(adapters.fingerprint("codex"))
        self.assertTrue(adapters.installed(self.home, "codex"))
        self.assertFalse(adapters.installed(self.home, "gemini"), "only the chosen provider is installed")

    def test_without_pnpm_the_problem_says_how_to_get_it(self):
        with mock.patch.object(adapters, "pnpm_path", return_value=None):
            self.assertEqual(adapters.ensure(self.home, "codex", None, lambda m: None), adapters.PNPM_MISSING)
            with mock.patch.object(agents, "node_bin_dir", return_value="/usr/bin"):
                command, problem = agents.command_for("codex", self.home)
        self.assertIsNone(command)
        self.assertIn("pnpm", problem)

    def test_what_an_agent_still_needs_is_named_for_the_app(self):
        # Clean-account test, 21 Dec: the app turns "node" and "pnpm" into a download and a command.
        with mock.patch.object(agents, "node_bin_dir", return_value=None):
            self.assertEqual(agents.install_needs("codex", self.home), "node")
        with mock.patch.object(agents, "node_bin_dir", return_value="/usr/bin"), \
             mock.patch.object(adapters, "pnpm_path", return_value=None), \
             mock.patch.object(adapters, "installed", return_value=False):
            self.assertEqual(agents.install_needs("codex", self.home), "pnpm")
        with mock.patch.object(agents, "node_bin_dir", return_value="/usr/bin"), \
             mock.patch.object(adapters, "installed", return_value=True):
            self.assertIsNone(agents.install_needs("codex", self.home))
        self.assertIsNone(agents.install_needs(agents.DIRECT, self.home), "Claude Code on your plan needs neither")

    def test_each_requirement_is_reported_on_its_own(self):
        # Clean-account test, 21 Dec: setup shows Node.js, pnpm and the connector as separate checks.
        runner = agent_runner.Runner(self.home, "/b", "/c", os.path.join(self.home, "agents.json"), lambda m: None)
        with mock.patch.object(agents, "node_bin_dir", return_value=None), \
             mock.patch.object(adapters, "pnpm_path", return_value=None), \
             mock.patch.object(adapters, "installed", return_value=False):
            self.assertEqual(runner.requirements("openrouter", {}), {"node": False, "pnpm": False, "connector": "missing"})
            self.assertEqual(runner.requirements("openrouter", {"installing": True})["connector"], "installing")
        with mock.patch.object(agents, "node_bin_dir", return_value="/usr/local/bin"), \
             mock.patch.object(adapters, "pnpm_path", return_value=None), \
             mock.patch.object(adapters, "installed", return_value=True):
            self.assertEqual(runner.requirements("openrouter", {}), {"node": True, "pnpm": True, "connector": "installed"})
        self.assertIsNone(runner.requirements(agents.DIRECT, {}), "Claude Code on your plan has its own checks")

    def test_programs_start_from_the_installed_folder_never_npx(self):
        with mock.patch.object(adapters, "installed", return_value=True), \
             mock.patch.object(agents, "node_bin_dir", return_value="/usr/bin"):
            command, _ = agents.command_for("claude", self.home)
            self.assertEqual(command[0], os.path.join(self.home, ".tito/adapters/claude/node_modules/.bin/claude-agent-acp"))
            command, _ = agents.command_for("openrouter", self.home)
            self.assertTrue(command[0].endswith("/bin/opencode") and "/adapters/openrouter/node_modules/opencode-darwin-" in command[0])
            self.assertEqual(command[1:], ["acp"])


class AgentHomeTests(unittest.TestCase):
    def test_an_agent_home_is_emptied_before_a_start(self):
        home = os.path.join(tempfile.mkdtemp(), "codex")
        os.makedirs(os.path.join(home, ".config", "opencode"))
        open(os.path.join(home, ".config", "opencode", "opencode.json"), "w").close()
        outside = tempfile.mkdtemp()
        open(os.path.join(outside, "keep.txt"), "w").close()
        os.symlink(outside, os.path.join(home, "link"))
        sandbox.reset_agent_home(home)
        self.assertEqual(os.listdir(home), [])
        self.assertTrue(os.path.exists(os.path.join(outside, "keep.txt")), "a link inside is removed, not followed")

    def test_a_link_in_place_of_the_home_is_refused(self):
        root = tempfile.mkdtemp()
        os.symlink(tempfile.mkdtemp(), os.path.join(root, "codex"))
        with self.assertRaises(RuntimeError):
            sandbox.reset_agent_home(os.path.join(root, "codex"))


if __name__ == "__main__":
    unittest.main()
