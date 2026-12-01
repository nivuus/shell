#!/usr/bin/env bats
# lib/version.sh and the step writing <install>/.version.
#
# Installing tag v3.3.3 used to leave .version at 3.0.0: the installer copied
# a tracked .version file that no release ever updated. Every fixture here is
# built in a temporary directory, never from this checkout's own .git (a
# worktree's .git is a pointer that does not resolve inside a container).

setup() {
    LIB="${BATS_TEST_DIRNAME}/../../lib"
    source "$LIB/log.sh"; source "$LIB/detect.sh"
    source "$LIB/manifest.sh"; source "$LIB/zshrc.sh"; source "$LIB/deps.sh"
    source "$LIB/steps.sh"; source "$LIB/version.sh"
    TMP="$(mktemp -d)"
    export NIVUUS_STATE_DIR="$TMP/state"
    unset NIVUUS_DRY_RUN
    export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
    export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
    REPO="$TMP/repo"
    mkdir -p "$REPO"
    git -C "$REPO" init -q -b main
    printf '{\n  "name": "nivuus-shell",\n  "version": "0.0.0"\n}\n' > "$REPO/package.json"
    git -C "$REPO" add package.json
    git -C "$REPO" commit -q -m "chore: initial"
}

teardown() { rm -rf "$TMP"; }

commit() { git -C "$REPO" commit -q --allow-empty -m "$1"; }

@test "a clone on a release tag is that version (lightweight tag, as gh release create makes)" {
    git -C "$REPO" tag v3.3.3
    run nivuus_source_version "$REPO"
    [ "$status" -eq 0 ]
    [ "$output" = "3.3.3" ]
}

@test "commits after the tag give a version above it and below the next one" {
    git -C "$REPO" tag v3.3.3
    commit "fix: one"; commit "fix: two"
    sha="$(git -C "$REPO" rev-parse --short=7 HEAD)"
    run nivuus_source_version "$REPO"
    [ "$status" -eq 0 ]
    [[ "$output" == "3.3.3+2.g"* ]]
    [[ "$output" == *"$sha"* ]]
}

@test "the tag reachable from HEAD wins over a higher tag elsewhere" {
    git -C "$REPO" tag v3.3.3
    git -C "$REPO" checkout -q -b other
    commit "feat: elsewhere"
    git -C "$REPO" tag v9.0.0
    git -C "$REPO" checkout -q main
    run nivuus_source_version "$REPO"
    [ "$output" = "3.3.3" ]
}

@test "modified tracked files are flagged dirty" {
    git -C "$REPO" tag -a v3.3.3 -m "Release v3.3.3"
    printf ' ' >> "$REPO/package.json"
    run nivuus_source_version "$REPO"
    [ "$output" = "3.3.3+dirty" ]
}

@test "root installing from a clone owned by someone else still reads its tags" {
    git -C "$REPO" tag v3.3.3
    # Git's own switch for its ownership test: the repository is seen as
    # owned by another user, as a user's clone is when root installs it.
    export GIT_TEST_ASSUME_DIFFERENT_OWNER=1
    run git -C "$REPO" describe --tags
    [ "$status" -ne 0 ]
    run nivuus_source_version "$REPO"
    [ "$status" -eq 0 ]
    [ "$output" = "3.3.3" ]
}

@test "a release archive (no .git) is the version stamped into package.json" {
    mkdir -p "$TMP/archive"
    printf '{\n  "name": "nivuus-shell",\n  "version": "3.3.3",\n  "x": 1\n}\n' > "$TMP/archive/package.json"
    run nivuus_source_version "$TMP/archive"
    [ "$status" -eq 0 ]
    [ "$output" = "3.3.3" ]
}

@test "the 0.0.0 placeholder is not a version" {
    mkdir -p "$TMP/archive"
    cp "$REPO/package.json" "$TMP/archive/"
    run nivuus_source_version "$TMP/archive"
    [ "$status" -eq 1 ]
    [ -z "$output" ]
    # A clone without any tag (a shallow CI checkout) falls back to the same.
    run nivuus_source_version "$REPO"
    [ "$status" -eq 1 ]
}

@test "write_version writes the derived version" {
    git -C "$REPO" tag v3.3.3
    nivuus_manifest_begin user "$TMP/install"
    nivuus_step_write_version "$REPO" "$TMP/install"
    [ "$(cat "$TMP/install/.version")" = "3.3.3" ]
}

@test "write_version replaces a stale version with 'unknown' when it cannot tell, and says why" {
    mkdir -p "$TMP/install"
    printf '3.0.0\n' > "$TMP/install/.version"
    nivuus_manifest_begin user "$TMP/install"
    run nivuus_step_write_version "$REPO" "$TMP/install"
    [ "$status" -eq 0 ]
    [[ "$output" == *"git fetch --tags"* ]]
    [ "$(cat "$TMP/install/.version")" = "unknown" ]
}

@test "this repository commits no version: placeholder package.json, no .version file" {
    ROOT="${BATS_TEST_DIRNAME}/../.."
    [ ! -e "$ROOT/.version" ]
    grep -q '"version": "0.0.0"' "$ROOT/package.json"
}
