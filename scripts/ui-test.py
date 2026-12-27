#!/usr/bin/env python3
"""Run Mutation's UI tests, driving this Mac's pointer and keyboard. A test is named for its file in Tests/UITests, so
WorkspaceTests.swift is `workspace`, and `all` names every one. Each drives a copy of the app against a thrush-server
and a local page of its own, on the Mac a person has, with Reduce Transparency and Reduce Motion off, or either on with
--reduce-transparency or --reduce-motion, and with --appearance in Dark or Light, and this Mac goes back after. The
tests, the app and the server build once for every test named. Each test's captures and logs land in .build/ui/TEST."""
import argparse
from contextlib import ExitStack, contextmanager
import functools
import http.server
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import signal
import socketserver
import subprocess
import sys
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[1]
TESTS = {source.stem.removesuffix("Tests").lower(): source
         for source in sorted((ROOT / "Tests/UITests").glob("*Tests.swift"))}
# The UI-test bundle every test builds into.
BUNDLE = "UITests"
# The bundle ID of the tests' copy of the app, which keeps its windows, settings and pages apart.
E2E_APP = "dev.thrush.mutation.e2e"
ENTITLEMENTS = ROOT / "Bundle/Mutation.entitlements"
# The desktop GitHub's image sets, and the picture a run shows in its place.
BLACK = "/System/Library/Desktop Pictures/Solid Colors/Black.png"
PICTURE = "/System/Library/Desktop Pictures/Sonoma.heic"
# An interrupted xcodebuild cancels its tests and still writes the result bundle, which keeps the screenshots and
# recordings taken before a hang. Tearing down a hung test took 68 s on a Mac.
INTERRUPT_GRACE = 120
# The first line of an XCTest assertion, a compiler error or a Swift trap.
FAILURE = re.compile(r"^.*(?::\d+: error: |recorded an issue|Fatal error: ).*$", re.M)


def wait(description, condition, timeout=22, process=None):
    """Polls until `condition` returns something, failing early if `process` exits."""
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        value = condition()
        if value:
            return value
        if process is not None and process.poll() is not None:
            raise RuntimeError(f"{process.args[0]} exited with status {process.returncode} before {description}")
        time.sleep(0.1)
    raise TimeoutError(f"Timed out waiting for {description}")


def run_logged(args, log, timeout, append=False):
    start = log.stat().st_size if append and log.exists() else 0
    with log.open("a" if append else "w") as output, \
            subprocess.Popen(args, cwd=ROOT, stdout=output, stderr=subprocess.STDOUT) as result:
        try:
            result.wait(timeout=timeout)
        finally:
            if result.poll() is None:
                result.send_signal(signal.SIGINT)
                try:
                    result.wait(timeout=INTERRUPT_GRACE)
                except subprocess.TimeoutExpired:
                    result.kill()
    if result.returncode:
        text = log.read_bytes()[start:].decode(errors="replace")
        failure = FAILURE.search(text)
        if failure:
            raise RuntimeError(f"{args[0]} exited {result.returncode}: {failure[0].strip()}\nThe whole log is {log}.")
        raise RuntimeError(f"{args[0]} exited {result.returncode}. The whole log is {log}, and it ends:\n"
                           + "\n".join(text.splitlines()[-12:]))


def report_failures(out):
    """Ends the traceback of any error this run doesn't catch with its first line and the folder of captures and logs,
    so the last lines of a hosted job say what failed and where to look."""
    def report(kind, error, trace):
        sys.__excepthook__(kind, error, trace)
        first = next(iter(str(error).splitlines()), "")
        print(f"\nFirst failure: {kind.__name__}: {first}\nCaptures and logs: {out}", file=sys.stderr)
    sys.excepthook = report


class LoopbackServer(http.server.ThreadingHTTPServer):
    """An HTTP server for a loopback address. HTTPServer looks up its own name as it binds, and on a hosted Mac that
    lookup can raise "Allow Python to find devices on local networks?", which then covers every test after it."""

    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]


