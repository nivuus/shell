# shellcheck shell=bash
# Étapes d'installation, chacune idempotente.
# N'écrit jamais en direct : tout passe par lib/manifest.sh.

nivuus_step_copy_tree() {
    local src="$1" dst="$2" rel
    nivuus_mkdir_p "$dst"

    # Répertoires copiés récursivement, en excluant .zwc et .git.
    # `< <(find ...)` plutôt que `find ... | while ...` : un pipe mettrait la
    # boucle dans une sous-shell, où un `return` (ou toute autre erreur)
    # resterait local à cette sous-shell et serait perdu à sa sortie -- une
    # panne d'écriture (disque plein, EPERM) au milieu de la copie serait
    # rapportée comme un succès.
    local d f
    for d in config themes bin plugins lib; do
        [ -d "$src/$d" ] || continue
        while IFS= read -r f; do
            rel="${f#"$src"/}"
            nivuus_install_file "$f" "$dst/$rel" || return 1
        done < <(find "$src/$d" -type f \
            ! -name '*.zwc' \
            ! -path '*/.git/*')
    done

    # Fichiers à la racine.
    for f in .zshrc .vimrc.nord; do
        if [ -f "$src/$f" ]; then
            nivuus_install_file "$src/$f" "$dst/$f" || return 1
        fi
    done
    return 0
}

# $3 (optional): block position, "top" (default) or "bottom" -- see
# nivuus_zshrc_merge.
nivuus_step_write_zshrc() {
    local target="$1" install_dir="$2" position="${3:-top}" merged

    local fw
    fw="$(nivuus_zshrc_detect_framework "$target")"
    if [ -n "$fw" ]; then
        log_warn "Ton .zshrc charge déjà : $(printf '%s' "$fw" | tr '\n' ' ')"
        log_warn "Deux prompts risquent de se marcher dessus. Nivuus n'y touche pas."
    fi

    merged="$(nivuus_zshrc_merge "$target" "$install_dir" "$position")" || return 1
    printf '%s\n' "$merged" | nivuus_write_file "$target"
}

# <install>/.version from the tree's real version (lib/version.sh). When it
# cannot be told, "unknown" is written rather than nothing: a reinstall must
# not leave the previous version in place, and the updater treats "unknown"
# as older than any release.
nivuus_step_write_version() {
    local src="$1" dst="$2" version
    if ! version="$(nivuus_source_version "$src")"; then
        log_warn "Cannot tell which version $src is: no v* tag reachable from HEAD (run 'git fetch --tags') and no release version in package.json. $dst/.version says \"unknown\"."
        version=unknown
    fi
    printf '%s\n' "$version" | nivuus_write_file "$dst/.version"
}

# Reports the missing required deps with the command installing them
# (lib/deps.sh), and runs nothing. Needs lib/detect.sh and lib/deps.sh.
nivuus_step_check_required_deps() {
    local missing cmd
    # shellcheck disable=SC2086  # space-separated list
    missing="$(nivuus_deps_missing $NIVUUS_DEPS_REQUIRED)"
    [ -n "$missing" ] || return 0

    log_error "Missing required dependencies: $missing"
    # shellcheck disable=SC2086
    cmd="$(nivuus_pkg_hint_cmd "$(nivuus_pkg_manager)" $missing)"
    if [ -n "$cmd" ]; then
        log_error "Install them with: $cmd"
    else
        log_error "Install them with your package manager: $missing"
    fi
    return 1
}

# ---------------------------------------------------------------------------
# System packages
# ---------------------------------------------------------------------------

# Run a package manager command ($2, one line produced by lib/deps.sh) with
# the privileges it needs. Never sudo for brew, which refuses to run as root:
# when we ARE root (sudo), drop back to the human user.
#
# Without root, sudo is interactive at most once: sudo caches the credentials
# for the following calls. Once sudo was refused (NIVUUS_SUDO_REFUSED, set by
# bin/nivuus when its single password prompt failed) or without a terminal
# to answer a prompt, only a non-interactive sudo (-n) is attempted, so the
# user is never prompted again and a non-interactive run never hangs.
_nivuus_pkg_run() {
    local mgr="$1" cmd="$2" who sudo_opts=''
    if nivuus_pkg_needs_root "$mgr"; then
        if nivuus_is_root; then
            DEBIAN_FRONTEND=noninteractive eval "$cmd"
        else
            command -v sudo >/dev/null 2>&1 || { log_error "sudo introuvable : lance « $cmd » en root."; return 1; }
            if [ -n "${NIVUUS_SUDO_REFUSED:-}" ] || ! nivuus_is_tty; then
                sudo_opts='-n '
            fi
            eval "sudo ${sudo_opts}env DEBIAN_FRONTEND=noninteractive $cmd"
        fi
    else
        if nivuus_is_root; then
            who="$(nivuus_invoking_user)"
            [ "$who" != "root" ] || { log_warn "brew ne tourne pas en root : « $cmd » ignoré."; return 1; }
            eval "sudo -u '$who' $cmd"
        else
            eval "$cmd"
        fi
    fi
}

