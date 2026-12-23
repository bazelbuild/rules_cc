# Copyright 2026 The Bazel Authors. All rights reserved.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#    http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

case "$(uname -s | tr [:upper:] [:lower:])" in
linux*)
  declare -r PLATFORM=linux
  ;;
darwin*)
  declare -r PLATFORM=darwin
  ;;
msys*|mingw*|cygwin*)
  declare -r PLATFORM=windows
  ;;
*)
  declare -r PLATFORM=unknown
  ;;
esac

function is_linux() {
  [[ "$PLATFORM" == "linux" ]]
}

function is_darwin() {
  [[ "$PLATFORM" == "darwin" ]]
}

function is_windows() {
  [[ "$PLATFORM" == "windows" ]]
}

function is_bazel() {
    [ $TEST_WORKSPACE == "_main" ]
}

function linker_supports_start_end_lib() {
    echo "int main() {}" |
        "$1" -x c++ - -o /dev/null \
            -Wl,--start-lib -Wl,--end-lib &>/dev/null
}

function add_to_bazelrc() {
    echo "$@" >> .bazelrc
}

# Sets up the execution platforms //exec:a and //exec:b and a fake C++
# toolchain //exec:toolchain that only runs on //exec:b.
#
# Arguments:
#   $1: action names to add action configs for, as a Starlark list body
#   $2: feature names to enable, as a Starlark list body
function setup_cc_toolchain_on_second_exec_platform() {
  local -r action_configs="${1:-}" enabled_features="${2:-}"
  mkdir -p exec
  cat > exec/toolchain_config.bzl <<'EOF'
load("@rules_cc//cc:cc_toolchain_config_lib.bzl", "action_config", "feature", "tool", "tool_path")
load("@rules_cc//cc/common:cc_common.bzl", "cc_common")

def _fake_cc_toolchain_config_impl(ctx):
    return cc_common.create_cc_toolchain_config_info(
        ctx = ctx,
        toolchain_identifier = ctx.label.name,
        compiler = "clang",
        action_configs = [
            action_config(action_name = name, enabled = True, tools = [tool(path = "/fake/" + name)])
            for name in ctx.attr.action_configs
        ],
        features = [feature(name = name, enabled = True) for name in ctx.attr.enabled_features],
        tool_paths = [
            tool_path(name = name, path = "/fake/" + name)
            for name in ["ar", "cpp", "dwp", "gcc", "ld", "nm", "objcopy", "objdump", "strip"]
        ],
    )

fake_cc_toolchain_config = rule(
    implementation = _fake_cc_toolchain_config_impl,
    attrs = {
        "action_configs": attr.string_list(),
        "enabled_features": attr.string_list(),
    },
)
EOF
  cat > exec/BUILD <<EOF
load("@rules_cc//cc/toolchains:cc_toolchain.bzl", "cc_toolchain")
load(":toolchain_config.bzl", "fake_cc_toolchain_config")

constraint_setting(name = "setting")

constraint_value(
    name = "a_value",
    constraint_setting = ":setting",
)

constraint_value(
    name = "b_value",
    constraint_setting = ":setting",
)

platform(
    name = "a",
    constraint_values = [":a_value"],
)

platform(
    name = "b",
    constraint_values = [":b_value"],
)

filegroup(name = "empty")

fake_cc_toolchain_config(
    name = "config",
    action_configs = [${action_configs}],
    enabled_features = [${enabled_features}],
)

cc_toolchain(
    name = "cc_toolchain",
    all_files = ":empty",
    compiler_files = ":empty",
    dwp_files = ":empty",
    linker_files = ":empty",
    objcopy_files = ":empty",
    strip_files = ":empty",
    toolchain_config = ":config",
)

toolchain(
    name = "toolchain",
    exec_compatible_with = [":b_value"],
    toolchain = ":cc_toolchain",
    toolchain_type = "@rules_cc//cc:toolchain_type",
)
EOF
}

# Asserts that the only action with the given mnemonic in the given target
# runs on the given execution platform. Additional arguments are passed to
# bazel aquery.
function expect_execution_platform() {
  local -r mnemonic="$1" target="$2" platform="$3"
  shift 3
  bazel aquery "$@" "mnemonic('^$mnemonic\$', $target)" >& "$TEST_log" \
    || fail "aquery for $mnemonic failed"
  expect_log_once "Mnemonic: $mnemonic"
  expect_log "Execution platform: $platform"
}
