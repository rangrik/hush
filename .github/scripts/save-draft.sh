#!/usr/bin/env bash
set -euo pipefail

tag="v${HUSH_MARKETING_VERSION:?}"
title="Hush $HUSH_MARKETING_VERSION"
notes=$(mktemp "${RUNNER_TEMP:?}/hush-release-notes.XXXXXX")
trap 'rm -f "$notes"' EXIT

printf 'Build %s from commit %s.\n\n' "$HUSH_BUILD_VERSION" "$GITHUB_SHA" > "$notes"
assets=()
if [[ "${SIGNED_DOWNLOAD:-}" == true ]]; then
  printf 'This draft contains the Developer ID-signed, notarized universal build and its signed update feed.\n' >> "$notes"
  assets=(dist/Hush-macOS.zip dist/appcast.xml dist/SHA256SUMS.txt)
else
  printf 'The universal build passed. Configure Apple and Sparkle signing before attaching a distributable app.\n' >> "$notes"
fi

# Listing releases includes drafts, unlike the endpoint for finding a published release by tag.
release=$(gh api --paginate "repos/$GITHUB_REPOSITORY/releases?per_page=100" |
  jq -cs --arg tag "$tag" '[.[][] | select(.tag_name == $tag)] | first // null')

if [[ "$release" == null ]]; then
  gh release create "$tag" ${assets[@]+"${assets[@]}"} --repo "$GITHUB_REPOSITORY" \
    --draft --target "$GITHUB_SHA" --title "$title" --notes-file "$notes"
  exit 0
fi
if ! jq -e '.draft == true' <<< "$release" >/dev/null; then
  echo "Release $tag is already public. It was left unchanged."
  exit 0
fi
if [[ "$(jq -er '.target_commitish' <<< "$release")" != "$GITHUB_SHA" ]]; then
  echo "The existing draft $tag points at a different commit." >&2
  exit 1
fi
if [[ "${SIGNED_DOWNLOAD:-}" == true ]]; then
  gh release upload "$tag" "${assets[@]}" --repo "$GITHUB_REPOSITORY" --clobber
  gh release edit "$tag" --repo "$GITHUB_REPOSITORY" --title "$title" --notes-file "$notes"
fi
