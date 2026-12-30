#! /bin/sh
# Shared helper sourced by buildtest and run-bats. Not intended to be run
# directly.
#
# Warning-only reports of where a commit's time goes: the slowest tests (from
# the TRX files `dotnet test --report-xunit-trx` writes, or the JUnit report
# `bats --report-formatter junit` writes), the slowest bats files (from that
# same JUnit report) and the slowest parts of a .NET
# build (from an MSBuild file log written with PerformanceSummary and
# ShowTimestamp at detailed verbosity, built with -p:ReportAnalyzer=true).
# Nothing here ever fails: a
# missing python3, a missing or malformed report, or a bad setting prints a
# WARNING line and the caller carries on.
#
# Thresholds come from the environment, with these defaults:
#   SLOW_TEST_THRESHOLD_SECONDS  2   a test taking longer is a slow test
#   SLOW_TEST_TOP                10  how many of the slowest tests, and of the
#                                    slowest bats files, to list
#   SLOW_BUILD_SHARE_PERCENT     25  a project or target taking a larger share
#                                    of the build's elapsed time is slow
#   SLOW_BUILD_THRESHOLD_SECONDS 30  a project or target taking longer is slow
#   SLOW_BUILD_SHARE_MIN_BUILD_SECONDS
#                                60  the share rule applies only to a build
#                                    that took at least this long; in a fast
#                                    build every project is a large share
# The names match the CI template's, so local and CI runs behave alike.

# report_slow_tests_trx <directory>
# Lists the slowest tests in every *.trx file under <directory>.
report_slow_tests_trx() {
    _slow_report_run trx "$1"
}

# report_slow_tests_junit <file>
# Lists the slowest tests in the JUnit XML report <file>.
report_slow_tests_junit() {
    _slow_report_run junit "$1"
}

# report_slow_bats_files_junit <file>
# Lists the slowest bats files in the JUnit XML report <file>, each timed as
# the sum of its own tests' times.
report_slow_bats_files_junit() {
    _slow_report_run junit-files "$1"
}

# report_slow_build <log file>
# Lists the slowest projects, targets, analyzers and source generators in the
# MSBuild file log <log file>, and warns on slow projects and targets.
report_slow_build() {
    _slow_report_run msbuild "$1"
}