def build_test_runner(work, out, tests):
    """Builds one UI-test bundle of the tests' XCTest sources, named UITests, and returns its test plan. Support.swift
    holds what the tests share, and builds with them."""
    # XCUITest needs a UI-test bundle, which only an Xcode project builds, so a disposable one holds the sources.
    name = BUNDLE
    project = work / (name + ".xcodeproj")
    shared = project / "xcshareddata/xcschemes"
    shared.mkdir(parents=True)
    sources = [*tests, ROOT / "Tests/UITests/Support.swift"]
    for file in sources:
        (work / file.name).symlink_to(file)
    objects = {}

    def item(key, isa, **values):
        objects[key] = {"isa": isa, **values}

    item("PROJECT", "PBXProject", mainGroup="GROUP", productRefGroup="PRODUCTS", buildConfigurationList="CFG",
         targets=["TARGET"], projectDirPath="", projectRoot="", compatibilityVersion="Xcode 14.0",
         developmentRegion="en", knownRegions=["en", "Base"])
    item("GROUP", "PBXGroup", children=[f"SOURCE{index}" for index in range(len(sources))] + ["PRODUCTS"],
         sourceTree="<group>")
    item("PRODUCTS", "PBXGroup", children=["BUNDLE"], name="Products", sourceTree="<group>")
    for index, file in enumerate(sources):
        item(f"SOURCE{index}", "PBXFileReference", lastKnownFileType="sourcecode.swift", path=file.name,
             sourceTree="<group>")
        item(f"BUILD{index}", "PBXBuildFile", fileRef=f"SOURCE{index}")
    item("BUNDLE", "PBXFileReference", explicitFileType="wrapper.cfbundle", path=name + ".xctest",
         sourceTree="BUILT_PRODUCTS_DIR")
    item("TARGET", "PBXNativeTarget", name=name, productName=name, productReference="BUNDLE",
         productType="com.apple.product-type.bundle.ui-testing", buildConfigurationList="TARGETCFG",
         buildPhases=["COMPILE", "LINK"], buildRules=[], dependencies=[])
    compiled = [f"BUILD{index}" for index in range(len(sources))]
    for key, kind, files in [("COMPILE", "PBXSourcesBuildPhase", compiled), ("LINK", "PBXFrameworksBuildPhase", [])]:
        item(key, kind, buildActionMask="2147483647", files=files, runOnlyForDeploymentPostprocessing="0")
    for key, debug, settings in [
        ("CFG", "DEBUG", dict(SDKROOT="macosx", MACOSX_DEPLOYMENT_TARGET="27.0", SWIFT_VERSION="5.0",
                              CLANG_ENABLE_MODULES="YES")),
        ("TARGETCFG", "TARGETDEBUG", dict(PRODUCT_NAME=name, PRODUCT_BUNDLE_IDENTIFIER="dev.thrush.mutation.uitests",
                                         GENERATE_INFOPLIST_FILE="YES", CODE_SIGN_IDENTITY="-")),
    ]:
        item(key, "XCConfigurationList", buildConfigurations=[debug], defaultConfigurationIsVisible="0",
             defaultConfigurationName="Debug")
        item(debug, "XCBuildConfiguration", name="Debug", buildSettings=settings)
    with (project / "project.pbxproj").open("wb") as file:
        plistlib.dump(dict(archiveVersion="1", objectVersion="56", classes={}, objects=objects, rootObject="PROJECT"),
                      file)
    ref = (f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="TARGET" '
           f'BuildableName="{name}.xctest" BlueprintName="{name}" ReferencedContainer="container:{project.name}"/>')
    (shared / (name + ".xcscheme")).write_text(f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme version="1.7">
  <BuildAction parallelizeBuildables="NO" buildImplicitDependencies="YES"><BuildActionEntries>
    <BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO"
      buildForAnalyzing="YES">{ref}</BuildActionEntry>
  </BuildActionEntries></BuildAction>
  <TestAction buildConfiguration="Debug"><Testables><TestableReference skipped="NO">{ref}</TestableReference>
  </Testables></TestAction>
</Scheme>
""")
    derived = work / "DerivedData"
    run_logged(["xcodebuild", "-project", project, "-scheme", name, "-derivedDataPath", derived,
                "-destination", "platform=macOS", "build-for-testing"], out / "runner-build.log", 300)
    return next((derived / "Build/Products").glob("*.xctestrun"))


def configure(plan, built, **environment):
    """Sets environment variables for the plan's one test target, starting from the plan as it was `built`, and keeps
    XCTest's recording of the screen through the test when it passes, as it does when it fails, since the recording is
    how the app's motion is judged."""
    settings = plistlib.loads(built)
    target, = (value for key, value in settings.items() if not key.startswith("__"))
    target["EnvironmentVariables"].update(environment)
    target["SystemAttachmentLifetime"] = "keepAlways"
    plan.write_bytes(plistlib.dumps(settings))


def export_attachments(result, out, work):
    """Saves the test's screenshots, its recordings of the screen, and a spindump of the app when it stops answering,
    which shows whether its main thread was busy or waiting on the system."""
    exported = work / "attachments"
    run_logged(["xcrun", "xcresulttool", "export", "attachments", "--path", result,
                "--output-path", exported], out / "attachments.log", 90)
    for test in json.loads((exported / "manifest.json").read_text()):
        test_name = re.sub(r"\W", "", test.get("testIdentifier", "test").split("/")[-1])
        for attachment in test["attachments"]:
            label = attachment["suggestedHumanReadableName"]
            path = exported / Path(attachment["exportedFileName"]).name
            for prefix, name, suffix in (("Screen Recording", test_name, ".mp4"),
                                         ("Spindump", f"{test_name}-spindump", ".txt")):
                if label.startswith(prefix):
                    count = len(list(out.glob(f"{name}*{suffix}")))
                    shutil.copyfile(path, out / f"{name}{f'-{count + 1}' if count else ''}{suffix}")
            match = re.search(r"mutation__([a-z0-9-]+)__", label)
            if match and path.suffix == ".png":
                shutil.copyfile(path, out / (match[1] + ".png"))


def build_app(out, bundle=None):
    """Packages the app, unless it's given one already packaged, and saves what it was built from."""
    if bundle is None:
        subprocess.run([ROOT / "scripts/build.sh", "app"], cwd=ROOT, check=True, stdout=subprocess.DEVNULL)
        bundle = ROOT / ".build/app/Mutation.app"
    info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
    (out / "source.json").write_text(json.dumps(dict(
        commit=info["MutationGitCommit"], dirty=info["MutationWorktreeDirty"], toolchain=info["MutationToolchain"],
        os=subprocess.check_output(["sw_vers", "-productVersion"], text=True).strip()), indent=2) + "\n")
    return bundle


def build_server(out):
    """Builds thrush-server for release from the Thrush the app builds with, and returns its executable."""
    dependencies = json.loads(subprocess.check_output(["swift", "package", "show-dependencies", "--format", "json"],
                                                      cwd=ROOT, text=True))
    thrush = next(package["path"] for package in dependencies["dependencies"] if package["identity"] == "thrush")
    build = ["swift", "build", "--package-path", thrush, "--scratch-path", str(ROOT / ".build/thrush-server"),
             "-c", "release"]
    with (out / "server-build.log").open("xb") as log:
        subprocess.run([*build, "--product", "thrush-server"], stdout=log, stderr=subprocess.STDOUT,
                       timeout=900, check=True)
        directory = subprocess.check_output([*build, "--show-bin-path"], stderr=log, text=True, timeout=60).strip()
    return Path(directory) / "thrush-server"


@contextmanager
def thrush_server(executable, data, log):
    """Runs thrush-server with zsh on a free loopback port and yields its address."""
    with log.open("w") as output, subprocess.Popen(
        [executable, "--port", "0", "--data-dir", data, "--shell", "/bin/zsh"],
        cwd=ROOT, stdout=output, stderr=subprocess.STDOUT, start_new_session=True,
    ) as process:
        try:
            # Trust only the port bound by this process, read from its own output.
            listener = wait("thrush-server's loopback listener", lambda: re.search(
                r"Listening on: (http://127\.0\.0\.1:\d+)/", log.read_text(errors="replace")), 30, process)
            yield listener[1]
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGTERM)
                try:
                    process.wait(timeout=8)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid, signal.SIGKILL)
            process.wait()


