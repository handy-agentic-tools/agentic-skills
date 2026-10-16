#!/usr/bin/env python3
USAGE = """Pinned-condition page measurement, for before/after comparison.

Two subcommands:

  capture   load a URL under explicitly pinned conditions, assert those conditions
            actually took, then record computed styles + geometry for named selectors
  compare   diff two capture directories, refusing to report deltas when the runs
            were not taken under the same conditions

The script has no idea what a "theme" or a "locale" is. It takes mechanical
primitives (cookies, headers, media emulation, pre-eval JS) and the caller supplies
the meaning. That is deliberate: a --theme flag would have to guess the mechanism
per project, and a flag that silently does nothing manufactures exactly the false
confidence this tool exists to prevent.

Requires: the skill's own venv (Homebrew python is PEP 668 externally managed and
    refuses a system-wide install). This script re-execs into it automatically.
    See references/delta-harness.md §5.
Browser binaries: pass --executable-path to reuse a build already on disk (see
    scripts/find_build.py) instead of downloading a third copy.
"""

import argparse
import json
import os
import pathlib
import sys

try:
    from playwright.sync_api import sync_playwright
except ImportError:
    _venv = pathlib.Path(__file__).resolve().parent.parent / ".venv/bin/python"
    if _venv.exists() and not os.environ.get("_HARNESS_REEXEC"):
        os.environ["_HARNESS_REEXEC"] = "1"
        os.execv(str(_venv), [str(_venv), *sys.argv])
    sys.exit(
        "playwright is not installed, and the skill's venv is missing or broken.\n"
        "Rebuild it:\n"
        "  D=~/.claude/skills/flp-browser-audit\n"
        "  python3 -m venv $D/.venv && $D/.venv/bin/pip install playwright\n"
        "This package is separate from the browser builds the MCP servers use."
    )

PINNED_SAFE = ("url", "engine", "browser_version", "executable_path")
PINNED_CORRUPTING = ("viewport", "headed", "cookies", "headers", "emulate_media",
                     "eval_before", "selectors", "asserts", "wait_until", "wait_for",
                     "wait_ms")
PINNED = PINNED_SAFE + PINNED_CORRUPTING


NODE_CAP = 10
TEXT_CAP = 300

MEASURE_JS = """
([selectors, cap, textCap]) => {
  const out = {};
  for (const sel of selectors) {
    const nodes = Array.from(document.querySelectorAll(sel));
    out[sel] = {
      count: nodes.length,
      nodes: nodes.slice(0, cap).map(el => {
        const cs = getComputedStyle(el);
        const styles = {};
        for (const prop of cs) styles[prop] = cs.getPropertyValue(prop);
        const r = el.getBoundingClientRect();
        return {
          rect: {x: r.x, y: r.y, width: r.width, height: r.height,
                 top: r.top, right: r.right, bottom: r.bottom, left: r.left},
          styles: styles,
          text: (el.textContent || '').trim().slice(0, textCap),
          textLength: (el.textContent || '').trim().length,
        };
      }),
    };
  }
  return {
    selectors: out,
    page: {
      scrollWidth: document.documentElement.scrollWidth,
      scrollHeight: document.documentElement.scrollHeight,
      clientWidth: document.documentElement.clientWidth,
      clientHeight: document.documentElement.clientHeight,
      lang: document.documentElement.lang || null,
      colorScheme: getComputedStyle(document.documentElement).colorScheme || null,
    },
  };
}
"""


def parse_pairs(items, sep, what):
    out = {}
    for raw in items or []:
        if sep not in raw:
            sys.exit(f"bad --{what} {raw!r}: expected NAME{sep}VALUE")
        k, v = raw.split(sep, 1)
        out[k.strip()] = v.strip()
    return out


