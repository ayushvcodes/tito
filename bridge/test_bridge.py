"""Tests for the bridge's pure parts. Run: python3 -m unittest discover -s bridge"""
import json
import time
import os
import unittest

import config
import indexer
import prompts
import stream
import tempfile
import datetime
import usage
import prices
import decimal


class DiscoverTests(unittest.TestCase):
    """Repos in the folder and one level down; the same cases as TitoCore's RepoScanTests."""

    def make(self, root, path, url=None):
        folder = os.path.join(root, path)
        os.makedirs(folder)
        indexer.git("init", "-q", cwd=folder)
        if url:
            indexer.git("remote", "add", "origin", url, cwd=folder)

    def test_finds_repos_at_the_top_and_one_level_down(self):
        with tempfile.TemporaryDirectory() as root:
            self.make(root, "api", "https://github.com/acme/api.git")
            self.make(root, "work/web", "git@github.com:acme/web.git")
            self.make(root, "work/deep/too-far", "https://github.com/acme/too-far.git")
            self.make(root, "api/vendored", "https://github.com/acme/vendored.git")
            self.make(root, ".hidden", "https://github.com/acme/hidden.git")
            self.make(root, "local-only")
            found = indexer.discover(root)
            self.assertEqual(sorted(found), ["acme/api", "acme/web"])
            self.assertEqual(found["acme/web"], os.path.join(root, "work", "web"))


class RepoGroupingTests(unittest.TestCase):
    def test_slug_from_https_and_ssh_urls(self):
        self.assertEqual(indexer.slug_from_url("https://github.com/acme-co/acme-mobile.git"), "acme-co/acme-mobile")
        self.assertEqual(indexer.slug_from_url("git@github.com:acme-co/acme-mobile.git"), "acme-co/acme-mobile")
        self.assertEqual(indexer.slug_from_url("https://github.com/acme-co/acme-mobile"), "acme-co/acme-mobile")
        self.assertIsNone(indexer.slug_from_url("https://gitlab.com/x/y.git"))

    def test_many_clones_of_one_repo_become_one_entry(self):
        found = [
            ("/w/2-acme-platform", "acme-co/acme-platform"),
            ("/w/1-acme-platform", "acme-co/acme-platform"),
            ("/w/acme-web-1", "acme-co/acme-web"),
            ("/w/app-rules", "acme-co/acme-web"),
        ]
        repos = indexer.group_clones(found)
        self.assertEqual(sorted(repos), ["acme-co/acme-platform", "acme-co/acme-web"])
        # The source clone is picked predictably: an exact name match, else the first by path.
        self.assertEqual(repos["acme-co/acme-platform"], "/w/1-acme-platform")
        self.assertEqual(repos["acme-co/acme-web"], "/w/acme-web-1")

    def test_a_folder_named_exactly_like_the_repo_wins(self):
        found = [("/w/a-acme-mobile", "acme-co/acme-mobile"), ("/w/acme-mobile", "acme-co/acme-mobile")]
        self.assertEqual(indexer.group_clones(found)["acme-co/acme-mobile"], "/w/acme-mobile")


class IndexOutputTests(unittest.TestCase):
    def test_the_trailing_json_block_gives_aliases_and_one_line(self):
        text = "# acme-web\n\nThe web app.\n\n```json\n{\"aliases\": [\"Harbor\", \"CartRunner\"], \"oneLine\": \"The CartRunner web app.\"}\n```\n"
        markdown, meta = prompts.parse_index_output(text)
        self.assertEqual(meta["aliases"], ["Harbor", "CartRunner"])
        self.assertEqual(meta["oneLine"], "The CartRunner web app.")
        self.assertTrue(markdown.startswith("# acme-web"))
        self.assertNotIn("```json", markdown)

    def test_missing_json_block_still_keeps_the_markdown(self):
        markdown, meta = prompts.parse_index_output("# repo\n\nNo block here.")
        self.assertEqual(markdown, "# repo\n\nNo block here.")
        self.assertEqual(meta, {"aliases": [], "oneLine": ""})

    def test_only_the_last_json_block_counts(self):
        text = "```json\n{\"aliases\": [\"old\"]}\n```\nmore\n```json\n{\"aliases\": [\"new\"], \"oneLine\": \"x\"}\n```"
        _, meta = prompts.parse_index_output(text)
        self.assertEqual(meta["aliases"], ["new"])


