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

# Sets up the execution platforms //cpp_link:exec_a and //cpp_link:exec_b and a
# fake C++ toolchain for each, whose tool paths start with the name of its config.
function setup_cc_toolchain_per_exec_platform() {
  mkdir -p cpp_link
  cat > cpp_link/toolchain_config.bzl <<'EOF'
load("@rules_cc//cc:cc_toolchain_config_lib.bzl", "feature", "tool_path")
load("@rules_cc//cc/common:cc_common.bzl", "cc_common")

def _fake_cc_toolchain_config_impl(ctx):
    return cc_common.create_cc_toolchain_config_info(
        ctx = ctx,
        toolchain_identifier = ctx.label.name,
        compiler = "clang",
        features = [
            feature(name = "per_object_debug_info", enabled = True),
            feature(name = "supports_start_end_lib", enabled = True),
            feature(name = "thin_lto"),
        ],
        tool_paths = [
            tool_path(name = name, path = "/%s/%s" % (ctx.label.name, name))
            for name in ["ar", "cpp", "dwp", "gcc", "ld", "nm", "objcopy", "objdump", "strip"]
        ],
    )

fake_cc_toolchain_config = rule(implementation = _fake_cc_toolchain_config_impl)
EOF
  cat > cpp_link/custom_binary.bzl <<'EOF'
load("@rules_cc//cc:find_cc_toolchain.bzl", "find_cc_toolchain", "use_cc_toolchain")
load("@rules_cc//cc/common:cc_common.bzl", "cc_common")

def _custom_binary_impl(ctx):
    cc_toolchain = find_cc_toolchain(ctx)
    feature_configuration = cc_common.configure_features(ctx = ctx, cc_toolchain = cc_toolchain)
    _, compilation_outputs = cc_common.compile(
        name = ctx.label.name,
        actions = ctx.actions,
        cc_toolchain = cc_toolchain,
        feature_configuration = feature_configuration,
        srcs = ctx.files.srcs,
    )
    if ctx.attr.use_link_cc_toolchain:
        cc_toolchain = find_cc_toolchain(ctx, exec_group = "my_link")
        feature_configuration = cc_common.configure_features(ctx = ctx, cc_toolchain = cc_toolchain)
    linking_outputs = cc_common.link(
        name = ctx.label.name,
        actions = ctx.actions,
        cc_toolchain = cc_toolchain,
        feature_configuration = feature_configuration,
        compilation_outputs = compilation_outputs,
        exec_group = "my_link",
    )
    return [DefaultInfo(files = depset([linking_outputs.executable]))]

custom_binary = rule(
    implementation = _custom_binary_impl,
    attrs = {
        "srcs": attr.label_list(allow_files = True),
        "use_link_cc_toolchain": attr.bool(),
    },
    exec_groups = {
        "my_link": exec_group(
            exec_compatible_with = ["//cpp_link:a"],
            toolchains = use_cc_toolchain(),
        ),
    },
    fragments = ["cpp"],
    toolchains = use_cc_toolchain(),
)
EOF
  cat > cpp_link/BUILD <<'EOF'
load("@rules_cc//cc:cc_binary.bzl", "cc_binary")
load("@rules_cc//cc:cc_library.bzl", "cc_library")
load("@rules_cc//cc/toolchains:cc_toolchain.bzl", "cc_toolchain")
load(":custom_binary.bzl", "custom_binary")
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

[fake_cc_toolchain_config(name = "config_" + name) for name in ["a", "b"]]

[cc_toolchain(
    name = "cc_toolchain_" + name,
    all_files = ":empty",
    compiler_files = ":empty",
    dwp_files = ":empty",
    linker_files = ":empty",
    objcopy_files = ":empty",
    strip_files = ":empty",
    toolchain_config = ":config_" + name,
) for name in ["a", "b"]]

[toolchain(
    name = "toolchain_" + name,
    exec_compatible_with = [":" + name],
    toolchain = ":cc_toolchain_" + name,
    toolchain_type = "@rules_cc//cc:toolchain_type",
) for name in ["a", "b"]]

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

cc_library(
    name = "lib_compile_on_b",
    srcs = ["lib.cc"],
    exec_compatible_with = [":b"],
)

cc_library(
    name = "linkstamp",
    linkstamp = "linkstamp.cc",
)

cc_binary(
    name = "stamped_compile_on_b",
    srcs = ["main.cc"],
    exec_compatible_with = [":b"],
    deps = [":linkstamp"],
)

custom_binary(
    name = "custom_binary",
    srcs = ["main.cc"],
    exec_compatible_with = [":b"],
    use_link_cc_toolchain = True,
)

custom_binary(
    name = "custom_binary_with_compile_cc_toolchain",
    srcs = ["main.cc"],
    exec_compatible_with = [":b"],
)
EOF
  echo "int main() { return 0; }" > cpp_link/main.cc
  echo "int f() { return 0; }" > cpp_link/lib.cc
  echo "const char* stamp = \"stamp\";" > cpp_link/linkstamp.cc
}

