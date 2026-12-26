#!/usr/bin/env python3
"""导出已完成的 Instruments 记录。根据本机 TOC 选择实际存在的表。"""
import argparse
import re
import subprocess
from pathlib import Path
from xml.etree import ElementTree as ET

SCHEMAS = re.compile(
    r"^swiftui-update-groups$|hitches$|hitches-(gpu|renders|updates|frame-lifetimes)$|potential-hangs|"
    r"^time-sample$|^(Process|System|Thread)CPUUsage$|activity-monitor-process|"
    r"^thread-state$|^syscall$|^context-switch$|^DiskIoRoutines$|^FsSyscall$|"
    r"app-launch|life-cycle|core-animation.*commit|^metal-gpu-intervals$|gpu.*(stats|util|event|submiss)|"
    r"metal.*(interval|event|queue)|^display.*(timing|vsync)|network-(connection|transfer)|"
    r"allocations|^leak|vm-tracker|swift-(task|actor|executor)"
)
TRACK_DETAILS = (
    ("Time Profiler", "--calltree", "Profile", "profile", "--include-source-info"),
    ("SwiftUI", "--summary", "Summary: All Updates", "swiftui-all"),
    ("SwiftUI", "--summary", "Summary: Long Updates", "swiftui-long"),
    ("SwiftUI/View Body Updates", "--summary", "Summary: View Body Updates", "swiftui-body"),
    ("SwiftUI/View Body Updates", "--summary", "Summary: Long View Body Updates", "swiftui-long-body"),
    ("SwiftUI/Representable Updates", "--summary", "Summary: View Body Updates", "swiftui-platform"),
    ("SwiftUI/Other Updates", "--summary", "Summary: View Body Updates", "swiftui-other"),
    ("SwiftUI", "--list", "Update Groups", "swiftui-groups"),
    ("SwiftUI", "--calltree", "Change Call Trees", "swiftui-change-stacks", "--include-source-info"),
    ("Hitches", "--summary", "Summary: Hitches", "hitch-summary"),
    ("Hangs", "--list", "Hangs", "hangs"),
    ("Thread Activity", "--summary", "Thread by State", "thread-by-state"),
    ("System Call Trace", "--summary", "By System Call", "by-syscall"),
    ("Disk Usage", "--summary", "Disk I/O Statistics", "disk"),
    ("Activity Monitor", "--list", "Process History", "process-history"),
    ("GPU", "--summary", "GPU Channel Activity Summary", "gpu-summary"),
    ("App Launch", "--summary", "Summary: App Launch", "launch"),
)


def run(args, out):
    if out.exists() and out.stat().st_size:
        return
    with out.open("w") as stream:
        subprocess.run(["xcrun", "xctrace", *map(str, args)], stdout=stream, stderr=subprocess.STDOUT)


def export(trace, tables, extra_details, only_tables):
    stem = trace.with_suffix("")
    toc = stem.with_suffix(".toc.xml")
    tracks = stem.with_suffix(".tracks.txt")
    if not toc.exists():
        run(["export", "--input", trace, "--toc", "--output", toc], stem.with_suffix(".export.log"))
    run(["toc", trace], tracks)
    if not toc.exists():
        return
    names = {table.get("schema", "") for table in ET.parse(toc).findall(".//data/table")}
    for name in sorted(names):
        if name not in tables and (only_tables or not SCHEMAS.search(name)):
            continue
        out = stem.with_suffix(f".{name}.xml")
        xpath = f"/trace-toc/run[@number='1']/data/table[@schema='{name}']"
        run(["export", "--input", trace, "--xpath", xpath, "--output", out],
            stem.with_suffix(f".{name}.export.log"))
    available = tracks.read_text()
    for track, kind, detail, tag, *options in TRACK_DETAILS:
        if only_tables or ("SwiftUI" in track and not extra_details):
            continue
        if track.split("/")[0] in available and detail in available:
            run(["show", trace, "--track", track, kind, detail, *options], stem.with_suffix(f".{tag}.txt"))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("traces", nargs="+", type=Path)
    parser.add_argument("--table", action="append", default=[])
    parser.add_argument("--only-tables", action="store_true", help="仅导出显式选择的结构化表")
    parser.add_argument("--swiftui-details", action="store_true", help="另外渲染 SwiftUI 聚合明细")
    options = parser.parse_args()
    for path in options.traces:
        export(path, set(options.table), options.swiftui_details, options.only_tables)
