"""Puts the signed iPhone build on a private install page, for a phone that is away from this Mac.

    make ios-publish          builds, then runs this with the built app

iOS installs an app from a web page (`itms-services`) when the page has HTTPS with a certificate it
trusts and the build is signed for that phone; a development profile that lists the phone is enough.
Tailscale Serve gives both the certificate and the privacy: only devices signed in to the owner's
tailnet reach the page. It is never public (`tailscale funnel` is what would do that; not used).

The files live outside the repository and a small server on 127.0.0.1 hands them to Tailscale, because
the Mac app of Tailscale cannot serve a folder. After a restart of the Mac, run it again. To stop:
`tailscale serve --https=8443 off`, and end the process named in `server.pid`.
"""

import functools
import html
import http.server
import json
import os
import pathlib
import plistlib
import re
import shutil
import socket
import subprocess
import sys
import time
import urllib.parse
import urllib.request

FOLDER = pathlib.Path.home() / "Library/Caches/MurmurBuild/ota"
LOCAL_PORT = 8743
# Not 443, so a page the owner may serve there later is left alone.
HTTPS_PORT = 8443


def run(*command: str) -> str:
    return subprocess.run(command, check=True, capture_output=True, text=True).stdout


def serve_files() -> None:
    class Handler(http.server.SimpleHTTPRequestHandler):
        extensions_map = {
            "": "application/octet-stream", ".html": "text/html; charset=utf-8", ".plist": "text/xml",
            ".png": "image/png",
        }

        def end_headers(self) -> None:
            self.send_header("Cache-Control", "no-store")
            self.send_header("Accept-Ranges", "bytes")
            super().end_headers()

        def list_directory(self, path):
            self.send_error(404)

        def send_head(self):
            # The rest of a file, so a phone whose download broke carries on instead of starting
            # over: on 2026-12-30 it began the same 84 MB again and again. One open-ended or closed
            # range is all the installer asks for; anything else gets the whole file.
            wanted = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
            path = self.translate_path(self.path)
            if not wanted or not os.path.isfile(path):
                return super().send_head()
            size = os.path.getsize(path)
            first = int(wanted[1])
            last = min(int(wanted[2]) if wanted[2] else size - 1, size - 1)
            if first > last:
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{size}")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return None
            file = open(path, "rb")
            file.seek(first)
            self.left = last - first + 1
            self.send_response(206)
            self.send_header("Content-Type", self.guess_type(path))
            self.send_header("Content-Range", f"bytes {first}-{last}/{size}")
            self.send_header("Content-Length", str(self.left))
            self.send_header("Last-Modified", self.date_time_string(os.path.getmtime(path)))
            self.end_headers()
            return file

        def copyfile(self, source, outputfile):
            left = self.__dict__.pop("left", None)
            if left is None:
                return super().copyfile(source, outputfile)
            while left > 0 and (chunk := source.read(min(left, 1 << 16))):
                outputfile.write(chunk)
                left -= len(chunk)

    handler = functools.partial(Handler, directory=str(FOLDER / "site"))
    http.server.ThreadingHTTPServer(("127.0.0.1", LOCAL_PORT), handler).serve_forever()


def start_server() -> None:
    with socket.socket() as probe:
        if probe.connect_ex(("127.0.0.1", LOCAL_PORT)) == 0:
            return
    with open(FOLDER / "server.log", "ab") as log:
        server = subprocess.Popen(
            [sys.executable, __file__, "--server"], stdin=subprocess.DEVNULL, stdout=log, stderr=log,
            start_new_session=True)
    (FOLDER / "server.pid").write_text(f"{server.pid}\n")
    time.sleep(1)


def publish(app: pathlib.Path) -> None:
    run("codesign", "--verify", "--deep", "--strict", str(app))
    info = plistlib.loads((app / "Info.plist").read_bytes())
    host = json.loads(run("tailscale", "status", "--json"))["Self"]["DNSName"].rstrip(".")
    base = f"https://{host}:{HTTPS_PORT}"
    stamp = time.strftime("%Y%m%d-%H%M%S")

    site = FOLDER / "site"
    site.mkdir(parents=True, exist_ok=True)
    payload = FOLDER / "pack" / "Payload"
    shutil.rmtree(FOLDER / "pack", ignore_errors=True)
    payload.mkdir(parents=True)
    run("ditto", str(app), str(payload / app.name))
    package = site / f"Murmur-{stamp}.ipa"
    run("ditto", "-c", "-k", "--keepParent", str(payload), str(package))
    shutil.rmtree(FOLDER / "pack")

    # A new name for each build, so neither Safari nor the installer reuses an old download.
    manifest = site / f"manifest-{stamp}.plist"
    manifest.write_bytes(plistlib.dumps({"items": [{
        "assets": [{"kind": "software-package", "url": f"{base}/{package.name}"}],
        "metadata": {
            "bundle-identifier": info["CFBundleIdentifier"], "bundle-version": info["CFBundleShortVersionString"],
            "kind": "software", "title": "Murmur",
        },
    }]}))
    install = "itms-services://?action=download-manifest&url=" + urllib.parse.quote(f"{base}/{manifest.name}", safe="")
    size = package.stat().st_size / 1e6
    page = site / "index.html.part"
    page.write_text(f"""<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light dark">
<title>Murmur for iPhone</title>
<style>body{{font:17px/1.5 -apple-system;max-width:30em;margin:3em auto;padding:0 1.25em}}
a{{display:block;padding:.9em;border-radius:14px;background:#8a5a14;color:#fff;text-align:center;font-weight:600;text-decoration:none}}</style>
<h1>Murmur</h1><p>Built {time.strftime("%-d %B at %H:%M")}, {size:.0f} MB, build {info["CFBundleVersion"]}</p>
<a href="{html.escape(install)}">Install</a>
<p>Afterwards, close the keyboard and open it again once.</p></html>
""")
    os.replace(page, site / "index.html")
    # Keep the last build too: a phone may still be downloading it.
    for pattern in ("Murmur-*.ipa", "manifest-*.plist"):
        for old in sorted(site.glob(pattern))[:-2]:
            old.unlink()

    start_server()
    run("tailscale", "serve", "--bg", f"--https={HTTPS_PORT}", f"http://127.0.0.1:{LOCAL_PORT}")
    # Read it back the way the phone will, certificate check included.
    for name in ("", manifest.name, package.name):
        request = urllib.request.Request(f"{base}/{name}", method="HEAD")
        with urllib.request.urlopen(request, timeout=60) as answer:
            print(answer.status, name or "page", answer.headers["Content-Length"], "bytes")
    print(f"Open on the iPhone, with Tailscale on: {base}/")


if __name__ == "__main__":
    if sys.argv[1:] == ["--server"]:
        serve_files()
    elif len(sys.argv) == 2:
        publish(pathlib.Path(sys.argv[1]))
    else:
        sys.exit(__doc__)
