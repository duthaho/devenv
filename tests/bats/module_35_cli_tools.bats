#!/usr/bin/env bats
load test_helper

setup() {
  TEST_TMP="$(mktemp -d)"; export TEST_TMP
  export DEVENV_CACHE_DIR="$TEST_TMP/cache"
  export DEVENV_CLOUD_WRANGLER=0 DEVENV_CLOUD_CLOUDFLARED=0 DEVENV_CLOUD_AWS=0
  export DEVENV_PLATFORM_KUBECTL=0 DEVENV_PLATFORM_HELM=0 DEVENV_PLATFORM_OPENTOFU=0
  export DEVENV_SKIP_PLATFORM_CLI_INSTALL=0 DEVENV_SKIP_NPM_INSTALL=0
  export DEVENV_SKIP_WRANGLER_INSTALL=0 DEVENV_SKIP_CLOUDFLARED_INSTALL=0 DEVENV_SKIP_AWS_CLI_INSTALL=0
  export DEVENV_SKIP_KUBECTL_INSTALL=0 DEVENV_SKIP_HELM_INSTALL=0 DEVENV_SKIP_OPENTOFU_INSTALL=0
}

@test "35-cli-tools: all 64 subsets invoke only selected installers" {
  local stubs="$TEST_TMP/stubs" bash_bin mask i flag expected actual
  bash_bin="$(command -v bash)"
  mkdir -p "$stubs"
  # Existing executable stubs record every version check. Unexpected package
  # operations fail, so the same test also proves idempotency for every subset.
  local commands=(wrangler cloudflared aws kubectl helm tofu)
  local flags=(DEVENV_CLOUD_WRANGLER DEVENV_CLOUD_CLOUDFLARED DEVENV_CLOUD_AWS DEVENV_PLATFORM_KUBECTL DEVENV_PLATFORM_HELM DEVENV_PLATFORM_OPENTOFU)
  for i in 0 1 2 3 4 5; do
    printf '#!%s\necho "%s" >> "$TEST_TMP/calls"\necho "%s"\n' "$bash_bin" "${commands[$i]}" "$([ "$i" = 2 ] && echo 'aws-cli/2.0.0' || echo 'v1.0.0')" > "$stubs/${commands[$i]}"
    chmod +x "$stubs/${commands[$i]}"
  done
  for flag in brew npm curl sudo; do
    printf '#!%s\nexit 99\n' "$bash_bin" > "$stubs/$flag"; chmod +x "$stubs/$flag"
  done
  for mask in {0..63}; do
    : > "$TEST_TMP/calls"
    expected=""
    for i in 0 1 2 3 4 5; do
      flag="${flags[$i]}"
      export "$flag=$(( (mask >> i) & 1 ))"
      if [ "$(( (mask >> i) & 1 ))" = 1 ]; then expected="${expected}${commands[$i]} "; fi
    done
    run env PATH="$stubs:$PATH" bash "$DEVENV_ROOT/modules/35-cli-tools/run.sh"
    [ "$status" = 0 ]
    # Repeated version checks are fine; preserve first-observed tool order.
    actual="$(awk '!seen[$0]++ {printf "%s ", $0}' "$TEST_TMP/calls")"
    [ "$actual" = "$expected" ]
  done
}

_cli_fake_repo() {
  export CLI_REPO="$TEST_TMP/repo"
  mkdir -p "$CLI_REPO/lib" "$CLI_REPO/modules/35-cli-tools"
  cp "$DEVENV_ROOT/bootstrap.sh" "$CLI_REPO/"
  cp "$DEVENV_ROOT"/lib/{log,os,markers,menu}.sh "$CLI_REPO/lib/"
  cat > "$CLI_REPO/modules/35-cli-tools/run.sh" <<'RUN'
#!/usr/bin/env bash
printf 'wrangler=%s kubectl=%s\n' "${DEVENV_CLOUD_WRANGLER:-0}" "${DEVENV_PLATFORM_KUBECTL:-0}" >> "$TEST_TMP/runs"
RUN
}

@test "35-cli-tools: either old only alias ignores old markers and runs once" {
  _cli_fake_repo
  local alias
  mkdir -p "$DEVENV_CACHE_DIR"
  for alias in 35-cloud-cli 45-platform-cli; do
    printf 'old-sha\n' > "$DEVENV_CACHE_DIR/$alias.done"
    run bash "$CLI_REPO/bootstrap.sh" --only "$alias" --non-interactive
    [ "$status" = 0 ]
    [[ "$output" == *'==> 35-cli-tools'* || "$output" == *'35-cli-tools: up-to-date'* ]]
  done
  [ "$(wc -l < "$TEST_TMP/runs" | tr -d ' ')" = 1 ]
}

@test "35-cli-tools: adding a tool reruns without force and unchanged selection caches" {
  _cli_fake_repo
  run bash "$CLI_REPO/bootstrap.sh" --only 35-cli-tools --non-interactive
  [ "$status" = 0 ]
  export DEVENV_CLOUD_WRANGLER=1
  run bash "$CLI_REPO/bootstrap.sh" --only 35-cloud-cli --non-interactive
  [ "$status" = 0 ]
  export DEVENV_PLATFORM_KUBECTL=1
  run bash "$CLI_REPO/bootstrap.sh" --only 45-platform-cli --non-interactive
  [ "$status" = 0 ]
  [[ "$output" != *'up-to-date'* ]]
  run bash "$CLI_REPO/bootstrap.sh" --only 35-cli-tools --non-interactive
  [ "$status" = 0 ]
  [[ "$output" == *'up-to-date (cached)'* ]]
  [ "$(wc -l < "$TEST_TMP/runs" | tr -d ' ')" = 3 ]
  [ "$(tail -n1 "$TEST_TMP/runs")" = 'wrangler=1 kubectl=1' ]
}

@test "35-cli-tools: clearing install skips invalidates marker with Bash PowerShell parity" {
  local original changed ps_sha ps_module ps_markers
  export DEVENV_SKIP_PLATFORM_CLI_INSTALL=1
  . "$DEVENV_ROOT/lib/markers.sh"
  original="$(module_sha "$DEVENV_ROOT/modules/35-cli-tools")"
  export DEVENV_SKIP_PLATFORM_CLI_INSTALL=0 DEVENV_CLOUD_AWS=1 DEVENV_PLATFORM_HELM=1
  changed="$(module_sha "$DEVENV_ROOT/modules/35-cli-tools")"
  [ "$original" != "$changed" ]
  command -v pwsh >/dev/null || skip 'pwsh unavailable'
  ps_markers="$(pwsh_path "$DEVENV_ROOT/lib/markers.ps1")"
  ps_module="$(pwsh_path "$DEVENV_ROOT/modules/35-cli-tools")"
  ps_sha="$(pwsh -NoProfile -Command ". '$ps_markers'; Get-DevenvModuleSha '$ps_module'")"
  [ "$changed" = "$ps_sha" ]
}

@test "35-cli-tools: legacy platform skip leaves selected cloud tools active" {
  export DEVENV_CLOUD_WRANGLER=1 DEVENV_PLATFORM_KUBECTL=1 DEVENV_SKIP_PLATFORM_CLI_INSTALL=1
  stub_cmd wrangler 'echo "wrangler version" >> "$TEST_TMP/calls"; echo 1.0.0'
  stub_cmd kubectl 'echo unexpected >> "$TEST_TMP/calls"; exit 99'
  run bash "$DEVENV_ROOT/modules/35-cli-tools/run.sh"
  [ "$status" = 0 ]
  grep -q wrangler "$TEST_TMP/calls"
  ! grep -q unexpected "$TEST_TMP/calls"
}
