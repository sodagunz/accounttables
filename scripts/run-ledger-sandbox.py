#!/usr/bin/env python3
"""Run an editable, Firebase-disabled copy of one ledger on loopback."""

import argparse
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from uuid import uuid4


PUBLIC = Path(__file__).resolve().parents[1] / "public"


def local_snapshot(snapshot):
    if snapshot.get("mode") == "ledger":
        ledger = snapshot["ledger"]
        collections = ledger["subcollections"]

        def documents(collection):
            return [
                {**doc["fields"], "id": doc["fields"].get("id") or doc_id}
                for doc_id, doc in collections.get(collection, {}).items()
            ]

        name = ledger["fields"].get("name")
        accounts = documents("accounts")
        events = documents("events")
        last_account = None
    elif "payload" in snapshot and snapshot.get("schemaVersion") in (1, 3):
        payload = snapshot["payload"]
        accounts = payload["accounts"]
        events = payload["events"]
        last_account = payload.get("lastAccountId")
        name = next(
            (ledger["name"] for ledger in payload["ledgers"] if ledger["id"] == payload["ledgerId"]),
            None,
        )
    else:
        raise ValueError("Expected a single-ledger Firestore export or a browser ledger cache.")

    if not isinstance(accounts, list) or not isinstance(events, list):
        raise ValueError("Expected arrays of accounts and events.")
    return {
        "schemaVersion": 1,
        "payload": {
            "ledgerId": "local",
            "ledgerName": name or "Copia local",
            "lastAccountId": last_account,
            "accounts": accounts,
            "events": events,
        },
    }


def sandbox_assets(snapshot):
    marker = json.dumps(uuid4().hex)
    data = json.dumps(json.dumps(snapshot, allow_nan=False))
    index = (PUBLIC / "index.html").read_text(encoding="utf-8")
    app_tag = '<script type="module" src="app.js"></script>'
    if app_tag not in index:
        raise ValueError("Could not find the app entry point in public/index.html.")
    return {
        "/": ("text/html", index.replace(app_tag, app_tag.replace("app.js", "sandbox.js")).encode()),
        "/sandbox.js": ("text/javascript", f"""
if (localStorage.getItem('contabilizar:sandbox') !== {marker}) {{
    localStorage.removeItem('contabilizar:lastAccount:local');
    localStorage.setItem('contabilizar:localLedger', {data});
    localStorage.setItem('contabilizar:sandbox', {marker});
}}
await import('./app.js');
""".encode()),
        "/firebase-config.js": (
            "text/javascript",
            b"export const firebaseConfig = {}; export const hasFirebaseConfig = () => false;",
        ),
        "/app.js": ("text/javascript", (PUBLIC / "app.js").read_bytes()),
        "/elm.min.js": ("text/javascript", (PUBLIC / "elm.min.js").read_bytes()),
        "/index.css": ("text/css", (PUBLIC / "index.css").read_bytes()),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("snapshot", type=Path, help="Firestore export or browser ledger cache JSON")
    args = parser.parse_args()
    try:
        assets = sandbox_assets(local_snapshot(json.loads(args.snapshot.read_text(encoding="utf-8"))))
    except (OSError, ValueError, TypeError, KeyError, AttributeError) as error:
        parser.exit(1, f"Could not start sandbox: {error}\nRun nix run .#build first if the Elm bundle is missing.\n")

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.headers.get("Host") != f"127.0.0.1:{self.server.server_port}":
                self.send_error(403)
                return
            if self.path not in assets:
                self.send_error(404)
                return
            content_type, body = assets[self.path]
            self.send_response(200)
            self.send_header("Content-Type", f"{content_type}; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Cross-Origin-Resource-Policy", "same-origin")
            self.send_header(
                "Content-Security-Policy",
                "connect-src 'self' https://api.argentinadatos.com https://dolarapi.com; "
                "frame-ancestors 'none'; form-action 'none'",
            )
            self.end_headers()
            self.wfile.write(body)

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        print(f"Open http://127.0.0.1:{server.server_port}/ (Firebase disabled).", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
