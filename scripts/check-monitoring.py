#!/usr/bin/env python3
"""Fails when an alert rule or dashboard panel queries a metric the API does not export.

Exported names come from the `# TYPE` lines in backend/internal/platform/metrics/metrics.go (histograms add
_bucket/_sum/_count); `up` is Prometheus' own. Run from the repository root: python3 scripts/check-monitoring.py
"""
import json
import pathlib
import re
import sys

import yaml

root = pathlib.Path(__file__).resolve().parent.parent
src = (root / "backend/internal/platform/metrics/metrics.go").read_text()
known = {"up"}
for name, kind in re.findall(r"# TYPE ([a-z_]+) (counter|gauge|histogram)", src):
    known.add(name)
    if kind == "histogram":
        known |= {name + "_bucket", name + "_sum", name + "_count"}

# words that look like identifiers in PromQL but are functions, keywords or label names
promql = {"sum", "by", "without", "rate", "increase", "histogram_quantile", "and", "or", "unless", "topk", "min", "max",
          "clamp_min", "changes", "time", "le", "job", "status", "route", "method", "result", "provider", "instance", "offset"}


def metrics_in(expr):
    expr = re.sub(r'"[^"]*"', '""', expr)          # drop label values
    expr = re.sub(r"\[[^\]]*\]", "", expr)          # drop range selectors
    expr = re.sub(r"\b\d+(\.\d+)?(e-?\d+)?\b", "0", expr)  # drop numbers such as 1e-9
    return {w for w in re.findall(r"[a-zA-Z_:][a-zA-Z0-9_:]*", expr) if w not in promql}


exprs = []
for f in sorted((root / "monitoring/prometheus/rules").glob("*.rules.yml")):
    for g in yaml.safe_load(f.read_text())["groups"]:
        for r in g["rules"]:
            exprs.append((f"{f.name}:{r.get('alert') or r.get('record')}", r["expr"]))
for f in sorted((root / "monitoring/grafana/dashboards").glob("*.json")):
    d = json.loads(f.read_text())
    for p in d["panels"]:
        for t in p.get("targets", []):
            exprs.append((f"{f.name}:{p['title']}", t["expr"]))

bad = [(where, m) for where, e in exprs for m in metrics_in(e) if m not in known]
for where, m in bad:
    print(f"unknown metric {m!r} in {where}", file=sys.stderr)
if not exprs:
    sys.exit("no expressions found")
print(f"{len(exprs)} expressions checked against {len(known)} exported series names")
sys.exit(1 if bad else 0)
