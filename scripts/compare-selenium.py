#!/usr/bin/env python3
"""Selenium side of the canvas comparison.

Mirrors determinism.sh (vibium) and compare-playwright.js so the three tools are
measured on identical probes against the same AUT.

    python3 compare-selenium.py

Needs selenium>=4.6 (Selenium Manager fetches the driver automatically).
"""
import base64
import json
import os
import sys
import time

from selenium import webdriver
from selenium.webdriver.chrome.options import Options
from selenium.webdriver.common.by import By
from selenium.webdriver.common.action_chains import ActionChains
from selenium.common.exceptions import JavascriptException, WebDriverException

URL = os.environ.get("AUT_URL", "https://testtrack.org/canvas-demo")
SEL = os.environ.get("CANVAS_SEL", "#terrain-map-canvas")
N = int(os.environ.get("N", "5"))
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "frames")
os.makedirs(OUT, exist_ok=True)

NAIVE = f"""
const c = document.querySelector('{SEL}');
const r = c.getBoundingClientRect();
return {{originX: r.left, originY: r.top, scaleX: c.width / r.width, scaleY: c.height / r.height}};
"""

CORRECT = f"""
const c = document.querySelector('{SEL}');
const r = c.getBoundingClientRect(), s = getComputedStyle(c);
const n = v => parseFloat(v) || 0;
const bl = n(s.borderLeftWidth) + n(s.paddingLeft);
const bt = n(s.borderTopWidth) + n(s.paddingTop);
const cw = r.width  - bl - n(s.borderRightWidth)  - n(s.paddingRight);
const ch = r.height - bt - n(s.borderBottomWidth) - n(s.paddingBottom);
return {{originX: r.left + bl, originY: r.top + bt, scaleX: c.width / cw, scaleY: c.height / ch}};
"""

BUCKETS = f"""
const c = document.querySelector('{SEL}');
const d = c.getContext('2d').getImageData(0,0,c.width,c.height).data;
let green=0, red=0, linkBlue=0, gridCyan=0;
for (let i=0;i<d.length;i+=4) {{
  const r=d[i],g=d[i+1],b=d[i+2];
  if (r<40&&g<40&&b<40) continue;
  if (g>150&&r<120&&b<120) green++;
  else if (r>150&&g<120&&b<120) red++;
  else if (b>140&&g>90&&g<200&&r<90) linkBlue++;
  else if (b>40&&g>40&&r<60) gridCyan++;
}}
return {{green,red,linkBlue,gridCyan}};
"""

GRAB = f"return document.querySelector('{SEL}').toDataURL().slice(22);"
READOUT = """
const m = document.body.innerText.match(/Grid Position:\\s*\\(([^)]*)\\)/);
return m ? m[1] : null;
"""

SEED = """
let s = 42;
Math.random = () => { s = (s * 1664525 + 1013904223) % 4294967296; return s / 4294967296; };
"""

t0 = time.time()
opts = Options()
for a in ("--no-sandbox", "--disable-dev-shm-usage", "--use-mock-keychain"):
    opts.add_argument(a)
opts.add_argument("--window-size=1200,1182")
drv = webdriver.Chrome(options=opts)

try:
    # ── A · coordinate mapping ──────────────────────────────────────────────
    drv.get(URL)
    time.sleep(2)
    canvas = drv.find_element(By.CSS_SELECTOR, SEL)
    drv.execute_script("arguments[0].scrollIntoView({block:'center'});", canvas)
    time.sleep(1)

    naive = drv.execute_script(NAIVE)
    correct = drv.execute_script(CORRECT)
    print("A_NAIVE   " + json.dumps(naive))
    print("A_CORRECT " + json.dumps(correct))

    # Selenium 4 (W3C) measures move_to_element_with_offset from the element's
    # CENTER, not its top-left — a fourth coordinate frame on top of viewport /
    # CSS / backing-store. Work entirely in element-local border-box terms:
    #   target_in_border_box = borderLeft+paddingLeft + canvasX/scaleX
    #   offset_from_center   = target_in_border_box - width/2
    inset = drv.execute_script(f"""
      const c = document.querySelector('{SEL}'), s = getComputedStyle(c);
      const n = v => parseFloat(v) || 0;
      return {{x: n(s.borderLeftWidth) + n(s.paddingLeft),
               y: n(s.borderTopWidth) + n(s.paddingTop)}};
    """)
    size = canvas.size
    off_x = inset["x"] + 100 / correct["scaleX"] - size["width"] / 2
    off_y = inset["y"] + 100 / correct["scaleY"] - size["height"] / 2
    ActionChains(drv).move_to_element_with_offset(canvas, int(round(off_x)), int(round(off_y))).click().perform()
    time.sleep(1)
    print("A_CLICK   canvas(100,100) via ActionChains -> readout=" + json.dumps(drv.execute_script(READOUT)))

    # ── B · pixel extraction ────────────────────────────────────────────────
    print("B_BUCKETS " + json.dumps(drv.execute_script(BUCKETS)))

    # ── C · JS exception detail (compare with vibium B34 / upstream #221) ────
    for label, expr in (("throw Error", "(() => { throw new Error('CUSTOM_MESSAGE_HERE') })()"),
                        ("TypeError", "null.foo")):
        try:
            drv.execute_script("return " + expr)
            print(f"C_EXC     {label}: no exception raised")
        except JavascriptException as e:
            msg = str(e).split("\n")[0][:110]
            print(f"C_EXC     {label}: {msg}")

    # ── D · pre-load script injection ───────────────────────────────────────
    # Selenium 4.46+ exposes W3C BiDi script.addPreloadScript as
    #   driver.script.add_preload_script("() => { ... }")     <- functionDeclaration!
    # (a bare statement silently no-ops). 4.44 and earlier need raw CDP, below.
    preload_ok = None
    try:
        drv.execute_cdp_cmd("Page.addScriptToEvaluateOnNewDocument", {"source": SEED})
        drv.get(URL)
        time.sleep(2)
        a = drv.execute_script("return Math.random();")
        b = drv.execute_script("return Math.random();")
        preload_ok = (a != b) and drv.execute_script(
            "return Math.random.toString().indexOf('1664525') !== -1;")
        print(f"D_PRELOAD Page.addScriptToEvaluateOnNewDocument -> stub active: {preload_ok}")
    except WebDriverException as e:
        print(f"D_PRELOAD unavailable: {str(e)[:80]}")

    # ── E · determinism with the pre-load seed ──────────────────────────────
    for i in range(N):
        drv.get(URL)
        time.sleep(2)
        c = drv.find_element(By.CSS_SELECTOR, SEL)
        drv.execute_script("arguments[0].scrollIntoView({block:'center'});", c)
        time.sleep(0.5)
        drv.find_element(By.CSS_SELECTOR, "#deploy-fleet-btn").click()
        time.sleep(0.8)
        with open(os.path.join(OUT, f"sel-seeded-{i}.png"), "wb") as f:
            f.write(base64.b64decode(drv.execute_script(GRAB)))
    print(f"E_DONE    captured {N} seeded frames")

finally:
    drv.quit()

print(f"ELAPSED_MS {int((time.time()-t0)*1000)}")
