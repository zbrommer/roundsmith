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

import hashlib
import os
import plistlib
import posixpath
import re
import shutil
import subprocess
import sys
import types
from pathlib import Path
from typing import Any, Callable, NamedTuple

ROOT = Path(__file__).resolve().parent.parent

WORKFLOW_DIR = ".github/workflows/"
PR_CHECK = WORKFLOW_DIR + "pr-check.yml"
IOS = WORKFLOW_DIR + "ios.yml"
PBXPROJ = "App/Roundsmith.xcodeproj/project.pbxproj"
SCHEME = "App/Roundsmith.xcodeproj/xcshareddata/xcschemes/Roundsmith.xcscheme"
PRIVACY = "App/Roundsmith/PrivacyInfo.xcprivacy"
# The privacy manifest's one required-reason entry: the settings, in the app's own preferences (CA92.1,
# "information only accessible to the app itself"). Exactly this, nothing more.
PRIVACY_ACCESSED_API_TYPES = [{
    "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
    "NSPrivacyAccessedAPITypeReasons": ["CA92.1"],
}]
# The one file that keeps the settings in UserDefaults, and its test.
SETTINGS_STORE = "App/Roundsmith/Settings/SettingsStore.swift"
SETTINGS_STORE_TEST = "App/RoundsmithTests/SettingsStoreTests.swift"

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
# The one file that declares the background mode, and the app target's bundle ID line that marks its configurations.
BACKGROUND_PLIST = "App/Roundsmith-Info.plist"
# Audio APIs that only the audio layer (App/Roundsmith/Audio/) may name, so the session, the engine and the
# synthesizer have one owner. Test targets are not shipped and may name them.
AUDIO_FOLDER = "App/Roundsmith/Audio/"
AUDIO_SYMBOLS = (
    r"\bAVAudioSession\w*", r"\bAVAudioEngine\w*", r"\bAVSpeech\w*", r"\bAVAudioPlayer\w*",
    r"\bAV(?:Queue)?Player\w*", r"\bAudioServices\w*",
)
# The one file that speaks live: the sample in Settings. Every synthesizer it makes is told not to use the
# app's audio session, so the session stays what it is everywhere else: a running workout's.
VOICE_PREVIEW = AUDIO_FOLDER + "VoicePreview.swift"
# Personal Voice needs a permission prompt and is the user's own voice. The app never asks for it.
PERSONAL_VOICE_SYMBOLS = (r"\brequestPersonalVoiceAuthorization\w*", r"\bpersonalVoiceAuthorizationStatus\b")
# Ways to stay alive in the background, or to take other apps' audio, that the app never uses. The `audio`
# background mode with a mixing playback session is the only one.
KEEP_ALIVE_SYMBOLS = (
    r"\bBGTask\w*", r"\bBG(?:AppRefresh|Processing|ContinuedProcessing)\w*", r"\bbeginBackgroundTask\w*",
    r"\bperformExpiringActivity\w*", r"\bCLLocationManager\w*", r"\bplayAndRecord\b",
    r"\binterruptSpokenAudioAndMixWithOthers\b",
)

# Saved workouts. The one file that may make a SwiftData container or configuration; everything else, tests
# included, gets its container from it.
STORE_FACTORY = "App/Roundsmith/Storage/StoreFactory.swift"
# Version 1 of the store's schema, and the SHA-256 of its text with LF newlines. The file is frozen: phones
# hold stores of this shape, and no V1 store file can be committed to prove a later build still opens one
# (a later test regenerates a V1 store from the types in this file). A change to what is stored is a new
# schema file and a migration stage; a deliberate edit of this file changes the hash here, in the same PR,
# where the reviewer reads it.
SCHEMA_V1 = "App/Roundsmith/Storage/SchemaV1.swift"
SCHEMA_V1_SHA256 = "c080260a4125fd31e055f3bd93ec5ad0f7a7b3fd030cf7332f21b9b34c4cdc47"
# Other ways to reach a persistent store or iCloud that the app never uses.
STORE_SYMBOLS = (
    r"\bDataStoreConfiguration\b", r"\bNSPersistent\w*", r"\bNSManagedObject\w*",
    r"\bCK(?:Container|Database|Record|SyncEngine)\w*", r"\bNSUbiquitous\w*", r"[Uu]biquit(?:y|ous)\w*",
)
# Calls that wipe a whole store. `.erase` with or without a call (a reference to the method counts) and
# with or without backticks. These are matched across lines, so a label on the next line counts.
STORE_WIPE_SYMBOLS = (
    r"\bdeleteAllData\b", r"\.\s*`?erase\b", r"\bdestroyPersistentStore\b", r"\bdelete`?\s*\(\s*model\s*:",
)
# File calls that could delete, move, overwrite or replace the store file. The app writes no file of its
# own (the store is SwiftData's), so its code names none of them; the test targets use them on temporary
# folders. `remove(`, `rename(` and `unlink(` are the C calls: refused as a bare call or behind a module
# name, so `list.remove(at:)` is fine and a function of the app's own is not called `remove`.
STORE_FILE_SYMBOLS = (
    r"\bremoveItem\b", r"\bmoveItem\b", r"\breplaceItem\w*", r"\btrashItem\b", r"\bcopyItem\b", r"\bcreateFile\b",
    r"\bwrite`?\s*\(\s*to(?:File)?\s*:", r"\bFileHandle\b\s*(?:\.\s*init\s*)?\(\s*for(?:WritingTo|WritingAtPath|Updating|UpdatingAtPath)\b",
    # A file handle made from its type alone: `let h: FileHandle = try .init(forWritingTo: url)`.
    r"\.\s*init\s*\(\s*for(?:WritingTo|WritingAtPath|Updating|UpdatingAtPath)\b",
    r"\bOutputStream\b", r"\bunlink\s*\(",
    r"(?<![.\w`])(?<!func )(?:remove|rename)\s*\(",
    # The C calls that open a file for writing or cut it short. A bare `open(` is the C call: the app's own
    # functions of that name are called through their type (`Self.open(`, `StoreFactory.open(`).
    r"\bf(?:re|d)?open\s*\(", r"(?<![.\w`])(?<!func )open(?:at)?\s*\(", r"\bf?truncate\b",
    r"\bO_(?:WRONLY|RDWR|CREAT|TRUNC|APPEND)\b",
    r"\b(?:Darwin|Foundation|Glibc)\s*\.\s*(?:remove|rename|unlink|open|openat|fopen|freopen|truncate|ftruncate)\b",
)
# APIs on Apple's required-reason list. The privacy manifest declares UserDefaults only, so the app's code
# names none of these anywhere (`AppStorage` and `CFPreferences…` are UserDefaults by other doors). A
# tripwire, not a proof: it knows these spellings only.
REQUIRED_REASON_SYMBOLS = (
    r"\bNSUserDefaults\b", r"\bAppStorage\b", r"\bCFPreferences\w*",
    r"\bsystemUptime\b", r"\bmach_absolute_time\b",
    r"\bcreationDate\b", r"\bmodificationDate\b", r"\bcreationDateKey\b", r"\bcontentModificationDateKey\b",
    r"\bfstat\b", r"\bgetattrlist\w*", r"\bstatfs\b", r"\bstatvfs\b", r"\bfstatfs\b", r"\bfstatvfs\b",
    r"\bsystemFreeSize\b", r"\bsystemSize\b", r"\bvolumeAvailableCapacity\w*", r"\bvolumeTotalCapacity\w*",
    r"\bactiveInputModes\b",
)
# UserDefaults itself: SETTINGS_STORE and SETTINGS_STORE_TEST only.
USER_DEFAULTS_SYMBOL = r"\bUserDefaults\b"
# Another preferences domain (a shared container) and wiping one: only the store's test, which makes a
# throwaway domain and removes it.
DEFAULTS_DOMAIN_SYMBOLS = (r"\bsuiteName\b", r"\bremovePersistentDomain\b")
# What the store file has no use for: it reads and writes its four keys only.
SETTINGS_STORE_REFUSED = (r"\bregister\s*\(", r"\bdictionaryRepresentation\b", r"\bpersistentDomain\b",
                          r"\bsetPersistentDomain\b", r"\bsetVolatileDomain\b", r"\bvolatileDomain\b")

# The judge: the step that runs this file, written exactly like this in both workflows.
CHECK_COMMAND = "python3 tools/check.py"
CHECK_ENV = 'CHECK_REQUIRE_SWIFT: "1"'
# What the `check` job of pr-check.yml may hold besides that step: nothing that could change the checkout
# or the script before it is judged.
CHECK_JOB_KEYS = {"runs-on", "timeout-minutes", "steps"}
CHECK_JOB_COMMANDS = {"python3 --version", "swift --version"}
CHECKOUT_WITH = ["persist-credentials: false"]
WORKFLOW_KEYS = {"name", "on", "permissions", "concurrency", "jobs"}
# pr-check.yml runs for every PR to main and every push to main: no path or branch filter that could skip it.
PR_CHECK_ON = ["pull_request:", "branches: [main]", "push:", "branches: [main]"]
# Every ios.yml job starts with these four steps, in this order: the main-only guard (exactly this line),
# the checkout, the Xcode selection (its script by SHA-256, so nothing can be slipped in before the check;
# a deliberate edit of that script changes the hash here, in the same PR), and the check step.
MAIN_GUARD = ('[ "$GITHUB_REF" = "refs/heads/main" ] || '
              '{ echo "::error::ios.yml builds releases from main only, not $GITHUB_REF"; exit 1; }')
IOS_SELECT_XCODE_SHA256 = "be4fd79c7d76dcaa0d9b6b260f877b1f3097c1391bd78ffd1a89958fa0971ef1"
IOS_JOB_KEYS = {"runs-on", "timeout-minutes", "env", "steps"}
IOS_JOB_ENV = {"XCODE", "XCODE_BUILD"}

# The script that judges the Mac job's test results, and the step of pr-check.yml that runs it, written
# exactly like this: no pipe, no `||`, no second line, no key but `name:` beside it. Anything added could
# throw the script's exit code away. The script writes the step summary itself.
APP_RESULTS = "tools/app_results.py"
COUNT_COMMAND = 'python3 tools/app_results.py count "$OUT"'

TEXT_SUFFIXES = (".yml", ".yaml", ".swift", ".pbxproj", ".xcprivacy", ".plist", ".resolved", ".entitlements",
                 ".xcconfig", ".xcscheme")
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
    trailing comments.

    Only structure may be read through this (keys, triggers, permissions). A line that starts with `#` is a
    comment at some indents and the content of a block scalar at others, so a rule that looks for
    `${{ }}` or a secret reads every line of the file instead."""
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


Field = tuple[str, list[str]]


def fields(block: list[str]) -> dict[str, Field] | None:
    """key -> (the text after its colon, the raw lines under it) for the mapping at the block's shallowest
    indent. Lines under a key are kept as written, `#` lines included (in a block scalar they are content).
    None when the block is not a plain mapping this reader understands (a quoted key, a repeated key, a
    line that is not `key: value`); rules treat None as a failure."""
    code = [line for line in block if line.strip() and not line.lstrip().startswith("#")]
    if not code:
        return {}
    depth = min(indent_of(line) for line in code)
    found: dict[str, Field] = {}
    current = None
    for line in block:
        if line.strip() and indent_of(line) <= depth:
            if line.lstrip().startswith("#"):
                continue  # too shallow to be the content of a scalar under one of these keys: a comment
            m = re.match(r"^\s*([\w-]+):(?:\s+(.*))?$", line)
            if not m or m.group(1) in found:
                return None
            current = m.group(1)
            found[current] = ((m.group(2) or "").strip(), [])
        elif current is not None:
            found[current][1].append(line)
        elif line.strip():
            return None
    return found


def steps_in(body: list[str]) -> list[dict[str, Field]] | None:
    """The steps under a job's `steps:` key, each as fields() reads it. None when they cannot be read."""
    code = [line for line in body if line.strip() and not line.lstrip().startswith("#")]
    if not code:
        return []
    depth = min(indent_of(line) for line in code)
    steps: list[list[str]] = []
    for line in body:
        if line.strip() and not line.lstrip().startswith("#") and indent_of(line) == depth:
            if not re.match(r"^\s*-\s+\S", line):
                return None
            steps.append([re.sub(r"^(\s*)-", r"\1 ", line)])
        elif steps:
            steps[-1].append(line)
    read = [fields(step) for step in steps]
    return None if any(step is None for step in read) else read


def scalar(field: Field) -> list[str]:
    """The non-blank lines of a field's value, stripped: a one-line value, or the lines of a block scalar."""
    value, body = field
    lines = body if re.fullmatch(r"[|>][+-]?", value) else [value] + body
    return [line.strip() for line in lines if line.strip()]


def workflow_jobs(text: str) -> dict[str, list[dict[str, Field]] | None] | None:
    """Job name -> its steps (None when the job or its steps cannot be read). None when the workflow cannot."""
    top = fields(text.splitlines())
    if top is None or "jobs" not in top:
        return None
    jobs = fields(top["jobs"][1])
    if jobs is None:
        return None
    found: dict[str, list[dict[str, Field]] | None] = {}
    for name, (_, body) in jobs.items():
        job = fields(body)
        found[name] = steps_in(job["steps"][1]) if job and "steps" in job and not job["steps"][0] else None
    return found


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


def block_scalar_lines(text: str) -> set[int]:
    """The line numbers of the content of every block scalar (`key: |` or `key: >`). What is written
    there is text, whatever it looks like: `if: ...` or `env:` inside one is not a key."""
    lines = text.splitlines()
    inside: set[int] = set()
    i = 0
    while i < len(lines):
        m = re.match(r"^(\s*(?:-\s+)*)[^\s#][^#]*:\s+[|>][+-]?\d*[+-]?\s*(?:#.*)?$", lines[i])
        i += 1
        if not m:
            continue
        while i < len(lines) and (not lines[i].strip() or indent_of(lines[i]) > len(m.group(1))):
            inside.add(i + 1)
            i += 1
    return inside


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
        scalars = block_scalar_lines(text)
        for index, line in enumerate(lines):
            number = index + 1
            # Every line, a line that starts with `#` too: inside a block scalar it is content, and GitHub
            # evaluates the expression there. (So a real comment cannot show `${{` either.)
            if "${{" not in line or number in in_run:
                continue
            m = re.match(r"^\s*(?:-\s+)?([\w-]+):\s+\S", line)
            if (not m or number in scalars
                    or not (m.group(1) == "if" or parent_key(lines, index) in EXPRESSION_PARENTS)):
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
        # Every line, a line that starts with `#` too: inside a block scalar it is content, and GitHub
        # evaluates `${{ secrets.X }}` there. (So a real comment cannot use the word either.)
        for number, line in enumerate(lines, 1):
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


