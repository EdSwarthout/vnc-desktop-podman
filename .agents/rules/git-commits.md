# Git Commit Conventions

- Commit only when asked, directly on `main`, and never push (see AGENTS.md).
- End every commit message you create with a `Co-Authored-By:` trailer, separated from the
  subject/body by a blank line, naming the agent and the model that wrote the change.
- If your tool documents its own trailer, use that one. Otherwise use
  `Co-Authored-By: <Agent> (<human-readable model name>) <noreply@<vendor domain>>`.
- Examples:
  - Antigravity: `Co-Authored-By: Antigravity (Gemini 4 Neon) <noreply@google.com>`
  - Claude Code: `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`
  - OpenCode, Codex and others: the same pattern, with the agent and model actually used.
