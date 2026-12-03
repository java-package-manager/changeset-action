#!/usr/bin/env python3
"""Creates the GitHub App that changeset-action opens pull requests with, for one organization.

Stores its client ID as the organization variable CHANGESET_APP_CLIENT_ID and its private key as the organization
secret CHANGESET_APP_PRIVATE_KEY. The key is never written to disk.
"""
import argparse
import html
import http.server
import json
import secrets
import subprocess
import sys
import urllib.parse
import webbrowser

CLIENT_ID = "CHANGESET_APP_CLIENT_ID"
PRIVATE_KEY = "CHANGESET_APP_PRIVATE_KEY"


def gh(*args, stdin=None):
    return subprocess.run(["gh", *args], input=stdin, text=True, capture_output=True, check=True).stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("organization")
    parser.add_argument("--name", help="the app's name, unique on GitHub (default: changeset-<organization>)")
    args = parser.parse_args()
    org = args.organization
    name = args.name or f"changeset-{org}"[:34].rstrip("-")

    # before the app exists, so a missing permission does not leave an app whose key is lost
    try:
        existing = json.loads(gh("secret", "list", "--org", org, "--json", "name"))
        gh("variable", "list", "--org", org)
    except FileNotFoundError:
        sys.exit("gh is not installed: https://cli.github.com")
    except subprocess.CalledProcessError as e:
        sys.exit(f"{e.stderr.strip()}\nCannot manage the secrets of {org}. Run: gh auth refresh -s admin:org")
    if any(s["name"] == PRIVATE_KEY for s in existing):
        sys.exit(f"{org} already has the secret {PRIVATE_KEY}; delete it first to replace the app.")

    state = secrets.token_urlsafe(32)
    result = {}

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            url = urllib.parse.urlsplit(self.path)
            query = urllib.parse.parse_qs(url.query)
            if url.path == "/":
                action = f"https://github.com/organizations/{urllib.parse.quote(org)}/settings/apps/new?state={state}"
                self.page(f'<form method="post" action="{html.escape(action)}">'
                          f'<input type="hidden" name="manifest" value="{html.escape(json.dumps(manifest))}">'
                          f'<button>Create the GitHub App {html.escape(name)}</button></form>')
            elif url.path == "/created" and secrets.compare_digest(query.get("state", [""])[0], state) and "code" in query:
                result["code"] = query["code"][0]
                self.page("Created. Return to the terminal.")
            else:
                self.send_error(404)

        def page(self, body):
            data = f"<!doctype html><meta charset=utf-8><title>changeset-action</title>{body}".encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, *_):
            pass

    server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
    base = f"http://127.0.0.1:{server.server_port}"
    manifest = {
        "name": name,
        "url": "https://github.com/java-package-manager/changeset-action",
        "description": "Opens the version pull requests of changeset-action.",
        "redirect_url": f"{base}/created",
        "public": False,
        "hook_attributes": {"url": "https://example.com/unused", "active": False},
        "default_permissions": {"contents": "write", "pull_requests": "write"},
        "default_events": [],
    }
    print(f"Open {base}/ and create the app.", flush=True)
    webbrowser.open(f"{base}/")
    while "code" not in result:
        server.handle_request()
    server.server_close()

    code = urllib.parse.quote(result["code"], safe="")
    try:
        app = json.loads(gh("api", "-X", "POST", f"app-manifests/{code}/conversions"))
    except subprocess.CalledProcessError as e:
        sys.exit(f"{e.stderr.strip()}\nThe app may exist without a known key; delete it in the organization's settings and retry.")
    try:
        gh("variable", "set", CLIENT_ID, "--org", org, "--visibility", "all", "--body", app["client_id"])
        gh("secret", "set", PRIVATE_KEY, "--org", org, "--visibility", "all", stdin=app["pem"])
    except subprocess.CalledProcessError as e:
        sys.exit(f"{e.stderr.strip()}\nThe app exists, but storing its credentials failed. Generate a new key at "
                 f"https://github.com/organizations/{org}/settings/apps/{app['slug']} and set {CLIENT_ID} "
                 f"({app['client_id']}) and {PRIVATE_KEY} yourself.")
    install = f"https://github.com/apps/{app['slug']}/installations/new"
    print(f"Stored {CLIENT_ID} and {PRIVATE_KEY} in {org}. Now install the app: {install}")
    webbrowser.open(install)


if __name__ == "__main__":
    main()
