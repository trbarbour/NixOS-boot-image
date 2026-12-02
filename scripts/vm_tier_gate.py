#!/usr/bin/env python3
"""Decide whether the VM tiers run (task queue item 18; design
plans/2026-12-02T122632Z-ci-tiers-2-3-design.md, D5).

Pull requests and manual runs always run.  The weekly run (``schedule``)
skips a commit that already passed a weekly run: every input is pinned in
git (``flake.lock``), so an unchanged commit is an unchanged configuration
(user, 2026-12-02: "the weekly run should avoid retesting the same
configuration").  Writes ``run=true`` or ``run=false`` to ``$GITHUB_OUTPUT``.

    scripts/vm_tier_gate.py --event schedule --sha SHA --repository OWNER/REPO \\
        --workflow vm.yml --branch main
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import urllib.request
from typing import Any, Dict, List, Mapping, Optional, Sequence

WEEKLY = "schedule"


def should_run(event: str, sha: str, runs: Sequence[Mapping[str, Any]]) -> bool:
    """False only for a weekly run of a commit a weekly run already passed."""

    if event != WEEKLY:
        return True
    return not any(
        run.get("event") == WEEKLY and run.get("head_sha") == sha and run.get("conclusion") == "success"
        for run in runs
    )


def fetch_runs(repository: str, workflow: str, branch: str, token: Optional[str]) -> List[Dict[str, Any]]:
    """The workflow's completed weekly runs on ``branch``, newest first."""

    url = (
        f"https://api.github.com/repos/{repository}/actions/workflows/{workflow}/runs"
        f"?branch={branch}&event={WEEKLY}&status=completed&per_page=20"
    )
    request = urllib.request.Request(url, headers={"Accept": "application/vnd.github+json"})
    if token:
        request.add_header("Authorization", f"Bearer {token}")
    with urllib.request.urlopen(request, timeout=60) as response:
        body = json.load(response)
    runs = body.get("workflow_runs")
    if not isinstance(runs, list):
        raise ValueError(f"unexpected response from {url}: {str(body)[:200]}")
    return [run for run in runs if isinstance(run, dict)]


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--event", required=True)
    parser.add_argument("--sha", required=True)
    parser.add_argument("--repository", required=True)
    parser.add_argument("--workflow", required=True)
    parser.add_argument("--branch", required=True)
    args = parser.parse_args(argv)
    runs = (
        fetch_runs(args.repository, args.workflow, args.branch, os.environ.get("GITHUB_TOKEN"))
        if args.event == WEEKLY
        else []
    )
    run = should_run(args.event, args.sha, runs)
    reason = "a weekly run already passed this commit" if not run else "to be tested"
    print(f"{args.event} {args.sha[:12]}: {'run' if run else 'skip'} ({reason})")
    output = os.environ.get("GITHUB_OUTPUT")
    if output:
        with open(output, "a", encoding="utf-8") as handle:
            handle.write(f"run={'true' if run else 'false'}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