def is_check_step(step: dict[str, Field]) -> bool:
    """`run: python3 tools/check.py` with CHECK_REQUIRE_SWIFT and nothing else: no `if:`, no `shell:`."""
    return ({"env", "run"} <= set(step) <= {"name", "env", "run"} and scalar(step["run"]) == [CHECK_COMMAND]
            and scalar(step["env"]) == [CHECK_ENV])


def is_checkout(step: dict[str, Field]) -> bool:
    """The checkout of the commit under test: no `ref:` or `repository:` that would fetch another one."""
    return (set(step) == {"uses", "with"} and step["uses"][0].startswith("actions/checkout@")
            and scalar(step["with"]) == CHECKOUT_WITH)


def script_hash(field: Field) -> str:
    return hashlib.sha256("\n".join(scalar(field)).encode("utf-8")).hexdigest()


def rule_judge(repo: Repo) -> list[str]:
    """The check cannot be switched off from a workflow: pr-check.yml runs it for every PR and push to main,
    every ios.yml job runs it before anything else that could change it, a failed step always fails its
    job, and every ios.yml job starts by refusing any ref but main."""
    fails = []
    for path in repo.workflows():
        text = repo.files[path]
        for number, line in enumerate(text.splitlines(), 1):
            if "continue-on-error" in line:
                fails.append(f"{path}:{number}: `continue-on-error` lets a failed step or job pass")
            if re.match(r"^\s*(?:-\s+)?['\"]?defaults['\"]?\s*:", line):
                fails.append(f"{path}:{number}: `defaults:` can change the shell every script runs in")
        if path not in (PR_CHECK, IOS):
            continue
        top = fields(text.splitlines())
        if top is None or not set(top) <= WORKFLOW_KEYS:
            fails.append(f"{path}: the top-level keys must be among {sorted(WORKFLOW_KEYS)} (a workflow-wide "
                         "`env:` or `defaults:` reaches the check step)")
        jobs = workflow_jobs(text)
        if top is None or not jobs or any(steps is None for steps in jobs.values()):
            fails.append(f"{path}: the jobs and their steps could not be read")
            continue
        bodies = {name: fields(body) or {} for name, (_, body) in (fields(top["jobs"][1]) or {}).items()}
        if path == IOS:
            for name, steps in jobs.items():
                job = bodies[name]
                env = fields(job["env"][1]) if "env" in job else {}
                if not set(job) <= IOS_JOB_KEYS or env is None or not set(env) <= IOS_JOB_ENV:
                    fails.append(f"{path}: job `{name}` may have only the keys {sorted(IOS_JOB_KEYS)}, and in its "
                                 f"`env:` only {sorted(IOS_JOB_ENV)} (no `if:`; no variable that reaches the check)")
                first, checkout, select, check = (steps + [{}, {}, {}, {}])[:4]
                if not ({"run"} <= set(first) <= {"name", "run"} and scalar(first["run"]) == [MAIN_GUARD]):
                    fails.append(f"{path}: the first step of job `{name}` must be the main-only guard, exactly: "
                                 f"{MAIN_GUARD}")
                if not is_checkout(checkout):
                    fails.append(f"{path}: the second step of job `{name}` must be the checkout with {CHECKOUT_WITH}")
                if not ({"run"} <= set(select) <= {"name", "run"} and script_hash(select["run"]) == IOS_SELECT_XCODE_SHA256):
                    fails.append(f"{path}: the third step of job `{name}` must be the Xcode selection, unchanged "
                                 "(IOS_SELECT_XCODE_SHA256 in tools/check.py is the SHA-256 of its script)")
                if not is_check_step(check):
                    fails.append(f"{path}: the fourth step of job `{name}` must be `run: {CHECK_COMMAND}` with "
                                 f"`env:` `{CHECK_ENV}` and no other key but `name:`")
            continue
        if scalar(top.get("on", ("", []))) != PR_CHECK_ON:
            fails.append(f"{path}: `on:` must be exactly {PR_CHECK_ON} (a path or branch filter skips the check)")
        job = bodies.get("check")
        if not job or set(job) != CHECK_JOB_KEYS or not any(is_check_step(step) for step in jobs["check"]):
            fails.append(f"{path}: the job `check` must hold the check step and exactly the keys "
                         f"{sorted(CHECK_JOB_KEYS)} (no `if:`, `needs:` or `env:`)")
            continue
        for step in jobs["check"]:
            prints = {"run"} <= set(step) <= {"name", "run"} and set(scalar(step["run"])) <= CHECK_JOB_COMMANDS
            if not (is_check_step(step) or is_checkout(step) or prints):
                fails.append(f"{path}: besides the check step, the job `check` may hold only the checkout (with "
                             f"{CHECKOUT_WITH}) and steps that run {sorted(CHECK_JOB_COMMANDS)}; a step before "
                             f"the check could change what it judges (step keys: {sorted(step)})")
    return fails


def rule_app_results(repo: Repo) -> list[str]:
    """The Mac job's verdict comes from tools/app_results.py, and nothing in the step that runs it can
    turn a failed count into a pass: the `app` job of pr-check.yml has exactly one step that names
    `app_results.py count`, its `run:` is COUNT_COMMAND and nothing else, and it has no other key but
    `name:` (no `if:`, `env:` or `shell:`)."""
    fails = []
    if APP_RESULTS not in repo.paths:
        fails.append(f"{APP_RESULTS}: missing; the Mac job's tests are counted by it")
    steps = (workflow_jobs(repo.files.get(PR_CHECK, "")) or {}).get("app")
    if not steps:
        return fails + [f"{PR_CHECK}: the steps of the job `app` could not be read"]
    counting = [step for step in steps
                if any("app_results.py" in line and "count" in line for line in scalar(step.get("run", ("", []))))]
    exact = [step for step in counting if set(step) == {"name", "run"} and scalar(step["run"]) == [COUNT_COMMAND]]
    if len(counting) != 1 or len(exact) != 1:
        fails.append(f"{PR_CHECK}: the job `app` must have exactly one step that counts the test results, "
                     f"written as `run: {COUNT_COMMAND}` with no other key but `name:`; found {len(counting)} "
                     f"counting step(s), {len(exact)} written exactly so")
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


def swift_bare(text: str) -> list[str]:
    """The lines of a Swift file with comments (`//` and `/* */`, nested too) and the contents of string
    literals taken out, so a word in a comment or in a string does not count as code. Code inside a
    string's `\\( )` stays. Line numbers are kept. Raw strings (`#"..."#`) are not understood."""
    out: list[str] = []
    stack: list[list] = []  # ["str", multiline] or ["interp", depth]; empty means plain code
    i, n = 0, len(text)
    while i < n:
        ch = text[i]
        if stack and stack[-1][0] == "str":
            multiline = stack[-1][1]
            if text.startswith("\\(", i):
                stack.append(["interp", 1])
                out.append(" ")
                i += 2
            elif ch == "\\":
                if text[i + 1:i + 2] == "\n":
                    out.append("\n")
                i += 2
            elif multiline and text.startswith('"""', i):
                stack.pop()
                out.append('"')
                i += 3
            elif ch == '"' and not multiline:
                stack.pop()
                out.append('"')
                i += 1
            elif ch == "\n":
                if not multiline:
                    stack.pop()  # a string that was never closed ends with its line
                out.append("\n")
                i += 1
            else:
                i += 1
            continue
        if text.startswith("//", i):
            while i < n and text[i] != "\n":
                i += 1
        elif text.startswith("/*", i):
            depth = 1
            i += 2
            while i < n and depth:
                if text.startswith("/*", i):
                    depth += 1
                    i += 2
                elif text.startswith("*/", i):
                    depth -= 1
                    i += 2
                else:
                    if text[i] == "\n":
                        out.append("\n")
                    i += 1
            out.append(" ")
        elif text.startswith('"""', i):
            stack.append(["str", True])
            out.append('"')
            i += 3
        elif ch == '"':
            stack.append(["str", False])
            out.append('"')
            i += 1
        else:
            if stack and ch == "(":
                stack[-1][1] += 1
            elif stack and ch == ")":
                stack[-1][1] -= 1
                if stack[-1][1] == 0:
                    stack.pop()
                    out.append(" ")
                    i += 1
                    continue
            out.append(ch)
            i += 1
    return "".join(out).split("\n")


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
    if manifest.get("NSPrivacyAccessedAPITypes") != PRIVACY_ACCESSED_API_TYPES:
        fails.append(f"{PRIVACY}: NSPrivacyAccessedAPITypes must be exactly one entry, "
                     "NSPrivacyAccessedAPICategoryUserDefaults with the one reason CA92.1 (the settings); "
                     f"found {manifest.get('NSPrivacyAccessedAPITypes')!r}")
    return fails


def pbx_settings(text: str, key: str, only: str | None = None) -> list[str]:
    """Every value the project gives a build setting, conditional forms (`"KEY[sdk=...]"`) included.
    With `only`, just the values equal to it."""
    pattern = rf'^\s*"?{re.escape(key)}(?:\[[^\]]*\])*"? = ([^;]*);'
    values = [value.strip().strip('"') for value in re.findall(pattern, text, re.M)]
    return values if only is None else [value for value in values if value == only]


def rule_project_identity(repo: Repo) -> list[str]:
    """iPhone only, the app's bundle ID, iOS 18 and Swift 6."""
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
    return fails


def app_configurations(text: str) -> list[tuple[str, str]]:
    """The app target's build configurations in a project file, as (name, build settings text): the
    `XCBuildConfiguration` objects whose settings give the bundle ID com.roundsmith.app."""
    found = []
    for m in re.finditer(r"isa = XCBuildConfiguration;(.*?)\n\t\t\};", text, re.S):
        body = m.group(1)
        settings = re.search(r"buildSettings = \{(.*?)\n\t\t\t\};", body, re.S)
        name = re.search(r"^\t\t\tname = \"?([^\";]+)\"?;", body, re.M)
        if settings and pbx_settings(settings.group(1), "PRODUCT_BUNDLE_IDENTIFIER", only="com.roundsmith.app"):
            found.append((name.group(1) if name else "?", settings.group(1)))
    return found


def rule_release_plist(repo: Repo) -> list[str]:
    """What can be said here about the Info.plist of the build that is uploaded, which only `ios.yml`
    makes: the Release configuration of the app target exists and names the Info.plist file without a
    condition, nothing rewrites the plist while building (no preprocessing, no script phase, no build
    rule), the scheme archives Release and tests Debug, and `ios.yml` archives with `-configuration
    Release`. It reads the workflow; it does not prove what is inside the archived app."""
    fails = []
    text = repo.files.get(PBXPROJ)
    if text is None:
        return [f"{PBXPROJ}: missing"]
    configurations = app_configurations(text)
    names = sorted(name for name, _ in configurations)
    if names != ["Debug", "Release"]:
        fails.append(f"{PBXPROJ}: the app target's configurations must be exactly Debug and Release, found {names}")
    for name, settings in configurations:
        if not re.search(r"^\s*INFOPLIST_FILE = [^;]+;", settings, re.M):
            fails.append(f"{PBXPROJ}: the app's {name} configuration does not set INFOPLIST_FILE without a "
                         "condition, so some builds of it would declare no background mode")
        if not re.search(r"^\s*GENERATE_INFOPLIST_FILE = YES;", settings, re.M):
            fails.append(f"{PBXPROJ}: the app's {name} configuration must keep GENERATE_INFOPLIST_FILE = YES "
                         "(the Info.plist file holds the background mode only)")
    for kind in ("PBXShellScriptBuildPhase", "PBXBuildRule"):
        if kind in text:
            fails.append(f"{PBXPROJ}: a {kind}; a script or a build rule could rewrite the built Info.plist "
                         "where this check does not read")
    for path in sorted(repo.files):
        if path.endswith((".pbxproj", ".xcconfig", ".yml", ".yaml")):
            m = re.search(r"INFOPLIST_(?:PREPROCESS\w*|PREFIX_HEADER|OTHER_PREPROCESSOR_FLAGS)", repo.files[path])
            if m:
                fails.append(f"{path}: {m.group(0)}; a preprocessed Info.plist could drop the background mode in "
                             "one configuration")
    scheme = repo.files.get(SCHEME)
    if scheme is None:
        fails.append(f"{SCHEME}: missing; the shared scheme says which configuration is archived and tested")
    else:
        for action, want in (("ArchiveAction", "Release"), ("TestAction", "Debug")):
            got = re.findall(rf'<{action}\b[^>]*?\bbuildConfiguration\s*=\s*"([^"]*)"', scheme, re.S)
            if got != [want]:
                fails.append(f"{SCHEME}: {action} must build {want} (once), found {got or 'none'}")
    ios = repo.files.get(IOS)
    if ios is not None:
        archives = [line for line in ios.splitlines() if re.search(r"\bxcodebuild\s+archive\b", line)]
        if len(archives) != 1 or not re.search(r"\s-configuration\s+Release(?:\s|$)", archives[0]):
            fails.append(f"{IOS}: the one `xcodebuild archive` line must say `-configuration Release` on that "
                         "line; the command line overrides the scheme")
        others = [value for value in re.findall(r"-configuration[\s=]+(\S+)", ios) if value != "Release"]
        if others:
            fails.append(f"{IOS}: `-configuration {others[0]}`; the release workflow builds Release only")
    return fails


