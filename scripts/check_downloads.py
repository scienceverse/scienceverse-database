"""Check that each files.zip and parts.rds on pCloud can be opened.

pCloud can serve a damaged copy of a file while the checksum it records for
the file is right, and only a download finds this. The site build downloads
the crates, but nothing else ever downloads files.zip or parts.rds
(metacheck_downloads/<site>/<id>/). This script downloads each one, tests it
and deletes it again:

  files.zip   every file in the archive is read and compared with the
              checksum (CRC-32) the archive stores for it
  parts.rds   the file is decompressed whole (gzip, bzip2 and xz check their
              own checksums as they go) and must start with the header of
              R's saved data

The results are kept in a record (--record), by each file's pCloud hash, so a
file is tested once until it changes. Each run tests, in this order:

  1. the files that were damaged at their last test, again;
  2. the files that are new or changed since the record was started;
  3. the other files that were never tested, newest first, until --minutes
     have passed (a file under way is finished).

The files of 1 and 2 are always tested, whatever the time. A damaged file is
reported as a warning and in the run's summary, and the script then ends with
an error, so that the run is marked as failed. A file that could not be
downloaded is tried again at the next run, and is not reported as damaged.

Online (the GitHub Action, with the secrets PCLOUD_TOKEN and PCLOUD_HOST, as
build_index.py uses them):
    python scripts/check_downloads.py --record .download_checks/record.json

Locally, from the folder pCloud's drive shows as Applications/metacheck (the
files are read from the drive, not downloaded):
    python scripts/check_downloads.py --record record.json --local "P:/Applications/metacheck"
"""
import argparse
import bz2
import datetime
import email.utils
import gzip
import http.client
import json
import lzma
import os
import shutil
import sys
import tempfile
import time
import urllib.request
import zipfile
import zlib

from build_index import UA, pcloud_call

ROOT = "/metacheck_downloads"
NAMES = ("files.zip", "parts.rds")
CHUNK = 1 << 20


# ── the tests ─────────────────────────────────────────────────────────────────

def test_zip(path):
    """None if every file in the archive is whole, else what is wrong."""
    try:
        with zipfile.ZipFile(path) as z:
            bad = z.testzip()
        return f"the file {bad} in it is damaged" if bad else None
    except NotImplementedError as e:
        # a compression Python cannot read is not damage: no test was possible
        raise Untestable(str(e)) from None
    except (zipfile.BadZipFile, zlib.error, EOFError, OSError, ValueError) as e:
        return f"not a whole zip file ({e})"


def test_rds(path):
    """None if the file decompresses whole into R's saved data, else what is
    wrong. saveRDS() compresses with gzip unless told to use bzip2 or xz, or
    not to compress."""
    with open(path, "rb") as f:
        magic = f.read(6)
    opener = (gzip.open if magic[:2] == b"\x1f\x8b" else
              bz2.open if magic[:3] == b"BZh" else
              lzma.open if magic == b"\xfd7zXZ\x00" else open)
    try:
        with opener(path, "rb") as f:
            head = f.read(2)
            while f.read(CHUNK):
                pass
    except (OSError, EOFError, zlib.error, lzma.LZMAError, ValueError) as e:
        return f"cannot be decompressed whole ({e})"
    # the formats of serialize(): X (binary, which saveRDS writes), A (text), B
    if head not in (b"X\n", b"A\n", b"B\n"):
        return f"does not start with the header of R's saved data (it starts with {head!r})"
    return None


class Untestable(Exception):
    pass


def test_file(path, name):
    return test_zip(path) if name == "files.zip" else test_rds(path)


# ── the files ─────────────────────────────────────────────────────────────────

def when(modified):
    """pCloud's time of a file ("Thu, 19 Sep 2013 07:31:46 +0000") as an ISO time."""
    return email.utils.parsedate_to_datetime(modified).astimezone(datetime.timezone.utc).isoformat()


def pcloud_files():
    """Every files.zip and parts.rds under ROOT on pCloud: {path: (fileid,
    hash, size, modified)}."""
    meta = pcloud_call("listfolder", {"path": ROOT, "recursive": 1})["metadata"]
    out = {}

    def walk(item, path):
        for c in item.get("contents") or []:
            if c.get("isfolder"):
                walk(c, f"{path}/{c['name']}")
            elif c["name"] in NAMES:
                out[f"{path}/{c['name']}"] = (c["fileid"], str(c["hash"]), c["size"], when(c["modified"]))
    walk(meta, ROOT)
    return out


def local_files(base):
    """As pcloud_files(), from pCloud's drive: the file's own path stands for
    its fileid, and its size and time for its hash."""
    out = {}
    for d, _, files in os.walk(base + ROOT):
        for n in files:
            if n in NAMES:
                p = os.path.join(d, n)
                st = os.stat(p)
                rel = ROOT + p[len(base + ROOT):].replace(os.sep, "/")
                t = datetime.datetime.fromtimestamp(st.st_mtime, datetime.timezone.utc).isoformat()
                out[rel] = (p, f"{st.st_size}-{st.st_mtime_ns}", st.st_size, t)
    return out


