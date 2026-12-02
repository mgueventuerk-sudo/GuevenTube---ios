#!/usr/bin/env python3
"""Lesbarer Abdeckungsbericht (Markdown) für CI.

  coverage_report.py core <codecov.json>        GuevenCore (llvm-cov-JSON von `swift test --show-codecov-path`)
  coverage_report.py app  <xccov-report.json>   App (`xccov view --report --json --files-for-target GuevenTube.app`)

Beide Modi: Gesamtwert, Tabelle je Datei (schlechteste zuerst). `core` nennt zusätzlich die ungedeckten Zeilen
der Dateien unter der Schwelle. Optionaler Mindestwert als 3. Argument (Prozent): Exit-Code 1 bei Unterschreitung.
"""
import json, sys

THRESHOLD_FILE = 90.0


def ranges(lines):
    out, start, prev = [], None, None
    for n in sorted(lines):
        if start is None: start = prev = n
        elif n == prev + 1: prev = n
        else: out.append((start, prev)); start = prev = n
    if start is not None: out.append((start, prev))
    return ", ".join(f"{a}" if a == b else f"{a}–{b}" for a, b in out)


def uncovered_lines(segments):
    """Zeilengenau wie llvm-cov: Zähler = Segment, das in die Zeile hineinreicht, oder das Maximum der dort beginnenden Regionen."""
    by_line = {}
    for s in segments: by_line.setdefault(s[0], []).append(s)
    if not by_line: return set()
    out, wrapped = set(), None
    for line in range(min(by_line), max(by_line) + 1):
        starts = [s for s in by_line.get(line, []) if s[3] and s[4] and not s[5]]
        count, mapped = None, False
        if wrapped is not None and wrapped[3]: count, mapped = wrapped[2], True
        for s in starts:
            count = s[2] if count is None else max(count, s[2]); mapped = True
        if mapped and count == 0: out.add(line)
        if by_line.get(line): wrapped = by_line[line][-1]
    return out


def core(path):
    d = json.load(open(path))["data"][0]
    files = [f for f in d["files"] if "/Sources/" in f["filename"]]
    rows = sorted((f["summary"]["lines"]["percent"], f["summary"]["lines"]["count"], f["filename"].split("/Sources/")[-1], f) for f in files)
    c = sum(f["summary"]["lines"]["covered"] for f in files); n = sum(f["summary"]["lines"]["count"] for f in files)
    pct = 100.0 * c / n if n else 0.0
    print(f"## GuevenCore: {pct:.1f} % Zeilen ({c}/{n})\n\n| % | Zeilen | Datei |\n|---:|---:|---|")
    for p, cnt, name, _ in rows: print(f"| {p:.0f} | {cnt} | {name} |")
    print(f"\n### Ungedeckte Zeilen (Dateien unter {THRESHOLD_FILE:.0f} %)\n")
    for p, cnt, name, f in rows:
        if p >= THRESHOLD_FILE: continue
        print(f"- **{name}** ({p:.0f} %): {ranges(uncovered_lines(f['segments'])) or '–'}")
    return pct


def app(path):
    data = json.load(open(path))
    targets = data if isinstance(data, list) else data.get("targets", [data])
    files = []
    for t in targets:
        files += t.get("files", [])
    files = [f for f in files if f.get("executableLines", 0) > 0]
    cov = sum(f["coveredLines"] for f in files); tot = sum(f["executableLines"] for f in files)
    pct = 100.0 * cov / tot if tot else 0.0
    print(f"## App (Unit-Tests): {pct:.1f} % Zeilen ({cov}/{tot})\n\n| % | Zeilen | Datei |\n|---:|---:|---|")
    for f in sorted(files, key=lambda f: (f["lineCoverage"], -f["executableLines"])):
        print(f"| {100 * f['lineCoverage']:.0f} | {f['executableLines']} | {f['path'].split('/GuevenTube/App/')[-1] if '/GuevenTube/App/' in f['path'] else f['path'].split('/')[-1]} |")
    print("\nNur Unit-Tests; die Oberflächentests laufen in eigenen Jobs und sind hier nicht eingerechnet.")
    return pct


if __name__ == "__main__":
    mode, path = sys.argv[1], sys.argv[2]
    pct = core(path) if mode == "core" else app(path)
    if len(sys.argv) > 3 and pct < float(sys.argv[3]):
        print(f"\n**Abdeckung {pct:.1f} % liegt unter dem Mindestwert {sys.argv[3]} %.**"); sys.exit(1)
