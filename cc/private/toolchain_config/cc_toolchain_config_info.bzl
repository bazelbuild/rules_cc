# Copyright 2025 The Bazel Authors. All rights reserved.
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
"""Information describing C++ toolchain derived from CROSSTOOL file."""

load("@bazel_features//:features.bzl", "bazel_features")
load("@bazel_skylib//lib:paths.bzl", "paths")
load("//cc:action_names.bzl", "ACTION_NAMES")
load("//cc:cc_toolchain_config_lib.bzl", "action_config", "tool", "with_feature_set")
load("//cc/common:feature_names.bzl", _feature_names = "feature_names")
load("//cc/private:cc_internal.bzl", _cc_internal = "cc_internal")
load(
    "//cc/private/toolchain_config:legacy_features.bzl",
    "get_features_to_appear_last",
    "get_legacy_action_configs",
    "get_legacy_features",
)

# The actions that can read the module maps written by CppModuleMap.
_MODULE_MAP_READING_ACTIONS = [
    ACTION_NAMES.assemble,
    ACTION_NAMES.c_compile,
    ACTION_NAMES.clif_match,
    ACTION_NAMES.cpp20_module_codegen,
    ACTION_NAMES.cpp20_module_compile,
    ACTION_NAMES.cpp_compile,
    ACTION_NAMES.cpp_header_analysis,
    ACTION_NAMES.cpp_header_parsing,
    ACTION_NAMES.cpp_module_codegen,
    ACTION_NAMES.cpp_module_compile,
    ACTION_NAMES.cpp_module_deps_scanning,
    ACTION_NAMES.objc_compile,
    ACTION_NAMES.objcpp_compile,
    ACTION_NAMES.preprocess_assemble,
]

def _init(**_kwargs):
    fail("CcToolchainConfigInfo can only be instantiated via cc_common.create_cc_toolchain_config_info()")

CcToolchainConfigInfo, _new_cc_toolchain_config_info = provider(
    "Additional layer of configurability for C++ rules. Encapsulates platform-dependent " +
    "specifics of C++ actions through features and action configs. It is used to " +
    "configure the C++ toolchain, and later on for command line construction. " +
    "Replaces the functionality of CROSSTOOL file.",
    fields = [
        "_action_configs_DO_NOT_USE",
        "_artifact_name_patterns_DO_NOT_USE",
        "_default_features_and_action_configs",
        "_exec_os_DO_NOT_USE",
        "_features_DO_NOT_USE",
        "abi_libc_version",
        "abi_version",
        "builtin_sysroot",
        "compiler",
        "cxx_builtin_include_directories",
        "disallowed_copts_infos",
        "make_variables",
        "target_cpu",
        "target_libc",
        "target_system_name",
        "tool_paths",
        "toolchain_id",
    ],
    init = _init,
)

def _add_path_mapped_tools(config):
    """Makes a compile action support path mapping if cpp_compile_path_mapping is enabled.

    Bazel only takes the execution requirements of a compile action from its tool, so this puts a
    copy of each tool that requires the feature in front of it.
    """
    if config.action_name not in _MODULE_MAP_READING_ACTIONS:
        return config
    tools = []
    for t in config.tools:
        tools.append(tool(
            path = t.path,
            tool = t.tool,
            with_features = [
                with_feature_set(
                    features = s.features + [_feature_names.CPP_COMPILE_PATH_MAPPING],
                    not_features = s.not_features,
                )
                for s in t.with_features or [with_feature_set()]
            ],
            execution_requirements = t.execution_requirements + ["supports-path-mapping"],
        ))
        tools.append(t)
    return action_config(
        action_name = config.action_name,
        enabled = config.enabled,
        tools = tools,
        flag_sets = config.flag_sets,
        implies = config.implies,
    )

