#!/usr/bin/env python3
"""Centralized DevOps Platform Control Center (strictly loopback 127.0.0.1:8888).

Aggregates live operational telemetry from:
  - Systemd services (docker, jenkins, k3s)
  - Live DEV (:30080), QA (:30081), PRD (:30082) HTTP /health & /version endpoints
  - Kubernetes (k3s) pods, deployments, and immutable sha256 image digests
  - Argo CD Application sync/health status & live GitOps revisions
  - Jenkins latest build status for devops-app-ci (read-only API token in 0600 file)
  - Prometheus live app request rate, real p95 latency, 5xx error rate, and alerts
  - EC2 host CPU, RAM, swap, disk, load average, and uptime

SECURITY:
  - Binds exclusively to 127.0.0.1 (never exposed in AWS Security Groups).
  - Accessed securely over SSH port-forwarding via scripts/open-lab.ps1.
  - Never returns credentials, tokens, or secrets in any HTML or JSON response.
"""

from __future__ import annotations

import base64
import datetime
import json
import os
import shutil
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any

BIND_HOST = os.getenv("DASHBOARD_HOST", "127.0.0.1")
BIND_PORT = int(os.getenv("DASHBOARD_PORT", "8888"))
KUBECONFIG = os.getenv("KUBECONFIG", "/home/ubuntu/.kube/config")
JENKINS_URL = os.getenv("JENKINS_URL", "http://127.0.0.1:8080")
JENKINS_JOB = os.getenv("JENKINS_JOB", "devops-app-ci")
JENKINS_CREDS_FILE = os.getenv("JENKINS_CREDS_FILE", "/home/ubuntu/.devops-dashboard-jenkins-creds")

ENV_PORTS = {
    "dev": 30080,
    "qa": 30081,
    "prd": 30082,
}

_CACHE_TTL = 5.0
_cache: dict[str, Any] = {"ts": 0.0, "data": None}


def _run(cmd: list[str], timeout: float = 5.0) -> tuple[int, str]:
    env = os.environ.copy()
    env["KUBECONFIG"] = KUBECONFIG
    try:
        proc = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            timeout=timeout,
            env=env,
            check=False,
        )
        return proc.returncode, proc.stdout.strip()
    except Exception as exc:  # noqa: BLE001
        return 1, str(exc)


def _http_json(url: str, timeout: float = 3.0, headers: dict[str, str] | None = None) -> tuple[int, Any, float]:
    t0 = time.monotonic()
    req = urllib.request.Request(url, headers=headers or {})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:  # noqa: S310
            elapsed_ms = round((time.monotonic() - t0) * 1000.0, 2)
            raw = resp.read().decode("utf-8", errors="replace")
            try:
                return resp.status, json.loads(raw), elapsed_ms
            except json.JSONDecodeError:
                return resp.status, raw, elapsed_ms
    except urllib.error.HTTPError as err:
        return err.code, {"error": str(err)}, round((time.monotonic() - t0) * 1000.0, 2)
    except Exception as err:  # noqa: BLE001
        return 0, {"error": str(err)}, round((time.monotonic() - t0) * 1000.0, 2)


def _get_systemd() -> dict[str, str]:
    out: dict[str, str] = {}
    for svc in ("docker", "jenkins", "k3s"):
        _, val = _run(["systemctl", "is-active", svc], timeout=2.0)
        out[svc] = val or "unknown"
    return out


