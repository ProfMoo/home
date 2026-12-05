#!/usr/bin/env python3
"""Reconcile a TrueNAS 25.04 custom App using its JSON-RPC WebSocket API."""

import hashlib
import hmac
import json
import os
from pathlib import Path
import re
import ssl
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

import websocket


APP = "smartctl-exporter"
OWNER_LABEL = "io.drmoo.gitops"
OWNER_VALUE = "smartctl-exporter"


class ReconcileError(RuntimeError):
    """A controlled error message safe to log without API response data."""


class TrueNAS:
    def __init__(self, url, fingerprint="", ca_file=None):
        parsed = urllib.parse.urlsplit(url)
        if parsed.scheme != "wss" or not parsed.hostname:
            raise ReconcileError("TrueNAS API requires a wss:// URL")
        if parsed.username or parsed.password or parsed.query or parsed.fragment:
            raise ReconcileError("API URL must not contain credentials, queries, or fragments")
        ssl_options = {"cert_reqs": ssl.CERT_REQUIRED, "check_hostname": True}
        if ca_file:
            ssl_options["ca_certs"] = str(ca_file)
        if fingerprint:
            # Explicit certificate pinning is an alternative to PKI, not an
            # insecure fallback. Compare the exact peer certificate BEFORE auth.
            if not re.fullmatch(r"[0-9a-fA-F]{64}", fingerprint):
                raise ReconcileError("TLS fingerprint must be the certificate's SHA-256 hex digest")
            ssl_options = {"cert_reqs": ssl.CERT_NONE, "check_hostname": False}
        self.socket = websocket.create_connection(url, timeout=30, sslopt=ssl_options)
        if fingerprint:
            actual = hashlib.sha256(self.socket.sock.getpeercert(binary_form=True)).hexdigest()
            if not hmac.compare_digest(actual, fingerprint.lower()):
                self.socket.close()
                raise ReconcileError("TrueNAS TLS certificate does not match the verified pin")

    def close(self):
        self.socket.close()

    def call(self, method, *arguments, timeout=60):
        request_id = str(uuid.uuid4())
        self.socket.send(json.dumps({
            "jsonrpc": "2.0", "id": request_id, "method": method, "params": list(arguments)
        }))
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            self.socket.settimeout(min(30, max(0.1, deadline - time.monotonic())))
            try:
                raw = self.socket.recv()
            except websocket.WebSocketTimeoutException:
                continue
            if not raw:
                raise ReconcileError("TrueNAS closed the API connection")
            message = json.loads(raw)
            if message.get("id") != request_id:
                # Job progress notifications are not the final method result.
                continue
            if "error" in message:
                # Server errors/traces may echo arguments, including credentials.
                raise ReconcileError(f"TrueNAS {method} failed; inspect TrueNAS API/job logs")
            if "result" not in message:
                raise ReconcileError(f"TrueNAS {method} returned an invalid response")
            return message["result"]
        raise ReconcileError(f"TrueNAS {method} timed out")

    def login(self, username, api_key):
        result = self.call("auth.login_ex", {
            "mechanism": "API_KEY_PLAIN",
            "username": username,
            "api_key": api_key,
            "login_options": {"user_info": False},
        })
        if not isinstance(result, dict) or result.get("response_type") != "SUCCESS":
            raise ReconcileError("TrueNAS API-key authentication failed; check owner, key, and expiry")


def configure_apps_pool(api, desired_pool):
    current = api.call("docker.config").get("pool")
    if current:
        if current != desired_pool:
            raise ReconcileError("Refusing to move TrueNAS Apps from a different configured pool")
        return
    pools = api.call("pool.query", [["name", "=", desired_pool]], {"select": ["name", "status"]})
    if len(pools) != 1 or pools[0].get("status") != "ONLINE":
        raise ReconcileError("Configured Apps pool must already exist and be ONLINE")
    api.call("docker.update", {"pool": desired_pool}, timeout=600)
    if api.call("docker.config").get("pool") != desired_pool:
        raise ReconcileError("TrueNAS did not select the requested Apps pool")
    print("Configured TrueNAS Apps on the approved existing pool through API.", flush=True)