def cmd_capture(a):
    out = pathlib.Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    for stale in ("params.json", "measurements.json", "deltas.json", "screenshot.png"):
        (out / stale).unlink(missing_ok=True)

    viewport_w, _, viewport_h = a.viewport.partition("x")
    if not viewport_h:
        sys.exit(f"bad --viewport {a.viewport!r}: expected WIDTHxHEIGHT, e.g. 1440x900")
    try:
        viewport = {"width": int(viewport_w), "height": int(viewport_h)}
    except ValueError:
        sys.exit(f"bad --viewport {a.viewport!r}: both parts must be integers, e.g. 1440x900")

    if a.executable_path is not None and not a.executable_path.strip():
        sys.exit("--executable-path is empty; find_build.py probably failed. "
                 "Run it on its own to see why, or omit the flag to use the venv's build.")

    params = {
        "url": a.url,
        "engine": a.engine,
        "viewport": viewport,
        "cookies": parse_pairs(a.cookie, "=", "cookie"),
        "headers": {k.lower(): v for k, v in parse_pairs(a.header, ":", "header").items()},
        "emulate_media": {k.replace("-", "_"): v for k, v in
                          parse_pairs(a.emulate_media, "=", "emulate-media").items()},
        "eval_before": list(a.eval_before or []),
        "selectors": sorted(a.selector),
        "asserts": list(a.assert_ or []),
        "executable_path": a.executable_path,
        "wait_until": a.wait_until,
        "wait_for": a.wait_for,
        "wait_ms": a.wait_ms,
        "headed": bool(a.headed),
        "browser_version": None,
    }

    with sync_playwright() as p:
        launcher = getattr(p, a.engine)
        launch_kw = {"headless": not a.headed}
        if a.executable_path:
            launch_kw["executable_path"] = a.executable_path
        try:
            browser = launcher.launch(**launch_kw)
        except Exception as e:
            hint = ""
            if a.executable_path:
                venv_pw = pathlib.Path(__file__).resolve().parent.parent / ".venv/bin/playwright"
                hint = (
                    f"\n--executable-path was set, so the likely cause is a build too far "
                    f"from this venv's playwright version. Point at a closer build, or let "
                    f"the venv fetch its own:\n  {venv_pw} install {a.engine}"
                )
            sys.exit(f"could not launch {a.engine}: {e}{hint}")
        params["browser_version"] = browser.version

        ctx_kw = {"viewport": params["viewport"]}
        if params["headers"]:
            ctx_kw["extra_http_headers"] = params["headers"]
        ctx = browser.new_context(**ctx_kw)

        if params["cookies"]:
            from urllib.parse import urlparse
            parsed = urlparse(a.url)
            if parsed.scheme not in ("http", "https"):
                browser.close()
                sys.exit(f"--cookie needs an http(s) URL; {parsed.scheme or 'no'}:// has no "
                         "cookie domain, so the cookies would be set against a host the "
                         "page never matches and silently do nothing.")
            ctx.add_cookies([
                {"name": k, "value": v, "domain": parsed.hostname, "path": "/"}
                for k, v in params["cookies"].items()
            ])

        page = ctx.new_page()
        if params["emulate_media"]:
            try:
                page.emulate_media(**params["emulate_media"])
            except Exception as e:
                browser.close()
                sys.exit(f"bad --emulate-media {params['emulate_media']}: {e}\n"
                         "keys: media, color_scheme, reduced_motion, forced_colors, contrast")

        page.goto(a.url, wait_until=a.wait_until)
        for js in params["eval_before"]:
            page.evaluate(js)
        if a.wait_for:
            page.wait_for_selector(a.wait_for, timeout=a.timeout)
        if a.wait_ms:
            page.wait_for_timeout(a.wait_ms)

        failed = []
        for expr in params["asserts"]:
            try:
                ok = page.evaluate(f"() => !!({expr})")
            except Exception as e:
                failed.append(f"{expr}  → threw: {e}")
                continue
            if not ok:
                failed.append(f"{expr}  → falsy")
        if failed:
            browser.close()
            sys.exit("assert failed, refusing to measure:\n  " + "\n  ".join(failed))

        try:
            measurements = page.evaluate(MEASURE_JS, [params["selectors"], NODE_CAP, TEXT_CAP])
        except Exception as e:
            browser.close()
            sys.exit(f"measurement failed - usually an invalid CSS selector among "
                     f"{params['selectors']}:\n{e}")
        page.screenshot(path=str(out / "screenshot.png"), full_page=a.full_page)
        browser.close()

    (out / "params.json").write_text(json.dumps(params, indent=2, sort_keys=True))
    (out / "measurements.json").write_text(json.dumps(measurements, indent=2, sort_keys=True))

    print(f"captured -> {out}")
    for sel, d in measurements["selectors"].items():
        print(f"  {sel}: {d['count']} match(es)")

    missing = [s for s, d in measurements["selectors"].items() if d["count"] == 0]
    if missing:
        print("WARNING: selectors matched nothing: " + ", ".join(missing))
        print("  A selector matching nothing in both runs produces a zero delta,")
        print("  which reads as 'no regression'.")

    truncated = [f"{s} ({d['count']})" for s, d in measurements["selectors"].items()
                 if d["count"] > NODE_CAP]
    if truncated:
        print(f"WARNING: only the first {NODE_CAP} nodes measured for: " + ", ".join(truncated))
        print(f"  count is diffed, so a node appearing or disappearing past {NODE_CAP} still")
        print("  shows up; a property change on those nodes does not. Narrow the selector")
        print("  if the nodes past the cap matter.")

    long_text = [f"{s}[{i}] ({n['textLength']} chars)"
                 for s, d in measurements["selectors"].items()
                 for i, n in enumerate(d["nodes"]) if n["textLength"] > TEXT_CAP]
    if long_text:
        print(f"WARNING: text captured only to {TEXT_CAP} chars for: " + ", ".join(long_text))
        print(f"  Past character {TEXT_CAP} only a length change is visible (textLength is")
        print("  diffed); a same-length rewording is not. Narrow the selector if the")
        print("  exact wording matters.")

    print("screenshot.png is an artifact for a human - it is not part of the delta.")


