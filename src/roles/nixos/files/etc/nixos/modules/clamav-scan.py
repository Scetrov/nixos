#!/usr/bin/env python3
"""Preserve clamdscan output while summarizing detections and coverage problems."""
import re
import subprocess
import sys


FOUND = re.compile(r": ([^:\r\n]+) FOUND$")
PROBLEM = re.compile(r"(?:\b(?:WARNING|ERROR)\b|cli_realpath:)", re.IGNORECASE)


def main():
    detections = limits = problems = 0
    try:
        process = subprocess.Popen(
            sys.argv[1:], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, errors="replace", bufsize=1,
        )
    except OSError as error:
        print(f"ClamAV scan error: {error}", flush=True)
        return 2
    for line in process.stdout:
        print(line, end="", flush=True)
        match = FOUND.search(line.rstrip("\r\n"))
        if match:
            if match.group(1).startswith("Heuristics.Limits.Exceeded."):
                limits += 1
            else:
                detections += 1
        elif PROBLEM.search(line):
            problems += 1
    status = process.wait()
    print(
        f"ClamAV actionable summary: signature findings={detections}; "
        f"scan-limit findings={limits}; warning/error lines={problems}; "
        f"clamdscan exit={status}", flush=True,
    )
    # A zero exit code does not establish complete coverage when warnings occur.
    if status == 0 and (limits or detections or problems):
        return 2
    return status if 0 <= status <= 255 else 2


if __name__ == "__main__":
    sys.exit(main())
