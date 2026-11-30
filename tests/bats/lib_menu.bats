#!/usr/bin/env bats

load test_helper

setup() {
  TEST_TMP="$(mktemp -d)"
  export TEST_TMP
  export DEVENV_CACHE_DIR="$TEST_TMP/cache"
  mkdir -p "$DEVENV_CACHE_DIR"
  : "${DEVENV_ROOT:=$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)}"
  # shellcheck disable=SC1091
  . "$DEVENV_ROOT/lib/log.sh"
  # shellcheck disable=SC1091
  . "$DEVENV_ROOT/lib/markers.sh"
  # shellcheck disable=SC1091
  . "$DEVENV_ROOT/lib/menu.sh"
  STUBS="$TEST_TMP/stubs"; mkdir -p "$STUBS"
  export PATH="$STUBS:$PATH"
  # default: a gum stub exists (present)
  printf '#!/usr/bin/env bash\nexit 0\n' > "$STUBS/gum"; chmod +x "$STUBS/gum"
  # a mise.config.toml fixture
  MISE_CFG="$TEST_TMP/mise.config.toml"
  cat > "$MISE_CFG" <<'EOF'
# comment
[tools]
node    = "lts"
python  = "3.13"
go      = "1.24"
rust    = "stable"

[settings]
experimental = true
EOF
}

teardown() { [ -n "${TEST_TMP:-}" ] && rm -rf "$TEST_TMP"; }

@test "devenv_menu_langs_available lists [tools] keys" {
  run devenv_menu_langs_available "$MISE_CFG"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "node" ]
  [ "${lines[1]}" = "python" ]
  [ "${lines[2]}" = "go" ]
  [ "${lines[3]}" = "rust" ]
  [ "${#lines[@]}" -eq 4 ]
}

@test "should_show is false under DEVENV_NON_INTERACTIVE even with --reconfigure" {
  DEVENV_NON_INTERACTIVE=1 run devenv_menu_should_show 1
  [ "$status" -ne 0 ]
}

@test "should_show is false when gum is absent" {
  rm -f "$STUBS/gum"
  # Constrain PATH to the (now gum-less) stubs dir so the system gum can't be found.
  PATH="$STUBS" run devenv_menu_should_show 1
  [ "$status" -ne 0 ]
}

@test "should_show is true with reconfigure=1 and gum present" {
  run devenv_menu_should_show 1
  [ "$status" -eq 0 ]
}

@test "should_show is false on a non-first run (markers present, no reconfigure)" {
  touch "$DEVENV_CACHE_DIR/00-base.done"
  run devenv_menu_should_show 0
  [ "$status" -ne 0 ]
}

# Install a gum stub whose `choose` returns $modules for the module prompt and
# $langs for the language prompt (keyed on the --header text).
_gum_stub() {
  local mods="$1" langs="$2" rc="${3:-0}"
  cat > "$STUBS/gum" <<EOF
#!/usr/bin/env bash
hdr=""
while [ "\$#" -gt 0 ]; do case "\$1" in --header) hdr="\$2"; shift 2;; *) shift;; esac; done
[ "$rc" != 0 ] && exit $rc
case "\$hdr" in
  *module*) printf '%s\n' $mods ;;
  *lang*)   printf '%s\n' $langs ;;
esac
exit 0
EOF
  chmod +x "$STUBS/gum"
}

@test "menu_run computes skip set and DEVENV_LANGS from selection" {
  _gum_stub "'50-ide' '70-repos'" "'node' 'go'"
  unset DEVENV_LANGS DEVENV_LANGS_SET DEVENV_GUI_ENABLED DEVENV_CLOUD_WRANGLER DEVENV_CLOUD_CLOUDFLARED DEVENV_PLATFORM_KUBECTL DEVENV_MENU_SKIP
  devenv_menu_run "$MISE_CFG"
  [[ ",$DEVENV_MENU_SKIP," != *",60-ai,"* ]]
  [[ ",$DEVENV_MENU_SKIP," == *",80-gui,"* ]]
  [[ "$_DEVENV_MENU_MODULES" != *"60-ai"* ]]
  [[ ",$DEVENV_MENU_SKIP," != *",50-ide,"* ]]
  [ "$DEVENV_LANGS" = "node,go" ]
  [ "$DEVENV_LANGS_SET" = "1" ]
  [ -z "${DEVENV_GUI_ENABLED:-}" ]
}

@test "menu never offers mandatory AI CLIs" {
  [[ "$_DEVENV_MENU_MODULES" != *"60-claude"* ]]
  [[ "$_DEVENV_MENU_MODULES" != *"65-ai-cli"* ]]
  [[ "$_DEVENV_MENU_MODULES" != *"60-ai"* ]]
}

