#!/usr/bin/env python3
"""Read the PiP spike's log (Documents/pip-spike.log on the phone) and print what the report needs.

  spike-report.py pip-spike.log            timeline, then each stay in the background, then one block per MARK,
                                           then energy and battery per frame rate
  spike-report.py pip-spike.log --all      the timeline with every ping and pong too
  spike-report.py pip-spike.log --since 2026-12-02T13:17   leave out everything before that time

Pull the log from the phone first:
  xcrun devicectl device copy from --device <udid> --domain-type appDataContainer \
      --domain-identifier com.cauarati.NotchyPhone --source Documents/pip-spike.log --destination pip-spike.log
"""
import argparse
import datetime as dt
import re
import sys

NOISE = re.compile(r'^(link\tping|recv\tpong)')


def parse(path):
    rows = []
    with open(path, encoding='utf-8', errors='replace') as f:
        for raw in f:
            parts = raw.rstrip('\n').split('\t', 2)
            if len(parts) != 3:
                continue
            try:
                ts = dt.datetime.fromisoformat(parts[0].replace('Z', '+00:00'))
            except ValueError:
                continue
            rows.append((ts, parts[1], parts[2]))
    return rows


def hms(seconds):
    seconds = int(round(seconds))
    h, rest = divmod(seconds, 3600)
    m, s = divmod(rest, 60)
    return f'{h}:{m:02d}:{s:02d}' if h else f'{m}:{s:02d}'


def battery(msg):
    m = re.search(r'battery ([0-9.]+|\?) (\w+)', msg)
    if not m or m.group(1) == '?':
        return None, None
    return float(m.group(1)), m.group(2)


def fps_of(msg):
    m = re.search(r'PiP (\w+) (\d+)fps (ACTIVE|off)', msg)
    return (m.group(1), int(m.group(2)), m.group(3) == 'ACTIVE') if m else (None, None, False)


def field(msg, name, pattern=r'([^ ·]+)'):
    m = re.search(re.escape(name) + ' ' + pattern, msg)
    return m.group(1) if m else None


def milliwatts(msg):
    v = field(msg, 'energy', r'(\d+) mW')
    return int(v) if v else None


def canvas_draws(msg):
    """The Mochi canvases SwiftUI really drew that minute (the app's own steps are `frames`); None before the build that counts them."""
    m = re.search(r'draws ([^·]+) ·', msg)
    return None if not m else sum(int(n) for n in re.findall(r'(\d+)', m.group(1)))


def mean(xs):
    xs = [x for x in xs if x is not None]
    return sum(xs) / len(xs) if xs else None


def show(x, fmt='.0f'):
    return '?' if x is None else format(x, fmt)


def stays(rows):
    """[(start, end or None)] of the app in the background with the PiP window open."""
    out, app, pip, start = [], None, False, None
    for ts, cat, msg in rows:
        if cat == 'event' and msg.startswith('app → background'):
            app = 'background'
        elif cat == 'event' and (msg.startswith('app → foreground') or msg.startswith('app active')):
            app = 'foreground'
        elif cat == 'pip.kvo' and 'active = ' in msg:
            pip = 'active = true' in msg
        on = app == 'background' and pip
        if on and start is None:
            start = ts
        elif not on and start is not None:
            out.append((start, ts))
            start = None
    if start is not None:
        out.append((start, None))
    return out


def started_by(rows, start):
    asked = [r[0] for r in rows if r[1] == 'pip.start' and r[0] <= start]
    will = [r[0] for r in rows if r[1] == 'pip' and r[2].startswith('willStart') and r[0] <= start]
    return '?' if not will else 'button' if any(abs((will[-1] - a).total_seconds()) < 2 for a in asked) else 'by itself'


def background(rows):
    print('== Stays in the background with the window open ==')
    print('   start     how        length  longest silence  drops  approvals/notified  LA  verdict')
    for start, end in stays(rows):
        last = end or rows[-1][0]
        span = (last - start).total_seconds()
        if span < 20:
            continue
        inside = [r for r in rows if start <= r[0] <= last]
        gap, at = 0.0, start
        for a, b in zip(inside, inside[1:]):
            d = (b[0] - a[0]).total_seconds()
            if d > gap:
                gap, at = d, a[0]
        count = lambda c, p: sum(1 for r in inside if r[1] == c and r[2].startswith(p))
        print(f'   {start:%H:%M:%S}  {started_by(rows, start):<9}  {hms(span):>7}  {gap:5.0f} s at {at:%H:%M:%S}  '
              f'{count("link", "DOWN"):>5}  {count("recv", "APPROVAL"):>9} / {count("notify", "posted")}  '
              f'{count("LA", "updated"):>8}  {"SUSPENDED" if gap > 45 else "alive"}{"" if end else " (log ends here)"}')
    print()


