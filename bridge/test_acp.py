"""Tests for the ACP client, against a pretend agent (fake_acp_agent.py)."""
import os
import sys
import tempfile
import unittest

import subprocess

import acp_client
import agents
import indexer
import sandbox

HERE = os.path.dirname(os.path.abspath(__file__))


class AcpClientTests(unittest.TestCase):
    def setUp(self):
        self.repos = tempfile.mkdtemp()
        self.file = os.path.join(self.repos, "client.ts")
        with open(self.file, "w") as f:
            f.write("retry()\n" * 3)
        self.agent = acp_client.AcpAgent([sys.executable, os.path.join(HERE, "testdata", "fake_acp_agent.py")],
                                         read_roots=[self.repos], log=lambda _: None)
        self.agent.start(timeout=10)

    def tearDown(self):
        self.agent.close()

    def test_a_question_streams_its_answer_and_tito_only_reads_inside_its_copies(self):
        session = self.agent.new_session(self.repos)
        self.assertEqual(acp_client.models_offered(session), [("fake-small", "Fake Small"), ("fake-large", "Fake Large")])
        self.assertEqual(self.agent.set_model(session["sessionId"], session, "large"), "fake-large")
        seen = []
        turn, result = self.agent.prompt(session["sessionId"], "q|" + self.file, on_update=lambda t: seen.append(t.text))
        self.assertEqual(result["stopReason"], "end_turn")
        # Narration before the tool call is dropped; the answer is the last message.
        self.assertTrue(turn.text.startswith("Matches (fake-large): read 24 chars inside"))
        self.assertIn("outside refused: True", turn.text)
        self.assertIn("edit answer: no", turn.text)
        self.assertEqual(turn.refused, ["Edit client.ts"])
        self.assertEqual(turn.cost, {"amount": 0.0042, "currency": "USD"})
        self.assertEqual(result["usage"]["inputTokens"], 1000)
        self.assertGreater(len(seen), 5, "the answer arrived in pieces")

    def test_a_permission_with_no_reject_option_is_cancelled_not_approved(self):
        out = acp_client.refuse({"options": [{"optionId": "y", "kind": "allow_once"}]}, None, lambda _: None)
        self.assertEqual(out, {"outcome": {"outcome": "cancelled"}})

    def test_a_dead_agent_fails_fast(self):
        self.agent.close()
        with self.assertRaises(acp_client.AcpError):
            self.agent.new_session(self.repos)


