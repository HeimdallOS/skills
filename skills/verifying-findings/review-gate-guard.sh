#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Copyright The HeimdallOS Authors.
#
# Stop hook for the verifying-findings skill.
#
# When a session stops, find the review files it wrote (review-<number>.md, as
# the code-review skill names them) and check that every BLOCKER and MAJOR
# finding carries a "Verified:" line and that the review has a "Gate:" line.
# If not, block the stop once with a message that says what is missing; the
# second stop always passes (stop_hook_active), so the hook cannot trap a
# session. It fails open on any tooling or parse problem.
#
# Set REVIEW_FILE to check one file by path instead of the files found in the
# transcript.
#
# Adapted from ben-manes/caffeine .claude/hooks/audit-report-guard.sh
# (Apache-2.0, Copyright Ben Manes).
set -u

input=$(cat)

command -v jq >/dev/null 2>&1 || exit 0

# Claude Code sets stop_hook_active when this stop follows a block by a Stop hook.
active=$(printf '%s' "$input" | jq -r '.stop_hook_active // false' 2>/dev/null)
[ "$active" = "true" ] && exit 0

files=()
if [ -n "${REVIEW_FILE:-}" ]; then
  files=("$REVIEW_FILE")
else
  transcript=$(printf '%s' "$input" | jq -r '.transcript_path // ""' 2>/dev/null)
  { [ -n "$transcript" ] && [ -f "$transcript" ]; } || exit 0
  # Parse each line on its own, so that one unparseable line does not hide later writes.
  while IFS= read -r path; do
    files+=("$path")
  done < <(jq -Rr 'fromjson? | select(.type=="assistant")
                   | (.message.content // empty)
                   | (if type=="array" then .[] else empty end)
                   | select(.type=="tool_use" and (.name=="Write" or .name=="Edit" or .name=="MultiEdit"))
                   | (.input.file_path // empty)' "$transcript" 2>/dev/null \
           | grep -E '(^|/)review-[0-9]+\.md$' | sort -u)
fi

[ "${#files[@]}" -gt 0 ] || exit 0

problems=""
for file in "${files[@]}"; do
  [ -f "$file" ] || continue
  missing=$(awk '
    # A finding starts with "<n>. `BLOCKER`" or "<n>. `MAJOR`"; another numbered
    # item or a heading ends it.
    function finish() { if (open && !verified) print "  " title; open = 0 }
    /^[0-9]+\. `(BLOCKER|MAJOR)`/ { finish(); open = 1; verified = 0; title = substr($0, 1, 100); next }
    /^[0-9]+\. / || /^#/ || /^\*\*[A-Z][a-z]+\.\*\*/ { finish(); next }
    open && /^[[:space:]]*Verified:/ { verified = 1 }
    END { finish() }
  ' "$file")
  if [ -n "$missing" ]; then
    problems+="$file: these findings have no Verified: line:"$'\n'"$missing"$'\n'
  fi
  if ! grep -q 'Gate:' "$file"; then
    problems+="$file: no Gate: line under Evidence checked."$'\n'
  fi
done

[ -n "$problems" ] || exit 0

reason="[review-gate-guard] The review is not through the gate of the verifying-findings skill.
${problems}
Run sections 2 to 4 of verifying-findings for each finding listed: give it to a verifier, then add
its Verified: line, or cap it, turn it into a question or drop it. Add the Gate: line of section 8.
If a finding cannot be verified in this session, say so in its Verified: line instead."

jq -nc --arg r "$reason" '{decision:"block", reason:$r}'
exit 0
