"""Builds public/photos.json: which wiki photo shows which cache, extract, transit or switch on the app's maps.

The Escape from Tarkov Wiki's interactive maps have a photo for these places, but use their own map pictures and
coordinates. This lines each wiki map up with the game's coordinates (extracts by name first, then caches by position)
and saves only the photos' file names. The app loads the photos from the wiki when a marker is opened.

Run after a patch that moves caches or extracts, once build-data.ps1 is done: pip install numpy scipy, then
python scripts/build-photos.py. Read what it prints: a cache it isn't sure of is left without a photo.
"""
import collections, json, os, re, urllib.parse, urllib.request
import numpy as np
from scipy.interpolate import RBFInterpolator
from scipy.optimize import linear_sum_assignment
from scipy.spatial.distance import cdist

PUBLIC = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'public')
API = 'https://escapefromtarkov.fandom.com/api.php?'
# extracts the wiki and the game data name differently
ALIAS = {'UN Roadblock North': 'Northern UN Roadblock', 'UN Roadblock South': 'UN Roadblock'}
# two caches along the same wall that the automatic matching mixes up, set from their order: file -> (x, z)
BY_HAND = {'CustomsIMNewCache18.png': (504.6, 131.8), 'CustomsIMHill2Cache.png': (522.9, 117)}


def wiki_map(name):
    q = dict(action='query', prop='revisions', rvprop='content', rvslots='main', titles='Map:' + name, format='json', formatversion=2)
    req = urllib.request.Request(API + urllib.parse.urlencode(q), headers={'User-Agent': 'Mozilla/5.0'})
    page = json.load(urllib.request.urlopen(req, timeout=60))['query']['pages'][0]
    if 'revisions' not in page:
        return []
    m = json.loads(page['revisions'][0]['slots']['main']['content'])
    cat = {c['id']: c['name'].strip() for c in m['categories']}
    out = []
    for k in m['markers']:
        f = re.findall(r'\[\[File:([^|\]]+)', k['popup'].get('description') or '')
        if f:
            out.append((cat[k['categoryId']], k['popup']['title'].strip(), k['position'], f[0].strip()))
    return out


def norm(s):
    return re.sub(r'[^a-z0-9]', '', re.sub(r'\(.*?\)', '', s.lower()))


def poly(p, deg):
    x, y = p[:, 0] / 500, p[:, 1] / 500
    c = [np.ones(len(p)), x, y]
    return np.stack(c + ([x * x, x * y, y * y] if deg == 2 else []), 1)


def fit(a, b, deg):
    k = np.linalg.lstsq(poly(a, deg), b, rcond=None)[0]
    return lambda p: poly(p, deg) @ k


