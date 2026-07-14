#!/usr/bin/env bash
# Design-token guard (BAK-215): feature code must use .pulseStyle(...) tokens,
# never raw .font(.system(...)) — that ships San Francisco instead of the brand
# fonts (Hanken Grotesk / Oswald / Geist Mono). See Pulse/Core/DesignSystem/Typography.swift.
#
# Exclusions:
#   - Pulse/Core/DesignSystem/  — the token implementation itself (PulseFont
#     fallbacks and SF Symbol icon sizing legitimately call .system).
#   - PulseWatch/               — the watch target does not compile the
#     DesignSystem (no Theme/Typography/fonts bundled), so it cannot use
#     pulseStyle yet. Remove this exclusion when the watch adopts the tokens.
set -euo pipefail

cd "$(dirname "$0")/.."

offenders=$(grep -rn --include='*.swift' -F '.font(.system' Pulse PulseWidgets \
  | grep -v '^Pulse/Core/DesignSystem/' || true)

if [[ -n "$offenders" ]]; then
  count=$(wc -l <<<"$offenders")
  echo "✖ Design-token check failed: $count hardcoded .font(.system(...)) call(s) in feature code." >&2
  echo "  Use .pulseStyle(...) from Pulse/Core/DesignSystem/Typography.swift instead" >&2
  echo "  (add a properly named style there if no existing token fits):" >&2
  echo >&2
  echo "$offenders" >&2
  exit 1
fi

echo "✓ Design-token check passed: no hardcoded .font(.system(...)) in feature code."