@test "menu_run enables only selected cloud CLI tools" {
  _gum_stub "'35-cli-tools' '50-ide'" "'node'"
  # Replace the stub so its third invocation responds to the Cloudflare prompt.
  cat > "$STUBS/gum" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  *'Select optional modules'*) printf '%s\n' 35-cli-tools 50-ide ;;
  *'Select languages'*) printf '%s\n' node ;;
  *'Select CLI tools'*) printf '%s\n' wrangler ;;
esac
EOF
  chmod +x "$STUBS/gum"
  unset DEVENV_CLOUD_WRANGLER DEVENV_CLOUD_CLOUDFLARED DEVENV_CLOUD_AWS
  devenv_menu_run "$MISE_CFG"
  [ "$DEVENV_CLOUD_WRANGLER" = "1" ]
  [ "${DEVENV_CLOUD_CLOUDFLARED:-}" = "0" ]
  [ "${DEVENV_CLOUD_AWS:-}" = "0" ]
}

@test "menu_run enables only selected platform CLI tools" {
  cat > "$STUBS/gum" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  *'Select optional modules'*) printf '%s\n' 35-cli-tools 50-ide ;;
  *'Select languages'*) printf '%s\n' node ;;
  *'Select CLI tools'*) printf '%s\n' kubectl ;;
esac
EOF
  chmod +x "$STUBS/gum"
  unset DEVENV_PLATFORM_KUBECTL DEVENV_PLATFORM_HELM DEVENV_PLATFORM_OPENTOFU
  devenv_menu_run "$MISE_CFG"
  [ "$DEVENV_PLATFORM_KUBECTL" = "1" ]
  [ "${DEVENV_PLATFORM_HELM:-}" = "0" ]
  [ "${DEVENV_PLATFORM_OPENTOFU:-}" = "0" ]
}

@test "menu_run marks langs set even when none chosen" {
  _gum_stub "'50-ide'" ""   # zero languages chosen
  unset DEVENV_LANGS DEVENV_LANGS_SET DEVENV_GUI_ENABLED DEVENV_MENU_SKIP
  devenv_menu_run "$MISE_CFG"
  [ "$DEVENV_LANGS_SET" = "1" ]
  [ -z "$DEVENV_LANGS" ]
}

@test "menu_run enables gui when 80-gui chosen" {
  _gum_stub "'50-ide' '80-gui'" "'node'"
  unset DEVENV_LANGS DEVENV_GUI_ENABLED DEVENV_MENU_SKIP
  devenv_menu_run "$MISE_CFG"
  [ "$DEVENV_GUI_ENABLED" = "1" ]
  [[ ",$DEVENV_MENU_SKIP," != *",80-gui,"* ]]
}

@test "menu_run returns nonzero and leaves vars unset when gum fails" {
  _gum_stub "'50-ide'" "'node'" 1
  unset DEVENV_LANGS DEVENV_GUI_ENABLED DEVENV_MENU_SKIP
  run devenv_menu_run "$MISE_CFG"
  [ "$status" -ne 0 ]
  [ -z "${DEVENV_LANGS:-}" ]
}

@test "menu clears inherited flags for empty CLI selection and cancellation" {
  local cancelled
  for cancelled in 0 1; do
    cat > "$STUBS/gum" <<EOF2
#!/usr/bin/env bash
case "\$*" in
  *'Select optional modules'*) echo 35-cli-tools ;;
  *'Select languages'*) echo node ;;
  *'Select CLI tools'*) exit $cancelled ;;
esac
EOF2
    chmod +x "$STUBS/gum"
    export DEVENV_CLOUD_WRANGLER=1 DEVENV_PLATFORM_KUBECTL=1
    devenv_menu_run "$MISE_CFG"
    [ "$DEVENV_CLOUD_WRANGLER" = 0 ]
    [ "$DEVENV_PLATFORM_KUBECTL" = 0 ]
  done
}

@test "menu combines cloud and platform tools in one submenu" {
  cat > "$STUBS/gum" <<'EOF2'
#!/usr/bin/env bash
case "$*" in
  *'Select optional modules'*) echo 35-cli-tools ;;
  *'Select languages'*) echo node ;;
  *'Select CLI tools'*) printf '%s\n' wrangler helm; echo called >> "$TEST_TMP/submenus" ;;
esac
EOF2
  chmod +x "$STUBS/gum"
  devenv_menu_run "$MISE_CFG"
  [ "$DEVENV_CLOUD_WRANGLER" = 1 ]
  [ "$DEVENV_PLATFORM_HELM" = 1 ]
  [ "$DEVENV_PLATFORM_KUBECTL" = 0 ]
  [ "$(wc -l < "$TEST_TMP/submenus" | tr -d ' ')" = 1 ]
}
