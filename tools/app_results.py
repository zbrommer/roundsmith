#!/usr/bin/env python3
"""Reads the result bundles of the Mac job in pr-check.yml and says whether the app tests passed.

Python standard library only. Three commands, all given the results folder ($OUT) or one bundle:

  skips <ui.xcresult>   prints one `-skip-testing:RoundsmithUITests/<Class>/<method>` line per UI test
                        that passed in that bundle, for the second attempt. Prints nothing when it cannot
                        name them: the second attempt then runs every UI test. Always exits 0.
  export <out>          for every result bundle in <out>: writes its summary and its list of tests as JSON,
                        exports the UI screenshots, and writes summary.json. Runs after failed tests too.
  count <out>           judges what `export` wrote and prints the last line. Exit 1 unless the tests passed.

The bundles: unit.xcresult and ui.xcresult are the first attempt of each kind of test; unit-repeat.xcresult
and ui-repeat.xcresult exist only when that first attempt failed and the tests were run once more.
Whether a repeat happened is read from these folders, never from a variable a step set.

The judging (`judge`, `skip_arguments`, `merge_manifests`) is plain functions over the JSON, so
tools/check.py runs them on every PR against cases they must refuse and cases they must accept.
docs/ci-and-release.md describes the artifact and the last line.
"""
from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Any, NamedTuple

UI_TARGET = "RoundsmithUITests"
# A test class or method name. Anything else is never put on a command line: it is left out of the skip
# list, so that test simply runs again.
NAME = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
BUNDLES = ("unit", "unit-repeat", "ui", "ui-repeat")
NOT_FAILED = ("Passed", "Skipped", "Expected Failure")
# One xcresulttool call; the export step makes at most ten, inside its 10-minute limit. Each took a
# second or two in the runs read so far.
TOOL_TIMEOUT = 50


class Verdict(NamedTuple):
    problems: list[str]
    passed: int
    failed: int
    skipped: int
    repeated: list[str]   # what was run a second time, as shown in the last line
    line: str             # the last line, without a prefix

    @property
    def ok(self) -> bool:
        return not self.problems


# ---------------------------------------------------------------------------------------------------------
# Pure functions: what tools/check.py tests
# ---------------------------------------------------------------------------------------------------------

def test_cases(tests: Any) -> dict[str, str]:
    """Test identifier (`Class/method()`) -> result, for every test case in the JSON that
    `xcresulttool get test-results tests` prints."""
    found: dict[str, str] = {}

    def walk(node: Any, path: tuple[str, ...]) -> None:
        if not isinstance(node, dict):
            return
        name = str(node.get("name", ""))
        if node.get("nodeType") == "Test Case":
            identifier = node.get("nodeIdentifier") or "/".join(path + (name,))
            result = str(node.get("result", "unknown"))
            # The same test listed twice (two devices, two configurations): one that did not pass wins.
            if found.get(identifier, "Passed") == "Passed":
                found[str(identifier)] = result
            return
        for child in node.get("children") or []:
            walk(child, path + (name,))

    if isinstance(tests, dict):
        for node in tests.get("testNodes") or []:
            walk(node, ())
    return found


def failure_names(summary: Any) -> list[str]:
    """The tests a summary lists as failed, each once, in the order listed."""
    names: list[str] = []
    for failure in (summary or {}).get("testFailures") or []:
        if isinstance(failure, dict):
            name = str(failure.get("testIdentifierString") or failure.get("testName") or "")
            if name and name not in names:
                names.append(name)
    return names


def skip_arguments(tests: Any) -> tuple[list[str], list[str]]:
    """(the `-skip-testing:` arguments for a second UI attempt, the passed tests left out of them).

    One argument per test that passed by name. A passed test whose name is not two plain identifiers is
    left out, so it runs again. When no test is listed as failed (passed, skipped or an expected failure
    only), nothing is skipped: the first attempt failed for a reason no test carries, and the second
    attempt runs every test."""
    cases = test_cases(tests)
    if not any(result not in NOT_FAILED for result in cases.values()):
        return [], []
    arguments, left_out = [], []
    for identifier, result in cases.items():
        if result != "Passed":
            continue
        parts = identifier.split("/")
        if parts[-1].endswith("()"):
            parts[-1] = parts[-1][:-2]
        if len(parts) == 2 and all(NAME.match(part) for part in parts):
            arguments.append(f"-skip-testing:{UI_TARGET}/{parts[0]}/{parts[1]}")
        else:
            left_out.append(identifier)
    return arguments, left_out


