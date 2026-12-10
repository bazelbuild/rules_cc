#!/usr/bin/env bash
set -euo pipefail

source "$(rlocation rules_cc/tests/test_utils.sh)"
source "$(rlocation rules_cc/tests/unittest.bash)"

function test_linker_param_files_with_spaces() {
  cat > BUILD <<'EOF'
load("@rules_cc//cc:cc_binary.bzl", "cc_binary")
load("@rules_cc//cc:cc_library.bzl", "cc_library")

cc_library(
    name = "library with spaces",
    srcs = ["source with spaces.cc"],
)

cc_binary(
    name = "binary with spaces",
    srcs = ["main.cc"],
    deps = [":library with spaces"],
)

cc_binary(
    name = "shared library with spaces",
    srcs = ["source with spaces.cc"],
    linkshared = True,
)
EOF

  cat > 'source with spaces.cc' <<'EOF'
#ifdef _WIN32
__declspec(dllexport)
#endif
int value() { return 42; }
EOF
  cat > main.cc <<'EOF'
int value();
int main() { return value() == 42 ? 0 : 1; }
EOF

  # TODO: compiler_param_file is broken with spaces on Windows
  bazel build --features=-compiler_param_file --min_param_file_size=0 \
    ':library with spaces' ':binary with spaces' ':shared library with spaces' \
    >& "$TEST_log" || fail "Build with spaces in response files failed"
  local binary='bazel-bin/binary with spaces'
  if is_windows; then
    binary+='.exe'
  fi
  "$binary" >> "$TEST_log" || fail "Binary failed"
}

function test_cc_static_library_path_mapping() {
  if is_windows; then
    return 0
  fi

  mkdir -p path_mapping
  cat > path_mapping/BUILD <<'EOF'
load("@rules_cc//cc:cc_library.bzl", "cc_library")
load("@rules_cc//cc:cc_static_library.bzl", "cc_static_library")

cc_library(
    name = "input",
    srcs = ["input.cc"],
)

cc_static_library(
    name = "archive",
    deps = [":input"],
)
EOF
  echo 'int value() { return 42; }' > path_mapping/input.cc

  bazel build //path_mapping:archive \
    --spawn_strategy=sandboxed \
    --experimental_output_paths=strip \
    --modify_execution_info='^CppTransitiveArchive$=+supports-path-mapping' \
    >& "$TEST_log" || fail "Build with archive path mapping failed"
}

function test_dynamic_library_with_comma_in_name() {
  if is_windows; then
    # Windows DLLs have neither a soname nor an install name.
    return 0
  fi

  cat > BUILD <<'EOF'
load("@rules_cc//cc:cc_binary.bzl", "cc_binary")

cc_binary(
    name = "l,ib",
    srcs = ["lib.cc"],
    linkshared = True,
)
EOF
  cat > lib.cc <<'EOF'
int value() { return 42; }
EOF

  # The soname and install name contain the comma, which -Wl, would split.
  bazel build ':l,ib' >& "$TEST_log" \
    || fail "Build of dynamic library with comma in name failed"
}

