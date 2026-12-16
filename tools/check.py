#!/usr/bin/env python3
"""The one check command: `python tools/check.py` (Python standard library only).

It does three things, in this order:
1. Repo rules: every rule in RULES reads the repo's files and returns its failures.
2. Self-test: every rule has mutants (the same files with one thing broken). A rule that does not fail on
   its own mutant cannot catch the real thing, so that fails the run too.
3. `swift test --package-path Core`, when `swift` is on PATH. Without swift the run says it is NOT a full
   run and exits 0, or exits 1 when CHECK_REQUIRE_SWIFT=1 (CI sets it).

The workflow rules read YAML line by line (no YAML library in the standard library). They expect the plain
block style the workflows are written in: one key per line, no flow mappings, no quoted keys, no anchors.
docs/ci-and-release.md describes every rule.
"""
from __future__ import annotations

import os
import plistlib
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Callable, NamedTuple

ROOT = Path(__file__).resolve().parent.parent

WORKFLOW_DIR = ".github/workflows/"
PR_CHECK = WORKFLOW_DIR + "pr-check.yml"
IOS = WORKFLOW_DIR + "ios.yml"
PBXPROJ = "App/Roundsmith.xcodeproj/project.pbxproj"
PRIVACY = "App/Roundsmith/PrivacyInfo.xcprivacy"

# The signing secrets, and the one workflow that may read them.
SIGNING_SECRETS = {"APPLE_TEAM_ID", "ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY"}

# Modules a Swift file may import, by area. Anything else fails, so a new framework is a visible change
# to this file (a sensitive diff the reviewer reads), not a silent one.
CORE_SOURCE_IMPORTS = {"Foundation"}
CORE_TEST_IMPORTS = {"Foundation", "Testing", "XCTest", "WorkoutCore"}
APP_IMPORTS = {
    "Foundation", "SwiftUI", "SwiftData", "Observation", "UIKit",
    "AVFoundation", "AVFAudio", "AudioToolbox", "CoreHaptics", "OSLog", "os",
    "WorkoutCore", "Roundsmith", "Testing", "XCTest",
}
# Networking APIs that need no import of their own (Foundation and SwiftUI carry them), as regular
# expressions, and URL schemes: a call like `Data(contentsOf:)` fetches whatever URL it is given, so no web
# address may appear in the Swift sources at all.
NETWORK_SYMBOLS = (
    r"\bNS(?:Mutable)?URL(?:Session|Request|Connection)\w*", r"\bURL(?:Session|Request)\w*",
    r"\bNW(?:Connection|Listener|PathMonitor|Browser|Endpoint)\w*",
    r"\bWKWebView\w*", r"\bSFSafariViewController\b", r"\bAsyncImage\b",
    r"\bCFSocket\w*", r"\bCF(?:Read|Write|HTTP)?Stream\w*", r"\bCFNetwork\w*", r"\bgetStreamsToHost\b",
    r"\b(?:https?|wss?|ftp)://",
)
# The project is Swift only; a file of another language would be compiled unseen by the Swift rules.
OTHER_SOURCE_SUFFIXES = (".m", ".mm", ".c", ".cc", ".cpp", ".h", ".hpp", ".s", ".metal")
BACKGROUND_MODES = {"audio"}

TEXT_SUFFIXES = (".yml", ".yaml", ".swift", ".pbxproj", ".xcprivacy", ".plist", ".resolved", ".entitlements")
TEXT_NAMES = (".gitignore",)


class Repo(NamedTuple):
    """What the rules read.

    files:      path -> text, for the kinds of file the rules read (TEXT_SUFFIXES, TEXT_NAMES)
    paths:      every path git tracks or would add (untracked and not ignored), so a local run sees what
                is about to be committed
    unreadable: paths of those kinds that could not be read as UTF-8 text
    """
    files: dict[str, str]
    paths: frozenset[str]
    unreadable: tuple[str, ...] = ()

    def edit(self, path: str, change: Callable[[str], str]) -> "Repo":
        if path not in self.files:
            raise MutantError(f"{path} is not in the repo")
        new = change(self.files[path])
        if new == self.files[path]:
            raise MutantError(f"the edit left {path} unchanged")
        return self.put(path, new)

    def put(self, path: str, text: str) -> "Repo":
        return self._replace(files={**self.files, path: text}, paths=self.paths | {path})

    def drop(self, path: str) -> "Repo":
        if path not in self.files:
            raise MutantError(f"{path} is not in the repo")
        return self._replace(files={p: t for p, t in self.files.items() if p != path}, paths=self.paths - {path})

    def track(self, path: str) -> "Repo":
        """The same repo with one more path (its content is not read by any rule)."""
        return self._replace(paths=self.paths | {path})

    def under(self, prefix: str, suffix: str = "") -> list[str]:
        return sorted(p for p in self.files if p.startswith(prefix) and p.endswith(suffix))

    def workflows(self) -> list[str]:
        return [p for p in self.under(WORKFLOW_DIR) if p.endswith((".yml", ".yaml"))]


class MutantError(Exception):
    """A mutant could not be built, so it proves nothing."""


def git_lines(*args: str) -> list[str]:
    out = subprocess.run(["git", "-C", str(ROOT), *args], check=True, capture_output=True, text=True,
                         encoding="utf-8").stdout
    return [line for line in out.split("\0") if line]


def load_repo() -> Repo:
    paths = set(git_lines("ls-files", "-z")) | set(git_lines("ls-files", "-z", "--others", "--exclude-standard"))
    paths = {path for path in paths if (ROOT / path).is_file()}
    files, unreadable = {}, []
    for path in sorted(paths):
        name = path.rsplit("/", 1)[-1]
        if not (name.endswith(TEXT_SUFFIXES) or name in TEXT_NAMES):
            continue
        try:
            files[path] = (ROOT / path).read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            unreadable.append(path)
    return Repo(files, frozenset(paths), tuple(unreadable))


