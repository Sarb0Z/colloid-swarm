#!/usr/bin/env python3
"""Turn exported CSV files into traffic make-up lines. No network.

Usage: python3 -I segments.py [--gsc DIR] [--brand TERM,...] [--csv FILE --dimension COL --metric COL]

--gsc DIR reads every *.csv in DIR with Clicks and Impressions columns (Search Console exports);
the first column is the dimension. --csv reads any export with a header row (lines starting
with # before the header are skipped). Output: `[STATUS] ID - detail`, then
`SUMMARY PASS=n WARN=n SKIP=n DATA=n`. Exit 0 when the script ran, 2 on a usage error or an
unreadable input file.
"""
import argparse
import csv
import io
import os
import sys

TOP_GSC = 5
TOP_CSV = 8
COVERAGE = 0.8


class UsageError(Exception):
    """A usage error or unreadable input; the message says what to fix."""


def percent(part, whole):
    value = 100.0 * part / whole if whole else 0.0
    return ("%.1f" % value).rstrip("0").rstrip(".") + "%"


def number(text, where):
    cleaned = text.strip().replace(",", "")
    try:
        return float(cleaned)
    except ValueError:
        raise UsageError("%s: '%s' is not a number" % (where, text))


def fmt(value):
    return "%d" % value if value == int(value) else "%g" % value


def read_rows(path):
    """Return (header, rows) of a CSV file: BOM, quoted cells and leading # lines accepted."""
    try:
        with open(path, "r", encoding="utf-8-sig", newline="") as handle:
            text = handle.read()
    except (OSError, UnicodeDecodeError) as err:
        raise UsageError("cannot read %s: %s" % (path, err))
    lines = text.splitlines()
    while lines and (lines[0].startswith("#") or not lines[0].strip()):
        lines.pop(0)
    parsed = list(csv.reader(io.StringIO("\n".join(lines))))
    if not parsed:
        return [], []
    rows = []
    for row in parsed[1:]:
        if not any(cell.strip() for cell in row):
            if rows:
                break  # a blank line ends the table; later sections are other tables
            continue
        rows.append(row)
    return [cell.strip() for cell in parsed[0]], rows


def aggregate(header, rows, dim_index, metric_index, where):
    totals = {}
    for row in rows:
        if len(row) <= max(dim_index, metric_index):
            continue
        key = row[dim_index].strip() or "(blank)"
        totals[key] = totals.get(key, 0.0) + number(row[metric_index], where)
    return totals


def ranked(totals):
    return sorted(totals.items(), key=lambda item: (-item[1], item[0]))


def top_text(totals, limit, total):
    return ", ".join("%s %s (%s)" % (key, fmt(val), percent(val, total)) for key, val in ranked(totals)[:limit])


def values_for_coverage(totals, total):
    running, count = 0.0, 0
    for _key, value in ranked(totals):
        running += value
        count += 1
        if running >= COVERAGE * total:
            break
    return count


class Report:
    def __init__(self, out):
        self.out = out
        self.counts = {"PASS": 0, "WARN": 0, "SKIP": 0, "DATA": 0}

    def line(self, status, ident, detail):
        self.counts[status] += 1
        self.out.write("[%s] %s - %s\n" % (status, ident, detail))

    def summary(self):
        self.out.write("SUMMARY PASS=%(PASS)d WARN=%(WARN)d SKIP=%(SKIP)d DATA=%(DATA)d\n" % self.counts)


def find_column(header, name):
    wanted = name.strip().lower()
    for index, cell in enumerate(header):
        if cell.lower() == wanted:
            return index
    return None


def load_gsc(directory):
    """Return a list of dicts for the Search Console files in directory."""
    if not os.path.isdir(directory):
        raise UsageError("%s is not a folder" % directory)
    found = []
    for name in sorted(os.listdir(directory)):
        if not name.lower().endswith(".csv"):
            continue
        path = os.path.join(directory, name)
        header, rows = read_rows(path)
        clicks, impressions = find_column(header, "Clicks"), find_column(header, "Impressions")
        if clicks is None or impressions is None:
            continue
        click_totals = aggregate(header, rows, 0, clicks, path)
        impression_total = sum(aggregate(header, rows, 0, impressions, path).values())
        found.append({"file": name, "dimension": header[0], "clicks": click_totals,
                      "total": sum(click_totals.values()), "impressions": impression_total})
    return found


