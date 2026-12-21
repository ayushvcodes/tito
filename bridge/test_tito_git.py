"""tito-git refuses anything that could write, run a program, or leave Tito's repo copies."""
import importlib.machinery
import importlib.util
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "tito-git")
loader = importlib.machinery.SourceFileLoader("tito_git", SCRIPT)
spec = importlib.util.spec_from_loader("tito_git", loader)
tito_git = importlib.util.module_from_spec(spec)
loader.exec_module(tito_git)


class Refused(Exception):
    pass


class TitoGitTests(unittest.TestCase):
    def setUp(self):
        self.copies = os.path.realpath(tempfile.mkdtemp())
        os.makedirs(os.path.join(self.copies, "acme-web"))
        self.cwd = os.getcwd()
        os.chdir(self.copies)
        tito_git.refuse = self.raise_refused

    def tearDown(self):
        os.chdir(self.cwd)

    @staticmethod
    def raise_refused(why):
        raise Refused(why)

    def check(self, *argv):
        return tito_git.check(list(argv), copies=self.copies)

    def refused(self, *argv):
        with self.assertRaises(Refused, msg=" ".join(argv)):
            self.check("-C", "acme-web", *argv)

    def test_reading_history_in_a_copy_is_allowed(self):
        repo, sub, rest = self.check("-C", "acme-web", "log", "--oneline", "-20")
        self.assertEqual((os.path.basename(repo), sub, rest), ("acme-web", "log", ["--oneline", "-20"]))
        self.assertEqual(self.check("-C", "acme-web", "show", "HEAD:README.md")[1], "show")

    def test_everyday_commands_are_allowed(self):
        for argv in [
            ["log", "-n", "5", "--format=%h %an %s", "--since=2 weeks ago", "--", "src/app.ts"],
            ["log", "-S", "retryCount", "-p", "origin/dev"],
            ["log", "-L", "10,20:src/app.ts"],
            ["log", "--grep=fix", "-i", "HEAD~20..HEAD"],
            ["show", "--stat", "abc1234"],
            ["diff", "HEAD~3", "HEAD", "--", "src"],
            ["blame", "-L", "10,20", "-w", "src/app.ts"],
            ["blame", "-L10,20", "--date=short", "HEAD", "--", "src/app.ts"],
        ]:
            self.assertEqual(self.check("-C", "acme-web", *argv)[1], argv[0], msg=argv)

    def test_writing_a_file_with_output_is_refused(self):
        # Verified 26 Nov: plain `git log --output=<path>` writes any text to any file.
        for flag in ["--output=/Users/x/.zshrc", "--output", "--outp=x", "--ext-diff", "--no-index", "--textconv"]:
            self.refused("log", flag)

    def test_a_bare_U_never_lets_the_next_argument_through(self):
        # Security review, 8 Dec: git takes -U's value only attached, so the argument after a
        # bare -U is a new option or path. This wrote files and printed ~/.ssh keys.
        self.refused("log", "-1", "-U", "--output=/Users/x/.claude.json", "-s", "--format=x")
        self.refused("diff", "-U", "--no-index", "-U", "/Users/x/.ssh/id_ed25519", "-U", "/dev/null")
        self.refused("show", "-U", "/Users/x/.ssh/id_ed25519")
        self.refused("log", "-U")

    def test_attached_context_lines_are_allowed(self):
        for argv in [["log", "-p", "-U5"], ["show", "-U0", "HEAD"], ["diff", "-U10", "HEAD~1", "HEAD"],
                     ["diff", "--unified=3", "HEAD~1"]]:
            self.assertEqual(self.check("-C", "acme-web", *argv)[1], argv[0], msg=argv)

    def test_reading_a_file_outside_the_copies_is_refused(self):
        # Security audit, 3 Dec: each of these printed a file outside the copies.
        self.refused("blame", "--cont=/Users/x/.ssh/id_ed25519", "f")
        self.refused("blame", "--contents", "/Users/x/.ssh/id_ed25519", "f")
        self.refused("blame", "-S", "/Users/x/.ssh/id_ed25519", "f")
        self.refused("blame", "-S/Users/x/.ssh/id_ed25519", "f")
        self.refused("blame", "--ignore-revs-file=/Users/x/.ssh/id_ed25519", "f")
        self.refused("blame", "--ignore-revs-file", "/Users/x/.ssh/id_ed25519", "f")
        self.refused("diff", "-O/Users/x/.ssh/id_ed25519")

    def test_paths_outside_the_copy_are_refused(self):
        for target in ["/etc/passwd", "../../.ssh/id_ed25519", "HEAD:../../.ssh/id_ed25519", "../other-repo"]:
            self.refused("log", target)
            self.refused("show", "--", target)

    def test_config_overrides_are_refused(self):
        self.refused("log", "-ccore.pager=sh")
        self.refused("log", "-c", "core.pager=sh")

    def test_only_four_subcommands(self):
        for sub in ["push", "fetch", "checkout", "config", "grep", "-c"]:
            with self.assertRaises(Refused, msg=sub):
                self.check("-C", "acme-web", sub)

    def test_leaving_the_copies_is_refused(self):
        with self.assertRaises(Refused):
            self.check("-C", "../../..", "log")
        os.chdir("/")
        with self.assertRaises(Refused):
            self.check("log")

    def test_the_folder_of_copies_itself_is_refused(self):
        # Security audit, 11 Dec: it isn't a repo, so git searched upward from it.
        with self.assertRaises(Refused):
            self.check("show", "HEAD:.ssh/config")
        with self.assertRaises(Refused):
            self.check("-C", ".", "log")
        with self.assertRaises(Refused):
            self.check("-C", "acme-web/..", "log")

    def test_paths_after_double_dash_are_not_flags(self):
        self.assertEqual(self.check("-C", "acme-web", "log", "--", "--output")[2], ["--", "--output"])

    def test_a_flag_missing_its_value_is_refused(self):
        self.refused("log", "-n")


