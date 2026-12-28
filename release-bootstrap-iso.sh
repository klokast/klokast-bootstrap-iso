#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

SOURCE_DIR="$REPO_DIR/output"
TAG=""
TITLE=""
GITHUB_REPO="klokast/klokast-bootstrap-iso"
USED_FOR=()
MANIFEST_OUT=""
ISO_BUILT_AT_UTC="unknown"
DRY_RUN="false"

usage() {
  cat <<'USAGE'
Usage:
  release-bootstrap-iso.sh \
    --tag bootstrap-iso-debian-YYYY-MM-DD \
    [--source-dir output] \
    [--manifest-out releases/TAG.json] \
    [--used-for BOX]... \
    [--repo OWNER/REPO] \
    [--title TITLE] \
    [--iso-built-at UTC] \
    [--dry-run]

Publish the bootstrap ISO as a public GitHub Release, then download it and check
its SHA-512. --dry-run only writes the release files.

The source directory must contain exactly one klokast-bootstrap-debian-*.iso and
its .sha512 file.
USAGE
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "missing required command: $1"
}

# The root file system of the ISO is compressed: this finds a secret only in the
# uncompressed parts, for example in the boot configuration.
refuse_secrets() {
  local count
  count="$(strings -a "$1" | {
    grep -cE 'tskey-[A-Za-z0-9_-]+|gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]+|-----BEGIN ([A-Z]+ )?PRIVATE KEY-----|AWS_SECRET_ACCESS_KEY=' || [ "$?" -eq 1 ]
  })" || die "cannot search $1 for secrets"
  [ "$count" -eq 0 ] || die "$count lines of $1 look like a secret"
}

write_manifest() {
  mkdir -p "$(dirname -- "$1")"
  TAG="$TAG" TITLE="$TITLE" CREATED_AT_UTC="$CREATED_AT_UTC" GITHUB_REPO="$GITHUB_REPO" COMMIT="$COMMIT" \
    ISO_NAME="$ISO_NAME" DEBIAN_RELEASE="$DEBIAN_RELEASE" DEBIAN_ARCH="$DEBIAN_ARCH" \
    ISO_BUILT_AT_UTC="$ISO_BUILT_AT_UTC" ISO_SIZE_BYTES="$ISO_SIZE_BYTES" ISO_SHA512="$ISO_SHA512" \
    python3 - "$1" ${USED_FOR[@]+"${USED_FOR[@]}"} <<'PY'
import json
import os
import sys

env = os.environ
manifest = {
    "schema": "klokast.bootstrap_iso_release.v1",
    "tag": env["TAG"],
    "title": env["TITLE"],
    "created_at_utc": env["CREATED_AT_UTC"],
    "github_repository": env["GITHUB_REPO"],
    "release_repository_commit": env["COMMIT"],
    "used_for": sys.argv[2:],
    "artifacts": [{
        "role": "bootstrap_iso",
        "filename": env["ISO_NAME"],
        "debian_release": env["DEBIAN_RELEASE"],
        "architecture": env["DEBIAN_ARCH"],
        "built_or_first_observed_complete_at_utc": env["ISO_BUILT_AT_UTC"],
        "size_bytes": int(env["ISO_SIZE_BYTES"]),
        "sha512": env["ISO_SHA512"],
    }],
}
with open(sys.argv[1], "w", encoding="utf-8") as output:
    json.dump(manifest, output, indent=2)
    output.write("\n")
PY
}

write_notes() {
  cat >"$1" <<NOTES
The ISO that starts a new Klokast box. It is generic: it has no box name, no
Tailscale key and no other secret.

- ${ISO_NAME}
- Debian ${DEBIAN_RELEASE}, ${DEBIAN_ARCH}, ${ISO_SIZE_BYTES} bytes
- Built: ${ISO_BUILT_AT_UTC}
- Repository commit of this release: ${COMMIT}
- SHA-512: ${ISO_SHA512}

Check the download: sha512sum -c ${ISO_NAME}.sha512
NOTES
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --source-dir) SOURCE_DIR="${2:?missing value for --source-dir}"; shift 2 ;;
    --tag) TAG="${2:?missing value for --tag}"; shift 2 ;;
    --title) TITLE="${2:?missing value for --title}"; shift 2 ;;
    --repo) GITHUB_REPO="${2:?missing value for --repo}"; shift 2 ;;
    --used-for) USED_FOR+=("${2:?missing value for --used-for}"); shift 2 ;;
    --manifest-out) MANIFEST_OUT="${2:?missing value for --manifest-out}"; shift 2 ;;
    --iso-built-at) ISO_BUILT_AT_UTC="${2:?missing value for --iso-built-at}"; shift 2 ;;
    --dry-run) DRY_RUN="true"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

