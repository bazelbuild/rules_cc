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

"""Tests for objc_library implementation_deps propagation of ObjcInfo."""

load("@bazel_features//:features.bzl", "bazel_features")
load("@rules_testing//lib:analysis_test.bzl", "test_suite")
load("@rules_testing//lib:truth.bzl", "matching")
load("@rules_testing//lib:util.bzl", "util")
load("//cc:action_names.bzl", "ACTION_NAMES")
load("//cc:objc_library.bzl", _actual_objc_library = "objc_library")
load("//cc/common:cc_info.bzl", "CcInfo")
load("//cc/common:objc_info.bzl", "ObjcInfo")
load("//tests/cc/testutil:cc_analysis_test.bzl", "cc_analysis_test")
load("//tests/cc/testutil/toolchains:features.bzl", "FEATURE_NAMES")

def objc_library(**kwargs):
    # These tests use cc_analysis_test with a mock objc_compile toolchain on the
    # default host platform rather than an Apple platform.
    kwargs.setdefault("target_compatible_with", [])
    _actual_objc_library(**kwargs)

_OBJC_ACTION_CONFIGS = [
    ACTION_NAMES.objc_compile,
    ACTION_NAMES.objcpp_compile,
    ACTION_NAMES.cpp_link_static_library,
]

def _objc_analysis_test(name, impl, **kwargs):
    cc_analysis_test(
        name = name,
        impl = impl,
        with_action_configs = _OBJC_ACTION_CONFIGS,
        test_features = [FEATURE_NAMES.user_compile_flags],
        **kwargs
    )

def _get_objc_compile_argv(env, target):
    compile_actions = [a for a in target.actions if a.mnemonic == "ObjcCompile"]
    env.expect.that_collection(compile_actions).has_size(1)
    return compile_actions[0].argv

def _objc_strict_include_provider_impl(ctx):
    module_map = ctx.actions.declare_file(ctx.label.name + ".modulemap")
    umbrella_header = ctx.actions.declare_file(ctx.label.name + "_umbrella.h")
    ctx.actions.write(module_map, "")
    ctx.actions.write(umbrella_header, "")
    return [
        ObjcInfo(
            strict_include = depset(ctx.attr.strict_includes),
            module_map = depset([module_map]),
            umbrella_header = depset([umbrella_header]),
        ),
        CcInfo(),
    ]

_objc_strict_include_provider = rule(
    implementation = _objc_strict_include_provider_impl,
    attrs = {
        "strict_includes": attr.string_list(),
    },
    provides = [ObjcInfo, CcInfo],
)

def _cc_info_only_provider_impl(_ctx):
    return [CcInfo()]

_cc_info_only_provider = rule(
    implementation = _cc_info_only_provider_impl,
    provides = [CcInfo],
)

def _test_implementation_deps_strict_include_in_compile_action_and_isolated(name, **kwargs):
    util.helper_target(
        _objc_strict_include_provider,
        name = name + "_dep",
        strict_includes = ["strict/inc"],
    )
    util.helper_target(
        objc_library,
        name = name + "_lib",
        srcs = ["foo.m"],
        implementation_deps = [name + "_dep"],
    )
    _objc_analysis_test(
        name = name,
        impl = _test_implementation_deps_strict_include_in_compile_action_and_isolated_impl,
        target = name + "_lib",
        attrs = {
            "dep_module_map_name": attr.string(default = name + "_dep.modulemap"),
            "dep_umbrella_header_name": attr.string(default = name + "_dep_umbrella.h"),
        },
        **kwargs
    )