def _get_host_resources() -> dict[str, Any]:
    # CPU sample over 0.15s from /proc/stat
    def _cpu_times() -> tuple[int, int]:
        with open("/proc/stat", encoding="utf-8") as fh:
            parts = [int(x) for x in fh.readline().split()[1:8]]
        idle = parts[3] + parts[4]
        total = sum(parts)
        return idle, total

    try:
        i1, t1 = _cpu_times()
        time.sleep(0.15)
        i2, t2 = _cpu_times()
        dt = max(t2 - t1, 1)
        cpu_pct = round(100.0 * (1.0 - (i2 - i1) / dt), 1)
    except Exception:  # noqa: BLE001
        cpu_pct = 0.0

    # Memory & swap from /proc/meminfo
    mem: dict[str, int] = {}
    try:
        with open("/proc/meminfo", encoding="utf-8") as fh:
            for line in fh:
                key, rest = line.split(":", 1)
                mem[key.strip()] = int(rest.strip().split()[0]) * 1024
    except Exception:  # noqa: BLE001
        pass

    mem_total = mem.get("MemTotal", 0)
    mem_avail = mem.get("MemAvailable", 0)
    mem_used = max(mem_total - mem_avail, 0)
    swap_total = mem.get("SwapTotal", 0)
    swap_free = mem.get("SwapFree", 0)
    swap_used = max(swap_total - swap_free, 0)

    # Disk usage for /
    du = shutil.disk_usage("/")
    disk_pct = round((du.used / du.total) * 100.0, 1) if du.total else 0.0

    # Uptime & loadavg
    try:
        with open("/proc/uptime", encoding="utf-8") as fh:
            uptime_sec = int(float(fh.read().split()[0]))
        load1, load5, load15 = os.getloadavg()
    except Exception:  # noqa: BLE001
        uptime_sec = 0
        load1 = load5 = load15 = 0.0

    gb = 1024.0**3
    return {
        "cpu_percent": cpu_pct,
        "cpu_cores": os.cpu_count() or 2,
        "load_avg": [round(load1, 2), round(load5, 2), round(load15, 2)],
        "mem_total_gib": round(mem_total / gb, 2),
        "mem_used_gib": round(mem_used / gb, 2),
        "mem_avail_gib": round(mem_avail / gb, 2),
        "mem_percent": round((mem_used / mem_total) * 100.0, 1) if mem_total else 0.0,
        "swap_total_gib": round(swap_total / gb, 2),
        "swap_used_gib": round(swap_used / gb, 2),
        "disk_total_gb": round(du.total / gb, 1),
        "disk_used_gb": round(du.used / gb, 1),
        "disk_free_gb": round(du.free / gb, 1),
        "disk_percent": disk_pct,
        "uptime_human": str(datetime.timedelta(seconds=uptime_sec)),
    }


def _get_k8s_state() -> tuple[dict[str, Any], list[dict[str, Any]], dict[str, dict[str, Any]]]:
    rc, raw_pods = _run(["kubectl", "get", "pods", "-A", "-o", "json"], timeout=6.0)
    pods: list[dict[str, Any]] = []
    ns_summary: dict[str, dict[str, int]] = {}
    env_images: dict[str, dict[str, Any]] = {}

    if rc == 0 and raw_pods:
        data = json.loads(raw_pods)
        for item in data.get("items", []):
            ns = item["metadata"]["namespace"]
            if ns not in ("argocd", "dev", "qa", "prd", "monitoring"):
                continue
            name = item["metadata"]["name"]
            phase = item.get("status", {}).get("phase", "Unknown")
            c_statuses = item.get("status", {}).get("containerStatuses", [])
            ready_cnt = sum(1 for c in c_statuses if c.get("ready"))
            total_cnt = len(c_statuses) or len(item.get("spec", {}).get("containers", []))
            restarts = sum(c.get("restartCount", 0) for c in c_statuses)

            ns_summary.setdefault(ns, {"running": 0, "total": 0})
            ns_summary[ns]["total"] += 1
            if phase == "Running" and ready_cnt == total_cnt:
                ns_summary[ns]["running"] += 1

            pods.append(
                {
                    "namespace": ns,
                    "name": name,
                    "ready": f"{ready_cnt}/{total_cnt}",
                    "status": phase,
                    "restarts": restarts,
                }
            )

            if ns in ENV_PORTS and item["metadata"].get("labels", {}).get("app.kubernetes.io/name") == "devops-app":
                spec_img = item["spec"]["containers"][0].get("image", "")
                img_id = c_statuses[0].get("imageID", "") if c_statuses else ""
                digest = ""
                for candidate in (spec_img, img_id):
                    if "@sha256:" in candidate:
                        digest = "sha256:" + candidate.split("@sha256:", 1)[1]
                        break
                rec = env_images.setdefault(ns, {"ready_replicas": 0, "total_replicas": 0, "image": spec_img, "digest": digest})
                rec["total_replicas"] += 1
                if phase == "Running" and ready_cnt == total_cnt:
                    rec["ready_replicas"] += 1
                if digest:
                    rec["digest"] = digest

    # Argo CD applications
    argocd_apps: list[dict[str, Any]] = []
    rc_a, raw_apps = _run(["kubectl", "-n", "argocd", "get", "applications.argoproj.io", "-o", "json"], timeout=5.0)
    if rc_a == 0 and raw_apps:
        adata = json.loads(raw_apps)
        for app in adata.get("items", []):
            sync = app.get("status", {}).get("sync", {})
            health = app.get("status", {}).get("health", {})
            automated = app.get("spec", {}).get("syncPolicy", {}).get("automated")
            argocd_apps.append(
                {
                    "name": app["metadata"]["name"],
                    "namespace": app.get("spec", {}).get("destination", {}).get("namespace", ""),
                    "sync": sync.get("status", "Unknown"),
                    "health": health.get("status", "Unknown"),
                    "revision": (sync.get("revision") or "")[:7],
                    "policy": "Auto (Prune + Self-Heal)" if automated else "Manual Approval",
                }
            )
    argocd_apps.sort(key=lambda x: x["name"])

    return {"namespaces": ns_summary, "pods": pods}, argocd_apps, env_images