def rule_background_modes(repo: Repo) -> list[str]:
    """Exactly `audio` (spoken cues with the screen locked), declared once: in `App/Roundsmith-Info.plist`,
    which both configurations of the app target name as INFOPLIST_FILE. A missing declaration fails too,
    because without it cues stop when the screen locks. Any other mode, and any other way of setting one
    (a build setting, another plist, a command line, an .xcconfig), fails."""
    fails = rule_release_plist(repo)
    modes: set[str] = set()
    declaring: set[str] = set()
    for path in repo.under("App/", ".pbxproj"):
        text = repo.files[path]
        values = pbx_settings(text, "INFOPLIST_KEY_UIBackgroundModes")
        if text.count("UIBackgroundModes") != len(values):
            fails.append(f"{path}: UIBackgroundModes set in a way this check does not read (write it as one "
                         "`INFOPLIST_KEY_UIBackgroundModes = audio;` line per configuration)")
        for value in values:
            modes |= set(re.findall(r"[^\s,()\"']+", value))
        if values:
            fails.append(f"{path}: the background mode is declared in {BACKGROUND_PLIST} only, not as an "
                         "INFOPLIST_KEY_UIBackgroundModes build setting")
        # An Info.plist the project names must be one the loop below reads.
        named = pbx_settings(text, "INFOPLIST_FILE")
        if len(re.findall(r"(?<![A-Z_])INFOPLIST_FILE(?![A-Z_])", text)) != len(named):
            fails.append(f"{path}: INFOPLIST_FILE set in a way this check does not read")
        for value in named:
            relative = re.sub(r"^\$[({](?:SRCROOT|PROJECT_DIR)[)}]/", "", value)
            target = posixpath.normpath(posixpath.join(posixpath.dirname(posixpath.dirname(path)), relative))
            if not (target.startswith("App/") and target.endswith(".plist") and target in repo.files):
                fails.append(f"{path}: INFOPLIST_FILE = {value}: not a tracked `.plist` file under App/, so its "
                             "background modes cannot be read")
            elif target != BACKGROUND_PLIST:
                fails.append(f"{path}: INFOPLIST_FILE = {value}: the app's Info.plist file is {BACKGROUND_PLIST}")
        configurations = len(pbx_settings(text, "PRODUCT_BUNDLE_IDENTIFIER", only="com.roundsmith.app"))
        if len(named) != configurations:
            fails.append(f"{path}: INFOPLIST_FILE is set {len(named)} time(s); it must be set once in each of the "
                         f"app target's {configurations} configurations (Debug and Release), so every build "
                         "declares the background mode")
    for path in repo.under("App/", ".plist"):
        try:
            plist = plistlib.loads(repo.files[path].encode("utf-8"))
        except Exception as error:  # plistlib raises several unrelated types on a bad file
            fails.append(f"{path}: not a readable property list ({error})")
            continue
        if not isinstance(plist, dict):
            # Bundled data with an array at the top cannot declare a mode; it only must not pretend to.
            if "UIBackgroundModes" in repo.files[path]:
                fails.append(f"{path}: UIBackgroundModes appears somewhere this check does not read")
            continue
        declared = plist.get("UIBackgroundModes", [])
        if not isinstance(declared, list) or not all(isinstance(mode, str) for mode in declared):
            fails.append(f"{path}: UIBackgroundModes must be an array of strings at the top level of a dictionary")
        elif repo.files[path].count("UIBackgroundModes") != ("UIBackgroundModes" in plist):
            fails.append(f"{path}: UIBackgroundModes appears somewhere this check does not read")
        else:
            modes |= set(declared)
            if "UIBackgroundModes" in plist:
                declaring.add(path)
    if declaring - {BACKGROUND_PLIST}:
        fails.append(f"{sorted(declaring - {BACKGROUND_PLIST})}: UIBackgroundModes is declared in "
                     f"{BACKGROUND_PLIST} only")
    for path in sorted(repo.files):
        if not path.endswith((".yml", ".yaml", ".xcconfig")):
            continue
        if "UIBackgroundModes" in repo.files[path]:
            fails.append(f"{path}: UIBackgroundModes set outside the project file and an Info.plist (a build "
                         "setting on a command line or in an .xcconfig), where this check does not read it")
        if re.search(r"(?<![A-Z_])INFOPLIST_FILE(?![A-Z_])", repo.files[path]):
            fails.append(f"{path}: INFOPLIST_FILE set outside the project file (on a command line or in an "
                         ".xcconfig), so the Info.plist it names would not be read")
    if modes - BACKGROUND_MODES:
        fails.append(f"App/: background mode {sorted(modes - BACKGROUND_MODES)}; only `audio` is allowed, "
                     "for spoken cues with the screen locked")
    if BACKGROUND_MODES - modes:
        fails.append(f"{BACKGROUND_PLIST}: must declare UIBackgroundModes = [audio]; without it spoken cues "
                     "stop when the screen locks")
    return fails


def swift_symbol_fails(repo: Repo, paths: list[str], symbols: tuple[str, ...], why: str) -> list[str]:
    """One failure for each line of `paths` whose code (comments left out) names one of `symbols`."""
    fails = []
    pattern = re.compile("|".join(symbols))
    for path in paths:
        for number, line in enumerate(repo.files[path].splitlines(), 1):
            m = pattern.search(swift_code(line))
            if m:
                fails.append(f"{path}:{number}: `{m.group(0)}` {why}")
    return fails


def swift_text_fails(repo: Repo, paths: list[str], symbols: tuple[str, ...], why: str) -> list[str]:
    """As `swift_symbol_fails`, but each file is matched as one text (every line without its `//` comment),
    so a call whose label is on the next line counts. The failure names the line the match starts on."""
    fails = []
    pattern = re.compile("|".join(symbols))
    for path in paths:
        # Two readings of the file, and a match in either counts. The first leaves out `//` comments only.
        # The second also leaves out block comments and what string literals hold, so a `/* */` between a
        # call and its label hides nothing. The second alone would not do: `swift_bare` loses its place
        # after a raw string or a regex literal, and what the first reading catches must stay caught.
        readings = ("\n".join(swift_code(line) for line in repo.files[path].splitlines()),
                    "\n".join(swift_bare(repo.files[path])))
        seen = set()
        for text in readings:
            for m in pattern.finditer(text):
                number = text.count("\n", 0, m.start()) + 1
                shown = " ".join(m.group(0).split())
                if (number, shown) not in seen:
                    seen.add((number, shown))
                    fails.append(f"{path}:{number}: `{shown}` {why}")
    return fails


def slash_in_code(line: str) -> bool:
    """True when a Swift line has a `/` that is not in a `//` comment, a `/* */` comment mark or a plain
    string literal: a regex literal (`/.../`, `#/.../#`) or a division."""
    code = re.sub(r'"(?:\\.|[^"\\])*"', '""', swift_code(line))
    return "/" in code.replace("/*", "").replace("*/", "")


def rule_audio_one_place(repo: Repo) -> list[str]:
    """The audio session, the engine, the synthesizer, the voices and every other player are named only
    under App/Roundsmith/Audio/, and every `setCategory(` line there mixes with other audio. Nothing speaks
    live but the sample in Settings, which never uses the app's audio session."""
    shipped = [p for p in repo.under("App/Roundsmith/", ".swift") + repo.under("Core/Sources/", ".swift")
               if not p.startswith(AUDIO_FOLDER)]
    fails = swift_symbol_fails(repo, shipped, AUDIO_SYMBOLS,
                               f"is named outside {AUDIO_FOLDER}; the audio layer is the only owner of the "
                               "session and of everything that plays sound")
    for path in repo.under("App/", ".swift") + repo.under("Core/", ".swift"):
        for number, line in enumerate(repo.files[path].splitlines(), 1):
            code = swift_code(line)
            if "setCategory" in code and ".mixWithOthers" not in code:
                fails.append(f"{path}:{number}: `setCategory` without `.mixWithOthers` on the same line; the "
                             "session always mixes, so other apps' audio is never stopped")
    everything = repo.under("App/", ".swift") + repo.under("Core/", ".swift")
    fails += swift_symbol_fails(repo, everything, PERSONAL_VOICE_SYMBOLS,
                                "asks for the user's Personal Voice, which needs a permission the app never "
                                "requests")
    # Live speech. `speak(` is called in one file. There, every synthesizer made is told not to use the
    # app's audio session (one `usesApplicationAudioSession = false` per `AVSpeechSynthesizer(`), and the
    # property is set to nothing else, there or anywhere.
    for path in everything:
        bare = swift_bare(repo.files[path])
        speaks = [n for n, code in enumerate(bare, 1) if re.search(r"\bspeak\s*\(", code)]
        named = [n for n, code in enumerate(bare, 1) if "usesApplicationAudioSession" in code]
        if path != VOICE_PREVIEW:
            fails += [f"{path}:{n}: `speak(` outside {VOICE_PREVIEW}; a workout's speech is rendered ahead and "
                      "played as a cue, and only the sample in Settings is spoken live" for n in speaks]
            fails += [f"{path}:{n}: `usesApplicationAudioSession` outside {VOICE_PREVIEW}" for n in named]
            continue
        whole = "\n".join(bare)
        made = len(re.findall(r"\bAVSpeechSynthesizer\s*(?:\.\s*init\s*)?\(", whole))
        off = len(re.findall(r"\.\s*usesApplicationAudioSession\s*=\s*false\b", whole))
        if whole.count("usesApplicationAudioSession") != off:
            fails.append(f"{path}: `usesApplicationAudioSession` is written as something other than "
                         "`.usesApplicationAudioSession = false`; live speech never uses the app's audio session")
        if re.search(r"\.\s*init\s*\(\s*\)", whole):
            fails.append(f"{path}: `.init()` in {VOICE_PREVIEW}; write `AVSpeechSynthesizer()` so this check "
                         "counts the synthesizers made")
        if speaks and (made == 0 or made != off):
            fails.append(f"{path}: {made} synthesizer(s) made and {off} told `usesApplicationAudioSession = "
                         "false`; each one that speaks live must be told, so the app's audio session is "
                         "active only while a workout runs")
    return fails


def rule_no_keep_alive(repo: Repo) -> list[str]:
    return swift_symbol_fails(repo, repo.under("App/", ".swift") + repo.under("Core/", ".swift"), KEEP_ALIVE_SYMBOLS,
                              "keeps the app alive in the background, records, or stops other apps' audio; the "
                              "`audio` background mode with a mixing playback session is the only way the app "
                              "runs in the background")


def rule_no_entitlements(repo: Repo) -> list[str]:
    """No entitlements at all. An entitlement alone can switch on what no import shows: SwiftData syncs to
    iCloud as soon as the app has an iCloud container. Lifting this is the owner's decision."""
    fails = [f"{path}: an entitlements file; the app has no entitlements (the owner decides when it gets one)"
             for path in sorted(repo.paths) if path.lower().endswith(".entitlements")]
    for path in sorted(repo.files):
        for number, line in enumerate(repo.files[path].splitlines(), 1):
            if "CODE_SIGN_ENTITLEMENTS" in line:
                fails.append(f"{path}:{number}: CODE_SIGN_ENTITLEMENTS; the app has no entitlements (the owner "
                             "decides when it gets one)")
    return fails


def rule_swiftdata_local(repo: Repo) -> list[str]:
    """SwiftData containers and configurations are made in one file, and there every configuration says
    `cloudKitDatabase: .none`. The no-entitlements rule is the real lock (without an iCloud container
    nothing can sync); this is the second, so adding the entitlement later would still sync nothing.
    In the factory file the words are counted in code only: not in a comment, not inside a string."""
    fails = []
    sources = repo.under("App/", ".swift")
    for path in sources:
        if path == STORE_FACTORY:
            # `swift_bare` does not understand raw strings: `#"""#` would read as the start of a multi-line
            # string and hide the rest of the file. The factory needs none, so it has none.
            for number, line in enumerate(repo.files[path].splitlines(), 1):
                if re.search(r'#"', line):
                    fails.append(f"{path}:{number}: a raw string (`#\"`) in {STORE_FACTORY}; this check cannot "
                                 "read past one, so the file that makes the stores has none")
                if slash_in_code(line):
                    fails.append(f"{path}:{number}: a `/` in code in {STORE_FACTORY} (a regex literal, or a "
                                 "division); a regex literal can hold a quote that hides the rest of the file "
                                 "from this check, so the file that makes the stores has no `/` outside "
                                 "comments and strings")
        bare = swift_bare(repo.files[path])
        if path != STORE_FACTORY:
            whole = "\n".join(bare)
            for m in re.finditer(r"\.init\s*\(\s*for\s*:", whole):
                if "\n" in m.group(0):
                    number = whole.count("\n", 0, m.start()) + 1
                    fails.append(f"{path}:{number}: `.init(` with `for:` on a later line can make a container with "
                                 f"a default (iCloud) configuration; make stores in {STORE_FACTORY}")
        for number, line in enumerate(repo.files[path].splitlines(), 1):
            code = swift_code(line)
            if path != STORE_FACTORY:
                if re.search(r"\bModelConfiguration\b", code):
                    fails.append(f"{path}:{number}: `ModelConfiguration` outside {STORE_FACTORY}; every store, in "
                                 "tests too, comes from StoreFactory")
                if re.search(r"\bModelContainer\s*\(|\.modelContainer\s*\(", code):
                    fails.append(f"{path}:{number}: a container is made outside {STORE_FACTORY}; every store, in "
                                 "tests too, comes from StoreFactory")
                # Elsewhere the type may only be named as a type: `: ModelContainer` or `-> ModelContainer`,
                # with nothing after it that could build one (`= try .init(...)`, `.init`, a call).
                for m in re.finditer(r"\bModelContainer\b", code):
                    before, after = code[:m.start()], code[m.end():]
                    if not re.search(r"(?::|->)\s*$", before) or re.match(r"\s*[=(.]", after):
                        fails.append(f"{path}:{number}: `ModelContainer` used as more than a type annotation "
                                     f"outside {STORE_FACTORY}")
                if re.search(r"\.init\s*\(\s*for\s*:", code):
                    fails.append(f"{path}:{number}: `.init(for:` can make a container with a default (iCloud) "
                                 f"configuration; make stores in {STORE_FACTORY}")
                continue
            code = bare[number - 1] if number <= len(bare) else ""
            words = len(re.findall(r"\bModelConfiguration\b", code))
            calls = len(re.findall(r"\bModelConfiguration\(", code))
            local = len(re.findall(r"\bcloudKitDatabase:\s*\.none\b", code))
            if words != calls:
                fails.append(f"{path}:{number}: `ModelConfiguration` must be followed by `(` (no `.init`, no alias, "
                             "no type annotation), so this check reads every configuration")
            if calls != local or len(re.findall(r"\bcloudKitDatabase\b", code)) != local:
                fails.append(f"{path}:{number}: every `ModelConfiguration(` needs `cloudKitDatabase: .none` on the "
                             "same line; the default is `.automatic`, which syncs to iCloud")
            if re.search(r"\bModelContainer\s*\(", code):
                if "migrationPlan:" not in code or "configurations:" not in code:
                    fails.append(f"{path}:{number}: `ModelContainer(` needs `migrationPlan:` and `configurations:` "
                                 "on the same line; without a configuration it gets a default (iCloud) one")
                if re.search(r"\[\s*\]", code):
                    fails.append(f"{path}:{number}: `ModelContainer(` with `[]`: an empty list of configurations "
                                 "gives a default (iCloud) one")
            if re.search(r"\.init\s*\(", code):
                fails.append(f"{path}:{number}: `.init(` in {STORE_FACTORY}; write the type's name so this check "
                             "reads what is made")
            if re.search(r"\.modelContainer\s*\(", code):
                fails.append(f"{path}:{number}: `.modelContainer(` makes a container with a default configuration")
    fails += swift_symbol_fails(repo, sources + repo.under("Core/", ".swift"), STORE_SYMBOLS,
                                "reaches a persistent store or iCloud another way; workouts are stored through "
                                f"{STORE_FACTORY} only, on the phone only")
    return fails


