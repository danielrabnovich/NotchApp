#!/usr/bin/env python3
"""Makes the globe card's data from Natural Earth (public domain, naturalearthdata.com):
Resources/Places.tsv (cities: name, country, latitude, longitude, people, time zone, other names) and
the land dots in Sources/NotchKit/LandDots.swift. Run from the repo, with a folder to keep the downloads in:

    python3 scripts/build-places.py <folder>
"""
import base64, json, math, os, sys, urllib.request

SOURCE = "https://raw.githubusercontent.com/nvkelso/natural-earth-vector/master/geojson/"
STEP = 1.6  # degrees between dots; LandDots.step has to match

folder = sys.argv[1] if len(sys.argv) > 1 else sys.exit(__doc__)
root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")


def load(name):
    path = os.path.join(folder, name)
    if not os.path.exists(path):
        urllib.request.urlretrieve(SOURCE + name, path)
    with open(path) as f:
        return json.load(f)["features"]


def rings(name, keep=lambda p: True):
    out = []
    for feature in load(name):
        if not keep(feature["properties"]):
            continue
        g = feature["geometry"]
        for polygon in [g["coordinates"]] if g["type"] == "Polygon" else g["coordinates"]:
            out += polygon
    return out


def crossings(rings, lat):
    """Where the parallel crosses the outlines, west to east: land is between each pair."""
    xs = []
    for ring in rings:
        for (x1, y1, *_), (x2, y2, *_) in zip(ring, ring[1:]):
            if (y1 > lat) != (y2 > lat):
                xs.append(x1 + (lat - y1) / (y2 - y1) * (x2 - x1))
    return sorted(xs)


def inside(xs, lon):
    return sum(x < lon for x in xs) % 2 == 1


land = rings("ne_50m_land.geojson")
lakes = rings("ne_50m_lakes.geojson", lambda p: p.get("scalerank", 9) <= 0)
bits, count = [], 0
for row in range(int(180 / STEP)):
    lat = -90 + (row + 0.5) * STEP
    n = max(1, round(360 * math.cos(math.radians(lat)) / STEP))
    on, wet = crossings(land, lat), crossings(lakes, lat)
    for i in range(n):
        lon = -180 + (i + 0.5) * 360 / n
        dot = inside(on, lon) and not inside(wet, lon)
        bits.append(dot)
        count += dot