def forget_e2e_app(**defaults):
    """Forgets everything the tests' copy saved, its windows, settings, favorites and sites' data, so each test starts
    as a first launch does, even after another test on the same Mac. Then it sets `defaults`, such as the update test's
    feed, which forgetting would otherwise take too."""
    subprocess.run(["defaults", "delete", E2E_APP], capture_output=True)
    for key, value in defaults.items():
        subprocess.run(["defaults", "write", E2E_APP, key, value], check=True)
    library = Path.home() / "Library"
    # A test that ran the app's own server leaves it running, so it ends with what it holds.
    try:
        process = json.loads((library / f"Application Support/{E2E_APP}/Server.json").read_text())["process"]
        arguments = subprocess.run(["ps", "-o", "args=", "-p", str(process)], capture_output=True, text=True).stdout
        if process > 0 and arguments.strip().endswith(" --server"):
            os.kill(process, signal.SIGTERM)
    except (OSError, ValueError, KeyError):
        pass
    for folder in (f"Application Support/{E2E_APP}", f"Saved Application State/{E2E_APP}.savedState",
                   f"WebKit/{E2E_APP}", f"HTTPStorages/{E2E_APP}", f"Caches/{E2E_APP}"):
        shutil.rmtree(library / folder, ignore_errors=True)


