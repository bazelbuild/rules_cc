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

# A cc_toolchain analyzed in another configuration than the binary keeps its
# dynamic runtime libraries in the solib directory of that configuration's bin
# directory. The binary must still find them when it is staged as a symlink and
# has no runfiles tree next to it in the output tree.
function test_dynamic_runtime_lib_of_toolchain_in_other_configuration() {
  if ! is_linux; then
    return 0
  fi

  cat >> MODULE.bazel <<'EOF'
cc_configure = use_extension("@rules_cc//cc:extensions.bzl", "cc_configure_extension")
use_repo(cc_configure, "local_config_cc")
EOF

  mkdir -p runtime_rpath/runtime runtime_rpath/toolchain
  cat > runtime_rpath/runtime/BUILD <<'EOF'
load("@rules_cc//cc:cc_binary.bzl", "cc_binary")

cc_binary(
    name = "libruntime.so",
    srcs = ["runtime.cc"],
    linkshared = True,
)
EOF
  cat > runtime_rpath/runtime/runtime.cc <<'EOF'
int runtime_value() { return 42; }
EOF

  cat > runtime_rpath/toolchain/defs.bzl <<'EOF'
def _setting_impl(ctx):
    return []

setting = rule(
    implementation = _setting_impl,
    build_setting = config.string(flag = False),
)

def _toolchain_configuration_impl(settings, attr):
    return {"//runtime_rpath/toolchain:setting": "toolchain"}

_toolchain_configuration = transition(
    implementation = _toolchain_configuration_impl,
    inputs = [],
    outputs = ["//runtime_rpath/toolchain:setting"],
)

def _transitioned_toolchain_impl(ctx):
    return [ctx.attr.toolchain[platform_common.ToolchainInfo]]

# Analyzes the cc_toolchain in a different configuration than its consumers.
transitioned_toolchain = rule(
    implementation = _transitioned_toolchain_impl,
    cfg = _toolchain_configuration,
    attrs = {
        "toolchain": attr.label(),
    },
)
EOF
  cat > runtime_rpath/toolchain/BUILD <<'EOF'
load("@rules_cc//cc/toolchains:cc_toolchain.bzl", "cc_toolchain")
load(":defs.bzl", "setting", "transitioned_toolchain")

setting(
    name = "setting",
    build_setting_default = "",
)

cc_toolchain(
    name = "cc_toolchain",
    all_files = "@local_config_cc//:compiler_deps",
    ar_files = "@local_config_cc//:compiler_deps",
    as_files = "@local_config_cc//:compiler_deps",
    compiler_files = "@local_config_cc//:compiler_deps",
    dwp_files = "@local_config_cc//:empty",
    dynamic_runtime_lib = "libruntime.so",
    linker_files = "@local_config_cc//:compiler_deps",
    objcopy_files = "@local_config_cc//:empty",
    strip_files = "@local_config_cc//:empty",
    supports_param_files = True,
    toolchain_config = "@local_config_cc//:local",
)

transitioned_toolchain(
    name = "transitioned_cc_toolchain",
    toolchain = ":cc_toolchain",
)

toolchain(
    name = "toolchain",
    toolchain = ":transitioned_cc_toolchain",
    toolchain_type = "@rules_cc//cc:toolchain_type",
)
EOF

  cat > runtime_rpath/BUILD <<'EOF'
load("@rules_cc//cc:cc_test.bzl", "cc_test")

cc_test(
    name = "test",
    srcs = ["test.cc"],
    features = ["static_link_cpp_runtimes"],
)
EOF
  cat > runtime_rpath/test.cc <<'EOF'
int runtime_value();
int main() { return runtime_value() == 42 ? 0 : 1; }
EOF

  # Build the runtime library with the default toolchain and copy it into the
  # source tree, so that the toolchain under test does not depend on itself.
  bazel build //runtime_rpath/runtime:libruntime.so >& "$TEST_log" \
    || fail "Build of the runtime library failed"
  cp bazel-bin/runtime_rpath/runtime/libruntime.so runtime_rpath/toolchain/

  # With --nobuild_runfile_links, the sandbox stages the runfiles tree from the
  # manifest, so the dynamic linker resolves $ORIGIN to the binary in the
  # output tree, where there is no test.runfiles directory to fall back on.
  bazel test //runtime_rpath:test \
    --extra_toolchains=//runtime_rpath/toolchain:toolchain \
    --nobuild_runfile_links \
    --spawn_strategy=sandboxed \
    --test_output=errors \
    >& "$TEST_log" || fail "Test linked against the toolchain's dynamic runtime library failed"
}

run_suite "Integration tests for C++ linking"