def timeline(rows, everything):
    print('== Timeline (minutes from the first line) ==')
    t0 = rows[0][0]
    for ts, cat, msg in rows:
        if cat == 'tick':
            bat, state = battery(msg)
            mode, fps, active = fps_of(msg)
            line = (f'tick  bat {bat if bat is not None else "?"} {state or ""} · {show(milliwatts(msg))} mW · cpu {field(msg, "cpu")} % · '
                    f'app {field(msg, "app")} · PiP {"on" if active else "off"} {fps or ""}fps · '
                    f'frames {field(msg, "frames")} · link {field(msg, "link")} · lastPong {field(msg, "lastPong")} · '
                    f'LA {msg.split("LA ", 1)[1][:48] if "LA " in msg else "?"}')
            print(f'{(ts - t0).total_seconds() / 60:7.1f}  {ts:%H:%M:%S}  {line}')
            continue
        if not everything and NOISE.match(f'{cat}\t{msg}'):
            continue
        print(f'{(ts - t0).total_seconds() / 60:7.1f}  {ts:%H:%M:%S}  {cat:<10} {msg}')
    print()


def segments(rows):
    """Split at each MARK; the first segment runs from the log's start."""
    out, current, name = [], [], 'start'
    for row in rows:
        if row[1] == 'MARK':
            if current:
                out.append((name, current))
            name, current = row[2].split(' · ')[0], [row]
        else:
            current.append(row)
    if current:
        out.append((name, current))
    return out


def link_uptime(rows, start, end, up_at_start):
    """Seconds up between start and end, from the UP/DOWN lines."""
    up, since, total = up_at_start, start, 0.0
    for ts, cat, msg in rows:
        if cat != 'link' or not (msg.startswith('UP') or msg.startswith('DOWN')):
            continue
        if up:
            total += (ts - since).total_seconds()
        up, since = msg.startswith('UP'), ts
    if up:
        total += (end - since).total_seconds()
    return total, up


def summary(rows):
    print('== Per mark ==')
    up = False
    for name, seg in segments(rows):
        start, end = seg[0][0], seg[-1][0]
        span = (end - start).total_seconds()
        if span < 1:
            continue
        upt, up_after = link_uptime(seg, start, end, up)
        ticks = [r for r in seg if r[1] == 'tick']
        cats = lambda c, p='': [r for r in seg if r[1] == c and r[2].startswith(p)]
        gaps = [int(re.match(r'(\d+)', r[2]).group(1)) for r in cats('gap')]
        bats = [(r[0], *battery(r[2])) for r in ticks if battery(r[2])[0] is not None]
        cpu = [float(field(r[2], 'cpu')) for r in ticks if field(r[2], 'cpu')]
        frames = [int(field(r[2], 'frames')) for r in ticks if field(r[2], 'frames')]
        pongs = [r for r in seg if r[1] == 'recv' and r[2].startswith('pong')]
        apps = sorted({field(r[2], 'app') for r in ticks if field(r[2], 'app')})
        pip = sorted({' '.join(str(x) for x in fps_of(r[2])) for r in ticks})
        print(f'-- {name}  ({start:%H:%M:%S} → {end:%H:%M:%S}, {hms(span)})')
        print(f'   link up {upt / span * 100:5.1f} % of the time · drops {len(cats("link", "DOWN"))} · '
              f'reconnects {len(cats("link", "UP"))} · pongs {len(pongs)} '
              f'(expected ~{int(span // 20)}) · grace {len(cats("grace"))} lines')
        print(f'   suspended gaps {len(gaps)} totalling {hms(sum(gaps))} · ticks {len(ticks)} '
              f'(expected ~{int(span // 60)}) · app {", ".join(apps) or "-"}')
        print(f'   PiP {"; ".join(pip) or "-"} · pip events: '
              + ', '.join(r[2][:40] for r in seg if r[1] == 'pip.kvo' or r[1] == 'pip')[:300])
        if frames:
            print(f'   frames/min avg {sum(frames) / len(frames):.0f} (≈ {sum(frames) / len(frames) / 60:.1f} fps drawn) · '
                  f'cpu avg {sum(cpu) / max(len(cpu), 1):.1f} % max {max(cpu, default=0):.1f} %')
        print(f'   approvals {len(cats("recv", "APPROVAL"))} · notifications posted '
              f'{len([r for r in seg if r[1] == "notify" and r[2].startswith("posted")])} · '
              f'LA updates {len(cats("LA", "updated"))} · LA failures {len([r for r in seg if r[1] == "LA" and "FAILED" in r[2]])}')
        if len(bats) >= 2:
            (t1, b1, s1), (t2, b2, s2) = bats[0], bats[-1]
            hours = (t2 - t1).total_seconds() / 3600
            rate = (b1 - b2) * 100 / hours if hours > 0 else 0
            print(f'   battery {b1:.2f} ({s1}) → {b2:.2f} ({s2}) over {hms((t2 - t1).total_seconds())}'
                  + (f' = {rate:.1f} %/h' if s1 == s2 == 'unplugged' else ' (not unplugged throughout)'))
        up = up_after
    print()


