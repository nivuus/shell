# shellcheck shell=bash
# lib/version.sh
# The version of the source tree being installed, written to <install>/.version
# (read by config/20-autoupdate.zsh to decide whether a release is newer).
#
# main is protected, so the version is never committed: package.json keeps
# the 0.0.0 placeholder, and the shared release workflow (nivuus/.github,
# release.yml) derives the version from the tags and stamps it into the
# release ARCHIVE only. A tracked .version file, copied as is, therefore said
# 3.0.0 for every release after it. The version comes from, in order:
#   1. the git tags, for a clone: `git describe --tags` from HEAD gives 3.3.3
#      on the tag itself and 3.3.3+5.g1a2b3c4 five commits later (above
#      3.3.3, below 3.3.4; the updater compares X.Y.Z only), with .dirty
#      appended when tracked files are modified. --tags because
#      `gh release create` makes lightweight tags;
#   2. package.json, for a release archive (no .git, version stamped);
# the same order as nivuus/mqtt's scripts/deb-version.sh.

: "${NIVUUS_VERSION_PLACEHOLDER:=0.0.0}"

# Prints the version of the tree at $1; prints nothing and returns 1 when it
# cannot tell (a clone without tags, such as a shallow CI checkout).
nivuus_source_version() {
    local src="$1" described version='' dirty=''
    if [ -e "$src/.git" ] && command -v git >/dev/null 2>&1; then
        # Root installing from a clone owned by an ordinary user: git
        # refuses that repository ("dubious ownership") unless it is
        # declared safe. Root is already running this tree's code, so
        # trusting its repository adds nothing.
        # The physical path: git compares safe.directory with it.
        if described="$(git -c safe.directory="$(cd "$src" && pwd -P)" -C "$src" describe --tags \
                --match 'v[0-9]*' --dirty=-dirty 2>/dev/null)"; then
            version="${described#v}"
            case "$version" in
                *-dirty) dirty=1; version="${version%-dirty}" ;;
            esac
            # <tag>-<distance>-g<sha>  ->  <tag>+<distance>.g<sha>
            version="$(printf '%s\n' "$version" | sed -E 's/^(.*)-([0-9]+)-(g[0-9a-f]+)$/\1+\2.\3/')"
            if [ -n "$dirty" ]; then
                case "$version" in
                    *+*) version="$version.dirty" ;;
                    *)   version="$version+dirty" ;;
                esac
            fi
        fi
    fi
    if [ -z "$version" ] && [ -f "$src/package.json" ]; then
        version="$(sed -n 's/^[[:space:]]*"version":[[:space:]]*"\([^"]*\)".*/\1/p' "$src/package.json" | head -n 1)"
    fi
    case "$version" in
        ''|"$NIVUUS_VERSION_PLACEHOLDER") return 1 ;;
    esac
    printf '%s\n' "$version"
}