# Asserts that the only action with the given mnemonic in the given target runs
# on the given execution platform and executes the given tool. Additional
# arguments are passed to bazel aquery.
function expect_action_with_tool() {
  local -r mnemonic="$1" target="$2" platform="$3" tool="$4"
  shift 4
  bazel aquery "$@" "mnemonic('^$mnemonic\$', $target)" >& "$TEST_log" \
    || fail "aquery for $mnemonic failed"
  expect_log_once "Mnemonic: $mnemonic"
  expect_log "Execution platform: $platform"
  expect_log "Command Line: (exec $tool"
}

function test_link_and_dwp_use_cc_toolchains_of_their_exec_groups() {
  setup_cc_toolchain_per_exec_platform
  local -r flags=(
    --extra_execution_platforms=//cpp_link:exec_a,//cpp_link:exec_b
    --extra_toolchains=//cpp_link:toolchain_a,//cpp_link:toolchain_b
  )

  # exec_compatible_with only applies to the exec group of the C++ toolchain
  # type, so cpp_link and cpp_dwp resolve toolchain_a on exec_a.
  expect_action_with_tool CppCompile //cpp_link:compile_on_b //cpp_link:exec_b /config_b/gcc "${flags[@]}"
  expect_action_with_tool CppLink //cpp_link:compile_on_b //cpp_link:exec_a /config_a/gcc "${flags[@]}"
  expect_action_with_tool CcGenerateDwp //cpp_link:compile_on_b //cpp_link:exec_a /config_a/dwp "${flags[@]}" --fission=yes
  expect_action_with_tool CppArchive //cpp_link:lib_compile_on_b //cpp_link:exec_a /config_a/ar "${flags[@]}"
}

function test_link_on_other_exec_platform_with_same_cc_toolchain() {
  setup_cc_toolchain_per_exec_platform
  local -r flags=(
    --extra_execution_platforms=//cpp_link:exec_a,//cpp_link:exec_b
    --extra_toolchains=//cpp_link:toolchain_a_everywhere
  )

  expect_action_with_tool CppCompile //cpp_link:link_on_b //cpp_link:exec_a /config_a/gcc "${flags[@]}"
  expect_action_with_tool CppLink //cpp_link:link_on_b //cpp_link:exec_b /config_a/gcc "${flags[@]}"
  expect_action_with_tool CppLTOIndexing //cpp_link:link_on_b //cpp_link:exec_b /config_a/gcc "${flags[@]}" --features=thin_lto
}

function test_bazel_placed_link_actions_require_same_cc_toolchain() {
  setup_cc_toolchain_per_exec_platform
  local -r flags=(
    --extra_execution_platforms=//cpp_link:exec_a,//cpp_link:exec_b
    --extra_toolchains=//cpp_link:toolchain_a,//cpp_link:toolchain_b
  )

  bazel aquery "${flags[@]}" --features=thin_lto //cpp_link:compile_on_b >& "$TEST_log" \
    && fail "Expected analysis of //cpp_link:compile_on_b with ThinLTO to fail"
  expect_log "LTO backend actions can't run in exec group 'cpp_link'"

  bazel aquery "${flags[@]}" //cpp_link:stamped_compile_on_b >& "$TEST_log" \
    && fail "Expected analysis of //cpp_link:stamped_compile_on_b to fail"
  expect_log "Linkstamp compile actions can't run in exec group 'cpp_link'"
}

function test_cc_common_link_with_exec_group() {
  setup_cc_toolchain_per_exec_platform
  local -r flags=(
    --extra_execution_platforms=//cpp_link:exec_a,//cpp_link:exec_b
    --extra_toolchains=//cpp_link:toolchain_a,//cpp_link:toolchain_b
  )

  expect_action_with_tool CppLink //cpp_link:custom_binary //cpp_link:exec_a /config_a/gcc "${flags[@]}"

  bazel aquery "${flags[@]}" //cpp_link:custom_binary_with_compile_cc_toolchain >& "$TEST_log" \
    && fail "Expected analysis of //cpp_link:custom_binary_with_compile_cc_toolchain to fail"
  expect_log "exec group 'my_link' resolved C++ toolchain @@//cpp_link:cc_toolchain_a, but the C++ toolchain passed alongside it is @@//cpp_link:cc_toolchain_b"
}

run_suite "Integration tests for C++ linking"