def match_caches(ours, wiki, known):
    """ours: [(kind, x, z)], wiki: [(kind, x, y, file)], known: extracts as (game point, wiki point)."""
    g, w = (np.array(v, float) for v in zip(*known))
    f = fit(g, w, 1)
    for _ in range(3):  # drop extracts that are far off (the same name used for two places, say)
        r = np.linalg.norm(f(g) - w, axis=1)
        ok = r <= np.median(r) * 2.5 + 1
        f = fit(g[ok], w[ok], 1)
    g, w = g[ok], w[ok]
    o = np.array([[0, 0], [100, 0], [0, 100]], float)
    q = f(o)
    scale = np.sqrt(abs(np.linalg.det(np.stack([q[1] - q[0], q[2] - q[0]])))) / 100  # wiki pixels per metre
    X, Y = np.array([c[1:3] for c in ours], float), np.array([c[1:3] for c in wiki], float)
    for c in wiki:  # a cache matched by hand can only go with its own photo
        assert c[3] not in BY_HAND or any(o[1:3] == BY_HAND[c[3]] for o in ours), f'{c[3]}: that cache moved, check BY_HAND'
    hand = lambda a, b: (BY_HAND[b[3]] != a[1:3]) if b[3] in BY_HAND else a[1:3] in BY_HAND.values()
    other = np.array([[a[0] != b[0] or hand(a, b) for b in wiki] for a in ours]) * 1e6

    def pair(f, cap):
        d = cdist(f(X), Y)
        i, k = linear_sum_assignment(np.minimum(d, cap * scale) + other)
        return i, k, d[i, k] / scale
    for deg in (1, 2):
        for _ in range(20):
            i, k, e = pair(f, 60)
            good = e < max(5, np.median(e) * 3)
            f = fit(np.vstack([X[i][good], g]), np.vstack([Y[k][good], w]), deg)
    # Some wiki maps are drawn at an angle, so bend the fit to the caches already matched and let it grow outwards.
    for n in range(40):
        i, k, e = pair(f, 80)
        good = e < min(25, 6 + n / 2)
        f = RBFInterpolator(np.vstack([X[i][good], g]), np.vstack([Y[k][good], w]), kernel='thin_plate_spline', smoothing=SMOOTH)
    # Check each pair with a fit that hasn't seen it: its own photo must be the nearest one.
    sure, unsure = [], []
    for n in range(len(i)):
        m = np.arange(len(i)) != n
        p = RBFInterpolator(np.vstack([X[i][m & good], g]), np.vstack([Y[k][m & good], w]), kernel='thin_plate_spline', smoothing=SMOOTH)(X[[i[n]]])[0]
        d = np.linalg.norm(Y - p, axis=1) / scale + other[i[n]]
        rest = np.delete(d, k[n]).min() if len(d) > 1 else 1e6
        (sure if d[k[n]] < rest else unsure).append((ours[i[n]], wiki[k[n]], round(float(d[k[n]]), 1), round(float(rest), 1)))
    return sure, unsure


SMOOTH = 1.0


def main():
    with open(os.path.join(PUBLIC, 'data.json'), encoding='utf-8-sig') as f:
        data = json.load(f)
    out = {}
    for md in data['mapData']:
        wiki = wiki_map(md['n'])
        if not wiki:
            continue
        extracts, caches_out, known = [], [], []
        by_name = collections.defaultdict(set)
        for e in md['ex']:
            by_name[norm(e[0])].add(tuple(e[2:4]))
        files = collections.defaultdict(list)
        for cat, title, pos, file in wiki:
            n = norm(ALIAS.get(title, title))
            if cat in ('PMC', 'Scav') and n in by_name:
                files[n].append(file)
                if len(by_name[n]) == 1:
                    known.append((next(iter(by_name[n])), pos))
        # PMC and Scav markers of one extract can sit a little apart, and share its photo
        named = {p: files[n][0] for n, ps in by_name.items() if files.get(n) for p in ps}
        extracts += [[*p, f] for p, f in named.items()]
        transits = {norm(t): f for cat, t, _, f in wiki if cat == 'Transit'}
        extracts += [[*e[1:3], transits[norm(e[0])]] for e in md['trn'] if norm(e[0]) in transits]
        left = sorted({e[0] for e in md['ex'] if tuple(e[2:4]) not in named})
        kind = lambda n: 'G' if n.lower().startswith('ground') else 'B'
        ours = [(kind(md['ct'][c[0]]), c[1], c[2]) for c in md['lc'] if re.search('cache', md['ct'][c[0]], re.I)]
        caches = [(kind(t), *pos, f) for cat, t, pos, f in wiki if cat == 'Cache']
        note = ''
        if ours and caches and len(known) >= 4:
            sure, unsure = match_caches(ours, caches, known)
            caches_out += [[o[1], o[2], w[3]] for o, w, *_ in sure]
            note = f'; caches {len(sure)} of {len(ours)}' + ''.join(f'\n    not sure: {u}' for u in unsure)
        print(f"{md['n']}: extracts {len(named)}, without a photo: {', '.join(left) or 'none'}{note}")
        out[md['id']] = {'e': sorted(extracts), 'c': sorted(caches_out)}
    with open(os.path.join(PUBLIC, 'photos.json'), 'w', encoding='utf-8', newline='\n') as f:
        json.dump(out, f, ensure_ascii=False, separators=(',', ':'))


if __name__ == '__main__':
    main()