class EntryCompletenessTests(unittest.TestCase):
    full = ("# repo\n\n## What people call it\nx\n\n## What it holds\nx\n\n## Architecture\nx\n\n"
            "## Last 20 key decisions\n- **#1** (2026-11-01) x\n")

    def test_a_full_entry_is_complete(self):
        self.assertTrue(prompts.entry_is_complete(self.full, {"aliases": ["x"], "oneLine": "A repo."}))

    # Seen 25 Nov 2026: the agent stopped to ask for permission and its question was saved as the entry.
    def test_a_reply_that_asks_instead_of_answering_is_rejected(self):
        reply = "I haven't written the index entry yet. Tell me if you want me to write it."
        self.assertFalse(prompts.entry_is_complete(reply, {"aliases": ["mockups"], "oneLine": "Mocks."}))

    def test_an_entry_without_a_one_line_summary_is_rejected(self):
        self.assertFalse(prompts.entry_is_complete(self.full, {"aliases": [], "oneLine": ""}))

    def test_the_agent_runs_locked_down(self):
        # Restricted mode, one command (tito-git), no settings files, no MCP servers.
        import tito_bridge
        self.assertIn("--restricted", tito_bridge.LOCKDOWN)
        self.assertEqual(tito_bridge.ALLOWED_TOOLS, ["Read", "Grep", "Glob", "Bash(tito-git:*)"])
        self.assertFalse(any(t.startswith("Bash(git") for t in tito_bridge.ALLOWED_TOOLS))

    def test_answers_lead_with_a_headline_and_a_check_with_its_verdict(self):
        # The app shows the first line as the answer's headline, and reads a Check's verdict from it.
        p = prompts.ask_prompt({"kind": "check"}, overview="")
        self.assertIn("Start with one plain line", p)
        self.assertIn("Matches, Doesn't match, Partly matches", p)

    def test_prompts_say_nobody_can_answer_questions(self):
        self.assertIn("Nobody can reply", prompts.index_prompt("r", "o/r", "dev", "abc", [], ""))
        self.assertIn("Nobody can reply", prompts.ask_prompt({"kind": "explain"}, overview=""))

    def test_notes_are_written_from_the_whole_transcript_without_reading_code(self):
        p = prompts.ask_prompt({"kind": "notes", "context": "Standup, 12:04 long", "names": "Priya, Arjun Mehta",
                                "selected": "[0:05] Call: We ship the billing sync on Friday."}, overview="| acme-api |")
        self.assertIn("We ship the billing sync on Friday.", p)
        self.assertIn("Standup, 12:04 long", p)
        self.assertIn("| acme-api |", p)
        self.assertIn("Names of people they work with: Priya, Arjun Mehta", p)
        self.assertIn("is a different person: keep\n  it as heard", p)
        self.assertIn("Don't read any\nfiles or run any commands", p)
        for part in ("**Who was there**", "**Overall**", "**Decisions**", "**Action items**", "**Open questions**", "**Names to check**"):
            self.assertIn(part, p)
        self.assertIn('Call them "you"', p)
        self.assertNotIn("Selected lines:", p, "not the question template")

    def test_notes_grow_with_the_meeting(self):
        self.assertEqual(prompts.notes_length(100), 150)
        self.assertEqual(prompts.notes_length(7658), 1200, "the 6:40 meeting on 9 Dec")
        self.assertEqual(prompts.notes_length(5500), 1000)
        self.assertEqual(prompts.notes_length(100000), 1200)
        self.assertIn("about 1000 words", prompts.ask_prompt({"kind": "notes", "selected": " ".join(["w"] * 5500)}, overview=""))


