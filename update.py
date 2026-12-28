#!/usr/bin/env python3
"""Builds the newest release of each tool, tests it and publishes it. Runs every day by itself: on Linux for the Linux
ones, on Windows and on the Mac for those whose `system` says so.

A build that fails never replaces anything: the last good one stays published. It is tried again the next two days,
then once a week (a project that releases daily: once a week from the start), and after two weeks without success an issue says so (closed again when a build succeeds).
"""
import collections, datetime, hashlib, json, os, pathlib, re, shutil, signal, subprocess, sys, tarfile, tempfile, time, zipfile

HERE = pathlib.Path(__file__).resolve().parent
STATE = HERE / "state.json"
TOOLS = {
    # `every`: days between two builds, for projects that release almost daily
    "x264": dict(repo="Patman86/x264-Mod-by-Patman", tag=r"(\d+(?:[.+]\d+)+)", image="ubuntu:24.04", every=0, files=["x264"]),
    "x265": dict(repo="Patman86/x265-Mod-by-Patman", tag=r"(\d+(?:[.+]\d+)+)", image="ubuntu:24.04", every=0, files=["x265"]),
    "svtav1": dict(repo="5fish/SVT-AV1", tag=r"v(\d+(?:\.\d+)+)", image="ubuntu:24.04", every=7, files=["SvtAv1EncApp"]),
    # `title`: of its releases; `tags`: its versions are tags, few of them with a release on GitHub
    "opusenc": dict(title="opusenc {} (Linux)", tags=True, repo="xiph/opus", tag=r"v(\d+(?:\.\d+)+)", image="ubuntu:24.04", every=0, files=["opusenc"]),
    # the one for Windows is a tool of its own here: when one of the two fails, the other does not wait
    "winopusenc": dict(title="opusenc {} (Windows)", system="windows", tags=True, repo="xiph/opus", tag=r"v(\d+(?:\.\d+)+)", every=0, files=["opusenc.exe"]),
    # a library uses the system's C++ runtime, so it is built on the oldest one
    "avisynth": dict(repo="AviSynth/AviSynthPlus", tag=r"v(\d+(?:\.\d+)+)", image="ubuntu:22.04", every=0, files=["libavisynth.so"]),
    # the Mac's (arm64); FFmpeg first: the tests of the others use it. `builds`: the commits and versions are those of
    # another project's builds, which Synmux uses on the other systems, so that all have the same FFmpeg
    "mac-ffmpeg": dict(title="FFmpeg {} (macOS)", system="mac", builds="FFmpeg-Builds/FFmpeg-Builds", repo="FFmpeg/FFmpeg", tag=r"N-(\d+)-g[0-9a-f]+", every=7, files=["ffmpeg"]),
    "mac-x264": dict(title="x264 {} (macOS)", system="mac", repo="Patman86/x264-Mod-by-Patman", tag=r"(\d+(?:[.+]\d+)+)", every=0, files=["x264"]),
    "mac-x265": dict(title="x265 {} (macOS)", system="mac", repo="Patman86/x265-Mod-by-Patman", tag=r"(\d+(?:[.+]\d+)+)", every=0, files=["x265"]),
    "mac-opusenc": dict(title="opusenc {} (macOS)", system="mac", tags=True, repo="xiph/opus", tag=r"v(\d+(?:\.\d+)+)", every=0, files=["opusenc"]),
    "mac-avisynth": dict(title="AviSynth+ {} (macOS)", system="mac", repo="AviSynth/AviSynthPlus", tag=r"v(\d+(?:\.\d+)+)", every=0, files=["libavisynth.dylib"]),
}
TEST_IMAGE = "ubuntu:22.04"
FFMPEG = "https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-"
SYSTEM = {"win32": "windows", "darwin": "mac"}.get(sys.platform, "linux")
WINDOWS = SYSTEM == "windows"
DAY = 86400
KEEP_DAYS = 7


def run(*args, tries=1, **kw):
    """Runs a program; its output. With `tries`, again after a pause: for the network."""
    for n in range(tries):
        done = subprocess.run([str(a) for a in args], text=True, stdout=subprocess.PIPE, **kw)
        if done.returncode == 0:
            return done.stdout
        if n + 1 < tries:
            time.sleep(20 * (n + 1))
    raise RuntimeError(f"{' '.join(map(str, args[:3]))} failed with code {done.returncode}")


