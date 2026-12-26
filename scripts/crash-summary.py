#!/usr/bin/env python3
"""Summarize macOS crash reports (.ips) for Simple Music Player.

Reads ~/Library/Logs/DiagnosticReports/<process>-*.ips. Each file is one JSON header line followed by a JSON body.

  scripts/crash-summary.py                    one block per crash: exception, build, faulting-thread frames
  scripts/crash-summary.py --sig              compact signatures (app/SwiftUI/split-view frames) to group crash classes
  scripts/crash-summary.py --full             also the last-exception backtrace (repeats collapsed), asi and crashInfo
  scripts/crash-summary.py --count            only the number of matching reports (regression gate: expect 0)
  scripts/crash-summary.py --since 2026-12-26-170000    reports whose file-name stamp is at or after this one
  scripts/crash-summary.py --since 90m        reports modified in the last 90 minutes (also Nh, Nd)
  scripts/crash-summary.py PATH.ips ...       specific reports (names are resolved against --dir)

The "build:" line names the derived-data folder the crashing binary came from (e.g. /tmp/smp-dd-stab), so crashes
from other sessions' builds can be told apart. Reports redact /tmp paths, so the binary's UUID (header slice_uuid)
is matched against the apps currently built under --builds; "not a current build" means it was rebuilt since.
"""
import argparse
import glob
import json
import os
import re
import subprocess
import sys
import time

KEY_IMAGES = ("Simple", "SwiftUI")
KEY_SYMBOLS = ("SplitView", "Constraint", "EnvironmentValues", "dispatch_assert_queue", "swift_task_isCurrentExecutor")