def report_gsc(directory, brand_terms, report):
    files = load_gsc(directory)
    if not files:
        report.line("SKIP", "SG-01", "no file in %s has both a Clicks and an Impressions column" % directory)
        return
    for item in files:
        total = item["total"]
        report.line("DATA", "SG-01", "%s (%s): clicks %s, impressions %s; top %d: %s; %d value(s) make up 80%% of clicks" % (
            item["dimension"], item["file"], fmt(total), fmt(item["impressions"]), TOP_GSC,
            top_text(item["clicks"], TOP_GSC, total), values_for_coverage(item["clicks"], total)))
    queries = next((f for f in files if "quer" in f["dimension"].lower()), None)
    if not brand_terms:
        report.line("SKIP", "SG-02", "no --brand terms given")
    elif queries is None:
        report.line("SKIP", "SG-02", "no file with a query dimension in %s" % directory)
    else:
        total = queries["total"]
        brand = sum(v for k, v in queries["clicks"].items() if any(t in k.lower() for t in brand_terms))
        report.line("DATA", "SG-02", "queries containing %s: %s of %s clicks (%s); other queries: %s (%s)" % (
            "/".join(brand_terms), fmt(brand), fmt(total), percent(brand, total),
            fmt(total - brand), percent(total - brand, total)))
    if queries is not None:
        larger = max((f for f in files if f is not queries), key=lambda f: f["total"], default=None)
        if larger is not None and larger["total"] > queries["total"]:
            report.line("DATA", "SG-03", "the listed queries account for %s of %s clicks (%s) in %s; the rest are queries Search Console does not list" % (
                fmt(queries["total"]), fmt(larger["total"]), percent(queries["total"], larger["total"]), larger["file"]))


def report_csv(path, dimension, metric, report):
    header, rows = read_rows(path)
    dim_index, metric_index = find_column(header, dimension), find_column(header, metric)
    for name, index in (("dimension", dim_index), ("metric", metric_index)):
        if index is None:
            raise UsageError("%s has no %s column '%s'; columns found: %s" % (
                path, name, dimension if name == "dimension" else metric, ", ".join(header) or "none"))
    totals = aggregate(header, rows, dim_index, metric_index, path)
    total = sum(totals.values())
    report.line("DATA", "SG-04", "%s by %s: total %s; top %d: %s" % (
        header[metric_index], header[dim_index], fmt(total), TOP_CSV, top_text(totals, TOP_CSV, total)))


def build_parser():
    parser = argparse.ArgumentParser(prog="segments.py", description="Traffic make-up from exported CSV files.")
    parser.add_argument("--gsc", metavar="DIR", help="folder of Search Console exports")
    parser.add_argument("--brand", default="", metavar="TERM,...", help="brand terms, comma separated")
    parser.add_argument("--csv", metavar="FILE", help="any export with a header row")
    parser.add_argument("--dimension", metavar="COL")
    parser.add_argument("--metric", metavar="COL")
    return parser


def main(argv, out):
    parser = build_parser()
    args = parser.parse_args(argv)
    if not args.gsc and not args.csv:
        parser.error("give --gsc DIR, --csv FILE, or both")
    if args.csv and not (args.dimension and args.metric):
        parser.error("--csv needs --dimension and --metric")
    if (args.dimension or args.metric) and not args.csv:
        parser.error("--dimension and --metric need --csv")
    terms = [t.strip().lower() for t in args.brand.split(",") if t.strip()]
    report = Report(out)
    try:
        if args.gsc:
            report_gsc(args.gsc, terms, report)
        if args.csv:
            report_csv(args.csv, args.dimension, args.metric, report)
    except UsageError as err:
        sys.stderr.write("segments.py: %s\n" % err)
        return 2
    report.summary()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:], sys.stdout))