# Refresh the package index, once per process.
_nivuus_pkg_refresh() {
    local mgr="$1" cmd
    [ -z "${_NIVUUS_PKG_REFRESHED:-}" ] || return 0
    _NIVUUS_PKG_REFRESHED=1
    cmd="$(nivuus_pkg_refresh_cmd "$mgr")"
    [ -n "$cmd" ] || return 0
    if [ -n "${NIVUUS_DRY_RUN:-}" ]; then
        log_dry "$cmd"
    else
        _nivuus_pkg_run "$mgr" "$cmd" >/dev/null 2>&1 || log_warn "« $cmd » a échoué, on tente l'installation quand même."
    fi
    return 0
}

# Install the missing tools among $2... with the platform's package manager,
# journaling every package installed (PKG: never uninstalled, see
# lib/manifest.sh).
#   $1 = required: all or nothing; failure = return 1 with the command to run.
#   $1 = optional: package by package; an unavailable package stops nothing.
nivuus_step_install_packages() {
    local level="$1"; shift
    local missing mgr pkgs='' tool pkg cmd
    missing="$(nivuus_deps_missing "$@")"
    [ -n "$missing" ] || return 0

    mgr="$(nivuus_pkg_manager)"
    if [ -z "$mgr" ]; then
        if [ "$level" = required ]; then
            log_error "Dépendances requises manquantes : $missing"
            log_error "Aucun gestionnaire de paquets reconnu : installe-les à la main, puis relance."
            return 1
        fi
        log_warn "Outils optionnels absents (aucun gestionnaire de paquets reconnu) : $missing"
        return 0
    fi

    # shellcheck disable=SC2086  # $missing is a space-separated list
    for tool in $missing; do
        pkg="$(nivuus_pkg_name "$mgr" "$tool")"
        if [ -n "$pkg" ]; then
            pkgs="$pkgs $pkg"
        elif [ "$level" = required ]; then
            log_error "$mgr ne fournit pas « $tool » : installe-le à la main, puis relance."
            return 1
        else
            log_info "$tool n'est pas packagé pour $mgr : ignoré."
        fi
    done
    pkgs="${pkgs# }"
    [ -n "$pkgs" ] || return 0

    _nivuus_pkg_refresh "$mgr"

    if [ "$level" = required ]; then
        # shellcheck disable=SC2086
        cmd="$(nivuus_pkg_install_cmd "$mgr" $pkgs)"
        if [ -n "${NIVUUS_DRY_RUN:-}" ]; then
            log_dry "$cmd"
        else
            log_info "Installation des dépendances requises : $pkgs"
            if ! _nivuus_pkg_run "$mgr" "$cmd"; then
                log_error "L'installation des dépendances a échoué. Lance toi-même : sudo $cmd"
                return 1
            fi
        fi
        # shellcheck disable=SC2086
        for pkg in $pkgs; do nivuus_manifest_record PKG "$pkg" '-' "$mgr"; done
        [ -n "${NIVUUS_DRY_RUN:-}" ] || log_ok "Dépendances installées : $pkgs"
        return 0
    fi

    # shellcheck disable=SC2086
    for pkg in $pkgs; do
        cmd="$(nivuus_pkg_install_cmd "$mgr" "$pkg")"
        if [ -n "${NIVUUS_DRY_RUN:-}" ]; then
            log_dry "$cmd"
            nivuus_manifest_record PKG "$pkg" '-' "$mgr"
            continue
        fi
        if _nivuus_pkg_run "$mgr" "$cmd" >/dev/null 2>&1; then
            nivuus_manifest_record PKG "$pkg" '-' "$mgr"
            log_ok "Outil installé : $pkg"
        else
            log_warn "Paquet indisponible ici, ignoré : $pkg"
        fi
    done
    return 0
}

# ---------------------------------------------------------------------------
# Login shell
# ---------------------------------------------------------------------------

: "${NIVUUS_LOGIN_DEFS:=/etc/login.defs}"

# passwd entries, one per line. NIVUUS_PASSWD (tests) > getent > /etc/passwd.
_nivuus_passwd_entries() {
    if [ -n "${NIVUUS_PASSWD:-}" ]; then
        cat "$NIVUUS_PASSWD"
    elif command -v getent >/dev/null 2>&1; then
        getent passwd
    else
        cat "$NIVUUS_ETC_DIR/passwd"
    fi
}