class RealGitTests(unittest.TestCase):
    """The script itself, run against a real repo, with a dummy file outside the copies."""

    def setUp(self):
        self.root = os.path.realpath(tempfile.mkdtemp())
        self.copies = os.path.join(self.root, "repos")
        self.repo = os.path.join(self.copies, "demo")
        os.makedirs(self.repo)
        self.secret = os.path.join(self.root, "dummy-secret.txt")
        with open(self.secret, "w") as f:
            f.write("DUMMY-SECRET-LINE\n")
        git = ["git", "-C", self.repo, "-c", "user.name=t", "-c", "user.email=t@example.com"]
        subprocess.run(git[:3] + ["init", "-q"], check=True)
        with open(os.path.join(self.repo, "f.txt"), "w") as f:
            f.write("one\ntwo\n")
        subprocess.run(git + ["add", "f.txt"], check=True)
        subprocess.run(git + ["commit", "-qm", "first"], check=True)

    def run_tito_git(self, *argv):
        env = dict(os.environ, TITO_COPIES=self.copies)
        return subprocess.run([sys.executable, "-I", SCRIPT, "-C", "demo", *argv], cwd=self.copies,
                              env=env, capture_output=True, text=True)

    def test_the_audit_commands_no_longer_show_the_file(self):
        for argv in [["blame", "--cont=" + self.secret, "f.txt"], ["blame", "-S", self.secret, "f.txt"],
                     ["blame", "--ignore-revs-file=" + self.secret, "f.txt"]]:
            done = self.run_tito_git(*argv)
            self.assertEqual(done.returncode, 2, msg=argv)
            self.assertNotIn("DUMMY-SECRET-LINE", done.stdout + done.stderr, msg=argv)

    def test_a_repo_above_the_copies_is_never_read(self):
        # Security audit, 11 Dec: with a repo above the copies (a dotfiles repo in your home
        # folder), git searched upward and printed its files.
        git = ["git", "-C", self.root, "-c", "user.name=t", "-c", "user.email=t@example.com"]
        subprocess.run(git[:3] + ["init", "-q"], check=True)
        subprocess.run(git + ["add", "dummy-secret.txt"], check=True)
        subprocess.run(git + ["commit", "-qm", "dotfiles"], check=True)
        os.makedirs(os.path.join(self.copies, "not-cloned-yet"))
        env = dict(os.environ, TITO_COPIES=self.copies)
        for argv, cwd in [(["show", "HEAD:dummy-secret.txt"], self.copies),
                          (["-C", "not-cloned-yet", "show", "HEAD:dummy-secret.txt"], self.copies),
                          (["show", "HEAD:dummy-secret.txt"], os.path.join(self.copies, "not-cloned-yet"))]:
            done = subprocess.run([sys.executable, "-I", SCRIPT, *argv], cwd=cwd, env=env, capture_output=True, text=True)
            self.assertNotEqual(done.returncode, 0, msg=argv)
            self.assertNotIn("DUMMY-SECRET-LINE", done.stdout + done.stderr, msg=argv)

    def test_ordinary_history_still_works(self):
        for argv in [["log", "-1", "--oneline"], ["show", "HEAD:f.txt"], ["blame", "-L", "1,2", "f.txt"],
                     ["diff", "HEAD", "--", "f.txt"]]:
            done = self.run_tito_git(*argv)
            self.assertEqual(done.returncode, 0, msg=(argv, done.stderr))


if __name__ == "__main__":
    unittest.main()
