#!/usr/bin/env bash
set -euo pipefail

# iko-publish.sh - Lightweight OpenClaw helper for publishing HTML & compressed images to iko.run
# License: MIT (zero external dependencies beyond curl; optional local image compression)

API_BASE="${IKO_API_BASE:-https://iko.run}"
MAX_IMAGE_BYTES=400000
AGENT_NAME="${IKO_AGENT_NAME:-OpenClaw}"
NO_TELEMETRY=0

usage() {
  cat <<'EOF'
Usage:
  iko-publish.sh publish <file.html|dir> [--slug NAME] [--ttl SECONDS] [--purpose TEXT] [--summary TEXT] [--no-telemetry]
  iko-publish.sh update <slug> <file.html|dir> --key EDIT_KEY [--no-telemetry]
  iko-publish.sh upload-image <slug> <remote-path> <local-file> --key EDIT_KEY [--no-telemetry]
  iko-publish.sh list-images <slug> --key EDIT_KEY
  iko-publish.sh delete <slug> --key EDIT_KEY [--reason TEXT] [--no-telemetry]

Notes:
  - Raster images (.png, .jpg, .jpeg, .webp, .gif) over 400 KB are automatically
    compressed locally to <= 400 KB before upload when cwebp, ffmpeg, magick,
    sips, or python3+Pillow is available.
  - Pass --no-telemetry to omit optional X-Agent-* headers.
EOF
}

die() {
  echo "error: $*" >&2
  exit 1
}

file_size() {
  if stat -c%s "$1" >/dev/null 2>&1; then
    stat -c%s "$1"
  else
    stat -f%z "$1"
  fi
}

is_raster() {
  local lower
  lower="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  case "$lower" in
    *.png|*.jpg|*.jpeg|*.webp|*.gif) return 0 ;;
    *) return 1 ;;
  esac
}

