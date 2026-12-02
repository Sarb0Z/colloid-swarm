"""Sampled-page checks for quick-audit.sh. Reads pages already fetched; makes no requests.

Usage: analyze-pages.py MANIFEST BASE_URL CURRENT_YEAR ROBOTS_PATH OUT_DIR PLATFORM respect|ignore

MANIFEST is tab-separated, one fetched URL per row, the homepage first: url, curl exit, status,
redirect count, final URL, content type, body path (empty for a HEAD-only file), headers path,
redirect target, 1 when the sitemap lists the URL, and the bot-wall evidence sample.sh found (empty
when the response is not blocked). Pages were fetched without following redirects; only a page that
answered 200 itself is analyzed. ROBOTS_PATH may be empty. The last argument says what a noindex
page means: "respect" reports it (TS-46) and keeps it out of the per-page checks; "ignore" audits it like any page.

Prints one "STATUS<tab>ID<tab>detail" line per check and defect class. Writes OUT_DIR/links.txt
(internal followed links on the audited host or its www/apex pair that robots.txt lets Googlebot
crawl) and OUT_DIR/stores.txt ("own<tab>URL" for an app the site presents as its own: an app meta
tag or a store link in the header, nav, or footer; "content<tab>URL" for any other store link).
Python 3.8+, standard library only.
"""

import codecs
import datetime
import ipaddress
import json
import os
import re
import sys
from html.parser import HTMLParser
from urllib.parse import urljoin, urlsplit

EXAMPLES = 5
HTML_TYPES = ("text/html", "application/xhtml+xml")
UTILITY_SEGMENTS = {
    "thank-you", "thanks", "checkout", "cart", "order-confirmation", "search", "login", "signin",
    "sign-in", "account", "404", "401", "500",
}
UTILITY_TITLES = {
    "thank you", "thank you!", "thanks", "thanks!", "checkout", "cart", "your cart", "shopping cart",
    "order confirmation", "search", "search results", "login", "log in", "sign in", "page not found",
    "not found", "404", "404 not found", "error",
}
MAIN_TYPES = {"WebPage", "Article", "BlogPosting", "NewsArticle", "Product"}
ORG_TYPES = {
    "Organization", "Corporation", "NGO", "EducationalOrganization", "CollegeOrUniversity", "School",
    "MedicalOrganization", "Hospital", "Dentist", "Physician", "Pharmacy", "DiagnosticLab", "VeterinaryCare",
    "MedicalClinic", "MedicalBusiness", "Optician", "NewsMediaOrganization", "OnlineBusiness", "OnlineStore",
    "SportsOrganization", "Airline", "LocalBusiness", "Restaurant", "FoodEstablishment", "Bakery", "BarOrPub",
    "Brewery", "CafeOrCoffeeShop", "FastFoodRestaurant", "IceCreamShop", "Winery", "Store", "AutoPartsStore",
    "BikeStore", "BookStore", "ClothingStore", "ComputerStore", "ConvenienceStore", "DepartmentStore",
    "ElectronicsStore", "Florist", "FurnitureStore", "GardenStore", "GroceryStore", "HardwareStore",
    "HobbyShop", "HomeGoodsStore", "JewelryStore", "LiquorStore", "MobilePhoneStore", "MusicStore",
    "OfficeEquipmentStore", "OutletStore", "PawnShop", "PetStore", "ShoeStore", "SportingGoodsStore",
    "TireShop", "ToyStore", "WholesaleStore", "LegalService", "Attorney", "Notary", "AccountingService",
    "FinancialService", "BankOrCreditUnion", "InsuranceAgency", "RealEstateAgent",
    "HomeAndConstructionBusiness", "Electrician", "GeneralContractor", "HVACBusiness", "HousePainter",
    "Locksmith", "MovingCompany", "Plumber", "RoofingContractor", "ProfessionalService",
    "AutomotiveBusiness", "AutoDealer", "AutoRepair", "AutoBodyShop", "AutoRental", "AutoWash",
    "HealthAndBeautyBusiness", "BeautySalon", "DaySpa", "HairSalon", "HealthClub", "NailSalon",
    "TattooParlor", "LodgingBusiness", "Hotel", "Motel", "Hostel", "Resort", "BedAndBreakfast", "Campground",
    "ChildCare", "DryCleaningOrLaundry", "EmploymentAgency", "EntertainmentBusiness", "TravelAgency",
    "SelfStorage", "SportsActivityLocation", "EmergencyService", "RecyclingCenter", "ShoppingCenter",
}
# Hosts a hosted builder serves its own runtime from; the site owner cannot move them (PF-21).
PLATFORM_HOSTS = {
    "Webflow": ("website-files.com", "webflow.com", "webflow.io", "d3e54v103j8qbb.cloudfront.net"),
    "Shopify": ("shopify.com", "shopifycdn.com", "shopifycdn.net", "myshopify.com", "shopifysvc.com"),
    "Squarespace": ("squarespace.com", "sqspcdn.com", "squarespace-cdn.com"),
    "Wix": ("parastorage.com", "wixstatic.com", "wix.com", "wixapps.net"),
    "Framer": ("framer.com", "framerusercontent.com", "framer.app", "framer.website"),
    "WordPress.com": ("wp.com", "wordpress.com"),
}
# Second-level suffixes under which a registrable domain takes three labels.
MULTI_SUFFIXES = {
    "co.uk", "org.uk", "ac.uk", "gov.uk", "me.uk", "ltd.uk", "plc.uk", "co.jp", "ne.jp", "or.jp", "com.au",
    "net.au", "org.au", "edu.au", "gov.au", "co.nz", "org.nz", "com.br", "com.mx", "co.in", "co.za",
    "com.sg", "com.hk", "com.tr", "com.cn", "co.kr", "com.tw", "com.ar", "co.il", "com.my", "com.ph",
    "com.pk", "github.io", "vercel.app", "netlify.app", "pages.dev", "herokuapp.com", "up.railway.app",
    "fly.dev", "onrender.com", "web.app", "firebaseapp.com", "myshopify.com", "webflow.io", "framer.app",
}
FONT_HOSTS = re.compile(
    r"@import\s+(?:url\()?\s*[\"']?(?:https?:)?//(?:fonts\.googleapis\.com|fonts\.bunny\.net|use\.typekit\.net"
    r"|p\.typekit\.net|fast\.fonts\.net|fonts\.cdnfonts\.com|cloud\.typography\.com|use\.fontawesome\.com)", re.I)
FRAMEWORK_PAYLOADS = ("self.__next_f", "__NEXT_DATA__", "__NUXT__", "window.__remixContext", "__sveltekit")
STORE_LINK = re.compile(r"https?://(apps|itunes)\.apple\.com/|https?://play\.google\.com/store/apps")
CLASSIC_TYPES = {"", "text/javascript", "application/javascript", "application/ecmascript", "text/ecmascript"}
# Below this many words, with no H1 and an executable script, the server HTML is an app shell that
# JavaScript fills in: an empty page to any crawler that does not render. seo-supervisor's cut-off, not Google's.
SHELL_MAX_WORDS = 30
# The rel values Google reads a search-result favicon from, and the formats it supports, by leading
# bytes (developers.google.com/search/docs/appearance/favicon-in-search, read 2026-12-02). SVG is not one.
FAVICON_RELS = {"icon", "apple-touch-icon", "apple-touch-icon-precomposed"}
FAVICON_MAGIC = (
    (b"\x00\x00\x01\x00", "ICO"), (b"\x89PNG", "PNG"), (b"GIF8", "GIF"), (b"\xff\xd8\xff", "JPEG"),
    (b"BM", "BMP"), (b"II*\x00", "TIFF"), (b"MM\x00*", "TIFF"), (b"P6", "PPM"), (b"P3", "PPM"),
)
FAVICON_MAX = 3   # icon URLs fetched per audit


def load_codes(path):
    """{"lang": set, "region": set} from iso-codes.txt beside this script."""
    codes = {"lang": set(), "region": set()}
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            words = line.split()
            if words and words[0] in codes:
                codes[words[0]].update(words[1:])
    return codes


CODES = load_codes(os.path.join(os.path.dirname(os.path.abspath(__file__)), "iso-codes.txt"))


