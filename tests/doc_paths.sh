#!/bin/bash
# Check that every repo path the agent docs name in backticks exists: AGENTS.md and
# .agents/**/*.md, for `container/…`, `tests/…`, `docs/…`, `chrome/…`, `.github/…`,
# `.agents/…`, and `references/…` (relative to the skill's directory). Brace lists
# (`container/{deb,fedora}/`) are expanded; placeholders (`<name>`) and globs are skipped.
# CI runs this: bash tests/doc_paths.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# shellcheck disable=SC2016  # the backticks are literal
pattern='`(container|tests|docs|chrome|\.github|\.agents|references)/[^` ]*`'
fails=0 checked=0
while IFS= read -r doc; do
    dir=$(dirname "$doc")
    while IFS= read -r tok; do
        tok=${tok//\`/}
        case $tok in *'<'*|*'*'*|*'$'*|*'…'*|*'...'*) continue ;; esac
        [[ $tok =~ ^[A-Za-z0-9_./{},-]+$ ]] || continue
        base=.
        if [[ $tok == references/* ]]; then
            [[ $doc == .agents/skills/* ]] || continue   # AGENTS.md names them per skill
            base=$dir
        fi
        # Brace expansion only: the token holds no characters a shell would act on.
        paths=()
        eval "paths=($tok)"
        for p in "${paths[@]}"; do
            checked=$((checked + 1))
            if [ ! -e "$base/$p" ]; then
                echo "$doc: missing $p" >&2
                fails=$((fails + 1))
            fi
        done
    done < <(grep -oE "$pattern" "$doc" | sort -u)
done < <(find AGENTS.md .agents -name '*.md' | sort)

echo "doc paths: $checked checked, $fails missing"
[ "$fails" -eq 0 ]