def load(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        header = json.loads(f.readline())
        body = json.loads(f.read() or "{}")
    return header, body


def frame_text(frame, images):
    index = frame.get("imageIndex")
    image = images[index]["name"] if index is not None and index < len(images) and "name" in images[index] else "?"
    symbol = frame.get("symbol") or f"+{frame.get('imageOffset', '?')}"
    return image, symbol


def collapsed(frames, images):
    """(image, symbol, repeat count) with consecutive identical frames folded (constraint loops recurse a lot)."""
    out = []
    for frame in frames:
        image, symbol = frame_text(frame, images)
        if out and out[-1][0] == image and out[-1][1] == symbol:
            out[-1][2] += 1
        else:
            out.append([image, symbol, 1])
    return out


def faulting_frames(body):
    threads = body.get("threads") or []
    index = body.get("faultingThread", 0)
    return threads[index] if index < len(threads) else {}


def build_uuids(patterns):
    """Main-binary UUID (lowercase) → derived-data folder, for every app currently built under the patterns."""
    found = {}
    for pattern in patterns:
        for app in glob.glob(os.path.expanduser(pattern)):
            binary = os.path.join(app, "Contents", "MacOS", os.path.basename(app)[:-len(".app")])
            try:
                out = subprocess.run(["dwarfdump", "--uuid", binary], capture_output=True, text=True, timeout=20).stdout
            except (OSError, subprocess.SubprocessError):
                continue
            for uuid in re.findall(r"UUID: ([0-9A-Fa-f-]{36})", out):
                found[uuid.lower()] = app.split("/Build/Products/")[0]
    return found


def build_of(header, body, uuids):
    known = uuids.get((header.get("slice_uuid") or "").lower())
    if known:
        return known
    proc = body.get("procPath", "")
    if "/Build/" in proc:
        return proc.split("/Build/")[0]
    return f"not a current build ({proc.split('.app/')[0]}.app, uuid {header.get('slice_uuid', '?')})"


def summary(path, header, body, uuids, frames_limit, full):
    images = body.get("usedImages", [])
    exc = body.get("exception", {})
    term = body.get("termination", {})
    thread = faulting_frames(body)
    print("=" * 100)
    print(os.path.basename(path), "|", header.get("timestamp", ""), "|", exc.get("type"), exc.get("signal"),
          "|", (term.get("indicator") or "")[:80])
    print("  build:", build_of(header, body, uuids), "| version:", header.get("app_version", "?"))
    print("  thread:", body.get("faultingThread", 0), thread.get("queue", ""),
          "| asi:", json.dumps(body.get("asi", {}))[:300])
    for n, (image, symbol, count) in enumerate(collapsed(thread.get("frames", []), images)[:frames_limit]):
        print(f"    {n:2d} {image[:28]:28s} {symbol[:150]}" + (f"  ×{count}" if count > 1 else ""))
    if full:
        backtrace = body.get("lastExceptionBacktrace")
        if backtrace:
            print("  lastExceptionBacktrace:")
            for image, symbol, count in collapsed(backtrace, images):
                print(f"    {image[:20]:20s} {symbol[:150]}" + (f"  ×{count}" if count > 1 else ""))
        for key in ("crashInfo", "ktriageinfo"):
            if key in body:
                print(f"  {key}:", json.dumps(body[key])[:600])


def signature(path, header, body, uuids, width=7):
    """The distinct app/SwiftUI/layout frames that identify a crash class, from the exception backtrace if any."""
    images = body.get("usedImages", [])
    frames = body.get("lastExceptionBacktrace") or faulting_frames(body).get("frames", [])
    key = []
    for image, symbol, _ in collapsed(frames, images):
        line = f"{image[:10]}:{symbol[:90]}"
        if (image.startswith(KEY_IMAGES) or any(s in symbol for s in KEY_SYMBOLS)) and line not in key:
            key.append(line)
    print(os.path.basename(path), "|", build_of(header, body, uuids))
    for line in key[:width]:
        print("     ", line)
    return tuple(key[:width])


def label(key):
    """The most telling frame of a signature: the first app frame, else the first SwiftUI frame."""
    for prefix in ("Simple", "SwiftUI"):
        for line in key:
            if line.startswith(prefix):
                return line
    return key[0] if key else "(no app/SwiftUI frames)"


def stamp_of(path):
    match = re.search(r"(\d{4}-\d{2}-\d{2}-\d{6})", os.path.basename(path))
    return match.group(1) if match else ""


def select(args):
    if args.paths:
        return [p if os.path.exists(p) else os.path.join(args.dir, p) for p in args.paths]
    paths = sorted(glob.glob(os.path.join(args.dir, f"{glob.escape(args.process)}-*.ips")), key=stamp_of)
    if args.since:
        relative = re.fullmatch(r"(\d+)([mhd])", args.since)
        if relative:
            cutoff = time.time() - int(relative.group(1)) * {"m": 60, "h": 3600, "d": 86400}[relative.group(2)]
            paths = [p for p in paths if os.path.getmtime(p) >= cutoff]
        else:
            paths = [p for p in paths if stamp_of(p) >= args.since]
    return paths


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("paths", nargs="*", help="specific .ips files (default: all for --process in --dir)")
    parser.add_argument("--dir", default=os.path.expanduser("~/Library/Logs/DiagnosticReports"))
    parser.add_argument("--process", default="Simple Music Player")
    parser.add_argument("--builds", nargs="*", help="app bundle globs used to attribute reports to builds",
                        default=[f"/tmp/smp-dd-*/Build/Products/*/{name}.app" for name in ["Simple Music Player"]]
                        + [os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "build", "DerivedData",
                                        "Build", "Products", "*", "Simple Music Player.app"),
                           "~/Library/Developer/Xcode/DerivedData/SimpleMusicPlayer-*/Build/Products/*/Simple Music Player.app"])
    parser.add_argument("--since", help="YYYY-MM-DD-HHMMSS (file-name stamp) or Nm / Nh / Nd (modification time)")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--sig", action="store_true", help="compact signatures, grouped at the end")
    mode.add_argument("--count", action="store_true", help="print only the number of reports")
    mode.add_argument("--full", action="store_true", help="include the last-exception backtrace")
    parser.add_argument("--frames", type=int, default=16, help="faulting-thread frames to show (default 16)")
    args = parser.parse_args()

    paths = select(args)
    if args.count:
        print(len(paths))
        return 0
    if not paths:
        print(f"No {args.process} crash reports" + (f" since {args.since}" if args.since else "") + f" in {args.dir}.")
        return 0
    uuids = build_uuids(args.builds)
    groups = {}
    for path in paths:
        try:
            header, body = load(path)
        except (OSError, ValueError) as error:
            print(f"{os.path.basename(path)}: unreadable ({error})", file=sys.stderr)
            continue
        if args.sig:
            groups.setdefault(signature(path, header, body, uuids), []).append(os.path.basename(path))
        else:
            summary(path, header, body, uuids, args.frames, args.full)
    if args.sig:
        print("=" * 100)
        print(f"{len(paths)} reports, {len(groups)} distinct signatures:")
        for key, names in sorted(groups.items(), key=lambda item: -len(item[1])):
            print(f"  {len(names):3d} × {label(key)}   (e.g. {names[-1]})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