class SandboxTests(unittest.TestCase):
    def test_an_api_key_agent_may_write_only_its_own_home_and_temp(self):
        text = sandbox.agent_profile("/Users/x", "gemini", temp=["/private/tmp"])
        self.assertIn("(deny file-write*)", text)
        self.assertIn('(subpath "/Users/x/.tito/agent-home/gemini")', text)
        self.assertIn('(subpath "/private/tmp")', text)
        for gone in ('"/Users/x/.config"', '"/Users/x/.claude"', '"/Users/x/.tito/agent"', '(subpath "/Users/x")'):
            self.assertNotIn(gone, text)
        self.assertIn('(deny process-exec (literal "/usr/bin/security"))', text)

    def test_claude_through_the_subscription_keeps_its_state_but_not_its_settings(self):
        text = sandbox.direct_profile("/Users/x", temp=[])
        self.assertIn('(subpath "/Users/x/.claude")', text)
        self.assertIn('(regex #"^/Users/x/\\.claude\\.json(\\.tmp\\..*)?$")', text)
        # Denied after the allow list: the last matching rule wins.
        self.assertGreater(text.index('(deny file-write* (subpath "/Users/x/.claude/settings.json"))'),
                           text.index("(allow file-write*"))
        self.assertNotIn("security", text, "its sign-in is in the Keychain")

    def test_no_agent_reads_the_folders_macos_protects(self):
        for text in (sandbox.agent_profile("/Users/x", "gemini", temp=[]), sandbox.direct_profile("/Users/x", temp=[])):
            for folder in ("Documents", "Desktop", "Downloads", "Library/Mobile Documents"):
                self.assertIn('(subpath "/Users/x/{}")'.format(folder), text)
            self.assertIn("(deny file-read*", text)
            self.assertNotIn('(subpath "/Users/x/.tito/repos")', text.split("(deny file-read*")[1].split(")\n")[0])

    def test_the_rules_go_in_as_text_and_an_agent_needs_the_sandbox(self):
        wrapped = sandbox.wrap(["opencode", "acp"], "(version 1)")
        self.assertEqual(wrapped, [sandbox.SANDBOX_EXEC, "-p", "(version 1)", "opencode", "acp"])
        saved = sandbox.SANDBOX_EXEC
        sandbox.SANDBOX_EXEC = "/nonexistent/sandbox-exec"
        try:
            with self.assertRaises(RuntimeError):
                sandbox.wrap(["opencode", "acp"], "(version 1)")
            self.assertEqual(sandbox.wrap(["claude"], "(version 1)", required=False), ["claude"])
        finally:
            sandbox.SANDBOX_EXEC = saved

    def test_an_agent_gets_its_own_home_and_still_finds_the_copies(self):
        env = agents.environment("gemini", "k", "/Users/x", "/b", own_home="/Users/x/.tito/agent-home/gemini")
        self.assertEqual(env["HOME"], "/Users/x/.tito/agent-home/gemini")
        self.assertTrue(env["XDG_CONFIG_HOME"].startswith(env["HOME"]))
        self.assertEqual(env.get("TITO_COPIES", "/Users/x/.tito/repos"), os.environ.get("TITO_COPIES", "/Users/x/.tito/repos"))
        self.assertEqual(env["GEMINI_API_KEY"], "k")


@unittest.skipUnless(sandbox.available(), "needs macOS sandbox-exec")
class NotesSandboxOnThisMacTests(unittest.TestCase):
    """Notes (10 Dec): whatever the meeting tells the agent, nothing in the home folder is readable
    but what the agent needs to start. Under the real sandbox-exec, in a pretend home folder."""

    def setUp(self):
        self.home = os.path.realpath(tempfile.mkdtemp())
        for path, text in ((".ssh/id_rsa", "SECRET"), (".tito/repos/api/README.md", "code"), (".zshrc", "rc"),
                           (".claude/.credentials.json", "c"), (".local/bin/claude", "x"),
                           (".tito/agent-home/gemini-notes/.gemini/settings.json", "{}"),
                           (".tito/adapters/gemini/node_modules/x.js", "js"),
                           (".nvm/versions/node/v22.0.0/bin/node", "node"), ("Library/Caches/other-app/c", "c")):
            full = os.path.join(self.home, path)
            os.makedirs(os.path.dirname(full), exist_ok=True)
            with open(full, "w") as f:
                f.write(text)

    def reads(self, profile, relative):
        done = subprocess.run([sandbox.SANDBOX_EXEC, "-p", profile, "/bin/cat", os.path.join(self.home, relative)],
                              capture_output=True, text=True)
        return done.returncode == 0

    def test_claude_writing_notes_reads_only_its_own_files(self):
        profile = sandbox.direct_notes_profile(self.home, os.path.join(self.home, ".local/bin/claude"), temp=[])
        self.assertTrue(self.reads(profile, ".claude/.credentials.json"))
        self.assertTrue(self.reads(profile, ".local/bin/claude"))
        for secret in (".ssh/id_rsa", ".tito/repos/api/README.md", ".zshrc", "Library/Caches/other-app/c"):
            self.assertFalse(self.reads(profile, secret), secret)

    def test_an_agent_writing_notes_reads_only_its_notes_home_install_and_node(self):
        profile = sandbox.agent_notes_profile(self.home, "gemini", temp=[],
                                              programs=[os.path.join(self.home, ".nvm/versions/node/v22.0.0/bin/node")])
        self.assertTrue(self.reads(profile, ".tito/agent-home/gemini-notes/.gemini/settings.json"))
        self.assertTrue(self.reads(profile, ".tito/adapters/gemini/node_modules/x.js"))
        self.assertTrue(self.reads(profile, ".nvm/versions/node/v22.0.0/bin/node"))
        for secret in (".ssh/id_rsa", ".tito/repos/api/README.md", ".zshrc", ".claude/.credentials.json"):
            self.assertFalse(self.reads(profile, secret), secret)

    def test_notes_work_with_node_from_the_installer_or_homebrew(self):
        # Clean-account test, 21 Dec: with Node.js outside the home folder, every API-key agent's
        # notes failed with "'<' not supported between instances of 'NoneType' and 'str'".
        agent = os.path.join(self.home, ".tito/adapters/gemini/node_modules/.bin/gemini")
        for node in ("/usr/local/bin/node", "/opt/homebrew/bin/node", None):
            profile = sandbox.agent_notes_profile(self.home, "gemini", temp=[], programs=[agent, node])
            self.assertTrue(self.reads(profile, ".tito/adapters/gemini/node_modules/x.js"), node)
            self.assertFalse(self.reads(profile, ".ssh/id_rsa"), node)

    def test_the_question_rules_are_unchanged(self):
        self.assertTrue(self.reads(sandbox.direct_profile(self.home, temp=[]), ".tito/repos/api/README.md"))


