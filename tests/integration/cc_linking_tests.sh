#!/usr/bin/env bash
set -euo pipefail

source "$(rlocation rules_cc/tests/test_utils.sh)"
source "$(rlocation rules_cc/tests/unittest.bash)"

function test_cc_shared_library_with_thin_lto_on_second_exec_platform() {
  setup_cc_toolchain_on_second_exec_platform "" \
    '"supports_dynamic_linker", "supports_pic", "supports_start_end_lib", "thin_lto"'
  mkdir -p thin_lto
  cat > thin_lto/BUILD <<'EOF'
load("@rules_cc//cc:cc_library.bzl", "cc_library")
load("@rules_cc//cc:cc_shared_library.bzl", "cc_shared_library")

cc_library(
    name = "lib",
    srcs = ["lib.cc"],
)

cc_shared_library(
    name = "shared",
    deps = [":lib"],
)
EOF
  echo "int f() { return 0; }" > thin_lto/lib.cc
  local -r flags=(
    --extra_execution_platforms=//exec:a,//exec:b
    --extra_toolchains=//exec:toolchain
    --features=thin_lto
  )

  # cc_library and cc_shared_library both create the shareable LTO backend
  # action for the non-LTO object of lib.cc in a dynamic library. The two
  # actions are only identical if both rules place it on the same execution
  # platform.
  expect_execution_platform CppLink //thin_lto:shared //exec:b "${flags[@]}"
}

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

function test_def_parser_from_cc_toolchain_runs_on_its_exec_platform() {
  setup_cc_toolchain_on_second_exec_platform '"generate-def-file"' '"targets_windows"'
  mkdir -p def_parser
  cat > def_parser/BUILD <<'EOF'
load("@rules_cc//cc:cc_library.bzl", "cc_library")

cc_library(
    name = "lib",
    srcs = ["lib.cc"],
)
EOF
  echo "int f() { return 0; }" > def_parser/lib.cc
  local -r flags=(
    --extra_execution_platforms=//exec:a,//exec:b
    --extra_toolchains=//exec:toolchain
  )

  # The default exec group would pick //exec:a, but the generate-def-file tool
  # comes from the C++ toolchain, which only runs on //exec:b.
  expect_execution_platform DefParser //def_parser:lib //exec:b "${flags[@]}"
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

function test_cc_static_library_runs_on_cc_toolchain_exec_platform() {
  setup_cc_toolchain_on_second_exec_platform '"validate-static-library"'
  mkdir -p static_library
  cat > static_library/BUILD <<'EOF'
load("@rules_cc//cc:cc_library.bzl", "cc_library")
load("@rules_cc//cc:cc_static_library.bzl", "cc_static_library")

cc_library(
    name = "lib",
    srcs = ["lib.cc"],
)

cc_static_library(
    name = "static",
    deps = [":lib"],
)
EOF
  echo "int f() { return 0; }" > static_library/lib.cc
  local -r flags=(
    --extra_execution_platforms=//exec:a,//exec:b
    --extra_toolchains=//exec:toolchain
  )

  # The default exec group would pick //exec:a, but the archiver and the
  # validator come from the C++ toolchain, which only runs on //exec:b.
  expect_execution_platform CppTransitiveArchive //static_library:static //exec:b "${flags[@]}"
  expect_execution_platform ValidateStaticLibrary //static_library:static //exec:b "${flags[@]}"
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

run_suite "Integration tests for C++ linking"