# Current login shell of user $1 (empty when unknown).
nivuus_user_shell() {
    local user="$1"
    if [ -z "${NIVUUS_PASSWD:-}" ] && [ "$(nivuus_detect_os)" = macos ]; then
        dscl . -read "/Users/$user" UserShell 2>/dev/null | awk '{print $2}'
        return 0
    fi
    _nivuus_passwd_entries | awk -F: -v u="$user" '$1 == u { print $7; exit }'
}

# The zsh to hand out as login shell: it must be listed in /etc/shells or
# chsh refuses it (the macOS + Homebrew case). Prefer the zsh on PATH when it
# is listed, else any listed zsh that exists; otherwise, as root, add it to
# /etc/shells (journaled as MODIFY, hence reversible).
nivuus_login_shell_candidate() {
    local zsh_path shells line
    zsh_path="$(command -v zsh)" || return 1
    shells="$NIVUUS_ETC_DIR/shells"
    if grep -qxF "$zsh_path" "$shells" 2>/dev/null; then
        printf '%s\n' "$zsh_path"; return 0
    fi
    while IFS= read -r line; do
        case "$line" in
            /*zsh) [ -x "$line" ] && { printf '%s\n' "$line"; return 0; } ;;
        esac
    done < "$shells" 2>/dev/null
    nivuus_is_root || return 1
    { [ -f "$shells" ] && cat "$shells"; printf '%s\n' "$zsh_path"; } | nivuus_write_file "$shells" || return 1
    printf '%s\n' "$zsh_path"
}

# Make zsh the login shell of $1 and journal the previous one (CHSH).
# Touches nothing when it already is zsh. Never blocking: a failure turns
# into a hint, not into an aborted install.
nivuus_step_chsh() {
    local user="$1" target current
    current="$(nivuus_user_shell "$user")"
    case "$current" in *zsh) return 0 ;; esac
    target="$(nivuus_login_shell_candidate)" || {
        log_warn "zsh n'est pas listé dans $NIVUUS_ETC_DIR/shells : shell de connexion de $user inchangé."
        return 0
    }
    if [ -n "${NIVUUS_DRY_RUN:-}" ]; then
        log_dry "chsh -s $target $user"
        nivuus_manifest_record CHSH "$user" "$target" "${current:--}"
        return 0
    fi
    if nivuus_is_root; then
        chsh -s "$target" "$user" >/dev/null 2>&1
    elif [ "$user" = "$(id -un)" ]; then
        if ! nivuus_is_tty; then
            log_info "Pour faire de zsh ton shell de connexion : chsh -s $target"
            return 0
        fi
        log_info "Mot de passe demandé par chsh pour faire de zsh ton shell de connexion :"
        chsh -s "$target"
    else
        log_warn "Changer le shell de $user demande root : sudo chsh -s $target $user"
        return 0
    fi || {
        log_warn "chsh a échoué pour $user. À la main : chsh -s $target $user"
        return 0
    }
    nivuus_manifest_record CHSH "$user" "$target" "${current:--}"
    log_ok "Shell de connexion de $user : zsh"
}

# The machine's human accounts: UID within [UID_MIN, UID_MAX] from
# /etc/login.defs (1000..60000 by default) plus root, with an existing home
# directory and a real login shell (listed in /etc/shells: rules out nologin,
# false and service accounts).
nivuus_human_users() {
    local min max user home shell
    min="$(awk '$1 == "UID_MIN" { print $2 }' "$NIVUUS_LOGIN_DEFS" 2>/dev/null)"
    max="$(awk '$1 == "UID_MAX" { print $2 }' "$NIVUUS_LOGIN_DEFS" 2>/dev/null)"
    : "${min:=1000}" "${max:=60000}"
    _nivuus_passwd_entries | awk -F: -v min="$min" -v max="$max" \
        '($3 == 0 || ($3 >= min && $3 <= max)) { print $1 ":" $3 ":" $6 ":" $7 }' \
    | while IFS=: read -r user _ home shell; do
        [ -d "$home" ] || continue
        [ -n "$shell" ] || continue
        grep -qxF "$shell" "$NIVUUS_ETC_DIR/shells" 2>/dev/null || continue
        printf '%s\n' "$user"
    done
}

# System mode: zsh for every human account.
nivuus_step_chsh_all_users() {
    local user
    if [ "$(nivuus_detect_os)" = macos ]; then
        log_info "macOS : zsh est déjà le shell par défaut, rien à changer."
        return 0
    fi
    while IFS= read -r user; do
        [ -n "$user" ] || continue
        nivuus_step_chsh "$user"
    done < <(nivuus_human_users)
    return 0
}