def energy_by_fps(rows):
    """The app's own energy, CPU and frames per PiP state: whole minutes only (the tick after a change is mixed)."""
    print('== What the app itself costs, per PiP state (energy the kernel bills to the process) ==')
    groups, previous = {}, None
    for ts, cat, msg in rows:
        if cat in ('pip.ladder', 'pip.fps', 'pip.mode', 'scene', 'pip.audio', 'gap'):
            previous = None
        if cat != 'tick':
            continue
        mode, fps, active = fps_of(msg)
        key = (field(msg, 'app'), mode, fps, active, '+silent' in msg)
        if key == previous:
            groups.setdefault(key, []).append(msg)
        previous = key
    for (app, mode, fps, active, silent), msgs in sorted(groups.items(), key=lambda kv: str(kv[0])):
        print(f'   app {app:<10} {mode} {fps:>2} fps PiP {"on " if active else "off"}{" +silent" if silent else ""}: '
              f'{show(mean([milliwatts(m) for m in msgs]))} mW · cpu {show(mean([float(field(m, "cpu")) for m in msgs if field(m, "cpu")]), ".1f")} % · '
              f'{show(mean([int(field(m, "frames")) / 60 for m in msgs if field(m, "frames")]), ".1f")} app steps/s · '
              f'{show(mean([canvas_draws(m) / 60 for m in msgs if canvas_draws(m) is not None]), ".1f")} canvas draws/s · {len(msgs)} full minutes')
    print()


def battery_by_fps(rows):
    """Consecutive unplugged ticks with the same PiP state, as runs; drain from a least-squares slope."""
    print('== Battery by PiP state (unplugged ticks only) ==')
    runs, current, key = [], [], None
    for ts, cat, msg in rows:
        if cat != 'tick':
            continue
        level, state = battery(msg)
        mode, fps, active = fps_of(msg)
        k = (mode, fps, active, field(msg, 'app'))
        if level is None or state != 'unplugged':
            if current:
                runs.append((key, current))
            current, key = [], None
            continue
        if k != key and current:
            runs.append((key, current))
            current = []
        key = k
        current.append((ts, level))
    if current:
        runs.append((key, current))
    for (mode, fps, active, app), pts in runs:
        if len(pts) < 3:
            continue
        t0 = pts[0][0]
        xs = [(t - t0).total_seconds() / 3600 for t, _ in pts]
        ys = [lvl * 100 for _, lvl in pts]
        n, mx, my = len(xs), sum(xs) / len(xs), sum(ys) / len(ys)
        sxx = sum((x - mx) ** 2 for x in xs)
        slope = sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / sxx if sxx else 0
        steps = sorted({round(y, 1) for y in ys}, reverse=True)
        print(f'   {mode} {fps} fps PiP {"on" if active else "off"} · app {app} · {hms(xs[-1] * 3600)} · '
              f'{ys[0]:.0f} → {ys[-1]:.0f} % · slope {-slope:.1f} %/h · levels seen {steps[:8]}')
    print()


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument('log')
    p.add_argument('--all', action='store_true', help='keep every ping and pong in the timeline')
    p.add_argument('--no-timeline', action='store_true')
    p.add_argument('--since', help='a time like 2026-12-02T13:17: skip everything before it')
    args = p.parse_args()
    rows = parse(args.log)
    if args.since:
        at = dt.datetime.fromisoformat(args.since).astimezone()
        rows = [r for r in rows if r[0] >= at]
    if not rows:
        sys.exit('No lines in that log.')
    if not args.no_timeline:
        timeline(rows, args.all)
    background(rows)
    if any(r[1] == 'MARK' for r in rows):
        summary(rows)
    energy_by_fps(rows)
    battery_by_fps(rows)


if __name__ == '__main__':
    main()
