# Using Playwright in the `devtools` Container

The `devtools` image (`vnc-desktop-ubuntu:devtools-2604`) includes Playwright for both
Python and Node.js, plus the Playwright MCP server, without downloading Playwright's own
browsers. Scripts attach to the container's Google Chrome (or Chrome Canary) over the
Chrome DevTools Protocol (CDP), or launch the container's Chrome directly.

## What's preinstalled

- **Python:** `playwright` in `/opt/venv` (first on `PATH`, owned by the container user;
  `uv` is in `/opt/uv/bin` so you can add libraries with `uv pip install NAME`).
- **Node.js:** `playwright-core` and `@playwright/mcp` (`playwright-mcp`) installed
  globally in `/usr/local/lib/node_modules` with `NODE_PATH` set, so
  `require("playwright-core")` works from any directory.
- **Browsers:** Google Chrome stable (`google-chrome`) and Chrome Canary
  (`google-chrome-canary`).

## 1. Start the container and Chrome

From the host (or parent instance when nested):

```bash
source env.rc
d_target=devtools
d_select 1
d_run                                  # u26-devtools-7001 (VNC 7001, noVNC 6181)

d_chrome                               # starts Chrome on 127.0.0.1:9222 (profile ~/.config/chrome-automation)
# Or start Canary on a second port:
d_chrome_bin=google-chrome-canary d_chrome_port=9223 d_chrome
```

The DevTools port (`127.0.0.1:9222`) listens only inside the container. Scripts run inside
the container via `d_exec` (or in a terminal on the VNC desktop), and files written to the
home directory appear in `"$d_home"` on the host.

## 2. Python examples (attaching over CDP)

### Basic navigation and screenshot

Save as `"$d_home/shot.py"`:

```python
#!/usr/bin/env python3
from playwright.sync_api import sync_playwright

with sync_playwright() as p:
    browser = p.chromium.connect_over_cdp("http://127.0.0.1:9222")
    context = browser.contexts[0]
    page = context.new_page()

    page.goto("https://example.com", wait_until="domcontentloaded")
    print(page.title(), "->", page.url)
    page.screenshot(path="example.png", full_page=True)

    page.close()       # close only the tab we opened
    browser.close()    # disconnects without closing Chrome
```

Run it from outside the container:

```bash
d_exec python3 shot.py
ls -l "$d_home/example.png"
```

### Interacting with elements (locators, fill, click)

Save as `"$d_home/interact.py"`:

```python
#!/usr/bin/env python3
from playwright.sync_api import sync_playwright

with sync_playwright() as p:
    browser = p.chromium.connect_over_cdp("http://127.0.0.1:9222")
    page = browser.contexts[0].new_page()

    page.goto("https://duckduckgo.com/", wait_until="domcontentloaded")
    search = page.locator("input[name='q']")
    search.fill("rootless podman")
    search.press("Enter")

    page.wait_for_selector("article, [data-testid='result']", timeout=15_000)
    titles = page.locator("article h2, [data-testid='result-title-a']").all_inner_texts()
    for t in titles[:5]:
        print("-", t)

    page.close()
    browser.close()
```

```bash
d_exec python3 interact.py
```

### Capturing console logs and failed network requests

```python
#!/usr/bin/env python3
from playwright.sync_api import sync_playwright

with sync_playwright() as p:
    browser = p.chromium.connect_over_cdp("http://127.0.0.1:9222")
    page = browser.contexts[0].new_page()

    page.on("console", lambda msg: print(f"[console.{msg.type}] {msg.text}"))
    page.on("response", lambda res: print(f"[http {res.status}] {res.url}") if res.status >= 400 else None)

    page.goto("https://example.com", wait_until="networkidle")
    page.close()
    browser.close()
```

### Bundled example: `search_screenshot.py`

[`search_screenshot.py`](search_screenshot.py) is a complete CLI example using Python
Playwright over CDP:

```bash
cp chrome/search_screenshot.py "$d_home/"
d_exec python3 search_screenshot.py "rootless podman" --engine duckduckgo --full-page -o search.png
# Against Canary on port 9223:
d_exec python3 search_screenshot.py "rootless podman" --cdp http://127.0.0.1:9223 -o canary.png
```

