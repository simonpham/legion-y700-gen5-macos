"""curve.py FILE [FROM TO]   a curve of cablewatts.sh in few lines: runs of about the same power, with their begin, length and mean; FROM and TO (HH:MM:SS) only
that part, and then its mean as well. The first number of each line is taken, in mW.
curve.py asleep FILE...   one line a file: what it took while it really slept, over all stretches of 10 s and more below 300 mW without their first 3 and last
2 seconds. The sensor's steps are 30 mW wide, but it changes between two of them, so the mean is finer: "+-" is how far the means of 10 s lie apart, by the root
of their number. To compare two rows of sleeps."""
import sys

LOW, LEAST = 300, 10

def seconds(text):
    h, m, s = text.split(':')
    return int(h) * 3600 + int(m) * 60 + float(s)

def read(lines):
    """One mean for every whole second."""
    found = {}
    for line in lines:
        part = line.split()
        if len(part) > 1 and float(part[1]) >= 0:
            found.setdefault(int(seconds(part[0])), []).append(float(part[1]))
    return [(t, sum(v) / len(v)) for t, v in sorted(found.items())]

def runs(points):
    out = []
    for t, v in points:
        mean = out[-1][2] / out[-1][1] if out else 0
        if out and abs(v - mean) <= max(25, 0.18 * mean):
            out[-1][1] += 1
            out[-1][2] += v
        else:
            out.append([t, 1, v])
    return [(t, n, total / n) for t, n, total in out]

def asleep(points):
    """The seconds in which it slept."""
    found, now = [], []
    for t, v in points + [(None, LOW)]:
        if v < LOW and (not now or t == now[-1][0] + 1):
            now.append((t, v))
            continue
        if len(now) >= LEAST:
            found += [x for _, x in now[3:-2]]
        now = [(t, v)] if v < LOW else []
    return found

def told(values):
    tens = [sum(values[n:n + 10]) / 10 for n in range(0, len(values) - 9, 10)]
    mean = sum(values) / len(values)
    if len(tens) < 2:
        return '%.0f mW in %d s' % (mean, len(values))
    middle = sum(tens) / len(tens)
    apart = (sum((x - middle) ** 2 for x in tens) / (len(tens) - 1) / len(tens)) ** 0.5
    return '%.0f +- %.0f mW in %d s' % (mean, apart, len(values))

if __name__ == '__main__':
    if sys.argv[1] == 'asleep':
        for name in sys.argv[2:]:
            values = asleep(read(open(name)))
            print('%-40s %s' % (name.split('/')[-1], told(values) if values else 'never slept'))
        sys.exit()
    points = read(open(sys.argv[1]))
    part = len(sys.argv) > 3
    if part:
        begin, end = seconds(sys.argv[2]), seconds(sys.argv[3])
        points = [p for p in points if begin <= p[0] <= end]
    for t, n, mean in runs(points):
        print('%02d:%02d:%02d %5d s %6.0f mW' % (t // 3600, t // 60 % 60, t % 60, n, mean))
    if part and points:
        print('mean of %d s: %.0f mW' % (len(points), sum(v for _, v in points) / len(points)))
