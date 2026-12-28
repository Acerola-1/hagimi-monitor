#!/usr/bin/env python3
"""汇总独立进程的真实主面板开关、窗口面积和 footprint 分类。"""
import argparse
import importlib.util
import json
import re
import sys
from pathlib import Path

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("panel_memory", Path(__file__).with_name("panel-memory.py"))
panel_memory = importlib.util.module_from_spec(spec)
spec.loader.exec_module(panel_memory)

PHASES = ("pre", "open", "closed")
CATEGORIES = (
    "Owned physical footprint (unmapped) (graphics)",
    "IOAccelerator (graphics)",
    "CoreAnimation",
    "Malloc Small",
)
FOOTPRINT_ROW = re.compile(r"^\s*(\d+) B\s+(\d+) B\s+(\d+) B\s+(\d+)\s+(.+)$")


def snapshot(path):
    text = path.read_text()
    total = re.search(r"Footprint: (\d+) B", text)
    if total is None:
        raise ValueError(f"缺少有效 footprint 数据 {path}")
    counts = {name: {"dirty": 0, "clean": 0, "reclaimable": 0, "regions": 0} for name in CATEGORIES}
    for line in text.splitlines():
        match = FOOTPRINT_ROW.match(line)
        if match and (name := match[5].strip()) in counts:
            counts[name] = dict(zip(("dirty", "clean", "reclaimable", "regions"), map(int, match.groups()[:4])))
    return {"total_bytes": int(total[1]), "categories": counts}


def summaries(raw):
    results = []
    for path in sorted(raw.glob("*-panel-memory-1.events.tsv")):
        label = path.name.removesuffix("-panel-memory-1.events.tsv")
        stages = panel_memory.ranges(path)
        files = {phase: raw / f"{label}-{phase}.footprint.txt" for phase in PHASES}
        if not stages["complete"] or not all(path.exists() for path in files.values()):
            continue
        windows = json.loads((raw / f"{label}-open.windows.json").read_text())["windows"]
        bounds = [w["kCGWindowBounds"] for w in windows if w["kCGWindowAlpha"] > 0.95]
        if len(bounds) != 1:
            raise ValueError(f"无法确认 {label} 展开窗口的尺寸")
        opened, request = (stages["events"][key] for key in ("opened", "open_request"))
        results.append({
            "trial": label,
            "window_points": bounds[0],
            "window_visibility_confirmation_seconds": opened - request,
            "stages": stages,
            "footprint": {phase: snapshot(path) for phase, path in files.items()},
        })
    return results


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("raw", type=Path)
    print(json.dumps(summaries(parser.parse_args().raw), ensure_ascii=False, indent=2))
