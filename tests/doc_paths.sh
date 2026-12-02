#!/bin/bash
# Check that:
# 1. Every repo path named in backticks in AGENTS.md and .agents/**/*.md exists:
#    container/..., tests/..., docs/..., chrome/..., .github/..., .agents/..., and
#    references/... (relative to the skill's root directory). Brace lists
#    (container/{deb,fedora}/) are expanded; placeholders (<name>) and globs are skipped.
# 2. Every relative markdown link or image target ([...](path), ![...](path)) across all
#    project markdown docs exists.
# CI runs this: bash tests/doc_paths.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# shellcheck disable=SC2016  # backticks are literal
backtick_re='`[^`]+`'
prefix_re='^(container|tests|docs|chrome|\.github|\.agents|references)/'
fails=0 checked=0 links_checked=0

while IFS= read -r doc; do
    while IFS= read -r span; do
        span=${span//\`/}
        for tok in $span; do
            tok=${tok#[\"\'(]}
            tok=${tok%[\"\'\),.;:]}
            [[ $tok =~ $prefix_re ]] || continue
            case $tok in *'<'*|*'*'*|*'$'*|*'…'*|*'...'*) continue ;; esac
            [[ $tok =~ ^[A-Za-z0-9_./{},-]+$ ]] || continue
            base=.
            if [[ $tok == references/* ]]; then
                [[ $doc == .agents/skills/* ]] || continue   # AGENTS.md names them per skill
                base=${doc%/references/*}
                base=${base%/SKILL.md}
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
        done
    done < <(awk '/^```/ { f = !f; next } !f { print }' "$doc" | grep -oE "$backtick_re" | sort -u || true)
done < <(find AGENTS.md .agents -name '*.md' | sort)

# Relative markdown links and images across user and agent docs
link_re='\]\([^)<>[:space:]]+\)'
while IFS= read -r doc; do
    dir=$(dirname "$doc")
    while IFS= read -r raw; do
        target=${raw#](}
        target=${target%)}
        case $target in
            ''|'#'*|http://*|https://*|mailto:*|file://*) continue ;;
            *'<'*|*'*'*|*'$'*|*'…'*|*'...'*) continue ;;
        esac
        target=${target%%#*}
        [ -n "$target" ] || continue
        links_checked=$((links_checked + 1))
        if [ ! -e "$dir/$target" ]; then
            echo "$doc: broken link $target" >&2
            fails=$((fails + 1))
        fi
    done < <(awk '/^```/ { f = !f; next } !f { print }' "$doc" | grep -oE "$link_re" | sort -u || true)
done < <(find README.md AGENTS.md TODO.md docs chrome container .agents -name '*.md' 2>/dev/null | sort)

echo "doc paths: $checked paths + $links_checked links checked, $fails missing"
[ "$fails" -eq 0 ]