class ConfigTests(unittest.TestCase):
    def test_defaults_when_the_app_has_written_nothing(self):
        cfg = config.load({}, home="/Users/x")
        self.assertEqual(cfg["workspace"], "/Users/x/Developer")
        self.assertEqual(cfg["askModel"], "sonnet")
        self.assertEqual(cfg["refreshMinutes"], 30)

    def test_settings_from_the_app_win_and_bad_values_fall_back(self):
        cfg = config.load({"workspace": "/w", "askModel": "haiku", "refreshMinutes": "soon"}, home="/Users/x")
        self.assertEqual(cfg["workspace"], "/w")
        self.assertEqual(cfg["askModel"], "haiku")
        self.assertEqual(cfg["refreshMinutes"], 30)

    def test_the_pipeline_window_defaults_to_14_days_and_rolls(self):
        self.assertEqual(config.load({}, home="/h")["pipelineDays"], 14)
        self.assertEqual(config.load({"pipelineDays": 30}, home="/h")["pipelineDays"], 30)
        self.assertEqual(config.load({"pipelineDays": 0}, home="/h")["pipelineDays"], 1)

    def test_refresh_never_runs_more_often_than_every_five_minutes(self):
        self.assertEqual(config.load({"refreshMinutes": 1}, home="/h")["refreshMinutes"], 5)


class AppOpenTests(unittest.TestCase):
    def test_the_index_refreshes_only_while_tito_was_open_recently(self):
        self.assertTrue(config.app_recently_open({"at": 1000}, now=1500))
        self.assertFalse(config.app_recently_open({"at": 1000}, now=1700))
        self.assertFalse(config.app_recently_open({}, now=1000))


class ClaudeStateTests(unittest.TestCase):
    def test_sign_in_problems_are_told_apart_from_other_failures(self):
        self.assertEqual(prompts.classify_failure("Invalid API key · Please run /login"), "signedOut")
        self.assertEqual(prompts.classify_failure("OAuth token has expired. Please run /login."), "signedOut")
        self.assertEqual(prompts.classify_failure("claude exited 1: something else"), "error")


class RefreshSelectionTests(unittest.TestCase):
    def test_a_repo_is_reindexed_only_when_dev_moved_unless_forced(self):
        state = {"acme-mobile": {"sha": "abc"}}
        entries = {"acme-mobile": {}}
        self.assertFalse(indexer.needs_index("acme-mobile", "abc", state, entries, force=False))
        self.assertTrue(indexer.needs_index("acme-mobile", "def", state, entries, force=False))
        self.assertTrue(indexer.needs_index("acme-mobile", "abc", state, entries, force=True))
        self.assertTrue(indexer.needs_index("new-repo", "abc", state, entries, force=False))

    def test_refresh_now_for_one_repo_touches_only_that_repo(self):
        repos = {"o/acme-mobile": "/w/acme-mobile", "o/acme-web": "/w/acme-web-1"}
        self.assertEqual(indexer.select(repos, only="acme-mobile"), {"o/acme-mobile": "/w/acme-mobile"})
        self.assertEqual(indexer.select(repos, only=None), repos)


class DiscoveryFallbackTests(unittest.TestCase):
    # Seen 26 Nov: in the background, macOS refuses ~/Documents ("Operation not permitted") and
    # gives no prompt. The private copies in ~/.tito/repos already know their GitHub repos.
    def test_private_copies_stand_in_for_the_workspace(self):
        found = [("/c/acme-mobile", "https://github.com/acme-co/acme-mobile.git"),
                 ("/c/stray", "https://gitlab.com/x/y.git")]
        self.assertEqual(indexer.repos_from_copies(found), {"acme-co/acme-mobile": "/c/acme-mobile"})

    def test_a_refused_workspace_falls_back_to_the_copies(self):
        def refused():
            raise PermissionError(1, "Operation not permitted")
        repos, note = indexer.discover_or_fallback(refused, lambda: {"o/a": "/c/a"})
        self.assertEqual(repos, {"o/a": "/c/a"})
        self.assertIn("using the 1 repos", note)
        repos, note = indexer.discover_or_fallback(lambda: {"o/b": "/w/b"}, lambda: {"o/a": "/c/a"})
        self.assertEqual(repos, {"o/b": "/w/b"})
        self.assertIsNone(note)


