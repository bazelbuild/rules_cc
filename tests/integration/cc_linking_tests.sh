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

function test_link_environment_path_mapping() {
  if is_windows; then
    return 0
  fi

  mkdir -p link_env
  # Check the fake linker's actual environment against its output argument.
  # Older Bazel expands link env sets eagerly, so exercise its fallback without stripping paths.
  cat > link_env/BUILD <<'EOF'
load("@rules_cc//cc:cc_binary.bzl", "cc_binary")

# Probe the Bazel running the nested build, which can differ from the test launcher.
# buildifier: disable=bzl-visibility
load("@rules_cc//cc/private/link:finalize_link_action.bzl", "supports_mapped_link_env")
load("@rules_cc//cc/toolchains:args.bzl", "cc_args")
load("@rules_cc//cc/toolchains:tool.bzl", "cc_tool")
load("@rules_cc//cc/toolchains:tool_map.bzl", "cc_tool_map")
load("@rules_cc//cc/toolchains:toolchain.bzl", "cc_toolchain")

_OUTPUT = "@rules_cc//cc/toolchains/variables:output_execpath"

cc_args(
    name = "output",
    actions = ["@rules_cc//cc/toolchains/actions:cpp_link_executable"],
    args = ["{output_execpath}"],
    env = {
        "EXPECT_MAPPED": "1" if supports_mapped_link_env else "0",
        "LINK_OUTPUT": "output={output_execpath}",
    },
    format = {"output_execpath": _OUTPUT},
    requires_not_none = _OUTPUT,
)

cc_tool(
    name = "linker",
    src = "link.sh",
)

cc_tool_map(
    name = "tools",
    tools = {"@rules_cc//cc/toolchains/actions:all_actions": ":linker"},
)

cc_toolchain(
    name = "cc",
    args = [":output"],
    tool_map = ":tools",
)

toolchain(
    name = "registration",
    toolchain = ":cc",
    toolchain_type = "@rules_cc//cc:toolchain_type",
)

cc_binary(
    name = "binary",
    features = ["cpp_link_path_mapping"] if supports_mapped_link_env else [],
)
EOF
  cat > link_env/link.sh <<'EOF'
#!/bin/sh
set -eu
if [ "$LINK_OUTPUT" != "output=$1" ]; then
  echo "Link environment was '$LINK_OUTPUT', expected 'output=$1'" >&2
  exit 1
fi
if [ "$EXPECT_MAPPED" = 1 ] && [ "${1#bazel-out/cfg/}" = "$1" ]; then
  echo "Expected a mapped link output, got '$1'" >&2
  exit 1
fi
touch "$1"
EOF
  chmod +x link_env/link.sh
  bazel build //link_env:binary \
    --extra_toolchains=//link_env:registration \
    --experimental_output_paths=strip \
    --spawn_strategy=sandboxed \
    --action_env=LINK_OUTPUT=overridden \
    >& "$TEST_log" || fail "Link environment differs from command line"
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