class NotesCommandTests(unittest.TestCase):
    def test_claude_writing_notes_has_no_tools_and_the_locked_rules(self):
        import tito_bridge
        command = tito_bridge.direct_command("sonnet", "/w", locked=True)
        i = command.index("--tools")
        self.assertEqual(command[i + 1], "", "no tools at all")
        self.assertNotIn("Read,Grep,Glob,Bash", command)
        profile = command[command.index("-p") + 1]
        self.assertIn('(deny file-read* (subpath "{}"))'.format(os.path.realpath(os.path.expanduser("~"))), profile)
        question = tito_bridge.direct_command("sonnet", "/w")
        self.assertEqual(question[question.index("--tools") + 1], "Read,Grep,Glob,Bash")

    def test_each_notes_run_gets_a_new_empty_private_folder(self):
        # Security audit, 11 Dec: one fixed folder, never emptied, carried files between runs.
        first, second = sandbox.notes_folder(), sandbox.notes_folder()
        try:
            self.assertNotEqual(first, second)
            home = os.path.realpath(os.path.expanduser("~")) + os.sep
            for folder in (first, second):
                self.assertFalse(os.path.realpath(folder).startswith(home))
                self.assertEqual(os.listdir(folder), [])
                self.assertEqual(os.stat(folder).st_mode & 0o777, 0o700)
            open(os.path.join(first, "AGENTS.md"), "w").close()
            sandbox.done_with_notes_folder(first)
            self.assertFalse(os.path.exists(first))
        finally:
            sandbox.done_with_notes_folder(first)
            sandbox.done_with_notes_folder(second)

    def test_a_notes_run_removes_its_folder_afterwards(self):
        import tito_bridge
        seen = []
        real = tito_bridge._stream_ask
        tito_bridge._stream_ask = lambda prompt, on_update, folder, locked: seen.append((folder, locked, os.path.isdir(folder)))
        try:
            tito_bridge.stream_ask("p", lambda s: None, locked=True)
            tito_bridge.stream_ask("p", lambda s: None)
        finally:
            tito_bridge._stream_ask = real
        (notes, locked, existed), (question, unlocked, _) = seen
        self.assertTrue(locked and existed)
        self.assertFalse(os.path.exists(notes))
        self.assertEqual((question, unlocked), (tito_bridge.COPIES, False))