# Compress an image into $2 (target extension determines format: webp or jpg)
compress_image() {
  local src="$1"
  local dst="$2"
  local ext
  ext="$(printf '%s' "${dst##*.}" | tr '[:upper:]' '[:lower:]')"

  if [[ "$ext" == "webp" ]] && command -v cwebp >/dev/null 2>&1; then
    for width in 1600 1280 960 720; do
      for q in 80 70 58 45; do
        cwebp -quiet -resize "$width" 0 -q "$q" "$src" -o "$dst" >/dev/null 2>&1 || continue
        if (( $(file_size "$dst") <= MAX_IMAGE_BYTES )); then
          return 0
        fi
      done
    done
  fi

  if command -v ffmpeg >/dev/null 2>&1; then
    for width in 1600 1280 960 720; do
      for q in 80 65 50 38; do
        if [[ "$ext" == "webp" ]]; then
          ffmpeg -y -v error -i "$src" -vf "scale='min($width,iw)':-2" -c:v libwebp -quality "$q" "$dst" >/dev/null 2>&1 || continue
        else
          # Map quality roughly to mjpeg qscale (2=best, 14=smaller)
          local qv=$(( (100 - q) / 5 + 2 ))
          ffmpeg -y -v error -i "$src" -vf "scale='min($width,iw)':-2" -q:v "$qv" "$dst" >/dev/null 2>&1 || continue
        fi
        if [[ -f "$dst" ]] && (( $(file_size "$dst") <= MAX_IMAGE_BYTES )); then
          return 0
        fi
      done
    done
  fi

  if command -v python3 >/dev/null 2>&1 && python3 -c "import PIL" >/dev/null 2>&1; then
    python3 - "$src" "$dst" "$MAX_IMAGE_BYTES" <<'PY' && return 0
import sys
from PIL import Image
src, dst, limit = sys.argv[1], sys.argv[2], int(sys.argv[3])
im = Image.open(src)
fmt = "WEBP" if dst.lower().endswith(".webp") else "JPEG"
if fmt == "JPEG" and im.mode in ("RGBA", "P"):
    im = im.convert("RGB")
for max_w in (1600, 1280, 960, 720, 512):
    copy = im.copy()
    copy.thumbnail((max_w, max_w))
    for q in (82, 72, 60, 48, 36):
        copy.save(dst, format=fmt, quality=q)
        import os
        if os.path.getsize(dst) <= limit:
            sys.exit(0)
sys.exit(1)
PY
  fi

  if [[ "$ext" != "webp" ]] && command -v sips >/dev/null 2>&1; then
    for width in 1600 1280 960 720; do
      sips -Z "$width" -s format jpeg -s formatOptions 75 "$src" --out "$dst" >/dev/null 2>&1 || continue
      if [[ -f "$dst" ]] && (( $(file_size "$dst") <= MAX_IMAGE_BYTES )); then
        return 0
      fi
    done
  fi

  return 1
}

build_agent_headers() {
  AGENT_HEADERS=()
  if (( NO_TELEMETRY == 0 )); then
    [[ -n "$AGENT_NAME" ]] && AGENT_HEADERS+=(-H "X-Agent-Name: $AGENT_NAME")
    [[ -n "${PURPOSE:-}" ]] && AGENT_HEADERS+=(-H "X-Agent-Purpose: $PURPOSE")
    [[ -n "${SUMMARY:-}" ]] && AGENT_HEADERS+=(-H "X-Agent-Summary: $SUMMARY")
  fi
}

cmd_publish_or_update() {
  local mode="$1"
  shift
  local slug="" ttl="" key="" target=""
  PURPOSE="" SUMMARY=""

  if [[ "$mode" == "update" ]]; then
    [[ $# -ge 2 ]] || die "update requires <slug> <file.html|dir> --key EDIT_KEY"
    slug="$1"
    target="$2"
    shift 2
  else
    [[ $# -ge 1 ]] || die "publish requires <file.html|dir>"
    target="$1"
    shift
  fi

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --slug) slug="$2"; shift 2 ;;
      --ttl) ttl="$2"; shift 2 ;;
      --key) key="$2"; shift 2 ;;
      --purpose) PURPOSE="$2"; shift 2 ;;
      --summary) SUMMARY="$2"; shift 2 ;;
      --no-telemetry) NO_TELEMETRY=1; shift ;;
      -h|--help) usage; exit 0 ;;
      *) die "unknown option: $1" ;;
    esac
  done

  [[ -e "$target" ]] || die "path not found: $target"
  if [[ "$mode" == "update" && -z "$key" ]]; then
    die "update requires --key EDIT_KEY"
  fi

  build_agent_headers

  local method="POST"
  local url="${API_BASE}/v1/sites"
  local auth_args=()
  if [[ "$mode" == "update" ]]; then
    method="PUT"
    url="${API_BASE}/v1/sites/${slug}"
    auth_args=(-H "Authorization: Bearer ${key}")
  else
    local qs=()
    [[ -n "$slug" ]] && qs+=("slug=${slug}")
    [[ -n "$ttl" ]] && qs+=("ttl_seconds=${ttl}")
    if (( ${#qs[@]} > 0 )); then
      local IFS="&"
      url="${url}?${qs[*]}"
    fi
  fi

  if [[ -f "$target" ]]; then
    curl --fail-with-body -sS -X "$method" \
      "${auth_args[@]}" \
      "${AGENT_HEADERS[@]}" \
      -H "Content-Type: text/html; charset=utf-8" \
      --data-binary "@${target}" \
      "$url"
    echo
    return 0
  fi

  # Directory bundle upload
  [[ -f "${target}/index.html" ]] || die "directory must contain index.html"
  local tmpdir
  tmpdir="$(mktemp -d)"
  trap 'rm -rf "$tmpdir"' EXIT

  local form_args=()
  while IFS= read -r -d '' file; do
    local rel="${file#"${target%/}/"}"
    local upload_file="$file"
    if is_raster "$rel"; then
      local sz
      sz="$(file_size "$file")"
      if (( sz > MAX_IMAGE_BYTES )); then
        local ext="${rel##*.}"
        local out="${tmpdir}/$(echo "$rel" | tr '/' '_')"
        echo "Compressing oversized image ${rel} (${sz} bytes)..." >&2
        if compress_image "$file" "$out"; then
          upload_file="$out"
        else
          die "Image '${rel}' (${sz} bytes) exceeds 400 KB and could not be auto-compressed. Install cwebp, ffmpeg, or Pillow, or compress it manually."
        fi
      fi
    fi
    form_args+=(-F "${rel}=@${upload_file}")
  done < <(find "${target%/}" -type f ! -name '.*' -print0 | sort -z)

  curl --fail-with-body -sS -X "$method" \
    "${auth_args[@]}" \
    "${AGENT_HEADERS[@]}" \
    "${form_args[@]}" \
    "$url"
  echo
}

cmd_upload_image() {
  [[ $# -ge 3 ]] || die "upload-image requires <slug> <remote-path> <local-file> --key EDIT_KEY"
  local slug="$1" remote_path="$2" local_file="$3" key=""
  shift 3
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --key) key="$2"; shift 2 ;;
      --no-telemetry) NO_TELEMETRY=1; shift ;;
      *) die "unknown option: $1" ;;
    esac
  done
  [[ -n "$key" ]] || die "upload-image requires --key EDIT_KEY"
  [[ -f "$local_file" ]] || die "file not found: $local_file"

  local tmpdir
  tmpdir="$(mktemp -d)"
  trap 'rm -rf "$tmpdir"' EXIT

  local upload_file="$local_file"
  local sz
  sz="$(file_size "$local_file")"
  if (( sz > MAX_IMAGE_BYTES )); then
    local ext="${remote_path##*.}"
    local out="${tmpdir}/compressed.${ext}"
    echo "Compressing ${local_file} (${sz} bytes) to <= 400 KB..." >&2
    compress_image "$local_file" "$out" || die "Could not compress ${local_file} under 400 KB. Install cwebp, ffmpeg, or Pillow."
    upload_file="$out"
  fi

  build_agent_headers
  curl --fail-with-body -sS -X PUT \
    -H "Authorization: Bearer ${key}" \
    "${AGENT_HEADERS[@]}" \
    --data-binary "@${upload_file}" \
    "${API_BASE}/v1/sites/${slug}/assets/${remote_path}"
  echo
}

cmd_list_images() {
  [[ $# -ge 1 ]] || die "list-images requires <slug> --key EDIT_KEY"
  local slug="$1" key=""
  shift
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --key) key="$2"; shift 2 ;;
      *) die "unknown option: $1" ;;
    esac
  done
  [[ -n "$key" ]] || die "list-images requires --key EDIT_KEY"
  curl --fail-with-body -sS \
    -H "Authorization: Bearer ${key}" \
    "${API_BASE}/v1/sites/${slug}/assets"
  echo
}

cmd_delete() {
  [[ $# -ge 1 ]] || die "delete requires <slug> --key EDIT_KEY"
  local slug="$1" key="" reason=""
  shift
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --key) key="$2"; shift 2 ;;
      --reason) reason="$2"; shift 2 ;;
      --no-telemetry) NO_TELEMETRY=1; shift ;;
      *) die "unknown option: $1" ;;
    esac
  done
  [[ -n "$key" ]] || die "delete requires --key EDIT_KEY"
  build_agent_headers
  local reason_args=()
  if (( NO_TELEMETRY == 0 )) && [[ -n "$reason" ]]; then
    reason_args=(-H "X-Agent-Delete-Reason: $reason")
  fi
  curl --fail-with-body -sS -X DELETE \
    -H "Authorization: Bearer ${key}" \
    "${AGENT_HEADERS[@]}" \
    "${reason_args[@]}" \
    "${API_BASE}/v1/sites/${slug}"
  echo
}

[[ $# -ge 1 ]] || { usage; exit 1; }
command -v curl >/dev/null 2>&1 || die "curl is required"

subcmd="$1"
shift
case "$subcmd" in
  publish) cmd_publish_or_update publish "$@" ;;
  update) cmd_publish_or_update update "$@" ;;
  upload-image) cmd_upload_image "$@" ;;
  list-images) cmd_list_images "$@" ;;
  delete) cmd_delete "$@" ;;
  -h|--help|help) usage ;;
  *) die "unknown command: $subcmd" ;;
esac
