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

"""Tests for the `link_as_archive` feature.

`link_as_archive` makes downstream links consume a cc_library's static archive instead of its
object files (no --start-lib/--end-lib), keeps .dwo routing intact, and DISABLES ThinLTO for the
requesting library. See docs/features.md#link_as_archive.
"""

load("@bazel_features//:features.bzl", "bazel_features")
load("@rules_testing//lib:analysis_test.bzl", "test_suite")
load("@rules_testing//lib:truth.bzl", "matching", "subjects")
load("@rules_testing//lib:util.bzl", "TestingAspectInfo", "util")
load("//cc:cc_binary.bzl", _actual_cc_binary = "cc_binary")
load("//cc:cc_library.bzl", "cc_library")
load("//cc:cc_shared_library.bzl", "cc_shared_library")
load("//cc:find_cc_toolchain.bzl", "find_cc_toolchain", "use_cc_toolchain")
load("//cc/common:cc_common.bzl", "cc_common")
load("//cc/common:cc_info.bzl", "CcInfo")
load("//tests/cc/testutil:cc_analysis_test.bzl", "cc_analysis_test")
load("//tests/cc/testutil:cc_binary_target_subject.bzl", "cc_binary_target_subject")

_START_END_LIB_FEATURES = ["supports_pic", "supports_start_end_lib"]

# Wrap cc_binary to mock out common dependencies.
def cc_binary(name, **kwargs):
    if "malloc" not in kwargs:
        kwargs["malloc"] = "//tests/cc/testutil/toolchains:mock_malloc"
    _actual_cc_binary(
        name = name,
        **kwargs
    )

def _create_targets(name):
    """Creates a binary depending on a regular library and a `link_as_archive` library."""
    util.helper_target(
        cc_library,
        name = name + "/regular_lib",
        srcs = ["regular.cc"],
        hdrs = ["regular.h"],
    )
    util.helper_target(
        cc_library,
        name = name + "/archive_lib",
        srcs = ["archive_a.cc", "archive_b.cc"],
        hdrs = ["archive.h"],
        features = ["link_as_archive"],
    )
    util.helper_target(
        cc_binary,
        name = name + "/bin",
        srcs = ["main.cc"],
        deps = [
            ":" + name + "/regular_lib",
            ":" + name + "/archive_lib",
        ],
    )

def _objs_dir(target, lib_basename):
    test_name = target.label.name.split("/")[0]
    return "/_objs/{}/{}/".format(test_name, lib_basename)

def _is_archive_of(f, lib_basename):
    return f.basename.startswith("lib" + lib_basename + ".") and f.extension in ("a", "lo")

def _link_inputs(link_action):
    return subjects.collection(
        link_action.actual.inputs.to_list(),
        link_action.meta.derive("inputs()"),
    )

def _find_actions(target, mnemonic):
    return [a for a in target[TestingAspectInfo].actions if a.mnemonic == mnemonic]

# Downstream link uses the archive, not the objects, of a `link_as_archive` library.
def _test_link_inputs(name, **kwargs):
    _create_targets(name)
    cc_analysis_test(
        name = name,
        impl = _test_link_inputs_impl,
        target = name + "/bin",
        test_features = _START_END_LIB_FEATURES,
        **kwargs
    )

def _test_link_inputs_impl(env, target):
    archive_objs = _objs_dir(target, "archive_lib")
    regular_objs = _objs_dir(target, "regular_lib")

    link_action = cc_binary_target_subject.from_target(env, target).action_generating(
        "{package}/{name}{binary_extension}",
    )
    inputs = _link_inputs(link_action)

    inputs.transform(
        desc = "archive of the link_as_archive library",
        filter = lambda f: _is_archive_of(f, "archive_lib"),
    ).has_size(1)
    inputs.transform(
        desc = "objects of the link_as_archive library",
        filter = lambda f: archive_objs in f.path and f.extension == "o",
    ).is_empty()

    # Control: the regular library still uses start-end-lib objects.
    inputs.transform(
        desc = "objects of the regular library",
        filter = lambda f: regular_objs in f.path and f.extension == "o",
    ).has_size(1)
    inputs.transform(
        desc = "archive of the regular library",
        filter = lambda f: _is_archive_of(f, "regular_lib"),
    ).is_empty()

