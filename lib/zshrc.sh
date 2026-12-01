# shellcheck shell=bash
# lib/zshrc.sh
# Lecture, fusion et retrait du bloc Nivuus dans un .zshrc.
# Toutes les fonctions sont pures : elles écrivent sur stdout.

NIVUUS_BLOCK_BEGIN='# >>> nivuus shell >>>'
NIVUUS_BLOCK_END='# <<< nivuus shell <<<'

nivuus_zshrc_state() {
    local file="$1" has_begin=0 has_end=0
    [ -f "$file" ] || { printf 'missing\n'; return 0; }
    grep -qF "$NIVUUS_BLOCK_BEGIN" "$file" && has_begin=1
    grep -qF "$NIVUUS_BLOCK_END" "$file" && has_end=1
    if [ "$has_begin" -eq 1 ] && [ "$has_end" -eq 1 ]; then
        printf 'present\n'
    elif [ "$has_begin" -eq 0 ] && [ "$has_end" -eq 0 ]; then
        printf 'absent\n'
    else
        printf 'corrupt\n'
    fi
}

nivuus_zshrc_block() {
    local install_dir="$1"
    cat <<EOF
$NIVUUS_BLOCK_BEGIN
# Généré par Nivuus. Ne pas éditer : ce bloc est réécrit à chaque mise à jour.
# Pour tes personnalisations, crée ~/.zsh_local (il n'existe pas par défaut)
export NIVUUS_SHELL_DIR="$install_dir"
source "\$NIVUUS_SHELL_DIR/.zshrc"
$NIVUUS_BLOCK_END
EOF
}

nivuus_zshrc_strip() {
    local file="$1"
    [ -f "$file" ] || return 0
    # Un éditeur côté Windows (WSL) peut ré-enregistrer tout le fichier en
    # CRLF, marqueurs Nivuus compris. awk ne coupe les enregistrements que
    # sur \n : un \r de fin traînerait alors dans $0 et l'égalité stricte
    # avec les marqueurs (générés en LF) ne matcherait plus jamais -- le
    # bloc ne serait alors plus jamais retiré, dupliqué à chaque réinstall.
    # On compare donc une version de la ligne débarrassée de son \r final,
    # sans toucher au \r effectivement imprimé pour les lignes hors bloc.
    awk -v b="$NIVUUS_BLOCK_BEGIN" -v e="$NIVUUS_BLOCK_END" '
        { line = $0; sub(/\r$/, "", line) }
        line == b { skip = 1; next }
        line == e { skip = 0; next }
        !skip   { print }
    ' "$file"
}

# Unmarked hook of a v3.0.0-or-earlier install (see lib/userhooks.sh for why
# it matters). Recognition is deliberately narrow: only the exact source line,
# the export line right above it and the header right above that. A
# hand-written ~/.zshrc that sets NIVUUS_SHELL_DIR for another reason is left
# alone.
NIVUUS_LEGACY_HEADER='# Nivuus Shell Configuration'
# shellcheck disable=SC2016  # the literal text v3.0.0 wrote, not an expansion
NIVUUS_LEGACY_SOURCE='source "$NIVUUS_SHELL_DIR/.zshrc"'

# Filters stdin and drops the unmarked legacy hook lines. Lines are compared
# without a trailing \r (a .zshrc saved from Windows under WSL), and every
# other line is printed byte for byte.
_nivuus_legacy_filter() {
    awk -v h="$NIVUUS_LEGACY_HEADER" -v s="$NIVUUS_LEGACY_SOURCE" '
        { raw[NR] = $0; line[NR] = $0; sub(/\r$/, "", line[NR]) }
        END {
            for (i = 1; i <= NR; i++) {
                if (line[i] != s) continue
                drop[i] = 1
                j = i - 1
                if (j >= 1 && line[j] ~ /^export NIVUUS_SHELL_DIR=/) { drop[j] = 1; j-- }
                if (j >= 1 && line[j] == h) drop[j] = 1
            }
            for (i = 1; i <= NR; i++) if (!(i in drop)) print raw[i]
        }
    '
}

# Does $1 carry the unmarked legacy hook, outside any delimited block?
nivuus_zshrc_legacy_present() {
    local file="$1"
    [ -f "$file" ] || return 1
    nivuus_zshrc_strip "$file" | tr -d '\r' | grep -qxF "$NIVUUS_LEGACY_SOURCE"
}

# $1 without its unmarked legacy hook, on stdout.
nivuus_zshrc_strip_legacy() {
    [ -f "$1" ] || return 0
    _nivuus_legacy_filter < "$1"
}

# $3 (optional): where the block goes in a file that does not have one yet.
#   top    (default): at the head -- what follows wins, so the user's own
#                     config always overrides Nivuus (user mode, ~/.zshrc).
#   bottom          : at the tail -- after the distro defaults (system mode,
#                     /etc/zsh/zshrc), which Nivuus must override; every
#                     user's ~/.zshrc comes after it anyway.
nivuus_zshrc_merge() {
    local file="$1" install_dir="$2" position="${3:-top}" state
    state="$(nivuus_zshrc_state "$file")"
    case "$state" in
        corrupt)
            log_error "Marqueurs Nivuus incohérents dans $file (bloc ouvert sans fermeture)."
            log_error "Répare-le à la main ou restaure une sauvegarde ; Nivuus n'y touchera pas."
            return 1
            ;;
        missing)
            nivuus_zshrc_block "$install_dir"
            ;;
        present|absent)
            # Replace the block, keep the rest as is -- at the requested
            # position, so a reinstall never moves the block. An unmarked
            # v3.0.0 hook goes too: left in place, it would source Nivuus a
            # second time. log_warn writes to stderr: stdout IS the new file.
            if nivuus_zshrc_legacy_present "$file"; then
                log_warn "$file had the unmarked hook of Nivuus 3.0.0 or earlier: replaced by the delimited block."
            fi
            # nivuus_zshrc_strip ends every line with a newline, the last
            # one included, so the block never sticks to the user's text.
            if [ "$position" = "bottom" ]; then
                nivuus_zshrc_strip "$file" | _nivuus_legacy_filter
                nivuus_zshrc_block "$install_dir"
            else
                nivuus_zshrc_block "$install_dir"
                nivuus_zshrc_strip "$file" | _nivuus_legacy_filter
            fi
            ;;
    esac
}

nivuus_zshrc_detect_framework() {
    local file="$1"
    [ -f "$file" ] || return 0
    grep -qF 'oh-my-zsh' "$file" && printf 'oh-my-zsh\n'
    grep -qF 'prezto' "$file" && printf 'prezto\n'
    grep -qF 'zinit' "$file" && printf 'zinit\n'
    grep -qF 'starship init' "$file" && printf 'starship\n'
    grep -qF 'powerlevel10k' "$file" && printf 'powerlevel10k\n'
    return 0
}
