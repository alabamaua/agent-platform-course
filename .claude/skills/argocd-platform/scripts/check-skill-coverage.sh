#!/usr/bin/env bash
# Every ArgoCD Application of the Platform must have a skill that covers its installation and configuration.
# Renders the app-of-apps with every optional Application on (the Tailscale Add-on, the pi-go Harness, both trace-store providers), reads the coverage table in ../SKILL.md, and fails when
#   - an Application has no row in the table,
#   - a row names a skill that has no SKILL.md,
#   - the skill's SKILL.md never names the Application,
#   - a row names an Application that no longer exists.
# Usage: .claude/skills/argocd-platform/scripts/check-skill-coverage.sh     (from anywhere in the repo; needs helm)
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(cd "$here/../../../.." && pwd)"
skills="$repo/.claude/skills"
table="$here/../SKILL.md"
platform="$repo/course/platform"
command -v helm >/dev/null || { echo "error: helm not found" >&2; exit 2; }

# observability.provider decides which trace-store Applications exist, so the chart is rendered once per provider.
apps="$(for provider in phoenix tempo langfuse; do
  helm template platform "$platform/apps" -f "$platform/platform-lock.json" --set repoURL=http://example/platform.git --set tailscale.enabled=true --set harnesses.piGo.enabled=true --set observability.provider="$provider"
done | awk '/^kind: Application/ {a=1} a && /^  name: / {print $2; a=0}' | sort -u)"
[ -n "$apps" ] || { echo "error: the app-of-apps rendered no Application" >&2; exit 2; }

# Rows between the two markers: | `application` | wave | `skill` | ...
rows="$(awk '/<!-- coverage:start -->/ {on=1; next} /<!-- coverage:end -->/ {on=0} on && /^\| `/' "$table" |
  awk -F'|' '{gsub(/[ `]/, "", $2); gsub(/[ `]/, "", $4); print $2 " " $4}')"

fail=0
for app in $apps; do
  skill="$(awk -v a="$app" '$1 == a {print $2}' <<<"$rows")"
  if [ -z "$skill" ]; then echo "MISSING  $app: no row in the coverage table"; fail=1; continue; fi
  if [ ! -f "$skills/$skill/SKILL.md" ]; then echo "MISSING  $app: skill $skill has no SKILL.md"; fail=1; continue; fi
  if ! grep -q -- "\`$app\`" "$skills/$skill/SKILL.md"; then echo "MISSING  $app: $skill/SKILL.md never names \`$app\`"; fail=1; continue; fi
  printf 'ok       %-22s %s\n' "$app" "$skill"
done
while read -r app skill; do
  [ -n "$app" ] || continue
  grep -qx -- "$app" <<<"$apps" || { echo "STALE    $app: in the table, not an Application any more"; fail=1; }
done <<<"$rows"
[ "$fail" = 0 ] && echo "every Application has a skill ($(wc -l <<<"$apps" | tr -d ' ') Applications)" || echo "coverage is incomplete"
exit "$fail"