def _get_environments(env_images: dict[str, dict[str, Any]]) -> list[dict[str, Any]]:
    results = []
    for env_name, port in ENV_PORTS.items():
        h_code, h_body, h_ms = _http_json(f"http://127.0.0.1:{port}/health", timeout=2.5)
        v_code, v_body, _ = _http_json(f"http://127.0.0.1:{port}/version", timeout=2.5)
        img_info = env_images.get(env_name, {})
        version = v_body.get("version", "unknown") if isinstance(v_body, dict) else "unknown"
        git_sha = v_body.get("git_sha", "unknown") if isinstance(v_body, dict) else "unknown"
        digest = img_info.get("digest", "unknown")
        results.append(
            {
                "env": env_name.upper(),
                "namespace": env_name,
                "port": port,
                "url": f"http://localhost:{port}",
                "available": h_code == 200 and v_code == 200,
                "http_status": h_code,
                "health_latency_ms": h_ms,
                "version": version,
                "git_sha": git_sha,
                "digest": digest,
                "digest_short": digest[:19] + "..." if digest.startswith("sha256:") else digest,
                "replicas": f"{img_info.get('ready_replicas', 0)}/{img_info.get('total_replicas', 0)}",
                "uptime_seconds": round(h_body.get("uptime_seconds", 0), 1) if isinstance(h_body, dict) else 0,
            }
        )
    return results