packed = bytearray((len(bits) + 7) // 8)
for i, bit in enumerate(bits):
    if bit:
        packed[i >> 3] |= 1 << (i & 7)
text = base64.b64encode(packed).decode()
lines = "\n".join("    " + text[i:i + 140] for i in range(0, len(text), 140))
with open(os.path.join(root, "Sources/NotchKit/LandDots.swift"), "w") as f:
    f.write(f'''import Foundation

/// Where there's land, as dots on a globe: rows {STEP}° apart, a bit for each dot along a row, from the
/// south pole up and from 180° west. Made by scripts/build-places.py from Natural Earth (public domain).
public enum LandDots {{
    static let step = {STEP}

    /// Latitude and longitude of each dot on land, in degrees.
    public static let all: [(lat: Double, lon: Double)] = {{
        guard let data = Data(base64Encoded: packed, options: .ignoreUnknownCharacters) else {{ return [] }}
        let bits = [UInt8](data)
        var out: [(lat: Double, lon: Double)] = [], bit = 0
        for row in 0..<Int(180 / step) {{
            let lat = -90 + (Double(row) + 0.5) * step
            let n = max(1, Int((360 * cos(lat * .pi / 180) / step).rounded()))
            for i in 0..<n {{
                if bit >> 3 < bits.count, bits[bit >> 3] & (1 << UInt8(bit & 7)) != 0 {{ out.append((lat, -180 + (Double(i) + 0.5) * 360 / Double(n))) }}
                bit += 1
            }}
        }}
        return out
    }}()

    private static let packed = """
{lines}
    """
}}
''')
print(count, "land dots of", len(bits))

# Extra names people type; the first is the city's name here, then its country.
ALSO = {
    ("New York", "US"): "nyc|new york city|manhattan", ("Los Angeles", "US"): "la", ("San Francisco", "US"): "sf",
    ("Washington, D.C.", "US"): "dc|washington|washington dc", ("Las Vegas", "US"): "vegas", ("New Orleans", "US"): "nola",
    ("Philadelphia", "US"): "philly", ("Honolulu", "US"): "hawaii", ("Mumbai", "IN"): "bombay", ("Bangalore", "IN"): "bengaluru",
    ("Kolkata", "IN"): "calcutta", ("Kyiv", "UA"): "kiev", ("Ho Chi Minh City", "VN"): "saigon", ("Hong Kong", "HK"): "hk",
    ("London", "GB"): "uk|england|britain|great britain", ("Dubai", "AE"): "uae", ("Edinburgh", "GB"): "scotland",
    ("Cardiff", "GB"): "wales", ("Belfast", "GB"): "northern ireland", ("Amsterdam", "NL"): "holland|the netherlands",
    ("Seoul", "KR"): "korea", ("Prague", "CZ"): "czech republic", ("Beijing", "CN"): "peking",
}
SHOWN = {"New York City": "New York"}
rows, seen = [], set()
for feature in load("ne_10m_populated_places.geojson"):
    p = feature["properties"]
    people, capital = p["POP_MAX"] or 0, (p["ADM0CAP"] or 0) == 1
    if people < 30_000 and not capital:
        continue
    name = SHOWN.get(p["NAME_EN"], p["NAME_EN"] or p["NAME"]).strip()
    iso = p["ISO_A2"] if p["ISO_A2"] not in (None, "-99", "-1") else ""
    country = {"United States of America": "United States"}.get(p["ADM0NAME"], p["ADM0NAME"]).replace(" S.A.R.", "")
    others = {p["NAME"], p["NAMEASCII"], *(p["NAMEALT"] or "").split("|"), *(p["NAMEPAR"] or "").split("|")}
    for key in [(name, iso), (p["NAME"], iso)]:
        others |= set(ALSO.get(key, "").split("|"))
    if capital:
        others |= {p["ADM0NAME"], country, p["SOV0NAME"] if p["SOV0NAME"] == p["ADM0NAME"] else ""}
        if iso == "US":
            others |= {"usa", "us", "america", "the us", "the usa", "the united states"}
    others = sorted({o.strip() for o in others if o and o.strip() and o.strip().lower() != name.lower()})
    lon, lat = feature["geometry"]["coordinates"][:2]
    zone = p["TIMEZONE"] or ""
    key = (name.lower(), iso, round(lat), round(lon))
    if key in seen:
        continue
    seen.add(key)
    rows.append((people, [name, country, f"{lat:.3f}", f"{lon:.3f}", str(people), zone, "|".join(others)]))
# Some have no time zone (Moscow, Sydney): the nearest one in the same country that has one.
def apart(a, b):
    lat1, lon1, lat2, lon2 = (math.radians(float(x)) for x in (a[2], a[3], b[2], b[3]))
    return math.acos(max(-1, min(1, math.sin(lat1) * math.sin(lat2) + math.cos(lat1) * math.cos(lat2) * math.cos(lon1 - lon2))))


known = [r for _, r in rows if r[5]]
for _, r in rows:
    if not r[5]:
        near = [k for k in known if k[1] == r[1]]
        r[5] = min(near, key=lambda k: apart(k, r))[5] if near else ""
rows.sort(key=lambda r: (-r[0], r[1]))
with open(os.path.join(root, "Resources/Places.tsv"), "w") as f:
    for _, r in rows:
        f.write("\t".join(r) + "\n")
print(len(rows), "places,", sum(not r[5] for _, r in rows), "without a time zone")