# ---------------------------------------------------------------------------------------------------------
# Reading workflow YAML, line by line
# ---------------------------------------------------------------------------------------------------------

def indent_of(line: str) -> int:
    return len(line) - len(line.lstrip(" "))


def strip_comment(line: str) -> str:
    """Drop a `# comment` (a `#` at the start of the line or after a space)."""
    return re.sub(r"(^|\s)#.*$", "", line).rstrip()


def code_lines(text: str) -> list[tuple[int, str]]:
    """(line number, line) for every line that is not blank and not a whole-line comment.

    A trailing `# comment` stays on the line: a `#` inside a quoted string is not a comment, so cutting
    there could hide the rest of the line from a rule. Rules that scan these lines therefore also see
    trailing comments (keep words like `secrets` out of them, or put the comment on its own line)."""
    return [(number, line) for number, line in enumerate(text.splitlines(), 1)
            if line.strip() and not line.lstrip().startswith("#")]


def top_block(text: str, key: str) -> tuple[str, list[str]] | None:
    """The value on a top-level `key:` line and the stripped lines indented under it. None when absent."""
    lines = [strip_comment(line) for _, line in code_lines(text)]
    for i, line in enumerate(lines):
        m = re.match(rf"^['\"]?{re.escape(key)}['\"]?:(.*)$", line)
        if m:
            children = []
            for nxt in lines[i + 1:]:
                if indent_of(nxt) == 0:
                    break
                children.append(nxt)
            return m.group(1).strip(), children
    return None


def direct_children(block: list[str]) -> list[str]:
    """The lines of a block at its shallowest indent, stripped."""
    if not block:
        return []
    depth = min(indent_of(line) for line in block)
    return [line.strip() for line in block if indent_of(line) == depth]


def jobs_of(text: str) -> dict[str, list[str]]:
    """Job name -> the lines of that job's body."""
    block = top_block(text, "jobs")
    if block is None:
        return {}
    jobs: dict[str, list[str]] = {}
    lines = block[1]
    if not lines:
        return {}
    depth = min(indent_of(line) for line in lines)
    current = None
    for line in lines:
        if indent_of(line) == depth:
            current = line.strip().split(":", 1)[0].strip("'\"")
            jobs[current] = []
        elif current is not None:
            jobs[current].append(line)
    return jobs


def parent_key(lines: list[str], index: int) -> str | None:
    """The key of the nearest line above `lines[index]` that is indented less (its YAML parent)."""
    depth = indent_of(lines[index])
    for line in reversed(lines[:index]):
        if line.strip() and not line.lstrip().startswith("#") and indent_of(line) < depth:
            return line.strip().lstrip("- ").split(":", 1)[0].strip()
    return None


def step_of(lines: list[str], index: int) -> list[str] | None:
    """The lines of the workflow step that contains `lines[index]`, or None when it is not inside a step."""
    start = None
    for i in range(index, -1, -1):
        if re.match(r"^\s*-\s", lines[i]) and indent_of(lines[i]) < indent_of(lines[index]):
            if parent_key(lines, i) == "steps":
                start = i
            break
    if start is None:
        return None
    end = start + 1
    while end < len(lines) and (not lines[end].strip() or indent_of(lines[end]) > indent_of(lines[start])):
        end += 1
    return lines[start:end]


def step_keys(step: list[str]) -> set[str]:
    """The keys of a step (`name`, `env`, `run`, `uses`, ...), from the lines step_of returned."""
    first = re.sub(r"^-\s+", lambda m: " " * len(m.group(0)), step[0].lstrip())
    depth = indent_of(step[0]) + indent_of(first)
    lines = [" " * indent_of(step[0]) + first] + step[1:]
    return {line.strip().split(":", 1)[0] for line in lines
            if line.strip() and not line.lstrip().startswith("#") and indent_of(line) == depth}


def run_blocks(text: str) -> list[tuple[int, str]]:
    """(line number of the `run:` key, the script) for every `run:` in a workflow."""
    lines = text.splitlines()
    blocks = []
    i = 0
    while i < len(lines):
        m = re.match(r"^(\s*)(-\s+)?['\"]?run['\"]?:\s*(.*)$", lines[i])
        if not m:
            i += 1
            continue
        key_indent = len(m.group(1)) + len(m.group(2) or "")
        value = m.group(3)
        body = [value]
        j = i + 1
        # A block scalar (`run: |`) and a folded plain scalar both continue on deeper-indented lines.
        while j < len(lines) and (not lines[j].strip() or indent_of(lines[j]) > key_indent):
            body.append(lines[j])
            j += 1
        blocks.append((i + 1, "\n".join(body)))
        i = j
    return blocks


# ---------------------------------------------------------------------------------------------------------
# Workflow rules
# ---------------------------------------------------------------------------------------------------------

def rule_workflows_exist(repo: Repo) -> list[str]:
    return [f"{path}: missing" for path in (PR_CHECK, IOS) if path not in repo.files]


USES_OK = re.compile(r"^[\w.-]+/[\w./-]+@[0-9a-f]{40}$")
VERSION_COMMENT = re.compile(r"^#\s*v\d+\.\d+\.\d+\b")