# .dwo files of a `link_as_archive` library still reach the .dwp.
def _test_fission(name, **kwargs):
    _create_targets(name)
    cc_analysis_test(
        name = name,
        impl = _test_fission_impl,
        target = name + "/bin",
        test_features = _START_END_LIB_FEATURES + ["per_object_debug_info"],
        config_settings = {
            "//command_line_option:fission": ["yes"],
        },
        **kwargs
    )

def _collect_dwp_dwos(target):
    """Returns every .dwo that feeds the final .dwp, including via intermediate .dwp files."""
    dwp_actions = _find_actions(target, "CcGenerateDwp")
    outputs_to_actions = {}
    for action in dwp_actions + _find_actions(target, "CcGenerateIntermediateDwp"):
        for output in action.outputs.to_list():
            outputs_to_actions[output.path] = action
    pending = list(dwp_actions)
    dwos = []
    for _ in range(10):
        if not pending:
            break
        next_pending = []
        for action in pending:
            for f in action.inputs.to_list():
                if f.extension == "dwo":
                    dwos.append(f)
                elif f.extension == "dwp" and f.path in outputs_to_actions:
                    next_pending.append(outputs_to_actions[f.path])
        pending = next_pending
    return dwos

def _test_fission_impl(env, target):
    archive_objs = _objs_dir(target, "archive_lib")
    env.expect.that_collection(_find_actions(target, "CcGenerateDwp")).has_size(1)
    dwos = _collect_dwp_dwos(target)

    env.expect.that_collection(
        [f.basename.replace(".pic.", ".") for f in dwos if archive_objs in f.path],
        expr = "dwo basenames of the link_as_archive library",
    ).contains_at_least(["archive_a.dwo", "archive_b.dwo"])

    # Control: the regular library's .dwo is present too.
    env.expect.that_collection(
        [f.basename.replace(".pic.", ".") for f in dwos if _objs_dir(target, "regular_lib") in f.path],
        expr = "dwo basenames of the regular library",
    ).contains("regular.dwo")

# ThinLTO is disabled for the `link_as_archive` library and its objects stay out of the LTO graph.
def _test_thin_lto_link(name, **kwargs):
    _create_targets(name)
    cc_analysis_test(
        name = name,
        impl = _test_thin_lto_link_impl,
        target = name + "/bin",
        test_features = _START_END_LIB_FEATURES + ["thin_lto"],
        **kwargs
    )

def _test_thin_lto_link_impl(env, target):
    archive_objs = _objs_dir(target, "archive_lib")
    regular_objs = _objs_dir(target, "regular_lib")

    # No LTO backend compiles any object of the link_as_archive library.
    backends = _find_actions(target, "CcLtoBackendCompile")
    env.expect.that_collection(
        [o.path for a in backends for o in a.outputs.to_list() if archive_objs in o.path],
        expr = "LTO backend outputs for the link_as_archive library",
    ).contains_exactly([])

    # Control: the regular library is still compiled by an LTO backend.
    env.expect.that_collection(
        [o.basename for a in backends for o in a.outputs.to_list() if regular_objs in o.path],
        expr = "LTO backend outputs for the regular library",
    ).contains("regular.pic.o")

    # The indexing link sees the archive, not the objects.
    indexing = _find_actions(target, "CppLTOIndexing")
    env.expect.that_collection(indexing).has_size(1)
    indexing_inputs = indexing[0].inputs.to_list()
    env.expect.that_collection(
        [f.path for f in indexing_inputs if archive_objs in f.path],
        expr = "LTO indexing inputs from the link_as_archive library objects",
    ).contains_exactly([])
    env.expect.that_collection(
        [f.basename for f in indexing_inputs if _is_archive_of(f, "archive_lib")],
        expr = "LTO indexing archive inputs for the link_as_archive library",
    ).has_size(1)

    # The final link sees the archive, not LTO objects of the library.
    link_action = cc_binary_target_subject.from_target(env, target).action_generating(
        "{package}/{name}{binary_extension}",
    )
    inputs = _link_inputs(link_action)
    inputs.transform(
        desc = "archive of the link_as_archive library",
        filter = lambda f: _is_archive_of(f, "archive_lib"),
    ).has_size(1)
    inputs.transform(
        desc = "objects of the link_as_archive library",
        filter = lambda f: archive_objs in f.path and f.extension == "o",
    ).is_empty()

# cc_library compiles a `link_as_archive` library without ThinLTO, even when thin_lto is requested.
def _test_thin_lto_disabled_for_library(name, **kwargs):
    _create_targets(name)
    cc_analysis_test(
        name = name,
        impl = _test_thin_lto_disabled_for_library_impl,
        targets = {
            "archive_lib": name + "/archive_lib",
            "regular_lib": name + "/regular_lib",
        },
        test_features = _START_END_LIB_FEATURES + ["thin_lto"],
        **kwargs
    )