def _get_jenkins_from_disk() -> dict[str, Any] | None:
    builds_dir = f"/var/lib/jenkins/jobs/{JENKINS_JOB}/builds"
    if not os.path.isdir(builds_dir):
        return None
    nums = sorted(
        (int(name) for name in os.listdir(builds_dir) if name.isdigit()),
        reverse=True,
    )
    if not nums:
        return None
    latest = nums[0]
    xml_path = os.path.join(builds_dir, str(latest), "build.xml")
    if not os.path.isfile(xml_path):
        return None
    try:
        tree = ET.parse(xml_path)  # noqa: S314
        root = tree.getroot()
        result_el = root.find("result")
        dur_el = root.find("duration")
        ts_el = root.find("timestamp")
        sha_el = root.find(".//sha1")
        result = result_el.text.strip() if result_el is not None and result_el.text else "BUILDING"
        duration_ms = int(dur_el.text.strip()) if dur_el is not None and dur_el.text else 0
        ts_ms = int(ts_el.text.strip()) if ts_el is not None and ts_el.text else 0
        sha = sha_el.text.strip()[:7] if sha_el is not None and sha_el.text else "—"
        ts_str = (
            datetime.datetime.fromtimestamp(ts_ms / 1000.0, tz=datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC")
            if ts_ms
            else "—"
        )
        return {
            "job": JENKINS_JOB,
            "reachable": True,
            "status": result,
            "build_number": latest,
            "duration_sec": round(duration_ms / 1000.0, 1),
            "commit": sha,
            "timestamp": ts_str,
        }
    except Exception:  # noqa: BLE001
        return None


def _get_jenkins_status() -> dict[str, Any]:
    headers: dict[str, str] = {}
    if os.path.isfile(JENKINS_CREDS_FILE):
        try:
            with open(JENKINS_CREDS_FILE, encoding="utf-8") as fh:
                creds = fh.read().strip()
            if creds:
                headers["Authorization"] = "Basic " + base64.b64encode(creds.encode("utf-8")).decode("ascii")
        except Exception:  # noqa: BLE001
            pass

    url = (
        f"{JENKINS_URL}/job/{JENKINS_JOB}/lastBuild/api/json"
        "?tree=number,result,building,duration,timestamp,actions[lastBuiltRevision[SHA1]]"
    )
    code, body, _ = _http_json(url, timeout=3.0, headers=headers)
    if code != 200 or not isinstance(body, dict):
        disk_info = _get_jenkins_from_disk()
        if disk_info is not None:
            return disk_info
        return {
            "job": JENKINS_JOB,
            "reachable": code in (200, 401, 403),
            "status": "AUTH_REQUIRED" if code in (401, 403) else "UNREACHABLE",
            "build_number": None,
            "duration_sec": None,
            "commit": "—",
            "timestamp": "—",
        }

    sha = "—"
    for act in body.get("actions") or []:
        if isinstance(act, dict) and "lastBuiltRevision" in act:
            s = (act.get("lastBuiltRevision") or {}).get("SHA1")
            if s:
                sha = s[:7]
                break

    ts_ms = body.get("timestamp") or 0
    ts_str = (
        datetime.datetime.fromtimestamp(ts_ms / 1000.0, tz=datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC")
        if ts_ms
        else "—"
    )
    return {
        "job": JENKINS_JOB,
        "reachable": True,
        "status": "BUILDING" if body.get("building") else (body.get("result") or "UNKNOWN"),
        "build_number": body.get("number"),
        "duration_sec": round((body.get("duration") or 0) / 1000.0, 1),
        "commit": sha,
        "timestamp": ts_str,
    }


def _get_prometheus_metrics() -> dict[str, Any]:
    rc, prom_ip = _run(
        ["kubectl", "-n", "monitoring", "get", "svc", "prometheus-kube-prometheus-prometheus", "-o", "jsonpath={.spec.clusterIP}"],
        timeout=3.0,
    )
    if rc != 0 or not prom_ip:
        return {"reachable": False, "by_env": {}, "firing_alerts": []}

    base = f"http://{prom_ip}:9090"

    def _prom_query(expr: str) -> dict[str, float]:
        q = urllib.parse.urlencode({"query": expr})
        c, d, _ = _http_json(f"{base}/api/v1/query?{q}", timeout=3.0)
        vals: dict[str, float] = {}
        if c == 200 and isinstance(d, dict):
            for item in d.get("data", {}).get("result", []):
                ns = item.get("metric", {}).get("namespace", "unknown")
                try:
                    val = float(item["value"][1])
                    if val == val:  # exclude NaN
                        vals[ns] = val
                except (KeyError, ValueError, TypeError):
                    pass
        return vals

    req_rate = _prom_query('sum by (namespace) (rate(http_requests_total[5m]))')
    real_p95 = _prom_query(
        'histogram_quantile(0.95, sum by (le, namespace) '
        '(rate(response_time_seconds_bucket{exported_endpoint!~"/api/(users|orders|products)"}[5m])))'
    )
    err_rate = _prom_query(
        '100 * (sum by (namespace) (rate(flask_http_responses_total{status=~"5.."}[5m])) '
        '/ clamp_min(sum by (namespace) (rate(flask_http_responses_total[5m])), 0.001))'
    )
    total_reqs = _prom_query('sum by (namespace) (http_requests_total)')

    c_a, d_a, _ = _http_json(f"{base}/api/v1/alerts", timeout=3.0)
    firing_alerts: list[dict[str, str]] = []
    if c_a == 200 and isinstance(d_a, dict):
        for al in d_a.get("data", {}).get("alerts", []):
            aname = al.get("labels", {}).get("alertname", "")
            if al.get("state") == "firing" and aname not in ("Watchdog", "InfoInhibitor"):
                firing_alerts.append(
                    {
                        "name": aname,
                        "namespace": al.get("labels", {}).get("namespace", ""),
                        "severity": al.get("labels", {}).get("severity", ""),
                    }
                )

    by_env: dict[str, dict[str, Any]] = {}
    for env_name in ENV_PORTS:
        by_env[env_name] = {
            "request_rate_rps": round(req_rate.get(env_name, 0.0), 3),
            "p95_latency_ms": round(real_p95.get(env_name, 0.0) * 1000.0, 2),
            "error_rate_pct": round(err_rate.get(env_name, 0.0), 3),
            "total_requests": int(total_reqs.get(env_name, 0)),
        }

    return {"reachable": True, "by_env": by_env, "firing_alerts": firing_alerts}


def collect_status() -> dict[str, Any]:
    now = time.monotonic()
    if _cache["data"] is not None and (now - _cache["ts"]) < _CACHE_TTL:
        return _cache["data"]

    systemd = _get_systemd()
    host = _get_host_resources()
    k8s, argocd, env_images = _get_k8s_state()
    envs = _get_environments(env_images)
    jenkins = _get_jenkins_status()
    prom = _get_prometheus_metrics()

    all_systemd_ok = all(v == "active" for v in systemd.values())
    all_envs_ok = all(e["available"] for e in envs)
    all_argo_ok = bool(argocd) and all(a["sync"] == "Synced" and a["health"] == "Healthy" for a in argocd)
    mon_ns = k8s["namespaces"].get("monitoring", {"running": 0, "total": 0})
    mon_ok = mon_ns["total"] > 0 and mon_ns["running"] == mon_ns["total"]

    critical_alerts = [a for a in prom["firing_alerts"] if a.get("severity") == "critical"]
    if all_systemd_ok and all_envs_ok and all_argo_ok and mon_ok and not critical_alerts:
        overall = "HEALTHY"
    elif all_envs_ok:
        overall = "DEGRADED"
    else:
        overall = "CRITICAL"

    data = {
        "generated_at": datetime.datetime.now(tz=datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC"),
        "overall_health": overall,
        "systemd": systemd,
        "environments": envs,
        "jenkins": jenkins,
        "argocd": argocd,
        "kubernetes": k8s,
        "host": host,
        "prometheus": prom,
        "links": {
            "jenkins": "http://localhost:8080/job/devops-app-ci/",
            "argocd": "https://localhost:8443",
            "grafana": "http://localhost:3000",
            "grafana_overview": "http://localhost:3000/d/devops-platform-overview",
            "grafana_app": "http://localhost:3000/d/python-app-metrics",
            "dev": "http://localhost:30080",
            "qa": "http://localhost:30081",
            "prd": "http://localhost:30082",
        },
    }
    _cache["ts"] = now
    _cache["data"] = data
    return data


HTML_PAGE = r"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>DevOps E2E Platform &ndash; Centralized Control Center</title>
<style>
  :root {
    --bg:#0b1220; --card:#111b2e; --border:#1f2e4d; --text:#e5edf7; --muted:#8fa3bf;
    --green:#22c55e; --amber:#f59e0b; --red:#ef4444; --blue:#38bdf8; --purple:#a78bfa;
  }
  * { box-sizing:border-box; margin:0; padding:0; }
  body { font-family:Inter,system-ui,-apple-system,Segoe UI,Roboto,sans-serif; background:var(--bg); color:var(--text); padding:20px; line-height:1.45; }
  .wrap { max-width:1380px; margin:0 auto; }
  header { display:flex; flex-wrap:wrap; justify-content:space-between; align-items:center; gap:14px; padding:18px 22px; background:linear-gradient(135deg,#12203b,#0f172a); border:1px solid var(--border); border-radius:14px; margin-bottom:18px; }
  h1 { font-size:1.35rem; font-weight:700; letter-spacing:-0.01em; }
  .sub { color:var(--muted); font-size:0.85rem; margin-top:3px; }
  .badge { display:inline-flex; align-items:center; gap:7px; padding:6px 14px; border-radius:999px; font-weight:700; font-size:0.82rem; letter-spacing:0.03em; }
  .b-ok { background:rgba(34,197,94,.16); color:#4ade80; border:1px solid rgba(34,197,94,.35); }
  .b-warn { background:rgba(245,158,11,.16); color:#fbbf24; border:1px solid rgba(245,158,11,.35); }
  .b-err { background:rgba(239,68,68,.16); color:#f87171; border:1px solid rgba(239,68,68,.35); }
  .b-info { background:rgba(56,189,248,.14); color:#7dd3fc; border:1px solid rgba(56,189,248,.32); }
  .links { display:flex; flex-wrap:wrap; gap:8px; margin-bottom:18px; }
  .links a { text-decoration:none; color:var(--text); background:var(--card); border:1px solid var(--border); padding:8px 13px; border-radius:9px; font-size:0.84rem; font-weight:600; transition:border-color .15s, transform .15s; }
  .links a:hover { border-color:var(--blue); transform:translateY(-1px); }
  .grid { display:grid; gap:16px; margin-bottom:18px; }
  .g-3 { grid-template-columns:repeat(auto-fit,minmax(310px,1fr)); }
  .g-2 { grid-template-columns:repeat(auto-fit,minmax(460px,1fr)); }
  .g-4 { grid-template-columns:repeat(auto-fit,minmax(210px,1fr)); }
  .card { background:var(--card); border:1px solid var(--border); border-radius:12px; padding:16px 18px; }
  .card h2 { font-size:0.95rem; text-transform:uppercase; letter-spacing:0.05em; color:var(--muted); margin-bottom:12px; display:flex; justify-content:space-between; align-items:center; }
  .kv { display:grid; grid-template-columns:125px 1fr; gap:6px 10px; font-size:0.86rem; }
  .k { color:var(--muted); }
  .v { font-weight:600; word-break:break-all; }
  code { font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace; background:#0a1020; padding:2px 6px; border-radius:5px; font-size:0.8rem; color:#93c5fd; }
  table { width:100%; border-collapse:collapse; font-size:0.84rem; }
  th, td { text-align:left; padding:8px 8px; border-bottom:1px solid rgba(31,46,77,.7); }
  th { color:var(--muted); font-weight:600; font-size:0.78rem; text-transform:uppercase; }
  .bar-bg { height:9px; background:#09101d; border-radius:999px; overflow:hidden; margin:6px 0 4px; border:1px solid var(--border); }
  .bar-fill { height:100%; border-radius:999px; background:linear-gradient(90deg,var(--blue),var(--purple)); }
  .metric-big { font-size:1.45rem; font-weight:700; }
  .foot { color:var(--muted); font-size:0.78rem; display:flex; justify-content:space-between; flex-wrap:wrap; gap:8px; margin-top:6px; }
</style>
</head>
<body>
<div class="wrap">
  <header>
    <div>
      <h1>DevOps End-to-End Platform &ndash; Centralized Control Center</h1>
      <div class="sub">AWS Free Plan (eu-north-1, m7i-flex.large) &bull; Jenkins CI &rarr; Private Docker Hub &rarr; Argo CD GitOps &rarr; k3s (DEV / QA / PRD) &bull; Secure SSH Tunnel Only</div>
    </div>
    <div style="display:flex;align-items:center;gap:10px;">
      <span id="overall-badge" class="badge b-info">LOADING...</span>
      <span id="ts" class="sub"></span>
    </div>
  </header>

  <nav class="links" id="quick-links"></nav>

  <section class="grid g-3" id="env-cards"></section>

  <section class="grid g-2">
    <div class="card">
      <h2><span>Latest Jenkins CI Pipeline</span><a id="jenk-link" href="http://localhost:8080/job/devops-app-ci/" target="_blank" style="color:#38bdf8;text-decoration:none;font-size:.8rem;">Open Jenkins &rarr;</a></h2>
      <div id="jenkins-box"></div>
    </div>
    <div class="card">
      <h2><span>Argo CD Synchronization &amp; Health</span><a href="https://localhost:8443" target="_blank" style="color:#38bdf8;text-decoration:none;font-size:.8rem;">Open Argo CD &rarr;</a></h2>
      <div id="argocd-box"></div>
    </div>
  </section>

  <section class="grid g-2">
    <div class="card">
      <h2><span>EC2 Host Resources (2 vCPU / 8 GiB RAM / 40 GB EBS)</span><span id="systemd-badges"></span></h2>
      <div class="grid g-4" id="host-box" style="margin-bottom:0;"></div>
    </div>
    <div class="card">
      <h2><span>Application Metrics (Prometheus Live)</span><span id="alert-badge"></span></h2>
      <div id="metrics-box"></div>
    </div>
  </section>

  <section class="card">
    <h2><span>Kubernetes Cluster Pod Status (k3s)</span><span id="ns-summary" class="sub"></span></h2>
    <div style="overflow-x:auto;">
      <table>
        <thead><tr><th>Namespace</th><th>Pod</th><th>Ready</th><th>Status</th><th>Restarts</th></tr></thead>
        <tbody id="pods-body"></tbody>
      </table>
    </div>
  </section>

  <div class="foot">
    <span>Auto-refreshes every 15s &bull; Bound strictly to 127.0.0.1:8888 (never exposed publicly)</span>
    <span><a href="/api/status" target="_blank" style="color:#7dd3fc;">Raw JSON API (/api/status)</a></span>
  </div>
</div>

<script>
const badgeClass = (ok, warn=false) => ok ? 'b-ok' : (warn ? 'b-warn' : 'b-err');

async function refresh() {
  try {
    const res = await fetch('/api/status');
    const d = await res.json();

    const ob = document.getElementById('overall-badge');
    ob.textContent = 'SYSTEM: ' + d.overall_health;
    ob.className = 'badge ' + (d.overall_health === 'HEALTHY' ? 'b-ok' : d.overall_health === 'DEGRADED' ? 'b-warn' : 'b-err');
    document.getElementById('ts').textContent = 'Updated: ' + d.generated_at;

    const L = d.links;
    document.getElementById('quick-links').innerHTML = [
      ['Jenkins CI', L.jenkins],
      ['Argo CD GitOps', L.argocd],
      ['Grafana Home', L.grafana],
      ['Grafana Overview', L.grafana_overview],
      ['Grafana App Metrics', L.grafana_app],
      ['DEV (:30080)', L.dev],
      ['QA (:30081)', L.qa],
      ['PRD (:30082)', L.prd],
    ].map(([label, href]) => `<a href="${href}" target="_blank" rel="noopener">${label} &nearr;</a>`).join('');

    document.getElementById('env-cards').innerHTML = d.environments.map(e => `
      <div class="card">
        <h2>
          <span>${e.env} Environment (:${e.port})</span>
          <span class="badge ${badgeClass(e.available)}">${e.available ? 'UP &bull; HTTP ' + e.http_status : 'DOWN'}</span>
        </h2>
        <div class="kv">
          <div class="k">App Version</div><div class="v"><code>${e.version}</code></div>
          <div class="k">Git Commit</div><div class="v"><code>${e.git_sha}</code></div>
          <div class="k">Image Digest</div><div class="v"><code title="${e.digest}">${e.digest_short}</code></div>
          <div class="k">Replicas</div><div class="v">${e.replicas} Ready</div>
          <div class="k">Health Probe</div><div class="v">${e.health_latency_ms} ms (uptime ${e.uptime_seconds}s)</div>
          <div class="k">Endpoint</div><div class="v"><a href="${e.url}" target="_blank" style="color:#38bdf8;">${e.url} &nearr;</a></div>
        </div>
      </div>
    `).join('');

    const j = d.jenkins;
    document.getElementById('jenkins-box').innerHTML = `
      <div class="kv">
        <div class="k">Pipeline Job</div><div class="v"><code>${j.job}</code></div>
        <div class="k">Latest Build</div><div class="v">#${j.build_number ?? '&mdash;'} &nbsp;<span class="badge ${badgeClass(j.status==='SUCCESS', j.status==='BUILDING')}">${j.status}</span></div>
        <div class="k">Built Commit</div><div class="v"><code>${j.commit}</code></div>
        <div class="k">Duration</div><div class="v">${j.duration_sec !== null ? j.duration_sec + ' s' : '&mdash;'}</div>
        <div class="k">Completed At</div><div class="v">${j.timestamp}</div>
      </div>
    `;

    document.getElementById('argocd-box').innerHTML = `
      <table>
        <thead><tr><th>Application</th><th>Sync</th><th>Health</th><th>Rev</th><th>Policy</th></tr></thead>
        <tbody>
          ${d.argocd.map(a => `
            <tr>
              <td><code>${a.name}</code></td>
              <td><span class="badge ${badgeClass(a.sync==='Synced', true)}">${a.sync}</span></td>
              <td><span class="badge ${badgeClass(a.health==='Healthy', a.health==='Progressing')}">${a.health}</span></td>
              <td><code>${a.revision}</code></td>
              <td style="color:var(--muted);font-size:.78rem;">${a.policy}</td>
            </tr>
          `).join('')}
        </tbody>
      </table>
    `;

    document.getElementById('systemd-badges').innerHTML = Object.entries(d.systemd)
      .map(([k,v]) => `<span class="badge ${badgeClass(v==='active')}" style="margin-left:5px;padding:3px 9px;font-size:.72rem;">${k}: ${v}</span>`)
      .join('');

    const h = d.host;
    document.getElementById('host-box').innerHTML = `
      <div><div class="k">CPU (${h.cpu_cores} vCPU)</div><div class="metric-big">${h.cpu_percent}%</div><div class="bar-bg"><div class="bar-fill" style="width:${Math.min(h.cpu_percent,100)}%"></div></div><div class="sub">Load: ${h.load_avg.join(', ')}</div></div>
      <div><div class="k">RAM (${h.mem_total_gib} GiB)</div><div class="metric-big">${h.mem_percent}%</div><div class="bar-bg"><div class="bar-fill" style="width:${Math.min(h.mem_percent,100)}%"></div></div><div class="sub">${h.mem_used_gib} / ${h.mem_total_gib} GiB (avail ${h.mem_avail_gib} GiB)</div></div>
      <div><div class="k">Disk (${h.disk_total_gb} GB)</div><div class="metric-big">${h.disk_percent}%</div><div class="bar-bg"><div class="bar-fill" style="width:${Math.min(h.disk_percent,100)}%"></div></div><div class="sub">${h.disk_used_gb} used / ${h.disk_free_gb} GB free</div></div>
      <div><div class="k">Uptime &amp; Swap</div><div class="metric-big" style="font-size:1.1rem;margin-top:4px;">${h.uptime_human}</div><div class="sub" style="margin-top:8px;">Swap: ${h.swap_used_gib} / ${h.swap_total_gib} GiB</div></div>
    `;

    const alerts = d.prometheus.firing_alerts || [];
    const critCount = alerts.filter(a => a.severity === 'critical').length;
    document.getElementById('alert-badge').innerHTML = critCount > 0
      ? `<span class="badge b-err" style="padding:3px 10px;font-size:.74rem;">${critCount} CRITICAL ALERT(S)</span>`
      : alerts.length > 0
        ? `<span class="badge b-ok" style="padding:3px 10px;font-size:.74rem;">0 CRITICAL &bull; ${alerts.length} CLUSTER NOTE</span>`
        : '<span class="badge b-ok" style="padding:3px 10px;font-size:.74rem;">0 FIRING ALERTS</span>';

    document.getElementById('metrics-box').innerHTML = `
      <table>
        <thead><tr><th>Env</th><th>Req Rate</th><th>Real p95 Latency</th><th>5xx Error Rate</th><th>Total Reqs</th></tr></thead>
        <tbody>
          ${['dev','qa','prd'].map(ns => {
            const m = (d.prometheus.by_env || {})[ns] || {};
            return `<tr>
              <td><strong>${ns.toUpperCase()}</strong></td>
              <td>${m.request_rate_rps ?? 0} req/s</td>
              <td>${m.p95_latency_ms ?? 0} ms</td>
              <td>${m.error_rate_pct ?? 0}%</td>
              <td>${m.total_requests ?? 0}</td>
            </tr>`;
          }).join('')}
        </tbody>
      </table>
    `;

    const nsText = Object.entries(d.kubernetes.namespaces || {})
      .map(([ns, c]) => `${ns}: ${c.running}/${c.total}`)
      .join(' | ');
    document.getElementById('ns-summary').textContent = nsText;
    document.getElementById('pods-body').innerHTML = (d.kubernetes.pods || []).map(p => `
      <tr>
        <td><code>${p.namespace}</code></td>
        <td>${p.name}</td>
        <td>${p.ready}</td>
        <td><span class="badge ${badgeClass(p.status==='Running')}" style="padding:2px 8px;font-size:.74rem;">${p.status}</span></td>
        <td>${p.restarts}</td>
      </tr>
    `).join('');
  } catch (e) {
    document.getElementById('overall-badge').textContent = 'CONNECTION ERROR';
    document.getElementById('overall-badge').className = 'badge b-err';
  }
}
refresh();
setInterval(refresh, 15000);
</script>
</body>
</html>
"""


class DashboardHandler(BaseHTTPRequestHandler):
    def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
        return  # Keep systemd journal quiet on normal polls

    def _send(self, status: int, content_type: str, body: bytes) -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:  # noqa: N802
        if self.path == "/api/health":
            self._send(200, "application/json", b'{"status":"ok","service":"devops-dashboard"}')
            return
        if self.path == "/api/status":
            payload = json.dumps(collect_status()).encode("utf-8")
            self._send(200, "application/json", payload)
            return
        if self.path in ("/", "/index.html"):
            self._send(200, "text/html; charset=utf-8", HTML_PAGE.encode("utf-8"))
            return
        self._send(404, "application/json", b'{"error":"not_found"}')


if __name__ == "__main__":
    server = ThreadingHTTPServer((BIND_HOST, BIND_PORT), DashboardHandler)
    print(f"DevOps Centralized Control Center listening on http://{BIND_HOST}:{BIND_PORT}", flush=True)
    server.serve_forever()