_slow_report_run() {
    if ! command -v python3 > /dev/null 2>&1; then
        printf '\nWARNING: python3 is not installed, so the slow %s report is skipped\n' "$1"
        return 0
    fi
    python3 - "$@" << 'PYTHON' || printf '\nWARNING: the slow %s report failed, ignoring it\n' "$1"
import glob
import os
import re
import sys
import xml.etree.ElementTree as ElementTree

BUILD_TOP = 5
# Targets whose time is spent waiting for other projects to build (a
# solution's Build target waits for every project), so would count those
# projects a second time. Any other target that runs an MSBuild or CallTarget
# task is found in the log and treated the same way.
# Sort order: alphabetical, ascending, case-insensitive, names starting with _ last
WAITING_TARGETS = {"Build", "ResolveProjectReferences", "_GetProjectReferenceTargetFrameworkProperties"}
# Targets whose time is summed over every project and parallel node, so on
# a large solution their total always exceeds any share of the build's wall
# time. They are checked against SLOW_BUILD_THRESHOLD_SECONDS only.
SHARE_EXEMPT_TARGETS = {"CoreCompile"}
WAITING_TASK = re.compile(r'^Task "(MSBuild|CallTarget)"')
# Sort order: alphabetical, ascending, case-insensitive
SOLUTION_SUFFIXES = (".metaproj", ".sln", ".slnx")
TRX_DURATION = re.compile(r"^(?:(\d+)\.)?(\d+):(\d+):(\d+(?:\.\d+)?)$")
# A ShowTimestamp line starts with the time and, in a multi-node build, the
# node or project context the line belongs to.
LINE_PREFIX = re.compile(r"^(?:(\d+):(\d+):(\d+\.\d+))?\s*(?:(\d+(?::\d+)?)>)?")
TARGET_STARTED = re.compile(r'^Target "([^"]+)" in (?:file "[^"]*" from )?project "([^"]+)"')
TARGET_DONE = re.compile(r'^Done building target "([^"]+)" in project ')
SUMMARY_LINE = re.compile(r"^\s*(\d+) ms\s+(.+?)\s+(\d+) calls\s*$")
ELAPSED = re.compile(r"^Time Elapsed (\d+):(\d+):(\d+(?:\.\d+)?)\s*$")
TOTAL_TIME = re.compile(r"^\s*Total (analyzer|generator) execution time: ")
TABLE_ROW = re.compile(r"^\s*(<?[\d.]+)\s+<?\d+\s+(\S.*?)\s*$")


def warn(message):
    print(f"WARNING: {message}")


def setting(name, default, integer):
    raw = os.environ.get(name, "").strip()
    if not raw:
        return default
    try:
        value = int(raw) if integer else float(raw)
    except ValueError:
        value = -1
    if value < 0 or value != value:
        warn(f"{name}={raw} is not a non-negative number, using {default}")
        return default
    return value


def local_name(tag):
    return tag.rsplit("}", 1)[-1]


def read_xml(path):
    try:
        return ElementTree.parse(path).getroot()
    except (ElementTree.ParseError, OSError) as error:
        warn(f"could not read test results {os.path.basename(path)}: {error}")
        return None


def trx_duration(text):
    match = TRX_DURATION.match(text.strip())
    if not match:
        return None
    days, hours, minutes, seconds = match.groups()
    return int(days or 0) * 86400 + int(hours) * 3600 + int(minutes) * 60 + float(seconds)


def trx_results(directory):
    results = []
    pattern = os.path.join(glob.escape(directory), "**", "*.trx")
    for path in sorted(glob.glob(pattern, recursive=True)):
        root = read_xml(path)
        if root is None:
            continue
        for element in root.iter():
            if local_name(element.tag) != "UnitTestResult":
                continue
            name = element.get("testName")
            duration = trx_duration(element.get("duration", ""))
            if name and duration is not None:
                results.append((name, duration))
    return results


def junit_testcases(path):
    testcases = []
    if not os.path.isfile(path):
        return testcases
    root = read_xml(path)
    if root is None:
        return testcases
    for element in root.iter():
        if local_name(element.tag) != "testcase":
            continue
        name = element.get("name")
        try:
            duration = float(element.get("time", ""))
        except ValueError:
            continue
        if name:
            testcases.append((element.get("classname"), name, duration))
    return testcases


def junit_results(path):
    return [(f"{suite}: {name}" if suite else name, duration) for suite, name, duration in junit_testcases(path)]


def ranked_by_time(results):
    return sorted(results, key=lambda result: (-result[1], result[0]))


def report_bats_files(path):
    top = setting("SLOW_TEST_TOP", 10, True)
    files = {}
    for suite, _, duration in junit_testcases(path):
        if suite:
            add(files, suite, duration)
    print()
    if not files:
        print("Slowest bats files: no test results found")
        return
    ranked = ranked_by_time(files.items())
    shown = ranked[:top]
    print(f"Slowest bats files (top {len(shown)} of {len(ranked)}, summed test time):")
    for name, seconds in shown:
        print(f"  {seconds:9.2f}s  {name}")


def report_tests(results):
    top = setting("SLOW_TEST_TOP", 10, True)
    threshold = setting("SLOW_TEST_THRESHOLD_SECONDS", 2, False)
    print()
    if not results:
        print("Slowest tests: no test results found")
        return
    ranked = ranked_by_time(results)
    shown = ranked[:top]
    print(f"Slowest tests (top {len(shown)} of {len(ranked)}, warning above {threshold:g}s):")
    for name, seconds in shown:
        print(f"  {seconds:9.2f}s  {name}")
    for name, seconds in ranked:
        if seconds > threshold:
            warn(f"slow test {name} {seconds:.2f}s")


def project_name(path):
    return os.path.splitext(os.path.basename(path.replace("\\", "/")))[0]


def add(totals, name, seconds):
    totals[name] = totals.get(name, 0.0) + seconds


class TargetTimes:
    """Adds up each project's own target time from the ShowTimestamp lines.
    Targets in one project context run one at a time, so each target's start
    and done lines pair up on a stack per context. A line with no prefix
    belongs to the context of the last line that had one."""

    def __init__(self):
        self.projects = {}
        self.waiting = set(WAITING_TARGETS)
        self.stacks = {}
        self.context = ""

    def read(self, line):
        prefix = LINE_PREFIX.match(line)
        text = line[prefix.end():]
        if prefix.group(1):
            self.context = prefix.group(4) or ""
        stack = self.stacks.setdefault(self.context, [])
        if WAITING_TASK.match(text):
            if stack:
                self.waiting.add(stack[-1][0])
                stack[-1][3] = True
            return
        if not prefix.group(1):
            return
        hours, minutes, seconds = prefix.group(1, 2, 3)
        stamp = int(hours) * 3600 + int(minutes) * 60 + float(seconds)
        started = TARGET_STARTED.match(text)
        if started:
            stack.append([started.group(1), started.group(2), stamp, False])
            return
        done = TARGET_DONE.match(text)
        if not done or not stack or stack[-1][0] != done.group(1):
            return
        target, project, began, waited = stack.pop()
        if waited or target in WAITING_TARGETS or project.endswith(SOLUTION_SUFFIXES):
            return
        # A target running over midnight.
        add(self.projects, project_name(project), (stamp - began) % 86400)


def read_build_log(path):
    sections = {"target": {}, "analyzer": {}, "generator": {}}
    times = TargetTimes()
    elapsed = None
    in_targets = False
    table = None
    with open(path, encoding="utf-8", errors="replace") as log:
        for raw in log:
            raw = raw.rstrip("\n")
            times.read(raw)
            line = raw[LINE_PREFIX.match(raw).end():]
            stripped = line.strip()
            match = TOTAL_TIME.match(line)
            if match:
                table = match.group(1)
                continue
            if table:
                if stripped.startswith("Time (s)"):
                    continue
                row = TABLE_ROW.match(line)
                if row and ", Version=" in row.group(2):
                    seconds = 0.0 if row.group(1).startswith("<") else float(row.group(1))
                    add(sections[table], row.group(2).split(",", 1)[0], seconds)
                    continue
                if row:
                    continue
                table = None
            if stripped.endswith("Performance Summary:"):
                in_targets = stripped == "Target Performance Summary:"
                continue
            match = ELAPSED.match(stripped)
            if match:
                hours, minutes, seconds = match.groups()
                elapsed = int(hours) * 3600 + int(minutes) * 60 + float(seconds)
                in_targets = False
                continue
            if not in_targets or not stripped:
                continue
            match = SUMMARY_LINE.match(line)
            if not match:
                in_targets = False
            else:
                add(sections["target"], match.group(2), int(match.group(1)) / 1000)
    sections["project"] = times.projects
    sections["target"] = {name: seconds for name, seconds in sections["target"].items() if name not in times.waiting}
    return sections, elapsed


def share(seconds, elapsed):
    if not elapsed:
        return ""
    return f"  {seconds * 100 / elapsed:4.0f}%"


def report_build(path):
    share_limit = setting("SLOW_BUILD_SHARE_PERCENT", 25, False)
    seconds_limit = setting("SLOW_BUILD_THRESHOLD_SECONDS", 30, False)
    share_floor = setting("SLOW_BUILD_SHARE_MIN_BUILD_SECONDS", 60, False)
    print()
    if not os.path.isfile(path):
        print("Slowest build parts: no build log found")
        return
    sections, elapsed = read_build_log(path)
    if not sections["project"] and not sections["target"]:
        print("Slowest build parts: no build performance summary found")
        return
    took = f"build took {elapsed:.1f}s, " if elapsed else ""
    print(
        f"Slowest build parts ({took}warning above {share_limit:g}% of a build of {share_floor:g}s or more,"
        f" or above {seconds_limit:g}s):"
    )
    # Projects build in parallel, so in a small solution every project is a
    # large share of the elapsed time however fast the build is. Only a build
    # that is itself slow has parts worth flagging by their share.
    share_applies = bool(elapsed) and elapsed >= share_floor
    # Sort order: the order the report prints the sections in
    headings = {
        "project": "Projects (their own targets, not waiting for the projects they reference)",
        "target": "Targets (summed over every project and parallel node)",
        "analyzer": "Analyzers (summed over every project)",
        "generator": "Source generators (summed over every project)",
    }
    warnings = []
    for kind, heading in headings.items():
        ranked = sorted(sections[kind].items(), key=lambda item: (-item[1], item[0]))
        if not ranked:
            continue
        print(f"  {heading}:")
        for name, seconds in ranked[:BUILD_TOP]:
            print(f"  {seconds:9.2f}s{share(seconds, elapsed)}  {name}")
        if kind not in ("project", "target"):
            continue
        for name, seconds in ranked:
            share_checked = share_applies and not (kind == "target" and name in SHARE_EXEMPT_TARGETS)
            over_share = share_checked and seconds * 100 / elapsed > share_limit
            if over_share or seconds > seconds_limit:
                percent = f" ({seconds * 100 / elapsed:.0f}% of the build)" if elapsed else ""
                warnings.append(f"slow build part: {kind} {name} {seconds:.2f}s{percent}")
    for message in warnings:
        warn(message)


def main(mode, target):
    if mode == "trx":
        report_tests(trx_results(target))
    elif mode == "junit":
        report_tests(junit_results(target))
    elif mode == "junit-files":
        report_bats_files(target)
    elif mode == "msbuild":
        report_build(target)
    else:
        raise SystemExit(f"unknown report {mode}")


main(sys.argv[1], sys.argv[2])
PYTHON
    return 0
}
