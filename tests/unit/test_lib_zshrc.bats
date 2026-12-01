#!/usr/bin/env bats

setup() {
    LIB="${BATS_TEST_DIRNAME}/../../lib"
    source "$LIB/log.sh"
    source "$LIB/zshrc.sh"
    TMP="$(mktemp -d)"
    DIR="/home/u/.nivuus-shell"
}

teardown() { rm -rf "$TMP"; }

@test "state is missing when the file does not exist" {
    run nivuus_zshrc_state "$TMP/nope"
    [ "$output" = "missing" ]
}

@test "state is absent for a zshrc without the block" {
    printf 'export FOO=1\n' > "$TMP/.zshrc"
    run nivuus_zshrc_state "$TMP/.zshrc"
    [ "$output" = "absent" ]
}

@test "state is present when both markers exist" {
    nivuus_zshrc_block "$DIR" > "$TMP/.zshrc"
    run nivuus_zshrc_state "$TMP/.zshrc"
    [ "$output" = "present" ]
}

@test "state is corrupt when the closing marker is missing" {
    printf '# >>> nivuus shell >>>\nsource x\n' > "$TMP/.zshrc"
    run nivuus_zshrc_state "$TMP/.zshrc"
    [ "$output" = "corrupt" ]
}

@test "block references the install dir and .zsh_local" {
    run nivuus_zshrc_block "$DIR"
    [[ "$output" == *"$DIR"* ]]
    [[ "$output" == *".zsh_local"* ]]
}

@test "merge into a missing file yields the block alone" {
    run nivuus_zshrc_merge "$TMP/nope" "$DIR"
    [ "$status" -eq 0 ]
    [[ "$output" == *">>> nivuus shell >>>"* ]]
}

@test "merge inserts the block at the top, preserving user content" {
    printf 'export FOO=1\nalias ll=ls\n' > "$TMP/.zshrc"
    nivuus_zshrc_merge "$TMP/.zshrc" "$DIR" > "$TMP/out"
    run head -1 "$TMP/out"
    [ "$output" = "# >>> nivuus shell >>>" ]
    run grep -c "export FOO=1" "$TMP/out"
    [ "$output" = "1" ]
    run grep -c "alias ll=ls" "$TMP/out"
    [ "$output" = "1" ]
}

@test "merge is idempotent: twice yields exactly one block" {
    printf 'export FOO=1\n' > "$TMP/.zshrc"
    nivuus_zshrc_merge "$TMP/.zshrc" "$DIR" > "$TMP/once"
    cp "$TMP/once" "$TMP/.zshrc"
    nivuus_zshrc_merge "$TMP/.zshrc" "$DIR" > "$TMP/twice"
    run grep -c ">>> nivuus shell >>>" "$TMP/twice"
    [ "$output" = "1" ]
    run diff "$TMP/once" "$TMP/twice"
    [ "$status" -eq 0 ]
}

@test "merge replaces only the block content, leaving the rest intact" {
    { printf '# >>> nivuus shell >>>\nOLD CONTENT\n# <<< nivuus shell <<<\n'; \
      printf 'export KEEP=1\n'; } > "$TMP/.zshrc"
    nivuus_zshrc_merge "$TMP/.zshrc" "$DIR" > "$TMP/out"
    run grep -c "OLD CONTENT" "$TMP/out"
    [ "$status" -ne 0 ]
    run grep -c "export KEEP=1" "$TMP/out"
    [ "$output" = "1" ]
}

@test "merge refuses a corrupt file" {
    printf '# >>> nivuus shell >>>\nbroken\n' > "$TMP/.zshrc"
    run nivuus_zshrc_merge "$TMP/.zshrc" "$DIR"
    [ "$status" -eq 1 ]
}

@test "merge handles a file with no trailing newline" {
    printf 'export FOO=1' > "$TMP/.zshrc"
    nivuus_zshrc_merge "$TMP/.zshrc" "$DIR" > "$TMP/out"
    run grep -c "export FOO=1" "$TMP/out"
    [ "$output" = "1" ]
}

@test "strip removes the block and restores the original content" {
    printf 'export FOO=1\n' > "$TMP/orig"
    nivuus_zshrc_merge "$TMP/orig" "$DIR" > "$TMP/.zshrc"
    nivuus_zshrc_strip "$TMP/.zshrc" > "$TMP/back"
    run diff "$TMP/orig" "$TMP/back"
    [ "$status" -eq 0 ]
}