def merge_manifests(first: Any, repeat: Any, rerun: set[str]) -> list[dict[str, Any]]:
    """The screenshot manifest after a repeat: a test that ran in the second attempt has its second
    attempt's pictures only; every other test keeps the first attempt's. Each picture says which attempt
    it is from."""
    merged = []
    for attempt, manifest in ((1, first), (2, repeat)):
        for entry in manifest if isinstance(manifest, list) else []:
            if not isinstance(entry, dict):
                continue
            if attempt == 1 and entry.get("testIdentifier") in rerun:
                continue
            copy = dict(entry)
            copy["attachments"] = [dict(a, attempt=attempt) for a in entry.get("attachments") or []
                                   if isinstance(a, dict)]
            merged.append(copy)
    return merged


def summary_passed(summary: Any) -> bool:
    return isinstance(summary, dict) and summary.get("result") == "Passed" and summary.get("failedTests") == 0


def number(summary: Any, key: str) -> int:
    value = summary.get(key) if isinstance(summary, dict) else None
    return value if isinstance(value, int) and not isinstance(value, bool) else 0


def judge(state: dict[str, Any]) -> Verdict:
    """Whether the app tests passed, from what the bundles say.

    state: for each name in BUNDLES, None when there is no such bundle, else
    {"summary": the summary JSON or None, "tests": the tests JSON or None} (None: it could not be read);
    and "screenshots": the number of pictures in screenshots/."""
    problems: list[str] = []
    repeated: list[str] = []
    totals = {"passed": 0, "failed": 0, "skipped": 0}
    passed_by_kind = {}

    for kind, label in (("unit", "unit tests"), ("ui", "UI tests")):
        first, repeat = state.get(kind), state.get(f"{kind}-repeat")
        passed = failed = skipped = 0
        if first is None:
            problems.append(f"the {label} did not run: there is no {kind}.xcresult")
        elif not isinstance(first.get("summary"), dict):
            problems.append(f"{kind}.xcresult is there but its summary could not be read")
        elif summary_passed(first["summary"]) and repeat is None:
            passed, skipped = number(first["summary"], "passedTests"), number(first["summary"], "skippedTests")
        else:
            # A first attempt that did not pass, or a second bundle: this kind of test was repeated.
            first_cases = test_cases(first.get("tests"))
            failed_first = failure_names(first["summary"])
            failed_first += [name for name, result in first_cases.items()
                             if result not in NOT_FAILED and name not in failed_first]
            named = ", ".join(failed_first) or "no test named, the run itself failed"
            repeated.append(f"{label} {named}")
            passed, failed = number(first["summary"], "passedTests"), max(number(first["summary"], "failedTests"), 1)
            skipped = number(first["summary"], "skippedTests")
            if repeat is None:
                problems.append(f"the {label} failed and there is no second attempt ({kind}-repeat.xcresult): {named}")
            elif not isinstance(repeat.get("summary"), dict) or not isinstance(repeat.get("tests"), dict):
                problems.append(f"{kind}-repeat.xcresult is there but could not be read")
            elif kind == "ui" and not isinstance(first.get("tests"), dict):
                problems.append("ui.xcresult is there but its list of tests could not be read")
            else:
                again = test_cases(repeat["tests"])
                # The unit tests are repeated whole; a UI repeat leaves out what passed, so its result is
                # the first attempt's with the second attempt's laid over it.
                if kind == "unit":
                    final = dict(again)
                    passed = number(repeat["summary"], "passedTests")
                    skipped = number(repeat["summary"], "skippedTests")
                else:
                    final = {**first_cases, **again}
                    passed = sum(1 for result in final.values() if result == "Passed")
                    skipped = sum(1 for result in final.values() if result == "Skipped")
                still = [name for name, result in final.items() if result not in NOT_FAILED]
                failed = len(still)
                if not summary_passed(repeat["summary"]):
                    still += [name for name in failure_names(repeat["summary"]) if name not in still]
                    failed = max(len(still), 1)
                    problems.append(f"the {label} failed on the second attempt too: "
                                    f"{', '.join(still) or 'no test named, the run itself failed'}")
                elif still:
                    problems.append(f"{label} that did not pass on either attempt: {', '.join(still)}")
                if not any(result == "Passed" for result in again.values()):
                    problems.append(f"the second attempt of the {label} passed no test")
                # By name: a test that failed first counts only when the second attempt lists it as passed.
                # A second attempt that ran nothing, or ran something else, does not.
                for name in failed_first:
                    if again.get(name) != "Passed":
                        problems.append(f"{name} failed on the first attempt and is not among the {label} "
                                        f"that passed on the second (found: {again.get(name, 'not run')})")
        if passed < 1 and not any(label in problem for problem in problems):
            problems.append(f"no {label[:-1]} passed")
        passed_by_kind[kind] = passed
        totals["passed"] += passed
        totals["failed"] += failed
        totals["skipped"] += skipped

    shots = state.get("screenshots")
    shots = shots if isinstance(shots, int) else 0
    if shots < 1:
        problems.append("the UI tests left no screenshot in screenshots/")

    line = (f"{totals['passed']} passed, {totals['failed']} failed, {totals['skipped']} skipped, "
            f"{shots} screenshot(s)")
    if repeated:
        line += ", on the second attempt: " + "; ".join(repeated)
    return Verdict(problems, totals["passed"], totals["failed"], totals["skipped"], repeated, line)


