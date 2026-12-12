#!/usr/bin/env bats
bats_require_minimum_version 1.5.0

load test_helper

setup() {
  TEST_TMP="$(mktemp -d)"
  export TEST_TMP
  export HOME="$TEST_TMP/home"
  mkdir -p "$HOME"
  export OSTYPE=msys
  stub_cmd op 'exit 0'
  stub_cmd winget 'printf "%s\n" "$*" >> "$TEST_TMP/winget.log"'
}

@test "10-1password: installed desktop survives large PowerShell output" {
  stub_cmd powershell.exe '
set -e
printf "DisplayName : 1Password\n"
printf -v padding "%4096s" ""
for ((i=0; i<256; i++)); do printf "%s\n" "$padding"; done'
  run bash "$DEVENV_ROOT/modules/10-1password/run.sh"
  [ "$status" -eq 0 ]
  [ ! -e "$TEST_TMP/winget.log" ]
  [[ "$output" == *"10-1password: done"* ]]
}

@test "10-1password: missing desktop invokes winget" {
  stub_cmd powershell.exe 'printf "DisplayName : Other app\n"'
  run bash "$DEVENV_ROOT/modules/10-1password/run.sh"
  [ "$status" -eq 0 ]
  grep -q -- '--id AgileBits.1Password$' "$TEST_TMP/winget.log"
}
