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

"""Internal rules and transitions for building C++20 modules tools without cycles."""

load("@bazel_features//:features.bzl", "bazel_features")

_BoolFlagInfo = provider(
    doc = "Internal boolean flag value provider.",
    fields = ["value"],
)

def _internal_bool_flag_impl(ctx):
    return _BoolFlagInfo(value = ctx.build_setting_value)

internal_bool_flag = rule(
    implementation = _internal_bool_flag_impl,
    build_setting = config.bool(flag = True),
    attrs = {
        "scope": attr.string(default = "universal"),
    },
)

def _disable_cpp_modules_feature(feature_list):
    res = [f for f in feature_list if f != "cpp_modules"]
    if "-cpp_modules" not in res:
        res.append("-cpp_modules")
    return res

def _modules_tool_transition_impl(settings, _attr):
    return {
        "//cc/private/modules_tools:building_modules_tools": True,
        "//command_line_option:features": _disable_cpp_modules_feature(
            settings["//command_line_option:features"],
        ),
        "//command_line_option:host_features": _disable_cpp_modules_feature(
            settings["//command_line_option:host_features"],
        ),
    }

_modules_tool_transition = transition(
    implementation = _modules_tool_transition_impl,
    inputs = [
        "//command_line_option:features",
        "//command_line_option:host_features",
    ],
    outputs = [
        "//cc/private/modules_tools:building_modules_tools",
        "//command_line_option:features",
        "//command_line_option:host_features",
    ],
)

def _modules_tool_impl(ctx):
    exe = ctx.executable.tool
    return [DefaultInfo(files = depset([exe] if exe else []))]

modules_tool = rule(
    implementation = _modules_tool_impl,
    attrs = {
        "tool": attr.label(
            cfg = _modules_tool_transition,
            executable = True,
        ),
    },
) if bazel_features.cc.cc_common_is_in_rules_cc else None

def declare_modules_tools_routing(name):
    """Declares build-setting flags and cycle-breaking module tool targets.

    Args:
        name: Name of the config_setting enabling modules_tools.
    """
    if bazel_features.cc.cc_common_is_in_rules_cc:
        # Internal flag used by _modules_tool_transition to break the cc_toolchain ->
        # modules_tools -> cc_toolchain dependency cycle. Uses scope = "universal"
        # so its value survives cc_toolchain's cfg = "exec" transition even when
        # --incompatible_exclude_starlark_flags_from_exec_config=true.
        internal_bool_flag(
            name = "building_modules_tools",
            build_setting_default = False,
            scope = "universal",
        )

        native.config_setting(
            name = name,
            flag_values = {":building_modules_tools": "false"},
            values = {"experimental_cpp_modules": "true"},
        )

        modules_tool(
            name = "aggregate-ddi-tool",
            tool = select({
                ":" + name: ":aggregate-ddi",
                "//conditions:default": None,
            }),
            visibility = ["//visibility:public"],
        )

        modules_tool(
            name = "generate-modmap-tool",
            tool = select({
                ":" + name: ":generate-modmap",
                "//conditions:default": None,
            }),
            visibility = ["//visibility:public"],
        )
    else:
        native.filegroup(
            name = "aggregate-ddi-tool",
            srcs = [],
            visibility = ["//visibility:public"],
        )

        native.filegroup(
            name = "generate-modmap-tool",
            srcs = [],
            visibility = ["//visibility:public"],
        )
