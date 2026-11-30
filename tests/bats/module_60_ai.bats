#!/usr/bin/env bats
bats_require_minimum_version 1.5.0
load test_helper

make_bootstrap_fixture() {
  mkdir -p "$TEST_TMP/repo/lib" "$TEST_TMP/repo/config" "$TEST_TMP/repo/modules/60-ai"
  cp "$DEVENV_ROOT/bootstrap.sh" "$TEST_TMP/repo/"
  cp "$DEVENV_ROOT"/lib/{log,os,markers,menu,versions}.sh "$TEST_TMP/repo/lib/"
  cp "$DEVENV_ROOT/config/tool-versions.txt" "$TEST_TMP/repo/config/"
  cp "$DEVENV_ROOT/modules/60-ai/run.sh" "$TEST_TMP/repo/modules/60-ai/"
}

@test "60-ai: shared installer and doctor regression suite" {
  run node --test "$DEVENV_ROOT/tests/ai-manager.test.cjs"
  [ "$status" -eq 0 ]
}

@test "60-ai: bash runner honors offline npm skip" {
  run env DEVENV_SKIP_NPM_INSTALL=1 bash "$DEVENV_ROOT/modules/60-ai/run.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"DEVENV_SKIP_NPM_INSTALL=1"* ]]
}

@test "60-ai: old only aliases run the new module despite old markers" {
  make_bootstrap_fixture
  for alias in 60-claude 65-ai-cli; do
    printf 'old-sha\n' > "$DEVENV_CACHE_DIR/$alias.done"
    run env DEVENV_SKIP_NPM_INSTALL=1 bash "$TEST_TMP/repo/bootstrap.sh" --only "$alias" --non-interactive
    [ "$status" -eq 0 ]
    [[ "$output" == *"==> 60-ai"* ]]
    [[ "$output" == *"60-ai: skipped"* ]]
  done
}

@test "60-ai: matching marker still reconciles user state" {
  make_bootstrap_fixture
  run env DEVENV_SKIP_NPM_INSTALL=1 bash "$TEST_TMP/repo/bootstrap.sh" --only 60-ai --non-interactive
  [ "$status" -eq 0 ]
  run env DEVENV_SKIP_NPM_INSTALL=1 bash "$TEST_TMP/repo/bootstrap.sh" --only 60-ai --non-interactive
  [ "$status" -eq 0 ]
  [[ "$output" == *"==> 60-ai"* ]]
}