# Sets up the execution platforms //cpp_link:exec_a and //cpp_link:exec_b with
# a separate C++ toolchain for each.
function setup_cpp_link_exec_group_toolchains() {
  mkdir -p cpp_link
  cat > cpp_link/toolchain_config.bzl <<'EOF'
load("@rules_cc//cc:cc_toolchain_config_lib.bzl", "feature", "tool_path")
load("@rules_cc//cc/common:cc_common.bzl", "cc_common")

def _fake_cc_toolchain_config_impl(ctx):
    return cc_common.create_cc_toolchain_config_info(
        ctx = ctx,
        toolchain_identifier = ctx.label.name,
        compiler = "clang",
        features = [feature(name = "per_object_debug_info", enabled = True)],
        tool_paths = [
            tool_path(name = name, path = "/%s/%s" % (ctx.label.name, name))
            for name in ["ar", "cpp", "dwp", "gcc", "ld", "nm", "objcopy", "objdump", "strip"]
        ],
    )

fake_cc_toolchain_config = rule(implementation = _fake_cc_toolchain_config_impl)
EOF
  cat > cpp_link/BUILD <<'EOF'
load("@rules_cc//cc:cc_binary.bzl", "cc_binary")
load("@rules_cc//cc/toolchains:cc_toolchain.bzl", "cc_toolchain")
load(":toolchain_config.bzl", "fake_cc_toolchain_config")

constraint_setting(name = "exec_setting")

constraint_value(
    name = "a",
    constraint_setting = ":exec_setting",
)

constraint_value(
    name = "b",
    constraint_setting = ":exec_setting",
)

platform(
    name = "exec_a",
    constraint_values = [":a"],
)

platform(
    name = "exec_b",
    constraint_values = [":b"],
)

filegroup(name = "empty")

fake_cc_toolchain_config(name = "config_a")

fake_cc_toolchain_config(name = "config_b")

cc_toolchain(
    name = "cc_toolchain_a",
    all_files = ":empty",
    compiler_files = ":empty",
    dwp_files = ":empty",
    linker_files = ":empty",
    objcopy_files = ":empty",
    strip_files = ":empty",
    toolchain_config = ":config_a",
)

cc_toolchain(
    name = "cc_toolchain_b",
    all_files = ":empty",
    compiler_files = ":empty",
    dwp_files = ":empty",
    linker_files = ":empty",
    objcopy_files = ":empty",
    strip_files = ":empty",
    toolchain_config = ":config_b",
)

toolchain(
    name = "toolchain_a",
    exec_compatible_with = [":a"],
    toolchain = ":cc_toolchain_a",
    toolchain_type = "@rules_cc//cc:toolchain_type",
)

toolchain(
    name = "toolchain_b",
    exec_compatible_with = [":b"],
    toolchain = ":cc_toolchain_b",
    toolchain_type = "@rules_cc//cc:toolchain_type",
)

toolchain(
    name = "toolchain_a_everywhere",
    toolchain = ":cc_toolchain_a",
    toolchain_type = "@rules_cc//cc:toolchain_type",
)

cc_binary(
    name = "compile_on_b",
    srcs = ["main.cc"],
    exec_compatible_with = [":b"],
)

cc_binary(
    name = "link_on_b",
    srcs = ["main.cc"],
    exec_group_compatible_with = {"cpp_link": [":b"]},
)
EOF
  echo "int main() { return 0; }" > cpp_link/main.cc
}

function expect_execution_platform() {
  local -r mnemonic="$1" target="$2" platform="$3"
  shift 3
  bazel aquery "$@" "mnemonic('^$mnemonic\$', $target)" >& "$TEST_log" \
    || fail "aquery for $mnemonic failed"
  expect_log_once "Mnemonic: $mnemonic"
  expect_log "Execution platform: $platform"
}

function test_cpp_link_exec_group_with_other_cc_toolchain() {
  setup_cpp_link_exec_group_toolchains
  local -r flags=(
    --extra_execution_platforms=//cpp_link:exec_a,//cpp_link:exec_b
    --extra_toolchains=//cpp_link:toolchain_a,//cpp_link:toolchain_b
    --fission=yes
  )

  # exec_compatible_with only applies to the exec group of the C++ toolchain
  # type, so cpp_link and cpp_dwp resolve toolchain_a on exec_a. Their actions
  # use the tools of toolchain_b though, which only runs on exec_b.
  expect_execution_platform CppCompile //cpp_link:compile_on_b //cpp_link:exec_b "${flags[@]}"
  expect_execution_platform CppLink //cpp_link:compile_on_b //cpp_link:exec_b "${flags[@]}"
  expect_execution_platform CcGenerateDwp //cpp_link:compile_on_b //cpp_link:exec_b "${flags[@]}"
}

function test_cpp_link_exec_group_with_same_cc_toolchain() {
  setup_cpp_link_exec_group_toolchains
  local -r flags=(
    --extra_execution_platforms=//cpp_link:exec_a,//cpp_link:exec_b
    --extra_toolchains=//cpp_link:toolchain_a_everywhere
  )

  expect_execution_platform CppCompile //cpp_link:link_on_b //cpp_link:exec_a "${flags[@]}"
  expect_execution_platform CppLink //cpp_link:link_on_b //cpp_link:exec_b "${flags[@]}"
}

run_suite "Integration tests for C++ linking"