@unittest.skipUnless(sandbox.available(), "needs macOS sandbox-exec")
class SandboxOnThisMacTests(unittest.TestCase):
    """The rules under the real sandbox-exec, in a pretend home folder."""

    def setUp(self):
        self.home = os.path.realpath(tempfile.mkdtemp())

    def run_in(self, profile, *command):
        return subprocess.run([sandbox.SANDBOX_EXEC, "-p", profile, *command], capture_output=True, text=True).returncode

    def touch(self, profile, relative):
        path = os.path.join(self.home, relative)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        return self.run_in(profile, "/usr/bin/touch", path) == 0

    def test_an_agent_writes_its_own_home_and_nothing_else(self):
        profile = sandbox.agent_profile(self.home, "gemini", temp=[])
        self.assertTrue(self.touch(profile, ".tito/agent-home/gemini/.gemini/settings.json"))
        self.assertFalse(self.touch(profile, "notes.txt"))
        self.assertFalse(self.touch(profile, ".config/git/config"))
        self.assertFalse(self.touch(profile, ".tito/repos/api/README.md"))
        self.assertFalse(self.touch(profile, ".tito/agent-home/codex/.codex/config.toml"), "another agent's home")
        self.assertNotEqual(self.run_in(profile, "/usr/bin/security", "list-keychains"), 0)

    def test_claude_through_the_subscription_writes_its_state_only(self):
        profile = sandbox.direct_profile(self.home, temp=[])
        self.assertTrue(self.touch(profile, ".claude/projects/x.jsonl"))
        self.assertTrue(self.touch(profile, ".claude.json"))
        self.assertTrue(self.touch(profile, ".claude.json.tmp.123"))
        self.assertFalse(self.touch(profile, ".claude.jsonEVIL"))
        self.assertFalse(self.touch(profile, ".claude/settings.json"))
        self.assertFalse(self.touch(profile, ".claude/hooks/run.sh"))
        self.assertFalse(self.touch(profile, ".config/git/config"))


    def test_no_agent_reads_documents_but_both_read_the_copies(self):
        os.makedirs(os.path.join(self.home, "Documents", "code"))
        os.makedirs(os.path.join(self.home, ".tito", "repos", "api"))
        for profile in (sandbox.agent_profile(self.home, "gemini", temp=[]), sandbox.direct_profile(self.home, temp=[])):
            self.assertNotEqual(self.run_in(profile, "/bin/ls", os.path.join(self.home, "Documents", "code")), 0)
            self.assertEqual(self.run_in(profile, "/bin/ls", os.path.join(self.home, ".tito", "repos", "api")), 0)


class FolderAccessTests(unittest.TestCase):
    def test_ok_missing_and_blocked(self):
        root = os.path.realpath(tempfile.mkdtemp())
        self.assertEqual(indexer.folder_access(root), "ok")
        self.assertEqual(indexer.folder_access(os.path.join(root, "nope")), "missing")
        locked = os.path.join(root, "locked")
        os.makedirs(locked)
        os.chmod(locked, 0)
        try:
            self.assertEqual(indexer.folder_access(locked), "blocked")
        finally:
            os.chmod(locked, 0o755)


class IndexerGitTests(unittest.TestCase):
    def test_git_config_cannot_make_the_indexer_run_a_program(self):
        repo = os.path.realpath(tempfile.mkdtemp())
        marker = os.path.join(repo, "..", os.path.basename(repo) + "-ran")
        script = os.path.join(repo, "..", os.path.basename(repo) + "-monitor.sh")
        with open(script, "w") as f:
            f.write("#!/bin/sh\ntouch '{}'\n".format(marker))
        os.chmod(script, 0o755)
        subprocess.run(["git", "init", "-q", repo], check=True)
        subprocess.run(["git", "-C", repo, "config", "core.fsmonitor", script], check=True)
        indexer.git("status", cwd=repo)
        self.assertFalse(os.path.exists(marker))


if __name__ == "__main__":
    unittest.main()