# buildifier: disable=function-docstring
def create_cc_toolchain_config_info(
        *,
        ctx,
        toolchain_identifier,
        compiler,
        disallowed_copts_infos = [],
        features = [],
        action_configs = [],
        artifact_name_patterns = [],
        cxx_builtin_include_directories = [],
        # buildifier: disable=unused-variable
        host_system_name = None,
        target_system_name = None,
        target_cpu = None,
        target_libc = None,
        abi_version = None,
        abi_libc_version = None,
        tool_paths = [],
        make_variables = [],
        builtin_sysroot = None,
        # buildifier: disable=unused-variable
        cc_target_os = None):
    feature_names = set([f.name for f in features])
    action_config_names = set([a.action_name for a in action_configs])
    if "no_legacy_features" not in feature_names:
        gcc_tool_path = "DUMMY_GCC_TOOL"
        linker_tool_path = "DUMMY_LINKER_TOOL"
        ar_tool_path = "DUMMY_AR_TOOL"
        strip_tool_path = "DUMMY_STRIP_TOOL"
        for tool in tool_paths:
            if tool.name == "gcc":
                gcc_tool_path = tool.path
                linker_tool_path = paths.join(ctx.label.workspace_root, ctx.label.package, tool.path)
            elif tool.name == "ar":
                ar_tool_path = tool.path
            elif tool.name == "strip":
                strip_tool_path = tool.path

        legacy_features = []

        # TODO(b/30109612): Remove fragile legacyCompileFlags shuffle once there
        # are no legacy crosstools.
        # Existing projects depend on flags from legacy toolchain fields appearing
        # first on the compile command line. 'legacy_compile_flags' feature contains
        # all these flags, and so it needs to appear before other features.
        if "legacy_compile_flags" in feature_names:
            legacy_compile_flags = ([f for f in features if f.name == "legacy_compile_flags"])[0]
            legacy_features.append(legacy_compile_flags)
        if "default_compile_flags" in feature_names:
            default_compile_flags = ([f for f in features if f.name == "default_compile_flags"])[0]
            legacy_features.append(default_compile_flags)
        platform = "mac" if target_libc == "macosx" else "linux"
        legacy_features.extend(get_legacy_features(
            ctx,
            platform,
            feature_names,
            linker_tool_path,
        ))
        legacy_features.extend([f for f in features if f.name not in ["legacy_compile_flags", "default_compile_flags"]])
        legacy_features.extend(get_features_to_appear_last(feature_names))

        legacy_action_configs = []
        legacy_action_configs.extend(get_legacy_action_configs(
            platform,
            gcc_tool_path,
            ar_tool_path,
            strip_tool_path,
            action_config_names,
        ))
        legacy_action_configs.extend(action_configs)

        features = legacy_features
        action_configs = legacy_action_configs

    # Without this Bazel feature CppModuleMap can't be path mapped, so the compiles must not be either.
    if (_feature_names.CPP_COMPILE_PATH_MAPPING in feature_names and
        bazel_features.rules.write_action_has_execution_requirements):
        action_configs = [_add_path_mapped_tools(config) for config in action_configs]

    default_features_and_action_configs = [
        feature.name
        for feature in features
        if feature.enabled
    ] + [
        action_config.action_name
        for action_config in action_configs
        if action_config.enabled
    ]

    return _new_cc_toolchain_config_info(
        _action_configs_DO_NOT_USE = action_configs,
        _artifact_name_patterns_DO_NOT_USE = artifact_name_patterns,
        _default_features_and_action_configs = default_features_and_action_configs,
        _features_DO_NOT_USE = features,
        _exec_os_DO_NOT_USE = _cc_internal.exec_os(ctx),
        abi_libc_version = abi_libc_version or "",
        abi_version = abi_version or "",
        builtin_sysroot = builtin_sysroot or "",
        compiler = compiler,
        cxx_builtin_include_directories = cxx_builtin_include_directories,
        disallowed_copts_infos = disallowed_copts_infos or [],
        make_variables = make_variables,
        target_cpu = target_cpu or "",
        target_libc = target_libc or "",
        target_system_name = target_system_name or "",
        tool_paths = tool_paths,
        toolchain_id = toolchain_identifier,
    )