@contextmanager
def throwaway_identity(work):
    """Makes a code signing identity for this run alone, in a keychain of its own, and yields codesign's arguments for
    it. An app signed ad hoc requires its own hash, which no update could match, so the update test signs both
    versions with this."""
    keychain, name, password = work / "e2e.keychain-db", "Mutation UI Test", "mutation"
    openssl = ["/usr/bin/openssl"]
    subprocess.run([*openssl, "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", f"/CN={name}",
                    "-addext", "keyUsage=critical,digitalSignature", "-addext", "extendedKeyUsage=critical,codeSigning",
                    "-keyout", work / "e2e.key", "-out", work / "e2e.pem"], check=True, capture_output=True)
    subprocess.run([*openssl, "pkcs12", "-export", "-inkey", work / "e2e.key", "-in", work / "e2e.pem",
                    "-out", work / "e2e.p12", "-passout", f"pass:{password}"], check=True, capture_output=True)
    for command in (["create-keychain", "-p", password, keychain], ["unlock-keychain", "-p", password, keychain],
                    ["import", work / "e2e.p12", "-k", keychain, "-P", password, "-T", "/usr/bin/codesign"],
                    ["set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s", "-k", password, keychain]):
        subprocess.run(["security", *command], check=True, capture_output=True)
    try:
        yield ["--sign", name, "--keychain", keychain]
    finally:
        subprocess.run(["security", "delete-keychain", keychain], capture_output=True)


# The fake release's notes, as Mutation's are written: its features, then its bug fixes.
RELEASE_NOTES = """## New Features

- Release notes open in a panel of glass from the notification, from **Restart to Update…** and from the palette.
- What's New shows the running version's notes, which come from its release on GitHub.
- Notes draw their headings, bullets, `inline code` and [links](https://github.com/lostintangent/mutation).

## Bug Fixes

- Restart on the notification restarts into the new version, as Restart in the notes does.
- A long list of fixes scrolls between the header and the buttons, which stay where they are.
- The arrow keys, Space and Page Up and Down scroll the notes, as they scroll any page.
- Esc and ⌘W close the notes and leave the tab beneath them as it was.
- A click outside the notes closes them, as Later does.
- A link in the notes opens in a web tab beside the selected one.
- With no window open, the notes show in the middle of the screen.
- With Reduce Transparency, the panel is the theme's opaque backing with its outline.
- The last fix, which shows once the notes scroll.
"""


