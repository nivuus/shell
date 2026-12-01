#!/usr/bin/env bats
# A system-wide install over a previous PER-USER install (2026-12-01): root
# installed v3.3.3 with `install.sh --non-interactive`, but root's ~/.zshrc
# still held the v3.0.0 hook, read after /etc/zsh/zshrc, so every root shell
# kept running ~/.nivuus-shell 3.0.0. The installer now removes the
# installing account's own hook and reports everybody else's.
#
# Everything happens in a fake root ($TMP/root) through the NIVUUS_*
# variables of lib/detect.sh; nothing here touches /etc, /usr or /var.

load '../helpers/fingerprint'

setup() {
    NIVUUS_SHELL_DIR="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
    export NIVUUS_SHELL_DIR
    NIVUUS="$NIVUUS_SHELL_DIR/bin/nivuus"
    TMP="$(mktemp -d)"
    R="$TMP/root"
    mkdir -p "$R/etc/zsh" "$R/etc/skel" "$R/home/alice" "$R/home/bob" "$TMP/home"
    printf '# distro defaults\n' > "$R/etc/zsh/zshrc"
    printf '/bin/bash\n/usr/bin/zsh\n' > "$R/etc/shells"
    cat > "$TMP/passwd" <<EOP
root:x:0:0:root:$TMP/home:/usr/bin/zsh
alice:x:1000:1000::$R/home/alice:/usr/bin/zsh
bob:x:1001:1001::$R/home/bob:/usr/bin/zsh
EOP
    printf 'UID_MIN 1000\nUID_MAX 60000\n' > "$TMP/login.defs"
    export HOME="$TMP/home"
    export NIVUUS_ETC_DIR="$R/etc"
    export NIVUUS_SYSTEM_PREFIX="$R/usr/local/share/nivuus-shell"
    export NIVUUS_SYSTEM_STATE_DIR="$R/var/lib/nivuus"
    export NIVUUS_PASSWD="$TMP/passwd"
    export NIVUUS_LOGIN_DEFS="$TMP/login.defs"
    export NIVUUS_PKG_MANAGER=apt-get
    unset NIVUUS_STATE_DIR NIVUUS_SYSTEM_ZSHRC NIVUUS_DRY_RUN NIVUUS_MINIMAL
    export NIVUUS_UID=0

    # Root's own ~/.zshrc, as v3.0.0 left it, plus the account's own lines:
    # a CRLF line and non-Latin text must come out byte for byte.
    {
        printf '# Nivuus Shell Configuration\n'
        printf 'export NIVUUS_SHELL_DIR="%s"\n' "$HOME/.nivuus-shell"
        printf 'source "$NIVUUS_SHELL_DIR/.zshrc"\n'
        printf '\n# bun completions\n'
        printf 'export BUN_INSTALL="$HOME/.bun"\r\n'
        printf '# café ☕ 日本語 — مرحبا\n'
    } > "$HOME/.zshrc"
    tail -n +4 "$HOME/.zshrc" > "$TMP/root-rest"
    cp "$HOME/.zshrc" "$TMP/root-orig"
    mkdir -p "$HOME/.nivuus-shell"

    # alice: a 3.1+ per-user delimited block. bob: nothing of Nivuus.
    {
        printf '# >>> nivuus shell >>>\n'
        printf 'export NIVUUS_SHELL_DIR="%s"\n' "$R/home/alice/.nivuus-shell"
        printf 'source "$NIVUUS_SHELL_DIR/.zshrc"\n'
        printf '# <<< nivuus shell <<<\n'
        printf 'alias ll="ls -l"\n'
    } > "$R/home/alice/.zshrc"
    printf 'export EDITOR=vim\n' > "$R/home/bob/.zshrc"
    # /etc/skel as v3.0.0 system mode wrote it.
    printf '# Nivuus Shell Configuration\nexport NIVUUS_SHELL_DIR="/etc/nivuus-shell"\nsource "$NIVUUS_SHELL_DIR/.zshrc"\n' \
        > "$R/etc/skel/.zshrc"
}

teardown() { rm -rf "$TMP"; }

@test "the installing account's own per-user hook is removed, the rest is byte-identical" {
    run "$NIVUUS" install --system --yes --minimal
    [ "$status" -eq 0 ]
    cmp "$TMP/root-rest" "$HOME/.zshrc"
    [[ "$output" == *"$HOME/.zshrc loaded the per-user install in $HOME/.nivuus-shell"* ]]
    [[ "$output" == *"rm -rf '$HOME/.nivuus-shell'"* ]]
}