@test "strip on a file without the block is a no-op" {
    printf 'export FOO=1\n' > "$TMP/.zshrc"
    nivuus_zshrc_strip "$TMP/.zshrc" > "$TMP/out"
    run diff "$TMP/.zshrc" "$TMP/out"
    [ "$status" -eq 0 ]
}

@test "merge is idempotent even when the whole file was re-saved as CRLF" {
    # A Windows-side editor on WSL can re-save the entire file with CRLF
    # line endings, block markers included. grep -qF (state) still matches
    # a substring so it correctly reports "present", but strip used to
    # compare $0 to the marker with strict equality: the trailing \r never
    # matched, the block was never stripped, and it doubled on every
    # subsequent install.
    nivuus_zshrc_block "$DIR" > "$TMP/.zshrc"
    printf 'export MINE=42\n' >> "$TMP/.zshrc"
    sed -i 's/$/\r/' "$TMP/.zshrc"

    run nivuus_zshrc_state "$TMP/.zshrc"
    [ "$output" = "present" ]

    nivuus_zshrc_merge "$TMP/.zshrc" "$DIR" > "$TMP/twice"
    run grep -c ">>> nivuus shell >>>" "$TMP/twice"
    [ "$output" = "1" ]

    cp "$TMP/twice" "$TMP/.zshrc"
    nivuus_zshrc_merge "$TMP/.zshrc" "$DIR" > "$TMP/thrice"
    run grep -c ">>> nivuus shell >>>" "$TMP/thrice"
    [ "$output" = "1" ]
}

@test "strip on a CRLF file removes the block despite the trailing \\r" {
    nivuus_zshrc_block "$DIR" > "$TMP/.zshrc"
    printf 'export KEEP=1\n' >> "$TMP/.zshrc"
    sed -i 's/$/\r/' "$TMP/.zshrc"

    run nivuus_zshrc_strip "$TMP/.zshrc"
    [[ "$output" != *"nivuus shell"* ]]
    [[ "$output" == *"export KEEP=1"* ]]
}

@test "state on an empty file is absent, not corrupt" {
    : > "$TMP/.zshrc"
    run nivuus_zshrc_state "$TMP/.zshrc"
    [ "$output" = "absent" ]
}

@test "merge on an empty file yields the block alone" {
    : > "$TMP/.zshrc"
    run nivuus_zshrc_merge "$TMP/.zshrc" "$DIR"
    [ "$status" -eq 0 ]
    [[ "$output" == *">>> nivuus shell >>>"* ]]
}