# ---------------------------------------------------------------------------------------------------------
# Reading and writing files, running xcresulttool
# ---------------------------------------------------------------------------------------------------------

def note(text: str) -> None:
    print(text, file=sys.stderr, flush=True)


def read_json(path: Path) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def write_json(path: Path, value: Any) -> None:
    path.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def tool_json(arguments: list[str]) -> Any:
    """What one `xcrun xcresulttool` call prints, as JSON. None when it fails; the reason goes to the log."""
    try:
        done = subprocess.run(["xcrun", "xcresulttool", *arguments], capture_output=True, text=True,
                              encoding="utf-8", errors="replace", timeout=TOOL_TIMEOUT)
    except (OSError, subprocess.TimeoutExpired) as error:
        note(f"xcresulttool {' '.join(arguments)}: {error}")
        return None
    if done.returncode != 0:
        note(f"xcresulttool {' '.join(arguments)}: exit {done.returncode}: {done.stderr.strip()[:500]}")
        return None
    try:
        return json.loads(done.stdout)
    except ValueError as error:
        note(f"xcresulttool {' '.join(arguments)}: its output is not JSON ({error})")
        return None


def load_state(out: Path) -> dict[str, Any]:
    state: dict[str, Any] = {}
    for name in BUNDLES:
        if (out / f"{name}.xcresult").exists():
            state[name] = {"summary": read_json(out / f"{name}-summary.json"),
                           "tests": read_json(out / f"{name}-tests.json")}
        else:
            state[name] = None
    shots = out / "screenshots"
    state["screenshots"] = sum(1 for _ in shots.rglob("*.png")) if shots.is_dir() else 0
    return state


def command_skips(bundle: Path) -> int:
    if not (bundle / "Info.plist").is_file():
        note(f"{bundle.name} is missing or incomplete: nothing is skipped, the second attempt runs every UI test")
        return 0
    tests = tool_json(["get", "test-results", "tests", "--path", str(bundle)])
    arguments, left_out = skip_arguments(tests)
    for identifier in left_out:
        note(f"not skipped, so it runs again (its name is not two plain identifiers): {identifier!r}")
    if not arguments:
        note("no passed test to skip: the second attempt runs every UI test")
    for argument in arguments:
        print(argument)
    return 0


def export_attachments(bundle: Path, folder: Path) -> Any:
    """Exports a bundle's attachments into `folder` and returns the manifest xcresulttool wrote, or None."""
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    try:
        done = subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", str(bundle),
                               "--output-path", str(folder)], capture_output=True, text=True,
                              encoding="utf-8", errors="replace", timeout=TOOL_TIMEOUT)
    except (OSError, subprocess.TimeoutExpired) as error:
        note(f"could not export the attachments of {bundle.name}: {error}")
        return None
    if done.returncode != 0:
        note(f"could not export the attachments of {bundle.name}: exit {done.returncode}: {done.stderr.strip()[:500]}")
        return None
    return read_json(folder / "manifest.json")


