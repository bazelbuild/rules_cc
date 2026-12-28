# Copyright 2026 The Bazel Authors. All rights reserved.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
"""Analysis tests for the TMP and TEMP environment of MSVC actions."""

load("@rules_testing//lib:analysis_test.bzl", "analysis_test", "test_suite")
load("@rules_testing//lib:util.bzl", "util")
load("//cc:action_names.bzl", "ACTION_NAMES")
load("//cc:find_cc_toolchain.bzl", "find_cc_toolchain", "use_cc_toolchain")
load("//cc/common:cc_common.bzl", "cc_common")
load("//cc/private/toolchain:windows_cc_toolchain_config.bzl", "cc_toolchain_config")  # buildifier: disable=bzl-visibility
load("//cc/toolchains:cc_toolchain.bzl", "cc_toolchain")

_CompileEnvInfo = provider(
    doc = "Environment of the C++ compile action.",
    fields = {"env": "Dict of environment variables."},
)

def _compile_env_impl(ctx):
    toolchain = find_cc_toolchain(ctx)
    feature_configuration = cc_common.configure_features(
        ctx = ctx,
        cc_toolchain = toolchain,
    )
    env = cc_common.get_environment_variables(
        feature_configuration = feature_configuration,
        action_name = ACTION_NAMES.cpp_compile,
        variables = cc_common.create_compile_variables(
            feature_configuration = feature_configuration,
            cc_toolchain = toolchain,
        ),
    )
    return [_CompileEnvInfo(env = env)]

_compile_env = rule(
    implementation = _compile_env_impl,
    fragments = ["cpp"],
    toolchains = use_cc_toolchain(),
)

def _msvc_toolchain(name, msvc_env_tmp):
    """Declares an MSVC toolchain and a platform that selects it."""
    util.helper_target(
        native.constraint_setting,
        name = name + "_setting",
    )
    util.helper_target(
        native.constraint_value,
        name = name + "_constraint",
        constraint_setting = ":" + name + "_setting",
    )
    util.helper_target(
        native.platform,
        name = name + "_platform",
        constraint_values = [
            ":" + name + "_constraint",
            "@platforms//os:windows",
            "@platforms//cpu:x86_64",
        ],
    )
    util.helper_target(
        cc_toolchain_config,
        name = name + "_config",
        cpu = "x64_windows",
        compiler = "msvc-cl",
        host_system_name = "local",
        target_system_name = "local",
        target_libc = "msvcrt",
        abi_version = "local",
        abi_libc_version = "local",
        toolchain_identifier = name,
        msvc_env_tmp = msvc_env_tmp,
        msvc_env_path = "C:\\msvc\\bin",
        msvc_env_include = "C:\\msvc\\include",
        msvc_env_lib = "C:\\msvc\\lib",
        msvc_cl_path = "C:/msvc/bin/cl.exe",
        msvc_lib_path = "C:/msvc/bin/lib.exe",
        msvc_link_path = "C:/msvc/bin/link.exe",
        msvc_ml_path = "C:/msvc/bin/ml64.exe",
        supports_parse_showincludes = True,
        tool_paths = {
            "ar": "C:/msvc/bin/lib.exe",
            "cpp": "C:/msvc/bin/cl.exe",
            "gcc": "C:/msvc/bin/cl.exe",
            "gcov": "nop.bat",
            "ld": "C:/msvc/bin/link.exe",
            "ml": "C:/msvc/bin/ml64.exe",
            "nm": "nop.bat",
            "objcopy": "nop.bat",
            "objdump": "nop.bat",
            "strip": "nop.bat",
        },
    )
    util.helper_target(
        native.filegroup,
        name = name + "_empty",
    )
    util.helper_target(
        cc_toolchain,
        name = name + "_cc_toolchain",
        toolchain_config = ":" + name + "_config",
        all_files = ":" + name + "_empty",
        ar_files = ":" + name + "_empty",
        as_files = ":" + name + "_empty",
        compiler_files = ":" + name + "_empty",
        dwp_files = ":" + name + "_empty",
        linker_files = ":" + name + "_empty",
        objcopy_files = ":" + name + "_empty",
        strip_files = ":" + name + "_empty",
        supports_param_files = 1,
    )
    util.helper_target(
        native.toolchain,
        name = name + "_toolchain",
        toolchain = ":" + name + "_cc_toolchain",
        toolchain_type = "@bazel_tools//tools/cpp:toolchain_type",
        target_compatible_with = [":" + name + "_constraint"],
    )
    util.helper_target(
        _compile_env,
        name = name + "_env",
    )

def _config_settings(name):
    package = native.package_name()
    return {
        "//command_line_option:extra_toolchains": [
            Label("//{}:{}_toolchain".format(package, name)),
        ],
        "//command_line_option:platforms": [
            Label("//{}:{}_platform".format(package, name)),
        ],
    }

def _test_msvc_env_tmp_set(name):
    _msvc_toolchain(name, msvc_env_tmp = "C:\\msvc_tmp")
    analysis_test(
        name = name,
        target = name + "_env",
        impl = _test_msvc_env_tmp_set_impl,
        config_settings = _config_settings(name),
    )

def _test_msvc_env_tmp_set_impl(env, target):
    env.expect.that_dict(target[_CompileEnvInfo].env).contains_at_least({
        "TEMP": "C:\\msvc_tmp",
        "TMP": "C:\\msvc_tmp",
    })

def _test_msvc_env_tmp_empty(name):
    _msvc_toolchain(name, msvc_env_tmp = "")
    analysis_test(
        name = name,
        target = name + "_env",
        impl = _test_msvc_env_tmp_empty_impl,
        config_settings = _config_settings(name),
    )

def _test_msvc_env_tmp_empty_impl(env, target):
    action_env = env.expect.that_dict(target[_CompileEnvInfo].env)
    action_env.keys().not_contains("TMP")
    action_env.keys().not_contains("TEMP")
    action_env.contains_at_least({"PATH": "C:\\msvc\\bin"})

def msvc_env_tmp_test_suite(name):
    test_suite(
        name = name,
        tests = [
            _test_msvc_env_tmp_set,
            _test_msvc_env_tmp_empty,
        ],
    )