def rule_actions_pinned(repo: Repo) -> list[str]:
    fails = []
    for path in repo.workflows():
        for number, line in enumerate(repo.files[path].splitlines(), 1):
            m = re.match(r"^\s*(?:-\s+)?uses:\s+(\S+)\s*(.*)$", line)
            if not m:
                # `uses` as a key in any other shape (a flow mapping, a quoted key, `uses :`) is refused,
                # because this rule would not read its value.
                if re.search(r"\buses['\"]?\s*:", line) and not line.lstrip().startswith("#"):
                    fails.append(f"{path}:{number}: write `uses:` as a plain `uses: owner/repo@<sha> # vX.Y.Z` line")
                continue
            ref, rest = m.group(1).strip("'\""), m.group(2)
            if ref.startswith("./"):
                continue  # a workflow or action in this repo: it has the same commit as its caller
            if not USES_OK.match(ref):
                fails.append(f"{path}:{number}: `uses: {ref}` is not pinned to a full 40-hex commit SHA")
            elif not VERSION_COMMENT.match(rest):
                fails.append(f"{path}:{number}: `uses: {ref}` needs a `# vX.Y.Z` comment naming the release")
    return fails


def rule_top_permissions(repo: Repo) -> list[str]:
    fails = []
    for path in repo.workflows():
        block = top_block(repo.files[path], "permissions")
        if block is None:
            fails.append(f"{path}: no top-level `permissions:` (it must be `contents: read`)")
        elif block[0] or [line.strip() for line in block[1]] != ["contents: read"]:
            got = block[0] or ", ".join(line.strip() for line in block[1]) or "empty"
            fails.append(f"{path}: top-level permissions must be exactly `contents: read`, found: {got}")
    return fails


EXPRESSION_PARENTS = {"env", "outputs", "concurrency"}


def rule_no_expression_in_run(repo: Repo) -> list[str]:
    fails = []
    for path in repo.workflows():
        text = repo.files[path]
        in_run = set()
        for number, script in run_blocks(text):
            for offset, line in enumerate(script.split("\n")):
                in_run.add(number + offset)
                if "${{" in line:
                    fails.append(f"{path}:{number + offset}: `${{{{ }}}}` inside a `run:` script; "
                                 "pass the value through the step's `env:`")
        # Outside `run:`, an expression may only be the value of an `if:`, or of a key directly under
        # `env:`, `outputs:` or `concurrency:`. Anything else (`shell:`, an action input, a continuation
        # line) could carry a script this rule does not read.
        lines = text.splitlines()
        for index, line in enumerate(lines):
            number = index + 1
            if "${{" not in line or number in in_run or line.lstrip().startswith("#"):
                continue
            m = re.match(r"^\s*(?:-\s+)?([\w-]+):\s+\S", line)
            if not m or not (m.group(1) == "if" or parent_key(lines, index) in EXPRESSION_PARENTS):
                fails.append(f"{path}:{number}: `${{{{ }}}}` is allowed only in `if:` and directly under "
                             "`env:`, `outputs:` or `concurrency:`")
    return fails


def rule_job_timeouts(repo: Repo) -> list[str]:
    fails = []
    for path in repo.workflows():
        jobs = jobs_of(repo.files[path])
        if not jobs:
            fails.append(f"{path}: no jobs found")
        for name, body in jobs.items():
            if not any(re.match(r"^timeout-minutes:\s*\d+$", line) for line in direct_children(body)):
                fails.append(f"{path}: job `{name}` has no `timeout-minutes: <number>`")
    return fails


def rule_secrets(repo: Repo) -> list[str]:
    """Only ios.yml reads secrets: the four signing ones, each as the whole value of an env variable."""
    fails = []
    for path in repo.workflows():
        lines = repo.files[path].splitlines()
        for number, line in code_lines(repo.files[path]):
            if "pull_request_target" in line:
                fails.append(f"{path}:{number}: `pull_request_target` runs PR code with secrets; "
                             "use plain `pull_request`")
            if not re.search(r"\bsecrets\b", line, re.I):
                continue
            if path != IOS:
                fails.append(f"{path}:{number}: a secret is referenced; only ios.yml may read secrets")
                continue
            m = re.match(r"^\s+[A-Z][A-Z0-9_]*:\s*\$\{\{\s*secrets\.(\w+)\s*\}\}\s*$", line)
            if not m:
                fails.append(f"{path}:{number}: a secret must be the whole value of an `env:` variable "
                             "(`NAME: ${{ secrets.X }}`)")
            elif m.group(1) not in SIGNING_SECRETS:
                fails.append(f"{path}:{number}: `secrets.{m.group(1)}` is not one of the signing secrets "
                             f"({', '.join(sorted(SIGNING_SECRETS))})")
            else:
                # Only the script of one step may see it: not a whole job, and not an action.
                step = step_of(lines, number - 1)
                keys = step_keys(step) if step else set()
                if parent_key(lines, number - 1) != "env" or "run" not in keys or "uses" in keys:
                    fails.append(f"{path}:{number}: a secret belongs in the `env:` of one `run:` step, not in a "
                                 "job's or workflow's `env:` and not in a step that `uses:` an action")
    return fails


def rule_triggers(repo: Repo) -> list[str]:
    """pr-check runs on pull_request and push with read-only permissions; ios.yml only by hand."""
    fails = []
    allowed = {PR_CHECK: {"pull_request", "push"}, IOS: {"workflow_dispatch"}}
    for path in repo.workflows():
        text = repo.files[path]
        block = top_block(text, "on")
        if block is None or block[0]:
            fails.append(f"{path}: `on:` must be a block with one trigger per line")
            continue
        triggers = {line.split(":", 1)[0] for line in direct_children(block[1])}
        if path in allowed and triggers != allowed[path]:
            fails.append(f"{path}: triggers must be {sorted(allowed[path])}, found {sorted(triggers)}")
        if path != IOS:
            for number, line in code_lines(text):
                if re.search(r":\s*write\b|\bwrite-all\b", line):
                    fails.append(f"{path}:{number}: a write permission in a workflow that runs PR code")
    return fails


