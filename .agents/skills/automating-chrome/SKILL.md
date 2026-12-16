---
name: automating-chrome
description: >-
  Runbook for automating Google Chrome, Chrome Canary, and Chromium in
  vnc-desktop-podman instances using chrome/env.rc (d_chrome, d_devtools,
  d_chrome_mcp), the d_target=devtools image (container/chrome/),
  chrome-devtools-mcp, cd4a/config.json, install_chrome_devtools, --autoConnect,
  and Playwright/Puppeteer/Lighthouse. Use when driving Chrome from outside or
  inside an instance, configuring MCP/CLI tools, or updating and testing the
  devtools target.
---

# Automating Chrome in vnc-desktop-podman

## 1. Architecture and constraints

- **Loopback-only DevTools port:** Chrome's remote debugging port (`127.0.0.1:9222` by
  default) listens only inside the container and is never published by `d_run`. Clients run
  inside the instance via `d_exec` or `podman exec -i` over stdio.
- **Two ways to attach to a running browser:**
  - **Explicit port (`d_chrome` + `--browserUrl`):** Since Chrome 136, Chrome ignores
    `--remote-debugging-port` on its default profile (`~/.config/google-chrome`). `d_chrome`
    passes `--user-data-dir=/home/$d_user/.config/chrome-automation` (or
    `<bin>-automation`) so it uses a separate profile.
  - **Automatic connection (`--autoConnect`, Chrome 144+):** Open
    `chrome://inspect/#remote-debugging` in the regular desktop Chrome, enable remote
    debugging, and pass `d_devtools_opts=(--autoConnect)` (or `--autoConnect` to
    `chrome-devtools-mcp`). Chrome prompts to **Allow** on first connect and keeps the
    default profile's tabs, cookies, and extensions.
- **Container `--no-sandbox` & `--use-angle=swiftshader` bypass:** Desktop/CLI wrappers in
  `/usr/local/bin/google-chrome*` (and `/usr/local/bin/chromium` on Arch) add `--no-sandbox`
  and conditional `--use-angle=swiftshader` (skipped on GPU-backed Wayland or when overridden),
  but `chrome-devtools-mcp` and `chrome-devtools` launch `/opt/google/chrome/chrome` directly.
  `devtools` seeds `/etc/skel/.config/cd4a/config.json` with
  `"chromeArg": ["--no-sandbox", "--use-angle=swiftshader"]`, `"performanceCrux": false`, and
  `"usageStatistics": false` (auto-discovered via `$XDG_CONFIG_HOME/cd4a/config.json` or
  `~/.config/cd4a/config.json`). On non-`devtools` images, pass
  `--chromeArg=--no-sandbox --chromeArg=--use-angle=swiftshader` if letting
  `chrome-devtools-mcp` launch Chrome itself.

## 2. Driving Chrome from outside (`chrome/env.rc`)

Sourced automatically by `env.rc`. Works on every image from `browser` upward (`d_devtools`
requires `chrome-devtools` from `d_target=devtools`).

```bash
source env.rc
d_target=devtools; d_select 1      # set d_target in the shell so d_run/d_chrome use it too
d_run                              # u26-devtools-7001 (VNC 7001, noVNC 6181)

d_chrome https://example.com       # starts Chrome on the desktop with port 9222
d_chrome                           # no URL: opens chrome://version/
d_chrome_bin=google-chrome-canary d_chrome_port=9223 d_chrome   # Canary on 9223
d_chrome_bin=chromium d_chrome     # Arch Linux images

d_chrome_mcp                       # prints `claude mcp add ...` over podman exec -i
```

- **`d_devtools <command> [args...]`** runs the `chrome-devtools` CLI inside the instance,
  auto-starting and managing its daemon (`/tmp/d_devtools.opts`). Required args like
  `<pageId>` are **positional** (before `--flags`):
  ```bash
  d_devtools list_pages
  d_devtools navigate_page 1 --url https://example.com
  d_devtools take_snapshot 1
  d_devtools take_screenshot 1 --fullPage --filePath shot.png   # saved to $d_home/shot.png
  d_devtools stop
  ```
- **`d_devtools_opts`** defaults `_d_devtools_opts()` to:
  `--browserUrl http://127.0.0.1:${d_chrome_port:-9222} --no-usage-statistics --no-performance-crux --filesystemRoot="/home/$d_user"`.
  If `d_devtools_opts` specifies a connection or launch override (`--autoConnect`,
  `--wsEndpoint`, `--browserUrl`, `-u`, `-w`, `--channel`, `--executablePath`, `-e`,
  `--headless`, or `--userDataDir`), `--browserUrl` is omitted automatically so flags do not
  conflict:
  ```bash
  d_devtools_opts=(--autoConnect) d_chrome_mcp
  d_devtools_opts=(--channel=canary --devtools-comments) d_devtools list_pages
  ```

## 3. Inside an instance (`d_target=devtools`)

`d_target=devtools` (`container/chrome/Containerfile`) builds locally on `ubuntu:gnome`
(GNOME Flashback; not published to GHCR because Canary updates frequently):