def _test_implementation_deps_strict_include_in_compile_action_and_isolated_impl(env, target):
    env.expect.that_collection(_get_objc_compile_argv(env, target)).contains("-Istrict/inc")

    # module_map and umbrella_header are transitive on ObjcInfo, so their
    # absence guards against leaking implementation_deps into outgoing ObjcInfo.
    objc_info = target[ObjcInfo]
    env.expect.that_collection(
        [f.basename for f in objc_info.module_map.to_list()],
    ).not_contains(env.ctx.attr.dep_module_map_name)
    env.expect.that_collection(
        [f.basename for f in objc_info.umbrella_header.to_list()],
    ).not_contains(env.ctx.attr.dep_umbrella_header_name)

    cc_info = target[CcInfo]
    env.expect.that_collection(
        cc_info.compilation_context.includes.to_list(),
    ).not_contains("strict/inc")

def _test_implementation_deps_strict_include_in_objcpp_compile_action(name, **kwargs):
    util.helper_target(
        _objc_strict_include_provider,
        name = name + "_dep",
        strict_includes = ["strict/inc"],
    )
    util.helper_target(
        objc_library,
        name = name + "_lib",
        srcs = ["foo.mm"],
        implementation_deps = [name + "_dep"],
    )
    _objc_analysis_test(
        name = name,
        impl = _test_implementation_deps_strict_include_in_objcpp_compile_action_impl,
        target = name + "_lib",
        **kwargs
    )

def _test_implementation_deps_strict_include_in_objcpp_compile_action_impl(env, target):
    env.expect.that_collection(_get_objc_compile_argv(env, target)).contains("-Istrict/inc")

def _test_deps_before_implementation_deps_strict_include_order(name, **kwargs):
    util.helper_target(
        _objc_strict_include_provider,
        name = name + "_public_dep",
        strict_includes = ["deps/inc"],
    )
    util.helper_target(
        _objc_strict_include_provider,
        name = name + "_impl_dep",
        strict_includes = ["impl/inc"],
    )
    util.helper_target(
        objc_library,
        name = name + "_lib",
        srcs = ["foo.m"],
        deps = [name + "_public_dep"],
        implementation_deps = [name + "_impl_dep"],
    )
    _objc_analysis_test(
        name = name,
        impl = _test_deps_before_implementation_deps_strict_include_order_impl,
        target = name + "_lib",
        **kwargs
    )

def _test_deps_before_implementation_deps_strict_include_order_impl(env, target):
    argv = _get_objc_compile_argv(env, target)
    strict_flags = [arg for arg in argv if arg in ("-Ideps/inc", "-Iimpl/inc")]
    env.expect.that_collection(strict_flags).contains_exactly(["-Ideps/inc", "-Iimpl/inc"]).in_order()

def _test_deps_and_implementation_deps_strict_include_deduplicated(name, **kwargs):
    util.helper_target(
        _objc_strict_include_provider,
        name = name + "_dep",
        strict_includes = ["strict/inc"],
    )
    util.helper_target(
        objc_library,
        name = name + "_lib",
        srcs = ["foo.m"],
        deps = [name + "_dep"],
        implementation_deps = [name + "_dep"],
    )
    _objc_analysis_test(
        name = name,
        impl = _test_deps_and_implementation_deps_strict_include_deduplicated_impl,
        target = name + "_lib",
        **kwargs
    )

def _test_deps_and_implementation_deps_strict_include_deduplicated_impl(env, target):
    strict_flags = [arg for arg in _get_objc_compile_argv(env, target) if arg == "-Istrict/inc"]
    env.expect.that_collection(strict_flags).contains_exactly(["-Istrict/inc"])

def _test_implementation_deps_mixed_cc_and_objc_info(name, **kwargs):
    util.helper_target(
        _cc_info_only_provider,
        name = name + "_cc_dep",
    )
    util.helper_target(
        _objc_strict_include_provider,
        name = name + "_objc_dep",
        strict_includes = ["strict/inc"],
    )
    util.helper_target(
        objc_library,
        name = name + "_lib",
        srcs = ["foo.m"],
        implementation_deps = [
            name + "_cc_dep",
            name + "_objc_dep",
        ],
    )
    _objc_analysis_test(
        name = name,
        impl = _test_implementation_deps_mixed_cc_and_objc_info_impl,
        target = name + "_lib",
        **kwargs
    )

