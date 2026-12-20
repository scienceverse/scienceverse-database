"""Write the missing code.jsonl.gz files on pCloud, before the site is built.

Every study under /metacheck_downloads on pCloud (the report sites' preprints,
the corpus runs, the metacheck server's jobs with database=true) has its
files in files.zip, under downloaded/, beside its ro-crate-metadata.json. The
site's code search reads code.jsonl.gz beside the crate (scripts/extract_code.py
describes it). This script finds each study whose code.jsonl.gz is missing or
older than its files.zip, downloads the zip, writes code.jsonl.gz with
extract_code.py's own functions, and uploads it beside the zip. A study with no
code files gets an empty code.jsonl.gz, so it is not looked at again.

Run every night by .github/workflows/site.yml, before build_index.py, so the
code written tonight is in tonight's site. It stops starting new studies after
--minutes (default 30), so the build keeps its time; the studies left over are
done the next night. A study that fails (a damaged zip, pCloud not answering)
is reported and tried again the next night.

Needs PCLOUD_TOKEN and PCLOUD_HOST (the key whose root is Applications/metacheck).

Usage:
    python scripts/pcloud_code.py [--minutes 30] [--dry-run]
"""
import argparse
import email.utils
import http.client
import json
import os
import sys
import tempfile
import time
import urllib.parse
import urllib.request
import uuid
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from extract_code import records, write  # noqa: E402

ROOT = "/metacheck_downloads"
CRATE = "ro-crate-metadata.json"
ZIP = "files.zip"
CODE = "code.jsonl.gz"
PREFIX = "downloaded/"
UA = "scienceverse-database-code/1.0"


def pcloud_call(method, params, body=None, headers=None, timeout=120, tries=3):
    # the key goes in the address, which is never printed
    url = (f"https://{os.environ['PCLOUD_HOST']}/{method}?"
           + urllib.parse.urlencode(dict(params, access_token=os.environ["PCLOUD_TOKEN"])))
    for k in range(tries):
        try:
            req = urllib.request.Request(url, data=body, headers=dict(headers or {}, **{"User-Agent": UA}),
                                         method="POST" if body is not None else "GET")
            with urllib.request.urlopen(req, timeout=timeout) as r:
                res = json.load(r)
            if res.get("result") != 0:
                raise RuntimeError(f"{method}: pCloud answered {res.get('result')} {res.get('error')}")
            return res
        # (http.client's errors, such as an answer cut off part-way, are not OSErrors)
        except (OSError, ValueError, http.client.HTTPException) as e:
            if k == tries - 1:
                raise RuntimeError(f"{method}: {e}") from None
            time.sleep(2 ** k)


def when(item):
    """A file's modification time on pCloud, in seconds."""
    return email.utils.parsedate_to_datetime(item["modified"]).timestamp()


def studies_to_do():
    """(folder, files.zip's fileid, its size) of each study whose code.jsonl.gz
    is missing or older than its files.zip, the smallest zips first."""
    meta = pcloud_call("listfolder", {"path": ROOT, "recursive": 1})["metadata"]
    todo = []

    def walk(item, path):
        files = {c["name"]: c for c in item.get("contents") or [] if not c.get("isfolder")}
        if CRATE in files and ZIP in files:
            z, code = files[ZIP], files.get(CODE)
            if code is None or when(code) < when(z):
                todo.append((path, z["fileid"], z.get("size", 0)))
        for c in item.get("contents") or []:
            if c.get("isfolder"):
                walk(c, f"{path}/{c['name']}")

    walk(meta, ROOT)
    return sorted(todo, key=lambda t: t[2])


def download(fileid, path):
    link = pcloud_call("getfilelink", {"fileid": fileid})
    req = urllib.request.Request(f"https://{link['hosts'][0]}{link['path']}", headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=1800) as r, open(path, "wb") as f:
        while chunk := r.read(1 << 20):
            f.write(chunk)


def upload(folder, path, name):
    boundary = uuid.uuid4().hex
    with open(path, "rb") as f:
        data = f.read()
    body = (f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="{name}"\r\n'
            "Content-Type: application/octet-stream\r\n\r\n").encode() + data + f"\r\n--{boundary}--\r\n".encode()
    pcloud_call("uploadfile", {"path": folder, "nopartial": 1}, body,
                {"Content-Type": f"multipart/form-data; boundary={boundary}"}, timeout=600)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--minutes", type=float, default=30, help="start no new study after this many minutes")
    ap.add_argument("--dry-run", action="store_true", help="only list the studies that need a code.jsonl.gz")
    a = ap.parse_args()
    todo = studies_to_do()
    print(f"{len(todo)} studies need a code.jsonl.gz ({sum(t[2] for t in todo) / 1e9:.1f} GB of files.zip)", flush=True)
    if a.dry_run:
        for folder, _, size in todo:
            print(f"  {folder} ({size / 1e6:.1f} MB)")
        return
    t0 = time.time()
    done = failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        zpath, cpath = os.path.join(tmp, ZIP), os.path.join(tmp, CODE)
        for folder, fileid, size in todo:
            if time.time() - t0 > a.minutes * 60:
                print(f"time is up: {len(todo) - done - failed} studies left for the next run", flush=True)
                break
            try:
                download(fileid, zpath)
                n, _ = write(cpath, records(zipfile.ZipFile(zpath), PREFIX, ""))
                upload(folder, cpath, CODE)
                done += 1
                print(f"{folder}: {n} code files", flush=True)
            except (zipfile.BadZipFile, OSError, RuntimeError, ValueError, http.client.HTTPException) as e:
                failed += 1
                print(f"::warning title=code.jsonl.gz not written::{folder}: {e}"
                      if os.environ.get("GITHUB_ACTIONS") else f"{folder}: not written: {e}", flush=True)
            finally:
                for p in (zpath, cpath):
                    if os.path.exists(p):
                        os.remove(p)
    print(f"done: {done} written, {failed} failed, {time.time() - t0:.0f} s", flush=True)


if __name__ == "__main__":
    main()
