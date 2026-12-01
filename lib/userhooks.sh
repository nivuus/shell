# shellcheck shell=bash
# lib/userhooks.sh
# Hooks that a previous PER-USER install left in a ~/.zshrc.
#
# zsh reads the global zshrc (/etc/zsh/zshrc, /etc/zshrc) first and then
# ~/.zshrc. Once Nivuus is installed system-wide, a per-user hook in
# ~/.zshrc re-points NIVUUS_SHELL_DIR at the old per-user tree and sources
# it over the new install: the account keeps running the old version, with
# whatever it carried (3.0.0 still had `alias ip='myip && localip'`, which
# shadows /usr/sbin/ip and ignores its arguments). Two shapes exist:
#
#   - unmarked lines, written by v3.0.0 and earlier
#     (git show v3.0.0:install.sh, lines 237-261):
#         # Nivuus Shell Configuration
#         export NIVUUS_SHELL_DIR="<dir>"
#         source "$NIVUUS_SHELL_DIR/.zshrc"
#   - the delimited block of lib/zshrc.sh (nivuus install --user).
#
# lib/zshrc.sh recognises the unmarked shape (nivuus_zshrc_legacy_present):
# the user-mode merge replaces it with the block. This file handles system
# mode, where no per-user hook should remain at all.

# Does $1 load a per-user install, in either shape?
nivuus_zshrc_has_user_hook() {
    local file="$1"
    [ -f "$file" ] || return 1
    nivuus_zshrc_legacy_present "$file" && return 0
    # "corrupt" (an opening marker without its end) is not a hook we can
    # strip safely: nivuus_zshrc_strip would drop everything after it.
    [ "$(nivuus_zshrc_state "$file")" = present ]
}

# $1 without any Nivuus hook, delimited block and legacy lines alike.
nivuus_zshrc_strip_user_hook() {
    [ -f "$1" ] || return 0
    nivuus_zshrc_strip "$1" | _nivuus_legacy_filter
}

# The directory the hook in $1 points at, for the messages ("?" if unknown).
nivuus_zshrc_user_hook_dir() {
    local dir
    dir="$(tr -d '\r' < "$1" | sed -n 's/^export NIVUUS_SHELL_DIR="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' | tail -n 1)"
    printf '%s\n' "${dir:-?}"
}

# Line numbers of the hook in $1, for the report: "3-5", "1-3, 12".
_nivuus_zshrc_hook_lines() {
    local file="$1"
    tr -d '\r' < "$file" | awk -v h="$NIVUUS_LEGACY_HEADER" -v s="$NIVUUS_LEGACY_SOURCE" \
        -v b="$NIVUUS_BLOCK_BEGIN" -v e="$NIVUUS_BLOCK_END" '
        $0 == b { inb = 1 }
        inb || $0 == h || $0 == s || /^export NIVUUS_SHELL_DIR=/ { n[++c] = NR }
        $0 == e { inb = 0 }
        END {
            out = ""
            for (i = 1; i <= c; i++) {
                start = n[i]
                while (i < c && n[i + 1] == n[i] + 1) i++
                out = out (out == "" ? "" : ", ") (start == n[i] ? start : start "-" n[i])
            }
            print out
        }
    '
}

# System mode: the installing account's own ~/.zshrc. Its per-user hook is
# removed through lib/manifest.sh, which keeps the previous content as a
# backup and lets `nivuus uninstall` put it back. Only a regular file owned
# by this account is rewritten: sudo can keep the caller's HOME, and root
# must never write into someone else's home (nor through a symlink planted
# there). Anything else is left to nivuus_step_report_user_hooks.
NIVUUS_MIGRATED_ZSHRC=''
nivuus_step_retire_own_user_hook() {
    local own="$HOME/.zshrc" dir backup
    nivuus_zshrc_has_user_hook "$own" || return 0
    dir="$(nivuus_zshrc_user_hook_dir "$own")"
    if [ -L "$own" ] || [ ! -O "$own" ]; then
        log_warn "$own loads the per-user install in $dir (lines $(_nivuus_zshrc_hook_lines "$own")), which overrides the system-wide install, but it is not a regular file owned by $(id -un): left as is. Remove those lines by hand."
        NIVUUS_MIGRATED_ZSHRC="$own"
        return 0
    fi

    nivuus_zshrc_strip_user_hook "$own" | nivuus_write_file "$own" personal || return 1
    NIVUUS_MIGRATED_ZSHRC="$own"
    if [ -n "${NIVUUS_DRY_RUN:-}" ]; then
        log_dry "would remove the per-user Nivuus hook ($dir) from $own"
        return 0
    fi
    backup="$(_nivuus_prior_modify_ref "$own")"
    log_warn "$own loaded the per-user install in $dir after the system-wide one, overriding it: that hook is removed."
    log_warn "Previous content kept in $NIVUUS_BACKUP_DIR/$backup; \`nivuus uninstall\` puts it back."
    if [ "$dir" != "?" ] && [ "$dir" != "$1" ] && [ -d "$dir" ]; then
        log_warn "$dir is no longer used; delete it with: rm -rf '$dir'"
    fi
    return 0
}

# System mode: every other human account (and /etc/skel, copied into new
# accounts) whose ~/.zshrc still loads a per-user install. Read only: each
# owner removes the lines named here.
nivuus_step_report_user_hooks() {
    local user home file dir
    while IFS=: read -r user home; do
        file="$home/.zshrc"
        [ "$file" != "$NIVUUS_MIGRATED_ZSHRC" ] || continue
        [ -r "$file" ] || continue
        nivuus_zshrc_has_user_hook "$file" || continue
        dir="$(nivuus_zshrc_user_hook_dir "$file")"
        if [ -z "$user" ]; then
            log_warn "$file still loads the per-user install in $dir (lines $(_nivuus_zshrc_hook_lines "$file")): every new account would override the system-wide install. Remove those lines."
        else
            log_warn "$user: $file still loads the per-user install in $dir (lines $(_nivuus_zshrc_hook_lines "$file")), which overrides the system-wide install in their shells. Remove those lines as $user."
        fi
    done < <(_nivuus_human_homes)
    return 0
}

# user:home of each human account (nivuus_human_users), then :/etc/skel
# (no user: it is copied into the accounts created from now on).
_nivuus_human_homes() {
    local user
    while IFS= read -r user; do
        [ -n "$user" ] || continue
        _nivuus_passwd_entries | awk -F: -v u="$user" '$1 == u { print $1 ":" $6; exit }'
    done < <(nivuus_human_users)
    printf ':%s\n' "$NIVUUS_ETC_DIR/skel"
}