def flatten_node(node, prefix):
    flat = {}
    for k, v in node["rect"].items():
        flat[f"{prefix}.rect.{k}"] = v
    for k, v in node["styles"].items():
        flat[f"{prefix}.style.{k}"] = v
    flat[f"{prefix}.text"] = node["text"]
    flat[f"{prefix}.textLength"] = node["textLength"]
    return flat


def flatten(measurements):
    flat = {}
    for k, v in measurements["page"].items():
        flat[f"page.{k}"] = v
    for sel, d in measurements["selectors"].items():
        flat[f"{sel}.count"] = d["count"]
        for i, node in enumerate(d["nodes"]):
            flat.update(flatten_node(node, f"{sel}[{i}]"))
    return flat


def cmd_compare(a):
    before_dir, after_dir = pathlib.Path(a.before), pathlib.Path(a.after)

    dest = after_dir / "deltas.json"
    dest.unlink(missing_ok=True)

    try:
        pb = json.loads((before_dir / "params.json").read_text())
        pa = json.loads((after_dir / "params.json").read_text())
        mb = json.loads((before_dir / "measurements.json").read_text())
        ma = json.loads((after_dir / "measurements.json").read_text())
    except FileNotFoundError as e:
        sys.exit(f"missing capture file: {e}")

    if before_dir.resolve() == after_dir.resolve():
        sys.exit("before and after are the same directory - that always reports "
                 "no difference, which is the most confident false green there is.")

    allowed = set(a.allow_differ or [])
    unknown = allowed - set(PINNED)
    if unknown:
        sys.exit(f"--allow-differ names unknown field(s): {', '.join(sorted(unknown))}\n"
                 f"pinned fields are: {', '.join(PINNED)}")

    mismatched = [f for f in PINNED if pb.get(f) != pa.get(f) and f not in allowed]
    if mismatched:
        lines = [f"  {f}:\n    before: {json.dumps(pb.get(f))}\n    after:  {json.dumps(pa.get(f))}"
                 for f in mismatched]
        corrupting_here = [f for f in mismatched if f in PINNED_CORRUPTING]
        warn = ""
        if corrupting_here:
            warn = ("\nNOTE: " + ", ".join(corrupting_here) + " would invalidate the WHOLE "
                    "report, not just that field - allowing them measures your conditions "
                    "rather than your change.")
        sys.exit(
            "refusing to compare - the two runs were not taken under the same conditions:\n"
            + "\n".join(lines)
            + "\n\nA delta across differing conditions measures the conditions, not the change.\n"
              "If a difference is intentional (e.g. local vs deployed URL), say so:\n"
              "  --allow-differ " + " --allow-differ ".join(mismatched) + warn
        )

    fb, fa = flatten(mb), flatten(ma)
    deltas, appeared, disappeared = [], [], []
    for key in sorted(set(fb) | set(fa)):
        if key not in fb:
            appeared.append(key)
        elif key not in fa:
            disappeared.append(key)
        elif fb[key] != fa[key]:
            deltas.append({"key": key, "before": fb[key], "after": fa[key]})

    corrupting = sorted(allowed & set(PINNED_CORRUPTING))
    report = {
        "before": str(before_dir),
        "after": str(after_dir),
        "intentional_differences": sorted(allowed),
        "delta_invalidated_by": corrupting,
        "changed": deltas,
        "appeared": appeared,
        "disappeared": disappeared,
    }
    dest.write_text(json.dumps(report, indent=2))

    if allowed:
        print("declared-different conditions: " + ", ".join(sorted(allowed)))
    if corrupting:
        print("WARNING: " + ", ".join(corrupting) + " differ between the runs.")
        print("  These do not affect one key each - they move the whole measurement.")
        print("  Treat every delta below as describing the changed conditions, not")
        print("  your change. Recorded in deltas.json as delta_invalidated_by.")
    if not deltas and not appeared and not disappeared:
        print("no measured difference across the captured selectors.")
        print("That is only meaningful for what was actually captured - "
              "selectors not listed were not measured.")
    else:
        print(f"{len(deltas)} changed, {len(appeared)} appeared, {len(disappeared)} disappeared")
        for d in deltas[:a.limit]:
            print(f"  {d['key']}: {d['before']!r} → {d['after']!r}")
        if len(deltas) > a.limit:
            print(f"  … {len(deltas) - a.limit} more in {dest}")
    print(f"full report → {dest}")