def rule_concurrency(repo: Repo) -> list[str]:
    """ios.yml queues in the group `ios-mac` and is never cancelled; pr-check stays out of that group."""
    fails = []
    for path in repo.workflows():
        block = top_block(repo.files[path], "concurrency")
        children = direct_children(block[1]) if block else []
        group = next((c.split(":", 1)[1].strip() for c in children if c.startswith("group:")), None)
        cancel = next((c.split(":", 1)[1].strip() for c in children if c.startswith("cancel-in-progress:")),
                      None)
        if path == IOS:
            if group != "ios-mac" or cancel != "false":
                fails.append(f"{path}: concurrency must be group `ios-mac` with `cancel-in-progress: false`")
        elif any("ios-mac" in line for _, line in code_lines(repo.files[path])):
            fails.append(f"{path}: uses the `ios-mac` group, which belongs to ios.yml alone")
        elif path == PR_CHECK and (group is None or cancel is None):
            fails.append(f"{path}: needs a top-level concurrency group and `cancel-in-progress`")
    return fails


def rule_xcode_pin(repo: Repo) -> list[str]:
    """Both Mac workflows build with the same pinned Xcode, so a PR compiles what a release compiles."""
    pins = {}
    fails = []
    for path in (PR_CHECK, IOS):
        text = repo.files.get(path, "")
        version = re.findall(r'^\s+XCODE:\s*"([\d.]+)"', text, re.M)
        build = re.findall(r'^\s+XCODE_BUILD:\s*"(\w+)"', text, re.M)
        if len(version) != 1 or len(build) != 1:
            fails.append(f'{path}: needs exactly one `XCODE: "<version>"` and one `XCODE_BUILD: "<id>"`')
        else:
            pins[path] = (version[0], build[0])
        if 'xcode-select -s "/Applications/Xcode_${XCODE}.app"' not in text:
            fails.append(f"{path}: no `xcode-select` of the pinned Xcode")
    if len(pins) == 2 and pins[PR_CHECK] != pins[IOS]:
        fails.append(f"Xcode pins differ: pr-check.yml {pins[PR_CHECK]}, ios.yml {pins[IOS]}")
    return fails


# ---------------------------------------------------------------------------------------------------------
# Swift source rules
# ---------------------------------------------------------------------------------------------------------

IMPORT = re.compile(
    r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|package|internal|fileprivate|private)\s+)?import\s+"
    r"(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?([A-Za-z_]\w*)", re.M)


def imports_of(text: str) -> list[str]:
    # One statement at a time, so `import A; import B` yields both.
    return [module for statement in re.split(r"[;\n]", text) for module in IMPORT.findall(statement)]


def check_imports(repo: Repo, paths: list[str], allowed: set[str], why: str) -> list[str]:
    fails = []
    for path in paths:
        for module in imports_of(repo.files[path]):
            if module not in allowed:
                fails.append(f"{path}: `import {module}`: {why}")
    return fails


def rule_core_foundation_only(repo: Repo) -> list[str]:
    sources = repo.under("Core/Sources/", ".swift")
    fails = [] if sources else ["Core/Sources/: no Swift sources found"]
    fails += check_imports(repo, sources, CORE_SOURCE_IMPORTS,
                           "Core/ imports Foundation only (no UI, storage or audio framework)")
    fails += check_imports(repo, repo.under("Core/Tests/", ".swift"), CORE_TEST_IMPORTS,
                           "Core tests import only Foundation, Testing, XCTest and WorkoutCore")
    return fails


def rule_app_imports(repo: Repo) -> list[str]:
    sources = [p for p in repo.under("App/", ".swift") if not p.endswith("/Package.swift")]
    fails = [] if sources else ["App/: no Swift sources found"]
    return fails + check_imports(repo, sources, APP_IMPORTS,
                                 "not on the app's import list (APP_IMPORTS in tools/check.py); a networking, "
                                 "analytics or third-party module never goes on it")


def swift_code(line: str) -> str:
    """A Swift line without its `//` comment. A `//` inside a string literal is kept (it is not a comment)."""
    in_string = False
    i = 0
    while i < len(line):
        ch = line[i]
        if in_string and ch == "\\":
            i += 2
            continue
        if ch == '"':
            in_string = not in_string
        elif not in_string and line.startswith("//", i):
            return line[:i]
        i += 1
    return line


def rule_no_networking(repo: Repo) -> list[str]:
    fails = []
    symbols = re.compile("|".join(NETWORK_SYMBOLS))
    for path in repo.under("App/", ".swift") + repo.under("Core/", ".swift"):
        for number, line in enumerate(repo.files[path].splitlines(), 1):
            m = symbols.search(swift_code(line))
            if m:
                fails.append(f"{path}:{number}: `{m.group(0)}` is a networking API or a web address; the app "
                             "makes no network request")
    return fails


def rule_swift_only(repo: Repo) -> list[str]:
    return [f"{path}: not a Swift file; the Swift rules cannot read it, and the project is Swift only"
            for path in sorted(repo.paths)
            if path.startswith(("App/", "Core/")) and path.lower().endswith(OTHER_SOURCE_SUFFIXES)]


def rule_readable(repo: Repo) -> list[str]:
    return [f"{path}: not UTF-8 text, so no rule could read it (a property list must be in XML form)"
            for path in repo.unreadable]