@test "strip on an empty file is a no-op" {
    : > "$TMP/.zshrc"
    run nivuus_zshrc_strip "$TMP/.zshrc"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "detect_framework finds oh-my-zsh" {
    printf 'source $ZSH/oh-my-zsh.sh\n' > "$TMP/.zshrc"
    run nivuus_zshrc_detect_framework "$TMP/.zshrc"
    [[ "$output" == *"oh-my-zsh"* ]]
}

@test "detect_framework finds starship" {
    printf 'eval "$(starship init zsh)"\n' > "$TMP/.zshrc"
    run nivuus_zshrc_detect_framework "$TMP/.zshrc"
    [[ "$output" == *"starship"* ]]
}

@test "detect_framework outputs nothing for a plain zshrc" {
    printf 'export FOO=1\n' > "$TMP/.zshrc"
    run nivuus_zshrc_detect_framework "$TMP/.zshrc"
    [ "$output" = "" ]
}

@test "merge with position bottom appends the block after existing content" {
    printf 'bindkey -e\n' > "$TMP/zshrc"
    run nivuus_zshrc_merge "$TMP/zshrc" /opt/nivuus bottom
    [ "$status" -eq 0 ]
    [[ "${lines[0]}" == "bindkey -e" ]]
    [[ "${lines[1]}" == "$NIVUUS_BLOCK_BEGIN" ]]
    [[ "${lines[${#lines[@]}-1]}" == "$NIVUUS_BLOCK_END" ]]
}

@test "merge with position bottom adds the missing final newline before the block" {
    printf 'no newline' > "$TMP/zshrc"
    run nivuus_zshrc_merge "$TMP/zshrc" /opt/nivuus bottom
    [[ "${lines[0]}" == "no newline" ]]
    [[ "${lines[1]}" == "$NIVUUS_BLOCK_BEGIN" ]]
}

@test "merge default position is still top" {
    printf 'bindkey -e\n' > "$TMP/zshrc"
    run nivuus_zshrc_merge "$TMP/zshrc" /opt/nivuus
    [[ "${lines[0]}" == "$NIVUUS_BLOCK_BEGIN" ]]
    [[ "${lines[${#lines[@]}-1]}" == "bindkey -e" ]]
}

@test "merge with position bottom keeps the block at the bottom on reinstall" {
    { printf 'bindkey -e\n'; nivuus_zshrc_block /old; } > "$TMP/zshrc"
    run nivuus_zshrc_merge "$TMP/zshrc" /new bottom
    [ "$status" -eq 0 ]
    [[ "${lines[0]}" == "bindkey -e" ]]
    [[ "${lines[${#lines[@]}-1]}" == "$NIVUUS_BLOCK_END" ]]
    [[ "$output" == *"/new"* ]]
    [[ "$output" != *"/old"* ]]
}

# --- The unmarked hook of v3.0.0 and earlier -------------------------------
# Real shapes: /root/.zshrc and /home/<user>/.zshrc as v3.0.0 left them on a
# server (absolute path), and the $HOME form.

legacy_zshrc() {
    printf '# Nivuus Shell Configuration\nexport NIVUUS_SHELL_DIR="%s"\nsource "$NIVUUS_SHELL_DIR/.zshrc"\n\n' "$1"
    printf '# bun completions\n[ -s "$HOME/.bun/_bun" ] && source "$HOME/.bun/_bun"\n'
    printf '# café ☕ 日本語 — مرحبا\nexport PATH="$HOME/.local/bin:$PATH"\n'
}

@test "legacy hook is recognised in its absolute and \$HOME forms" {
    legacy_zshrc "/root/.nivuus-shell" > "$TMP/a"
    legacy_zshrc '$HOME/.nivuus-shell' > "$TMP/b"
    nivuus_zshrc_legacy_present "$TMP/a"
    nivuus_zshrc_legacy_present "$TMP/b"
}

@test "a hand-written NIVUUS_SHELL_DIR without the legacy source line is not a hook" {
    printf 'export NIVUUS_SHELL_DIR="/opt/mine"\nsource "/opt/mine/init.zsh"\n' > "$TMP/.zshrc"
    run nivuus_zshrc_legacy_present "$TMP/.zshrc"
    [ "$status" -ne 0 ]
    nivuus_zshrc_merge "$TMP/.zshrc" "$DIR" > "$TMP/out" 2>/dev/null
    grep -qxF 'export NIVUUS_SHELL_DIR="/opt/mine"' "$TMP/out"
}

@test "user-mode merge replaces the legacy hook: Nivuus is sourced once, the rest is byte-identical" {
    legacy_zshrc "/home/u/.nivuus-shell" > "$TMP/.zshrc"
    nivuus_zshrc_merge "$TMP/.zshrc" "$DIR" > "$TMP/out" 2> "$TMP/err"
    run grep -c 'NIVUUS_SHELL_DIR/.zshrc' "$TMP/out"
    [ "$output" = "1" ]
    run grep -c "Nivuus Shell Configuration" "$TMP/out"
    [ "$output" = "0" ]
    grep -q "3.0.0 or earlier" "$TMP/err"
    nivuus_zshrc_strip "$TMP/out" > "$TMP/rest"
    tail -n +4 "$TMP/.zshrc" > "$TMP/expected"
    cmp "$TMP/expected" "$TMP/rest"
}

@test "a 3.1+ block installed over a 3.0.0 hook still double-sourced: the merge removes the hook" {
    { nivuus_zshrc_block "$DIR"; legacy_zshrc "$DIR"; } > "$TMP/.zshrc"
    nivuus_zshrc_merge "$TMP/.zshrc" "$DIR" > "$TMP/out" 2>/dev/null
    run grep -c 'NIVUUS_SHELL_DIR/.zshrc' "$TMP/out"
    [ "$output" = "1" ]
}

@test "legacy hook is removed from a CRLF file, other CRLF lines kept as they were" {
    legacy_zshrc "/home/u/.nivuus-shell" | sed 's/$/\r/' > "$TMP/.zshrc"
    nivuus_zshrc_legacy_present "$TMP/.zshrc"
    nivuus_zshrc_strip_legacy "$TMP/.zshrc" > "$TMP/out"
    tail -n +4 "$TMP/.zshrc" > "$TMP/expected"
    cmp "$TMP/expected" "$TMP/out"
}