class PrivateFolderTests(unittest.TestCase):
    # 21 Dec: ~/.tito was readable by every account on the Mac, transcripts and a key in passing.
    def test_the_tito_folder_is_readable_only_by_you(self):
        import stat
        import tempfile
        root = tempfile.mkdtemp()
        new = os.path.join(root, "new", ".tito")
        config.make_private(new)
        self.assertEqual(stat.S_IMODE(os.stat(new).st_mode), 0o700, "a new one starts private")
        old = os.path.join(root, ".tito")
        os.makedirs(old)
        os.chmod(old, 0o755)
        config.make_private(old)
        self.assertEqual(stat.S_IMODE(os.stat(old).st_mode), 0o700, "an existing one is made private")
        elsewhere = os.path.join(root, "elsewhere")
        os.makedirs(elsewhere)
        os.chmod(elsewhere, 0o755)
        link = os.path.join(root, "linked", ".tito")
        os.makedirs(os.path.dirname(link))
        os.symlink(elsewhere, link)
        said = []
        config.make_private(link, said.append)
        self.assertEqual(stat.S_IMODE(os.stat(elsewhere).st_mode), 0o755, "a link's target is left alone")
        self.assertIn("is a link", said[0])


class FoundButSkippedTests(unittest.TestCase):
    # Clean-account test, 21 Dec: slugify was found, but skipped every refresh because OpenRouter
    # had no model, and setup said "No GitHub repos found".
    def test_a_found_repo_and_why_it_was_skipped_are_kept_for_setup(self):
        import tempfile
        from unittest import mock
        root = tempfile.mkdtemp()
        def run_claude(prompt, cwd, purpose):
            raise RuntimeError("Pick a model for OpenRouter in Tito's Settings › Answers first.")
        ix = indexer.Indexer("/w", os.path.join(root, "copies"), os.path.join(root, "index"), run_claude, lambda m: None)
        with mock.patch.object(indexer, "discover_or_fallback", return_value=({"sindresorhus/slugify": "/w/slugify"}, None)), \
             mock.patch.object(indexer, "folder_access", return_value="ok"), \
             mock.patch.object(indexer.Indexer, "ensure_copy", return_value=(os.path.join(root, "copies", "slugify"), "main", "abc1234")), \
             mock.patch.object(indexer.Indexer, "merged_prs", return_value=[]), \
             mock.patch.object(indexer.Indexer, "commit_info", return_value=("", "")):
            ix.refresh()
        self.assertEqual(ix.found, ["slugify"])
        self.assertIn("Pick a model", ix.skip_reason)
        self.assertEqual(ix.entries(), [])


class CommitFieldTests(unittest.TestCase):
    def test_an_entry_records_the_commit_its_notes_describe_keeping_everything_else(self):
        entry = {"name": "acme-mobile", "aliases": ["Mobile API"], "oneLine": "x"}
        out = indexer.with_commit(entry, sha="abc123", branch="dev", date="2026-11-25T09:12:00+05:30", subject="Fix")
        self.assertEqual(out["sha"], "abc123")
        self.assertEqual(out["branch"], "dev")
        self.assertEqual(out["commitDate"], "2026-11-25T09:12:00+05:30")
        self.assertEqual(out["commitSubject"], "Fix")
        self.assertEqual(out["aliases"], ["Mobile API"])
        self.assertNotIn("sha", entry, "the original entry must not change")

    def test_entries_without_a_commit_need_one_filled_in(self):
        self.assertTrue(indexer.missing_commit({"name": "a"}))
        self.assertFalse(indexer.missing_commit({"name": "a", "sha": "x", "commitDate": "d"}))


class SharedFolderTests(unittest.TestCase):
    # Seen 26 Nov: the background helper was refused Tito's private folder
    # (~/Library/Containers/...): macOS protects it from other programs and a background
    # process gets no prompt. The shared folder lives where the helper may always go.
    def test_the_shared_folder_is_outside_titos_private_folder(self):
        root = config.shared_root("/Users/x")
        self.assertEqual(root, "/Users/x/.tito/shared")
        self.assertNotIn("Library/Containers", root)