### Launching headless Chrome directly (without `d_chrome`)

If you don't need a visible browser window on the VNC desktop, launch the container's
Chrome binary directly with `--no-sandbox`:

```python
#!/usr/bin/env python3
from playwright.sync_api import sync_playwright

with sync_playwright() as p:
    browser = p.chromium.launch(
        executable_path="/usr/bin/google-chrome-stable",  # or /usr/bin/google-chrome-canary
        headless=True,
        args=["--no-sandbox", "--use-angle=swiftshader"],
    )
    page = browser.new_page(viewport={"width": 1280, "height": 800})
    page.goto("https://example.com", wait_until="domcontentloaded")
    print(page.title())
    page.screenshot(path="headless.png")
    browser.close()
```

## 3. Node.js examples (`playwright-core`)

`NODE_PATH=/usr/local/lib/node_modules` is set in the image, so CommonJS scripts can
`require("playwright-core")` directly.

Save as `"$d_home/check.js"`:

```js
const { chromium } = require("playwright-core");

(async () => {
  const browser = await chromium.connectOverCDP("http://127.0.0.1:9222");
  const context = browser.contexts()[0];
  const page = await context.newPage();

  await page.goto("https://example.com", { waitUntil: "domcontentloaded" });
  const heading = await page.locator("h1").innerText();
  console.log({ title: await page.title(), heading, url: page.url() });

  await page.screenshot({ path: "node-shot.png", fullPage: true });
  await page.close();
  await browser.close();
})();
```

Run it:

```bash
d_exec node check.js
```

Quick one-liner without creating a file:

```bash
d_exec node -e '
  const { chromium } = require("playwright-core");
  (async () => {
    const b = await chromium.connectOverCDP("http://127.0.0.1:9222");
    console.log(b.contexts()[0].pages().map(p => p.url()));
    await b.close();
  })();
'
```

## 4. Playwright MCP (`playwright-mcp`)

`@playwright/mcp` is installed as `playwright-mcp` and can attach to `d_chrome`'s browser
over CDP without exposing any port outside the container.

- **From outside the container** (stdio over `podman exec -i`, e.g. with Claude Code):
  ```bash
  claude mcp add "playwright-$d_name" -- podman exec -i "$d_name" \
      setpriv --inh-caps=-all --ambient-caps=-all \
      playwright-mcp --cdp-endpoint http://127.0.0.1:9222
  ```
- **From an agent running inside the container:**
  ```bash
  claude mcp add playwright -- playwright-mcp --cdp-endpoint http://127.0.0.1:9222
  ```

## 5. Tips and gotchas

- **Use `127.0.0.1`, not `localhost`:** `localhost` may resolve to `::1` first while
  Chrome listens on IPv4 `127.0.0.1`.
- **Disconnecting vs closing Chrome:** Calling `browser.close()` after
  `connect_over_cdp` / `connectOverCDP` only disconnects Playwright — the Chrome window on
  the desktop stays open. Close tabs you create (`page.close()`) so they don't pile up.
- **Sandbox and ANGLE flags when launching directly:** Only `connect_over_cdp` inherits the
  `--no-sandbox` and `--use-angle=swiftshader` flags from `d_chrome`. If Playwright launches
  Chrome itself, pass `executable_path="/usr/bin/google-chrome-stable"` (or Canary) and
  `args=["--no-sandbox", "--use-angle=swiftshader"]`.
- **Using Playwright in other (non-`devtools`) images:** Every `browser` and desktop image
  already has Chrome, Python, and Node. You can install Playwright in the user's home
  without root:
  ```bash
  # Python
  d_exec sh -c 'python3 -m venv ~/.venvs/pw && ~/.venvs/pw/bin/pip install playwright'
  d_exec ~/.venvs/pw/bin/python shot.py

  # Node
  d_exec sh -c 'mkdir -p ~/pw && cd ~/pw && PUPPETEER_SKIP_DOWNLOAD=1 npm install playwright-core'
  ```