@contextmanager
def feed(bundle, work, signing):
    """Serves a feed whose latest release is the app tests' copy a version later, signed as the copy is. Its first answer,
    to the look the app takes as it opens, lists the copy's own version, as before a release is out, so the test's
    Check for Updates is what finds the new one. Yields the release's version for the test, and the default that points
    the copy at the feed."""
    info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
    running = info["CFBundleShortVersionString"]
    major, minor = (running.split(".") + ["0"])[:2]
    version = f"{major}.{int(minor) + 1}.0"
    site = work / "feed"
    newer = site / "Mutation.app"
    subprocess.run(["ditto", bundle, newer], check=True)
    for key in ("CFBundleShortVersionString", "CFBundleVersion"):
        subprocess.run(["plutil", "-replace", key, "-string", version, newer / "Contents/Info.plist"], check=True)
    subprocess.run(["codesign", "--force", *signing, "--options", "runtime", "--entitlements", ENTITLEMENTS, newer],
                   check=True, capture_output=True)
    subprocess.run(["ditto", "-c", "-k", "--keepParent", newer, site / "Mutation.zip"], check=True)
    shutil.rmtree(newer)

    listed = threading.Event()

    class Files(http.server.SimpleHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            if self.path == "/latest/download/release.json" and not listed.is_set():
                listed.set()
                self.path = "/running.json"
            super().do_GET()

    with LoopbackServer(("127.0.0.1", 0), functools.partial(Files, directory=site)) as server:
        address = f"http://127.0.0.1:{server.server_port}"
        def listing(tag):
            return json.dumps({"tag_name": f"v{tag}", "html_url": f"{address}/notes", "body": RELEASE_NOTES,
                "published_at": "2026-12-07T20:30:00Z",
                "assets": [{"name": "Mutation.zip", "browser_download_url": f"{address}/Mutation.zip"}]})
        release = listing(version)
        (site / "running.json").write_text(listing(running))
        # The feed's files sit where a release's do on GitHub, the latest's under latest/download and each tag's under
        # download/<tag>, where What's New in the new version asks for its own.
        for folder in (site / "latest/download", site / f"download/v{version}"):
            folder.mkdir(parents=True)
            (folder / "release.json").write_text(release)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            yield dict(MUTATION_UPDATE=version), dict(updates=f"{address}/latest/download/release.json")
        finally:
            server.shutdown()


@contextmanager
def page():
    """Serves a page headed "Mutation page" on a loopback port, for a terminal's link to open in a web tab, and three
    dark pages, one for each way a page gives its color: its theme color, its top edge and its color scheme."""
    pages = {
        "/theme": "<meta name=theme-color content=#0E1620><style>html { background: #0E1620; color: #D8E0EA }</style>"
                  "<title>Theme page</title><h1>Theme page</h1>",
        "/edge": "<style>body { margin: 0 } main { padding: 1px 16px; background: #1F2D3A; color: #fff }</style>"
                 "<title>Edge page</title><main><h1>Edge page</h1>" + "<p>A line of the page.</p>" * 40 + "</main>",
        "/scheme": "<meta name=color-scheme content=dark><title>Scheme page</title><h1>Scheme page</h1>",
    }

    class Page(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            body = ("<!doctype html>" + pages.get(self.path, "<title>Mutation page</title><h1>Mutation page</h1>")
                    ).encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):
            pass

    with LoopbackServer(("127.0.0.1", 0), Page) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            yield f"http://127.0.0.1:{server.server_port}/"
        finally:
            server.shutdown()


def system_events(command):
    """Gets or sets a setting of this Mac's through System Events, and returns its answer."""
    script = 'tell application "System Events" to ' + command
    result = subprocess.run(["osascript", "-e", script], capture_output=True, text=True, timeout=60)
    if result.returncode:
        raise RuntimeError(f"System Events couldn't {command}: {result.stderr.strip()}")
    return result.stdout.strip()


def is_dark():
    """Whether this Mac is in Dark. Reading it, as reading the desktop, goes around System Events, which asks a person
    for permission the first time, so a run on a Mac that's already as the test wants never asks."""
    return read_default("-g", "AppleInterfaceStyle") == "Dark"


def set_dark(on):
    system_events(f"tell appearance preferences to set dark mode to {str(on).lower()}")


def desktop_picture():
    """The main display's desktop picture, read through AppKit."""
    script = ('ObjC.import("AppKit"); '
              '$.NSWorkspace.sharedWorkspace.desktopImageURLForScreen($.NSScreen.mainScreen).path.js')
    return subprocess.run(["osascript", "-l", "JavaScript", "-e", script], capture_output=True, text=True,
                          timeout=60, check=True).stdout.strip()


def read_default(domain, key):
    """A default as `defaults read` prints it, or None when it isn't set."""
    result = subprocess.run(["defaults", "read", domain, key], capture_output=True, text=True)
    return result.stdout.strip() if result.returncode == 0 else None


@contextmanager
def persons_mac(appearance, reduces_transparency=False, reduces_motion=False):
    """Gives a test the Mac a person has, then puts this one back as it was. The hosted image turns on Reduce
    Transparency and Reduce Motion, which take the app's glass and motion away, so both go off, unless
    `reduces_transparency` or `reduces_motion` asks for a person who keeps that one on. It also leaves the
    desktop solid black, which gives glass nothing to show, so a black desktop gets one of macOS's own pictures.
    `appearance` puts the Mac in Dark or Light, since the apps follow the system. Each prints what it reads back, and
    the desktop the picture it sets, so the log shows the Mac the test saw."""
    access = "com.apple.universalaccess"
    reductions = {key: read_default(access, key) for key in ("reduceTransparency", "reduceMotion")}
    dark = None if appearance is None else is_dark()
    switches = dark is not None and dark != (appearance == "dark")
    black = Path(desktop_picture()).name == Path(BLACK).name
    try:
        for key in reductions:
            on = {"reduceTransparency": reduces_transparency, "reduceMotion": reduces_motion}[key]
            subprocess.run(["defaults", "write", access, key, "-bool", str(on).lower()], check=False)
            print(f"{key}: {read_default(access, key)}", flush=True)
        if black:
            system_events(f'set picture of every desktop to "{PICTURE}"')
            # System Events goes on answering with the picture it first saw, so this names the one the run set.
            print(f"desktop: {PICTURE}", flush=True)
        if switches:
            set_dark(appearance == "dark")
        if appearance is not None:
            print(f"dark mode: {str(is_dark()).lower()}", flush=True)
        yield
    finally:
        for key, was in reductions.items():
            value = ["-bool", "true" if was == "1" else "false"]
            restore = ["delete", access, key] if was is None else ["write", access, key, *value]
            subprocess.run(["defaults", *restore], check=False, capture_output=True)
        if switches:
            set_dark(dark)
        if black:
            system_events(f'set picture of every desktop to "{BLACK}"')


def run(name, source, out, work, plan, built, app, server_executable, args):
    """Runs one file's tests, each on its own after the app forgets, against a copy of the app, a server, a page and,
    for the update test, a feed of its own, so it starts as it would alone."""
    # A copy under its own bundle ID keeps its own windows, defaults and saved state. Without the login item, and
    # with a server of its own, it never touches the app's server or shells, or the Mutation someone uses.
    bundle = work / "Mutation.app"
    shutil.copytree(app, bundle, symlinks=True)
    shutil.rmtree(bundle / "Contents/Library/LaunchAgents", ignore_errors=True)
    subprocess.run(["plutil", "-replace", "CFBundleIdentifier", "-string", E2E_APP,
                    bundle / "Contents/Info.plist"], check=True)
    updates = name == "update"
    with ExitStack() as stack:
        signing = stack.enter_context(throwaway_identity(work)) if updates else ["--sign", "-"]
        subprocess.run(["codesign", "--force", *signing, "--options", "runtime", "--entitlements",
                        ENTITLEMENTS, bundle], check=True, capture_output=True)
        server = stack.enter_context(thrush_server(server_executable, work / "data", out / "server.log"))
        address = stack.enter_context(page())
        update, defaults = stack.enter_context(feed(bundle, work, signing)) if updates else ({}, {})
        configure(plan, built, MUTATION_APP=str(bundle), MUTATION_SERVER=server, MUTATION_PAGE=address, **update)
        failures = []
        with persons_mac(args.appearance, args.reduce_transparency, args.reduce_motion):
            # Each test runs on its own after the app forgets, so it starts as a first launch does, whatever the
            # test before it left open.
            for test in re.findall(r"^    func (test\w+)\(", source.read_text(), re.M):
                forget_e2e_app(**defaults)
                (work / test).mkdir()
                result = work / test / "result.xcresult"
                try:
                    run_logged(["xcodebuild", "test-without-building", "-xctestrun", plan,
                                "-destination", "platform=macOS", "-parallel-testing-enabled", "NO",
                                "-only-testing", f"{BUNDLE}/{source.stem}/{test}",
                                "-resultBundlePath", result], out / (name + ".log"), 900, append=True)
                except RuntimeError as failure:
                    failures.append(failure)
                finally:
                    if result.exists():
                        export_attachments(result, out, work / test)
        if failures:
            raise failures[0]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tests", nargs="*", metavar="test",
                        help="The tests to run, or all. Leave them out with --build-only to compile every UI test.")
    parser.add_argument("--build-only", action="store_true", help="Compile the tests without driving the app.")
    parser.add_argument("--app", type=Path, help="Drive this packaged app rather than building one, as the UI tests "
                        "workflow drives CI's.")
    parser.add_argument("--appearance", choices=("dark", "light"), help="Put this Mac in Dark or Light for the tests.")
    parser.add_argument("--reduce-transparency", action="store_true",
                        help="Keep Reduce Transparency on for the tests, as some people do.")
    parser.add_argument("--reduce-motion", action="store_true",
                        help="Keep Reduce Motion on for the tests, as some people do.")
    args = parser.parse_args()
    names = list(TESTS) if args.tests == ["all"] else args.tests
    if any(name not in TESTS for name in names) or not (names or args.build_only):
        parser.error(f"Choose all or any of {', '.join(TESTS)}.")
    os.environ.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")
    ui = ROOT / ".build/ui"
    # What the tests share, the bundle's build log and what the app was built from, lands beside each test's folder.
    shared = ui / ("all" if not names else "")
    outs = {name: ui / name for name in names}
    for folder in [*outs.values(), *([shared] if not names else [])]:
        shutil.rmtree(folder, ignore_errors=True)
        folder.mkdir(parents=True)
    for log in ("runner-build.log", "server-build.log", "source.json"):
        (shared / log).unlink(missing_ok=True)
    report_failures(ui)
    with tempfile.TemporaryDirectory(prefix="mutation-ui-test-") as directory:
        work = Path(directory)
        # CI compiles every UI test on each push, since only a dispatched run drives one.
        plan = build_test_runner(work, shared, [TESTS[name] for name in names] or list(TESTS.values()))
        if args.build_only:
            return
        built = plan.read_bytes()
        app, server_executable = build_app(shared, args.app and args.app.resolve()), build_server(shared)
        failed = 0
        for name in names:
            (work / name).mkdir()
            try:
                run(name, TESTS[name], outs[name], work / name, plan, built, app, server_executable, args)
            except Exception as failure:
                failed += 1
                first = next(iter(str(failure).splitlines()), "")
                print(f"{TESTS[name].stem} failed: {type(failure).__name__}: {first}\nCaptures and logs: {outs[name]}",
                      flush=True)
            else:
                print(f"{TESTS[name].stem} passed.", flush=True)
            finally:
                # Each file's copy of the app goes with it, as it did when each file ran alone, so Launch Services never
                # opens an earlier file's copy, which shares the bundle ID, for a later file.
                shutil.rmtree(work / name, ignore_errors=True)
    if failed:
        sys.exit(1)


if __name__ == "__main__":
    main()