def rule_no_remote_packages(repo: Repo) -> list[str]:
    fails = []
    for path in repo.under("App/", ".pbxproj"):
        for number, line in enumerate(repo.files[path].splitlines(), 1):
            if "XCRemoteSwiftPackageReference" in line or "repositoryURL" in line:
                fails.append(f"{path}:{number}: a remote Swift package; the app has no third-party packages")
    for path in repo.under("App/", "Package.swift") + repo.under("Core/", "Package.swift"):
        for number, line in enumerate(repo.files[path].splitlines(), 1):
            if re.search(r"\.package\s*\(", swift_code(line)):
                fails.append(f"{path}:{number}: a package dependency; `Core/` and `App/` depend on no package "
                             "but each other")
    for path in sorted(repo.paths):
        name = path.rsplit("/", 1)[-1]
        if name in ("Package.resolved", "Podfile", "Podfile.lock", "Cartfile", "Cartfile.resolved"):
            fails.append(f"{path}: a dependency manager file; the app has no third-party packages")
    return fails


# ---------------------------------------------------------------------------------------------------------
# Project, privacy and repo rules
# ---------------------------------------------------------------------------------------------------------

def rule_privacy_manifest(repo: Repo) -> list[str]:
    if PRIVACY not in repo.files:
        return [f"{PRIVACY}: missing (it must be inside the app target's folder)"]
    try:
        manifest = plistlib.loads(repo.files[PRIVACY].encode("utf-8"))
    except Exception as error:  # plistlib raises several unrelated types on a bad file
        return [f"{PRIVACY}: not a readable property list ({error})"]
    if not isinstance(manifest, dict):
        return [f"{PRIVACY}: the top level is not a dictionary"]
    fails = []
    if manifest.get("NSPrivacyTracking") is not False:
        fails.append(f"{PRIVACY}: NSPrivacyTracking must be present and false")
    for key in ("NSPrivacyTrackingDomains", "NSPrivacyCollectedDataTypes"):
        if manifest.get(key) != []:
            fails.append(f"{PRIVACY}: {key} must be present and empty (nothing is collected)")
    if not isinstance(manifest.get("NSPrivacyAccessedAPITypes"), list):
        fails.append(f"{PRIVACY}: NSPrivacyAccessedAPITypes must be present (an array)")
    return fails


def pbx_settings(text: str, key: str) -> list[str]:
    """Every value the project gives a build setting, conditional forms (`"KEY[sdk=...]"`) included."""
    pattern = rf'^\s*"?{re.escape(key)}(?:\[[^\]]*\])*"? = ([^;]*);'
    return [value.strip().strip('"') for value in re.findall(pattern, text, re.M)]


def rule_project_identity(repo: Repo) -> list[str]:
    """iPhone only, the app's bundle ID, iOS 18, Swift 6, and no background mode but `audio`."""
    if PBXPROJ not in repo.files:
        return [f"{PBXPROJ}: missing"]
    text = repo.files[PBXPROJ]
    fails = []
    families = pbx_settings(text, "TARGETED_DEVICE_FAMILY")
    if not families or set(families) != {"1"}:
        fails.append(f"{PBXPROJ}: TARGETED_DEVICE_FAMILY must be 1 (iPhone) in every configuration, "
                     f"found {sorted(set(families)) or 'none'}")
    if "com.roundsmith.app" not in pbx_settings(text, "PRODUCT_BUNDLE_IDENTIFIER"):
        fails.append(f"{PBXPROJ}: no target has the bundle ID com.roundsmith.app")
    for key, want in (("IPHONEOS_DEPLOYMENT_TARGET", "18.0"), ("SWIFT_VERSION", "6.0")):
        got = pbx_settings(text, key)
        if not got or set(got) != {want}:
            fails.append(f"{PBXPROJ}: {key} must be {want} everywhere it is set, found {sorted(set(got)) or 'none'}")
    modes: set[str] = set()
    for value in pbx_settings(text, "INFOPLIST_KEY_UIBackgroundModes"):
        modes |= set(value.replace(",", " ").split())
    if "UIBackgroundModes" in re.sub(r"INFOPLIST_KEY_UIBackgroundModes", "", text):
        fails.append(f"{PBXPROJ}: UIBackgroundModes set in a way this check does not read")
    for path in repo.under("App/", ".plist"):
        try:
            plist = plistlib.loads(repo.files[path].encode("utf-8"))
        except Exception as error:
            fails.append(f"{path}: not a readable property list ({error})")
            continue
        if isinstance(plist, dict):
            modes |= set(plist.get("UIBackgroundModes", []))
    if modes - BACKGROUND_MODES:
        fails.append(f"App/: background mode {sorted(modes - BACKGROUND_MODES)}; only `audio` is allowed, "
                     "for spoken cues with the screen locked")
    return fails


def rule_store_private(repo: Repo) -> list[str]:
    fails = [f"{path}: tracked; `store/` holds private notes and is never committed"
             for path in sorted(repo.paths) if path.startswith("store/")]
    ignore = repo.files.get(".gitignore", "")
    if not re.search(r"^/?store/\s*$", ignore, re.M):
        fails.append(".gitignore: no `store/` line")
    for path in sorted(repo.paths):
        if path.endswith((".p8", ".p12", ".mobileprovision", ".cer")):
            fails.append(f"{path}: signing material is tracked; it lives only in GitHub secrets")
    return fails


# ---------------------------------------------------------------------------------------------------------
# Rules and their mutants
# ---------------------------------------------------------------------------------------------------------

Mutant = tuple[str, Callable[[Repo], Repo]]


def sub(path: str, pattern: str, replacement: str, count: int = 1) -> Callable[[Repo], Repo]:
    """A mutant that rewrites `pattern` in one file."""
    return lambda repo: repo.edit(path, lambda text: re.sub(pattern, replacement, text, count=count, flags=re.M))


def add(path: str, text: str) -> Callable[[Repo], Repo]:
    return lambda repo: repo.put(path, text)