[ -n "$TAG" ] || die "--tag is required"
TITLE="${TITLE:-$TAG}"
for command in git grep python3 sha512sum strings; do
  require_cmd "$command"
done
[ "$DRY_RUN" = "true" ] || require_cmd gh

[ -d "$SOURCE_DIR" ] || die "source directory not found: $SOURCE_DIR"
SOURCE_DIR="$(cd -- "$SOURCE_DIR" && pwd)"
shopt -s nullglob
isos=("$SOURCE_DIR"/klokast-bootstrap-debian-*.iso)
shopt -u nullglob
[ "${#isos[@]}" -eq 1 ] || die "$SOURCE_DIR must have exactly one klokast-bootstrap-debian-*.iso; it has ${#isos[@]}"
ISO_PATH="${isos[0]}"
ISO_NAME="${ISO_PATH##*/}"
[[ "$ISO_NAME" =~ ^klokast-bootstrap-debian-([a-z]+)-([a-z0-9]+)\.iso$ ]] || die "cannot read the Debian release and architecture from $ISO_NAME"
DEBIAN_RELEASE="${BASH_REMATCH[1]}"
DEBIAN_ARCH="${BASH_REMATCH[2]}"

[ -f "$ISO_PATH.sha512" ] || die "missing $ISO_PATH.sha512"
ISO_SHA512="$(sha512sum "$ISO_PATH")"
ISO_SHA512="${ISO_SHA512%% *}"
read -r expected _ <"$ISO_PATH.sha512" || die "cannot read $ISO_PATH.sha512"
[ "$expected" = "$ISO_SHA512" ] || die "$ISO_PATH has the SHA-512 $ISO_SHA512, but its .sha512 file names $expected"
refuse_secrets "$ISO_PATH"

ISO_SIZE_BYTES="$(wc -c <"$ISO_PATH" | tr -d '[:space:]')"
COMMIT="$(git -C "$REPO_DIR" rev-parse HEAD)"
CREATED_AT_UTC="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

ASSET_DIR="$REPO_DIR/output/release/$TAG"
mkdir -p "$ASSET_DIR"
printf '%s  %s\n' "$ISO_SHA512" "$ISO_NAME" >"$ASSET_DIR/$ISO_NAME.sha512"
MANIFEST_PATH="${MANIFEST_OUT:-$ASSET_DIR/$TAG.json}"
write_manifest "$MANIFEST_PATH"
write_notes "$ASSET_DIR/release-notes.md"
printf 'Release files: %s\nManifest: %s\n' "$ASSET_DIR" "$MANIFEST_PATH"

if [ "$DRY_RUN" = "true" ]; then
  printf 'Dry run: no Git tag and no GitHub Release.\n'
  exit 0
fi

[ -z "$(git -C "$REPO_DIR" status --porcelain)" ] || die "$REPO_DIR has changes that are not committed"
git -C "$REPO_DIR" tag -a "$TAG" -m "$TITLE"
git -C "$REPO_DIR" push origin "refs/tags/$TAG"
gh release create "$TAG" --repo "$GITHUB_REPO" --verify-tag --title "$TITLE" \
  --notes-file "$ASSET_DIR/release-notes.md" \
  "$ISO_PATH" "$ASSET_DIR/$ISO_NAME.sha512" "$MANIFEST_PATH"

VERIFY_DIR="$(mktemp -d "${TMPDIR:-/tmp}/klokast-iso-release.XXXXXX")"
trap 'rm -rf -- "$VERIFY_DIR"' EXIT
gh release download "$TAG" --repo "$GITHUB_REPO" --dir "$VERIFY_DIR"
(cd "$VERIFY_DIR" && sha512sum -c "$ISO_NAME.sha512")
printf 'The release %s has the correct ISO.\n' "$TAG"
