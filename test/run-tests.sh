#!/usr/bin/env bash
# Headless test harness for bin/music-explicit-remover.
#
# Each test runs in its own temp directory and is isolated.
# Prints "PASS: <name>" or "FAIL: <name> ..." per case and exits non-zero
# if any case failed.

set -uo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd -- "$HERE/.." && pwd)
SCRIPT="$ROOT/bin/music-explicit-remover"
MAKE_FIXTURE="$HERE/fixtures/make-fixture.sh"

if [[ ! -x "$SCRIPT" ]]; then
  echo "FATAL: $SCRIPT not found or not executable" >&2
  exit 2
fi
if [[ ! -x "$MAKE_FIXTURE" ]]; then
  echo "FATAL: $MAKE_FIXTURE not found or not executable" >&2
  exit 2
fi

PASSED=0
FAILED=0
FAILED_NAMES=()

# ---- helpers ----------------------------------------------------------------

# Read a single Vorbis tag value from a flac file, defaulting to "" if missing.
get_tag() {
  local file=$1 key=$2
  metaflac --show-tag="$key" "$file" 2>/dev/null | sed -E "s/^${key}=//"
}

assert_eq() {
  local label=$1 expected=$2 actual=$3
  if [[ "$expected" != "$actual" ]]; then
    echo "  assertion failed [$label]"
    echo "    expected: $(printf %q "$expected")"
    echo "    actual:   $(printf %q "$actual")"
    return 1
  fi
}

assert_file_exists() {
  local label=$1 path=$2
  if [[ ! -e "$path" ]]; then
    echo "  assertion failed [$label]: missing $path"
    return 1
  fi
}

assert_file_absent() {
  local label=$1 path=$2
  if [[ -e "$path" ]]; then
    echo "  assertion failed [$label]: unexpected $path"
    return 1
  fi
}

# Run a test by name. The function with the same name must exist.
# Important: we MUST NOT wrap the subshell in `if (...)`, `(...) && ...`, or
# `(...) || ...`. Per bash, a subshell run in any of those contexts has its
# inherited `set -e` ignored (and so do all commands inside it, even if we
# `set -e` again at the top of the subshell). Using `;` keeps set -e effective.
run() {
  local name=$1
  local sandbox
  sandbox=$(mktemp -d -t explicit-remover-test-XXXXXX)
  local rc=0
  ( set -e; cd "$sandbox"; "$name" "$sandbox" ) ; rc=$?
  if (( rc == 0 )); then
    echo "PASS: $name"
    PASSED=$((PASSED + 1))
  else
    echo "FAIL: $name (exit $rc)"
    FAILED=$((FAILED + 1))
    FAILED_NAMES+=("$name")
  fi
  rm -rf "$sandbox"
}

# ---- tests ------------------------------------------------------------------

test_strips_explicit_from_title_and_album() {
  local sb=$1
  "$MAKE_FIXTURE" "$sb/song.flac" \
    "TITLE=Foo [Explicit]" \
    "ARTIST=Bar" \
    "ALBUM=Baz [EXPLICIT]"

  "$SCRIPT" "$sb" >/dev/null

  assert_eq "title cleaned"  "Foo" "$(get_tag "$sb/song.flac" TITLE)"
  assert_eq "album cleaned"  "Baz" "$(get_tag "$sb/song.flac" ALBUM)"
  assert_eq "artist preserved" "Bar" "$(get_tag "$sb/song.flac" ARTIST)"
}

test_preserves_unrelated_tags() {
  local sb=$1
  "$MAKE_FIXTURE" "$sb/song.flac" \
    "TITLE=Hello [Explicit]" \
    "ARTIST=Someone" \
    "TRACKNUMBER=3" \
    "GENRE=Rap"

  "$SCRIPT" "$sb" >/dev/null

  assert_eq "title cleaned" "Hello" "$(get_tag "$sb/song.flac" TITLE)"
  assert_eq "artist kept"   "Someone" "$(get_tag "$sb/song.flac" ARTIST)"
  assert_eq "track kept"    "3" "$(get_tag "$sb/song.flac" TRACKNUMBER)"
  assert_eq "genre kept"    "Rap" "$(get_tag "$sb/song.flac" GENRE)"
}

test_renames_file() {
  local sb=$1
  "$MAKE_FIXTURE" "$sb/Song [Explicit].flac" "TITLE=Song"

  "$SCRIPT" "$sb" >/dev/null

  assert_file_exists "renamed"          "$sb/Song.flac"
  assert_file_absent "old name removed" "$sb/Song [Explicit].flac"
}

