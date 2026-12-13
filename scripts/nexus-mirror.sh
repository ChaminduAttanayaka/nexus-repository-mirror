#!/usr/bin/env bash
set -euo pipefail

# Nexus Repository Mirror
# Mirrors all assets from a source Nexus repository to a destination Nexus repository.
#
# Required environment variables:
#   SRC_URL, DST_URL
#   SRC_REPO, DST_REPO
#   SRC_USER, SRC_PASS
#   DST_USER, DST_PASS
#
# Optional:
#   WORKDIR=/tmp/nexus-mirror
#   CURL_INSECURE=false

required_vars=(
  SRC_URL DST_URL
  SRC_REPO DST_REPO
  SRC_USER SRC_PASS
  DST_USER DST_PASS
)

for var in "${required_vars[@]}"; do
  if [[ -z "${!var:-}" ]]; then
    echo "ERROR: Required environment variable '$var' is not set." >&2
    exit 1
  fi
done

WORKDIR="${WORKDIR:-/tmp/nexus-mirror}"
LIST_FILE="$WORKDIR/assets.txt"
LOG_FILE="$WORKDIR/mirror.log"
FAIL_FILE="$WORKDIR/failed.txt"
SKIPPED_FILE="$WORKDIR/skipped.txt"
CURL_INSECURE="${CURL_INSECURE:-false}"

CURL_TLS_ARGS=()
if [[ "$CURL_INSECURE" == "true" ]]; then
  CURL_TLS_ARGS=(-k)
fi

mkdir -p "$WORKDIR"
: > "$LIST_FILE"
: > "$LOG_FILE"
: > "$FAIL_FILE"
: > "$SKIPPED_FILE"

log() {
  echo "[$(date '+%F %T')] $*" | tee -a "$LOG_FILE"
}

cleanup_empty_dirs() {
  find "$WORKDIR" -type d -empty -delete 2>/dev/null || true
}

fetch_assets() {
  local token=""

  while :; do
    local url="$SRC_URL/service/rest/v1/search/assets?repository=$SRC_REPO"
    [[ -n "$token" ]] && url="${url}&continuationToken=${token}"

    local json
    json=$(curl "${CURL_TLS_ARGS[@]}" -fsS \
      -u "$SRC_USER:$SRC_PASS" \
      "$url")

    echo "$json" | jq -r '.items[].downloadUrl // empty' >> "$LIST_FILE"

    token=$(echo "$json" | jq -r '.continuationToken // empty')
    [[ -z "$token" ]] && break
  done
}

human_bar() {
  local current=$1
  local total=$2
  local width=40
  local filled=0
  local empty=0

  if (( total > 0 )); then
    filled=$(( current * width / total ))
  fi
  empty=$(( width - filled ))

  printf "\r[%s%s] %d/%d" \
    "$(printf '%0.s#' $(seq 1 "$filled") 2>/dev/null || true)" \
    "$(printf '%0.s-' $(seq 1 "$empty") 2>/dev/null || true)" \
    "$current" "$total"
}

extract_repo_and_rel() {
  local url="$1"
  local after_repo

  case "$url" in
    "$SRC_URL"/repository/*)
      after_repo="${url#"$SRC_URL/repository/"}"
      ;;
    *)
      return 1
      ;;
  esac

  [[ -z "$after_repo" ]] && return 1
  [[ "$after_repo" != */* ]] && return 1

  local src_repo="${after_repo%%/*}"
  local rel="${after_repo#*/}"

  [[ -z "$src_repo" || -z "$rel" ]] && return 1

  printf '%s\t%s\n' "$src_repo" "$rel"
}

log "Fetching asset list from source Nexus repo: $SRC_REPO"
fetch_assets

TOTAL=$(grep -c . "$LIST_FILE" || true)
SUCCESS=0
FAILED=0
SKIPPED=0
COUNT=0

if [[ "$TOTAL" -eq 0 ]]; then
  log "No assets found in repository $SRC_REPO"
  exit 1
fi

log "Discovered $TOTAL assets from search on $SRC_REPO"

while IFS= read -r url; do
  [[ -z "$url" ]] && continue
  COUNT=$((COUNT + 1))

  parsed="$(extract_repo_and_rel "$url" || true)"
  if [[ -z "$parsed" ]]; then
    FAILED=$((FAILED + 1))
    echo "$url" >> "$FAIL_FILE"
    log "[$COUNT/$TOTAL] PATH PARSE FAILED $url"
    human_bar "$COUNT" "$TOTAL"
    printf "  success=%d failed=%d skipped=%d" "$SUCCESS" "$FAILED" "$SKIPPED"
    continue
  fi

  src_repo="$(printf '%s' "$parsed" | cut -f1)"
  rel="$(printf '%s' "$parsed" | cut -f2-)"

  local_file="$WORKDIR/$src_repo/$rel"
  mkdir -p "$(dirname "$local_file")"

  echo
  log "[$COUNT/$TOTAL] Downloading from $src_repo/$rel"

  http_code=$(curl "${CURL_TLS_ARGS[@]}" -sS -L --retry 3 --retry-delay 2 \
    -u "$SRC_USER:$SRC_PASS" \
    -w "%{http_code}" \
    -o "$local_file" \
    "$url" || true)

  if [[ "$http_code" == "404" ]]; then
    rm -f "$local_file"
    cleanup_empty_dirs
    SKIPPED=$((SKIPPED + 1))
    echo "$url" >> "$SKIPPED_FILE"
    log "[$COUNT/$TOTAL] SKIPPED 404 $url"
    human_bar "$COUNT" "$TOTAL"
    printf "  success=%d failed=%d skipped=%d" "$SUCCESS" "$FAILED" "$SKIPPED"
    continue
  fi

  if [[ "$http_code" != "200" ]]; then
    rm -f "$local_file"
    cleanup_empty_dirs
    FAILED=$((FAILED + 1))
    echo "$url" >> "$FAIL_FILE"
    log "[$COUNT/$TOTAL] DOWNLOAD FAILED HTTP $http_code $url"
    human_bar "$COUNT" "$TOTAL"
    printf "  success=%d failed=%d skipped=%d" "$SUCCESS" "$FAILED" "$SKIPPED"
    continue
  fi

  log "[$COUNT/$TOTAL] Uploading to $DST_REPO/$rel"

  if curl "${CURL_TLS_ARGS[@]}" -# --retry 3 --retry-delay 2 -f \
    -u "$DST_USER:$DST_PASS" \
    --upload-file "$local_file" \
    "$DST_URL/repository/$DST_REPO/$rel"; then

    rm -f "$local_file"
    cleanup_empty_dirs

    SUCCESS=$((SUCCESS + 1))
    log "[$COUNT/$TOTAL] OK uploaded and removed local copy: $rel"
  else
    FAILED=$((FAILED + 1))
    echo "$url -> $DST_URL/repository/$DST_REPO/$rel" >> "$FAIL_FILE"
    log "[$COUNT/$TOTAL] UPLOAD FAILED $rel"
  fi

  human_bar "$COUNT" "$TOTAL"
  printf "  success=%d failed=%d skipped=%d" "$SUCCESS" "$FAILED" "$SKIPPED"

done < "$LIST_FILE"

cleanup_empty_dirs

echo
log "Completed. total=$TOTAL success=$SUCCESS failed=$FAILED skipped=$SKIPPED"
log "Log file: $LOG_FILE"
log "Failed file list: $FAIL_FILE"
log "Skipped file list: $SKIPPED_FILE"

if [[ "$FAILED" -gt 0 ]]; then
  log "ERROR: $FAILED asset(s) failed. See $FAIL_FILE"
  exit 2
fi
