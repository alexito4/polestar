import os
from pathlib import Path
import tempfile
import unittest

from sync import GIT_AUTHOR, ancestor, assemble, git, merge, sha


class SyncTests(unittest.TestCase):
    def setUp(self):
        previous = Path.cwd()
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.addCleanup(os.chdir, previous)
        os.chdir(scratch.name)
        git("init", "-q")
        self.upstream = self.commit("upstream", "base")

    def commit(self, path, text):
        target = Path(path)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text + "\n")
        git("add", path)
        git(*GIT_AUTHOR, "commit", "-qm", text)
        return sha("HEAD")

    def test_conflict_reports_the_file(self):
        local = self.commit("upstream", "local change")
        git("checkout", "-q", "--detach", self.upstream)
        remote = self.commit("upstream", "remote change")
        self.assertEqual(merge(local, remote, "merge"), {"conflicts": ["upstream"]})

    def test_rebuild_uses_registered_branches_and_preserves_history(self):
        feature = self.commit("addon", "registered add-on change")
        git("checkout", "-q", "--detach", self.upstream)
        self.commit("retired", "no longer registered")
        old = self.commit("tools/fork-sync/branches.json", "trusted control file")
        entries = {"feature": {"sha": feature}}
        new = assemble(self.upstream, old, entries)["sha"]
        self.assertTrue(ancestor(old, new))
        self.assertTrue(ancestor(feature, new))
        self.assertEqual(git("ls-tree", "-r", "--name-only", new).splitlines(),
                         ["addon", "tools/fork-sync/branches.json", "upstream"])
        self.assertEqual(assemble(self.upstream, new, entries), {"sha": new})

    def test_incomplete_registration_never_yields_a_candidate(self):
        self.assertEqual(assemble(self.upstream, self.upstream, {"feature": {"conflicts": ["addon"]}}), {})


if __name__ == "__main__":
    unittest.main()
