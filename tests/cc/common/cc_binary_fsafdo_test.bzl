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

"""Tests for cc_binary with FSAFDO features."""

load("@rules_testing//lib:analysis_test.bzl", "test_suite")
load("@rules_testing//lib:truth.bzl", "matching")
load("@rules_testing//lib:util.bzl", "util")
load("//cc:cc_binary.bzl", _actual_cc_binary = "cc_binary")
load("//cc/toolchains:fdo_profile.bzl", "fdo_profile")
load("//tests/cc/testutil:cc_analysis_test.bzl", "cc_analysis_test")
load("//tests/cc/testutil:link_action_subject.bzl", "link_action_subject")
load("//tests/cc/testutil/toolchains:features.bzl", "FEATURE_NAMES")

_FSAFDO_TOOLCHAIN_FEATURES = [
    FEATURE_NAMES.thin_lto,
    FEATURE_NAMES.enable_fsafdo,
    FEATURE_NAMES.supports_start_end_lib,
    FEATURE_NAMES.implicit_fsafdo,
    FEATURE_NAMES.fsafdo,
    FEATURE_NAMES.autofdo,
]

# Wrap cc_binary to mock out common dependencies.
def _cc_binary(name, **kwargs):
    if "malloc" not in kwargs:
        kwargs["malloc"] = "//tests/cc/testutil/toolchains:mock_malloc"
    _actual_cc_binary(
        name = name,
        **kwargs,
    )

def _setup_autofdo_fsafdo_test(name, impl, test_features = [], **kwargs):
    util.helper_target(
        _cc_binary,
        name = name + "/bin",
        srcs = ["binfile.cc"],
        features = [FEATURE_NAMES.thin_lto],
    )
    cc_analysis_test(
        name = name,
        impl = impl,
        target = name + "/bin",
        with_features = _FSAFDO_TOOLCHAIN_FEATURES,
        test_features = test_features,
        config_settings = {
            "//command_line_option:compilation_mode": "opt",
            "//command_line_option:fdo_optimize": "/pkg/profile.afdo",
        },
        **kwargs,
    )

def _get_lto_backend_action(env, target):
    binary_obj_path = "{package}/{name}.lto/{bindir}/{package}/_objs/{name}/binfile.o"
    link_action_subject.from_target(env, target).inputs().contains(binary_obj_path)
    backend_action = env.expect.that_target(target).action_generating(binary_obj_path)
    backend_action.mnemonic().equals("CcLtoBackendCompile")
    return backend_action

def _assert_fsafdo_enabled_impl(env, target):
    _get_lto_backend_action(env, target).argv().contains("-fsafdo")

def _assert_fsafdo_disabled_impl(env, target):
    _get_lto_backend_action(env, target).argv().not_contains("-fsafdo")

# Tests that fsafdo is enabled with LLVM with --features=implicit_fsafdo.
def _test_fsafdo_enabled_with_implicit(name, **kwargs):
    _setup_autofdo_fsafdo_test(
        name = name,
        impl = _assert_fsafdo_enabled_impl,
        test_features = [FEATURE_NAMES.implicit_fsafdo],
        **kwargs,
    )

# Tests that fsafdo is enabled with LLVM with --features=-implicit_fsafdo --features=fsafdo.
def _test_fsafdo_enabled_with_feature_without_implicit(name, **kwargs):
    _setup_autofdo_fsafdo_test(
        name = name,
        impl = _assert_fsafdo_enabled_impl,
        test_features = ["-" + FEATURE_NAMES.implicit_fsafdo, FEATURE_NAMES.fsafdo],
        **kwargs,
    )

# Tests that fsafdo is enabled with LLVM with --features=fsafdo.
def _test_fsafdo_enabled_with_explicit_feature(name, **kwargs):
    _setup_autofdo_fsafdo_test(
        name = name,
        impl = _assert_fsafdo_enabled_impl,
        test_features = [FEATURE_NAMES.fsafdo],
        **kwargs,
    )

# Tests that FSAFDO is not enabled in LLVM without --features=implicit_fsafdo.
def _test_fsafdo_disabled_with_feature_without_implicit(name, **kwargs):
    _setup_autofdo_fsafdo_test(
        name = name,
        impl = _assert_fsafdo_disabled_impl,
        test_features = [],
        **kwargs,
    )

# Tests that fsafdo is not enabled in LLVM with --features=implicit_fsafdo and --features=-fsafdo.
def _test_fsafdo_disabled_with_explicit_feature(name, **kwargs):
    _setup_autofdo_fsafdo_test(
        name = name,
        impl = _assert_fsafdo_disabled_impl,
        test_features = [FEATURE_NAMES.implicit_fsafdo, "-" + FEATURE_NAMES.fsafdo],
        **kwargs,
    )

# Tests that fsafdo is not enabled with --features=fsafdo without autofdo.
def _test_fsafdo_disabled_for_non_autofdo(name, **kwargs):
    util.helper_target(
        _cc_binary,
        name = name + "/bin",
        srcs = ["binfile.cc"],
        features = [FEATURE_NAMES.thin_lto],
    )
    cc_analysis_test(
        name = name,
        impl = _assert_fsafdo_disabled_impl,
        target = name + "/bin",
        with_features = _FSAFDO_TOOLCHAIN_FEATURES,
        test_features = [FEATURE_NAMES.fsafdo],
        config_settings = {
            "//command_line_option:compilation_mode": "opt",
        },
        **kwargs,
    )

# Tests that fsafdo is not enabled with --features=fsafdo for XBinaryFDO.
def _test_fsafdo_disabled_for_xfdo(name, **kwargs):
    util.helper_target(
        fdo_profile,
        name = name + "/out.xfdo",
        profile = "profiles.xfdo",
    )
    util.helper_target(
        _cc_binary,
        name = name + "/bin",
        srcs = ["binfile.cc"],
        features = [FEATURE_NAMES.thin_lto],
    )
    cc_analysis_test(
        name = name,
        impl = _test_fsafdo_disabled_for_xfdo_impl,
        target = name + "/bin",
        with_features = _FSAFDO_TOOLCHAIN_FEATURES + [
            FEATURE_NAMES.xbinaryfdo,
            FEATURE_NAMES.enable_xbinaryfdo_thinlto,
            FEATURE_NAMES.xbinaryfdo_implicit_thinlto,
        ],
        test_features = [FEATURE_NAMES.fsafdo],
        config_settings = {
            "//command_line_option:compilation_mode": "opt",
            "//command_line_option:xbinary_fdo": Label(":" + name + "/out.xfdo"),
        },
        **kwargs,
    )

def _test_fsafdo_disabled_for_xfdo_impl(env, target):
    argv = _get_lto_backend_action(env, target).argv()
    argv.not_contains("-fsafdo")
    argv.contains_predicate(matching.str_matches("-fauto-profile=*profiles.xfdo"))

def cc_binary_fsafdo_tests(name):
    """Creates the test suite for cc_binary FSAFDO tests.

    Args:
        name: The name of the test suite.
    """
    test_suite(
        name = name,
        tests = [
            _test_fsafdo_enabled_with_implicit,
            _test_fsafdo_enabled_with_feature_without_implicit,
            _test_fsafdo_enabled_with_explicit_feature,
            _test_fsafdo_disabled_with_feature_without_implicit,
            _test_fsafdo_disabled_with_explicit_feature,
            _test_fsafdo_disabled_for_non_autofdo,
            _test_fsafdo_disabled_for_xfdo,
        ],
    )
