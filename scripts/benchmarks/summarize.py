#!/usr/bin/env python3
"""Summarize samples without discarding outliers."""
import json
import re
import statistics
import sys
from collections import defaultdict
from math import ceil
from pathlib import Path


def row(metric, values, unit):
    ordered = sorted(values)
    return {
        "metric": metric,
        "unit": unit,
        "n": len(values),
        "p50": statistics.median(ordered),
        "p95": ordered[ceil(len(ordered) * 0.95) - 1],
        "samples": values,
    }


def wall(log):
    return float(re.search(r"^real (\S+)", log.read_text(), re.M)[1])


def results(folder):
    metrics = []
    metrics.append(row("xcode.clean-build-for-testing", [wall(folder / "clean-build.log")], "s"))
    metrics.append(row("xcode.no-change-build-for-testing", [
        wall(path) for path in sorted(folder.glob("incremental-*.log"))
    ], "s"))
    operations = defaultdict(list)
    pattern = r"^BENCHMARK (\S+) (\d+) (\d+)$"
    workload = (folder / "workloads.log").read_text()
    for name, elapsed, cpu in re.findall(pattern, workload, re.M):
        operations[f"{name}.wall"].append(int(elapsed) / 1_000_000)
        operations[f"{name}.thread-cpu"].append(int(cpu) / 1_000_000)
    for name, elapsed in re.findall(r"^BENCHMARK_WALL (\S+) (\d+)$", workload, re.M):
        operations[f"{name}.wall"].append(int(elapsed) / 1_000_000)
    metrics.extend(row(name, values, "ms") for name, values in sorted(operations.items()))
    for test in json.loads((folder / "metrics.json").read_text()):
        for run in test["testRuns"]:
            for value in run["metrics"]:
                metrics.append(row(value["displayName"], value["measurements"], value["unitOfMeasurement"]))
    footprints = [[int(value) / 1_048_576 for value in line.split()]
                  for line in (folder / "footprint.samples").read_text().splitlines()]
    if footprints:
        metrics.append(row("sim.startup-idle-footprint", [item[0] for item in footprints], "MiB"))
        peak = [item[1] for item in footprints if item[1] != 0]
        if peak:
            metrics.append(row("sim.startup-peak-footprint", peak, "MiB"))
    routes = re.findall(r"^BENCHMARK_ROUTE (.+)$", workload, re.M)
    return {"metrics": metrics, "route": routes}


root = Path(sys.argv[1])
report = {variant: results(root / variant) for variant in ("baseline", "native")}
(root / "summary.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
print(json.dumps(report, ensure_ascii=False, indent=2))