def hreflang_problem(code):
    """None for a value Google accepts: x-default, or an ISO 639-1 language, an optional four-letter
    script subtag (checked by shape only), and an optional ISO 3166-1 alpha-2 region. "invalid" when
    Google does not support the value at all (es-419, a region alone); "region" when only the region
    part is not an assigned code, which Google ignores while keeping the language (en-UK)."""
    parts = code.lower().split("-")
    if parts == ["x", "default"]:
        return None
    if parts[0] not in CODES["lang"] or len(parts) > 3:
        return "invalid"
    rest = parts[1:]
    if rest and re.fullmatch(r"[a-z]{4}", rest[0]):
        rest = rest[1:]
    if not rest:
        return None
    if len(rest) > 1 or not re.fullmatch(r"[a-z]{2}", rest[0]):
        return "invalid"
    return None if rest[0] in CODES["region"] else "region"


def link_header(headers):
    """(target, rel tokens, hreflang) for each entry of the response's Link headers."""
    out = []
    for name, value in headers:
        if name != "link":
            continue
        for m in re.finditer(r"<([^>]*)>([^,<]*)", value):
            params = dict((k.strip().lower(), v.strip().strip('"')) for k, _, v in (p.partition("=") for p in m.group(2).split(";")) if k.strip())
            out.append((m.group(1).strip(), params.get("rel", "").lower().split(), params.get("hreflang")))
    return out


def exact(url):
    """A URL for an exact comparison: fragment dropped, scheme and host lower-cased, a default port
    removed. www, a trailing slash, and the path's case still distinguish two URLs."""
    parts = urlsplit(url.split("#", 1)[0])
    netloc = (parts.hostname or "") + ("" if parts.port in (None, 80 if parts.scheme.lower() == "http" else 443) else ":%d" % parts.port)
    return "%s://%s%s%s" % (parts.scheme.lower(), netloc, parts.path, "?" + parts.query if parts.query else "")
YEAR = r"((?:19|20)\d\d)"
# A year reads as a freshness stamp only beside these cues; "(2019)", "in 2023", "since 2010" do not.
FRESHNESS = [re.compile(p, re.I) for p in (
    r"\bupdated:?\s+(?:[a-z]+\.?\s+)?" + YEAR + r"\b", r"\bfor\s+" + YEAR + r"\b", r"\b" + YEAR + r"\s+guide\b",
    r"\bbest\b[^|.!?]{0,60}?\b" + YEAR + r"\b", r"\btop\b[^|.!?]{0,60}?\b" + YEAR + r"\b",
)]
FRESHNESS_YEARS = 3       # a stale stamp is a recent past year; an older one is history, not freshness
NOT_FRESHNESS = re.compile(r"\b(since|founded|established|est\.?|tax|taxes|fiscal|fy|reports?|annual)\b", re.I)
# A template slot: "[Hero headline — offer, one line]" (a dash then a lower-case descriptor) or a bracket
# naming itself a placeholder. Editorial notes ("[Update: ...]", "[PDF - 2 MB]") carry neither cue.
PLACEHOLDER = re.compile(r"\[[A-Z][^\]]{1,60}?(?:\s?—\s?|\s-\s)[a-z][^\]]*\]")
PLACEHOLDER_WORDS = re.compile(r"\[[^\]]*\b(?:placeholder|todo|tbd|insert)\b[^\]]*\]", re.I)
# Default <title> and description that scaffolding tools ship, read from create-vite's templates,
# create-next-app's app layout and cra-template's index.html.
STARTER_COPY = re.compile(r"^(?:create next app|generated by create next app|react app|web site created using create-react-app"
                          r"|vite app|vite \+ \w+(?: \+ ts)?)$", re.I)
PLACEHOLDER_HOSTS = re.compile(r"(?<![\w-])example\.com\b|yourdomain|yourservice|yoursite", re.I)
DATE = re.compile(r"(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:[.,](\d+))?)?\s*(Z|[+-]\d{2}(?::?\d{2})?)?)?$", re.I)


