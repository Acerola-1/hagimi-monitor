# 性能审计历史

按审计开始日期归档。查看历史数据时，先确认构建版本、测量场景和统计口径。以下数字只代表当时的测试环境。

## 2026-12-02 至 12-03 · 后台驻留与主面板内存

M4 MacBook Pro，macOS 27.3，内建屏 120 Hz，Direct arm64 Release。内存按进程物理占用（footprint）统计，单位为 MiB。

| 场景 | 当时的结果 | 依据 |
| --- | --- | --- |
| 后台驻留 | 等长 5 分钟对照中，平均 CPU 从 3.98% 降到 2.37%，平均内存从 63.38 降到 49.40 MiB。仅做了一次配对。 | [首轮审计](2026-12-02-performance-audit/性能审计.md) · [场景统计](2026-12-02-performance-audit/metrics.csv) |
| 首次打开和关闭面板 | 同一进程打开前为 51.6 MiB，打开峰值 140.0 MiB，关闭后末 5 秒中位数为 80.3 MiB。 | [开关阶段汇总](2026-12-02-performance-audit/panel-memory.json) |
| 历史图表绘制 | 固定窗口尺寸，Canvas 两轮展开峰值为 131.3–134.1 MiB，SwiftUI 矢量路径三轮为 72.2–75.0 MiB。 | [专项复测](2026-12-02-performance-audit/主面板内存专项复测.md) · [图形实验汇总](2026-12-02-performance-audit/graphics-summary.json) · [像素对照](2026-12-02-performance-audit/pixel-comparison.tsv) |

代码沿革从 `f4e6e10f` 开始，随后是菜单栏与 CPU 明细优化 `c388e08f`、蓝牙启动修复 `8bcf1112`、图表绘制优化 `01420370`。各项实验的对照组不同，不能将收益相加。

- [复测方法](2026-12-02-performance-audit/复测方法.md) 和 [脚本](2026-12-02-performance-audit/scripts/) 说明如何重新采集。图形实验的诊断补丁和像素对照工具也在脚本目录。
- [场景统计 JSON](2026-12-02-performance-audit/metrics.json) 保留采样时长和排除区间。[Instruments 汇总](2026-12-02-performance-audit/instruments.json) 和 [逐核动画因果边](2026-12-02-performance-audit/core-ring-causes.json) 用于追溯热点。

## 后续归档约定

1. 每次审计新建 `reports/YYYY-MM-DD-<topic>/`，在本页顶部补充日期、主题、关键结果和报告链接。新一轮复测保留独立记录，避免覆盖旧结论。
2. Markdown 报告写明基线与候选版本、设备与系统、构建配置、场景、采样时长、轮次、单位和局限。区分后台与前台、平均值与峰值、footprint 与 RSS。
3. 只收录报告、必要的汇总表（CSV、TSV 或 JSON）和 `scripts/` 下的复测脚本及必要夹具。脚本注明依赖与运行方法，默认输出到本地 `tmp/` 下的独立目录。
4. 原始采样、Instruments 录制与导出、截图、日志、构建产物都留在 `tmp/`。归档前核对汇总和链接，移除本机路径、账号等敏感信息。清理原始数据后，如需重新分段或检查单帧细节，须重新采集。
