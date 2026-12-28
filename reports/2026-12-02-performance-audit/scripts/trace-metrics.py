#!/usr/bin/env python3
"""从 Instruments XML 的实际事件和引用字段计算审计指标。"""
import argparse
import collections
import gzip
import json
import re
from pathlib import Path
from xml.etree import ElementTree as ET

TRACKED_PROCESSES = ("HagimiMonitorDirect", "WindowServer", "HUDWorkload")


def nodes(path, names=None):
    source = gzip.open(path, "rb") if path.suffix == ".gz" else path.open("rb")
    with source:
        parents = []
        by_id = {}
        columns = []
        for event, elem in ET.iterparse(source, events=("start", "end")):
            if event == "start":
                parents.append(elem)
                if elem.tag == "node":
                    by_id.clear()
                    columns = []
                continue
            parents.pop()
            if elem.tag == "schema":
                columns = [(index, name) for index, column in enumerate(elem.findall("col"))
                           if (name := column.findtext("mnemonic")) and (names is None or name in names)]
            if elem.tag == "row":
                row = {}
                for index, name in columns:
                    if index >= len(elem):
                        continue
                    cell = elem[index]
                    if cell.tag == "sentinel":
                        continue
                    if ref := cell.get("ref"):
                        if ref in by_id:
                            row[name] = by_id[ref]
                        continue
                    row[name] = (cell.text, cell.get("fmt"))
                    if identifier := cell.get("id"):
                        by_id[identifier] = row[name]
                    # 进程列内部的 PID 也可能被同一行的 PID 列引用。
                    for child in cell:
                        if child.tag == "pid" and (identifier := child.get("id")):
                            by_id[identifier] = (child.text, child.get("fmt"))
                yield row
                parents[-1].remove(elem)
                elem.clear()


def value(row, *names):
    for name in names:
        if name in row:
            raw, formatted = row[name]
            return (raw or formatted or "").strip()
    return ""


def shown(row, *names):
    for name in names:
        if name in row:
            raw, formatted = row[name]
            return (formatted or raw or "").strip()
    return ""


def number(row, *names):
    val = value(row, *names)
    return int(val) if val and re.fullmatch(r"-?\d+", val) else 0


def overlap_free_length(intervals):
    total = 0
    end = 0
    for start, stop in sorted(intervals):
        if stop > end:
            total += stop - max(start, end)
            end = stop
    return total


def swift_updates(path):
    groups = {}
    fields = {"category", "update-type", "module", "view-name", "description", "severity", "duration"}
    for row in nodes(path, fields):
        category = shown(row, "category", "update-type")
        event_type = shown(row, "update-type")
        module = shown(row, "module")
        view = shown(row, "view-name")
        if not view or view.startswith("[unknown view"):
            view = shown(row, "description") or view
        severity = shown(row, "severity")
        key = (category, event_type, module, view, severity)
        totals = groups.setdefault(key, [0, 0, 0])
        elapsed = number(row, "duration")
        totals[0] += 1
        totals[1] += elapsed
        totals[2] = max(totals[2], elapsed)
    return [{"category": k[0], "type": k[1], "module": k[2], "view": k[3],
             "severity": k[4], "events": v[0], "sum_ms": v[1] / 1e6,
             "max_ms": v[2] / 1e6}
            for k, v in sorted(groups.items(), key=lambda pair: pair[1][1], reverse=True)]


def swift_causes(path):
    causes = collections.Counter(
        (shown(row, "source-node"), shown(row, "destination-node"), shown(row, "label"))
        for row in nodes(path, {"source-node", "destination-node", "label"})
    )
    return [{"source": k[0], "destination": k[1], "label": k[2], "events": n}
            for k, n in causes.most_common(100)]


def gpu_use(path):
    by_process = collections.defaultdict(list)
    for row in nodes(path, {"state", "event-depth", "start", "duration", "process"}):
        if shown(row, "state") != "Active" or number(row, "event-depth") != 0:
            continue
        start = number(row, "start")
        duration = number(row, "duration")
        if duration <= 0:
            continue
        name = shown(row, "process")
        process = next((p for p in TRACKED_PROCESSES if p in name), "")
        by_process[process or ("other" if name else "unattributed")].append((start, start + duration))
        by_process["all"].append((start, start + duration))
    return {key: {"events": len(val), "active_union_ms": overlap_free_length(val) / 1e6}
            for key, val in sorted(by_process.items())}


def activity(path):
    # 归档按进程保留 CPU 概况，跳过首条无读数的记录。
    usage = collections.defaultdict(list)
    for row in nodes(path, {"process", "cpu-percent"}):
        process = next((p for p in TRACKED_PROCESSES if p in shown(row, "process")), None)
        cpu = shown(row, "cpu-percent").rstrip("%")
        if process and re.fullmatch(r"[0-9]+(?:[.][0-9]+)?", cpu):
            usage[process].append(float(cpu))
    return {name: {"samples": len(data), "mean_cpu_pct": sum(data) / len(data),
                   "max_cpu_pct": max(data)} for name, data in usage.items()}


def thread_states(path):
    durations = collections.defaultdict(lambda: [0, 0, 0])
    for row in nodes(path, {"thread", "state", "duration"}):
        thread = shown(row, "thread")
        state = shown(row, "state")
        data = durations[(thread, state)]
        elapsed = number(row, "duration")
        data[0] += 1
        data[1] += elapsed
        data[2] = max(data[2], elapsed)
    return [{"thread": key[0], "state": key[1], "events": vals[0],
             "sum_ms": vals[1] / 1e6, "max_ms": vals[2] / 1e6}
            for key, vals in sorted(durations.items(), key=lambda item: item[1][1], reverse=True)]


def hitches(path):
    # 按 Instruments 显示时长分组，不保留单帧时间戳和进程标识。
    return dict(collections.Counter(shown(row, "duration", "hitch-duration") or "unknown"
                                    for row in nodes(path)))


functions = {
    "swiftui-updates": swift_updates, "swiftui-causes": swift_causes,
    "metal-gpu-intervals": gpu_use, "activity-monitor-process-live": activity,
    "thread-state": thread_states, "hitches": hitches,
}

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("raw", type=Path)
    args = parser.parse_args()
    results = {}
    for schema, function in functions.items():
        paths = {*args.raw.glob(f"*.{schema}.xml"), *args.raw.glob(f"*.{schema}.xml.gz")}
        for path in sorted(paths):
            if path.stat().st_size:
                label = path.name.removesuffix(".gz").removesuffix(f".{schema}.xml")
                if label + ":" + schema not in results:
                    results[label + ":" + schema] = function(path)
    print(json.dumps(results, indent=2, ensure_ascii=False))
