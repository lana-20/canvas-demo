#!/usr/bin/env python3
"""All three tools, one language, one process model.

The earlier comparisons were apples-to-oranges: vibium via a Go CLI spawning a
process per command, Playwright in-process Node, Selenium in-process Python. That
confounds any timing claim and leaves vibium's own Python client untested.

This runs identical probes from Python against vibium, Playwright and Selenium:

  A  coordinate mapping + click        does C8 reproduce
  B  JS exception detail               does the client surface the message
  C  pre-load script injection         can Math.random be stubbed before load
  D  backing-store extraction          toDataURL round trip
  T  wall-clock per probe              now genuinely comparable

    python3 compare-python.py

Needs: vibium, playwright, selenium importable. Playwright and Selenium fetch
their own drivers/browsers.
"""
import base64
import json
import os
import time
import traceback

URL = os.environ.get("AUT_URL", "https://testtrack.org/canvas-demo")
SEL = os.environ.get("CANVAS_SEL", "#terrain-map-canvas")
HEADLESS = os.environ.get("HEADLESS", "1") == "1"

CORRECT_EXPR = f"""(() => {{
  const c = document.querySelector('{SEL}');
  const r = c.getBoundingClientRect(), s = getComputedStyle(c);
  const n = v => parseFloat(v) || 0;
  const bl = n(s.borderLeftWidth) + n(s.paddingLeft);
  const bt = n(s.borderTopWidth) + n(s.paddingTop);
  const cw = r.width  - bl - n(s.borderRightWidth)  - n(s.paddingRight);
  const ch = r.height - bt - n(s.borderBottomWidth) - n(s.paddingBottom);
  return JSON.stringify({{ox: r.left + bl, oy: r.top + bt, bl, bt,
                          sx: c.width / cw, sy: c.height / ch}});
}})()"""

CORRECT_JS = f"""
  const c = document.querySelector('{SEL}');
  const r = c.getBoundingClientRect(), s = getComputedStyle(c);
  const n = v => parseFloat(v) || 0;
  const bl = n(s.borderLeftWidth) + n(s.paddingLeft);
  const bt = n(s.borderTopWidth) + n(s.paddingTop);
  const cw = r.width  - bl - n(s.borderRightWidth)  - n(s.paddingRight);
  const ch = r.height - bt - n(s.borderBottomWidth) - n(s.paddingBottom);
  return JSON.stringify({{ox: r.left + bl, oy: r.top + bt, bl, bt,
                          sx: c.width / cw, sy: c.height / ch}});
"""
READOUT_EXPR = "(document.body.innerText.match(/Grid Position:\\s*\\(([^)]*)\\)/)||[])[1] || null"
READOUT_JS   = "return " + READOUT_EXPR
GRAB_EXPR = f"document.querySelector('{SEL}').toDataURL().slice(22)"
GRAB_JS   = "return " + GRAB_EXPR
THROW = "(() => { throw new Error('CUSTOM_MESSAGE_HERE') })()"
SEED_BODY = ("let s = 42; Math.random = () => "
             "{ s = (s * 1664525 + 1013904223) % 4294967296; return s / 4294967296; };")
STUB_EXPR  = "Math.random.toString().indexOf('1664525') !== -1"
STUB_CHECK = "return " + STUB_EXPR

results = {}


def record(tool, key, value):
    results.setdefault(tool, {})[key] = value


def timed(tool, key, fn):
    t = time.time()
    try:
        out = fn()
    finally:
        record(tool, key + "_ms", int((time.time() - t) * 1000))
    return out


# ── vibium (Python client) ──────────────────────────────────────────────────
def run_vibium():
    from vibium import browser
    tool = "vibium-py"
    b = browser.start(headless=HEADLESS)
    try:
        ctx = b.new_context()

        # C · pre-load injection — the FR1 question
        try:
            ctx.add_init_script(SEED_BODY)
            record(tool, "preload_api", "context.add_init_script")
        except Exception as e:
            record(tool, "preload_api", f"FAILED {type(e).__name__}")

        p = ctx.new_page()
        timed(tool, "nav", lambda: p.go(URL))
        time.sleep(2)
        record(tool, "preload_active", bool(p.evaluate(STUB_EXPR)))

        # A · coordinate mapping
        geom = json.loads(timed(tool, "geom", lambda: p.evaluate(CORRECT_EXPR)))
        vx, vy = round(geom["ox"] + 100 / geom["sx"]), round(geom["oy"] + 100 / geom["sy"])
        p.evaluate("document.querySelector('%s').scrollIntoView({block:'center'})" % SEL)
        time.sleep(0.6)
        geom = json.loads(p.evaluate(CORRECT_EXPR))
        vx, vy = round(geom["ox"] + 100 / geom["sx"]), round(geom["oy"] + 100 / geom["sy"])
        timed(tool, "click", lambda: p.mouse.click(vx, vy))
        time.sleep(1)
        record(tool, "readout", p.evaluate(READOUT_EXPR))

        # B · exception detail — the #221 question
        try:
            p.evaluate(THROW)
            record(tool, "exception", "NO EXCEPTION RAISED")
        except Exception as e:
            record(tool, "exception", f"{type(e).__name__}: {str(e).splitlines()[0][:90]}")

        # D · pixel extraction
        png = timed(tool, "grab", lambda: base64.b64decode(p.evaluate(GRAB_EXPR)))
        record(tool, "png_bytes", len(png))
    finally:
        b.stop()


