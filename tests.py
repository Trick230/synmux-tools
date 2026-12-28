#!/usr/bin/env python3
"""The decisions of update.py, without network."""
import os
import pathlib
import shutil
import tempfile
import time
import unittest
import unittest.mock
import update
from update import DAY, due, newest, old, ours

NOW = 2_000_000_000


def release(tag, **more):
    return dict(tag_name=tag, draft=False, prerelease=False, published_at="2026-12-01T00:00:00Z") | more


class Tests(unittest.TestCase):
    def test_a_program_that_hangs_is_stopped(self):
        began = time.time()
        bash = shutil.which("bash")
        # what it started outlives it
        with self.assertRaisesRegex(RuntimeError, "begun.*stopped after 2 s"):
            update.logged("x", bash, "-c", "echo begun; sleep 20 | cat; echo end", timeout=2)
        self.assertLess(time.time() - began, 15)
        update.logged("x", bash, "-c", "echo fine", timeout=20)

    def test_the_two_opusenc_are_apart(self):
        here = [release("opusenc-1.6.1"), release("winopusenc-1.5.2")]
        self.assertEqual([[v for v, _ in ours(t, here)] for t in ("opusenc", "winopusenc")], [["1.6.1"], ["1.5.2"]])

    def test_the_greatest_version_wins(self):
        got = newest("x265", [release("4.2+68+68"), release("4.10"), release("4.3+22+73"), release("5.0", prerelease=True), release("6.0", draft=True)])
        self.assertEqual(got, ("4.10", "4.10"))
        self.assertEqual(newest("svtav1", [release("v4.3.261226"), release("v4.3.261231")]), ("4.3.261231", "v4.3.261231"))
        with self.assertRaises(RuntimeError):
            newest("avisynth", [release("3.7.6")])
        with self.assertRaises(RuntimeError):
            newest("x265", [release("4.3"), release("4.4-10", published_at="2026-12-02T00:00:00Z")])

    def test_what_is_published(self):
        got = ours("x265", [release("x265-4.2"), release("svtav1-4.3.1"), release("x265-4.10"), release("x265-5.0", draft=True)])
        self.assertEqual([v for v, _ in got], ["4.10", "4.2"])

    def test_when_to_build(self):
        self.assertTrue(due("x265", "4.3", [], None, NOW))
        self.assertTrue(due("x265", "4.3", [("4.2", NOW - DAY)], None, NOW))
        self.assertFalse(due("x265", "4.3", [("4.3", NOW - 90 * DAY)], None, NOW))
        self.assertFalse(due("x265", "4.2", [("4.3", NOW - 90 * DAY)], None, NOW))
        self.assertFalse(due("svtav1", "4.3.2", [("4.3.1", NOW - 6 * DAY)], None, NOW))
        self.assertTrue(due("svtav1", "4.3.2", [("4.3.1", NOW - 7 * DAY + 600)], None, NOW))
        self.assertTrue(due("svtav1", "4.3.1", [("2.3.9", NOW - 60)], None, NOW))

    def test_a_failed_version_is_tried_less_and_less(self):
        def failed(count, days):
            return dict(version="4.3", count=count, last=NOW - days * DAY)
        self.assertTrue(due("x265", "4.3", [], failed(2, 1), NOW))
        self.assertFalse(due("x265", "4.3", [], failed(3, 1), NOW))
        self.assertTrue(due("x265", "4.3", [], failed(3, 7), NOW))
        self.assertTrue(due("x265", "4.4", [], failed(9, 1), NOW))
        self.assertTrue(due("x265", "4.3", [], failed(9, 1), NOW, daily=False))

    def test_a_project_with_tags_only(self):
        keep = update.api
        try:
            update.api = lambda path: [dict(ref="refs/tags/" + t) for t in ("v1.5.2", "v1.6.1", "v1.6", "v1.7-rc1", "v1.10-beta")]
            self.assertEqual(newest("opusenc", update.upstream("opusenc")), ("1.6.1", "v1.6.1"))
        finally:
            update.api = keep

    def test_the_series_before(self):
        theirs = [release("v4.3.261231"), release("v4.3.261213"), release("v2.3.261213"), release("v2.3.261212")]
        self.assertEqual(update.before("svtav1", "4.3.261231", theirs), ("2.3.261213", "v2.3.261213"))
        self.assertIsNone(update.before("svtav1", "2.3.261213", theirs))

    def test_failures_of_a_daily_project_also_wait_a_week(self):
        failed = dict(version="4.3.1", count=1, last=NOW - DAY)
        self.assertFalse(due("svtav1", "4.3.2", [], failed, NOW))
        self.assertTrue(due("svtav1", "4.3.2", [], failed | dict(last=NOW - 7 * DAY), NOW))

    def test_two_settled_releases_always_stay(self):
        at = lambda *days: [(str(9 - i), NOW - d * DAY) for i, d in enumerate(days)]
        self.assertEqual(old(at(0, 1, 2), NOW), [])
        self.assertEqual(old(at(0, 1, 20, 30), NOW), [])
        self.assertEqual(old(at(0, 8, 20, 30, 40), NOW), ["6", "5"])

    def test_each_system_builds_its_own(self):
        self.assertEqual(update.tools("linux"), ["x264", "x265", "svtav1", "opusenc", "avisynth"])
        self.assertEqual(update.tools("windows"), ["winopusenc"])
        self.assertEqual(update.tools("mac"), ["mac-ffmpeg", "mac-x264", "mac-x265", "mac-opusenc", "mac-avisynth"])

    def test_the_mac_releases_are_apart(self):
        here = [release("x264-1.2"), release("mac-x264-1.3")]
        self.assertEqual([[v for v, _ in ours(t, here)] for t in ("x264", "mac-x264")], [["1.2"], ["1.3"]])

    def test_the_builds_of_ffmpeg(self):
        def builds(day, *names):
            return release(f"autobuild-2026-12-{day}-12-42", published_at=f"2026-12-{day}T12:44:39Z", assets=[dict(name=f"ffmpeg-{n}.tar.xz") for n in names])
        latest = release("latest", published_at="2026-12-28T00:00:00Z", assets=[dict(name="ffmpeg-master-latest-linux64-gpl.tar.xz")])
        good = [builds(27, "n9.1-5-gaa9f7a5289-linux64-gpl-9.1", "N-130976-g4bb3912254-linux64-gpl-shared", "N-130976-g4bb3912254-linux64-gpl"),
                builds(26, "N-130956-g65a7c554fe-linux64-gpl")]
        with unittest.mock.patch.object(update, "api", lambda path: [latest] + good):
            self.assertEqual(newest("mac-ffmpeg", update.upstream("mac-ffmpeg")), ("130976", "N-130976-g4bb3912254"))
        # a last one without the file wanted must show
        with unittest.mock.patch.object(update, "api", lambda path: [latest, builds(28, "N-131000-gabc-linuxarm64-gpl")] + good):
            self.assertRaises(RuntimeError, newest, "mac-ffmpeg", update.upstream("mac-ffmpeg"))

    def test_ffmpeg_is_built_once_a_week(self):
        self.assertFalse(due("mac-ffmpeg", "130976", [("130956", NOW - 6 * DAY)], None, NOW))
        self.assertTrue(due("mac-ffmpeg", "130976", [("130956", NOW - 7 * DAY)], None, NOW))
        self.assertEqual(update.withdrawn("mac-ffmpeg", "130956", [("130976", NOW)]), [])
        self.assertIsNone(update.before("mac-ffmpeg", "130976", [release("N-130956-g65a7c554fe")]))

    def test_the_tag_of_a_withdrawn_version(self):
        for tool, tag in (("mac-x264", "9.1"), ("x265", "9.1"), ("mac-opusenc", "v9.1")):
            with unittest.mock.patch.object(update.subprocess, "run") as run:
                run.return_value.returncode, run.return_value.stderr = 1, "HTTP 404"
                self.assertEqual(update.withdrawn(tool, "9.0", [("9.1", NOW)]), ["9.1"])
                self.assertTrue(run.call_args[0][0][2].endswith("/tags/" + tag), tool)

    def test_trying_goes_on_after_a_failure_and_publishes_nothing(self):
        tried = []
        def build(tool, version, tag, work):
            tried.append(tool)
            if tool == "mac-x264":
                raise RuntimeError("no compiler")
            files = work / f"{tool}-asset", work / f"{tool}-source"
            for f in files:
                f.write_text(tool)
            return files + ("abc",)
        def forbidden(*a, **k):
            self.fail("--try must not publish, save or delete")
        before = os.getcwd()
        with tempfile.TemporaryDirectory() as folder, unittest.mock.patch.multiple(update, SYSTEM="mac", build=build, publish=forbidden,
                save=forbidden, delete=forbidden, issue=forbidden, upstream=lambda tool: [], newest=lambda *a: ("1.0", "1.0")):
            os.chdir(folder)
            try:
                self.assertEqual(update.attempt([]), 1)
                self.assertEqual(tried, update.tools("mac"))
                made = sorted(f.name for f in pathlib.Path("dist").iterdir())
                self.assertEqual(len(made), 8)
                self.assertNotIn("mac-x264-asset", made)
                self.assertEqual(update.attempt(["mac-x265"]), 0)
                self.assertEqual(tried[-1], "mac-x265")
                self.assertEqual(update.attempt(["x264"]), 1)
                self.assertEqual(len(tried), 6)
            finally:
                os.chdir(before)

    def test_a_slip_in_the_arguments_runs_nothing(self):
        def forbidden(*a, **k):
            self.fail("nothing may run")
        for system, arguments in (("linux", ["mac-x264", "--try"]), ("linux", ["--tyr"]), ("mac", [])):
            with unittest.mock.patch.multiple(update, SYSTEM=system, api=forbidden, run=forbidden, attempt=forbidden, update=forbidden, save=forbidden), \
                    unittest.mock.patch.object(update.sys, "argv", ["update.py"] + arguments):
                self.assertEqual(update.main(), 1)

    def test_a_whole_run(self):
        """Failures are counted, the issue opens once, and a later run that finds the version published clears them."""
        calls, mine = [], {}
        theirs = [release("4.3")]
        here = []
        keep = update.api, update.run, update.build, update.publish, update.withdrawn
        def broken(*a):
            raise RuntimeError("no compiler")
        try:
            update.api = lambda path: here if "{owner}" in path else theirs
            update.run = lambda *a, **k: calls.append(a) or "https://github.com/x/y/issues/7\n"
            update.build, update.withdrawn = broken, lambda *a: []
            for day in (0, 1, 15, 16):
                update.update("x265", mine, NOW + day * DAY)
                update.issue("x265", mine, NOW + day * DAY)
            self.assertEqual((mine["failed"]["count"], mine["failed"]["since"], mine["issue"]), (4, NOW, 7))
            self.assertEqual([c[:3] for c in calls], [("gh", "issue", "create")])
            here.append(release("x265-4.3"))
            update.update("x265", mine, NOW + 17 * DAY)
            update.issue("x265", mine, NOW + 17 * DAY)
            self.assertEqual(mine, {})
            self.assertEqual(calls[-1][:4], ("gh", "issue", "close", 7))
        finally:
            update.api, update.run, update.build, update.publish, update.withdrawn = keep

    def test_forty_days_of_a_broken_series(self):
        """A project that releases every day, whose new series never passes: one build a week, one issue, the old series published."""
        built, issues, mine, here = [], [], {}, []
        keep = update.api, update.run, update.make, update.withdrawn
        def make(tool, version, tag):
            built.append((day, version))
            if version.startswith("4."):
                raise RuntimeError("it reports an error")
            here.append(release(f"{tool}-{version}"))
            return "abc"
        try:
            update.api = lambda path: here if "{owner}" in path else [release("v2.3.1"), release(f"v4.3.{day + 1}", published_at="2026-12-02T00:00:00Z")]
            update.run = lambda *a, **k: issues.append(day) or "https://github.com/x/y/issues/7\n"
            update.make, update.withdrawn = make, lambda *a: []
            with unittest.mock.patch.dict(update.os.environ, GITHUB_EVENT_NAME="schedule"):
                for day in range(40):
                    update.update("svtav1", mine, NOW + day * DAY)
                    update.issue("svtav1", mine, NOW + day * DAY)
            self.assertEqual([d for d, v in built if v[0] == "4"], [0, 7, 14, 21, 28, 35])
            self.assertEqual([b for b in built if b[1][0] == "2"], [(0, "2.3.1")])
            self.assertEqual(issues, [14])
            # a name of another form, with nothing published
            here.clear()
            mine.clear()
            update.api = lambda path: here if "{owner}" in path else [release("v5.0-psy")]
            update.update("svtav1", mine, NOW)
            self.assertEqual(mine["failed"]["version"], "?")
        finally:
            update.api, update.run, update.make, update.withdrawn = keep


def setUpModule():
    # the tests run in the daily run too: they say themselves which kind of run they are about
    event = unittest.mock.patch.dict(update.os.environ, GITHUB_EVENT_NAME="push")
    event.start()
    unittest.addModuleCleanup(event.stop)


if __name__ == "__main__":
    unittest.main()