def append(path: str, text: str) -> Callable[[Repo], Repo]:
    return lambda repo: repo.edit(path, lambda old: old + text)


RUN_INJECTION = (
    "\n  mutant:\n    runs-on: ubuntu-24.04\n    timeout-minutes: 5\n    steps:\n"
    "      - run: |\n          echo \"${{ github.event.pull_request.title }}\"\n"
)

RULES: list[tuple[str, Callable[[Repo], list[str]], list[Mutant]]] = [
    ("both workflows exist", rule_workflows_exist, [
        ("pr-check.yml deleted", lambda r: r.drop(PR_CHECK)),
        ("ios.yml deleted", lambda r: r.drop(IOS)),
    ]),
    ("actions pinned to a commit SHA with a version comment", rule_actions_pinned, [
        ("a tag instead of a SHA", sub(PR_CHECK, r"@[0-9a-f]{40}", "@v5")),
        ("a short SHA", sub(IOS, r"@([0-9a-f]{7})[0-9a-f]{33}", r"@\1")),
        ("no version comment", sub(PR_CHECK, r"(@[0-9a-f]{40}) # v[\d.]+", r"\1")),
        ("a branch in a new workflow", add(WORKFLOW_DIR + "mutant.yml", "steps:\n  - uses: actions/checkout@main\n")),
        ("a flow-style step", append(IOS, "      - {uses: actions/checkout@main}\n")),
        ("a space before the colon", append(PR_CHECK, "      - name: x\n        uses : actions/checkout@main\n")),
    ]),
    ("top-level permissions are contents: read", rule_top_permissions, [
        ("contents: write", sub(PR_CHECK, r"^permissions:\n  contents: read", "permissions:\n  contents: write")),
        ("an extra permission", sub(IOS, r"^permissions:\n  contents: read",
                                    "permissions:\n  contents: read\n  id-token: write")),
        ("write-all", sub(PR_CHECK, r"^permissions:\n  contents: read", "permissions: write-all")),
        ("no permissions block", sub(IOS, r"^permissions:\n  contents: read\n", "")),
    ]),
    ("no ${{ }} inside run:", rule_no_expression_in_run, [
        ("an expression in a multi-line script", append(PR_CHECK, RUN_INJECTION)),
        ("an expression in a one-line script", append(IOS, "      - run: echo ${{ inputs.version }}\n")),
        ("an expression on a continuation line", append(IOS, "      - name: x\n        shell: bash\n        "
                                                         "script: >\n          echo ${{ inputs.version }}\n")),
        ("an expression in a one-line shell:", append(
            PR_CHECK, '      - name: x\n        shell: bash -c "echo ${{ github.head_ref }}; bash {0}"\n        run: true\n')),
        ("an expression in an action input", append(
            IOS, "      - uses: ./local-action\n        with:\n          script: echo ${{ inputs.version }}\n")),
    ]),
    ("timeout-minutes on every job", rule_job_timeouts, [
        ("a job without a timeout", sub(PR_CHECK, r"^    timeout-minutes: \d+\n", "")),
        ("only a step has a timeout", sub(IOS, r"^    timeout-minutes: \d+\n", "")),
        ("a timeout that is not a number", sub(PR_CHECK, r"^    timeout-minutes: \d+$",
                                              "    timeout-minutes: ${{ vars.T }}")),
    ]),
    ("secrets only in ios.yml, only the signing four, only through env", rule_secrets, [
        ("a secret in pr-check.yml", sub(PR_CHECK, r"^(    steps:)$",
                                         r"    env:\n      TEAM: ${{ secrets.APPLE_TEAM_ID }}\n\1")),
        ("secrets: inherit in pr-check.yml", append(PR_CHECK, "    secrets: inherit\n")),
        ("pull_request_target", sub(PR_CHECK, r"^  pull_request:", "  pull_request_target:")),
        ("another secret in ios.yml", sub(IOS, r"secrets\.ASC_KEY_ID", "secrets.OTHER_TOKEN")),
        ("a secret passed to an action", append(IOS, "        with:\n          key: prefix-${{ secrets.ASC_KEY }}\n")),
        ("a secret in a job-level env", sub(IOS, r"^(      XCODE_BUILD: .*)$", r"\1\n      ASC_KEY: ${{ secrets.ASC_KEY }}")),
        ("a secret in the env of an action step", append(
            IOS, "      - uses: ./local-action\n        env:\n          ASC_KEY: ${{ secrets.ASC_KEY }}\n")),
        ("a secret in an action's upper-case input", append(
            IOS, "      - uses: ./local-action\n        with:\n          TOKEN: ${{ secrets.ASC_KEY }}\n")),
    ]),
    ("triggers: pr-check on pull_request and push, ios.yml by hand", rule_triggers, [
        ("ios.yml also on push", sub(IOS, r"^on:\n", "on:\n  push:\n")),
        ("pr-check.yml without push", sub(PR_CHECK, r"^  push:\n    branches: \[main\]\n", "")),
        ("a write permission in a pr-check job", sub(PR_CHECK, r"^(    timeout-minutes: \d+)$",
                                                     r"\1\n    permissions:\n      contents: write")),
    ]),
    ("concurrency: ios-mac is ios.yml's alone and never cancels", rule_concurrency, [
        ("ios.yml cancels in progress", sub(IOS, r"cancel-in-progress: false", "cancel-in-progress: true")),
        ("ios.yml in another group", sub(IOS, r"group: ios-mac", "group: release")),
        ("pr-check.yml joins ios-mac", sub(PR_CHECK, r"^  group: .*$", "  group: ios-mac")),
        ("pr-check.yml without concurrency", sub(PR_CHECK, r"^concurrency:\n(  .*\n)+", "")),
    ]),
    ("the same Xcode pin in both Mac workflows", rule_xcode_pin, [
        ("another version in ios.yml", sub(IOS, r'XCODE: "[\d.]+"', 'XCODE: "26.0"')),
        ("another build id in pr-check.yml", sub(PR_CHECK, r'XCODE_BUILD: "\w+"', 'XCODE_BUILD: "00X00"')),
        ("no xcode-select in pr-check.yml", sub(PR_CHECK, r"sudo xcode-select -s", "echo")),
    ]),
    ("Core/ imports Foundation only", rule_core_foundation_only, [
        ("SwiftUI in Core", add("Core/Sources/WorkoutCore/Mutant.swift", "import SwiftUI\n")),
        ("AVFoundation behind an attribute", add("Core/Sources/WorkoutCore/Mutant.swift",
                                               "@preconcurrency import AVFoundation\n")),
        ("one type from SwiftData", add("Core/Sources/WorkoutCore/Mutant.swift", "import class SwiftData.ModelContext\n")),
        ("UIKit in a Core test", add("Core/Tests/WorkoutCoreTests/Mutant.swift", "import Testing\nimport UIKit\n")),
        ("a second import on one line", add("Core/Sources/WorkoutCore/Mutant.swift", "import Foundation; import Network\n")),
    ]),
    ("App/ imports only listed modules", rule_app_imports, [
        ("the Network framework", add("App/Roundsmith/Mutant.swift", "import Network\n")),
        ("WebKit", add("App/Roundsmith/Mutant.swift", "import SwiftUI\n@preconcurrency import WebKit\n")),
        ("a third-party module", add("App/Roundsmith/Mutant.swift", "import FirebaseAnalytics\n")),
        ("a second import on one line", add("App/Roundsmith/Mutant.swift", "import SwiftUI; import FirebaseAnalytics\n")),
    ]),
    ("no networking API in App/ or Core/", rule_no_networking, [
        ("URLSession in the app", add("App/Roundsmith/Mutant.swift",
                                      "import Foundation\nlet task = URLSession.shared.dataTask(with: url)\n")),
        ("URLRequest in Core", add("Core/Sources/WorkoutCore/Mutant.swift",
                                   "import Foundation\nvar request = URLRequest(url: url)\n")),
        ("AsyncImage in a view", add("App/Roundsmith/Mutant.swift", "import SwiftUI\nlet image = AsyncImage(url: url)\n")),
        ("a CFStream socket pair", add("App/Roundsmith/Mutant.swift",
                                       "import Foundation\nCFStreamCreatePairWithSocketToHost(nil, host, 443, &r, &w)\n")),
        ("a CFSocket", add("Core/Sources/WorkoutCore/Mutant.swift", "import Foundation\nlet s = CFSocketCreate(nil, 0, 0, 0, 0, nil, nil)\n")),
        ("NSURLSession by its Objective-C name", add("App/Roundsmith/Mutant.swift", "import Foundation\nlet s = NSURLSession.shared\n")),
        ("a fetch through Data(contentsOf:)", add(
            "App/Roundsmith/Mutant.swift", 'import Foundation\nlet d = try Data(contentsOf: URL(string: "https://example.com/ping")!)\n')),
        ("a symbol after a string with // in it", add(
            "App/Roundsmith/Mutant.swift", 'import Foundation\nlet a = "a//b"; let s = URLSession.shared\n')),
    ]),
    ("App/ and Core/ hold Swift sources only", rule_swift_only, [
        ("an Objective-C file in the app folder", lambda r: r.track("App/Roundsmith/Ping.m")),
        ("a C header in Core", lambda r: r.track("Core/Sources/WorkoutCore/include/ping.h")),
    ]),
    ("every file the rules read is UTF-8 text", rule_readable, [
        ("a binary property list", lambda r: r._replace(unreadable=("App/Roundsmith/Info.plist",))),
    ]),
    ("no remote or third-party package", rule_no_remote_packages, [
        ("a remote package in the project", sub(PBXPROJ, r"isa = XCLocalSwiftPackageReference;\n\s*relativePath = [^;]*;",
                                                'isa = XCRemoteSwiftPackageReference;\n\t\t\trepositoryURL = "https://example.com/x";')),
        ("a dependency in Core/Package.swift", append(
            "Core/Package.swift", '\nlet extra: Package.Dependency = .package(url: "https://example.com/x", from: "1.0.0")\n')),
        ("a tracked Package.resolved", lambda r: r.track("App/Roundsmith.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")),
    ]),
    ("the privacy manifest declares no tracking and no collection", rule_privacy_manifest, [
        ("no manifest", lambda r: r.drop(PRIVACY)),
        ("tracking on", sub(PRIVACY, r"(<key>NSPrivacyTracking</key>\s*)<false/>", r"\1<true/>")),
        ("a collected data type", sub(
            PRIVACY, r"(<key>NSPrivacyCollectedDataTypes</key>\s*)<array/>",
            r"\1<array><dict><key>NSPrivacyCollectedDataType</key>"
            r"<string>NSPrivacyCollectedDataTypeFitness</string></dict></array>")),
        ("a tracking domain", sub(PRIVACY, r"(<key>NSPrivacyTrackingDomains</key>\s*)<array/>",
                                  r"\1<array><string>example.com</string></array>")),
        ("the collection key removed", sub(PRIVACY, r"\s*<key>NSPrivacyCollectedDataTypes</key>\s*<array/>", "")),
        ("not a property list", lambda r: r.put(PRIVACY, "nothing collected\n")),
    ]),
    ("the project is the iPhone app com.roundsmith.app, iOS 18, Swift 6, audio-only background", rule_project_identity, [
        ("iPad added", sub(PBXPROJ, r"TARGETED_DEVICE_FAMILY = 1;", 'TARGETED_DEVICE_FAMILY = "1,2";')),
        ("another bundle ID", sub(PBXPROJ, r"PRODUCT_BUNDLE_IDENTIFIER = com\.roundsmith\.app;",
                                  "PRODUCT_BUNDLE_IDENTIFIER = com.example.app;", count=0)),
        ("Swift 5 mode", sub(PBXPROJ, r"SWIFT_VERSION = 6\.0;", "SWIFT_VERSION = 5.0;")),
        ("a lower iOS minimum", sub(PBXPROJ, r"IPHONEOS_DEPLOYMENT_TARGET = 18\.0;", "IPHONEOS_DEPLOYMENT_TARGET = 17.0;")),
        ("a location background mode", sub(PBXPROJ, r"(GENERATE_INFOPLIST_FILE = YES;)",
                                           r'\1\n\t\t\t\tINFOPLIST_KEY_UIBackgroundModes = "audio location";')),
        ("a conditional background mode", sub(
            PBXPROJ, r"(GENERATE_INFOPLIST_FILE = YES;)",
            r'\1\n\t\t\t\t"INFOPLIST_KEY_UIBackgroundModes[sdk=iphoneos*]" = "audio fetch";')),
        ("iPad added for one SDK", sub(PBXPROJ, r"(TARGETED_DEVICE_FAMILY = 1;)",
                                       r'\1\n\t\t\t\t"TARGETED_DEVICE_FAMILY[sdk=iphoneos*]" = "1,2";')),
        ("a fetch background mode in an Info.plist", add(
            "App/Roundsmith/Info.plist",
            '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>UIBackgroundModes</key>'
            "<array><string>fetch</string></array></dict></plist>\n")),
    ]),
    ("store/ and signing material are not tracked", rule_store_private, [
        ("a tracked note", lambda r: r.track("store/eng/notes.md")),
        ("store/ not ignored", sub(".gitignore", r"^store/\s*$", "")),
        ("a tracked key file", lambda r: r.track("App/AuthKey.p8")),
    ]),
]