def download(fileid, to, tries=3):
    """The file into `to`, read in pieces, so that a large file is never held
    whole in memory. A download that fails each time raises a RuntimeError."""
    for k in range(tries):
        try:
            link = pcloud_call("getfilelink", {"fileid": fileid})
            req = urllib.request.Request(f"https://{link['hosts'][0]}{link['path']}", headers={"User-Agent": UA})
            with urllib.request.urlopen(req, timeout=300) as r, open(to, "wb") as f:
                shutil.copyfileobj(r, f, CHUNK)
            return
        except (OSError, http.client.HTTPException, RuntimeError) as e:
            if k == tries - 1:
                raise RuntimeError(f"download failed ({e!r})") from None
            time.sleep(2 ** k)


# ── the record ────────────────────────────────────────────────────────────────

def read_record(path):
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    return {"started": now, "files": {}}


def write_record(record, path):
    # written whole or not at all, after each file, so that a run stopped
    # part-way keeps what it tested
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path + ".part", "w", encoding="utf-8") as f:
        json.dump(record, f, indent=0, sort_keys=True)
    os.replace(path + ".part", path)


def gb(n):
    return f"{n / 1e9:.1f} GB"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--record", required=True, help="the record of the tests (JSON), kept between runs")
    ap.add_argument("--minutes", type=float, default=60,
                    help="time for the files never tested (default 60)")
    ap.add_argument("--local", help="pCloud's drive (Applications/metacheck), instead of pCloud's API")
    a = ap.parse_args()

    record = read_record(a.record)
    done = record["files"]
    found = local_files(a.local) if a.local else pcloud_files()
    # a file pCloud no longer has leaves the record
    for p in [p for p in done if p not in found]:
        del done[p]

    damaged, changed, new, untested = [], [], [], []
    for p, (fileid, h, size, modified) in found.items():
        old = done.get(p)
        if old and old["hash"] == h:
            if not old["ok"]:
                damaged.append(p)
        elif old or modified > record["started"]:
            changed.append(p)
        else:
            untested.append(p)
    newest = lambda ps: sorted(ps, key=lambda p: found[p][3], reverse=True)
    always = newest(damaged) + newest(changed)
    untested = newest(untested)
    print(f"{len(found)} files on pCloud ({gb(sum(f[2] for f in found.values()))}), "
          f"{sum(1 for p, f in found.items() if done.get(p, {}).get('hash') == f[1])} tested before; "
          f"now {len(damaged)} damaged at their last test, {len(changed)} new or changed, "
          f"{len(untested)} never tested ({gb(sum(found[p][2] for p in untested))})", flush=True)

    start = time.monotonic()
    tested, read_bytes, failed, untestable = 0, 0, [], []
    tmp = tempfile.mkdtemp()
    try:
        for i, p in enumerate(always + untested):
            if i >= len(always) and time.monotonic() - start > a.minutes * 60:
                break
            fileid, h, size, modified = found[p]
            name = p.rsplit("/", 1)[1]
            if a.local:
                local = fileid
            else:
                local = os.path.join(tmp, name)
                try:
                    download(fileid, local)
                except RuntimeError as e:
                    failed.append(f"{p}: {e}")
                    print(f"{p}: {e}", file=sys.stderr, flush=True)
                    continue
            got = os.path.getsize(local)
            try:
                problem = (f"{got} bytes downloaded, while pCloud lists {size}" if got != size
                           else test_file(local, name))
            except Untestable as e:
                untestable.append(f"{p}: {e}")
                problem = None
            if not a.local:
                os.remove(local)
            tested += 1
            read_bytes += got
            now = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")
            done[p] = {"hash": h, "ok": problem is None, "tested": now}
            if problem:
                done[p]["problem"] = problem
            write_record(record, a.record)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    secs = time.monotonic() - start
    left = [p for p in untested if p not in done or done[p]["hash"] != found[p][1]]
    left_bytes = sum(found[p][2] for p in left)
    speed = read_bytes / secs if secs else 0
    print(f"{tested} files tested ({gb(read_bytes)}) in {secs / 60:.0f} minutes"
          + (f", {speed / 1e6:.0f} MB a second" if speed else "")
          + f"; {len(left)} never tested ({gb(left_bytes)})", flush=True)
    bad = sorted(p for p in found if done.get(p, {}).get("hash") == found[p][1] and not done[p]["ok"])
    report(bad, done, failed, untestable)
    if bad:
        sys.exit(1)


def report(bad, done, failed, untestable):
    """The damaged files, and those that could not be downloaded or tested, at
    the end of the output and, on GitHub, as warnings and in the run's summary.
    A damaged copy is repaired by writing the file to pCloud again, from a
    whole copy."""
    groups = [("damaged on pCloud", [f"{p}: {done[p]['problem']}" for p in bad]),
              ("not downloaded (tried again at the next run)", failed),
              ("not tested (a compression Python cannot read)", untestable)]
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    for title, msgs in groups:
        if not msgs:
            continue
        files = f"{len(msgs)} file{'' if len(msgs) == 1 else 's'} {title}"
        print(f"{files}:", flush=True)
        for msg in msgs:
            print(f"  {msg}", flush=True)
            if os.environ.get("GITHUB_ACTIONS"):
                # (a workflow command ends at a line break; % starts an escape)
                esc = msg.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
                print(f"::warning title={title.split(' (')[0].capitalize()}::{esc}", flush=True)
        if summary:
            with open(summary, "a", encoding="utf-8") as f:
                f.write(f"### {files}\n\n")
                f.write("".join(f"- `{m.replace('`', chr(39))}`\n" for m in msgs))


if __name__ == "__main__":
    main()
