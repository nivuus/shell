#!/usr/bin/env bats

# The updater compiles the new release's modules inside the user's running
# shell, and `source ~/.zshrc` re-reads them there too: both parse every
# module while the previous load's aliases are defined. zsh expands aliases at
# parse time, so a `name() {` whose name is also one of our aliases turns into
# `name -opt() {` and the whole module stops parsing (v3.3.0 -> v3.3.5 update
# failed on `tree`). Every module must parse with all of our aliases defined.

setup() {
    NIVUUS_SHELL_DIR="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
    export NIVUUS_SHELL_DIR
}

# zsh code defining, as stand-ins, every alias the modules define: the state
# of a shell that has loaded the previous release.
_DEFINE_OUR_ALIASES='
setopt extended_glob
names=( ${(u)${(M)${(f)"$(cat "$NIVUUS_SHELL_DIR"/config/*.zsh "$NIVUUS_SHELL_DIR"/.zshrc)"}:#[[:space:]]#alias [^=]##=*}//(#b)[[:space:]]#alias ([^=]##)=*/$match[1]} )
(( $#names )) || { print "no alias found: the extraction is broken"; exit 2; }
for n in $names; do alias -- "$n=$n --stand-in"; done
'

@test "every module compiles while all the aliases the modules define exist" {
    run env OUT="$BATS_TEST_TMPDIR" zsh -f -c "$_DEFINE_OUR_ALIASES"'
cd "$NIVUUS_SHELL_DIR" || exit 2
rc=0
for f in config/*.zsh .zshrc; do
    cp -- "$f" "$OUT/${f//\//_}.zsh"
    zcompile "$OUT/${f//\//_}.zsh" || { print "FAILS: $f"; rc=1; }
done
exit $rc
'
    echo "$output"
    [ "$status" -eq 0 ]
}

@test "every .zsh file of the release archive compiles in the updater's shell" {
    # The archive as the release workflow builds it, staged then committed
    # into a throwaway index so uncommitted changes are part of it.
    local tree
    tree="$(cd "$NIVUUS_SHELL_DIR" && GIT_INDEX_FILE="$BATS_TEST_TMPDIR/index" \
        sh -c 'git read-tree HEAD && git add -A && git write-tree')"
    mkdir -p "$BATS_TEST_TMPDIR/release"
    (cd "$NIVUUS_SHELL_DIR" && git archive "$tree") | tar -x -C "$BATS_TEST_TMPDIR/release"

    [ ! -e "$BATS_TEST_TMPDIR/release/tests" ]

    # The shell running the updater has loaded the previous release.
    run zsh -f -c "$_DEFINE_OUR_ALIASES"'
rc=0
for f in "$1"/**/*.zsh(N.); do zcompile "$f" || { print "FAILS: ${f#$1/}"; rc=1; }; done
exit $rc
' zsh "$BATS_TEST_TMPDIR/release"
    echo "$output"
    [ "$status" -eq 0 ]
}