class Page(HTMLParser):
    """The parts of one HTML document the checks read."""

    EXCLUDED = {"code", "pre", "script", "style", "template"}
    HEAD_TAGS = {"html", "head", "title", "meta", "link", "script", "style", "base", "noscript", "template"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.title = None
        self.metas = []          # (name or property, content)
        self.canonical = None
        self.base = None
        self.scripts = []        # dicts: attrs, text, head
        self.styles = []         # inline <style> text
        self.sheets = []         # (href, media) of head <link rel=stylesheet>
        self.anchors = []        # (href, rel, inside header/nav/footer)
        self.attr_values = []    # href/src/content values outside code, pre, template
        self.text = []
        self.h1s = 0
        self.lang = None         # the <html lang> value; None when the attribute is absent
        self.canonicals = []     # (href, inside <head>) of every rel=canonical link
        self.hreflangs = []      # (hreflang, href, inside <head>) of every rel=alternate hreflang link
        self.icons = []          # (rel tokens, href) of head links Google reads a favicon from
        self.images = []         # (has an alt attribute, width, height) of every <img> outside code, pre, template
        self.in_head = True
        self.depth = dict.fromkeys(("code", "pre", "template", "svg", "title", "noscript", "header", "nav", "footer"), 0)
        self.current = None      # the open <script> or <style>
        self.title_parts = None

    def excluded(self):
        return any(self.depth[t] for t in ("code", "pre", "template"))

    def handle_starttag(self, tag, attrs):
        a = {k.lower(): (v if v is not None else "") for k, v in attrs}
        # With scripting on, <noscript> in the head is raw text, so nothing inside it closes the head.
        if tag == "body" or (self.in_head and tag not in self.HEAD_TAGS and not self.depth["noscript"]):
            self.in_head = False
        if tag in self.depth:
            self.depth[tag] += 1
        if tag == "html" and self.lang is None and "lang" in a:
            self.lang = a["lang"].strip()
        if tag == "title" and self.title is None and not self.depth["svg"]:
            self.title_parts = []
        if tag == "h1" and not self.excluded():
            self.h1s += 1
        if not self.excluded():
            for k in ("href", "src", "content"):
                if a.get(k):
                    self.attr_values.append(a[k])
        if tag == "meta":
            key = (a.get("name") or a.get("property") or "").lower()
            if key:
                self.metas.append((key, a.get("content", "")))
        elif tag == "link":
            rels = a.get("rel", "").lower().split()
            href = a.get("href", "").strip()
            if "canonical" in rels:
                self.canonicals.append((href, self.in_head))
                if self.canonical is None:
                    self.canonical = href
            if "alternate" in rels and a.get("hreflang"):
                self.hreflangs.append((a["hreflang"].strip(), href, self.in_head))
            if self.in_head and href and set(rels) & FAVICON_RELS:
                self.icons.append((rels, href))
            if "stylesheet" in rels and "alternate" not in rels and self.in_head:
                self.sheets.append((a.get("href", "").strip(), a.get("media", "").lower()))
        elif tag == "base" and self.base is None and a.get("href"):
            self.base = a["href"].strip()
        elif tag == "a" and a.get("href") and not self.excluded():
            chrome = any(self.depth[t] for t in ("header", "nav", "footer"))
            self.anchors.append((a["href"].strip(), a.get("rel", "").lower(), chrome))
        elif tag == "img" and not self.excluded():
            self.images.append(("alt" in a, a.get("width", "").strip(), a.get("height", "").strip()))
        elif tag == "script":
            self.current = {"attrs": a, "text": [], "head": self.in_head}
            self.scripts.append(self.current)
        elif tag == "style":
            self.current = {"text": []}
            self.styles.append(self.current)

    def handle_startendtag(self, tag, attrs):
        self.handle_starttag(tag, attrs)
        if tag in self.depth:
            self.depth[tag] -= 1
        if tag in ("script", "style"):
            self.current = None

    def handle_endtag(self, tag):
        if tag == "head":
            self.in_head = False
        if tag in self.depth and self.depth[tag]:
            self.depth[tag] -= 1
        if tag == "title" and self.title_parts is not None:
            self.title = " ".join("".join(self.title_parts).split())
            self.title_parts = None
        if tag in ("script", "style"):
            self.current = None

    def handle_data(self, data):
        if self.current is not None:
            self.current["text"].append(data)
        elif self.title_parts is not None:
            self.title_parts.append(data)
        elif not self.excluded() and not self.depth["svg"]:
            self.text.append(data)

    def meta(self, *keys):
        return [c for k, c in self.metas if k in keys]


def decode(raw, content_type):
    """Decode a body the way a browser picks its charset: header, then meta, then UTF-8."""
    m = re.search(r"charset=[\"']?([\w.:-]+)", content_type or "", re.I)
    if not m:
        m = re.search(rb"<meta[^>]+charset=[\"']?([\w.:-]+)", raw[:4096], re.I)
    name = (m.group(1) if m else "utf-8")
    name = name.decode("ascii", "replace") if isinstance(name, bytes) else name
    if name.lower() in ("iso-8859-1", "latin1", "latin-1", "us-ascii", "ascii"):
        name = "cp1252"
    try:
        codecs.lookup(name)
    except LookupError:
        name = "utf-8"
    return raw.decode(name, "replace")


def last_headers(path):
    """Header lines of the final response in a curl -D file, lower-cased names."""
    with open(path, "rb") as f:
        blocks = re.split(rb"\r?\n\r?\n", f.read().strip())
    lines = blocks[-1].decode("latin-1").splitlines()[1:] if blocks else []
    return [(k.strip().lower(), v.strip()) for k, _, v in (ln.partition(":") for ln in lines) if _]


def x_robots_noindex(headers):
    """X-Robots-Tag noindex/none that applies to Google: unscoped, `googlebot:`, or `*:`."""
    known = {"unavailable_after", "max-snippet", "max-image-preview", "max-video-preview"}
    for name, value in headers:
        if name != "x-robots-tag":
            continue
        scope = None
        for part in value.split(","):
            part = part.strip().lower()
            head, sep, rest = part.partition(":")
            if sep and head.strip() not in known:
                scope, part = head.strip(), rest.strip()
            if part in ("noindex", "none") and scope in (None, "googlebot", "*"):
                return True
    return False


def meta_noindex(contents):
    """A robots/googlebot meta that says noindex or none, read as comma-separated directives."""
    return any(t.strip().lower() in ("noindex", "none") for c in contents for t in c.split(","))


class Robots:
    """Googlebot's view of robots.txt: a group naming googlebot beats `*`; longest match wins, allow on ties."""

    def __init__(self, text):
        groups, cur, last_ua = [], None, False
        for line in text.splitlines():
            key, sep, val = line.split("#", 1)[0].partition(":")
            key, val = key.strip().lower(), val.strip()
            if not sep:
                continue
            if key == "user-agent":
                if not last_ua:
                    cur = {"agents": set(), "rules": []}
                    groups.append(cur)
                cur["agents"].add(val.lower())
                last_ua = True
            elif key in ("allow", "disallow"):
                last_ua = False
                if cur is not None and val:
                    cur["rules"].append((key == "allow", val))
        named = [g for g in groups if "googlebot" in g["agents"]]
        chosen = named or [g for g in groups if "*" in g["agents"]]
        # Googlebot-Image crawls favicons; this class reads only Googlebot's group, so a separate
        # Googlebot-Image group means a favicon verdict here would be about the wrong crawler.
        self.image_group = any("googlebot-image" in g["agents"] for g in groups)
        self.rules = [(allow, len(p), self._regex(p)) for g in chosen for allow, p in g["rules"]]

    @staticmethod
    def _regex(pattern):
        end = pattern.endswith("$")
        body = re.escape(pattern[:-1] if end else pattern).replace(r"\*", ".*")
        return re.compile(body + ("$" if end else ""))

    def allowed(self, url):
        parts = urlsplit(url)
        path = (parts.path or "/") + ("?" + parts.query if parts.query else "")
        best = None
        for allow, length, rx in self.rules:
            if rx.match(path) and (best is None or length > best[0] or (length == best[0] and allow)):
                best = (length, allow)
        return best is None or best[1]


def host_of(url):
    try:
        return (urlsplit(url).hostname or "").lower()
    except ValueError:
        return ""


def registrable(host):
    labels = host.split(".")
    if re.fullmatch(r"[\d.]+|\[.*\]", host) or len(labels) < 3:
        return host
    take = 3 if ".".join(labels[-2:]) in MULTI_SUFFIXES else 2
    return ".".join(labels[-take:])


def strip_www(host):
    return host[4:] if host.startswith("www.") else host


def url_key(url):
    """Comparable form of a URL for "is this the same page": host without www, no trailing slash or fragment."""
    p = urlsplit(url)
    path = p.path.rstrip("/")
    return "%s://%s%s%s" % (p.scheme.lower(), strip_www((p.netloc or "").lower()), path, "?" + p.query if p.query else "")


def parse_date(value):
    """ISO 8601 -> (date-only?, date or aware datetime); None when unparseable."""
    if not isinstance(value, str):
        return None
    m = DATE.match(value.strip())
    if not m:
        return None
    y, mo, d, hh, mi, ss, frac, tz = m.groups()
    try:
        if hh is None:
            return True, datetime.date(int(y), int(mo), int(d))
        offset = datetime.timezone.utc
        if tz and tz.upper() != "Z":
            digits = tz[1:].replace(":", "")
            delta = datetime.timedelta(hours=int(digits[:2]), minutes=int(digits[2:4] or 0))
            offset = datetime.timezone(delta if tz[0] == "+" else -delta)
        micro = int((frac or "0")[:6].ljust(6, "0"))
        return False, datetime.datetime(int(y), int(mo), int(d), int(hh), int(mi), int(ss or 0), micro, offset)
    except ValueError:
        return None


def day_of(parsed):
    return parsed[1] if parsed[0] else parsed[1].date()


def types_of(node):
    t = node.get("@type")
    return set(t if isinstance(t, list) else [t]) if t else set()


def walk(obj):
    """Every JSON object inside obj, depth first."""
    if isinstance(obj, dict):
        yield obj
        for v in obj.values():
            yield from walk(v)
    elif isinstance(obj, list):
        for v in obj:
            yield from walk(v)


def top_nodes(doc):
    for item in doc if isinstance(doc, list) else [doc]:
        if isinstance(item, dict):
            yield item
            for g in item.get("@graph", []) if isinstance(item.get("@graph"), list) else []:
                if isinstance(g, dict):
                    yield g


def url_value(v):
    if isinstance(v, dict):
        v = v.get("@id") or v.get("url") or v.get("contentUrl")
    return v.strip() if isinstance(v, str) else None


def is_absolute(u):
    return bool(re.match(r"(?i)https?://|//|data:", u))


class Findings:
    """Collects (status, id, class) -> examples; one output line per class."""

    def __init__(self):
        self.items = {}
        self.order = []
        self.ran = []

    def ran_check(self, cid):
        if cid not in self.ran:
            self.ran.append(cid)

    def add(self, status, cid, label, example):
        key = (status, cid, label)
        if key not in self.items:
            self.items[key] = []
            self.order.append(key)
        if example not in self.items[key]:
            self.items[key].append(example)

    def lines(self, passes):
        out = []
        for status, cid, label in self.order:
            ex = self.items[(status, cid, label)]
            more = ", ..." if len(ex) > EXAMPLES else ""
            out.append((status, cid, "%d %s: %s%s" % (len(ex), label, ", ".join(ex[:EXAMPLES]), more)))
        flagged = {cid for _, cid, _ in self.order}
        for cid in self.ran:
            if cid not in flagged and cid in passes:
                out.append(("PASS", cid, passes[cid]))
        return out


class Audit:
    def __init__(self, rows, base_url, year, robots, platform, now, ignore_noindex):
        self.rows, self.base_url, self.year, self.robots, self.platform = rows, base_url, year, robots, platform
        self.now = now
        self.ignore_noindex = ignore_noindex   # --ignore-noindex: every page counts as indexable
        self.noindex_fails = False             # TS-46 failed: TS-22 leaves the noindex finding to it
        self.noindex_left_out = []             # urls of noindex pages the per-page checks skipped
        self.missing_alt = {}                  # MD-01: url -> images without an alt attribute
        self.images_seen = False
        self.owned_note = ""
        self.f = Findings()
        self.pages = []          # (row, Page, parsed JSON-LD docs) for pages that answered 200 with HTML
        self.home = None
        self.canonical_host = ""
        self.link_hosts = set()  # BASE_URL's host and its www/apex pair: the only hosts links are probed on
        self.home_org_keys = set()
        self.links, self.stores, self.script_hosts = set(), {}, {}
        self.shells = set()      # url_keys TS-32 reported as empty shells
        self.favicons = []       # (URL, "on" or "off" the audited host pair) the homepage declares
        self.notes = {"transfer": [], "blocked": [], "status": 0, "head": 0, "not_html": 0}

    def resolve(self, row, base, ref):
        """ref resolved against base; None, recorded under TS-36, when no URL parser would accept it."""
        try:
            url = urljoin(base, ref)
            parts = urlsplit(url)
            parts.port  # reading it raises ValueError for a port that is not a number
            host = parts.netloc.rpartition("@")[2]
            if host.startswith("["):
                ipaddress.IPv6Address(host[1:host.find("]")])
            return url
        except ValueError:
            self.f.add("WARN", "TS-36", "malformed URL value(s) in href, src, canonical, or JSON-LD", "%s (%s)" % (row["url"], ref[:80]))
            return None

    # ---- loading -------------------------------------------------------------------------------
    def load(self):
        for row in self.rows:
            url, code = row["url"], row["code"]
            if row["exit"] != "0":
                self.notes["transfer"].append("%s (curl exit %s)" % (url, row["exit"]))
            elif row["walled"]:
                self.notes["blocked"].append("%s (%s)" % (url, row["walled"]))
            elif not row["body"]:
                self.notes["head"] += 1
            elif code != "200" or row["redirects"] not in ("", "0"):
                self.notes["status"] += 1
            elif not row["type"].lower().startswith(HTML_TYPES):
                self.notes["not_html"] += 1
            else:
                with open(row["body"], "rb") as fh:
                    html = decode(fh.read(), row["type"])
                page = Page()
                page.feed(html)
                page.close()
                self.pages.append((row, page, self.json_ld(row, page)))
        first = self.rows[0] if self.rows else None
        self.home = next((p for p in self.pages if p[0] is first), None)
        home_url = first["url"] if first else self.base_url + "/"
        home_canon = ""
        if self.home and self.home[1].canonical:
            home_canon = self.resolve(first, home_url, self.home[1].canonical) or ""
        self.canonical_host = host_of(home_canon) or host_of(home_url) or host_of(self.base_url)
        self.home_keys = {url_key(u) for u in (home_url, home_canon, self.base_url + "/") if u}
        base_host = urlsplit(self.base_url).netloc.lower()
        self.link_hosts = {base_host, strip_www(base_host), "www." + strip_www(base_host)}
        for doc in (self.home[2] if self.home else []):
            for node in walk(doc):
                if types_of(node) & ORG_TYPES:
                    for key in ("@id", "url"):
                        ident = url_value(node.get(key))
                        target = self.resolve(first, home_url, ident) if ident else None
                        if target:
                            self.home_org_keys.add(url_key(target))

    def json_ld(self, row, page):
        docs = []
        for s in page.scripts:
            if s["attrs"].get("type", "").strip().lower() != "application/ld+json":
                continue
            raw = "".join(s["text"]).strip()
            if not raw:
                continue
            self.f.ran_check("SD-10")
            try:
                docs.append(json.loads(raw, strict=False))
            except ValueError as e:
                self.f.add("FAIL", "SD-10", "JSON-LD block(s) that do not parse", "%s (%s)" % (row["url"], e.msg))
        return docs

    def canonical_of(self, row, page):
        return (self.resolve(row, row["url"], page.canonical) if page.canonical else None) or row["url"]

    # ---- checks --------------------------------------------------------------------------------
    def check_index(self):
        """TS-22: sitemapped URLs answer 200 directly, are indexable, crawlable, and not utility pages."""
        for row in (r for r in self.rows if r["listed"]):
            url, code = row["url"], row["code"]
            if row["exit"] != "0" or row["walled"] or (row["body"] == "" and code in ("405", "501")):
                continue
            self.f.ran_check("TS-22")
            if code in ("404", "410") or code.startswith("5"):
                self.f.add("FAIL", "TS-22", "sitemapped URL(s) answer 404/410/5xx", "%s (%s)" % (url, code))
            elif code.startswith("3"):
                self.f.add("FAIL", "TS-22", "sitemapped URL(s) redirect - list the final URL", "%s -> %s" % (url, row["location"] or "no Location"))
            if self.robots and not self.robots.allowed(url):
                self.f.add("FAIL", "TS-22", "sitemapped URL(s) disallowed for Googlebot by robots.txt", url)
        for row, page, _ in self.pages:
            if not row["listed"]:
                continue
            by_script = any(self.script_kind(s) == "robots" and "noindex" in self.script_text(s) for s in page.scripts)
            if self.ignore_noindex or self.noindex_fails:
                pass  # TS-46 owns the noindex fact: it is ignored on request, or it already failed
            elif meta_noindex(page.meta("robots", "googlebot")) or x_robots_noindex(last_headers(row["headers"])):
                self.f.add("FAIL", "TS-22", "sitemapped page(s) carry noindex", row["url"])
            elif by_script:
                self.f.add("FAIL", "TS-22", "sitemapped page(s) carry noindex", row["url"] + " (set by script)")
            segs = {s.lower() for s in urlsplit(row["url"]).path.split("/") if s}
            title = (page.title or "").strip().lower()
            if segs & UTILITY_SEGMENTS or title in UTILITY_TITLES or re.split(r"\s+[|\-–—·:]\s+", title)[0] in UTILITY_TITLES:
                self.f.add("WARN", "TS-22", "utility page(s) in the sitemap", row["url"])

    def check_titles(self):
        """TS-32 home-folding titles and canonicals; TS-13 titles shared across sampled pages."""
        indexable, groups = 0, {}
        home_title = self.home[1].title if self.home else None
        for row, page, _ in self.unique_pages():
            if not self.indexable(row, page):
                continue
            key = url_key(row["url"])
            indexable += 1
            if page.title:
                groups.setdefault(page.title.lower(), []).append(row["url"])
            if self.home is None or key in self.home_keys:
                continue
            self.f.ran_check("TS-32")
            if home_title and page.title == home_title:
                self.f.add("WARN", "TS-32", "page(s) reuse the homepage title", row["url"])
            if page.canonical and url_key(self.canonical_of(row, page)) in self.home_keys:
                self.f.add("WARN", "TS-32", "page(s) canonicalize to the homepage", row["url"])
        if indexable > 1:
            self.f.ran_check("TS-13")
        for title, urls in groups.items():
            if len(urls) > 1:
                self.f.add("WARN", "TS-13", "title(s) shared by 2+ sampled pages", '"%s" (%d pages: %s)' % (title[:60], len(urls), ", ".join(urls[:EXAMPLES])))

    def carries_noindex(self, row, page):
        """A noindex from a robots meta tag, an X-Robots-Tag header, or a script that writes one."""
        if meta_noindex(page.meta("robots", "googlebot")) or x_robots_noindex(last_headers(row["headers"])):
            return True
        return any(self.script_kind(s) == "robots" and "noindex" in self.script_text(s) for s in page.scripts)

    def indexable(self, row, page):
        """What the per-page checks read: every page under --ignore-noindex, otherwise the pages without noindex."""
        return self.ignore_noindex or not self.carries_noindex(row, page)

    def check_indexing(self):
        """TS-46: whether the sampled pages carry noindex. Sets noindex_fails and noindex_left_out."""
        pages = list(self.unique_pages())
        flagged = [row["url"] for row, page, _ in pages if self.carries_noindex(row, page)]
        total = len(pages)
        if not total:
            return []
        if self.ignore_noindex:
            if flagged:
                return [("WARN", "TS-46", "%d of %d analyzed pages carry noindex, ignored by --ignore-noindex; remove it at launch" % (len(flagged), total))]
            return [("PASS", "TS-46", "none of the %d analyzed pages carries noindex" % total)]
        advice = "right only for a private surface or before launch (rerun with --ignore-noindex to audit the pages)"
        home_flagged = self.home is not None and self.carries_noindex(self.home[0], self.home[1])
        if home_flagged or (total > 1 and len(flagged) == total):
            self.noindex_fails = True
            what = "the homepage carries noindex (%d of %d analyzed pages do)" % (len(flagged), total) if home_flagged \
                else "all %d analyzed pages carry noindex" % total
            return [("FAIL", "TS-46", "%s; %s" % (what, advice))]
        self.noindex_left_out = flagged
        if not flagged and self.home is not None:
            return [("PASS", "TS-46", "none of the %d analyzed pages carries noindex, the homepage included" % total)]
        return []

    def unique_pages(self):
        """Analyzed pages once each, by url_key, the homepage first."""
        seen = set()
        for row, page, docs in self.pages:
            key = url_key(row["url"])
            if key not in seen:
                seen.add(key)
                yield row, page, docs

    def check_server_content(self):
        """TS-32 app shells: indexable pages whose server HTML is nearly empty until JavaScript runs."""
        for row, page, _ in self.unique_pages():
            if not self.indexable(row, page):
                continue
            self.f.ran_check("TS-32")
            words = len(" ".join(page.text).split())
            executable = any(s["attrs"].get("type", "").strip().lower() in CLASSIC_TYPES | {"module"} for s in page.scripts)
            if words < SHELL_MAX_WORDS and not page.h1s and executable:
                self.shells.add(url_key(row["url"]))
                self.f.add("FAIL", "TS-32", "page(s) send almost no text in the server HTML and load a script - likely drawn by JavaScript, which crawlers that do not render never see",
                           "%s (%d words, no H1)" % (row["url"], words))

    def canonical_targets(self, row, page):
        """(in-head link targets, Link-header targets, body-only link hrefs, every href as written):
        the targets resolved and compared exactly."""
        raw_header = [t for t, rels, _ in link_header(last_headers(row["headers"])) if "canonical" in rels]
        head = [exact(u) for u in (self.resolve(row, row["url"], h) for h, inside in page.canonicals if inside and h) if u]
        header = [exact(u) for u in (self.resolve(row, row["url"], t) for t in raw_header) if u]
        body = [h for h, inside in page.canonicals if not inside and h]
        return head, header, body, [h for h, _ in page.canonicals if h] + raw_header

    def check_pages(self):
        """Per-page metadata: TS-13 title and description, TS-14 canonical, TS-15 noindex with a canonical
        elsewhere, TS-44 page language, TS-45 H1. The homepage's title, description and canonical are
        LIVE's to report, so those three skip it here."""
        descriptions = {}
        for row, page, _ in self.unique_pages():
            key = url_key(row["url"])
            if key in self.shells:
                continue  # TS-32 already reports the page as empty
            is_home = key in self.home_keys
            head, header, body, written = self.canonical_targets(row, page)
            targets = head + header
            if not self.indexable(row, page):
                self.f.ran_check("TS-15")
                elsewhere = [t for t in targets if url_key(t) != key]
                if elsewhere:
                    self.f.add("WARN", "TS-15", "noindex page(s) whose canonical names another URL - two signals that disagree; keep one", "%s -> %s" % (row["url"], elsewhere[0]))
                continue
            self.f.ran_check("TS-44")
            self.f.ran_check("TS-45")
            description = " ".join(" ".join(page.meta("description")).split())
            if not is_home:
                # A homepage-only sample checks none of these three, so TS-13 and TS-14 pass only on others.
                self.f.ran_check("TS-13")
                self.f.ran_check("TS-14")
                if not (page.title or "").strip():
                    self.f.add("WARN", "TS-13", "indexable page(s) with no <title> - Google asks for one on every page", row["url"])
                if not description:
                    self.f.add("WARN", "TS-13", "indexable page(s) with no meta description", row["url"])
                if not targets and not body:
                    self.f.add("WARN", "TS-14", "indexable page(s) with no canonical (no <link rel=canonical> in <head>, no Link header)", row["url"])
            if description and all(url_key(t) == key for t in targets):
                descriptions.setdefault(description.lower(), []).append(row["url"])
            if len(set(targets)) > 1:
                self.f.add("WARN", "TS-14", "page(s) declaring more than one canonical target", "%s (%s)" % (row["url"], ", ".join(sorted(set(targets)))))
            for target in sorted(set(targets)):
                parts = urlsplit(target)
                if parts.netloc.lower() not in self.link_hosts:
                    self.f.add("WARN", "TS-14", "page(s) whose canonical names another host - right for syndication or a move, otherwise the page hands its ranking to that host", "%s -> %s" % (row["url"], target))
                if parts.query:
                    self.f.add("WARN", "TS-14", "canonical(s) with a query string - this skill's working rule is a canonical that names the clean URL (TS-25)", "%s (%s)" % (row["url"], target))
            pictures = [has_alt for has_alt, w, h in page.images if not (w == "1" and h == "1")]
            self.images_seen = self.images_seen or bool(pictures)
            if pictures.count(False):
                self.missing_alt[row["url"]] = pictures.count(False)
            relative = [h for h in written if not re.match(r"(?i)https?://", h)]
            if relative:
                self.f.add("WARN", "TS-14", "canonical(s) given as a relative URL - Google recommends absolute", "%s (%s)" % (row["url"], relative[0]))
            if body and not targets:
                self.f.add("WARN", "TS-14", "canonical(s) only outside <head> - Google accepts a canonical link only in <head>", row["url"])
            if not page.lang:
                self.f.add("WARN", "TS-44", "page(s) with no <html lang> - WCAG 3.1.1; Google says it does not use lang", row["url"])
            if not page.h1s:
                self.f.add("WARN", "TS-45", "indexable page(s) with no H1", row["url"])
        for urls in descriptions.values():
            if len(urls) > 1:
                self.f.add("WARN", "TS-13", "meta description(s) shared by 2+ sampled pages", "%d pages: %s" % (len(urls), ", ".join(urls[:EXAMPLES])))

    def hreflang_set(self, row, page):
        """(code, resolved URL, raw href) of the alternates Google reads: in-head links and the Link header."""
        alts = [(c, h) for c, h, inside in page.hreflangs if inside]
        alts += [(lang, t) for t, rels, lang in link_header(last_headers(row["headers"])) if "alternate" in rels and lang]
        out = []
        for code, href in alts:
            url = self.resolve(row, row["url"], href)
            if url:
                out.append((code, exact(url), href))
        return out

    def check_hreflang(self):
        """TS-42 hreflang: valid codes, fully qualified URLs, a self-reference, and return links among
        the sampled pages. Pages and their canonicals are matched exactly; www or a trailing slash differs."""
        forms, sets = {}, {}
        for row, page, _ in self.unique_pages():
            own = {exact(row["url"])} | {t for t in sum(self.canonical_targets(row, page)[:2], [])}
            for form in own:
                forms.setdefault(form, row["url"])
            sets[row["url"]] = (own, self.hreflang_set(row, page))
        for row, page, _ in self.unique_pages():
            outside = [h for _, h, inside in page.hreflangs if not inside]
            own, alts = sets[row["url"]]
            if not alts and not outside:
                continue
            self.f.ran_check("TS-42")
            if outside:
                self.f.add("WARN", "TS-42", "hreflang link(s) outside <head> - Google requires them inside a well-formed <head>", "%s (%s)" % (row["url"], outside[0]))
            if not alts:
                continue
            for code, _, href in alts:
                problem = hreflang_problem(code)
                if problem == "invalid":
                    self.f.add("WARN", "TS-42", "hreflang value(s) Google does not support (ISO 639-1 language, optional script and ISO 3166-1 region, or x-default)", "%s (%s)" % (row["url"], code))
                elif problem == "region":
                    self.f.add("WARN", "TS-42", "hreflang region(s) not an assigned ISO 3166-1 code - Google ignores the region and keeps the language", "%s (%s)" % (row["url"], code))
                if not re.match(r"(?i)https?://", href):
                    self.f.add("WARN", "TS-42", "hreflang URL(s) not fully qualified", "%s (%s)" % (row["url"], href))
            urls = {u for _, u, _ in alts}
            if not urls & own:
                near = [u for u in urls if url_key(u) in {url_key(o) for o in own}]
                if near:
                    self.f.add("WARN", "TS-42", "page(s) whose hreflang names a different form of the page itself (www, slash, or scheme)", "%s (%s)" % (row["url"], near[0]))
                else:
                    self.f.add("WARN", "TS-42", "page(s) whose hreflang set does not list the page itself", row["url"])
            for code, url, _ in alts:
                target = forms.get(url)
                if code.lower() == "x-default" or target is None or target == row["url"]:
                    continue
                if not {u for _, u, _ in sets[target][1]} & own:
                    self.f.add("WARN", "TS-42", "hreflang link(s) with no return link - Google ignores a pair that does not point both ways", "%s -> %s" % (row["url"], target))

    def check_security_headers(self):
        """TS-28 on each analyzed HTML response: no X-Powered-By, HSTS on https, an enforcing CSP that
        restricts framing (frame-ancestors, or X-Frame-Options). Report-Only and <meta> CSP enforce
        nothing here: frame-ancestors is ignored in a <meta> policy."""
        for row, _, _ in self.unique_pages():
            self.f.ran_check("TS-28")
            headers = last_headers(row["headers"])
            names = {n for n, _ in headers}
            csp = " ".join(v for n, v in headers if n == "content-security-policy").lower()
            if "x-powered-by" in names:
                self.f.add("WARN", "TS-28", "response(s) expose X-Powered-By", row["url"])
            if row["url"].lower().startswith("https://") and "strict-transport-security" not in names:
                self.f.add("WARN", "TS-28", "https response(s) without Strict-Transport-Security", row["url"])
            if not csp:
                self.f.add("WARN", "TS-28", "response(s) without an enforcing Content-Security-Policy header", row["url"])
            ancestors = re.search(r"frame-ancestors\s+([^;]*)", csp)
            xfo = " ".join(v for n, v in headers if n == "x-frame-options").strip().lower()
            restricts = (ancestors and ancestors.group(1).split() not in ([], ["*"])) or xfo in ("deny", "sameorigin")
            if not restricts:
                self.f.add("WARN", "TS-28", "response(s) that do not restrict framing (no CSP frame-ancestors narrower than *, no X-Frame-Options DENY or SAMEORIGIN)", row["url"])

    def check_favicon(self):
        """TS-43, declaration half: the homepage head names a favicon Google can read. sample.sh fetches
        the on-site icons listed in self.favicons and judges the files."""
        if self.home is None:
            self.f.add("SKIP", "TS-43", "favicon not checked - the homepage was not analyzed", self.base_url + "/")
            return
        row, page, _ = self.home
        if not page.icons:
            self.f.add("WARN", "TS-43", "homepage declares no favicon (rel=icon or apple-touch-icon in <head>) - Google reads the search-result favicon there", row["url"])
            return
        scoped = {"on": [], "off": [], "scheme": []}
        for _, href in page.icons:
            url = self.resolve(row, row["url"], href)
            if not url:
                continue
            parts = urlsplit(url)
            scope = "scheme" if parts.scheme.lower() not in ("http", "https") else "on" if parts.netloc.lower() in self.link_hosts else "off"
            scoped[scope].append(url if scope != "scheme" else url[:60])
        # The first few icons of each kind: on-site ones are fetched, the others are reported unverified.
        self.favicons = [(u, scope) for scope in ("on", "off", "scheme") for u in scoped[scope][:FAVICON_MAX]]
        if not self.favicons:
            self.f.add("SKIP", "TS-43", "favicon not checked - no declared icon href resolves to a URL", row["url"])

    def check_structured(self):
        """SD-07 URL hygiene, SD-12 empty values and self-serving ratings, SD-13 publication dates."""
        for row, page, docs in self.pages:
            if not docs:
                continue
            for cid in ("SD-07", "SD-12", "SD-13"):
                self.f.ran_check(cid)
            canon = self.canonical_of(row, page)
            self.main_entity(row, docs, canon)
            for doc in docs:
                for node in walk(doc):
                    self.node_urls(row, node)
                    self.node_values(row, node)
                    self.node_dates(row, node, self.now)

    def main_entity(self, row, docs, canon):
        """SD-07: the page's main entity names the canonical. A node that names the page through
        mainEntityOfPage is the main entity; otherwise only a lone WebPage/*Page/Article/Product is."""
        named, candidates = [], []
        for node in (n for doc in docs for n in top_nodes(doc)):
            if not url_value(node.get("url")):
                continue
            mop = url_value(node.get("mainEntityOfPage"))
            target = self.resolve(row, canon, mop) if mop else None
            types = types_of(node)
            if target and url_key(target) == url_key(canon):
                named.append(node)
            elif types & MAIN_TYPES or any(t.endswith("Page") for t in types if isinstance(t, str)):
                candidates.append(node)
        for node in named or (candidates if len(candidates) == 1 else []):
            url = url_value(node["url"])
            target = self.resolve(row, canon, url)
            if target and target.rstrip("/") != canon.rstrip("/"):
                self.f.add("WARN", "SD-07", "main entity url(s) differ from the page canonical (practice)", "%s (%s vs %s)" % (row["url"], url, canon))

    def node_urls(self, row, node):
        if "BreadcrumbList" in types_of(node) and isinstance(node.get("itemListElement"), list):
            for el in node["itemListElement"]:
                item = url_value(el.get("item")) if isinstance(el, dict) else None
                target = self.resolve(row, "https:", item) if item else None
                if target and (not is_absolute(item) or host_of(target) != self.canonical_host):
                    self.f.add("WARN", "SD-07", "breadcrumb item(s) relative or off the canonical host %s (practice)" % self.canonical_host, "%s (%s)" % (row["url"], item))
        for key in ("image", "logo"):
            for v in node.get(key) if isinstance(node.get(key), list) else [node.get(key)]:
                u = v if isinstance(v, str) else None
                if u and u.strip() and not is_absolute(u.strip()):
                    self.f.add("WARN", "SD-07", "relative image/logo URL(s) in JSON-LD (practice)", "%s (%s: %s)" % (row["url"], key, u.strip()))

    def node_values(self, row, node):
        for key in ("name", "url", "image", "sameAs"):
            v = node.get(key)
            for item in v if isinstance(v, list) else [v]:
                if isinstance(item, str) and not item.strip():
                    self.f.add("WARN", "SD-12", "empty JSON-LD value(s)", "%s (%s)" % (row["url"], key))
        types = types_of(node)
        if not (types & ORG_TYPES) or not (node.get("aggregateRating") or node.get("review")):
            return
        ident = url_value(node.get("url")) or url_value(node.get("@id"))
        target = self.resolve(row, row["url"], ident) if ident else None
        if target and self.is_site_itself(target):
            self.f.add("WARN", "SD-12", "self-rated Organization/LocalBusiness - ineligible when the entity controls the reviews about itself (heuristic ownership match)", "%s (%s)" % (row["url"], "/".join(sorted(t for t in types if isinstance(t, str)))))

    def is_site_itself(self, url):
        """The rated entity is the site: its url/@id is the site root or the homepage Organization's."""
        parts = urlsplit(url)
        root = parts.netloc.lower() in self.link_hosts and parts.path in ("", "/") and not parts.query
        return root or url_key(url) in self.home_org_keys

    def node_dates(self, row, node, now):
        parsed = {}
        for key in ("datePublished", "dateModified", "uploadDate"):
            if key not in node:
                continue
            p = parse_date(node[key])
            if p is None:
                self.f.add("WARN", "SD-13", "unparseable publication date(s)", "%s (%s: %s)" % (row["url"], key, str(node[key])[:40]))
                continue
            parsed[key] = p
            future = day_of(p) > (now + datetime.timedelta(days=1)).date() if p[0] else p[1] > now + datetime.timedelta(days=1)
            if future:
                self.f.add("WARN", "SD-13", "publication date(s) in the future", "%s (%s: %s)" % (row["url"], key, node[key]))
        pub, mod = parsed.get("datePublished"), parsed.get("dateModified")
        if pub and mod:
            earlier = day_of(mod) < day_of(pub) if pub[0] or mod[0] else mod[1] < pub[1]
            if earlier:
                self.f.add("FAIL", "SD-13", "dateModified earlier than datePublished", "%s (%s < %s)" % (row["url"], node["dateModified"], node["datePublished"]))

    @staticmethod
    def script_text(s):
        return "".join(s["text"])

    def script_kind(self, s):
        """What an inline classic script patches for crawlers that render, or None."""
        if s["attrs"].get("src") or s["attrs"].get("type", "").strip().lower() not in CLASSIC_TYPES | {"module"}:
            return None
        js = self.script_text(s)
        if any(marker in js for marker in FRAMEWORK_PAYLOADS):
            return None
        redirect = re.search(r"\b(?:window\.|document\.)?location(?:\.href)?\s*=(?!=)|\blocation\.(?:replace|assign)\s*\(", js)
        mapped = re.search(r"pathname|[\"']/[^\"'\s]*[\"']\s*:\s*[\"'](?:/|https?://)", js)
        if redirect and mapped:
            return "redirect"
        if re.search(r"[\"']robots[\"']|name=[\\\"']*robots", js) and re.search(r"createElement\(\s*[\"']meta|setAttribute\(|\.content\s*=", js):
            return "robots"
        if re.search(r"\bdocument\.title\s*=(?!=)", js):
            return "title"
        if "ld+json" in js and re.search(r"createElement\(\s*[\"']script|innerHTML|insertAdjacentHTML|textContent\s*=(?!=)|\.text\s*=(?!=)", js):
            return "json-ld"
        return None

    def check_scripts(self):
        """TS-39: redirects, robots, titles, and JSON-LD applied only by inline script."""
        labels = {"redirect": "redirect map or path redirect", "robots": "robots meta", "title": "document.title",
                  "json-ld": "JSON-LD injection or rewrite"}
        for row, page, _ in self.pages:
            self.f.ran_check("TS-39")
            for s in page.scripts:
                kind = self.script_kind(s)
                if kind:
                    self.f.add("WARN", "TS-39", "page(s) with a %s applied by script: reaches only crawlers that render (TS-39)" % labels[kind], row["url"])

    def check_copy(self):
        """TS-19 stale freshness years, LC-39 placeholder copy, TS-36 template leftovers."""
        for row, page, _ in self.pages:
            for cid in ("TS-19", "LC-39", "TS-36"):
                self.f.ran_check(cid)
            title = page.title or ""
            social = [c for k, c in page.metas if k.startswith(("og:", "twitter:"))]
            head_copy = [title] + page.meta("description") + social
            stale = next((f for f in [title] + page.meta("description") if self.stale_year(f)), None)
            if stale:
                self.f.add("WARN", "TS-19", "page(s) carry a past year as freshness in the title or description", '%s ("%s")' % (row["url"], stale[:80]))
            text = " ".join(" ".join(page.text).split())
            if re.search(r"\blorem ipsum\b", text, re.I):
                self.f.add("WARN", "LC-39", "page(s) show lorem ipsum", row["url"])
            for field in head_copy + [text]:
                m = PLACEHOLDER.search(field) or PLACEHOLDER_WORDS.search(field)
                if m:
                    self.f.add("WARN", "LC-39", "page(s) show bracket placeholder copy", "%s (%s)" % (row["url"], m.group(0)[:60]))
                    break
            for v in page.attr_values:
                if PLACEHOLDER_HOSTS.search(v):
                    self.f.add("WARN", "TS-36", "page(s) link or load template placeholder hosts", "%s (%s)" % (row["url"], v[:80]))
                    break
            if any("{{" in v or "}}" in v for v in head_copy):
                self.f.add("WARN", "TS-36", "page(s) with unrendered {{ }} template tags in title/meta", row["url"])
            starter = next((v for v in [title] + page.meta("description") if STARTER_COPY.match(v.strip())), None)
            if starter:
                self.f.add("WARN", "TS-36", "page(s) keep a starter template's default title or description", "%s (%s)" % (row["url"], starter.strip()))

    def stale_year(self, text):
        for rx in FRESHNESS:
            for m in rx.finditer(text):
                year = int(m.group(1))
                around = text[max(0, m.start(1) - 30):m.start(1)] + " " + text[m.end(1):m.end(1) + 20]
                if self.year - FRESHNESS_YEARS <= year < self.year and not NOT_FRESHNESS.search(around):
                    return year
        return None

    def check_head(self):
        """PF-10 blocking font loaders; PF-21 render-blocking third-party head resources; AA-29 script hosts."""
        owned = PLATFORM_HOSTS.get(self.platform, ())
        blocking, platform_hits = {}, set()
        for row, page, _ in self.pages:
            for cid in ("PF-10", "PF-21", "AA-29"):
                self.f.ran_check(cid)
            site = registrable(host_of(row["url"]))
            for s in page.scripts:
                a = s["attrs"]
                kind = a.get("type", "").strip().lower()
                src = (self.resolve(row, row["url"], a["src"]) or "") if a.get("src") else ""
                sync = kind in CLASSIC_TYPES and "async" not in a and "defer" not in a
                host = host_of(src) if src.lower().startswith(("http:", "https:")) else ""
                if host and registrable(host) != site:
                    self.script_hosts.setdefault(host, set()).add(row["url"])
                if s["head"] and sync and src and re.search(r"(webfont\.js|webfontloader)", urlsplit(src).path, re.I):
                    self.f.add("WARN", "PF-10", "page(s) load a font loader synchronously in the head", "%s (%s)" % (row["url"], src[:80]))
                if s["head"] and not a.get("src") and kind in CLASSIC_TYPES and "WebFont.load(" in self.script_text(s):
                    self.f.add("WARN", "PF-10", "page(s) call WebFont.load inline in the head", row["url"])
                if s["head"] and sync and host and registrable(host) != site:
                    self.blocking(blocking, platform_hits, owned, host, row["url"])
            for st in page.styles:
                if FONT_HOSTS.search("".join(st["text"])):
                    self.f.add("WARN", "PF-10", "page(s) @import a font host in an inline style", row["url"])
            for href, media in page.sheets:
                host = host_of(self.resolve(row, row["url"], href) or "")
                if host and registrable(host) != site and media != "print":
                    self.blocking(blocking, platform_hits, owned, host, row["url"])
        owned_note = " (platform-owned, not counted: %s)" % ", ".join(sorted(platform_hits)) if platform_hits else ""
        for host in sorted(blocking, key=lambda h: (-len(blocking[h]), h)):
            self.f.add("WARN", "PF-21", "third-party host(s) render-blocking in the head" + owned_note, "%s (%d page%s)" % (host, len(blocking[host]), "" if len(blocking[host]) == 1 else "s"))
        self.owned_note = owned_note

    @staticmethod
    def blocking(blocking, platform_hits, owned, host, url):
        if any(host == h or host.endswith("." + h) for h in owned):
            platform_hits.add(host)
        else:
            blocking.setdefault(host, set()).add(url)

    def collect_links(self):
        """links.txt: followed links on BASE_URL's host pair that Googlebot may crawl; stores: app store links."""
        for row, page, _ in self.pages:
            base = (self.resolve(row, row["url"], page.base) if page.base else None) or row["url"]
            for key, prefix in (("apple-itunes-app", "https://apps.apple.com/app/id"), ("google-play-app", "https://play.google.com/store/apps/details?id=")):
                for content in page.meta(key):
                    m = re.search(r"app-id=([\w.]+)", content)
                    if m:
                        self.stores[prefix + m.group(1)] = "own"
            for href, rel, chrome in page.anchors:
                url = self.resolve(row, base, href)
                if url is None:
                    continue
                url = url.split("#", 1)[0]
                low = url.lower()
                if STORE_LINK.match(low) and self.stores.get(url) != "own":
                    self.stores[url] = "own" if chrome else "content"
                parts = urlsplit(url)
                if not low.startswith(("http://", "https://")) or "nofollow" in rel.split():
                    continue
                if parts.netloc.lower() not in self.link_hosts or "/cdn-cgi/" in parts.path:
                    continue
                if self.robots and not self.robots.allowed(url):
                    continue
                self.links.add(url)
            for v in page.attr_values:
                if STORE_LINK.match(v.strip().lower()):
                    self.stores.setdefault(v.strip(), "content")

    def summary(self):
        out = []
        fams = {(urlsplit(r["url"]).path.strip("/").split("/") or [""])[0] for r, _, _ in self.pages}
        n = self.notes
        if n["transfer"]:
            out.append(("WARN", "SAMPLE", "%d page(s) not fully fetched (timeout, size cap, or transfer error) - not analyzed: %s" % (len(n["transfer"]), ", ".join(n["transfer"][:EXAMPLES]))))
        if n["blocked"]:
            out.append(("WARN", "SAMPLE", "%d page(s) blocked to the audit client - not analyzed: %s" % (len(n["blocked"]), ", ".join(n["blocked"][:EXAMPLES]))))
        if not self.pages:
            out.insert(0, ("SKIP", "SAMPLE", "no sampled page answered 200 with HTML - page checks not run"))
            return out
        extra = []
        if len(self.rows) == 1:
            extra.append("homepage only: no usable sitemap URLs; its links still feed TS-40")
        if n["status"]:
            extra.append("%d URL(s) that redirected or failed not analyzed" % n["status"])
        if n["head"]:
            extra.append("%d file(s) checked by HEAD only" % n["head"])
        if n["not_html"]:
            extra.append("%d non-HTML response(s) skipped" % n["not_html"])
        if self.noindex_left_out:
            left = self.noindex_left_out
            extra.append("%d noindex page(s) left out of the per-page checks: %s%s" % (len(left), ", ".join(left[:3]), ", ..." if len(left) > 3 else ""))
        anchor = "sampled %d page(s) across %d URL famil%s%s" % (len(self.pages), len(fams), "y" if len(fams) == 1 else "ies", " (%s)" % "; ".join(extra) if extra else "")
        out.insert(0, ("PASS", "SAMPLE", anchor))
        return out

    def run(self):
        self.load()
        indexing = self.check_indexing()
        self.check_index()
        self.check_titles()
        self.check_server_content()
        self.check_pages()
        self.check_hreflang()
        self.check_security_headers()
        self.check_favicon()
        self.check_structured()
        self.check_scripts()
        self.check_copy()
        self.check_head()
        self.collect_links()
        hosts = sorted(self.script_hosts)
        passes = {
            "TS-22": "sampled sitemap URLs answer 200 directly" + (" and are crawlable" if self.ignore_noindex or self.noindex_fails else ", indexable and crawlable"),
            "TS-32": "sampled pages carry their own titles, canonicals, and content in the server HTML",
            "TS-13": "sampled pages other than the homepage have their own titles and meta descriptions",
            "TS-14": "sampled indexable pages other than the homepage declare one absolute canonical in <head> or a Link header",
            "TS-15": "no sampled noindex page names a canonical elsewhere",
            "TS-28": "sampled responses send HSTS (https), an enforcing CSP and a framing restriction, without X-Powered-By",
            "TS-42": "hreflang languages and regions valid (script subtags checked by shape), URLs fully qualified, self-referenced, and reciprocal among sampled pages",
            "TS-44": "sampled pages declare <html lang>",
            "TS-45": "sampled indexable pages have an H1",
            "SD-10": "every JSON-LD block on the sampled pages parses",
            "SD-07": "JSON-LD entity, breadcrumb, and image URLs match the canonical host",
            "SD-12": "no empty JSON-LD values or self-rated organizations",
            "SD-13": "JSON-LD publication dates parse, are ordered, and are not in the future",
            "TS-39": "no redirects, robots, titles, or JSON-LD applied by inline script",
            "TS-19": "no past-year freshness stamps in titles or descriptions",
            "LC-39": "no lorem ipsum or bracket placeholder copy",
            "TS-36": "no template placeholder hosts, unrendered tags, or malformed URLs",
            "PF-10": "no synchronous font loader or font-host @import",
            "PF-21": "no render-blocking third-party head resources" + self.owned_note,
            "AA-29": "third-party script hosts (%d): %s" % (len(hosts), ", ".join(hosts) or "none"),
        }
        return self.summary() + indexing + self.f.lines(passes) + self.image_lines()

    def image_lines(self):
        """MD-01: images without an alt attribute on indexable pages (alt="" marks a decorative image and counts)."""
        if self.missing_alt:
            total = sum(self.missing_alt.values())
            pages = ["%s (%d)" % (u, n) for u, n in self.missing_alt.items()]
            more = ", ..." if len(pages) > EXAMPLES else ""
            return [("WARN", "MD-01", "%d image(s) without an alt attribute on %d page(s): %s%s" % (total, len(pages), ", ".join(pages[:EXAMPLES]), more))]
        if self.images_seen:
            return [("PASS", "MD-01", "every image on the sampled indexable pages has an alt attribute (alt=\"\" marks a decorative image)")]
        return []


def read_manifest(path):
    names = ("url", "exit", "code", "redirects", "final", "type", "body", "headers", "location", "listed", "walled")
    rows = []
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            cells = (line.rstrip("\n").split("\t") + [""] * len(names))[:len(names)]
            row = dict(zip(names, cells))
            row["listed"] = row["listed"] == "1"
            rows.append(row)
    return rows


def read_robots(path):
    if not path:
        return None
    with open(path, encoding="utf-8", errors="replace") as fh:
        return Robots(fh.read().lstrip("\ufeff"))


def favicon_outcome(folder, fid, url):
    """One icon file's (outcome, detail): ok, missing, catch-all, unsupported, or unverified."""
    row_path = os.path.join(folder, fid + ".row")
    if not os.path.exists(row_path):
        return "unverified", "%s (not fetched)" % url
    with open(row_path, encoding="utf-8", errors="replace") as fh:
        cells = (fh.readline().rstrip("\n").split("\t") + [""] * 7)[:7]
    _, rc, code, _, _, _, location = cells
    wall_path = os.path.join(folder, fid + ".wall")
    wall = open(wall_path, encoding="utf-8").read().strip() if os.path.exists(wall_path) else ""
    if wall:
        return "unverified", "%s (blocked to the audit client: %s)" % (url, wall)
    if rc != "0":
        return "unverified", "%s (transfer error, curl exit %s)" % (url, rc)
    if code.startswith("3"):
        return "unverified", "%s (redirects to %s - not followed)" % (url, location or "no Location")
    if code in ("404", "410") or code.startswith("5"):
        return "missing", "%s (%s)" % (url, code)
    if code != "200":
        return "unverified", "%s (%s)" % (url, code)
    with open(os.path.join(folder, fid + ".body"), "rb") as fh:
        head = fh.read(512)
    if re.match(rb"(?:\xef\xbb\xbf)?\s*(?:<!--.*?-->\s*)*<(!doctype\s+html|html)", head, re.I | re.S):
        return "catch-all", "%s (an HTML page)" % url
    fmt = next((name for magic, name in FAVICON_MAGIC if head.startswith(magic)), None)
    if fmt:
        return "ok", "%s (%s)" % (url, fmt)
    return "unsupported", "%s (%s)" % (url, "SVG" if b"<svg" in head.lower() else "a format Google does not list")


def judge_favicons(list_path, folder, robots):
    """TS-43 verdict over the icons the homepage declares, from the files sample.sh fetched."""
    found = {}
    disallowed = []
    with open(list_path, encoding="utf-8") as fh:
        for line in fh:
            fid, url, scope = (line.rstrip("\n").split("\t") + ["", "", ""])[:3]
            if scope == "on":
                outcome = favicon_outcome(folder, fid, url)
                if robots and not robots.image_group and not robots.allowed(url):
                    disallowed.append(url)
                    if outcome[0] == "ok":
                        outcome = ("blocked", "%s, disallowed by robots.txt)" % outcome[1][:-1])
            elif scope == "off":
                outcome = ("unverified", "%s (on another host - not fetched)" % url)
            else:
                outcome = ("unsupported", "%s (not an http(s) URL Google can crawl)" % url)
            found.setdefault(outcome[0], []).append(outcome[1])
    note = " (robots.txt has a Googlebot-Image group, not evaluated)" if robots and robots.image_group else ""
    lines = []
    if found.get("ok"):
        lines.append(("PASS", "TS-43", "favicon file answers 200 in a format Google supports: %s%s" % (", ".join(found["ok"]), note)))
    elif found.get("catch-all") or found.get("unsupported") or found.get("blocked"):
        bad = found.get("blocked", []) + found.get("catch-all", []) + found.get("unsupported", []) + found.get("missing", [])
        unverified = found.get("unverified", [])
        lines.append(("WARN", "TS-43", "no verified favicon is a file Google can show (BMP, GIF, ICO, PNG, JPEG, PPM, TIFF, crawlable): %s%s"
                      % (", ".join(bad), "; not verified: " + ", ".join(unverified) if unverified else "")))
    elif found.get("missing") and not found.get("unverified"):
        lines.append(("FAIL", "TS-43", "every favicon the homepage declares answers 404/410/5xx: %s" % ", ".join(found["missing"])))
    else:
        lines.append(("SKIP", "TS-43", "favicon not verified: %s" % ", ".join(found.get("missing", []) + found.get("unverified", []))))
    if disallowed:
        lines.append(("WARN", "TS-43", "favicon URL(s) disallowed by robots.txt for Googlebot's group (the file needs Googlebot-Image): %s" % ", ".join(disallowed)))
    return lines


def main():
    if len(sys.argv) == 5 and sys.argv[1] == "--favicons":
        for status, cid, detail in judge_favicons(sys.argv[2], sys.argv[3], read_robots(sys.argv[4])):
            print("%s\t%s\t%s" % (status, cid, " ".join(detail.split())))
        return
    if len(sys.argv) != 8 or sys.argv[7] not in ("respect", "ignore"):
        sys.exit("usage: analyze-pages.py MANIFEST BASE_URL CURRENT_YEAR ROBOTS_PATH OUT_DIR PLATFORM respect|ignore\n"
                 "       analyze-pages.py --favicons LIST DIR ROBOTS_PATH")
    manifest, base_url, year, robots_path, out_dir, platform, noindex_mode = sys.argv[1:]
    robots = read_robots(robots_path)
    now = datetime.datetime.now(datetime.timezone.utc)
    audit = Audit(read_manifest(manifest), base_url.rstrip("/"), int(year), robots, platform, now, noindex_mode == "ignore")
    for status, cid, detail in audit.run():
        print("%s\t%s\t%s" % (status, cid, " ".join(detail.split())))
    with open(os.path.join(out_dir, "links.txt"), "w", encoding="utf-8") as fh:
        fh.writelines(u + "\n" for u in sorted(audit.links))
    with open(os.path.join(out_dir, "stores.txt"), "w", encoding="utf-8") as fh:
        fh.writelines("%s\t%s\n" % (kind, u) for u, kind in sorted(audit.stores.items()))
    with open(os.path.join(out_dir, "favicon.txt"), "w", encoding="utf-8") as fh:
        fh.writelines("%s\t%s\n" % icon for icon in audit.favicons)


if __name__ == "__main__":
    main()
