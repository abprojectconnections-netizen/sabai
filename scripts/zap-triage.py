#!/usr/bin/env python3
"""Decides the DAST result from a ZAP JSON report (zap-api-scan.py -J).

Fails on any Medium or High alert that is not accepted in security/zap/accepted.yml, and on accepted entries that
have expired. Low/Informational alerts are listed but do not fail. Usage: zap-triage.py REPORT.json [accepted.yml]
"""
import datetime
import json
import pathlib
import sys

import yaml

RISK = {"0": "Informational", "1": "Low", "2": "Medium", "3": "High"}


def main(report_path, accepted_path):
    report = json.loads(pathlib.Path(report_path).read_text())
    accepted = (yaml.safe_load(pathlib.Path(accepted_path).read_text()) or {}).get("accepted") or []
    today = datetime.date.today()
    failed = False

    for a in accepted:
        for key in ("plugin_id", "reason", "expires"):
            if not a.get(key):
                print(f"accepted.yml entry missing {key}: {a}")
                failed = True
        exp = a.get("expires")
        if isinstance(exp, str):
            exp = datetime.date.fromisoformat(exp)
        if exp and exp < today:
            print(f"accepted.yml entry for plugin {a.get('plugin_id')} expired on {exp}: review it again")
            failed = True

    def is_accepted(plugin_id, uri):
        return any(str(a.get("plugin_id")) == plugin_id and (not a.get("url_contains") or a["url_contains"] in uri)
                   for a in accepted)

    sites = report.get("site") or []
    if not sites:
        print("ZAP report has no site: the scan did not reach the API")
        return 1
    rows = []
    for site in sites:
        for alert in site.get("alerts") or []:
            risk = str(alert.get("riskcode", "0"))
            pid = str(alert.get("pluginid"))
            uris = [i.get("uri", "") for i in alert.get("instances") or []] or [""]
            open_uris = [u for u in uris if not is_accepted(pid, u)]
            blocking = risk in ("2", "3") and bool(open_uris)
            failed |= blocking
            rows.append((int(risk), blocking, pid, alert.get("name", ""), len(uris), (open_uris or uris)[0]))

    for risk, blocking, pid, name, n, uri in sorted(rows, reverse=True):
        mark = "FAIL" if blocking else ("ok  " if risk >= 2 else "info")
        print(f"{mark} {RISK[str(risk)]:<13} {pid:>6} {name} ({n} instance(s), e.g. {uri})")
    print(f"{len(rows)} alert type(s); {'FAILED' if failed else 'passed'}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else "security/zap/accepted.yml"))