class SingleHelperTests(unittest.TestCase):
    """Two helpers mustn't run at once (one started in Terminal, one installed in the background)."""

    def test_a_fresh_heartbeat_from_another_live_helper_means_step_aside(self):
        status = {"pid": 500, "at": 1000}
        self.assertTrue(config.another_helper_running(status, now=1010, my_pid=600, alive=lambda pid: True))

    def test_a_stale_dead_or_own_heartbeat_is_ignored(self):
        self.assertFalse(config.another_helper_running({"pid": 500, "at": 900}, now=1010, my_pid=600, alive=lambda p: True))
        self.assertFalse(config.another_helper_running({"pid": 500, "at": 1000}, now=1010, my_pid=600, alive=lambda p: False))
        self.assertFalse(config.another_helper_running({"pid": 600, "at": 1000}, now=1010, my_pid=600, alive=lambda p: True))
        self.assertFalse(config.another_helper_running({}, now=1010, my_pid=600, alive=lambda p: True))


class StreamTests(unittest.TestCase):
    """Answers stream in as Claude writes them (asked for 26 Nov: "it should be live and fast")."""

    def ev(self, kind, **kw):
        return {"type": "stream_event", "event": dict(type=kind, **kw)}

    def test_text_builds_up_from_deltas(self):
        s = stream.StreamState()
        s.feed(self.ev("message_start"))
        s.feed(self.ev("content_block_delta", delta={"type": "text_delta", "text": "- **Doesn't"}))
        s.feed(self.ev("content_block_delta", delta={"type": "text_delta", "text": " match.**"}))
        self.assertEqual(s.text, "- **Doesn't match.**")
        self.assertFalse(s.done)

    def test_a_new_message_replaces_the_narration_before_a_tool_call(self):
        s = stream.StreamState()
        s.feed(self.ev("message_start"))
        s.feed(self.ev("content_block_delta", delta={"type": "text_delta", "text": "Let me look."}))
        s.feed(self.ev("content_block_start", content_block={"type": "tool_use", "name": "Grep"}))
        self.assertEqual(s.activity, "Searching the code")
        s.feed(self.ev("message_start"))
        self.assertEqual(s.text, "")
        s.feed(self.ev("content_block_delta", delta={"type": "text_delta", "text": "- Answer"}))
        self.assertEqual(s.text, "- Answer")

    def test_tools_are_described_plainly(self):
        s = stream.StreamState()
        for name, words in [("Read", "Reading a file"), ("Glob", "Searching the code"), ("Bash", "Looking at git history")]:
            s.feed(self.ev("content_block_start", content_block={"type": "tool_use", "name": name}))
            self.assertEqual(s.activity, words)

    def test_the_result_is_final_and_errors_are_reported(self):
        s = stream.StreamState()
        s.feed({"type": "result", "subtype": "success", "is_error": False, "result": "- Final."})
        self.assertTrue(s.done)
        self.assertEqual(s.text, "- Final.")
        self.assertIsNone(s.error)
        bad = stream.StreamState()
        bad.feed({"type": "result", "subtype": "error_during_execution", "is_error": True, "result": "Please run /login"})
        self.assertTrue(bad.done)
        self.assertIn("/login", bad.error)

    def test_unrelated_lines_are_ignored(self):
        s = stream.StreamState()
        s.feed({"type": "system", "subtype": "init"})
        s.feed({"type": "rate_limit_event"})
        self.assertEqual(s.text, "")


class AskPromptTests(unittest.TestCase):
    request = {
        "id": "q1", "kind": "check", "question": None,
        "selected": "Others: The PayLedger sync still calls pay ledger dot com.",
        "context": "Me: Hasn't that moved to the gateway?", "createdAt": 0,
    }

    def test_prompt_carries_the_selection_context_and_overview(self):
        p = prompts.ask_prompt(self.request, overview="| acme-web | Harbor |")
        self.assertIn("The PayLedger sync still calls pay ledger dot com.", p)
        self.assertIn("Hasn't that moved to the gateway?", p)
        self.assertIn("| acme-web | Harbor |", p)

    def test_each_kind_gets_its_own_task(self):
        check = prompts.ask_prompt(self.request, overview="")
        explain = prompts.ask_prompt(dict(self.request, kind="explain"), overview="")
        ask = prompts.ask_prompt(dict(self.request, kind="ask", question="Who owns the sync?"), overview="")
        self.assertIn("Matches", check)
        self.assertIn("which repos", explain.lower())
        self.assertIn("Who owns the sync?", ask)

    def test_prompt_carries_the_work_in_flight_when_there_is_some(self):
        p = prompts.ask_prompt(self.request, overview="", pipeline="Open: acme-web #1066 (draft, into dev) Invoices")
        self.assertIn("Open: acme-web #1066 (draft, into dev) Invoices", p)
        self.assertIn("Pull requests open now", p)
        self.assertNotIn("pull requests open", prompts.ask_prompt(self.request, overview=""))

    def test_prompt_warns_that_names_may_be_misheard(self):
        self.assertIn("misheard", prompts.ask_prompt(self.request, overview=""))