def rule_no_store_wipe(repo: Repo) -> list[str]:
    """No call deletes every saved workout, and the app's own code names no call that could delete, move
    or overwrite the store file."""
    fails = swift_text_fails(repo, repo.under("App/", ".swift") + repo.under("Core/", ".swift"), STORE_WIPE_SYMBOLS,
                             "deletes every saved workout at once and cannot be undone; a workout is deleted "
                             "only one at a time, by the user")
    return fails + swift_text_fails(repo, repo.under("App/Roundsmith/", ".swift"), STORE_FILE_SYMBOLS,
                                    "can delete, move, copy over or overwrite a file; the app writes no file of its "
                                    "own, and nothing but SwiftData touches the store file")


def text_hash(text: str) -> str:
    """SHA-256 of the text as UTF-8 with LF newlines, so a checkout with CRLF newlines gives the same hash."""
    return hashlib.sha256(text.replace("\r\n", "\n").replace("\r", "\n").encode("utf-8")).hexdigest()


def rule_schema_v1_frozen(repo: Repo) -> list[str]:
    if SCHEMA_V1 not in repo.files:
        return [f"{SCHEMA_V1}: missing; it is the shape of the store on every phone and stays in the code"]
    found = text_hash(repo.files[SCHEMA_V1])
    if found != SCHEMA_V1_SHA256:
        return [f"{SCHEMA_V1}: changed. Schema version 1 is frozen: add a new schema file and a migration "
                "stage instead. The pin (SCHEMA_V1_SHA256 in tools/check.py) is the SHA-256 of the file's text "
                f"as UTF-8 with LF newlines (not of its bytes on disk); this text hashes to {found}"]
    return []


def rule_no_required_reason_api(repo: Repo) -> list[str]:
    paths = repo.under("App/", ".swift") + repo.under("Core/", ".swift")
    fails = swift_symbol_fails(repo, paths, REQUIRED_REASON_SYMBOLS,
                               "is on Apple's required-reason API list and the privacy manifest does not declare "
                               "it; using it is a privacy manifest change the reviewer reads first")
    fails += swift_symbol_fails(repo, [p for p in paths if p not in (SETTINGS_STORE, SETTINGS_STORE_TEST)],
                                (USER_DEFAULTS_SYMBOL,),
                                f"is named only in {SETTINGS_STORE} (the settings, declared in the privacy "
                                "manifest with reason CA92.1) and its test")
    fails += swift_symbol_fails(repo, [p for p in paths if p != SETTINGS_STORE_TEST], DEFAULTS_DOMAIN_SYMBOLS,
                                "reaches a preferences domain other than the app's own; the settings use "
                                "`UserDefaults.standard` only (no shared container)")
    if SETTINGS_STORE in repo.files:
        fails += swift_symbol_fails(repo, [SETTINGS_STORE], SETTINGS_STORE_REFUSED,
                                    "is more than the store needs: it reads and writes its four keys only")
        for number, line in enumerate(repo.files[SETTINGS_STORE].splitlines(), 1):
            code = swift_code(line)
            if (re.search(r"\b(?:let|var)\b", code) and re.search(USER_DEFAULTS_SYMBOL, code)
                    and not re.match(r"\s*private\s+(?:static\s+)?(?:let|var)\b", code)):
                fails.append(f"{SETTINGS_STORE}:{number}: a UserDefaults property must be `private`, so "
                             "nothing outside the store reaches the preferences through it")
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


def drop_path(path: str) -> Callable[[Repo], Repo]:
    """A mutant in which a tracked file that no rule reads as text is gone."""
    def change(repo: Repo) -> Repo:
        if path not in repo.paths:
            raise MutantError(f"{path} is not in the repo")
        return repo._replace(paths=repo.paths - {path})
    return change


COUNT_LINE = r'^(        run: python3 tools/app_results\.py count "\$OUT")$'
COUNT_STEP = r"^(      - name: Count tests and screenshots\n)"

RUN_INJECTION = (
    "\n  mutant:\n    runs-on: ubuntu-24.04\n    timeout-minutes: 5\n    steps:\n"
    "      - run: |\n          echo \"${{ github.event.pull_request.title }}\"\n"
)



def hash_line(expression: str, parent: str) -> str:
    """A step whose `env:` or `with:` value is a block scalar with a line that starts with `#`. Such a line is
    content, not a comment, and GitHub evaluates the expression on it."""
    head = "      - name: x\n        run: true\n" if parent == "env" else "      - uses: ./local-action\n"
    return f"{head}        {parent}:\n          NOTE: |\n            # {expression}\n"


def setting(line: str) -> Callable[[Repo], Repo]:
    """A mutant that adds one build setting line to the project (to the first configuration that has
    GENERATE_INFOPLIST_FILE, the app target's)."""
    return lambda repo: repo.edit(PBXPROJ, lambda text: re.sub(
        r"^(\s*)(GENERATE_INFOPLIST_FILE = YES;)$", lambda m: f"{m.group(1)}{m.group(2)}\n{m.group(1)}{line}",
        text, count=1, flags=re.M))


