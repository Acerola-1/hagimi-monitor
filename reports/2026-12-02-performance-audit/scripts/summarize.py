#!/usr/bin/env python3
"""汇总原始 JSONL、WindowServer top 和导出的 Instruments 表。"""
import argparse
import csv
import json
import math
import re
import statistics
import sys
from datetime import datetime
from pathlib import Path

MIB = 1024 * 1024


def describe(values):
    if not values:
        return {}
    ordered = sorted(values)
    return {
        "n": len(values),
        "mean": statistics.fmean(values),
        "p95": ordered[math.ceil(len(ordered) * .95) - 1],
        "max": ordered[-1],
        "min": ordered[0],
    }


def tracing_overlaps(path):
    if "background-30m" not in path.name:
        return []
    prefix = path.name.split("-background-30m")[0]
    intervals = []
    for start in path.parent.glob(f"{prefix}-residency-*.overlap-start"):
        end = start.with_suffix(".overlap-end")
        if end.is_file():
            intervals.append((start.stem, float(start.read_text()), float(end.read_text())))
    return sorted(intervals, key=lambda interval: interval[1])


def windowserver_samples(path, is_clean, clean_only):
    if not path.exists():
        return []
    previous = None
    date = None
    cpu = []
    for line in path.read_text().splitlines():
        if re.fullmatch(r"\d{4}/\d\d/\d\d \d\d:\d\d:\d\d", line):
            date = datetime.strptime(line, "%Y/%m/%d %H:%M:%S").astimezone().timestamp()
            continue
        data = re.match(r"^\d+\s+(\d+(?:\.\d+)?)\s+", line)
        if data is None:
            continue
        if previous is not None and (not clean_only or is_clean(previous - 1, date + 1)):
            cpu.append(float(data[1]))
        previous = date
    return cpu


def scene(path, clean_only=False):
    rows = [json.loads(line) for line in path.read_text().splitlines()]
    overlaps = tracing_overlaps(path)

    def is_clean(start, end):
        return all(end < a or start > b for _, a, b in overlaps)

    def include_sample(row):
        return not clean_only or is_clean(row["epoch"], row["epoch"])

    gpu = [
        float(row["gpu"][0]["Device Utilization %"])
        for row in rows
        if include_sample(row) and len(row["gpu"]) == 1 and "Device Utilization %" in row["gpu"][0]
    ]
    ws_path = path.with_name(path.name.replace(".metrics.jsonl", ".windowserver.txt"))
    ws = windowserver_samples(ws_path, is_clean, clean_only)
    cpu_factor = rows[0]["timebase"][0] / rows[0]["timebase"][1] * 1e-9
    fields = {"cpu_counter": ("app_cpu_pct", cpu_factor * 100),
              "idle_wakeups": ("package_idle_wakeups_per_s", 1),
              "interrupt_wakeups": ("interrupt_wakeups_per_s", 1),
              "disk_read_bytes": ("disk_read_bytes_per_s", 1),
              "disk_write_bytes": ("disk_write_bytes_per_s", 1),
              "cpu_energy_counter_nj": ("cpu_energy_counter_mw", 1e-6)}
    rates = {label: [] for label, _ in fields.values()}
    system = []
    for a, b in zip(rows, rows[1:]):
        if clean_only and not is_clean(a["epoch"], b["epoch"]):
            continue
        delta = b["uptime"] - a["uptime"]
        if delta <= 0:
            continue
        ticks = [j - i for i, j in zip(a["cpu_ticks"], b["cpu_ticks"])]
        if a["host_cpu_status"] == b["host_cpu_status"] == 0 and min(ticks) >= 0 and sum(ticks) > 0:
            system.append((1 - ticks[2] / sum(ticks)) * 100)
        first, second = a.get("app", {}), b.get("app", {})
        if first.get("status") != 0 or second.get("status") != 0:
            continue
        if first["process_start"] != second["process_start"]:
            continue
        for key, (label, scale) in fields.items():
            diff = second[key] - first[key]
            if diff >= 0:
                rates[label].append(diff * scale / delta)

    footprints = [row["app"]["footprint_bytes"] / MIB for row in rows
                  if include_sample(row) and row.get("app", {}).get("status") == 0]
    result = {"file": path.name, "elapsed_s": rows[-1]["uptime"] - rows[0]["uptime"],
              "start_epoch": rows[0]["epoch"], "displays": rows[0]["displays"],
              "asleep_samples": sum(row["display_asleep"] for row in rows),
              "recording_overlaps": overlaps,
              "recording_intervals_excluded": clean_only,
              "failed_app_samples": sum(row["app"]["status"] != 0 for row in rows if "app" in row),
              "metrics": {**{key: describe(vals) for key, vals in rates.items()},
                          "app_footprint_mib": describe(footprints), "host_cpu_pct": describe(system),
                          "gpu_agx_pct": describe(gpu), "windowserver_cpu_pct": describe(ws)}}
    if footprints:
        result["footprint_endpoints_mib"] = [footprints[0], footprints[-1]]
        if result["elapsed_s"] >= 1800:
            # 两个等长观察窗的时段均值用于比较常驻开头和结尾，避免单点误判。
            points = [(row["uptime"] - rows[0]["uptime"], row["app"]["footprint_bytes"] / MIB)
                      for row in rows if include_sample(row) and row.get("app", {}).get("status") == 0]
            result["footprint_first_last_5min_mib"] = [
                statistics.fmean(value for time, value in points if time < 300),
                statistics.fmean(value for time, value in points if time > result["elapsed_s"] - 300),
            ]
            result["footprint_slope_mib_per_hour"] = statistics.linear_regression(
                [time for time, _ in points], [value for _, value in points]
            ).slope * 3600
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("raw", type=Path)
    parser.add_argument("--csv", type=Path)
    parser.add_argument("--exclude-tracing", action="store_true")
    args = parser.parse_args()
    results = [scene(path, args.exclude_tracing) for path in sorted(args.raw.glob("*.metrics.jsonl"))
               if path.stat().st_size]
    if args.csv:
        with args.csv.open("w", newline="", encoding="utf-8") as stream:
            writer = csv.writer(stream, lineterminator="\n")
            writer.writerow(["scene", "seconds", "metric", "samples", "mean", "p95", "max", "min"])
            for row in results:
                for metric, stats in row["metrics"].items():
                    if stats:
                        writer.writerow([row["file"], row["elapsed_s"], metric, stats["n"], stats["mean"],
                                         stats["p95"], stats["max"], stats["min"]])
    json.dump(results, sys.stdout, indent=2, ensure_ascii=False)
    print()


if __name__ == "__main__":
    main()