class ClaudeOutputTests(unittest.TestCase):
    def test_result_text_is_read_from_claude_json(self):
        raw = json.dumps({"type": "result", "subtype": "success", "is_error": False, "result": "- It moved to the gateway."})
        self.assertEqual(prompts.result_text(raw), "- It moved to the gateway.")

    def test_an_error_result_raises_with_its_message(self):
        raw = json.dumps({"type": "result", "subtype": "error_max_turns", "is_error": True, "result": "too many turns"})
        with self.assertRaises(RuntimeError) as ctx:
            prompts.result_text(raw)
        self.assertIn("too many turns", str(ctx.exception))


if __name__ == "__main__":
    unittest.main()


class HousekeepingTests(unittest.TestCase):
    def setUp(self):
        import tempfile
        import tito_bridge
        self.tb = tito_bridge
        self.root = tempfile.mkdtemp()
        self.saved = (tito_bridge.ANSWERS, tito_bridge.DONE, tito_bridge.LOG)
        tito_bridge.ANSWERS = os.path.join(self.root, "answers")
        tito_bridge.DONE = os.path.join(self.root, "done")
        tito_bridge.LOG = os.path.join(self.root, "helper.log")
        os.makedirs(tito_bridge.ANSWERS)
        os.makedirs(tito_bridge.DONE)

    def tearDown(self):
        self.tb.ANSWERS, self.tb.DONE, self.tb.LOG = self.saved

    def touch(self, folder, name, age):
        path = os.path.join(folder, name)
        open(path, "w").close()
        t = time.time() - age
        os.utime(path, (t, t))
        return path

    def test_old_answers_and_requests_are_pruned_hourly(self):
        old_answer = self.touch(self.tb.ANSWERS, "a.json", 2 * 86_400)
        new_answer = self.touch(self.tb.ANSWERS, "b.json", 60)
        old_done = self.touch(self.tb.DONE, "c.json", 40 * 86_400)
        week_done = self.touch(self.tb.DONE, "d.json", 7 * 86_400)
        self.tb.last_prune[0] = 0
        self.tb.prune()
        self.assertFalse(os.path.exists(old_answer))
        self.assertTrue(os.path.exists(new_answer))
        self.assertFalse(os.path.exists(old_done))
        self.assertTrue(os.path.exists(week_done))

    def test_an_unreadable_request_is_filed_not_retried(self):
        bad = os.path.join(self.root, "x.json.working")
        with open(bad, "w") as f:
            f.write("{not json")
        self.tb.answer(bad, None)
        self.assertFalse(os.path.exists(bad))
        self.assertTrue(os.path.exists(os.path.join(self.tb.DONE, "unreadable-x.json.working")))

    def test_a_request_whose_id_is_not_a_uuid_is_filed_and_writes_nothing(self):
        # Security review, 8 Dec: the id was joined into the answer path, so "../../x" or an
        # absolute id wrote answer JSON outside answers/.
        bad = [{"id": i, "kind": "ask"} for i in ["../../outside", self.root + "/abs", "x\ntouch /tmp/p"]]
        # And fields of the wrong type, which ended the answer thread, and a non-object.
        uuid = "6F1C2B9A-0000-4000-8000-000000000001"
        bad += [{"id": uuid, "kind": "ask", "selected": 5}, {"id": uuid, "kind": "ask", "context": ["x"]}, ["not", "an", "object"]]
        for request in bad:
            bad_id = request
            path = os.path.join(self.root, "r.json.working")
            with open(path, "w") as f:
                json.dump(request, f)
            self.tb.answer(path, None)
            self.assertFalse(os.path.exists(path), bad_id)
            self.assertTrue(os.path.exists(os.path.join(self.tb.DONE, "unreadable-r.json.working")), bad_id)
            os.remove(os.path.join(self.tb.DONE, "unreadable-r.json.working"))
        self.assertFalse(os.path.exists(os.path.join(os.path.dirname(self.root), "outside.json")))
        self.assertFalse(os.path.exists(self.root + "/abs.json"))
        self.assertEqual(os.listdir(self.tb.ANSWERS), [])


