# Automating Chrome in an instance

How to drive the Chrome of an instance from outside it: from the host, or from a
parent instance for a nested one (`u26-lxqt-6908` →
`6908-u26-lxqt-6901`). The helpers are in
[`env.rc`](env.rc) here, which the top-level `env.rc` sources. They work with every
image from `browser` on; the [`devtools` image](#the-devtools-image) built from the
[`container/chrome/Containerfile`](../container/chrome/Containerfile) adds Chrome Canary and the tools.

## Helpers

- **`d_chrome [URL...]`** starts Chrome on the selected instance's desktop with its
  DevTools (remote debugging) port open at `http://127.0.0.1:9222` (`d_chrome_port`)
  and waits until the port answers. If that Chrome is already running, the URLs open
  in it; started without a URL, it shows `chrome://version/` (version, command line
  and profile path of the browser you got). `d_chrome_bin=google-chrome-canary d_chrome` starts Canary instead, `d_chrome_bin=chromium` Chromium (Arch Linux's images) (own
  profile; give it another `d_chrome_port` to run both at once).
- **`d_chrome_mcp`** prints the command that registers that browser with Claude Code
  as MCP server `chrome-<instance>`. It only prints: the command changes your Claude
  Code configuration, so it's yours to run. It uses the image's `chrome-devtools-mcp`
  where there is one, and `npx -y chrome-devtools-mcp@latest` (downloaded into the
  instance's home at each start) otherwise.
- **`d_devtools COMMAND [ARGS...]`** is Chrome DevTools from the shell, on that
  browser: the `chrome-devtools` CLI of [Chrome DevTools for
  agents](https://developer.chrome.com/docs/devtools/agents/get-started), run in the
  instance (`devtools` image only). Its commands are the MCP server's tools. It starts
  the CLI's daemon when needed; `d_devtools stop` ends it.
- **`d_test`** (top-level `env.rc`) checks "Chrome renders a page (headless)" for
  every image from `browser` on.

```bash
source env.rc; d_select 1; d_run
d_chrome https://example.com
d_exec curl -s http://127.0.0.1:9222/json/list      # the open pages, as JSON
d_chrome_mcp                                        # prints: claude mcp add chrome-u26-lxqt-6901 -- podman exec -i u26-lxqt-6901 …

# with the devtools image (d_target=devtools):
d_devtools list_pages
d_devtools navigate_page 1 --url https://example.com
d_devtools take_snapshot 1                          # the page as an accessibility tree, with element uids
d_devtools take_screenshot 1 --fullPage --filePath shot.png     # lands in "$d_home"/shot.png
d_devtools --help
```

`d_chrome_mcp` and `d_devtools` give `chrome-devtools-mcp` the same options by default:
attach to `d_chrome`'s browser (`--browserUrl http://127.0.0.1:9222`),
`--no-usage-statistics` (it reports usage to Google otherwise),
`--no-performance-crux` (performance traces otherwise send the pages' URLs to Google's
CrUX API, for field data) and `--filesystemRoot=/home/<user>` (where it may read and
write files; the default is only the temp directory). Add your own with
`d_devtools_opts`, e.g. `d_devtools_opts=(--performanceCrux)` or
`(--categoryNetwork=false)` or `(--devtools-comments)` or `(--slim)`. If
`d_devtools_opts` passes a connection or launch option (`--autoConnect`,
`--wsEndpoint`, `--browserUrl`, `--channel`, `--executablePath`, `--headless`, or
`--userDataDir`), the default `--browserUrl` is omitted automatically so they do not
conflict, e.g. `d_devtools_opts=(--autoConnect)` or `d_devtools_opts=(--channel=canary)`.

## The `devtools` image

`d_target=devtools` selects [`container/chrome/Containerfile`](../container/chrome/Containerfile): Ubuntu's `gnome`
stage (GNOME Flashback desktop, stable Chrome, TigerVNC/noVNC, nested podman, the CLI
installers, `gnome-screenshot`, `xprop`/`xwininfo`) plus, in its stage `ubuntu`, image
`vnc-desktop-ubuntu:devtools-2604`:

- **Google Chrome Canary** (`google-chrome-canary`, from the apt repository that the
  stable Chrome set up), behind the same `--no-sandbox` wrapper as stable (and in
  GNOME Flashback's Applications → Internet menu). Stable stays the default browser.
- **npm tools in the image** (`/usr/local`, on `NODE_PATH`), so nothing is downloaded
  and run at use time: `chrome-devtools-mcp` (the MCP server, the `chrome-devtools`
  CLI and agent skills) and `@playwright/mcp` (MCP server),
  `puppeteer-core` and `playwright-core` (for scripts: `require("puppeteer-core")`
  works anywhere), `lighthouse` (page audits). None brings a browser of its own:
  they attach to the one `d_chrome` started, or launch the image's Chrome when used
  directly.
- **Container-safe default config (`/etc/skel/.config/cd4a/config.json`)**: `chrome-devtools-mcp`
  and the `chrome-devtools` CLI auto-discover `~/.config/cd4a/config.json` and invoke
  `/opt/google/chrome/chrome` directly (bypassing `/usr/local/bin/google-chrome*`), so
  fresh homes pre-seed `"chromeArg": ["--no-sandbox", "--use-angle=swiftshader"]`, `"performanceCrux": false`, and
  `"usageStatistics": false`. That lets agents inside the container run bare
  `chrome-devtools-mcp` or `chrome-devtools` commands from the upstream docs without
  manually passing `--chromeArg=--no-sandbox` or hitting Xvnc GLX/EGL errors.
- **Python**: `uv` (`/opt/uv/bin`) and a virtual environment (`/opt/venv`) with
  `playwright`, both owned by the user. The venv is first on `PATH`, so `python3`
  finds `playwright`, and `uv pip install NAME` adds packages without root (they
  last until the instance is replaced; add them to the `Containerfile` to keep them).
- **`install_chrome_devtools [-f|--force]`**, for agents running *in* the instance
  (Claude Code, Codex, Gemini CLI, Antigravity, OpenCode): copies the 8 skills that
  `chrome-devtools-mcp` ships (`a11y-debugging`, `chrome-devtools`,
  `chrome-devtools-cli`, `cookie-debugging`, `debug-optimize-lcp`,
  `inspect-in-devtools`, `memory-leak-debugging`, `troubleshooting`) to
  `~/.claude/skills` and `~/.agents/skills` (pass `--force` after rebuilding to update
  previously installed skills to match the image's `chrome-devtools-mcp` version),
  adds this repo's `desktop-chrome` skill (see [From Open WebUI](#from-open-webui)),
  seeds `~/.config/cd4a/config.json` if absent, and prints the setup commands for
  Claude Code, Codex, and Gemini CLI. Usage statistics and update checks of
  `chrome-devtools-mcp` are off in the image's environment.
- **`socat`** (relays) and **`ffmpeg`** (video from screenshots or the display, and
  used by `chrome-devtools-mcp --experimentalScreencast`).

### From Open WebUI

A model in Open WebUI can drive this desktop's Chrome when the instance is one of its
machines: Open Terminal lists the skills in the instance's `~/.agents/skills`, and the model
runs them with its shell tool. No MCP server is needed, and it also works with
`install_server_openterminal --no-desktop`.

1. In the instance, once:
   ```bash
   install_server_openterminal    # unless it already runs there; or Tether
   install_chrome_devtools        # skills, including desktop-chrome
   ```
2. In Open WebUI, add the machine with its key (`open-terminal-desktop --key`), see
   "Running in a pod" in [docs/README.md](../docs/README.md).
3. Start a chat, select the machine, and use a model with tool calling and skills on. Ask,
   for example: *"Use the desktop-chrome skill to open example.com, tell me what's on it and
   show me a screenshot."* Reading a screenshot needs a vision model; the text snapshots
   don't.

The skill ([`container/chrome/skills/desktop-chrome`](../container/chrome/skills/desktop-chrome/SKILL.md))
has a script, `chrome.sh`, that starts Chrome on the desktop with `d_chrome`'s profile and port
and runs `chrome-devtools` commands on it, so you can watch over VNC. Sites you sign in to in
that Chrome are open to everyone who can use the machine in Open WebUI. Keep its
`description:` on one line: Open Terminal's parser doesn't read `>-` blocks.

### Agent setups inside the instance

See [Get started with Chrome DevTools for agents](https://developer.chrome.com/docs/devtools/agents/get-started)
and [Configuration](https://developer.chrome.com/docs/devtools/agents/get-started/configuration).
After running `install_chrome_devtools` inside an instance:

- **Antigravity**: `/browser` works via Antigravity's built-in browser subagent; for
  specialized skills or the standalone CLI, run `install_chrome_devtools`.
- **Claude Code**:
  - Local MCP server (attaches to `d_chrome`): `claude mcp add chrome-devtools -- chrome-devtools-mcp --browserUrl http://127.0.0.1:9222 --no-performance-crux --filesystemRoot="$HOME"`
  - Or `--autoConnect` (attaches to Chrome on the desktop): `claude mcp add chrome-devtools -- chrome-devtools-mcp --autoConnect --no-performance-crux --filesystemRoot="$HOME"`
  - Or Claude Code plugin (from GitHub): `/plugin marketplace add ChromeDevTools/chrome-devtools-mcp`, then `/plugin install chrome-devtools-mcp@chrome-devtools-plugins` (relies on `~/.config/cd4a/config.json` for `--no-sandbox` when launching Chrome).
- **Codex**: `codex mcp add chrome-devtools -- chrome-devtools-mcp --browserUrl http://127.0.0.1:9222 --no-performance-crux --filesystemRoot="$HOME"`
- **Gemini CLI**: `gemini mcp add chrome-devtools chrome-devtools-mcp --browserUrl http://127.0.0.1:9222 --no-performance-crux --filesystemRoot="$HOME"` (or extension: `gemini extensions install --auto-update https://github.com/ChromeDevTools/chrome-devtools-mcp`)
- **Generic `mcpServers` JSON**:
  ```json
  {
    "mcpServers": {
      "chrome-devtools": {
        "command": "chrome-devtools-mcp",
        "args": ["--browserUrl", "http://127.0.0.1:9222", "--no-performance-crux", "--filesystemRoot=/home/<user>"]
      }
    }
  }
  ```
- **Useful flags**: `--slim` (3 basic tools: navigation, script execution, screenshots),
  `--devtools-comments` (enables `inspect-in-devtools` tools on Chrome M159+, e.g.
  Canary, when headed), `--experimentalScreencast` (uses the image's `ffmpeg`).
- **Developer Knowledge MCP server**: the upstream guide pairs `chrome-devtools-mcp`
  with Google's remote Developer Knowledge MCP server (and the
  `retrieving-developer-knowledge` skill) so agents can search live `developer.chrome.com`
  and `web.dev` documentation alongside inspecting a live page.

```bash
d_target=devtools d_build                    # builds browser -> gnome -> vnc-desktop-ubuntu:devtools-2604
d_select 1; d_target=devtools d_run          # u26-devtools-7001, VNC 7001, noVNC 6181
d_target=devtools d_chrome_bin=google-chrome-canary d_chrome https://example.com
d_target=devtools d_exec node my-script.js   # a Puppeteer/Playwright script in the home
cp chrome/search_screenshot.py "$d_home"/    # the example below
d_target=devtools d_exec python3 search_screenshot.py "rootless podman" -o search.png
d_test 20 devtools                           # the usual checks
```
The versions of Canary, the npm tools, `uv` and `playwright` are whatever is current
when the layer is built; `d_build_fresh` renews them.

[`search_screenshot.py`](search_screenshot.py) is an example for Python: it opens a
tab in the browser `d_chrome` started, does a web search (`--engine duckduckgo` |
`bing` | `google`), saves the results page as a PNG (`--full-page` for all of it)
and closes the tab. Where no results appear (a consent or robot check) it saves the
page as it is and exits 1. See [`playwright.md`](playwright.md) for more Python,
Node.js (`playwright-core`), and `playwright-mcp` examples in the `devtools` container.

[`gpu_report.py`](gpu_report.py) downloads the plain-text `chrome://gpu` report
(identical to clicking **Download Report to File** on `chrome://gpu`) using only
Python's standard library over Chrome's loopback DevTools WebSocket, so it works on
every image from `browser` upward without `devtools` or Playwright:

```bash
# Launch a short-lived Chrome on the instance's desktop session and save the report:
d_exec -s -i python3 - < chrome/gpu_report.py > about-gpu.log

# Compare specific Chrome flags (passed after `--`):
d_exec -s -i python3 - -- --use-angle=gl < chrome/gpu_report.py > about-gpu-gl.log

# Or attach to an already-running d_chrome browser (port 9222):
d_chrome
d_exec -i python3 - --cdp http://127.0.0.1:9222 < chrome/gpu_report.py > about-gpu.log
```

## Two things that shape everything

- **Connecting to an existing browser session**:
  - **Manual debugging port (`d_chrome` + `--browserUrl`)**: Chrome ignores
    `--remote-debugging-port` on its default profile (since Chrome 136). It needs
    `--user-data-dir` pointing somewhere else, so `d_chrome` uses
    `~/.config/chrome-automation`: a separate profile from the one the menu's Chrome
    uses (`~/.config/google-chrome`), with its own logins, bookmarks and extensions.
  - **Automatic connection (`--autoConnect`, Chrome 144+)**: in your regular desktop
    Chrome, open `chrome://inspect/#remote-debugging` and enable remote debugging, then
    pass `d_devtools_opts=(--autoConnect)` (to attach to the regular profile without a
    separate `--user-data-dir`; Chrome prompts you to click **Allow** on first connect).
- **The port listens on the instance's `127.0.0.1` only**, and `d_run` publishes only
  the VNC and noVNC ports. So the client runs *inside* the instance, started with
  `d_exec` or `podman exec -i`, and is spoken to over its stdin/stdout. No port
  leaves the instance. Anything that can reach the port controls the browser,
  logins included, which is a reason to keep it that way.

## Options

| Option | How it reaches Chrome | Needs | Verdict |
|---|---|---|---|
| **MCP server in the instance**: `podman exec -i <instance> chrome-devtools-mcp --browserUrl http://127.0.0.1:9222` (or `--autoConnect`, or `playwright-mcp --cdp-endpoint …`), registered with Claude Code | stdio through `podman exec`; no port | `d_chrome` (or `chrome://inspect/#remote-debugging` for `--autoConnect`); the `devtools` image, or an npm download into the instance's home at each start | Recommended for interactive use (navigate, click, read DOM, console and network, page screenshots, Lighthouse, performance traces). |
| **Script in the instance**: `d_exec node script.js` with `puppeteer-core` or `playwright-core` attached to the port | same | `d_chrome`; the `devtools` image, or `npm install` of one package in the instance's home (no root needed) | For repeatable checks that need interaction. |
| **Headless one-shots**: `google-chrome --headless --dump-dom URL`, `--screenshot=FILE URL` | `d_exec` | nothing | In `d_test`. No dependencies, no interaction, not the visible browser. |
| **Client outside, over a published port** | an extra `-p` in `d_run` plus a relay in the instance (Chrome won't listen on other addresses) | changing `d_run`, recreating instances | Skip: more moving parts, and browser control on a port. |
| **`xdotool` + screenshots** (`tests/screenshot.sh`) | `d_exec` | nothing (stage `vnc` has `xdotool`) | For what's outside the page: dialogs, the browser's own UI, other apps. Blind: coordinates and timing, no DOM. |
| **Claude in Chrome extension** in the instance | the extension's own channel | installing and signing in the extension in that profile | For a long-lived instance used as a personal browser; not for throwaway ones. |
| **Selenium / chromedriver** | `d_exec` | a `chromedriver` matching Chrome's version | Skip: nothing the script option doesn't do with less setup. |

The other images need no change for the first three: Chrome, Node and npm are
already there (`nodejs` and `npm` are in `base`); the `devtools` image only saves the
downloads.

## What has been tried (2026-11-29, nested in an Ubuntu instance)

- `devtools` rebased on `ubuntu:gnome` (GNOME Flashback): `d_test 20 devtools` passed
  all checks (`0 failed`, `gnome-screenshot` PNG confirmed GNOME Flashback,
  `tests/lock.sh` passed, logout stopped container, `podman start` recovered).
- Fresh home seeding: `~/.config/cd4a/config.json` (`"chromeArg": ["--no-sandbox"]`,
  `"performanceCrux": false`, `"usageStatistics": false`) was present on boot; bare
  `d_exec -s chrome-devtools list_pages` auto-launched Chrome cleanly without passing
  `--chromeArg=--no-sandbox`.
- `d_chrome` + `d_devtools` against stable Chrome 158 (`list_pages`, `take_screenshot`
  writing `shot.png` to `$d_home`) and Canary 160 (`d_chrome_bin=google-chrome-canary
  d_chrome_port=9223`, `list_pages`), using `chrome-devtools-mcp` 1.14.0 (`--filesystemRoot`,
  `--no-performance-crux`).
- `install_chrome_devtools` and `install_chrome_devtools --force`: copied/updated all 8
  skills (`a11y-debugging`, `chrome-devtools`, `chrome-devtools-cli`, `cookie-debugging`,
  `debug-optimize-lcp`, `inspect-in-devtools`, `memory-leak-debugging`, `troubleshooting`)
  into `~/.claude/skills` and `~/.agents/skills` and preserved `~/.config/cd4a/config.json`.
- Earlier (2026-11-16, nested): `puppeteer-core`, `playwright-core`, `search_screenshot.py`
  with DuckDuckGo, and `chrome-devtools-mcp` stdio `initialize`/`tools/list`/`list_pages`
  via `podman exec -i`.
- **Not tried:** `--autoConnect` against a user-toggled `chrome://inspect/#remote-debugging`
  session, `--devtools-comments` / `inspect-in-devtools` interactively, Claude Code's
  plugin route (`/plugin marketplace add ChromeDevTools/chrome-devtools-mcp`),
  registered MCP servers in a live Claude Code/Codex/Gemini CLI session, `playwright-mcp`,
  `lighthouse`, `--experimentalScreencast` (`ffmpeg`), and any of this on the host.

## Sources

- [Changes to remote debugging switches to improve security](https://developer.chrome.com/blog/remote-debugging-port) (Chrome 136)
- [Chrome DevTools MCP configuration](https://developer.chrome.com/docs/devtools/agents/get-started/configuration)
- [Playwright MCP configuration](https://playwright.dev/mcp/configuration/browser-extension)
