#!/usr/bin/env python3
"""按真实 AX/窗口确认时间汇总主面板展开时的 footprint 与 RSS。"""
import argparse
import json
import statistics
from pathlib import Path

MIB = 1024 * 1024


def summary(rows):
    result = {}
    for name, key in (("footprint", "footprint_bytes"), ("rss", "resident_bytes")):
        values = [row["app"][key] / MIB for row in rows if row.get("app", {}).get("status") == 0]
        if values:
            result[name] = {"median_mib": statistics.median(values), "max_mib": max(values),
                            "last_mib": values[-1], "n": len(values)}
    return result


def ranges(path):
    stem = path.name.removesuffix(".events.tsv")
    times = {}
    for line in path.read_text().splitlines():
        key, seconds = line.split("\t")
        times[key] = float(seconds)
    if not {"open_request", "opened", "close_request", "closed"} <= set(times):
        return {"scene": stem, "events": times, "complete": False}
    rows = [json.loads(line) for line in path.with_name(stem + ".metrics.jsonl").read_text().splitlines()]
    sections = {
        "closed_baseline": (rows[0]["epoch"], times["open_request"]),
        "opening_0_to_1s_after_visible": (times["open_request"], times["opened"] + 1),
        "open_total": (times["open_request"], times["close_request"]),
        "open_steady": (times["opened"] + 3, times["close_request"]),
        "reclosed_tail_5s": (max(times["closed"], rows[-1]["epoch"] - 5), rows[-1]["epoch"] + .001),
    }
    return {"scene": stem, "complete": True, "events": times, "seconds": rows[-1]["uptime"] - rows[0]["uptime"],
            "sections": {name: summary([r for r in rows if start <= r["epoch"] < end])
                         for name, (start, end) in sections.items()}}


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("raw", type=Path)
    options = parser.parse_args()
    print(json.dumps([ranges(path) for path in sorted(options.raw.glob("*panel-memory-*.events.tsv"))],
                     ensure_ascii=False, indent=2))