def main():
    ap = argparse.ArgumentParser(description=USAGE,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)

    c = sub.add_parser("capture", help="measure a page under pinned conditions")
    c.add_argument("--url", required=True)
    c.add_argument("--out", required=True, help="output directory for this capture")
    c.add_argument("--selector", action="append", required=True,
                   help="CSS selector to measure; repeatable")
    c.add_argument("--engine", default="chromium", choices=["chromium", "firefox", "webkit"])
    c.add_argument("--executable-path", help="reuse a browser build already on disk")
    c.add_argument("--viewport", default="1440x900", help="WIDTHxHEIGHT")
    c.add_argument("--cookie", action="append", help="NAME=VALUE; repeatable")
    c.add_argument("--header", action="append", help='"Name: value"; repeatable')
    c.add_argument("--emulate-media", action="append",
                   help="KEY=VALUE, e.g. color_scheme=dark; repeatable")
    c.add_argument("--eval-before", action="append",
                   help="JS evaluated after load, before measuring; repeatable")
    c.add_argument("--assert", dest="assert_", action="append",
                   help="JS expression that must be truthy or the run aborts; repeatable")
    c.add_argument("--wait-for", help="CSS selector to wait for before measuring")
    c.add_argument("--wait-ms", type=int, help="extra settle time in ms")
    c.add_argument("--wait-until", default="load",
                   choices=["load", "domcontentloaded", "networkidle", "commit"])
    c.add_argument("--timeout", type=int, default=10000)
    c.add_argument("--full-page", action="store_true")
    c.add_argument("--headed", action="store_true")
    c.set_defaults(func=cmd_capture)

    d = sub.add_parser("compare", help="diff two captures")
    d.add_argument("before")
    d.add_argument("after")
    d.add_argument("--allow-differ", action="append",
                   help="pinned field allowed to differ; repeatable. Interpretable after "
                        f"allowing: {', '.join(PINNED_SAFE)}. Invalidates the whole report: "
                        f"{', '.join(PINNED_CORRUPTING)}")
    d.add_argument("--limit", type=int, default=25, help="deltas printed to stdout")
    d.set_defaults(func=cmd_compare)

    a = ap.parse_args()
    a.func(a)


if __name__ == "__main__":
    main()
