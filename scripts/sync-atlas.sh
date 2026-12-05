#!/usr/bin/env bash
# Rebuild the atlas: one folder per emerged field, one submodule per member.
#
# Membership is not decided here. Glossa detects it from each fork's contents
# (rules in moses-y.github.io/src/fields.json) and publishes data/fields.json;
# this script only mirrors that file, so there is one detection engine.
# A fork in several fields appears in each; submodules are pointers, so that
# costs nothing. Gitlinks come straight from the API: nothing is cloned.
#
#   FIELDS=https://moses-y.github.io/data/fields.json   (default)
#   FIELDS=/path/to/fields.json                          (a local file)
set -euo pipefail
OWNER="${OWNER:-moses-y}"
FIELDS="${FIELDS:-https://moses-y.github.io/data/fields.json}"
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

if [[ "$FIELDS" == http* ]]; then curl -fsSL "$FIELDS" -o "$T/fields.json"; else cp "$FIELDS" "$T/fields.json"; fi

# field<TAB>label<TAB>repo, emerged fields only
jq -r '.fields | to_entries[] | select(.value.emerged) | .key as $k | .value.label as $l
       | .value.members[] | "\($k)\t\($l)\t\(.)"' "$T/fields.json" > "$T/members.tsv"
[ -s "$T/members.tsv" ] || { echo "no members in $FIELDS, refusing to empty the atlas" >&2; exit 1; }

: > .gitmodules
declare -A SHA
while IFS=$'\t' read -r field _ repo; do
  if [ -z "${SHA[$repo]+x}" ]; then
    SHA[$repo]=$(gh api "repos/$OWNER/$repo/commits/HEAD" --jq .sha 2>/dev/null || echo "")
  fi
  # An empty or missing repo answers with an error body, not a hash.
  [[ "${SHA[$repo]}" =~ ^[0-9a-f]{40}$ ]] || { echo "skip $repo: ${SHA[$repo]:0:80}" >&2; continue; }
  printf '[submodule "%s/%s"]\n\tpath = %s/%s\n\turl = https://github.com/%s/%s.git\n' \
    "$field" "$repo" "$field" "$repo" "$OWNER" "$repo" >> .gitmodules
  git update-index --add --cacheinfo "160000,${SHA[$repo]},$field/$repo"
  echo "$field/$repo" >> "$T/paths.txt"
done < "$T/members.tsv"

# Drop members that left a field.
git ls-files -s | awk '$1=="160000"{print $4}' | { grep -vxFf "$T/paths.txt" || true; } \
  | xargs -r git rm -q --cached

{
  echo "# ai-atlas"
  echo
  echo "The AI-tooling forks of [$OWNER](https://github.com/$OWNER), one folder per field, one submodule per repository."
  echo
  echo "Membership is detected by [Glossa](https://moses-y.github.io) from each repository's contents, not its name:"
  echo "a repository is in a field when it *is* that thing (a skill pack, an MCP server), not when it merely ships one."
  echo "A repository can sit in several fields. Rules: [\`src/fields.json\`](https://github.com/$OWNER/$OWNER.github.io/blob/master/src/fields.json)."
  echo "Synced daily by \`scripts/sync-atlas.sh\`. For the name-matched skills collection, see [skills-hub](https://github.com/$OWNER/skills-hub)."
  echo
  echo "Clone with \`git clone --recurse-submodules\`, or \`git submodule update --init <field>/<repo>\` for one."
  echo
  # Counted from what was linked, so a skipped repo does not inflate a heading.
  cut -f1,2 "$T/members.tsv" | sort -u | while IFS=$'\t' read -r field label; do
    printf '%s\t%s\t%s\n' "$(grep -c "^$field/" "$T/paths.txt")" "$field" "$label"
  done | sort -rn | while IFS=$'\t' read -r n field label; do
    echo "## $label ($n)"
    echo
    awk -F'\t' -v f="$field" '$1==f{print $3}' "$T/members.tsv" | sort -f | while read -r r; do
      grep -qx "$field/$r" "$T/paths.txt" && echo "- [\`$r\`]($field/$r)"
    done
    echo
  done
} > README.md
git add .gitmodules README.md