@test "the previous content is backed up, named in the message, and uninstall puts it back" {
    run "$NIVUUS" install --system --yes --minimal
    [ "$status" -eq 0 ]
    backup="$(printf '%s\n' "$output" | sed -n 's/.*Previous content kept in \([^;]*\);.*/\1/p')"
    [ -n "$backup" ]
    cmp "$TMP/root-orig" "$backup"
    run "$NIVUUS" uninstall --yes
    [ "$status" -eq 0 ]
    cmp "$TMP/root-orig" "$HOME/.zshrc"
}

@test "a private ~/.zshrc stays private: mode and owner survive the rewrite" {
    chmod 600 "$HOME/.zshrc"
    owner="$(stat -c '%u:%g' "$HOME/.zshrc")"
    run "$NIVUUS" install --system --yes --minimal
    [ "$status" -eq 0 ]
    cmp "$TMP/root-rest" "$HOME/.zshrc"
    [ "$(fs_perms "$HOME/.zshrc")" = "600" ]
    [ "$(stat -c '%u:%g' "$HOME/.zshrc")" = "$owner" ]
}

@test "uninstall after the account edited ~/.zshrc keeps the edit" {
    "$NIVUUS" install --system --yes --minimal >/dev/null 2>&1
    printf 'alias gs="git status"\n' >> "$HOME/.zshrc"
    cp "$HOME/.zshrc" "$TMP/edited"
    run "$NIVUUS" uninstall --yes
    cmp "$TMP/edited" "$HOME/.zshrc"
    [[ "$output" == *"$HOME/.zshrc"* ]]
}

@test "other accounts and /etc/skel are reported with their lines, never written" {
    before="$(fs_fingerprint "$R/home"; fs_hash "$R/etc/skel/.zshrc")"
    run "$NIVUUS" install --system --yes --minimal
    [ "$status" -eq 0 ]
    [ "$(fs_fingerprint "$R/home"; fs_hash "$R/etc/skel/.zshrc")" = "$before" ]
    [[ "$output" == *"alice: $R/home/alice/.zshrc still loads the per-user install in $R/home/alice/.nivuus-shell (lines 1-4)"* ]]
    [[ "$output" == *"$R/etc/skel/.zshrc still loads the per-user install in /etc/nivuus-shell (lines 1-3)"* ]]
    [[ "$output" != *"bob"* ]]
}

@test "a second install is a no-op for root's ~/.zshrc" {
    "$NIVUUS" install --system --yes --minimal >/dev/null 2>&1
    cp "$HOME/.zshrc" "$TMP/after-first"
    run "$NIVUUS" install --system --yes --minimal
    [ "$status" -eq 0 ]
    cmp "$TMP/after-first" "$HOME/.zshrc"
    [[ "$output" != *"loaded the per-user install"* ]]
}

@test "--dry-run removes nothing and says what it would do" {
    run "$NIVUUS" install --system --yes --minimal --dry-run
    [ "$status" -eq 0 ]
    cmp "$TMP/root-orig" "$HOME/.zshrc"
    [[ "$output" == *"would remove the per-user Nivuus hook"* ]]
}

@test "a ~/.zshrc that is a symlink is reported, not written through" {
    mv "$HOME/.zshrc" "$TMP/dotfiles-zshrc"
    ln -s "$TMP/dotfiles-zshrc" "$HOME/.zshrc"
    run "$NIVUUS" install --system --yes --minimal
    [ "$status" -eq 0 ]
    cmp "$TMP/root-orig" "$TMP/dotfiles-zshrc"
    [[ "$output" == *"not a regular file owned by"* ]]
}

@test "a user install keeps a single hook: the legacy lines become the block" {
    run "$NIVUUS" install --user --yes --minimal --prefix "$HOME/.nivuus-shell"
    [ "$status" -eq 0 ]
    run grep -c 'NIVUUS_SHELL_DIR/.zshrc' "$HOME/.zshrc"
    [ "$output" = "1" ]
    grep -qF '>>> nivuus shell >>>' "$HOME/.zshrc"
}

@test "the installed .version is the release the tree was cloned at" {
    # A clone of this tree at a lightweight tag, as `git clone --branch
    # v3.3.3` gives (gh release create makes lightweight tags).
    SRC="$TMP/clone"
    mkdir -p "$SRC"
    for entry in bin config lib themes .zshrc .vimrc.nord package.json; do
        cp -R "$NIVUUS_SHELL_DIR/$entry" "$SRC/"
    done
    export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
    export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
    git -C "$SRC" init -q -b main
    git -C "$SRC" add -A
    git -C "$SRC" commit -q -m "chore: release"
    git -C "$SRC" tag v3.3.3
    run "$SRC/bin/nivuus" install --system --yes --minimal
    [ "$status" -eq 0 ]
    [ "$(cat "$NIVUUS_SYSTEM_PREFIX/.version")" = "3.3.3" ]
}
