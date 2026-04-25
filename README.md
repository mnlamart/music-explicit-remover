# explicit-remover

A small Bash CLI that strips `[Explicit]` markers from:

- FLAC Vorbis comment tags (`TITLE`, `ALBUM`, anything else),
- FLAC filenames,
- `.lrc` lyrics sidecar filenames (content is left untouched),
- and directory names containing the marker (renamed bottom-up).

## Why

Some music download services append `[Explicit]` to titles, albums, filenames,
and folder names. This tool cleans them up consistently and idempotently.

## Prerequisites

- [`metaflac`](https://xiph.org/flac/) (from the `flac` package on Homebrew /
  apt). Used to read and write Vorbis comments.
- `ffmpeg` is only needed to run the test suite (it generates a tiny silent
  FLAC fixture).

On macOS:

```bash
brew install flac ffmpeg
```

## Usage

```bash
bin/music-explicit-remover [--dry-run|-n] [--quiet|-q] [PATH ...]
```

- `PATH` defaults to `./data`. Multiple paths are accepted.
- The walk is always recursive.
- Exits `0` on full success, `1` if any file or folder rename was skipped
  (collision with an existing destination), or any tag write failed.

### Examples

Dry run on `./data`:

```bash
./bin/music-explicit-remover --dry-run
```

Run for real on a specific folder:

```bash
./bin/music-explicit-remover ~/Music/Library
```

Process several roots at once, quietly:

```bash
./bin/music-explicit-remover --quiet ~/Music/Inbox ~/Music/Library
```

## What it does

For every `*.flac` (case-insensitive) under each given path:

1. Read all Vorbis comments via `metaflac --export-tags-to=-`. The parser is
   multi-line aware: lines beginning with a Vorbis-name-like prefix
   (`^[A-Za-z][A-Za-z0-9_-]*=`) start a new tag; other lines are continuations
   of the previous value, so multi-line tags such as `LYRICS` round-trip
   safely.
2. Remove case-insensitive `[Explicit]` markers from every value, consuming
   only the surrounding **horizontal** whitespace (`[[:blank:]]`), so embedded
   newlines in multi-line tags are preserved. Multiple horizontal spaces are
   collapsed to one and per-line edges trimmed.
3. If anything changed, rewrite the tags via
   `metaflac --remove-all-tags --set-tag=K=V --set-tag=K=V ...` (one
   `--set-tag` per tag — this preserves multi-line values that
   `--import-tags-from=` cannot represent).
4. If the basename contains `[Explicit]`, rename the file in place. Refuses to
   clobber an existing destination.

For every `*.lrc` (case-insensitive) the file content is left untouched and
only the filename is cleaned.

After all files are handled, walk the same paths again with `find -depth -type d`
(deepest first) and rename any directory whose name still contains `[Explicit]`,
again refusing to clobber.

The marker matching is case-insensitive: `[Explicit]`, `[EXPLICIT]`,
`[explicit]`, etc., are all stripped. Other bracketed tokens such as `[2026]`
are preserved.

## Tests

```bash
test/run-tests.sh
```

The test runner is headless: it builds tiny ~0.2 s silent FLAC fixtures with
`ffmpeg`/`metaflac`, runs the CLI against isolated temp directories, prints
`PASS`/`FAIL` per case, and exits non-zero if anything fails.

Coverage:

- Tag stripping for `TITLE` and `ALBUM`, including case variants.
- Other tags preserved verbatim (`ARTIST`, `TRACKNUMBER`, `GENRE`, ...).
- Multi-line tag values (e.g. `LYRICS`) round-trip without corruption and
  the comment count stays stable across runs.
- File rename: `Song [Explicit].flac` → `Song.flac`.
- `.lrc` lyrics sidecar files are renamed without touching their content
  (so internal `[mm:ss.cc]` timestamps stay intact), with collision handling.
- A `.flac` and its sidecar `.lrc` are renamed together.
- Recursive walk through nested folders.
- Folder rename, including bottom-up handling of nested explicit folders.
- Idempotency: a second run is a no-op and exits `0`.
- Dry-run mode: no filesystem changes, only reports.
- Rename collisions for both files and folders (skip + non-zero exit).
- Clean files left untouched (no rewrite, mtime preserved).

## Project layout

```text
explicit-remover/
├── README.md
├── bin/
│   └── music-explicit-remover
├── data/                    (ignored — your audio files)
└── test/
    ├── run-tests.sh
    └── fixtures/
        └── make-fixture.sh
```

## Out of scope

- Non-FLAC audio formats (MP3, M4A, OGG, ...).
- Editing embedded artwork or non-Vorbis metadata blocks.
- Editing the content of `.lrc` files (only their filenames are touched).
- Configurable recursion depth — the walk is always recursive.