# ── Playwright (Python sync) ────────────────────────────────────────────────
def run_playwright():
    from playwright.sync_api import sync_playwright
    tool = "playwright-py"
    with sync_playwright() as pw:
        cache = os.path.join(os.path.expanduser("~"), "Library", "Caches", "ms-playwright")
        binpath = None
        if os.path.isdir(cache):
            builds = sorted((d for d in os.listdir(cache) if d.startswith("chromium-")),
                            key=lambda d: int(d.split("-")[1]))
            for d in reversed(builds):
                cand = os.path.join(cache, d, "chrome-mac-x64",
                                    "Google Chrome for Testing.app", "Contents",
                                    "MacOS", "Google Chrome for Testing")
                if os.path.exists(cand):
                    binpath = cand
                    break
        kw = {"headless": HEADLESS, "args": ["--no-sandbox", "--use-mock-keychain"]}
        if binpath:
            kw["executable_path"] = binpath
        b = pw.chromium.launch(**kw)
        try:
            ctx = b.new_context(viewport={"width": 1200, "height": 1182})
            ctx.add_init_script(SEED_BODY)
            record(tool, "preload_api", "context.add_init_script")
            p = ctx.new_page()
            timed(tool, "nav", lambda: p.goto(URL, wait_until="load"))
            time.sleep(2)
            record(tool, "preload_active", bool(p.evaluate(STUB_CHECK.replace("return ", ""))))

            p.locator(SEL).scroll_into_view_if_needed()
            time.sleep(0.6)
            geom = json.loads(timed(tool, "geom", lambda: p.evaluate("() => {%s}" % CORRECT_JS)))
            vx, vy = round(geom["ox"] + 100 / geom["sx"]), round(geom["oy"] + 100 / geom["sy"])
            timed(tool, "click", lambda: p.mouse.click(vx, vy))
            time.sleep(1)
            record(tool, "readout", p.evaluate("() => {%s}" % READOUT_JS))

            try:
                p.evaluate(THROW)
                record(tool, "exception", "NO EXCEPTION RAISED")
            except Exception as e:
                record(tool, "exception", f"{type(e).__name__}: {str(e).splitlines()[0][:90]}")

            png = timed(tool, "grab", lambda: base64.b64decode(p.evaluate("() => {%s}" % GRAB_JS)))
            record(tool, "png_bytes", len(png))
        finally:
            b.close()


# ── Selenium (Python) ───────────────────────────────────────────────────────
def run_selenium():
    from selenium import webdriver
    from selenium.webdriver.chrome.options import Options
    from selenium.webdriver.common.by import By
    from selenium.webdriver.common.action_chains import ActionChains
    tool = "selenium-py"
    o = Options()
    for a in ("--no-sandbox", "--disable-dev-shm-usage", "--use-mock-keychain"):
        o.add_argument(a)
    o.add_argument("--window-size=1200,1182")
    if HEADLESS:
        o.add_argument("--headless=new")
    drv = webdriver.Chrome(options=o)
    try:
        # 4.46+ has BiDi script.addPreloadScript; older needs CDP. Try both.
        try:
            drv.script.add_preload_script("() => { %s }" % SEED_BODY)
            record(tool, "preload_api", "BiDi script.addPreloadScript")
        except Exception:
            drv.execute_cdp_cmd("Page.addScriptToEvaluateOnNewDocument", {"source": SEED_BODY})
            record(tool, "preload_api", "CDP addScriptToEvaluateOnNewDocument")

        timed(tool, "nav", lambda: drv.get(URL))
        time.sleep(2)
        record(tool, "preload_active", bool(drv.execute_script(STUB_CHECK)))

        el = drv.find_element(By.CSS_SELECTOR, SEL)
        drv.execute_script("arguments[0].scrollIntoView({block:'center'});", el)
        time.sleep(0.6)
        geom = json.loads(timed(tool, "geom", lambda: drv.execute_script(CORRECT_JS)))
        sz = el.size
        ox = geom["bl"] + 100 / geom["sx"] - sz["width"] / 2
        oy = geom["bt"] + 100 / geom["sy"] - sz["height"] / 2
        timed(tool, "click", lambda: ActionChains(drv)
              .move_to_element_with_offset(el, round(ox), round(oy)).click().perform())
        time.sleep(1)
        record(tool, "readout", drv.execute_script(READOUT_JS))

        try:
            drv.execute_script("return " + THROW)
            record(tool, "exception", "NO EXCEPTION RAISED")
        except Exception as e:
            record(tool, "exception", f"{type(e).__name__}: {str(e).splitlines()[0][:90]}")

        png = timed(tool, "grab", lambda: base64.b64decode(drv.execute_script(GRAB_JS)))
        record(tool, "png_bytes", len(png))
    finally:
        drv.quit()


for name, fn in (("vibium", run_vibium), ("playwright", run_playwright), ("selenium", run_selenium)):
    print(f"── {name} ──", flush=True)
    t = time.time()
    try:
        fn()
        print(f"   ok in {int((time.time()-t)*1000)} ms", flush=True)
    except Exception:
        traceback.print_exc()
        print("   FAILED", flush=True)

print("\n" + "=" * 78)
rows = ["preload_api", "preload_active", "readout", "exception",
        "png_bytes", "nav_ms", "geom_ms", "click_ms", "grab_ms"]
tools = [t for t in ("vibium-py", "playwright-py", "selenium-py") if t in results]
w = max((len(r) for r in rows), default=14) + 2
print("PROBE".ljust(w) + "".join(t.ljust(34) for t in tools))
print("-" * (w + 34 * len(tools)))
for r in rows:
    print(r.ljust(w) + "".join(str(results.get(t, {}).get(r, "—"))[:33].ljust(34) for t in tools))
print("=" * 78)
