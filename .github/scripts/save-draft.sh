#!/usr/bin/env bash
set -euo pipefail

tag="v${HUSH_MARKETING_VERSION:?}"
title="Hush $HUSH_MARKETING_VERSION"
notes=$(mktemp "${RUNNER_TEMP:?}/hush-release-notes.XXXXXX")
trap 'rm -f "$notes"' EXIT

printf 'Build %s from commit %s.\n\n' "$HUSH_BUILD_VERSION" "$GITHUB_SHA" > "$notes"
development_asset=Hush-development-macOS.zip

# Listing releases includes drafts, unlike the endpoint for finding a published release by tag.
release=$(gh api --paginate "repos/$GITHUB_REPOSITORY/releases?per_page=100" |
  jq -cs --arg tag "$tag" '[.[][] | select(.tag_name == $tag)] | first // null')

if [[ "$release" != null ]]; then
  if ! jq -e '.draft == true' <<< "$release" >/dev/null; then
    echo "Release $tag is already public. It was left unchanged."
    exit 0
  fi
  if [[ "$(jq -er '.target_commitish' <<< "$release")" != "$GITHUB_SHA" ]]; then
    echo "The existing draft $tag points at a different commit." >&2
    exit 1
  fi
fi

if [[ "${SIGNED_DOWNLOAD:-}" == true ]]; then
  printf 'This draft contains the Developer ID-signed, notarized universal build and its signed update feed.\n' >> "$notes"
  assets=(dist/Hush-macOS.zip dist/appcast.xml dist/SHA256SUMS.txt)
else
  if jq -e 'any(.assets[]?; .name == "Hush-macOS.zip" or .name == "appcast.xml")' <<< "$release" >/dev/null; then
    echo "Release $tag already has a distribution build. It was left unchanged."
    exit 0
  fi
  if jq -e --arg asset "$development_asset" 'any(.assets[]?; .name == $asset and .state == "uploaded")' <<< "$release" >/dev/null; then
    echo "Release $tag already has its development build. It was left unchanged."
    exit 0
  fi
  printf 'Private universal development build for testing. It uses ad-hoc signing and has no update feed. Run the workflow with release signing credentials before publishing this draft.\n' >> "$notes"
  cp dist/Hush-macOS.zip "dist/$development_asset"
  assets=("dist/$development_asset")
fi

if [[ "$release" == null ]]; then
  gh release create "$tag" "${assets[@]}" --repo "$GITHUB_REPOSITORY" \
    --draft --target "$GITHUB_SHA" --title "$title" --notes-file "$notes"
  exit 0
fi

gh release upload "$tag" "${assets[@]}" --repo "$GITHUB_REPOSITORY" --clobber
if [[ "${SIGNED_DOWNLOAD:-}" == true ]] &&
   jq -e --arg asset "$development_asset" 'any(.assets[]?; .name == $asset)' <<< "$release" >/dev/null; then
  gh release delete-asset "$tag" "$development_asset" --repo "$GITHUB_REPOSITORY" --yes
fi
gh release edit "$tag" --repo "$GITHUB_REPOSITORY" --title "$title" --notes-file "$notes"