def info_plist(modes: str) -> str:
    return ('<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>UIBackgroundModes</key>'
            f"{modes}</dict></plist>\n")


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
        ("an expression on a # line of a block scalar under env:", append(
            PR_CHECK, hash_line("${{ github.event.pull_request.title }}", "env"))),
        ("an expression on a # line of a block scalar under with:", append(
            IOS, hash_line("${{ inputs.version }}", "with"))),
        ("an expression in a block scalar on a line that looks like if:", append(
            IOS, "      - uses: ./local-action\n        with:\n          script: |\n            if: ${{ inputs.version }}\n")),
        ("an expression in a block scalar under a line that looks like env:", append(
            IOS, "      - uses: ./local-action\n        with:\n          script: |\n            env:\n              X: ${{ inputs.version }}\n")),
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
        ("a secret on a # line of a block scalar under env: in pr-check.yml", append(
            PR_CHECK, hash_line("${{ secrets.ASC_KEY }}", "env"))),
        ("a secret on a # line of a block scalar under with: in pr-check.yml", append(
            PR_CHECK, hash_line("${{ secrets.ASC_KEY }}", "with"))),
        ("a secret on a # line of a block scalar under env: in ios.yml", append(
            IOS, hash_line("${{ secrets.ASC_KEY }}", "env"))),
        ("a secret on a # line of a block scalar under with: in ios.yml", append(
            IOS, hash_line("${{ secrets.ASC_KEY }}", "with"))),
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
    ("the check and the main-only guard cannot be switched off", rule_judge, [
        ("the check step may fail", sub(PR_CHECK, r"^(      - name: Check\n)", r"\1        continue-on-error: true\n")),
        ("the Mac job may fail", sub(PR_CHECK, r"^(    runs-on: xcode-27\n)", r"\1    continue-on-error: true\n")),
        ("the release job may fail", sub(IOS, r"^(    runs-on: xcode-27\n)", r"\1    continue-on-error: true\n")),
        ("a quoted continue-on-error on a step", sub(IOS, r"^(      - name: Check\n)",
                                                    r'\1        "continue-on-error": true\n')),
        ("the check's exit code thrown away", sub(PR_CHECK, r"^(        run: python3 tools/check\.py)$", r"\1 || true")),
        ("another script judges", sub(PR_CHECK, r"^        run: python3 tools/check\.py$",
                                      "        run: python3 tools/other.py")),
        ("the check on a second line of its script", sub(
            PR_CHECK, r"^        run: python3 tools/check\.py$",
            "        run: |\n          exit 0\n          python3 tools/check.py")),
        ("the check step removed from pr-check.yml", sub(
            PR_CHECK, r'^      - name: Check\n        env:\n          CHECK_REQUIRE_SWIFT: "1"\n        run: .*\n', "")),
        ("pr-check.yml skips every path", sub(PR_CHECK, r"^(  pull_request:\n)", r"\1    paths-ignore: ['**']\n")),
        ("pr-check.yml on a branch that does not exist", sub(PR_CHECK, r"^(  pull_request:\n    branches: )\[main\]", r"\1[never]")),
        ("the release job's env reaches the check", sub(IOS, r"^(      XCODE_BUILD: .*\n)", r"\1      BASH_ENV: tools/setup.sh\n")),
        ("a release step rewrites the check before it runs", sub(
            IOS, r"^(      - name: Check\n)", r"      - run: git checkout HEAD~1 -- tools/check.py\n\1")),
        ("the Xcode selection also rewrites the check", sub(
            IOS, r"^(          set -euo pipefail\n)", r"\1          git checkout HEAD~1 -- tools/check.py\n")),
        ("the release check after the upload", lambda r: r.edit(IOS, lambda t: (
            lambda step: t.replace(step, "") + step)(re.search(r"      - name: Check\n(?:        .*\n)+", t).group(0)))),
        ("the release check in a second job that is skipped", lambda r: r.edit(IOS, lambda t: (
            lambda step, guard: t.replace(step, "") + "\n  judge:\n    if: false\n    runs-on: xcode-27\n"
            "    timeout-minutes: 5\n    steps:\n" + guard + step)(
                re.search(r"      - name: Check\n(?:        .*\n)+", t).group(0),
                re.search(r"      - name: Only from main\n(?:        .*\n|          .*\n)+", t).group(0)))),
        ("the release checks out another ref", sub(IOS, r"^(          persist-credentials: false\n)", r"\1          ref: x\n")),
        ("the check step removed from ios.yml", sub(
            IOS, r'^      - name: Check\n        env:\n          CHECK_REQUIRE_SWIFT: "1"\n        run: .*\n', "")),
        ("the check step skipped", sub(PR_CHECK, r"^(      - name: Check\n)", r"\1        if: false\n")),
        ("the check step in another shell", sub(PR_CHECK, r"^(      - name: Check\n)", r"\1        shell: echo {0}\n")),
        ("the check job skipped", sub(PR_CHECK, r"^(  check:\n)", r"\1    if: false\n")),
        ("the check job under another name", sub(PR_CHECK, r"^  check:\n", "  judge:\n")),
        ("Swift tests no longer required in pr-check.yml", sub(
            PR_CHECK, r'^        env:\n          CHECK_REQUIRE_SWIFT: "1"\n', "")),
        ("Swift tests no longer required in ios.yml", sub(IOS, r'CHECK_REQUIRE_SWIFT: "1"', 'CHECK_REQUIRE_SWIFT: "0"')),
        ("a step rewrites the check before it runs", sub(
            PR_CHECK, r"^(      - name: Check\n)", r"      - run: git checkout HEAD~1 -- tools/check.py\n\1")),
        ("the check job checks out another ref", sub(
            PR_CHECK, r"^(          persist-credentials: false\n)", r"\1          ref: main\n")),
        ("a workflow-wide shell", sub(PR_CHECK, r"^jobs:\n", "defaults:\n  run:\n    shell: echo {0}\njobs:\n")),
        ("a workflow-wide env", sub(PR_CHECK, r"^jobs:\n", "env:\n  BASH_ENV: tools/setup.sh\njobs:\n")),
        ("a job-wide env on the check job", sub(PR_CHECK, r"^(  check:\n)", r"\1    env:\n      BASH_ENV: tools/setup.sh\n")),
        ("the main-only guard removed", sub(IOS, r"^      - name: Only from main\n        run: \|\n.*\n", "")),
        ("the main-only guard no longer exits", sub(IOS, r'(not \$GITHUB_REF"); exit 1; \}', r"\1; }")),
        ("the main-only guard skipped", sub(IOS, r"^(      - name: Only from main\n)", r"\1        if: false\n")),
        ("the main-only guard allows another branch", sub(IOS, r'= "refs/heads/main" \]', '!= "refs/heads/x" ]')),
        ("the main-only guard after the checkout", sub(
            IOS, r"^(      - name: Only from main\n        run: \|\n.*\n)((?:      #.*\n)*      - uses: .*\n        with:\n.*\n)",
            r"\2\1")),
        ("a second ios.yml job without the guard", append(
            IOS, "\n  extra:\n    runs-on: ubuntu-24.04\n    timeout-minutes: 5\n    steps:\n      - run: echo hi\n")),
    ]),
    ("the Mac job's test results are counted by tools/app_results.py", rule_app_results, [
        ("the count piped into tee", sub(PR_CHECK, COUNT_LINE, r'\1 | tee -a "$GITHUB_STEP_SUMMARY"')),
        ("the count's exit code thrown away with || true", sub(PR_CHECK, COUNT_LINE, r"\1 || true")),
        ("the count's exit code thrown away with || :", sub(PR_CHECK, COUNT_LINE, r"\1 || :")),
        ("the count followed by ; true", sub(PR_CHECK, COUNT_LINE, r"\1; true")),
        ("set +e before the count", sub(PR_CHECK, COUNT_LINE, r"        run: |\n          set +e\n          " + COUNT_COMMAND.replace("\\", "\\\\"))),
        ("exit 0 after the count", sub(PR_CHECK, COUNT_LINE, r"        run: |\n          " + COUNT_COMMAND + r"\n          exit 0")),
        ("the count in the background", sub(PR_CHECK, COUNT_LINE, r"\1 &")),
        ("the count step with an if:", sub(PR_CHECK, COUNT_STEP, r"\1        if: always()\n")),
        ("the count step with an env:", sub(PR_CHECK, COUNT_STEP, r"\1        env:\n          OUT: elsewhere\n")),
        ("the count step in another shell", sub(PR_CHECK, COUNT_STEP, r"\1        shell: echo {0}\n")),
        ("the count step removed", sub(PR_CHECK, r"^      - name: Count tests and screenshots\n        run: .*\n", "")),
        ("another script counts", sub(PR_CHECK, COUNT_LINE, r'        run: python3 tools/other.py count "$OUT"')),
        ("a second counting step that may fail", sub(
            PR_CHECK, COUNT_STEP, r'      - name: Count first\n        run: python3 tools/app_results.py count "$OUT" || true\n\1')),
        ("the count in another job", lambda r: r.edit(PR_CHECK, lambda t: (
            lambda step: t.replace(step, "") + "\n  count:\n    runs-on: ubuntu-24.04\n"
            "    timeout-minutes: 5\n    steps:\n" + step)(re.search(r"      - name: Count tests and screenshots\n        run: .*\n", t).group(0)))),
        ("the script deleted", drop_path(APP_RESULTS)),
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
    ("the privacy manifest declares no tracking, no collection, and UserDefaults for CA92.1 only", rule_privacy_manifest, [
        ("no manifest", lambda r: r.drop(PRIVACY)),
        ("a second API category", sub(
            PRIVACY, r"(<key>NSPrivacyAccessedAPITypes</key>\s*<array>)",
            r"\1<dict><key>NSPrivacyAccessedAPIType</key><string>NSPrivacyAccessedAPICategorySystemBootTime</string>"
            r"<key>NSPrivacyAccessedAPITypeReasons</key><array><string>35F9.1</string></array></dict>")),
        ("a second reason", sub(PRIVACY, r"<string>CA92\.1</string>", "<string>CA92.1</string><string>1C8F.1</string>")),
        ("another reason", sub(PRIVACY, r"<string>CA92\.1</string>", "<string>1C8F.1</string>")),
        ("no reason", sub(PRIVACY, r"<array>\s*<string>CA92\.1</string>\s*</array>", "<array/>")),
        ("another category", sub(PRIVACY, r"NSPrivacyAccessedAPICategoryUserDefaults",
                                 "NSPrivacyAccessedAPICategoryFileTimestamp")),
        ("the UserDefaults entry removed", sub(PRIVACY, r"<array>\s*<dict>[\s\S]*?</dict>\s*</array>", "<array/>")),
        ("the accessed API key removed", sub(
            PRIVACY, r"\s*<key>NSPrivacyAccessedAPITypes</key>\s*<array>\s*<dict>[\s\S]*?</dict>\s*</array>", "")),
        ("the entry written twice", sub(PRIVACY, r"(<array>\s*)(<dict>[\s\S]*?</dict>)", r"\1\2\2")),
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
    ("the project is the iPhone app com.roundsmith.app, iOS 18, Swift 6", rule_project_identity, [
        ("iPad added", sub(PBXPROJ, r"TARGETED_DEVICE_FAMILY = 1;", 'TARGETED_DEVICE_FAMILY = "1,2";')),
        ("another bundle ID", sub(PBXPROJ, r"PRODUCT_BUNDLE_IDENTIFIER = com\.roundsmith\.app;",
                                  "PRODUCT_BUNDLE_IDENTIFIER = com.example.app;", count=0)),
        ("Swift 5 mode", sub(PBXPROJ, r"SWIFT_VERSION = 6\.0;", "SWIFT_VERSION = 5.0;")),
        ("a lower iOS minimum", sub(PBXPROJ, r"IPHONEOS_DEPLOYMENT_TARGET = 18\.0;", "IPHONEOS_DEPLOYMENT_TARGET = 17.0;")),
        ("iPad added for one SDK", sub(PBXPROJ, r"(TARGETED_DEVICE_FAMILY = 1;)",
                                       r'\1\n\t\t\t\t"TARGETED_DEVICE_FAMILY[sdk=iphoneos*]" = "1,2";')),
    ]),
    ("the background mode is exactly audio, declared in App/Roundsmith-Info.plist", rule_background_modes, [
        ("the plist named only for the Simulator in Release", lambda r: r.edit(PBXPROJ, lambda text: (
            lambda head, sep, tail: head + '"INFOPLIST_FILE[sdk=iphonesimulator*]" = "Roundsmith-Info.plist";' + tail)(
            *text.rpartition('INFOPLIST_FILE = "Roundsmith-Info.plist";')))),
        ("a conditional INFOPLIST_FILE beside the unconditional one (the count check)", setting(
            '"INFOPLIST_FILE[sdk=iphoneos*]" = "Roundsmith-Info.plist";')),
        ("the generated Info.plist switched off in one configuration", sub(
            PBXPROJ, r"^(\s*)GENERATE_INFOPLIST_FILE = YES;(\n\s*INFOPLIST_FILE)", r"\1GENERATE_INFOPLIST_FILE = NO;\2")),
        ("the Release configuration renamed", sub(PBXPROJ, r"name = Release;", "name = Staging;", count=0)),
        ("a script build phase in the project", append(
            PBXPROJ, "\n/* mutant */ isa = PBXShellScriptBuildPhase; shellScript = \"plutil -remove UIBackgroundModes x\";\n")),
        ("a build rule in the project", append(PBXPROJ, "\n/* mutant */ isa = PBXBuildRule;\n")),
        ("a preprocessed Info.plist", setting("INFOPLIST_PREPROCESS = YES;")),
        ("Info.plist preprocessor flags in an .xcconfig", add("App/Config.xcconfig", "INFOPLIST_OTHER_PREPROCESSOR_FLAGS = -DNO_AUDIO\n")),
        ("the shared scheme deleted", lambda r: r.drop(SCHEME)),
        ("a scheme that archives Debug", sub(SCHEME, r'(<ArchiveAction\s+buildConfiguration = )"Release"', r'\1"Debug"')),
        ("a scheme that tests Release", sub(SCHEME, r'(<TestAction\s+buildConfiguration = )"Debug"', r'\1"Release"')),
        ("a release archived as Debug", sub(IOS, r"-configuration Release", "-configuration Debug")),
        ("a release archived with no configuration named", sub(IOS, r" -configuration Release", "")),
        ("a release with the configuration on the next line", sub(IOS, r" -configuration Release \\\n", " \\\n            -configuration Release \\\n")),
        ("the declaration emptied", sub(BACKGROUND_PLIST, r"<array>\s*<string>audio</string>\s*</array>", "<array/>")),
        ("the key removed from the plist", sub(BACKGROUND_PLIST, r"<key>UIBackgroundModes</key>\s*<array>\s*<string>audio</string>\s*</array>", "")),
        ("the plist deleted and no longer named", lambda r: sub(
            PBXPROJ, r'^\s*INFOPLIST_FILE = "Roundsmith-Info\.plist";\n', "", count=0)(r.drop(BACKGROUND_PLIST))),
        ("the plist not named by one configuration", sub(PBXPROJ, r'^\s*INFOPLIST_FILE = "Roundsmith-Info\.plist";\n', "")),
        ("audio as a build setting beside the plist", setting("INFOPLIST_KEY_UIBackgroundModes = audio;")),
        ("audio in a second plist", add("App/Roundsmith/Info.plist", info_plist("<array><string>audio</string></array>"))),
        ("the app pointed at another plist with audio", lambda r: sub(
            PBXPROJ, r'INFOPLIST_FILE = "Roundsmith-Info\.plist";', "INFOPLIST_FILE = Roundsmith/Info.plist;", count=0)(
            r.put("App/Roundsmith/Info.plist", info_plist("<array><string>audio</string></array>")))),
        ("a second mode beside audio", setting('INFOPLIST_KEY_UIBackgroundModes = "audio location";')),
        ("one other mode", setting("INFOPLIST_KEY_UIBackgroundModes = fetch;")),
        ("a mode for one SDK", setting('"INFOPLIST_KEY_UIBackgroundModes[sdk=iphoneos*]" = "audio fetch";')),
        ("a list of modes", setting("INFOPLIST_KEY_UIBackgroundModes = (\n\t\t\t\t\taudio,\n\t\t\t\t\tlocation,\n\t\t\t\t);")),
        ("a mode from another setting", setting('INFOPLIST_KEY_UIBackgroundModes = "$(MODES)";')),
        ("a second setting on one line", setting("MODES = x; INFOPLIST_KEY_UIBackgroundModes = fetch;")),
        ("fetch in an Info.plist", add("App/Roundsmith/Info.plist", info_plist("<array><string>fetch</string></array>"))),
        ("audio and location in an Info.plist", add("App/Roundsmith/Info.plist", info_plist(
            "<array><string>audio</string><string>location</string></array>"))),
        ("fetch in a partial plist beside the app folder", lambda r: setting("INFOPLIST_FILE = Roundsmith-Info.plist;")(
            r.put("App/Roundsmith-Info.plist", info_plist("<array><string>fetch</string></array>")))),
        ("a mode as a string in an Info.plist", add("App/Roundsmith/Info.plist", info_plist("<string>fetch</string>"))),
        ("a property list that cannot be read", add("App/Roundsmith/Info.plist", "UIBackgroundModes = fetch\n")),
        ("an Info.plist outside App/", setting('INFOPLIST_FILE = "$(SRCROOT)/../Config/Info.plist";')),
        ("an Info.plist under another suffix", lambda r: setting("INFOPLIST_FILE = Roundsmith/Info.txt;")(
            r.track("App/Roundsmith/Info.txt"))),
        ("an Info.plist that is not tracked", setting("INFOPLIST_FILE = Roundsmith/Info.plist;")),
        ("a mode on the release command line", sub(
            IOS, r"CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_ALLOWED=NO INFOPLIST_KEY_UIBackgroundModes=fetch")),
        ("a mode in an .xcconfig", add("App/Config.xcconfig", "INFOPLIST_KEY_UIBackgroundModes = fetch\n")),
        ("another Info.plist on the release command line", sub(
            IOS, r"CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_ALLOWED=NO INFOPLIST_FILE=Config/Info.plist")),
        ("another Info.plist in an .xcconfig", add("App/Config.xcconfig", "INFOPLIST_FILE = ../Config/Info.plist\n")),
        ("a mode in a property list with an array at the top", add(
            "App/Roundsmith/Data.plist", '<plist version="1.0"><array><dict><key>UIBackgroundModes</key>'
            "<array><string>fetch</string></array></dict></array></plist>\n")),
    ]),
    ("audio APIs only in the audio layer, and the session always mixes", rule_audio_one_place, [
        ("the phone's voices listed in a view", add(
            "App/Roundsmith/Mutant.swift", "import AVFoundation\nlet voices = AVSpeechSynthesisVoice.speechVoices()\n")),
        ("an utterance made in the settings folder", add(
            "App/Roundsmith/Settings/Mutant.swift", "import AVFoundation\nlet u = AVSpeechUtterance(string: \"Go\")\n")),
        ("Personal Voice asked for in the audio layer", add(
            AUDIO_FOLDER + "Mutant.swift", "import AVFoundation\nfunc ask() { AVSpeechSynthesizer.requestPersonalVoiceAuthorization { _ in } }\n")),
        ("live speech in the renderer", append(
            AUDIO_FOLDER + "SpeechRenderer.swift", "\nfunc say(_ s: AVSpeechSynthesizer, _ u: AVSpeechUtterance) { s.speak(u) }\n")),
        ("live speech with a space before the parenthesis", append(
            AUDIO_FOLDER + "CueAudioEngine.swift", "\nfunc say(_ s: AVSpeechSynthesizer, _ u: AVSpeechUtterance) { s.speak (u) }\n")),
        ("the sample speaking through the app's audio session", sub(
            VOICE_PREVIEW, r"usesApplicationAudioSession = false", "usesApplicationAudioSession = true")),
        ("the sample without the line that keeps it off the app's session", sub(
            VOICE_PREVIEW, r"^\s*synthesizer\.usesApplicationAudioSession = false\n", "")),
        ("the line that keeps the sample off the app's session only in a comment", sub(
            VOICE_PREVIEW, r"synthesizer\.usesApplicationAudioSession = false", "// synthesizer.usesApplicationAudioSession = false")),
        ("a second synthesizer in the sample file that is not told", append(
            VOICE_PREVIEW, "\nlet second = AVSpeechSynthesizer()\n")),
        ("the sample's synthesizer made with .init()", sub(
            VOICE_PREVIEW, r"= AVSpeechSynthesizer\(\)\)", "= .init())")),
        ("the app's session switched on for a synthesizer elsewhere", append(
            AUDIO_FOLDER + "SpeechRenderer.swift", "\nfunc own(_ s: AVSpeechSynthesizer) { s.usesApplicationAudioSession = true }\n")),
        ("the session in a view", add("App/Roundsmith/Mutant.swift", "import AVFoundation\nlet s = AVAudioSession.sharedInstance()\n")),
        ("an engine in the view model folder", add("App/Roundsmith/Player/Mutant.swift", "import AVFoundation\nlet e = AVAudioEngine()\n")),
        ("live speech outside the audio layer", add("App/Roundsmith/Mutant.swift", "import AVFoundation\nlet s = AVSpeechSynthesizer()\n")),
        ("an AVAudioPlayer in a view", add("App/Roundsmith/Mutant.swift", "import AVFoundation\nvar p: AVAudioPlayer?\n")),
        ("an AVPlayer in a view", add("App/Roundsmith/Mutant.swift", "import AVFoundation\nlet p = AVPlayer()\n")),
        ("a system sound in a view", add("App/Roundsmith/Mutant.swift", "import AudioToolbox\nAudioServicesPlaySystemSound(1104)\n")),
        ("the session in Core", add("Core/Sources/WorkoutCore/Mutant.swift", "let s = AVAudioSession.sharedInstance()\n")),
        ("a session that does not mix", add(AUDIO_FOLDER + "Mutant.swift", "try session.setCategory(.playback)\n")),
        ("ducking without mixing", add(
            AUDIO_FOLDER + "Mutant.swift", "try session.setCategory(.playback, mode: .default, options: [.duckOthers])\n")),
        ("the options on another line", add(
            AUDIO_FOLDER + "Mutant.swift", "try session.setCategory(.playback, mode: .default,\n    options: [.mixWithOthers])\n")),
        ("mixing only in a comment", add(AUDIO_FOLDER + "Mutant.swift", "try session.setCategory(.playback) // .mixWithOthers\n")),
    ]),
    ("no other way to stay alive in the background", rule_no_keep_alive, [
        ("a background task scheduler", add("App/Roundsmith/Mutant.swift", "import Foundation\nBGTaskScheduler.shared.cancelAllTaskRequests()\n")),
        ("a UIKit background task", add("App/Roundsmith/Mutant.swift", "import UIKit\nlet t = UIApplication.shared.beginBackgroundTask()\n")),
        ("an expiring activity", add(
            "App/Roundsmith/Mutant.swift", 'import Foundation\nProcessInfo.processInfo.performExpiringActivity(withReason: "x") { _ in }\n')),
        ("a location manager", add("App/Roundsmith/Mutant.swift", "let m = CLLocationManager()\n")),
        ("a recording session", add(
            AUDIO_FOLDER + "Mutant.swift", "try session.setCategory(.playAndRecord, options: [.mixWithOthers])\n")),
        ("stopping spoken audio in other apps", add(
            AUDIO_FOLDER + "Mutant.swift", "try session.setCategory(.playback, options: [.mixWithOthers, .interruptSpokenAudioAndMixWithOthers])\n")),
    ]),
    ("no entitlements", rule_no_entitlements, [
        ("an entitlements file in the app folder", lambda r: r.track("App/Roundsmith/Roundsmith.entitlements")),
        ("an entitlements file elsewhere", lambda r: r.track("Config/App.Entitlements")),
        ("CODE_SIGN_ENTITLEMENTS in the project", setting("CODE_SIGN_ENTITLEMENTS = Roundsmith/Roundsmith.entitlements;")),
        ("CODE_SIGN_ENTITLEMENTS for one SDK", setting('"CODE_SIGN_ENTITLEMENTS[sdk=iphoneos*]" = Roundsmith/iCloud.plist;')),
        ("CODE_SIGN_ENTITLEMENTS on the release command line", sub(
            IOS, r"CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_ALLOWED=NO CODE_SIGN_ENTITLEMENTS=App/iCloud.plist")),
        ("CODE_SIGN_ENTITLEMENTS in an .xcconfig", add("App/Config.xcconfig", "CODE_SIGN_ENTITLEMENTS = iCloud.plist\n")),
    ]),
    ("SwiftData stores are made in one file and never sync", rule_swiftdata_local, [
        ("a regex literal in the factory that would hide the rest of the file", append(
            STORE_FACTORY, '\nlet pattern = /"""/\n')),
        ("an extended regex literal in the factory", append(STORE_FACTORY, '\nlet pattern = #/"/#\n')),
        ("a configuration without cloudKitDatabase", sub(STORE_FACTORY, r", cloudKitDatabase: \.none\)", ")")),
        ("an automatic CloudKit database", sub(STORE_FACTORY, r"cloudKitDatabase: \.none", "cloudKitDatabase: .automatic")),
        ("a private CloudKit database", sub(STORE_FACTORY, r"cloudKitDatabase: \.none",
                                            'cloudKitDatabase: .private("iCloud.com.roundsmith.app")')),
        (".none only in a comment", sub(STORE_FACTORY, r", cloudKitDatabase: \.none\)", ") // cloudKitDatabase: .none")),
        ("the database on the next line", sub(STORE_FACTORY, r", cloudKitDatabase: \.none\)",
                                              ",\n                cloudKitDatabase: .none)")),
        ("a configuration through .init", sub(STORE_FACTORY, r"ModelConfiguration\(", "ModelConfiguration.init(")),
        ("a configuration through an alias", append(STORE_FACTORY, "\ntypealias Config = ModelConfiguration\n")),
        ("a second configuration that spans lines", sub(
            STORE_FACTORY, r"^(\s*let configuration = ModelConfiguration\(.*)$",
            r"\1; let other = ModelConfiguration(\n                url: url)")),
        ("a container with an inferred configuration", sub(
            STORE_FACTORY, r"configurations: configuration\)", "configurations: .init(url: url))")),
        ("a container with no configurations", sub(STORE_FACTORY, r"configurations: configuration\)", "configurations: [])")),
        (".none only in a block comment", sub(
            STORE_FACTORY, r", cloudKitDatabase: \.none\)", " /* , cloudKitDatabase: .none */)")),
        (".none only inside a string", sub(
            STORE_FACTORY, r'ModelConfiguration\("Roundsmith", (.*), cloudKitDatabase: \.none\)',
            r'ModelConfiguration("cloudKitDatabase: .none", \1)')),
        (".none only in a block comment on the line above", sub(
            STORE_FACTORY, r"^(\s*)(let configuration = ModelConfiguration\(.*), cloudKitDatabase: \.none\)$",
            r"\1/* cloudKitDatabase: .none\n\1*/ \2)")),
        ("a container with no configurations, spaced", sub(
            STORE_FACTORY, r"configurations: configuration\)", "configurations: [ ])")),
        ("an inferred container with for: on the next line", add(
            "App/Roundsmith/Mutant.swift",
            "let store = SwiftDataWorkoutStore(container: try .init(\n    for: SavedWorkout.self))\n")),
        ("an inferred container with a comment before for:", add(
            "App/Roundsmith/Mutant.swift",
            "let store = SwiftDataWorkoutStore(container: try .init( // all of it\n    for: SavedWorkout.self))\n")),
        ("a raw string that hides the rest of the factory", sub(
            STORE_FACTORY, r"^(\s*)(let schema = Schema\(versionedSchema: CurrentSchema\.self\))$",
            r'\1let quote = #"""#\n\1\2\n\1let other = ModelConfiguration(url: URL(filePath: "x"))')),
        ("a raw string that hides the rest of its line", sub(
            STORE_FACTORY, r"^(\s*)(let configuration = ModelConfiguration\(\"Roundsmith\".*), cloudKitDatabase: \.none\)$",
            r'\1let slash = #"\\"#; \2) // "')),
        ("a raw string in a comment-free line of the factory", append(STORE_FACTORY, '\nlet note = #"plain"#\n')),
        ("a container without the configurations label", sub(STORE_FACTORY, r", configurations: configuration\)", ")")),
        ("a container without the migration plan", sub(STORE_FACTORY, r"migrationPlan: RoundsmithMigrationPlan\.self, ", "")),
        ("an inferred container in the factory", append(
            STORE_FACTORY, "\nfunc other(schema: Schema) throws -> ModelContainer { try .init(for: schema) }\n")),
        ("a configuration in a view", add(
            "App/Roundsmith/Mutant.swift", "import SwiftData\nlet c = ModelConfiguration(cloudKitDatabase: .none)\n")),
        ("a configuration in a test", add(
            "App/RoundsmithTests/Mutant.swift", "import SwiftData\nlet c = ModelConfiguration(isStoredInMemoryOnly: true)\n")),
        ("a container in the store", add(
            "App/Roundsmith/Storage/Mutant.swift", "import SwiftData\nlet c = try ModelContainer(for: SavedWorkout.self)\n")),
        ("a container in a test", add(
            "App/RoundsmithTests/Mutant.swift", "import SwiftData\nlet c = try ModelContainer(for: SavedWorkout.self)\n")),
        ("the container modifier on the scene", add(
            "App/Roundsmith/Mutant.swift", "import SwiftUI\nlet s = WindowGroup { EmptyView() }.modelContainer(for: SavedWorkout.self)\n")),
        ("an inferred container in a view model", add(
            "App/Roundsmith/Mutant.swift", "import SwiftData\nlet c: ModelContainer = try .init(for: SavedWorkout.self)\n")),
        ("an inferred container assigned later", add(
            "App/Roundsmith/Mutant.swift", "import SwiftData\nlet c: ModelContainer\nc = try .init(for: SavedWorkout.self)\n")),
        ("a container type passed around to be called", add(
            "App/Roundsmith/Mutant.swift", "import SwiftData\nlet make = ModelContainer.self\n")),
        ("a custom data store configuration", add(
            "App/Roundsmith/Mutant.swift", "import SwiftData\nstruct Remote: DataStoreConfiguration {}\n")),
        ("a Core Data CloudKit container", add(
            "App/Roundsmith/Mutant.swift", 'let c = NSPersistentCloudKitContainer(name: "x")\n')),
        ("the iCloud key-value store", add(
            "App/Roundsmith/Mutant.swift", "import Foundation\nlet s = NSUbiquitousKeyValueStore.default\n")),
        ("an iCloud Drive folder", add(
            "App/Roundsmith/Mutant.swift", "import Foundation\nlet u = FileManager.default.url(forUbiquityContainerIdentifier: nil)\n")),
        ("a CloudKit container in Core", add("Core/Sources/WorkoutCore/Mutant.swift", "let c = CKContainer.default()\n")),
    ]),
    ("no call wipes the store", rule_no_store_wipe, [
        ("every row of a model deleted, a block comment before the label", add(
            "App/Roundsmith/Storage/Mutant.swift", "func reset(_ c: ModelContext) throws { try c.delete(/* all */ model: SavedWorkout.self) }\n")),
        ("the store file overwritten, a block comment before the label", add(
            "App/Roundsmith/Mutant.swift", "func blank(_ url: URL) throws { try Data().write(/* over */ to: url) }\n")),
        ("the store file overwritten, a block comment over two lines before the label", add(
            "App/Roundsmith/Mutant.swift", "func blank(_ url: URL) throws {\n    try Data().write(/* over\n the store */ to: url)\n}\n")),
        ("a file handle for writing made from its type alone", add(
            "App/Roundsmith/Mutant.swift", "func handle(_ url: URL) throws -> FileHandle {\n    let h: FileHandle = try .init(forWritingTo: url)\n    return h\n}\n")),
        ("a file handle for updating made from its type alone", add(
            "App/Roundsmith/Mutant.swift", "func handle(_ url: URL) throws -> FileHandle {\n    let h: FileHandle = try .init(forUpdating: url)\n    return h\n}\n")),
        ("the C fopen on the store path", add("App/Roundsmith/Mutant.swift", "func blank(_ path: String) { _ = fopen(path, \"w\") }\n")),
        ("the C open with write flags", add(
            "App/Roundsmith/Mutant.swift", "func blank(_ path: String) { _ = open(path, O_WRONLY | O_TRUNC) }\n")),
        ("the C open with its flags as a number", add("App/Roundsmith/Mutant.swift", "func blank(_ path: String) { _ = open(path, 1025) }\n")),
        ("a write flag kept in a constant", add("App/Roundsmith/Mutant.swift", "let how = O_TRUNC\n")),
        ("the C open behind its module name", add("App/Roundsmith/Mutant.swift", "func blank(_ path: String) { _ = Darwin.open(path, 1025) }\n")),
        ("the C truncate on the store path", add("App/Roundsmith/Mutant.swift", "func blank(_ path: String) { _ = truncate(path, 0) }\n")),
        ("the C ftruncate on a descriptor", add("App/Roundsmith/Mutant.swift", "func blank(_ fd: Int32) { _ = ftruncate(fd, 0) }\n")),
        ("a file handle cut short", add(
            "App/Roundsmith/Mutant.swift", "func blank(_ h: FileHandle) throws { try h.truncate(atOffset: 0) }\n")),
        ("deleteAllData on the container", add("App/Roundsmith/Storage/Mutant.swift", "func reset(_ c: ModelContainer) { c.deleteAllData() }\n")),
        ("erase on the container", add("App/Roundsmith/Storage/Mutant.swift", "func reset(_ c: ModelContainer) throws { try c.erase() }\n")),
        ("erase in a test", add("App/RoundsmithTests/Mutant.swift", "func reset(_ c: ModelContainer) throws { try c.erase () }\n")),
        ("a destroyed Core Data store", add(
            "App/Roundsmith/Mutant.swift", "try coordinator.destroyPersistentStore(at: url, type: .sqlite)\n")),
        ("erase as a method reference", add(
            "App/Roundsmith/Storage/Mutant.swift", "func reset(_ c: ModelContainer) throws { let wipe = c.erase; try wipe() }\n")),
        ("every row of a model deleted", add(
            "App/Roundsmith/Storage/Mutant.swift", "func reset(_ c: ModelContext) throws { try c.delete(model: SavedWorkout.self) }\n")),
        ("every row of a model deleted in a test", add(
            "App/RoundsmithTests/Mutant.swift", "func reset(_ c: ModelContext) throws { try c.delete (model: SavedWorkout.self) }\n")),
        ("every row of a model deleted, the label on the next line", add(
            "App/Roundsmith/Storage/Mutant.swift",
            "func reset(_ c: ModelContext) throws {\n    try c.delete(\n        model: SavedWorkout.self)\n}\n")),
        ("erase in backticks", add(
            "App/Roundsmith/Storage/Mutant.swift", "func reset(_ c: ModelContainer) throws { try c.`erase`() }\n")),
        ("the store file overwritten, the label on the next line", add(
            "App/Roundsmith/Mutant.swift", "func blank(_ url: URL) throws {\n    try Data().write(\n        to: url)\n}\n")),
        ("the store file overwritten by path", add(
            "App/Roundsmith/Mutant.swift", 'func blank(_ path: String) throws { try "".write(toFile: path, atomically: true, encoding: .utf8) }\n')),
        ("the store file put in the trash", add(
            "App/Roundsmith/Mutant.swift", "func bin(_ url: URL) throws { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }\n")),
        ("the store file created anew", add(
            "App/Roundsmith/Mutant.swift", "func fresh(_ path: String) { _ = FileManager.default.createFile(atPath: path, contents: nil) }\n")),
        ("a file copied over the store", add(
            "App/Roundsmith/Mutant.swift", "func over(_ a: URL, _ b: URL) throws { try FileManager.default.copyItem(at: a, to: b) }\n")),
        ("a file handle for writing", add(
            "App/Roundsmith/Mutant.swift", "func open(_ url: URL) throws -> FileHandle { try FileHandle(forWritingTo: url) }\n")),
        ("a file handle for updating", add(
            "App/Roundsmith/Mutant.swift", "func open(_ url: URL) throws -> FileHandle { try FileHandle(forUpdating: url) }\n")),
        ("an output stream", add(
            "App/Roundsmith/Mutant.swift", "func stream(_ url: URL) -> OutputStream? { OutputStream(url: url, append: false) }\n")),
        ("unlink on the store path", add("App/Roundsmith/Mutant.swift", "func gone(_ path: String) { unlink(path) }\n")),
        ("the C remove on the store path", add("App/Roundsmith/Mutant.swift", "func gone(_ path: String) { _ = remove(path) }\n")),
        ("the C rename on the store path", add(
            "App/Roundsmith/Mutant.swift", "func aside(_ a: String, _ b: String) { _ = rename(a, b) }\n")),
        ("the C remove behind its module name", add(
            "App/Roundsmith/Mutant.swift", "func gone(_ path: String) { _ = Darwin.remove(path) }\n")),
        ("the store file removed", add(
            "App/Roundsmith/Storage/Mutant.swift", "func reset(_ url: URL) throws { try FileManager.default.removeItem(at: url) }\n")),
        ("the store file moved aside", add(
            "App/Roundsmith/Mutant.swift", "func aside(_ a: URL, _ b: URL) throws { try FileManager.default.moveItem(at: a, to: b) }\n")),
        ("the store file replaced", add(
            "App/Roundsmith/Mutant.swift",
            "func swap(_ a: URL, _ b: URL) throws { _ = try FileManager.default.replaceItemAt(a, withItemAt: b) }\n")),
        ("the store file overwritten", add(
            "App/Roundsmith/Storage/Mutant.swift", "func blank(_ url: URL) throws { try Data().write(to: url) }\n")),
    ]),
    ("schema version 1 of the store is frozen", rule_schema_v1_frozen, [
        ("a property added", sub(SCHEMA_V1, r"^(\s*)(var payloadVersion: Int = 1)$", r"\1\2\n\1var note: String = \"\"")),
        ("a property renamed", sub(SCHEMA_V1, r"var sortOrder: Int = 0", "var position: Int = 0")),
        ("a comment changed", sub(SCHEMA_V1, r"// FROZEN\.", "// Frozen.")),
        ("the file deleted", lambda r: r.drop(SCHEMA_V1)),
    ]),
    ("required-reason API: UserDefaults in one file, nothing else", rule_no_required_reason_api, [
        ("UserDefaults in the app", add("App/Roundsmith/Mutant.swift", 'import Foundation\nUserDefaults.standard.set(true, forKey: "seeded")\n')),
        ("UserDefaults in a settings view", add(
            "App/Roundsmith/Settings/Mutant.swift", 'import SwiftUI\nlet on = UserDefaults.standard.bool(forKey: "settings.voice")\n')),
        ("UserDefaults in the audio layer", add(
            "App/Roundsmith/Audio/Mutant.swift", 'import Foundation\nlet id = UserDefaults.standard.string(forKey: "settings.voiceIdentifier")\n')),
        ("UserDefaults in another test file", add(
            "App/RoundsmithTests/Mutant.swift", "import Foundation\nlet d = UserDefaults.standard\n")),
        ("UserDefaults in a UI test", add(
            "App/RoundsmithUITests/Mutant.swift", "import Foundation\nlet d = UserDefaults.standard\n")),
        ("AppStorage in a view", add("App/Roundsmith/Mutant.swift", 'import SwiftUI\nstruct V { @AppStorage("voice") var voice = true }\n')),
        ("@AppStorage in the settings folder", add(
            "App/Roundsmith/Settings/Mutant.swift", 'import SwiftUI\nstruct V { @AppStorage("settings.voice") var voice = true }\n')),
        ("AppStorage in the store file", append(
            SETTINGS_STORE, 'struct Mutant { @AppStorage("settings.beeps") var beeps = true }\n')),
        ("AppStorage in the store's test", append(
            SETTINGS_STORE_TEST, 'struct Mutant { @AppStorage("settings.beeps") var beeps = true }\n')),
        ("NSUserDefaults in the store file", append(SETTINGS_STORE, "let mutant = NSUserDefaults.standard\n")),
        ("CFPreferences in the app", add(
            "App/Roundsmith/Mutant.swift",
            'import Foundation\nlet v = CFPreferencesCopyAppValue("k" as CFString, kCFPreferencesCurrentApplication)\n')),
        ("CFPreferences in the store file", append(SETTINGS_STORE, "func mutant() { CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication) }\n")),
        ("CFPreferences in the store's test", append(SETTINGS_STORE_TEST, "func mutant() { CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication) }\n")),
        ("a shared container in the store file", sub(
            SETTINGS_STORE, r"UserDefaults = \.standard", 'UserDefaults = UserDefaults(suiteName: "group.com.roundsmith.app")!')),
        ("suiteName in another test file", add(
            "App/RoundsmithTests/Mutant.swift", 'import Foundation\nlet d = UserDefaults(suiteName: "x")\n')),
        ("suiteName without UserDefaults in the app", add(
            "App/Roundsmith/Mutant.swift", 'import Foundation\nlet name: String? = nil\nlet d = Defaults(suiteName: name)\n')),
        ("a domain wiped in the store file", append(
            SETTINGS_STORE, 'func mutant() { UserDefaults.standard.removePersistentDomain(forName: "com.roundsmith.app") }\n')),
        ("defaults registered in the store file", append(
            SETTINGS_STORE, 'func mutant(_ d: Any) { register(defaults: ["settings.voice": true]) }\n')),
        ("every key read in the store file", append(
            SETTINGS_STORE, "func mutant() -> Int { UserDefaults.standard.dictionaryRepresentation().count }\n")),
        ("the defaults property not private", sub(SETTINGS_STORE, r"private let defaults: UserDefaults", "let defaults: UserDefaults")),
        ("a second defaults property, not private", append(
            SETTINGS_STORE, "extension SettingsStore { static var shared = UserDefaults.standard }\n")),
        ("system uptime in the store file", append(SETTINGS_STORE, "let mutant = ProcessInfo.processInfo.systemUptime\n")),
        ("UserDefaults in Core", add("Core/Sources/WorkoutCore/Mutant.swift", "import Foundation\nlet d = UserDefaults.standard\n")),
        ("system uptime", add("App/Roundsmith/Mutant.swift", "import Foundation\nlet t = ProcessInfo.processInfo.systemUptime\n")),
        ("mach_absolute_time", add("Core/Sources/WorkoutCore/Mutant.swift", "import Foundation\nlet t = mach_absolute_time()\n")),
        ("a file's modification date", add(
            "App/Roundsmith/Mutant.swift", "import Foundation\nlet d = try FileManager.default.attributesOfItem(atPath: p)[.modificationDate]\n")),
        ("a file's creation date key", add(
            "App/Roundsmith/Mutant.swift", "import Foundation\nlet v = try url.resourceValues(forKeys: [.creationDateKey])\n")),
        ("a content modification date key", add(
            "App/Roundsmith/Mutant.swift", "import Foundation\nlet v = try url.resourceValues(forKeys: [.contentModificationDateKey])\n")),
        ("free disk space", add(
            "App/Roundsmith/Mutant.swift", "import Foundation\nlet f = try FileManager.default.attributesOfFileSystem(forPath: p)[.systemFreeSize]\n")),
        ("disk size", add(
            "App/Roundsmith/Mutant.swift", "import Foundation\nlet f = try FileManager.default.attributesOfFileSystem(forPath: p)[.systemSize]\n")),
        ("available capacity", add(
            "App/Roundsmith/Mutant.swift", "import Foundation\nlet v = try url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])\n")),
        ("statfs", add("App/Roundsmith/Mutant.swift", "import Foundation\nvar s = statfs()\n")),
        ("statvfs", add("App/Roundsmith/Mutant.swift", "import Foundation\nvar s = statvfs()\n")),
        ("fstat", add("App/Roundsmith/Mutant.swift", "import Foundation\nfstat(fd, &info)\n")),
        ("getattrlist", add("App/Roundsmith/Mutant.swift", "import Foundation\ngetattrlist(path, &list, &buffer, size, 0)\n")),
        ("active keyboards", add("App/Roundsmith/Mutant.swift", "import UIKit\nlet m = UITextInputMode.activeInputModes\n")),
    ]),
    ("store/ and signing material are not tracked", rule_store_private, [
        ("a tracked note", lambda r: r.track("store/eng/notes.md")),
        ("store/ not ignored", sub(".gitignore", r"^store/\s*$", "")),
        ("a tracked key file", lambda r: r.track("App/AuthKey.p8")),
    ]),
]


# The other half of a self-test: repos a rule must still pass. Without these, a rule that fails on every
# background mode (`audio` too) would catch all its mutants and block the next card.
ALLOWED: list[tuple[str, Callable[[Repo], list[str]], list[Mutant]]] = [
    ("the background mode is exactly audio, declared in App/Roundsmith-Info.plist", rule_background_modes, [
        ("the scheme's archive action written on one line", sub(
            SCHEME, r"<ArchiveAction\s+buildConfiguration", "<ArchiveAction buildConfiguration")),
        ("a comment in the project about scripts", append(PBXPROJ, "\n/* this project runs no shell script and has no build rule */\n")),
        ("the plist written on one line", add(BACKGROUND_PLIST, info_plist("<array><string>audio</string></array>"))),
        ("the plist named through $(SRCROOT)", sub(
            PBXPROJ, r'INFOPLIST_FILE = "Roundsmith-Info\.plist";', 'INFOPLIST_FILE = "$(SRCROOT)/Roundsmith-Info.plist";', count=0)),
        ("bundled data with an array at the top, beside the declaration", add(
            "App/Roundsmith/Templates.plist", '<plist version="1.0"><array><string>Tabata</string></array></plist>\n')),
        ("another property list without background modes, beside the declaration", add(
            "App/Roundsmith/Settings.plist", '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict/></plist>\n')),
    ]),
    ("audio APIs only in the audio layer, and the session always mixes", rule_audio_one_place, [
        ("speech named in a comment in a view", add("App/Roundsmith/Mutant.swift", "// the sample is spoken with speak( in Audio/\nlet x = 1\n")),
        ("the voice types in a unit test", add(
            "App/RoundsmithTests/Mutant.swift", "import AVFoundation\nlet voices = AVSpeechSynthesisVoice.speechVoices()\n")),
        ("a view model that plays the sample through its protocol", add(
            "App/Roundsmith/Settings/Mutant.swift", "func sample(_ preview: any VoicePreviewing) { preview.play(voiceIdentifier: nil) }\n")),
        ("the engine in a unit test", add("App/RoundsmithTests/Mutant.swift", "import AVFoundation\nlet engine = AVAudioEngine()\n")),
        ("the session named in a comment in a view", add("App/Roundsmith/Mutant.swift", "// AVAudioSession lives in Audio/\nlet x = 1\n")),
        ("ducking with mixing in the audio layer", add(
            AUDIO_FOLDER + "Mutant.swift", "try session.setCategory(.playback, mode: .default, options: [.mixWithOthers, .duckOthers])\n")),
    ]),
    ("SwiftData stores are made in one file and never sync", rule_swiftdata_local, [
        ("a division in a view", add("App/Roundsmith/Mutant.swift", "let half = 10 / 2\n")),
        ("a path with slashes in a string and a block comment in the factory", append(
            STORE_FACTORY, "\n/* the store is one file */\nlet storeFolderNote = \"Library/Application Support\" // a/b\n")),
        ("a container held as a property", add(
            "App/Roundsmith/Storage/Mutant.swift", "import SwiftData\nfinal class Holder {\n    let container: ModelContainer\n"
            "    init(container: ModelContainer, name: String) { self.container = container }\n}\n")),
        ("a test that gets its container from the factory", add(
            "App/RoundsmithTests/Mutant.swift", "func make() throws -> ModelContainer {\n"
            "    try StoreFactory.container(at: .memory(name: \"t\"))\n}\n")),
        ("iCloud named in a comment", add(
            "App/Roundsmith/Mutant.swift", "// no ModelConfiguration, no CKContainer, no NSPersistentCloudKitContainer here\nlet x = 1\n")),
        ("a view model built with .init(store:)", add(
            "App/Roundsmith/Mutant.swift", "let model: WorkoutListViewModel = .init(store: store)\n")),
        ("a view model built with .init( and store: on the next line", add(
            "App/Roundsmith/Mutant.swift", "let model: WorkoutListViewModel = .init(\n    store: store)\n")),
        ("a comment and a message in the factory that name the words", append(
            STORE_FACTORY, "\n/* ModelConfiguration and cloudKitDatabase are named here only */\n"
            'let storeNote = "ModelConfiguration( without cloudKitDatabase: .none would sync; [] too"\n')),
    ]),
    ("no call wipes the store", rule_no_store_wipe, [
        ("the app's own open functions, called through their type", add(
            "App/Roundsmith/Mutant.swift",
            "func start(_ url: URL) -> StoreOpening {\n    _ = WheelForm(open: nil) { }\n    return StoreFactory.open(.disk(url))\n}\n"
            "extension StoreFactory {\n    static func again(_ url: URL) -> StoreOpening { Self.open(.disk(url)) }\n}\n")),
        ("a text cut short for display, and file calls named in a line comment", add(
            "App/Roundsmith/Mutant.swift", "// never truncate( or fopen( a file here\nlet mode = Text.TruncationMode.tail\n")),
        ("a rollback of the context", add("App/Roundsmith/Storage/Mutant.swift", "func undo(_ c: ModelContext) { c.rollback() }\n")),
        ("an element taken out of a list, and a list renamed by its own method", add(
            "App/Roundsmith/Mutant.swift",
            "func trim(_ names: inout [String], _ book: Book) {\n    names.remove(at: 0)\n    names.removeAll()\n"
            "    book.rename(to: \"x\")\n}\n")),
        ("a block deleted from a draft", add(
            "App/Roundsmith/Mutant.swift", "func drop(_ draft: inout WorkoutDraft, _ id: UUID) {\n    draft.delete(id)\n"
            "    draft.delete(atOffsets: IndexSet(integer: 0))\n}\n")),
        ("one row deleted", add(
            "App/Roundsmith/Storage/Mutant.swift", "func drop(_ c: ModelContext, _ row: SavedWorkout) { c.delete(row) }\n")),
        ("a test that clears its own temporary folder", add(
            "App/RoundsmithTests/Mutant.swift",
            "func clean(_ folder: URL) throws {\n    try Data().write(to: folder.appending(path: \"x\"))\n"
            "    try FileManager.default.removeItem(at: folder)\n}\n")),
    ]),
    ("the privacy manifest declares no tracking, no collection, and UserDefaults for CA92.1 only", rule_privacy_manifest, [
        ("the entry's two keys in the other order", sub(
            PRIVACY,
            r"(<key>NSPrivacyAccessedAPIType</key>\s*<string>[^<]*</string>)(\s*)"
            r"(<key>NSPrivacyAccessedAPITypeReasons</key>\s*<array>\s*<string>CA92\.1</string>\s*</array>)",
            r"\3\2\1")),
    ]),
    ("required-reason API: UserDefaults in one file, nothing else", rule_no_required_reason_api, [
        ("the store reads one more key the same way", append(
            SETTINGS_STORE, 'extension SettingsStore {\n    private static let probe = "settings.probe"\n}\n')),
        ("suiteName named in a comment in the store file", append(
            SETTINGS_STORE, "// UserDefaults(suiteName:) is never used here\n")),
        ("the store's test makes and removes a throwaway domain", append(
            SETTINGS_STORE_TEST,
            'func mutant() throws {\n    let name = "x"\n    let d = UserDefaults(suiteName: name)!\n'
            "    d.removePersistentDomain(forName: name)\n}\n")),
        ("UserDefaults named in a comment in a view", add(
            "App/Roundsmith/Settings/Mutant.swift", "// The settings are kept in UserDefaults by SettingsStore.\nlet x = 1\n")),
        ("a row's own creation time", add(
            "App/Roundsmith/Mutant.swift", "let createdAt = Date()\nlet updatedAt = createdAt\n")),
        ("a file's size in a test", add(
            "App/RoundsmithTests/Mutant.swift", "let size = try FileManager.default.attributesOfItem(atPath: path)[.size]\n")),
    ]),
    ("no other way to stay alive in the background", rule_no_keep_alive, [
        ("a background task named in a comment", add("App/Roundsmith/Mutant.swift", "// no BGTaskScheduler here\nlet x = 1\n")),
    ]),
]


def run_rules(repo: Repo) -> tuple[list[str], list[str], int, int]:
    """(rule failures, self-test failures, mutants caught, allowed variants passed)"""
    rule_fails, self_fails, caught, allowed = [], [], 0, 0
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
    for name, rule, variants in ALLOWED:
        if rule(repo):
            continue  # reported above as a rule failure
        for label, change in variants:
            try:
                found = rule(change(repo))
            except MutantError as error:
                self_fails.append(f"[{name}] allowed variant `{label}` could not be built: {error}")
                continue
            if found:
                self_fails.append(f"[{name}] allowed variant `{label}` was refused: {found[0]}")
            else:
                allowed += 1
    return rule_fails, self_fails, caught, allowed


# ---------------------------------------------------------------------------------------------------------
# tools/app_results.py: results it must refuse, and results it must accept
# ---------------------------------------------------------------------------------------------------------

def load_app_results() -> Any:
    """tools/app_results.py as a module, from its text. Nothing is written (no bytecode file) and the
    script's command line does not run. Raises when the file is missing or cannot be loaded."""
    path = ROOT / APP_RESULTS
    module = types.ModuleType("app_results")
    module.__file__ = str(path)
    exec(compile(path.read_text(encoding="utf-8"), str(path), "exec"), module.__dict__)
    return module


def result_summary(passed: int, failures: tuple[str, ...] = (), result: str | None = None) -> dict[str, Any]:
    """A summary as `xcresulttool get test-results summary` writes it, with the keys that are read."""
    return {"result": result or ("Failed" if failures else "Passed"), "passedTests": passed,
            "failedTests": len(failures), "skippedTests": 0,
            "testFailures": [{"testIdentifierString": name, "testName": name.split("/")[-1],
                              "targetName": "RoundsmithUITests", "failureText": "XCTAssertTrue failed"}
                             for name in failures]}


def result_tests(results: dict[str, str]) -> dict[str, Any]:
    """A list of tests as `xcresulttool get test-results tests` writes it: plan, bundle, suite, test case."""
    suites: dict[str, list[dict[str, Any]]] = {}
    for identifier, result in results.items():
        suites.setdefault(identifier.split("/")[0], []).append(
            {"nodeType": "Test Case", "name": identifier.split("/")[-1], "nodeIdentifier": identifier, "result": result})
    return {"testNodes": [{"nodeType": "Test Plan", "name": "Roundsmith", "children": [
        {"nodeType": "UI test bundle", "name": "RoundsmithUITests", "children": [
            {"nodeType": "Test Suite", "name": name, "children": cases} for name, cases in suites.items()]}]}]}


def result_bundle(results: dict[str, str], result: str | None = None) -> dict[str, Any]:
    failed = tuple(name for name, value in results.items() if value == "Failed")
    passed = sum(1 for value in results.values() if value == "Passed")
    return {"summary": result_summary(passed, failed, result), "tests": result_tests(results)}


UNIT_OK = {"SuiteTests/first()": "Passed", "SuiteTests/second()": "Passed", "CueTests/sound()": "Passed"}
UI_OK = {"ListUITests/testOpen()": "Passed", "ListUITests/testMove()": "Passed", "FormUITests/testType()": "Passed"}
UI_ONE_FAILED = {**UI_OK, "FormUITests/testType()": "Failed"}
UNIT_ONE_FAILED = {**UNIT_OK, "CueTests/sound()": "Failed"}


def result_state(**changes: Any) -> dict[str, Any]:
    """A run that passed at once, with `changes` laid over it."""
    state = {"unit": result_bundle(UNIT_OK), "unit-repeat": None, "ui": result_bundle(UI_OK), "ui-repeat": None,
             "screenshots": 5}
    renamed = {key.replace("_", "-"): value for key, value in changes.items()}
    return {**state, **renamed}


def refused(state: dict[str, Any]) -> Callable[[Any], bool]:
    return lambda module: bool(module.judge(state).problems)


def accepted(state: dict[str, Any], line: str | None = None, *named: str) -> Callable[[Any], bool]:
    """Passed, with exactly `line` as the last line or, after a repeat, with the mark and every name in it."""
    def check(module: Any) -> bool:
        verdict = module.judge(state)
        if verdict.problems:
            return False
        if line is not None:
            return verdict.line == line and not verdict.repeated
        return "on the second attempt" in verdict.line and all(name in verdict.line for name in named)
    return check


SKIP_TESTS = result_tests({
    "ListUITests/testOpen()": "Passed", "FormUITests/testType()": "Failed", "FormUITests/testNever()": "unknown",
    "ListUITests/test$(touch x)()": "Passed", "ListUITests/testA; rm -rf b()": "Passed",
    "Outer/Inner/testNested()": "Passed", "ListUITests/-only-testing:Other()": "Passed"})
MANIFEST_FIRST = [{"testIdentifier": "ListUITests/testOpen()", "attachments": [{"exportedFileName": "a.png"}]},
                  {"testIdentifier": "FormUITests/testType()", "attachments": [{"exportedFileName": "b.png"}]}]
MANIFEST_SECOND = [{"testIdentifier": "FormUITests/testType()", "attachments": [{"exportedFileName": "c.png"}]}]

# (what the case shows, "refused" or "accepted", a check of the loaded script that is true when it does so)
RESULT_CASES: list[tuple[str, str, Callable[[Any], bool]]] = [
    ("a run that passed at once", "accepted",
     accepted(result_state(), "6 passed, 0 failed, 0 skipped, 5 screenshot(s)")),
    ("a unit test that failed first and passed when the unit tests were repeated", "accepted",
     accepted(result_state(unit=result_bundle(UNIT_ONE_FAILED), unit_repeat=result_bundle(UNIT_OK)), None,
              "unit tests CueTests/sound()")),
    ("a UI test that failed first and passed alone on the second attempt", "accepted",
     accepted(result_state(ui=result_bundle(UI_ONE_FAILED),
                           ui_repeat=result_bundle({"FormUITests/testType()": "Passed"})), None,
              "UI tests FormUITests/testType()", "6 passed, 0 failed")),
    ("a UI test that failed first and passed when every UI test was repeated", "accepted",
     accepted(result_state(ui=result_bundle(UI_ONE_FAILED), ui_repeat=result_bundle(UI_OK)), None,
              "UI tests FormUITests/testType()", "6 passed, 0 failed")),
    ("a second bundle beside a first attempt that passed still carries the mark", "accepted",
     accepted(result_state(ui_repeat=result_bundle(UI_OK)), None, "UI tests")),
    ("a UI test that never ran on the first attempt and passed on the second", "accepted",
     accepted(result_state(ui=result_bundle({"ListUITests/testOpen()": "Passed"}, "Failed"),
                           ui_repeat=result_bundle({"ListUITests/testMove()": "Passed", "FormUITests/testType()": "Passed"})),
              None, "UI tests no test named", "6 passed")),
    ("a failed UI test and no second attempt", "refused", refused(result_state(ui=result_bundle(UI_ONE_FAILED)))),
    ("a failed unit test and no second attempt", "refused", refused(result_state(unit=result_bundle(UNIT_ONE_FAILED)))),
    ("a UI test that failed on both attempts", "refused", refused(result_state(
        ui=result_bundle(UI_ONE_FAILED), ui_repeat=result_bundle({"FormUITests/testType()": "Failed"})))),
    ("a unit test that failed on both attempts", "refused", refused(result_state(
        unit=result_bundle(UNIT_ONE_FAILED), unit_repeat=result_bundle(UNIT_ONE_FAILED)))),
    ("a second attempt whose run failed although every test it lists passed", "refused", refused(result_state(
        ui=result_bundle(UI_ONE_FAILED), ui_repeat=result_bundle({"FormUITests/testType()": "Passed"}, "Failed")))),
    ("repeated unit tests whose run failed although every test they list passed", "refused", refused(result_state(
        unit=result_bundle(UNIT_ONE_FAILED), unit_repeat=result_bundle(UNIT_OK, "Failed")))),
    ("a second attempt that ran another test than the one that failed", "refused", refused(result_state(
        ui=result_bundle(UI_ONE_FAILED), ui_repeat=result_bundle({"ListUITests/testOpen()": "Passed"})))),
    ("a second attempt that ran no test and still says Passed", "refused", refused(result_state(
        ui=result_bundle(UI_ONE_FAILED), ui_repeat=result_bundle({})))),
    ("a second attempt that skipped the test that failed", "refused", refused(result_state(
        ui=result_bundle(UI_ONE_FAILED), ui_repeat=result_bundle({"FormUITests/testType()": "Skipped", "ListUITests/testOpen()": "Passed"})))),
    ("repeated unit tests without the test that failed first", "refused", refused(result_state(
        unit=result_bundle(UNIT_ONE_FAILED), unit_repeat=result_bundle({"SuiteTests/first()": "Passed"})))),
    ("a first attempt that failed with no test named, and no second attempt", "refused",
     refused(result_state(ui=result_bundle(UI_OK, "Failed")))),
    ("no unit test bundle", "refused", refused(result_state(unit=None))),
    ("no UI test bundle", "refused", refused(result_state(ui=None))),
    ("a second UI bundle and no first", "refused", refused(result_state(ui=None, ui_repeat=result_bundle(UI_OK)))),
    ("a unit bundle that cannot be read", "refused", refused(result_state(unit={"summary": None, "tests": None}))),
    ("a UI bundle that cannot be read", "refused", refused(result_state(ui={"summary": None, "tests": None}))),
    ("a second UI bundle that cannot be read", "refused", refused(result_state(
        ui=result_bundle(UI_ONE_FAILED), ui_repeat={"summary": None, "tests": None}))),
    ("a second UI bundle whose list of tests cannot be read", "refused", refused(result_state(
        ui=result_bundle(UI_ONE_FAILED), ui_repeat={"summary": result_summary(1), "tests": None}))),
    ("a first UI bundle whose list of tests cannot be read, beside a second", "refused", refused(result_state(
        ui={"summary": result_summary(2, ("FormUITests/testType()",)), "tests": None},
        ui_repeat=result_bundle({"FormUITests/testType()": "Passed"})))),
    ("a summary that is not a dictionary", "refused", refused(result_state(ui={"summary": [], "tests": {}}))),
    ("unit tests that passed none", "refused", refused(result_state(unit=result_bundle({})))),
    ("UI tests that passed none", "refused", refused(result_state(ui=result_bundle({})))),
    ("no screenshot", "refused", refused(result_state(screenshots=0))),
    ("a result that is not Passed with no failure counted", "refused",
     refused(result_state(unit=result_bundle(UNIT_OK, "unknown")))),
    ("a test name that is not a plain identifier is never put on a command line", "refused",
     lambda module: (lambda arguments, left_out: arguments == ["-skip-testing:RoundsmithUITests/ListUITests/testOpen"]
                     and sorted(left_out) == ["ListUITests/-only-testing:Other()", "ListUITests/test$(touch x)()",
                                              "ListUITests/testA; rm -rf b()", "Outer/Inner/testNested()"])(
         *module.skip_arguments(SKIP_TESTS))),
    ("nothing is skipped when no test is named as failed (only passed, skipped or expected failures), or the list cannot be read", "refused",
     lambda module: module.skip_arguments(result_tests(UI_OK)) == ([], []) and module.skip_arguments(None) == ([], [])
     and module.skip_arguments(result_tests({**UI_OK, "FormUITests/testType()": "Skipped"})) == ([], [])
     and module.skip_arguments(result_tests({**UI_OK, "FormUITests/testType()": "Expected Failure"})) == ([], [])
     and module.skip_arguments({"testNodes": "x"}) == ([], [])),
    ("the tests that passed are skipped on the second attempt, the failed one is not", "accepted",
     lambda module: module.skip_arguments(result_tests(UI_ONE_FAILED)) == (
         ["-skip-testing:RoundsmithUITests/ListUITests/testOpen", "-skip-testing:RoundsmithUITests/ListUITests/testMove"], [])),
    ("a repeated test's first pictures are left out of screenshots/, and each picture names its attempt", "refused",
     lambda module: module.merge_manifests(MANIFEST_FIRST, MANIFEST_SECOND, {"FormUITests/testType()"}) == [
         {"testIdentifier": "ListUITests/testOpen()", "attachments": [{"exportedFileName": "a.png", "attempt": 1}]},
         {"testIdentifier": "FormUITests/testType()", "attachments": [{"exportedFileName": "c.png", "attempt": 2}]}]),
]


def run_result_cases() -> tuple[list[str], int, int]:
    """(failures, cases refused, cases accepted). A script that is missing, cannot be loaded, or raises on
    a case is a failure with its reason, never a traceback."""
    try:
        module = load_app_results()
    except Exception as error:  # a missing file, a syntax error, anything its top level raises
        return [f"{APP_RESULTS}: could not be loaded ({type(error).__name__}: {error})"], 0, 0
    fails, counts = [], {"refused": 0, "accepted": 0}
    for label, kind, check in RESULT_CASES:
        try:
            held = check(module)
        except Exception as error:  # a case the script cannot even read is a failed case
            fails.append(f"{APP_RESULTS}: case `{label}` raised {type(error).__name__}: {error}")
            continue
        if held:
            counts[kind] += 1
        else:
            fails.append(f"{APP_RESULTS}: case `{label}` was NOT {kind}")
    return fails, counts["refused"], counts["accepted"]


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
    rule_fails, self_fails, caught, allowed = run_rules(repo)
    for line in rule_fails:
        print("FAIL:", line)
    case_fails, cases_refused, cases_accepted = run_result_cases()
    self_fails += case_fails
    for line in self_fails:
        print("FAIL (self-test):", line)
    if rule_fails or self_fails:
        print(f"check.py: FAILED: {len(rule_fails)} rule failure(s), {len(self_fails)} self-test failure(s)")
        return 1
    rules = (f"{len(RULES)} repo rules passed, {caught} mutants caught, {allowed} allowed variants passed, "
             f"{cases_refused} app-result cases refused and {cases_accepted} accepted")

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