def command_export(out: Path) -> int:
    out.mkdir(parents=True, exist_ok=True)
    for name in BUNDLES:
        bundle = out / f"{name}.xcresult"
        for kind in ("summary", "tests"):
            (out / f"{name}-{kind}.json").unlink(missing_ok=True)
        if not bundle.exists():
            continue
        if not (bundle / "Info.plist").is_file():
            print(f"incomplete result bundle (the test run was stopped): {bundle.name}; nothing is read from it")
            continue
        for kind in ("summary", "tests"):
            value = tool_json(["get", "test-results", kind, "--path", str(bundle)])
            if value is None:
                print(f"::warning::could not read the {kind} of {bundle.name}; the bundle is still in the artifact")
            else:
                write_json(out / f"{name}-{kind}.json", value)

    # Screenshots. Without a second UI attempt, screenshots/ is the first attempt's export. With one, the
    # first attempt's export is kept whole as first-attempt-screenshots/ and screenshots/ holds, for a test
    # that ran again, its second attempt's pictures only.
    shots, first_shots, repeat_shots = out / "screenshots", out / "first-attempt-screenshots", out / "second-attempt-export"
    for folder in (shots, first_shots, repeat_shots):
        shutil.rmtree(folder, ignore_errors=True)
    ui, ui_repeat = out / "ui.xcresult", out / "ui-repeat.xcresult"
    if (ui / "Info.plist").is_file() and not ui_repeat.exists():
        manifest = export_attachments(ui, shots)
        if manifest is not None:
            write_json(shots / "manifest.json", merge_manifests(manifest, None, set()))
    elif ui.exists() or ui_repeat.exists():
        first = export_attachments(ui, first_shots) if (ui / "Info.plist").is_file() else None
        second = export_attachments(ui_repeat, repeat_shots) if (ui_repeat / "Info.plist").is_file() else None
        rerun = set(test_cases(read_json(out / "ui-repeat-tests.json")))
        merged = merge_manifests(first, second, rerun)
        shots.mkdir(parents=True)
        for entry in merged:
            for attachment in entry["attachments"]:
                source = (first_shots if attachment["attempt"] == 1 else repeat_shots) / str(attachment.get("exportedFileName"))
                if source.is_file():
                    shutil.copy2(source, shots / source.name)
        write_json(shots / "manifest.json", merged)
        shutil.rmtree(repeat_shots, ignore_errors=True)

    state = load_state(out)
    verdict = judge(state)
    repeats = {name: state[name]["summary"] for name in ("unit", "ui")
               if state[name] and (state[f"{name}-repeat"] is not None or not summary_passed(state[name]["summary"]))}
    if repeats:
        write_json(out / "first-attempt-summary.json", repeats)
    write_json(out / "summary.json", {
        "result": "Passed" if verdict.ok else "Failed",
        "passedTests": verdict.passed, "failedTests": verdict.failed, "skippedTests": verdict.skipped,
        "screenshots": state["screenshots"], "repeated": verdict.repeated, "problems": verdict.problems,
        "line": verdict.line,
        "bundles": {name: (None if state[name] is None else
                           {"result": (state[name]["summary"] or {}).get("result", "not readable"),
                            "passedTests": number(state[name]["summary"], "passedTests"),
                            "failedTests": number(state[name]["summary"], "failedTests"),
                            "failures": failure_names(state[name]["summary"])})
                    for name in BUNDLES},
    })
    print(f"exported: {verdict.line}" + ("" if verdict.ok else f" (problems: {'; '.join(verdict.problems)})"))
    return 0


def command_count(out: Path) -> int:
    verdict = judge(load_state(out))
    lines = []
    if verdict.repeated and verdict.ok:
        lines.append("::warning::App tests passed only on the SECOND attempt; first-attempt-summary.json in the "
                     "artifact has what failed first: " + "; ".join(verdict.repeated))
    if verdict.ok:
        last = f"App tests PASS: {verdict.line}"
        lines.append(last)
    else:
        last = f"App tests FAILED: {verdict.line}: " + "; ".join(verdict.problems)
        lines.append(f"::error::{last}")
    for line in lines:
        print(line, flush=True)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        try:
            with open(summary, "a", encoding="utf-8") as handle:
                handle.write(last + "\n")
        except OSError as error:
            note(f"could not write the step summary: {error}")
    return 0 if verdict.ok else 1


def main(arguments: list[str]) -> int:
    if len(arguments) == 2 and arguments[0] == "skips":
        return command_skips(Path(arguments[1]))
    if len(arguments) == 2 and arguments[0] == "export":
        return command_export(Path(arguments[1]))
    if len(arguments) == 2 and arguments[0] == "count":
        return command_count(Path(arguments[1]))
    print("usage: app_results.py skips <bundle.xcresult> | export <results folder> | count <results folder>",
          file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