# A real result message, from `claude -p --output-format json --model haiku` on 27 Nov (trimmed).
REAL_RESULT = {
    "type": "result", "subtype": "success", "is_error": False, "duration_ms": 1131, "num_turns": 1,
    "result": "ok", "total_cost_usd": 0.00118489,
    "usage": {"input_tokens": 2, "cache_creation_input_tokens": 5881, "cache_read_input_tokens": 649, "output_tokens": 4},
    "modelUsage": {"claude-haiku-5-5": {"costUSD": 0.00118489, "costBasis": "list"}},
}


class UsageTests(unittest.TestCase):
    def setUp(self):
        self.path = os.path.join(tempfile.mkdtemp(), "usage.jsonl")

    def test_a_result_message_becomes_one_exact_line(self):
        usage.record(REAL_RESULT, "ask", "haiku", path=self.path, ask="a1", kind="check", repo=None)
        [line] = usage.read(self.path)
        self.assertEqual(line["cost"], 0.00118489)
        self.assertEqual((line["input"], line["output"], line["cacheWrite"], line["cacheRead"]), (2, 4, 5881, 649))
        self.assertEqual((line["purpose"], line["model"], line["models"]), ("ask", "haiku", ["claude-haiku-5-5"]))
        self.assertEqual((line["ask"], line["kind"], line["costBasis"], line["ok"]), ("a1", "check", "list", True))
        self.assertNotIn("repo", line)  # None extras are left out

    def test_a_call_that_never_started_is_counted_without_a_price(self):
        line = usage.record(None, "ask", "sonnet", path=self.path)
        self.assertEqual((line["ok"], line["cost"], line["estimated"]), (False, None, True))
        total, _ = usage.totals(usage.read(self.path))
        self.assertEqual((total["calls"], total["failed"], total["unpriced"]), (1, 1, 1))

    def test_a_stopped_call_is_estimated_from_what_it_streamed(self):
        # The two real Haiku 5.5 requests from 27 Nov; Claude Code put them at $0.00118489 and $0.0000675.
        first = {"input_tokens": 2, "output_tokens": 4, "cache_creation_input_tokens": 5881, "cache_read_input_tokens": 649,
                 "cache_creation": {"ephemeral_1h_input_tokens": 5881, "ephemeral_5m_input_tokens": 0}}
        second = {"input_tokens": 2, "output_tokens": 4, "cache_read_input_tokens": 6530}
        requests = [{"model": "claude-haiku-5-5", "usage": first}, {"model": "claude-haiku-5-5", "usage": second}]
        line = usage.record(None, "ask", "haiku", path=self.path, requests=requests, ask="a2")
        self.assertEqual((line["ok"], line["estimated"], line["turns"]), (False, True, 2))
        self.assertEqual(usage.exact(decimal.Decimal(str(line["cost"]))), "0.00125239")
        self.assertEqual((line["input"], line["output"], line["cacheWrite"], line["cacheRead"]), (4, 8, 5881, 7179))
        total, _ = usage.totals(usage.read(self.path))
        self.assertEqual(usage.money(total["estimatedCost"]), "$0.00125239")

    def test_an_unknown_model_gets_no_estimate(self):
        line = usage.stopped_entry([{"model": "claude-future-9", "usage": {"output_tokens": 10}}], "index", "x")
        self.assertIsNone(line["cost"])

    def test_a_long_haiku_prompt_is_priced_higher(self):
        short = prices.request_cost("claude-haiku-5-5", {"input_tokens": 100_000})
        long = prices.request_cost("claude-haiku-5-5", {"input_tokens": 100_001})
        self.assertEqual((usage.exact(short), usage.exact(long)), ("0.01", "0.0500005"))

    def test_the_stream_keeps_each_requests_tokens_as_they_grow(self):
        s = stream.StreamState()
        s.feed({"type": "stream_event", "event": {"type": "message_start", "message": {
            "model": "claude-sonnet-5-5", "usage": {"input_tokens": 3, "cache_read_input_tokens": 900, "output_tokens": 1}}}})
        s.feed({"type": "stream_event", "event": {"type": "message_delta", "usage": {"output_tokens": 250}}})
        self.assertEqual(s.requests, [{"model": "claude-sonnet-5-5",
                                       "usage": {"input_tokens": 3, "cache_read_input_tokens": 900, "output_tokens": 250}}])

    def test_a_failed_call_is_still_logged_as_failed(self):
        failed = dict(REAL_RESULT, subtype="error_max_turns", is_error=True)
        usage.record(failed, "index", "sonnet", path=self.path, repo="acme-mobile")
        [line] = usage.read(self.path)
        self.assertFalse(line["ok"])
        self.assertEqual(line["repo"], "acme-mobile")

    def test_the_stream_keeps_the_result_message(self):
        s = stream.StreamState()
        s.feed(REAL_RESULT)
        self.assertIs(s.result, REAL_RESULT)

    def test_totals_add_exactly_with_no_float_noise(self):
        for _ in range(2):
            usage.record(REAL_RESULT, "ask", "haiku", path=self.path)
        total, by_purpose = usage.totals(usage.read(self.path))
        self.assertEqual(usage.money(total["cost"]), "$0.00236978")
        self.assertEqual(by_purpose["ask"]["calls"], 2)

    def test_report_shows_the_period_and_all_time(self):
        now = datetime.datetime(2026, 11, 27, 18, 0, tzinfo=datetime.timezone.utc)
        lines = [dict(usage.entry(REAL_RESULT, "ask", "haiku"), at="2026-11-27T10:00:00+00:00"),
                 dict(usage.entry(REAL_RESULT, "index", "sonnet"), at="2026-11-01T10:00:00+00:00")]
        text = usage.report(lines, now=now, days=3)
        self.assertIn("Last 3 days: 1 calls, $0.00118489", text)
        self.assertIn("All time: 2 calls, $0.00236978", text)
        default = usage.report(lines, now=now)
        for label in ("Today: 1 calls", "Last 7 days: 1 calls", "Last 30 days: 2 calls", "All time: 2 calls"):
            self.assertIn(label, default)

    def test_a_broken_line_is_skipped(self):
        with open(self.path, "w") as f:
            f.write("not json\n" + json.dumps(usage.entry(REAL_RESULT, "ask", "haiku")) + "\n")
        self.assertEqual(len(usage.read(self.path)), 1)

    def test_the_app_summary_splits_answers_from_refreshes_exactly(self):
        now = datetime.datetime(2026, 11, 27, 18, 0, tzinfo=datetime.timezone.utc)
        lines = [dict(usage.entry(REAL_RESULT, "ask", "haiku"), at="2026-11-27T10:00:00+00:00"),
                 dict(usage.entry(REAL_RESULT, "index", "sonnet"), at="2026-11-27T11:00:00+00:00"),
                 dict(usage.entry(REAL_RESULT, "overview", "sonnet"), at="2026-10-01T11:00:00+00:00")]
        s = usage.summary(lines, now=now)
        self.assertEqual([p["label"] for p in s["periods"]], ["Today", "Last 7 days", "Last 30 days", "All time"])
        today, everything = s["periods"][0], s["periods"][-1]
        self.assertEqual((today["answers"], today["refreshes"], today["cost"]), (1, 1, "0.00236978"))
        self.assertEqual((everything["refreshes"], everything["refreshesCost"]), (2, "0.00236978"))
        self.assertEqual(usage.summary([], now=now)["since"], None)
