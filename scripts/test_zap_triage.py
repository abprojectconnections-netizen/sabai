#!/usr/bin/env python3
"""Self-test for zap-triage.py (run in the dast workflow before the scan): python3 scripts/test_zap_triage.py"""
import json, os, pathlib, subprocess, sys, tempfile

SCRIPT = pathlib.Path(__file__).with_name("zap-triage.py")


def run(report, acc="accepted: []"):
    d = tempfile.mkdtemp()
    r, a = os.path.join(d, "r.json"), os.path.join(d, "a.yml")
    pathlib.Path(r).write_text(json.dumps(report))
    pathlib.Path(a).write_text(acc)
    return subprocess.run([sys.executable, str(SCRIPT), r, a], capture_output=True, text=True).returncode


def site(*alerts):
    return {"site": [{"alerts": list(alerts)}]}


def al(risk, pid="10021", uri="http://localhost:8082/api/v1/x"):
    return {"riskcode": risk, "pluginid": pid, "name": "n", "instances": [{"uri": uri}]}


cases = [
    ("low only passes", run(site(al("1"))), 0),
    ("medium fails", run(site(al("2"))), 1),
    ("high fails", run(site(al("3"))), 1),
    ("accepted medium passes", run(site(al("2")), "accepted:\n- {plugin_id: '10021', reason: r, expires: 2099-01-01}"), 0),
    ("acceptance scoped to another URL still fails", run(site(al("2")), "accepted:\n- {plugin_id: '10021', url_contains: /other, reason: r, expires: 2099-01-01}"), 1),
    ("expired acceptance fails", run(site(al("1")), "accepted:\n- {plugin_id: '10021', reason: r, expires: 2020-01-01}"), 1),
    ("acceptance without reason fails", run(site(al("1")), "accepted:\n- {plugin_id: '10021', expires: 2099-01-01}"), 1),
    ("empty report fails", run({"site": []}), 1),
]
bad = [(name, got, want) for name, got, want in cases if got != want]
for name, got, want in bad:
    print(f"FAIL {name}: exit {got}, want {want}")
print(f"{len(cases) - len(bad)}/{len(cases)} triage cases pass")
sys.exit(1 if bad else 0)