def run_rules(repo: Repo) -> tuple[list[str], list[str], int]:
    """(rule failures, self-test failures, mutants caught)"""
    rule_fails, self_fails, caught = [], [], 0
    for name, rule, mutants in RULES:
        found = rule(repo)
        rule_fails += [f"[{name}] {f}" for f in found]
        if found:
            continue  # the mutants start from a repo this rule passes; fix the rule failure first
        if not mutants:
            self_fails.append(f"[{name}] has no mutant, so nothing shows it can fail")
        for label, mutate in mutants:
            try:
                mutated = mutate(repo)
            except MutantError as error:
                self_fails.append(f"[{name}] mutant `{label}` could not be built: {error}")
                continue
            if rule(mutated):
                caught += 1
            else:
                self_fails.append(f"[{name}] mutant `{label}` was NOT caught: the rule cannot see this break")
    return rule_fails, self_fails, caught


# ---------------------------------------------------------------------------------------------------------
# Swift tests
# ---------------------------------------------------------------------------------------------------------

def count_tests(output: str) -> int:
    """Tests that ran and passed, from the summary lines of Swift Testing and XCTest."""
    total = 0
    for m in re.finditer(r"Test run with (\d+) tests?(?: in \d+ suites?)? passed", output):
        total += int(m.group(1))
    xctest = re.findall(r"Executed (\d+) tests?, with (\d+) failures?", output)
    if xctest:
        ran, failed = xctest[-1]  # the last line is the total over all XCTest suites
        total += int(ran) - int(failed)
    return total