def logged(what, *args, env=None, timeout=None):
    """Runs a long program with its output in the log of the run, folded; the error carries its last lines."""
    print(f"::group::{what}", flush=True)
    last = collections.deque(maxlen=6)
    args = [str(a) for a in args]
    if timeout:
        code, text = limited(args, env, timeout)
        print(text, flush=True)
        last.extend(line.strip()[:300] for line in text.splitlines()[-6:])
    else:
        with subprocess.Popen(args, text=True, errors="replace", stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as p:
            for line in p.stdout:
                print(line, end="", flush=True)
                last.append(line.strip()[:300])
        code = p.returncode
    print("::endgroup::", flush=True)
    if code:
        raise RuntimeError(f"{what}: code {code}: " + " | ".join(last))


def limited(args, env, timeout):
    """Runs a program that may hang, where there is no `timeout`; its code and output. The output goes to a file: what the
    program started may outlive it, and would keep a pipe open."""
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as folder:
        log = pathlib.Path(folder) / "log"
        with open(log, "wb") as out:
            # a session of its own (not on Windows): what it starts can be stopped with it
            p = subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.STDOUT, env=env, start_new_session=True)
        try:
            code, more = p.wait(timeout), ""
        except subprocess.TimeoutExpired:
            if WINDOWS:
                subprocess.run(["taskkill", "/T", "/F", "/PID", str(p.pid)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            else:
                os.killpg(p.pid, signal.SIGKILL)
            p.kill()
            code, more = p.wait(), f"\nstopped after {timeout} s"
        return code or bool(more), log.read_text(errors="replace") + more


def api(path):
    return json.loads(run("gh", "api", path, tries=4))


def tools(system):
    """The tools built on a system, in their order."""
    return [t for t in TOOLS if TOOLS[t].get("system", "linux") == system]


def prefix(tool):
    """What the tags of a tool's project start with."""
    return TOOLS[tool]["tag"].split("(")[0]


def number(version):
    return [int(p) for p in re.split(r"[.+]", version)]


def series(version):
    """What a version shares with those that come after it; a number alone is always of the same series."""
    n = number(version)
    return n[:2] if len(n) > 1 else []


def when(text):
    return datetime.datetime.fromisoformat(text.replace("Z", "+00:00")).timestamp()


def upstream(tool):
    """The releases of a tool's project, or its tags in the same form. Among tags, those of another form are no versions."""
    spec = TOOLS[tool]
    if "builds" in spec:
        found = []
        for r in api(f"repos/{spec['builds']}/releases?per_page=100"):
            # always the newest build, under names without the version
            if r["tag_name"] == "latest":
                continue
            names = [m[1] for a in r["assets"] if (m := re.fullmatch(rf"ffmpeg-({spec['tag']})-linux64-gpl\.tar\.xz", a["name"]))]
            # without one it keeps its own name, which `newest` refuses if it is the last
            found.append(r | dict(tag_name=names[0] if names else r["tag_name"]))
        return found
    if not spec.get("tags"):
        return api(f"repos/{spec['repo']}/releases?per_page=100")
    names = [r["ref"].removeprefix("refs/tags/") for r in api(f"repos/{spec['repo']}/git/matching-refs/tags/{prefix(tool)}")]
    return [dict(tag_name=n, draft=False, prerelease=False, published_at="2000-01-01T00:00:00Z") for n in names if re.fullmatch(spec["tag"], n)]


def newest(tool, releases):
    """The greatest version among a project's releases, as (version, tag)."""
    usable = [r for r in releases if not r["draft"] and not r["prerelease"]]
    theirs = TOOLS[tool].get("builds", TOOLS[tool]["repo"])
    if not usable:
        raise RuntimeError(f"no usable release in {theirs}")
    # names of another form must show: with the old ones still there, updates would stop in silence
    last = max(usable, key=lambda r: when(r["published_at"]))["tag_name"]
    if not re.fullmatch(TOOLS[tool]["tag"], last):
        raise RuntimeError(f"the last release of {theirs} has a name of another form: {ascii(last)}")
    found = [(number(m[1]), m[1], m[0]) for r in usable if (m := re.fullmatch(TOOLS[tool]["tag"], r["tag_name"]))]
    return max(found)[1:]


def before(tool, version, releases):
    """The greatest version of the series before `version`'s, as (version, tag), or None."""
    earlier = [r for r in releases if (m := re.fullmatch(TOOLS[tool]["tag"], r["tag_name"])) and series(m[1]) < series(version)]
    try:
        return newest(tool, earlier)
    except RuntimeError:
        return None


def ours(tool, releases):
    """What is published here of a tool, newest first, as (version, time)."""
    found = [(r["tag_name"].removeprefix(tool + "-"), when(r["published_at"])) for r in releases
             if r["tag_name"].startswith(tool + "-") and not r["draft"]]
    return sorted(found, key=lambda f: number(f[0]), reverse=True)


def due(tool, version, published, failed, now, daily=True):
    """Whether to build `version` today."""
    if published and number(version) <= number(published[0][0]):
        return False
    # a new series does not wait for the one before it, which may be here only because the new one failed
    same = published and series(version) == series(published[0][0])
    # an hour less, twice: the daily run does not start at the same second
    if same and now - published[0][1] < TOOLS[tool]["every"] * DAY - 7200:
        return False
    # a run started by hand or by a change of the recipes always tries
    if daily and failed and failed["version"] != "?":
        wait = 7 if failed["version"] == version and failed["count"] >= 3 else TOOLS[tool]["every"]
        return now - failed["last"] >= wait * DAY - 7200
    return True


def withdrawn(tool, version, published):
    """The versions published here, above the project's newest, whose release the project took back."""
    if "builds" in TOOLS[tool]:
        # its versions are commits, which stay
        return []
    gone = []
    for v, _ in published:
        if number(v) <= number(version):
            break
        tag = prefix(tool) + v
        done = subprocess.run(["gh", "api", f"repos/{TOOLS[tool]['repo']}/{'git/ref' if TOOLS[tool].get('tags') else 'releases'}/tags/{tag.replace('+', '%2B')}"], text=True, capture_output=True)
        # only a clear answer counts, not a failure of the network
        if done.returncode and "HTTP 404" in done.stderr:
            gone.append(v)
    return gone


def delete(tool, version):
    run("gh", "release", "delete", f"{tool}-{version}", "--yes", "--cleanup-tag")


def old(published, now):
    """The releases to delete: Synmux waits days before it uses a new one, so two that are old enough stay."""
    settled = [v for v, t in published if now - t >= KEEP_DAYS * DAY]
    return settled[2:]


def build(tool, version, tag, work):
    """The files to publish, built and tested, and the commit they come from."""
    spec = TOOLS[tool]
    src, out = work / "src", work / "out"
    out.mkdir()
    url = f"https://github.com/{spec['repo']}"
    if "builds" in spec:
        # a commit between two releases: it can be fetched by its whole name only
        run("git", "init", "-q", src)
        run("git", "-C", src, "fetch", "-q", "--depth", "1", url, api(f"repos/{spec['repo']}/commits/{tag.rsplit('-g', 1)[1]}")["sha"], tries=4)
        run("git", "-C", src, "-c", "advice.detachedHead=false", "checkout", "-q", "FETCH_HEAD")
    else:
        run("git", "-c", "advice.detachedHead=false", "clone", "-q", "--depth", "1", "-b", tag, url, src, tries=4)
    commit = run("git", "-C", src, "rev-parse", "HEAD").strip()
    tree = work / "source"
    shutil.copytree(src, tree / tool, symlinks=True, ignore=lambda folder, names: [".git"] if folder == str(src) else [])
    shutil.copytree(HERE / "recipes", tree / "recipes")
    # the same project on another system
    base = tool.removeprefix("mac-").removeprefix("win")
    if base == "x264":
        # it counts the commits of the history, which is not here
        point = version.rsplit(".", 1)[1]
        (src / "version.sh").write_text(f"""#!/bin/sh
echo '#define X264_VERSION " r{point}"'
echo '#define X264_POINTVER "{version}"'
""")
    if base == "ffmpeg":
        # it counts the commits too
        (src / "FF_VERSION").write_text(tag + "\n")
    if base == "opusenc":
        # its files are read-only on Windows
        shutil.move(src / ".git", work / "git")
        (src / "package_version").write_text(f'PACKAGE_VERSION="{version}"\n', newline="\n")
    if base == "x265":
        # its own way to tell the version looks for the history, which is not here
        shutil.rmtree(src / ".git")
        (src / "x265Version.txt").write_text(f"repositorychangeset: {commit}\nreleasetagdistance: 0\nreleasetag: {version}\n")
    if SYSTEM != "linux":
        # by its path: the bash of Windows itself is another one
        bash, paths = shutil.which("bash"), dict(SRC=src.as_posix(), OUT=out.as_posix(), WORK=(work / "w").as_posix())
        logged(f"Build {tool} {version}", bash, (HERE / "recipes" / f"{tool}.sh").as_posix(), env=os.environ | paths, timeout=5400)
        # the Mac's FFmpeg is tested with itself
        ff = out / "ffmpeg" if tool == "mac-ffmpeg" else ffmpeg() / ("ffmpeg.exe" if WINDOWS else "ffmpeg")
        logged(f"Test {tool} {version}", bash, (HERE / "recipes/test.sh").as_posix(), tool, version, env=os.environ | paths | dict(FFMPEG=ff.as_posix()), timeout=900)
        if tool == "mac-ffmpeg":
            # the tests of the tools after it use this one
            folder = ffmpeg_folder()
            folder.mkdir(exist_ok=True)
            # a new file: macOS stops a program whose signed file was written over
            (folder / "ffmpeg").unlink(missing_ok=True)
            shutil.copy(ff, folder / "ffmpeg")
        return pack(tool, version, src, out, tree, work) + (commit,)
    docker = ["docker", "run", "--rm", "--init", "-v", f"{HERE}/recipes:/recipes:ro", *os.environ.get("DOCKER_EXTRA", "").split()]
    logged(f"Build {tool} {version}", "timeout", "-k", "60", "5400", *docker, "-v", f"{src}:/src:ro", "-v", f"{out}:/out", spec["image"],
           # what it leaves belongs to root, and must be deleted here
           "bash", "-c", f"bash /recipes/{tool}.sh; code=$?; chown -R {os.getuid()}:{os.getgid()} /out; exit $code")
    logged(f"Test {tool} {version}", "timeout", "-k", "60", "900", *docker, "-v", f"{out}:/out:ro", "-v", f"{ffmpeg()}:/ffmpeg:ro", TEST_IMAGE, "bash", "/recipes/test.sh", tool, version)
    return pack(tool, version, src, out, tree, work) + (commit,)


def pack(tool, version, src, out, tree, work):
    """The archives of the program and of its source."""
    spec = TOOLS[tool]
    if (out / "source").is_dir():
        # what else is linked in
        shutil.copytree(out / "source", tree / "libraries", symlinks=True)
        for f in sorted((out / "source").glob("*/*")) + sorted((out / "source").glob("*/crates/*/*")):
            if f.is_file() and re.match("(COPYING|LICEN[SC]E)", f.name):
                (out / "licences").mkdir(exist_ok=True)
                shutil.copy(f, out / "licences" / f"{f.parent.name}-{f.name}")
    more = ["licences"] if (out / "licences").is_dir() else []
    licences = sorted(f.name for f in src.iterdir() if f.is_file() and re.match("(COPYING|LICEN[SC]E|PATENTS)", f.name)) or ["distrib/gpl.txt"]
    source = work / f"{tool}-{version}-source.tar.xz"
    if WINDOWS:
        asset = work / f"{tool}-{version}-windows-x64.zip"
        with zipfile.ZipFile(asset, "w", zipfile.ZIP_DEFLATED) as z:
            for f in [out / f for f in spec["files"]] + [f for m in more for f in sorted((out / m).iterdir())]:
                z.write(f, f.relative_to(out).as_posix())
            for f in licences:
                z.write(src / f, f)
        with tarfile.open(source, "w:xz") as t:
            t.add(tree, ".")
        return asset, source
    mac = SYSTEM == "mac"
    asset = work / f"{tool}-{version}-{'macos-arm64' if mac else 'linux-x64'}.tar.xz"
    # the tar of the Mac has other options, and would add `._` files
    env = os.environ | ({"COPYFILE_DISABLE": "1"} if mac else {"XZ_OPT": "-T0"})
    owner = ["--uid", "0", "--gid", "0"] if mac else ["--owner=0", "--group=0"]
    run("tar", "-cJf", source, *owner, "-C", tree, ".", env=env)
    run("tar", "-cJf", asset, *owner, "-C", out, *spec["files"], *more, "-C", src, *licences, env=env)
    return asset, source


def ffmpeg_folder():
    return pathlib.Path(tempfile.gettempdir()) / "synmux-tools-ffmpeg"


def mac_ffmpeg(folder):
    """The folder of the Mac's FFmpeg: the one built in this run, else the newest published here, else the one on PATH."""
    if (folder / "ffmpeg").is_file():
        return folder
    published = ours("mac-ffmpeg", api("repos/{owner}/{repo}/releases?per_page=100"))
    if published:
        name = f"mac-ffmpeg-{published[0][0]}"
        folder.mkdir(exist_ok=True)
        run("gh", "release", "download", name, "--pattern", "*-macos-arm64.tar.xz", "--dir", folder, "--clobber", tries=3)
        run("tar", "-xJf", folder / f"{name}-macos-arm64.tar.xz", "-C", folder, "ffmpeg")
        return folder
    there = shutil.which("ffmpeg")
    if not there:
        raise RuntimeError("there is no FFmpeg to test with")
    return pathlib.Path(there).parent


def ffmpeg():
    folder = ffmpeg_folder()
    if SYSTEM == "mac":
        return mac_ffmpeg(folder)
    if WINDOWS and not (folder / "ffmpeg.exe").is_file():
        folder.mkdir(exist_ok=True)
        run("curl", "-fsSL", "--retry", "5", "-o", folder / "ffmpeg.zip", FFMPEG + "win64-gpl.zip", tries=3)
        with zipfile.ZipFile(folder / "ffmpeg.zip") as z:
            name = next(n for n in z.namelist() if n.endswith("/bin/ffmpeg.exe"))
            (folder / "ffmpeg.exe").write_bytes(z.read(name))
    elif not WINDOWS and not (folder / "ffmpeg").is_file():
        folder.mkdir(exist_ok=True)
        run("curl", "-fsSL", "--retry", "5", "-o", folder / "ffmpeg.tar.xz", FFMPEG + "linux64-gpl.tar.xz", tries=3)
        run("tar", "-xJf", folder / "ffmpeg.tar.xz", "-C", folder, "--strip-components", "2", "--wildcards", "*/bin/ffmpeg")
    return folder


def publish(tool, version, tag, asset, source, commit):
    name, repo = f"{tool}-{version}", TOOLS[tool]["repo"]
    sha = hashlib.sha256(asset.read_bytes()).hexdigest()
    notes = (f"Built from [{repo}](https://github.com/{repo}/tree/{commit if 'builds' in TOOLS[tool] else tag}), commit `{commit}`, "
             f"with `recipes/{tool}.sh`. The source used is attached.\n\nSHA-256 of the program's archive: `{sha}`")
    # what an interrupted run left; nothing to delete is the usual case
    subprocess.run(["gh", "release", "delete", name, "--yes", "--cleanup-tag"], stderr=subprocess.DEVNULL)
    # gh keeps it a draft until every file is there
    run("gh", "release", "create", name, asset, source, "--title", TOOLS[tool].get("title", tool + " {}").format(version), "--notes", notes, tries=3)
    there = {a["name"]: a.get("digest") for a in api(f"repos/{{owner}}/{{repo}}/releases/tags/{name.replace('+', '%2B')}")["assets"]}
    if there.get(asset.name) != f"sha256:{sha}":
        run("gh", "release", "delete", name, "--yes", "--cleanup-tag")
        raise RuntimeError("the published file is not the one that was built")


def issue(tool, mine, now):
    """Opens one issue about a tool that stays broken, and closes it once it is not."""
    failed = mine.get("failed")
    if failed and now - failed["since"] >= 14 * DAY and "issue" not in mine:
        body = f"Version {failed['version']}:\n\n```\n{failed['error']}\n```\n\nThe last good build stays published. This closes by itself when a build succeeds."
        mine["issue"] = int(run("gh", "issue", "create", "--title", f"{tool} no longer builds", "--body", body).strip().rsplit("/", 1)[1])
    elif not failed and "issue" in mine:
        run("gh", "issue", "close", mine["issue"], "--comment", "It builds again.")
        del mine["issue"]


def save(state, message):
    STATE.write_text(json.dumps(state, indent=2, sort_keys=True) + "\n", newline="\n")
    git = ["git", "-C", HERE, "-c", "user.name=github-actions[bot]", "-c", "user.email=41898282+github-actions[bot]@users.noreply.github.com"]
    run(*git, "add", "state.json")
    if subprocess.run([*map(str, git), "diff", "--cached", "--quiet"]).returncode == 0:
        return
    run(*git, "commit", "-qm", message)
    for n in range(4):
        pulled = subprocess.run([*map(str, git), "pull", "-q", "--rebase"]).returncode == 0
        if pulled and subprocess.run([*map(str, git), "push", "-q"]).returncode == 0:
            return
        time.sleep(10)
    raise RuntimeError("the state could not be saved")


def make(tool, version, tag):
    """Builds, tests and publishes a version; its commit."""
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as work:
        asset, source, commit = build(tool, version, tag, pathlib.Path(work))
        publish(tool, version, tag, asset, source, commit)
    print(f"{tool}: {version} published", flush=True)
    return commit


def update(tool, mine, now):
    """One tool; what goes wrong is kept in `mine`, for the next runs."""
    failed, version, published, theirs = mine.get("failed"), "?", None, []
    try:
        published = ours(tool, api("repos/{owner}/{repo}/releases?per_page=100"))
        theirs = upstream(tool)
        version, tag = newest(tool, theirs)
        for v in withdrawn(tool, version, published):
            print(f"{tool}: {v} was withdrawn by its project", flush=True)
            delete(tool, v)
            published = [p for p in published if p[0] != v]
        if due(tool, version, published, failed, now, os.environ.get("GITHUB_EVENT_NAME") == "schedule"):
            commit = make(tool, version, tag)
            published.insert(0, (version, now))
            mine.update(version=version, commit=commit)
            mine.pop("failed", None)
        else:
            print(f"{tool}: nothing to do, {version} is the newest", flush=True)
            if failed and (failed["version"] == "?" or published and number(version) <= number(published[0][0])):
                mine.pop("failed", None)
        failed = mine.get("failed")
    except Exception as e:
        print(f"::warning::{tool} {version}: {ascii(str(e))}", flush=True)
        same = failed and failed["version"] == version
        mine["failed"] = dict(version=version, error=str(e), last=int(now), count=failed["count"] + 1 if same else 1,
                              since=failed["since"] if failed else int(now))
        # a series that starts broken must not leave the tool without any build
        if version != "?" and published == [] and (last := before(tool, version, theirs)):
            try:
                mine.update(version=last[0], commit=make(tool, *last))
            except Exception as e:
                print(f"::warning::{tool} {last[0]}: {ascii(str(e))}", flush=True)
        return
    for v in old(published, now):
        try:
            delete(tool, v)
        except Exception as e:
            print(f"::warning::{tool} {v} was not deleted: {ascii(str(e))}", flush=True)


def attempt(names):
    """--try: builds and tests the newest version of each tool and leaves the archives in ./dist. Nothing is published,
    saved or deleted."""
    here, dist = tools(SYSTEM), pathlib.Path("dist")
    unknown = [n for n in names if n not in here]
    if unknown:
        print(f"not built on this system: {' '.join(unknown)}", flush=True)
        return 1
    code = 0
    for tool in [t for t in here if not names or t in names]:
        try:
            version, tag = newest(tool, upstream(tool))
            with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as work:
                asset, source, _ = build(tool, version, tag, pathlib.Path(work))
                dist.mkdir(exist_ok=True)
                for f in (asset, source):
                    shutil.copy(f, dist)
            print(f"{tool}: {version} built and tested", flush=True)
        except Exception as e:
            print(f"::warning::{tool}: {ascii(str(e))}", flush=True)
            code = 1
    return code


def main():
    if sys.argv[1:2] == ["--try"]:
        return attempt(sys.argv[2:])
    # a slip in the arguments must not publish, and nothing of the Mac's is published yet
    if sys.argv[1:] or SYSTEM == "mac":
        print("usage: update.py --try [tool...]", flush=True)
        return 1
    now = time.time()
    state = json.loads(STATE.read_text()) if STATE.is_file() else {}
    # GitHub stops the schedule of a repository where nothing happens for 60 days: this makes a commit
    if now - state.get("seen", 0) >= 30 * DAY:
        state["seen"] = int(now)
    for tool in tools(SYSTEM):
        mine = state.setdefault(tool, {})
        update(tool, mine, now)
        try:
            issue(tool, mine, now)
        except Exception as e:
            print(f"::warning::the issue about {tool}: {ascii(str(e))}", flush=True)
        save(state, f"Update the state of {tool}")


if __name__ == "__main__":
    sys.exit(main())