test_recursive_walk() {
  local sb=$1
  mkdir -p "$sb/Artist/Album [Explicit]"
  "$MAKE_FIXTURE" "$sb/Artist/Album [Explicit]/track [Explicit].flac" \
    "TITLE=Track [Explicit]" \
    "ALBUM=Album [Explicit]"

  "$SCRIPT" "$sb" >/dev/null

  assert_file_exists "file renamed in nested folder" \
    "$sb/Artist/Album/track.flac"
  assert_file_absent "nested explicit folder gone" \
    "$sb/Artist/Album [Explicit]"
  assert_eq "nested title cleaned" "Track" \
    "$(get_tag "$sb/Artist/Album/track.flac" TITLE)"
  assert_eq "nested album cleaned" "Album" \
    "$(get_tag "$sb/Artist/Album/track.flac" ALBUM)"
}

test_renames_nested_explicit_folders_bottom_up() {
  local sb=$1
  mkdir -p "$sb/Artist [Explicit]/Album [Explicit]"
  "$MAKE_FIXTURE" "$sb/Artist [Explicit]/Album [Explicit]/song.flac" \
    "TITLE=Song"

  "$SCRIPT" "$sb" >/dev/null

  assert_file_exists "outer folder renamed" "$sb/Artist"
  assert_file_exists "inner folder renamed" "$sb/Artist/Album"
  assert_file_exists "file moved with folders" "$sb/Artist/Album/song.flac"
  assert_file_absent "no leftover explicit dir" "$sb/Artist [Explicit]"
}

test_idempotent() {
  local sb=$1
  "$MAKE_FIXTURE" "$sb/Song [Explicit].flac" "TITLE=Song [Explicit]"

  "$SCRIPT" "$sb" >/dev/null
  "$SCRIPT" "$sb" >/dev/null

  assert_file_exists "still exists"   "$sb/Song.flac"
  assert_eq          "title clean"    "Song" "$(get_tag "$sb/Song.flac" TITLE)"
}

test_dry_run_makes_no_changes() {
  local sb=$1
  "$MAKE_FIXTURE" "$sb/Song [Explicit].flac" \
    "TITLE=Song [Explicit]" \
    "ALBUM=Album [Explicit]"

  local out
  out=$("$SCRIPT" --dry-run "$sb")

  assert_file_exists "file untouched"  "$sb/Song [Explicit].flac"
  assert_file_absent "no rename done"  "$sb/Song.flac"
  assert_eq "title untouched" "Song [Explicit]" \
    "$(get_tag "$sb/Song [Explicit].flac" TITLE)"
  assert_eq "album untouched" "Album [Explicit]" \
    "$(get_tag "$sb/Song [Explicit].flac" ALBUM)"

  if ! grep -q -- "Song.flac" <<<"$out"; then
    echo "  dry-run output should mention target name; got:"
    echo "$out" | sed 's/^/    /'
    return 1
  fi
}

test_rename_collision_file() {
  local sb=$1
  "$MAKE_FIXTURE" "$sb/Song [Explicit].flac" "TITLE=Song [Explicit]"
  "$MAKE_FIXTURE" "$sb/Song.flac" "TITLE=Song"

  local rc=0
  "$SCRIPT" "$sb" >/dev/null 2>&1 || rc=$?

  assert_eq "non-zero exit on collision" "1" "$rc"
  assert_file_exists "explicit file kept (collision)" "$sb/Song [Explicit].flac"
  assert_file_exists "clean file kept (collision)"    "$sb/Song.flac"
  assert_eq "tags still cleaned despite collision" "Song" \
    "$(get_tag "$sb/Song [Explicit].flac" TITLE)"
}

test_rename_collision_folder() {
  local sb=$1
  mkdir -p "$sb/Album [Explicit]" "$sb/Album"
  "$MAKE_FIXTURE" "$sb/Album [Explicit]/song.flac" "TITLE=Song"

  local rc=0
  "$SCRIPT" "$sb" >/dev/null 2>&1 || rc=$?

  assert_eq "non-zero exit on folder collision" "1" "$rc"
  assert_file_exists "explicit folder still there"    "$sb/Album [Explicit]"
  assert_file_exists "clean folder still there"       "$sb/Album"
}

test_clean_file_is_noop() {
  local sb=$1
  "$MAKE_FIXTURE" "$sb/Clean.flac" "TITLE=Clean" "ARTIST=Bar"
  local before
  before=$(stat -f %m "$sb/Clean.flac")

  sleep 1
  "$SCRIPT" "$sb" >/dev/null

  local after
  after=$(stat -f %m "$sb/Clean.flac")
  assert_eq "mtime unchanged on clean file" "$before" "$after"
}