def _test_thin_lto_disabled_for_library_impl(env, targets):
    archive_compiles = _find_actions(targets.archive_lib, "CppCompile")
    env.expect.that_collection(archive_compiles).has_size(2)
    for action in archive_compiles:
        env.expect.that_collection(
            action.argv,
            expr = "argv of " + action.outputs.to_list()[0].basename,
        ).not_contains("-flto=thin")

    # Control: the regular library is compiled with ThinLTO.
    regular_compiles = _find_actions(targets.regular_lib, "CppCompile")
    env.expect.that_collection(regular_compiles).has_size(1)
    env.expect.that_collection(regular_compiles[0].argv, expr = "regular argv").contains("-flto=thin")

# Opting back out with `-link_as_archive` restores normal behavior.
def _test_disabled_feature(name, **kwargs):
    util.helper_target(
        cc_library,
        name = name + "/archive_lib",
        srcs = ["archive_a.cc"],
        hdrs = ["archive.h"],
        features = ["link_as_archive", "-link_as_archive"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_disabled_feature_impl,
        target = name + "/archive_lib",
        test_features = _START_END_LIB_FEATURES + ["thin_lto"],
        **kwargs
    )

def _test_disabled_feature_impl(env, target):
    compiles = _find_actions(target, "CppCompile")
    env.expect.that_collection(compiles).has_size(1)
    env.expect.that_collection(compiles[0].argv, expr = "argv").contains("-flto=thin")

# A cc_library-like custom rule that requests `link_as_archive`. With `disable_thin_lto`, it behaves
# like cc_library; without it, it produces bitcode and fails at analysis time.
def _custom_archive_library_impl(ctx):
    cc_toolchain = find_cc_toolchain(ctx)
    feature_configuration = cc_common.configure_features(
        ctx = ctx,
        cc_toolchain = cc_toolchain,
        requested_features = ctx.features + ["link_as_archive"],
        unsupported_features = ctx.disabled_features + (["thin_lto"] if ctx.attr.disable_thin_lto else []),
    )
    compilation_context, compilation_outputs = cc_common.compile(
        name = ctx.label.name,
        actions = ctx.actions,
        feature_configuration = feature_configuration,
        cc_toolchain = cc_toolchain,
        srcs = ctx.files.srcs,
    )
    linking_context, _ = cc_common.create_linking_context_from_compilation_outputs(
        name = ctx.label.name,
        actions = ctx.actions,
        feature_configuration = feature_configuration,
        cc_toolchain = cc_toolchain,
        compilation_outputs = compilation_outputs,
    )
    return [CcInfo(compilation_context = compilation_context, linking_context = linking_context)]

_custom_archive_library = rule(
    implementation = _custom_archive_library_impl,
    attrs = {
        "srcs": attr.label_list(allow_files = True),
        "disable_thin_lto": attr.bool(default = False),
    },
    fragments = ["cpp"],
    toolchains = use_cc_toolchain(),
)

def _test_custom_rule(name, **kwargs):
    util.helper_target(
        _custom_archive_library,
        name = name + "/custom_lib",
        srcs = ["custom_a.cc", "custom_b.cc"],
        disable_thin_lto = True,
    )
    util.helper_target(
        cc_binary,
        name = name + "/bin",
        srcs = ["main.cc"],
        deps = [":" + name + "/custom_lib"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_custom_rule_impl,
        targets = {
            "bin": name + "/bin",
            "custom_lib": name + "/custom_lib",
        },
        test_features = _START_END_LIB_FEATURES + ["thin_lto"],
        **kwargs
    )

def _test_custom_rule_impl(env, targets):
    custom_objs = _objs_dir(targets.bin, "custom_lib")

    compiles = _find_actions(targets.custom_lib, "CppCompile")
    env.expect.that_collection(compiles).has_size(2)
    for action in compiles:
        env.expect.that_collection(
            action.argv,
            expr = "argv of " + action.outputs.to_list()[0].basename,
        ).not_contains("-flto=thin")

    backends = _find_actions(targets.bin, "CcLtoBackendCompile")
    env.expect.that_collection(
        [o.path for a in backends for o in a.outputs.to_list() if custom_objs in o.path],
        expr = "LTO backend outputs for the custom library",
    ).contains_exactly([])

    link_action = cc_binary_target_subject.from_target(env, targets.bin).action_generating(
        "{package}/{name}{binary_extension}",
    )
    inputs = _link_inputs(link_action)
    inputs.transform(
        desc = "archive of the custom library",
        filter = lambda f: _is_archive_of(f, "custom_lib"),
    ).has_size(1)
    inputs.transform(
        desc = "objects of the custom library",
        filter = lambda f: custom_objs in f.path and f.extension == "o",
    ).is_empty()

# `link_as_archive` set on a binary (e.g. via package features) is ignored: the binary keeps
# ThinLTO for its own sources and the link still runs LTO indexing.
def _test_binary_ignores_feature(name, **kwargs):
    util.helper_target(
        cc_library,
        name = name + "/regular_lib",
        srcs = ["regular.cc"],
        hdrs = ["regular.h"],
    )
    util.helper_target(
        cc_binary,
        name = name + "/bin",
        srcs = ["main.cc"],
        deps = [":" + name + "/regular_lib"],
        features = ["link_as_archive"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_binary_ignores_feature_impl,
        target = name + "/bin",
        test_features = _START_END_LIB_FEATURES + ["thin_lto"],
        **kwargs
    )

def _test_binary_ignores_feature_impl(env, target):
    compiles = _find_actions(target, "CppCompile")
    env.expect.that_collection(compiles).has_size(1)
    env.expect.that_collection(compiles[0].argv, expr = "binary argv").contains("-flto=thin")
    env.expect.that_collection(_find_actions(target, "CppLTOIndexing")).has_size(1)

# Same for cc_shared_library: `link_as_archive` on the shared library does not disable its ThinLTO
# link.
def _test_shared_library_ignores_feature(name, **kwargs):
    util.helper_target(
        cc_library,
        name = name + "/regular_lib",
        srcs = ["regular.cc"],
        hdrs = ["regular.h"],
    )
    util.helper_target(
        cc_shared_library,
        name = name + "/shared",
        deps = [":" + name + "/regular_lib"],
        features = ["link_as_archive"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_shared_library_ignores_feature_impl,
        target = name + "/shared",
        test_features = _START_END_LIB_FEATURES + ["thin_lto", "supports_dynamic_linker"],
        **kwargs
    )

def _test_shared_library_ignores_feature_impl(env, target):
    env.expect.that_collection(_find_actions(target, "CppLTOIndexing")).has_size(1)

# A custom rule that requests `link_as_archive` but still compiles to bitcode fails at analysis time.
def _test_link_as_archive_custom_rule_bitcode_fails(name, **kwargs):
    util.helper_target(
        _custom_archive_library,
        name = name + "/custom_lib",
        srcs = ["custom.cc"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_link_as_archive_custom_rule_bitcode_fails_impl,
        target = name + "/custom_lib",
        test_features = _START_END_LIB_FEATURES + ["thin_lto"],
        expect_failure = True,
        **kwargs
    )

def _test_link_as_archive_custom_rule_bitcode_fails_impl(env, target):
    env.expect.that_target(target).failures().contains_predicate(
        matching.contains("requests the 'link_as_archive' feature, which requires native objects"),
    )

# A requested feature that implies thin_lto conflicts with `link_as_archive`; the error says so.
def _test_link_as_archive_implied_thin_lto_error(name, **kwargs):
    util.helper_target(
        cc_library,
        name = name + "/archive_lib",
        srcs = ["archive_a.cc"],
        hdrs = ["archive.h"],
        features = ["link_as_archive", "fdo_implicit_thinlto", "enable_fdo_thinlto"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_link_as_archive_implied_thin_lto_error_impl,
        target = name + "/archive_lib",
        with_features = _START_END_LIB_FEATURES + ["thin_lto", "fdo_implicit_thinlto", "enable_fdo_thinlto"],
        test_features = _START_END_LIB_FEATURES,
        expect_failure = True,
        **kwargs
    )

def _test_link_as_archive_implied_thin_lto_error_impl(env, target):
    env.expect.that_target(target).failures().contains_predicate(
        matching.contains("Feature 'link_as_archive' requires disabling 'thin_lto'"),
    )

# A cc_shared_library keeps linking a `link_as_archive` dependency via its archive.
def _test_link_as_archive_shared_library_dep(name, **kwargs):
    util.helper_target(
        cc_library,
        name = name + "/archive_lib",
        srcs = ["archive_a.cc", "archive_b.cc"],
        hdrs = ["archive.h"],
        features = ["link_as_archive"],
    )
    util.helper_target(
        cc_shared_library,
        name = name + "/shared",
        deps = [":" + name + "/archive_lib"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_link_as_archive_shared_library_dep_impl,
        target = name + "/shared",
        test_features = _START_END_LIB_FEATURES + ["supports_dynamic_linker"],
        **kwargs
    )

def _test_link_as_archive_shared_library_dep_impl(env, target):
    archive_objs = _objs_dir(target, "archive_lib")
    links = _find_actions(target, "CppLink")
    env.expect.that_collection(links).has_size(1)
    inputs = links[0].inputs.to_list()
    env.expect.that_collection(
        [f.basename for f in inputs if _is_archive_of(f, "archive_lib")],
        expr = "archive inputs of the link_as_archive dependency",
    ).has_size(1)
    env.expect.that_collection(
        [f.path for f in inputs if archive_objs in f.path and f.extension == "o"],
        expr = "object inputs of the link_as_archive dependency",
    ).contains_exactly([])

# An alwayslink `link_as_archive` library is linked via its (alwayslink) archive.
def _test_link_as_archive_alwayslink(name, **kwargs):
    util.helper_target(
        cc_library,
        name = name + "/archive_lib",
        srcs = ["archive_a.cc"],
        hdrs = ["archive.h"],
        alwayslink = True,
        features = ["link_as_archive"],
    )
    util.helper_target(
        cc_binary,
        name = name + "/bin",
        srcs = ["main.cc"],
        deps = [":" + name + "/archive_lib"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_link_as_archive_alwayslink_impl,
        target = name + "/bin",
        test_features = _START_END_LIB_FEATURES,
        **kwargs
    )

def _test_link_as_archive_alwayslink_impl(env, target):
    archive_objs = _objs_dir(target, "archive_lib")
    link_action = cc_binary_target_subject.from_target(env, target).action_generating(
        "{package}/{name}{binary_extension}",
    )
    inputs = _link_inputs(link_action)
    inputs.transform(
        desc = "alwayslink archive of the link_as_archive library",
        filter = lambda f: _is_archive_of(f, "archive_lib"),
    ).has_size(1)
    inputs.transform(
        desc = "objects of the link_as_archive library",
        filter = lambda f: archive_objs in f.path and f.extension == "o",
    ).is_empty()

# With ThinLTO and fission, the .dwp gets both the archive library's .dwo files and the LTO backend
# .dwo files of regular libraries.
def _test_link_as_archive_thin_lto_fission(name, **kwargs):
    _create_targets(name)
    cc_analysis_test(
        name = name,
        impl = _test_link_as_archive_thin_lto_fission_impl,
        target = name + "/bin",
        test_features = _START_END_LIB_FEATURES + ["thin_lto", "per_object_debug_info"],
        config_settings = {
            "//command_line_option:fission": ["yes"],
        },
        **kwargs
    )

def _test_link_as_archive_thin_lto_fission_impl(env, target):
    dwos = _collect_dwp_dwos(target)
    env.expect.that_collection(
        [f.basename.replace(".pic.", ".") for f in dwos if _objs_dir(target, "archive_lib") in f.path and ".lto/" not in f.path],
        expr = "compile .dwo files of the link_as_archive library",
    ).contains_at_least(["archive_a.dwo", "archive_b.dwo"])
    env.expect.that_collection(
        [f.basename.replace(".pic.", ".") for f in dwos if _objs_dir(target, "regular_lib") in f.path and ".lto/" in f.path],
        expr = "LTO backend .dwo files of the regular library",
    ).contains("regular.dwo")

def link_as_archive_tests(name):
    tests = [
        _test_fission,
        _test_disabled_feature,
    ]

    # `link_as_archive` is implemented in the Starlark C++ rules; older Bazel versions use the
    # built-in rules, which ignore it.
    if bazel_features.cc.cc_common_is_in_rules_cc:
        tests.extend([
            _test_link_inputs,
            _test_thin_lto_link,
            _test_thin_lto_disabled_for_library,
            _test_custom_rule,
            _test_link_as_archive_custom_rule_bitcode_fails,
            _test_link_as_archive_implied_thin_lto_error,
            _test_binary_ignores_feature,
            _test_shared_library_ignores_feature,
            _test_link_as_archive_shared_library_dep,
            _test_link_as_archive_alwayslink,
            _test_link_as_archive_thin_lto_fission,
        ])

    test_suite(
        name = name,
        tests = tests,
    )
