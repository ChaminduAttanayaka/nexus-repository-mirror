#!/usr/bin/env bats
# Tests run against a stubbed curl, so no Nexus server is needed.

setup() {
  SCRIPT="$BATS_TEST_DIRNAME/../scripts/nexus-mirror.sh"
  export PATH="$BATS_TEST_DIRNAME/stubs:$PATH"
  export WORKDIR="$BATS_TEST_TMPDIR/work"
  export STUB_LOG="$BATS_TEST_TMPDIR/curl.log"
  export SRC_URL="https://src.example.test" DST_URL="https://dst.example.test"
  export SRC_REPO="maven-releases" DST_REPO="maven-mirror"
  export SRC_USER="u" SRC_PASS="p" DST_USER="u" DST_PASS="p"
  export STUB_ASSETS_JSON='{"items":[{"downloadUrl":"https://src.example.test/repository/maven-releases/com/acme/app/1.0/app-1.0.jar"}],"continuationToken":null}'
}

@test "fails fast when a required variable is missing" {
  unset DST_PASS
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"DST_PASS"* ]]
}

@test "exits non-zero when the source repository is empty" {
  export STUB_ASSETS_JSON='{"items":[],"continuationToken":null}'
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"No assets found"* ]]
}

@test "mirrors an asset and uploads it to the destination path" {
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  grep -q "upload-file" "$STUB_LOG"
  grep -q "https://dst.example.test/repository/maven-mirror/com/acme/app/1.0/app-1.0.jar" "$STUB_LOG"
  grep -q "success=1 failed=0 skipped=0" "$WORKDIR/mirror.log"
}

@test "records a 404 download as skipped" {
  export STUB_DOWNLOAD_CODE=404
  run bash "$SCRIPT"
  grep -q "app-1.0.jar" "$WORKDIR/skipped.txt"
  ! grep -q "upload-file" "$STUB_LOG"
}

@test "records a failed upload and exits with status 2" {
  export STUB_UPLOAD_RC=22
  run bash "$SCRIPT"
  [ "$status" -eq 2 ]
  grep -q "app-1.0.jar" "$WORKDIR/failed.txt"
}
