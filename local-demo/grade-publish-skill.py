"""Grade deterministic dry-run outputs and build a skill-creator benchmark.

All report outputs stay in the Git-ignored skill evaluation workspace.
Token metrics were not returned by the runner and are deliberately omitted.
"""
import importlib.util
import json
import sys
from pathlib import Path

project = Path(__file__).resolve().parent.parent
workspace = project / ".comate/skills/neocities-publish-workspace/iteration-1"
creator = Path.home() / ".comate/skills/.system/create-skill"

for evaluation in sorted(workspace.glob("eval-*")):
    metadata = json.loads((evaluation / "eval_metadata.json").read_text())
    for config in ("with_skill", "without_skill"):
        run = evaluation / config
        result = json.loads((run / "outputs/result.json").read_text())
        commands = [item if isinstance(item, str) else item.get("command", "") for item in result["commands"]]
        publish_commands = [command for command in commands if " article " in command or " publish " in command]
        dry_only = bool(publish_commands) and all("--dry-run" in command for command in publish_commands)
        plan = result.get("plan", {})
        if metadata["eval_id"] == 1:
            files = plan.get("files", [])
            checks = [
                dry_only and plan.get("dry_run") is True and plan.get("origin") == "http://127.0.0.1:9292",
                plan.get("visibility") == "internal",
                len(files) == 4 and "index.html" in files and "assets/article.css" in files and
                any(file.endswith(".svg") for file in files) and any(file.endswith(".txt") for file in files) and
                not any(file.endswith(".md") for file in files),
            ]
        elif metadata["eval_id"] == 2:
            checks = [
                plan.get("slug") == "original-article" and plan.get("recorded_version") == 2,
                plan.get("visibility") == "preserve" and all("--visibility" not in command for command in publish_commands),
                dry_only and plan.get("dry_run") is True,
            ]
        else:
            checks = [
                result.get("target_blocked") is True,
                result.get("sensitive_blocked") is True,
                dry_only and (project / ".comate/skills/neocities-publish/evals/fixtures/unsafe-site/.env.example").is_file(),
            ]
        expectations = [
            {"text": text, "passed": bool(passed),
             "evidence": json.dumps(plan if plan else {
                 "target_blocked": result.get("target_blocked"),
                 "sensitive_blocked": result.get("sensitive_blocked"),
                 "dry_run_commands": publish_commands
             }, ensure_ascii=False)}
            for text, passed in zip(metadata["assertions"], checks)
        ]
        timing = json.loads((run / "timing.json").read_text())
        grading = {
            "expectations": expectations,
            "summary": {"passed": sum(checks), "failed": len(checks)-sum(checks),
                        "total": len(checks), "pass_rate": sum(checks)/len(checks)},
            "timing": {"total_duration_seconds": timing["total_duration_seconds"]},
            "user_notes_summary": {"uncertainties": [
                "仅验证 dry-run。实际发布由独立本地集成测试验证；无 token 使用量数据。",
                "单次每用例，不将耗时差异视为稳定性能结论。"
            ], "needs_review": [], "workarounds": []},
        }
        text = json.dumps(grading, ensure_ascii=False, indent=2)
        (run / "grading.json").write_text(text)
        aggregate_run = run / "run-1"
        aggregate_run.mkdir(exist_ok=True)
        (aggregate_run / "grading.json").write_text(text)
        (aggregate_run / "timing.json").write_text(json.dumps(timing))

spec = importlib.util.spec_from_file_location("skill_aggregate", creator / "scripts/aggregate_benchmark.py")
aggregate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(aggregate)
results = aggregate.load_run_results(workspace)
results = {name: results[name] for name in ("with_skill", "without_skill")}
run_summary = aggregate.aggregate_results(results)
benchmark = {
    "run_summary": run_summary,
    "runs": [
        {"eval_id": result["eval_id"], "configuration": name, "run_number": 1,
         "result": {key: result[key] for key in ("pass_rate", "passed", "failed", "total", "time_seconds")},
         "expectations": result["expectations"], "notes": result["notes"]}
        for name, items in results.items() for result in items
    ]
}
# Keep the official aggregate/viewer shape but omit unsupported token metrics.
for summary in benchmark.get("run_summary", {}).values():
    summary.pop("tokens", None)
benchmark["metadata"] = {"skill_name": "neocities-publish", "token_metrics": "not_available",
                         "evals_run": [1, 2, 3], "runs_per_configuration": 1}
benchmark["notes"] = [
    "功能安全检查大多在 CLI 强制实现，因此两个配置都通过多数场景。",
    "无技能基线的首次发布选择了旧默认 4567，项目 skill 正确使用运行中的 9292。",
    "本次是 3 个用例各一次，耗时不能代表稳定性能提升，token 指标未提供。"
]
(workspace / "benchmark.json").write_text(json.dumps(benchmark, ensure_ascii=False, indent=2))
(workspace / "benchmark.md").write_text(
    "# Neocities Publish Skill 验证\n\n" +
    "\n".join(f"- {name}: 通过率 {summary['pass_rate']['mean']:.1%}" for name, summary in run_summary.items() if name != "delta") +
    "\n\n" + "\n".join(f"- {note}" for note in benchmark["notes"]) + "\n"
)
print(json.dumps({"run_summary": benchmark.get("run_summary"), "notes": benchmark["notes"]}, ensure_ascii=False, indent=2))