- **Browsers & tools:** Stable Chrome + Google Chrome Canary (wrapped in `/usr/local/bin`),
  `ffmpeg`, `socat`, global npm packages on `NODE_PATH` (`chrome-devtools-mcp`,
  `@playwright/mcp`, `lighthouse`, `playwright-core`, `puppeteer-core`), and Python
  `playwright` in user-owned `/opt/venv` with `uv` in `/opt/uv/bin`.
- **`install_chrome_devtools [-f|--force]`** (run inside the instance):
  - Installs the 8 bundled `chrome-devtools-mcp` skills (`a11y-debugging`, `chrome-devtools`,
    `chrome-devtools-cli`, `cookie-debugging`, `debug-optimize-lcp`, `inspect-in-devtools`,
    `memory-leak-debugging`, `troubleshooting`) into `~/.claude/skills` and
    `~/.agents/skills`, plus this repo's `desktop-chrome`
    (`container/chrome/skills/`, with `chrome.sh`: the inside counterpart of `d_chrome` and
    `d_devtools`), which models in Open WebUI use through Open Terminal (see "From Open
    WebUI" in `chrome/README.md`). Its `description:` must stay on one line: Open Terminal
    doesn't parse `>-`. Use `--force` after rebuilding to refresh skills to match the image.
  - Seeds `~/.config/cd4a/config.json` if missing (never overwrites an existing file).
  - Prints copy-paste setup commands for Claude Code (local MCP, `--autoConnect`, and
    `/plugin`), Codex, and Gemini CLI.
- **Useful `chrome-devtools-mcp` flags:** `--slim` (3 tools: navigate, evaluate,
  screenshot), `--devtools-comments` (enables `inspect-in-devtools` on headed Chrome M159+
  such as Canary), `--experimentalScreencast` (uses `ffmpeg`).
- **Scripts:**
  - Node (`NODE_PATH=/usr/local/lib/node_modules`): `d_exec node my-script.js`
  - Python (`/opt/venv` first on `PATH`): `d_exec python3 search_screenshot.py "query" -o out.png`
  - Plain-text `chrome://gpu` report (stdlib Python, works on any `browser`+ image):
    `d_exec -s -i python3 - < chrome/gpu_report.py > about-gpu.log` (or `-- --use-angle=gl`, or `--cdp http://127.0.0.1:9222`)

## 4. Modifying and testing `devtools` / `chrome/env.rc`

Relevant files:
- `container/chrome/Containerfile`, `container/chrome/install_chrome_devtools` and
  `container/chrome/skills/`
- `.containerignore` (`!container/chrome/install_chrome_devtools`, `!container/chrome/skills`)
- `env.rc` (`d_dirs[devtools]=chrome`, `d_descs[devtools]`, `_d_distro`, `d_vnc_ports0`/`d_novnc_ports0`)
- `chrome/env.rc`, `chrome/README.md`, `chrome/playwright.md`, `chrome/search_screenshot.py`, `chrome/gpu_report.py`
- `tests/test_env.sh`, `tests/shellcheck.sh`, `.agents/skills/nested-testing/SKILL.md`

Validation checklist:
1. Run `bash tests/shellcheck.sh` (it covers `chrome/env.rc` and
   `container/chrome/install_chrome_devtools`), `bash tests/test_env.sh` (`0 failed`), and
   `bash tests/doc_paths.sh`.
2. Run nested `d_test` on an unused instance number:
   ```bash
   source ./env.rc
   d_target=devtools d_test_keep=1 d_test 20 devtools
   ```
   Check `/tmp/d_test/*devtools*.build.log` for unconsumed build-arg warnings and inspect
   `/tmp/d_test/*devtools*.png` (GNOME Flashback desktop).
3. Functional checks on the kept instance (`d_target=devtools; d_select 20`):
   - Verify `"$d_home/.config/cd4a/config.json"` exists on the fresh home.
   - Test `d_chrome` + `d_devtools list_pages` + `take_screenshot` with a `data:` URL on both
     stable Chrome and Canary (`d_chrome_bin=google-chrome-canary d_chrome_port=9223`).
   - Test auto-launched Chrome via `cd4a/config.json`: `d_exec -s chrome-devtools list_pages`
     followed by `d_exec chrome-devtools stop`.
   - Test `d_exec install_chrome_devtools` and `d_exec install_chrome_devtools --force`.
   - Remove the throwaway instance: `d_target=devtools d_rm -f 20`.

## 5. Gotchas

- **Order of `d_target` and `d_select`:** `d_target=devtools d_select 20` only sets
  `d_target` for `d_select`. In multi-line scripts, set `d_target=devtools` in the shell
  before running `d_select`, `d_chrome`, `d_devtools`, and `d_rm`.
- **Launching GUI Chrome manually:** use `d_exec -s` (session bus + stripped ambient caps;
  see the `NET_RAW` gotcha in AGENTS.md).
- **Page IDs and slow URLs:** `list_pages` may assign page ID `2` (or omit `## Pages` if a
  remote URL is still pending); parse the page ID from `d_devtools list_pages` and use
  `data:text/html,<title>...</title>...` URLs for deterministic offline tests.