def reconcile(api, desired, settings):
    info = api.call("system.info")
    if not isinstance(info, dict) or not re.match(
        r"^(?:TrueNAS(?:-SCALE)?-)?25\.04(?:[.-]|$)", info.get("version", "")
    ):
        raise ReconcileError("This reconciler supports TrueNAS 25.04 only")
    pool = settings.get("apps_pool")
    if not isinstance(pool, str) or not pool:
        raise ReconcileError("Declare an existing Apps pool in truenas-settings.json")
    expected = desired.get("services", {}).get("exporter", {})
    if expected.get("labels", {}).get(OWNER_LABEL) != OWNER_VALUE:
        raise ReconcileError("Desired Compose configuration lacks GitOps ownership marker")
    configure_apps_pool(api, pool)

    existing = api.call("app.query", [["id", "=", APP]])
    if not existing:
        api.call("app.create", {
            "app_name": APP, "custom_app": True, "custom_compose_config": desired
        }, timeout=600)
        print("Created TrueNAS SMART exporter App through API.", flush=True)
    else:
        if len(existing) != 1 or not existing[0].get("custom_app"):
            raise ReconcileError("Refusing to replace an unmanaged TrueNAS App")
        current = api.call("app.config", APP)
        labels = current.get("services", {}).get("exporter", {}).get("labels", {})
        if not isinstance(labels, dict) or labels.get(OWNER_LABEL) != OWNER_VALUE:
            raise ReconcileError("Existing App lacks GitOps ownership marker; refusing replacement")
        if current != desired:
            api.call("app.update", APP, {"custom_compose_config": desired}, timeout=600)
            print("Updated TrueNAS SMART exporter App through API.", flush=True)
        elif existing[0]["state"] != "RUNNING":
            api.call("app.start", APP, timeout=600)
            print("Started TrueNAS SMART exporter App through API.", flush=True)
        else:
            print("TrueNAS App already matches GitOps configuration.", flush=True)

    # TrueNAS 25.04 sends the final JSON-RPC response after a job completes.
    # Still verify state explicitly instead of accepting an intermediate job ID.
    for attempt in range(30):
        state = api.call("app.query", [["id", "=", APP]])
        if len(state) == 1 and state[0].get("state") == "RUNNING":
            return
        if len(state) == 1 and state[0].get("state") == "DEPLOYING" and attempt < 29:
            time.sleep(2)
            continue
        raise ReconcileError("TrueNAS exporter App is not RUNNING after reconciliation")


def verify_metrics(url):
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme not in ("http", "https") or parsed.username or parsed.password:
        raise ReconcileError("Invalid metrics URL")
    # Never attach the API key to this unauthenticated metrics request.
    for attempt in range(10):
        try:
            with urllib.request.urlopen(url, timeout=15) as response:
                if response.status == 200:
                    print("TrueNAS exporter metrics endpoint responds from Kubernetes.", flush=True)
                    return
        except (urllib.error.URLError, TimeoutError):
            if attempt == 9:
                raise ReconcileError("TrueNAS metrics endpoint is not reachable from Kubernetes") from None
            time.sleep(2)
    raise ReconcileError("Unexpected metrics HTTP response")


def main():
    credentials = Path("/truenas-api")
    try:
        username = (credentials / "username").read_text().strip()
        api_key = (credentials / "api_key").read_text().strip()
    except FileNotFoundError:
        raise ReconcileError("Provision the TrueNAS API Secret through SOPS/GitOps") from None
    if not username or not api_key:
        raise ReconcileError("TrueNAS API owner and key must be non-empty")
    desired = json.loads(Path("/config/truenas-compose.json").read_text())
    settings = json.loads(Path("/config/truenas-settings.json").read_text())
    pin_file = Path("/config/truenas-tls.sha256")
    fingerprint = pin_file.read_text().strip() if pin_file.exists() else ""
    ca_file = credentials / "ca.crt"
    api = TrueNAS(
        os.environ["TRUENAS_API_URL"],
        fingerprint=fingerprint,
        ca_file=ca_file if ca_file.exists() else None,
    )
    try:
        api.login(username, api_key)
        reconcile(api, desired, settings)
        verify_metrics(os.environ["TRUENAS_METRICS_URL"])
    finally:
        api.close()


if __name__ == "__main__":
    try:
        main()
    except ReconcileError as error:
        raise SystemExit(f"TrueNAS API reconciliation failed: {error}") from None
    except Exception as error:
        # Avoid tracebacks or response bodies that might contain credentials.
        raise SystemExit(
            f"TrueNAS API reconciliation failed ({type(error).__name__}); "
            "check TLS trust, connectivity, and configuration"
        ) from None
