# State of the work

## In progress

### Update v3.3.0 -> v3.3.5 refused (2026-12-14) — branch `fix/update-tree-alias`

Two causes, both blocking every update from an installed v3.3.0:

1. `config/11-files.zsh` defined `tree() {` while the same module aliases
   `tree='tree -C'` in a terminal. zsh expands aliases at parse time, so in the
   updater's shell (and on `source ~/.zshrc`) it parsed as `tree -C() {`.
   Fixed with `function tree {`.
2. The release archive (`git archive HEAD`, shared workflow nivuus/.github)
   ships `tests/`, and four legacy zunit files there do not parse
   (`tests/framework.zsh`, `tests/unit/test_prompt.zsh`,
   `tests/integration/test_ai_workflow.zsh`, `tests/performance/test_startup.zsh`).
   The installed updater compiles every `**/*.zsh` of the archive. Fixed with
   `/tests export-ignore` in `.gitattributes`.

Guard: `tests/unit/test_module_reparse.bats` (fails on main, passes on the branch).
Verified: `_nivuus_stage_release` replayed on the real v3.3.5 archive with the
`tree` alias reproduces the user's error exactly; the INSTALLED v3.3.0 updater
replayed in a real pty (user's own aliases, `tree='eza --tree'`) on the
branch's `git archive` stages it: STAGE-OK. A `fix(...)` commit bumps to 3.3.6.
No local workaround: `unalias tree` alone still hits `tests/framework.zsh`.

PR #26 opened 2026-12-14 (user approved commit + push + PR), commit cddeb3f.
Waiting for: merge of PR #26 (the merge cuts the release)
Then rerun `nivuus-update` on the machine and read `~/.nivuus-shell/.version`.

## Known, not addressed

- Pre-existing failures on main: `test_module_loading.bats` #9 and #17 (300 ms
  budget), `test_terminal_title.bats` #29 (`bc` fed `0,01`: decimal comma from
  a French locale — a locale bug in the test), `test_benchmark.bats` "300ms
  target", `test_system_install.bats` "installs the optional tools" (fd-find).
- The updater compiles the new release inside the user's shell, so a personal
  alias (`.zsh_local`) named like a module function still refuses an update,
  and the user's aliases are baked into the shipped `.zwc`.