def run_swift_tests() -> tuple[str, int]:
    """('passed' | 'failed' | 'skipped', tests passed)"""
    swift = shutil.which("swift")
    if swift is None:
        return "skipped", 0
    print("check.py: swift test --package-path Core", flush=True)
    done = subprocess.run([swift, "test", "--package-path", str(ROOT / "Core")], capture_output=True, text=True,
                          encoding="utf-8", errors="replace")
    output = done.stdout + "\n" + done.stderr
    print(output.strip().encode("ascii", "replace").decode("ascii"), flush=True)
    if done.returncode != 0:
        print(f"FAIL: swift test exited {done.returncode}")
        return "failed", 0
    passed = count_tests(output)
    if passed == 0:
        print("FAIL: swift test exited 0 but no passed test could be counted in its output "
              "(no tests, or a summary line count_tests does not read)")
        return "failed", 0
    return "passed", passed


def main() -> int:
    repo = load_repo()
    rule_fails, self_fails, caught = run_rules(repo)
    for line in rule_fails:
        print("FAIL:", line)
    for line in self_fails:
        print("FAIL (self-test):", line)
    if rule_fails or self_fails:
        print(f"check.py: FAILED: {len(rule_fails)} rule failure(s), {len(self_fails)} self-test failure(s)")
        return 1
    rules = f"{len(RULES)} repo rules passed, {caught} mutants caught"

    state, passed = run_swift_tests()
    if state == "failed":
        print(f"check.py: FAILED: Swift tests ({rules})")
        return 1
    if state == "skipped":
        print("check.py: NOT a full run: Swift tests skipped (no `swift` on PATH). "
              "pr-check on the PR is the full run.")
        if os.environ.get("CHECK_REQUIRE_SWIFT") == "1":
            print(f"check.py: FAILED: CHECK_REQUIRE_SWIFT=1 and the Swift tests did not run ({rules})")
            return 1
        print(f"check.py: PARTIAL: {rules}; Swift tests NOT run")
        return 0
    print(f"check.py: PASS: {rules}, {passed} Swift tests passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