test_case_insensitive_marker() {
  local sb=$1
  "$MAKE_FIXTURE" "$sb/song.flac" \
    "TITLE=Foo [explicit]" \
    "ALBUM=Bar [Explicit]" \
    "GENRE=Baz [EXPLICIT]"

  "$SCRIPT" "$sb" >/dev/null

  assert_eq "lowercase explicit"  "Foo" "$(get_tag "$sb/song.flac" TITLE)"
  assert_eq "mixed case explicit" "Bar" "$(get_tag "$sb/song.flac" ALBUM)"
  assert_eq "uppercase explicit"  "Baz" "$(get_tag "$sb/song.flac" GENRE)"
}

test_renames_lrc_files() {
  local sb=$1
  cat >"$sb/01 - Song [Explicit].lrc" <<'EOF'
[00:00.00]Intro
[00:12.34]First line [Explicit]-style timestamp must stay
[00:30.50]Second line
EOF
  local original
  original=$(cat "$sb/01 - Song [Explicit].lrc")

  "$SCRIPT" "$sb" >/dev/null

  assert_file_exists "lrc renamed"     "$sb/01 - Song.lrc"
  assert_file_absent "old lrc removed" "$sb/01 - Song [Explicit].lrc"

  local after
  after=$(cat "$sb/01 - Song.lrc")
  assert_eq "lrc content preserved" "$original" "$after"
}

test_lrc_rename_collision() {
  local sb=$1
  printf 'old\n' > "$sb/Song [Explicit].lrc"
  printf 'new\n' > "$sb/Song.lrc"

  local rc=0
  "$SCRIPT" "$sb" >/dev/null 2>&1 || rc=$?

  assert_eq "non-zero exit on lrc collision" "1" "$rc"
  assert_file_exists "explicit lrc kept" "$sb/Song [Explicit].lrc"
  assert_file_exists "clean lrc kept"    "$sb/Song.lrc"
}

test_preserves_multiline_lyrics_tag() {
  local sb=$1
  local lyrics=$'[00:00.00]Intro\n[00:12.34]First line\n[00:30.50]Second line'
  "$MAKE_FIXTURE" "$sb/song.flac" \
    "TITLE=Song [Explicit]" \
    "LYRICS=$lyrics"

  "$SCRIPT" "$sb" >/dev/null

  assert_eq "title cleaned"   "Song"    "$(get_tag "$sb/song.flac" TITLE)"
  assert_eq "lyrics intact"   "$lyrics" "$(get_tag "$sb/song.flac" LYRICS)"

  local count
  count=$(metaflac --list --block-type=VORBIS_COMMENT "$sb/song.flac" \
    | awk '/^  comments: / { print $NF; exit }')
  assert_eq "still exactly 2 comments after rewrite" "2" "$count"
}

test_renames_flac_and_sidecar_lrc_together() {
  local sb=$1
  "$MAKE_FIXTURE" "$sb/Track [Explicit].flac" "TITLE=Track [Explicit]"
  printf '[00:00.00]hi\n' > "$sb/Track [Explicit].lrc"

  "$SCRIPT" "$sb" >/dev/null

  assert_file_exists "flac renamed"  "$sb/Track.flac"
  assert_file_exists "lrc renamed"   "$sb/Track.lrc"
  assert_file_absent "old flac gone" "$sb/Track [Explicit].flac"
  assert_file_absent "old lrc gone"  "$sb/Track [Explicit].lrc"
  assert_eq "flac title cleaned" "Track" "$(get_tag "$sb/Track.flac" TITLE)"
}

# ---- runner -----------------------------------------------------------------

run test_strips_explicit_from_title_and_album
run test_preserves_unrelated_tags
run test_renames_file
run test_recursive_walk
run test_renames_nested_explicit_folders_bottom_up
run test_idempotent
run test_dry_run_makes_no_changes
run test_rename_collision_file
run test_rename_collision_folder
run test_clean_file_is_noop
run test_case_insensitive_marker
run test_renames_lrc_files
run test_lrc_rename_collision
run test_preserves_multiline_lyrics_tag
run test_renames_flac_and_sidecar_lrc_together

echo
echo "------------------------------------------------------------"
echo "Passed: $PASSED   Failed: $FAILED"
if (( FAILED > 0 )); then
  echo "Failed tests:"
  for n in "${FAILED_NAMES[@]}"; do echo "  - $n"; done
  exit 1
fi
