#!/usr/bin/env python3
"""nightresult.py LOG: what a night cost, from the lines that night.sh wrote on the tablet every 15 s (awake only: asleep it stands still).
Each stretch on battery from the screen's going dark to its coming back: how long, how much of it asleep, what the battery lost by its own counter, mW on average, the warmest
moment, and what the longest gap says. Lines with the cable in are left out, because then the counter goes up."""
import re
import sys
from datetime import datetime, timedelta

LINE = re.compile(r"(\d\d) (\d\d:\d\d:\d\d) (-?\d+) uAh of (\d+), (\d+) mV, (-?\d+) mA taken, \d+ ms ago \| (\w+)[^|]*\| (\d+) sleeps?, (\d+) s, (\d+) did not happen, (\d+) never got down.*?\"Temperature\" = (\d+).*'(AC|Battery) Power'")


def read(path):
    rows, skipped, month = [], 0, datetime(2027, 1, 1)
    for text in open(path, errors="replace"):
        m = LINE.search(text)
        if not m:
            skipped += bool(text.strip())
            continue
        day, clock, left, full, mv, _, screen, sleeps, slept, failed, never, heat, power = m.groups()
        at = month + timedelta(days=int(day) - 1) + timedelta(seconds=sum(int(v) * f for v, f in zip(clock.split(":"), (3600, 60, 1))))
        rows.append(dict(at=at, left=int(left), full=int(full), mv=int(mv), lit=screen == "lit", sleeps=int(sleeps), slept=int(slept), failed=int(failed), never=int(never),
                         heat=int(heat) / 100, battery=power == "Battery"))
    return rows, skipped


def stretches(rows):
    """Dark and on battery, from the line before the first dark one to the first lit one after it."""
    start = None
    for i, row in enumerate(rows):
        if start is None:
            if row["battery"] and not row["lit"]:
                start = max(i - 1, 0) if i and rows[i - 1]["battery"] else i
        elif row["lit"] or not row["battery"]:
            yield rows[start:i + row["battery"]]
            start = None
    if start is not None:
        yield rows[start:]


def spell(seconds):
    return f"{int(seconds) // 3600} h {int(seconds) % 3600 // 60:02d} min" if seconds >= 3600 else f"{int(seconds) // 60} min {int(seconds) % 60:02d} s"


def tell(part):
    a, b = part[0], part[-1]
    hours = (b["at"] - a["at"]).total_seconds() / 3600
    if hours < 1 / 30:
        return None
    lost, volts = a["left"] - b["left"], (a["mv"] + b["mv"]) / 2000
    mw = lost / 1000 * volts / hours
    gaps = sorted(((y["at"] - x["at"]).total_seconds() for x, y in zip(part, part[1:])), reverse=True)
    slept = b["slept"] - a["slept"]
    return (f"{a['at']:%H:%M} to {b['at']:%H:%M}, {spell(hours * 3600)}: asleep {spell(slept)} ({slept / hours / 36:.1f} %) in {b['sleeps'] - a['sleeps']} sleeps, "
            f"{b['failed'] - a['failed']} did not happen, {b['never'] - a['never']} never got down\n"
            f"   battery {a['left'] / a['full'] * 100:.1f} to {b['left'] / b['full'] * 100:.1f} %: {lost / 1000:.0f} mAh, {mw:.0f} mW on average, {lost / a['full'] * 100 / hours * 8:.1f} % in eight hours\n"
            f"   warmest {max(r['heat'] for r in part):.1f} °C; longest time without a line {spell(gaps[0]) if gaps else '-'}; {sum(g > 60 for g in gaps)} longer than a minute")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    rows, skipped = read(sys.argv[1])
    if not rows:
        raise SystemExit("no line of night.sh in it")
    print(f"{len(rows)} lines, {rows[0]['at']:%H:%M} to {rows[-1]['at']:%H:%M}" + (f", {skipped} not understood" if skipped else ""))
    told = [t for t in map(tell, stretches(rows)) if t]
    print("\n".join(told) if told else "no dark stretch on battery of two minutes or more")