def _test_implementation_deps_mixed_cc_and_objc_info_impl(env, target):
    env.expect.that_collection(_get_objc_compile_argv(env, target)).contains("-Istrict/inc")

def _test_local_includes_with_implementation_deps(name, **kwargs):
    util.helper_target(
        _cc_info_only_provider,
        name = name + "_impl_dep",
    )
    util.helper_target(
        objc_library,
        name = name + "_lib",
        srcs = ["foo.m"],
        non_arc_srcs = ["foo.mm"],
        includes = ["public"],
        local_includes = ["private"],
        implementation_deps = [name + "_impl_dep"],
    )
    util.helper_target(
        objc_library,
        name = name + "_downstream",
        srcs = ["foo.m"],
        deps = [name + "_lib"],
        local_includes = ["downstream_private"],
    )
    _objc_analysis_test(
        name = name,
        impl = _test_local_includes_with_implementation_deps_impl,
        targets = {
            "library": name + "_lib",
            "downstream": name + "_downstream",
        },
        **kwargs
    )

def _test_local_includes_with_implementation_deps_impl(env, target):
    package = env.ctx.label.package
    local_path = package + "/private"
    compile_actions = [a for a in target.library.actions if a.mnemonic == "ObjcCompile"]
    env.expect.that_collection(compile_actions).has_size(2)
    for action in compile_actions:
        argv = env.expect.that_collection(action.argv)
        argv.contains("-I" + local_path)
        argv.contains_predicate(matching.str_endswith("/bin/" + local_path))

    downstream_argv = env.expect.that_collection(_get_objc_compile_argv(env, target.downstream))
    downstream_local_path = package + "/downstream_private"
    downstream_argv.contains("-I" + downstream_local_path)
    downstream_argv.contains_predicate(matching.str_endswith("/bin/" + downstream_local_path))
    downstream_argv.contains("-I" + package + "/public")
    downstream_argv.not_contains("-I" + local_path)
    downstream_argv.not_contains_predicate(matching.str_endswith("/" + local_path))

def _test_deps_strict_include_in_compile_action_not_transitive(name, **kwargs):
    util.helper_target(
        _objc_strict_include_provider,
        name = name + "_dep",
        strict_includes = ["strict/inc"],
    )
    util.helper_target(
        objc_library,
        name = name + "_mid",
        srcs = ["foo.m"],
        deps = [name + "_dep"],
    )
    util.helper_target(
        objc_library,
        name = name + "_downstream",
        srcs = ["foo.m"],
        deps = [name + "_mid"],
    )
    _objc_analysis_test(
        name = name,
        impl = _test_deps_strict_include_in_compile_action_not_transitive_impl,
        targets = {
            "middle": name + "_mid",
            "downstream": name + "_downstream",
        },
        **kwargs
    )

def _test_deps_strict_include_in_compile_action_not_transitive_impl(env, target):
    env.expect.that_collection(_get_objc_compile_argv(env, target.middle)).contains("-Istrict/inc")
    env.expect.that_collection(_get_objc_compile_argv(env, target.downstream)).not_contains("-Istrict/inc")

def objc_library_implementation_deps_tests(name):
    tests = []

    if bazel_features.cc.cc_common_is_in_rules_cc:
        tests.extend([
            _test_implementation_deps_strict_include_in_compile_action_and_isolated,
            _test_implementation_deps_strict_include_in_objcpp_compile_action,
            _test_deps_before_implementation_deps_strict_include_order,
            _test_deps_and_implementation_deps_strict_include_deduplicated,
            _test_implementation_deps_mixed_cc_and_objc_info,
            _test_local_includes_with_implementation_deps,
            _test_deps_strict_include_in_compile_action_not_transitive,
        ])

    test_suite(
        name = name,
        tests = tests,
    )
