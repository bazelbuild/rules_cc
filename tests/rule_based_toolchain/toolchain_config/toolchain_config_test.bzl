# Copyright 2024 The Bazel Authors. All rights reserved.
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
"""Tests for the cc_toolchain_config rule."""

load("@bazel_features//:features.bzl", "bazel_features")
load(
    "//cc:cc_toolchain_config_lib.bzl",
    legacy_action_config = "action_config",
    legacy_env_entry = "env_entry",
    legacy_env_set = "env_set",
    legacy_feature = "feature",
    legacy_flag_group = "flag_group",
    legacy_flag_set = "flag_set",
    legacy_tool = "tool",
    legacy_tool_path = "tool_path",  # buildifier: disable=deprecated-function
)
load("//cc/toolchains:cc_toolchain_config_info.bzl", "CcToolchainConfigInfo")
load("//cc/toolchains:cc_toolchain_info.bzl", "ActionTypeInfo", "ToolchainConfigInfo")
load("//cc/toolchains/impl:legacy_converter.bzl", "convert_toolchain")
load("//cc/toolchains/impl:toolchain_config_info.bzl", _toolchain_config_info = "toolchain_config_info")
load("//tests/rule_based_toolchain:helpers.bzl", "path_pattern")
load("//tests/rule_based_toolchain:subjects.bzl", "result_fn_wrapper", "subjects")

visibility("private")

toolchain_config_info = result_fn_wrapper(_toolchain_config_info)

_COLLECTED_CPP_COMPILE_FILES = [
    # From :compile_config's tool
    "tests/rule_based_toolchain/testdata/bin",
    "tests/rule_based_toolchain/testdata/bin_wrapper",
    # From :compile_feature's args
    "tests/rule_based_toolchain/testdata/file2",
    # From :compile_feature's args' allowlist_include_directories
    "tests/rule_based_toolchain/testdata/subdir2/file_bar",
]

_COLLECTED_C_COMPILE_FILES = _COLLECTED_CPP_COMPILE_FILES + [
    # From :c_compile_args
    "tests/rule_based_toolchain/testdata/file1",
    # From :c_compile_args's allowlist_include_directories
    "tests/rule_based_toolchain/testdata/subdir1/file_foo",
    # From :c_compile_tool's allowlist_include_directories
    "tests/rule_based_toolchain/testdata/subdir3/file_baz",
]

def _expect_that_toolchain(env, expr = None, **kwargs):
    return env.expect.that_value(
        value = toolchain_config_info(label = Label("//:toolchain"), **kwargs),
        expr = expr,
        factory = subjects.result(subjects.ToolchainConfigInfo),
    )

def _missing_tool_map_invalid_test(env, _targets):
    _expect_that_toolchain(
        env,
        tool_map = None,
        expr = "missing_tool_map",
    ).err().contains(
        "tool_map is required",
    )

def _empty_toolchain_valid_test(env, targets):
    _expect_that_toolchain(
        env,
        tool_map = targets.empty_tool_map,  # tool_map is always required.
    ).ok()

def _duplicate_feature_names_invalid_test(env, targets):
    _expect_that_toolchain(
        env,
        known_features = [targets.simple_feature, targets.same_feature_name],
        tool_map = targets.empty_tool_map,
        expr = "duplicate_feature_name",
    ).err().contains_all_of([
        "The feature name simple_feature was defined by",
        targets.same_feature_name.label,
        targets.simple_feature.label,
    ])

    # Overriding a feature gives it the same name. Ensure this isn't blocked.
    _expect_that_toolchain(
        env,
        known_features = [targets.builtin_feature, targets.overrides_feature],
        tool_map = targets.empty_tool_map,
        expr = "override_feature",
    ).ok()

def _feature_config_implies_missing_feature_invalid_test(env, targets):
    _expect_that_toolchain(
        env,
        expr = "feature_with_implies",
        known_features = [targets.simple_feature, targets.implies_simple_feature],
        tool_map = targets.empty_tool_map,
    ).ok()

    _expect_that_toolchain(
        env,
        known_features = [targets.implies_simple_feature],
        tool_map = targets.empty_tool_map,
        expr = "feature_missing_implies",
    ).err().contains(
        "%s implies the feature %s" % (targets.implies_simple_feature.label, targets.simple_feature.label),
    )

def _feature_missing_requirements_invalid_test(env, targets):
    _expect_that_toolchain(
        env,
        known_features = [targets.requires_any_simple_feature, targets.simple_feature],
        tool_map = targets.empty_tool_map,
        expr = "requires_any_simple_has_simple",
    ).ok()
    _expect_that_toolchain(
        env,
        known_features = [targets.requires_any_simple_feature, targets.simple_feature2],
        tool_map = targets.empty_tool_map,
        expr = "requires_any_simple_has_simple2",
    ).ok()
    _expect_that_toolchain(
        env,
        known_features = [targets.requires_any_simple_feature],
        tool_map = targets.empty_tool_map,
        expr = "requires_any_simple_has_none",
    ).err().contains(
        "It is impossible to enable %s" % targets.requires_any_simple_feature.label,
    )

    _expect_that_toolchain(
        env,
        known_features = [targets.requires_all_simple_feature, targets.simple_feature, targets.simple_feature2],
        tool_map = targets.empty_tool_map,
        expr = "requires_all_simple_has_both",
    ).ok()
    _expect_that_toolchain(
        env,
        known_features = [targets.requires_all_simple_feature, targets.simple_feature],
        tool_map = targets.empty_tool_map,
        expr = "requires_all_simple_has_simple",
    ).err().contains(
        "It is impossible to enable %s" % targets.requires_all_simple_feature.label,
    )
    _expect_that_toolchain(
        env,
        known_features = [targets.requires_all_simple_feature, targets.simple_feature2],
        tool_map = targets.empty_tool_map,
        expr = "requires_all_simple_has_simple2",
    ).err().contains(
        "It is impossible to enable %s" % targets.requires_all_simple_feature.label,
    )

def _args_missing_requirements_invalid_test(env, targets):
    _expect_that_toolchain(
        env,
        args = [targets.requires_all_simple_args],
        known_features = [targets.simple_feature, targets.simple_feature2],
        tool_map = targets.empty_tool_map,
        expr = "has_both",
    ).ok()
    _expect_that_toolchain(
        env,
        args = [targets.requires_all_simple_args],
        known_features = [targets.simple_feature],
        tool_map = targets.empty_tool_map,
        expr = "has_only_one",
    ).err().contains(
        "It is impossible to enable %s" % targets.requires_all_simple_args.label,
    )

def _args_requiring_capability_valid_test(env, targets):
    # A cc_args with requires_any_of pointing at a capability should be valid
    # when the tool_map contains a tool that provides that capability.
    _expect_that_toolchain(
        env,
        args = [targets.requires_supports_pic_args],
        tool_map = targets.compile_tool_map,
        expr = "capability_from_tool",
    ).ok()

    # Without a tool providing the capability, it should fail.
    _expect_that_toolchain(
        env,
        args = [targets.requires_supports_pic_args],
        tool_map = targets.empty_tool_map,
        expr = "capability_missing",
    ).err().contains(
        "It is impossible to enable %s" % targets.requires_supports_pic_args.label,
    )

def _expect_feature_order(env, *, expr, expected, **kwargs):
    result = toolchain_config_info(label = Label("//:toolchain"), **kwargs)
    env.expect.that_value(
        value = result,
        expr = expr,
        factory = subjects.result(subjects.ToolchainConfigInfo),
    ).ok()
    if result.ok:
        env.expect.that_collection(
            [ft.name for ft in result.ok.features],
            expr = expr + ".features",
        ).contains_exactly(expected).in_order()

def _feature_order_ignores_enabled_state_test(env, targets):
    # If enabled_features is a subset of known_features, the order is exactly
    # known_features.
    known_features = [targets.order_feature_a, targets.order_feature_b, targets.order_feature_c]
    for expr, enabled_features in [
        ("none_enabled", []),
        ("last_enabled", [targets.order_feature_c]),
        ("enabled_in_other_order", [targets.order_feature_c, targets.order_feature_a]),
        ("all_enabled", known_features),
    ]:
        _expect_feature_order(
            env,
            expr = expr,
            expected = ["order_feature_a", "order_feature_b", "order_feature_c"],
            known_features = known_features,
            enabled_features = enabled_features,
            tool_map = targets.empty_tool_map,
        )

def _feature_order_expands_feature_sets_test(env, targets):
    _expect_feature_order(
        env,
        expr = "feature_set_first",
        expected = ["order_feature_c", "order_feature_a", "order_feature_b"],
        known_features = [
            targets.order_features_c_and_a,
            targets.order_feature_b,
            targets.order_feature_a,
        ],
        tool_map = targets.empty_tool_map,
    )

def _enabled_only_feature_order_test(env, targets):
    # Features only listed in enabled_features come before all known features.
    for expr, known_features, enabled_features, expected in [
        (
            # This is the same order as in earlier versions of rules_cc, which
            # applied all enabled features before all other features.
            "disjoint_lists",
            [targets.order_feature_a, targets.order_feature_c],
            [targets.order_feature_d, targets.order_feature_b],
            ["d", "b", "a", "c"],
        ),
        (
            "overlapping_lists",
            [targets.order_feature_a, targets.order_feature_c, targets.order_feature_e],
            [
                targets.order_feature_e,
                targets.order_feature_d,
                targets.order_feature_a,
                targets.order_feature_b,
            ],
            ["d", "b", "a", "c", "e"],
        ),
        (
            "only_enabled",
            [],
            [targets.order_feature_b, targets.order_feature_a],
            ["b", "a"],
        ),
    ]:
        _expect_feature_order(
            env,
            expr = expr,
            expected = ["order_feature_" + suffix for suffix in expected],
            known_features = known_features,
            enabled_features = enabled_features,
            tool_map = targets.empty_tool_map,
        )

def _builtin_feature_order_test(env, targets):
    _expect_feature_order(
        env,
        expr = "builtin_last",
        expected = ["order_feature_a", "builtin_feature"],
        known_features = [targets.order_feature_a],
        builtin_features = [targets.builtin_feature],
        tool_map = targets.empty_tool_map,
    )

    # A builtin feature that is enabled, but not listed in known_features, is
    # positioned like any other feature only listed in enabled_features.
    _expect_feature_order(
        env,
        expr = "enabled_builtin_feature",
        expected = [
            "builtin_feature",
            "order_feature_b",
            "order_feature_a",
            "order_feature_c",
        ],
        known_features = [targets.order_feature_a, targets.order_feature_c],
        enabled_features = [
            targets.order_feature_a,
            targets.builtin_feature,
            targets.order_feature_b,
        ],
        builtin_features = [targets.builtin_feature],
        tool_map = targets.empty_tool_map,
    )

def _toolchain_config_feature_order_test(env, targets):
    tc = env.expect.that_target(
        targets.feature_order_toolchain_config,
    ).provider(ToolchainConfigInfo)
    legacy = convert_toolchain(tc.actual)
    env.expect.that_collection(
        [(ft.name, ft.enabled) for ft in legacy.features],
        expr = "legacy.features",
    ).contains_exactly([
        ("order_feature_d", True),
        ("order_feature_a", False),
        ("order_feature_b", True),
        ("order_feature_c", False),
        ("implied_by_always_enabled_env_sets", True),
    ]).in_order()

def _toolchain_collects_files_test(env, targets):
    tc = env.expect.that_target(
        targets.collects_files_toolchain_config,
    ).provider(ToolchainConfigInfo)
    tc.files().get(targets.c_compile[ActionTypeInfo]).contains_exactly(_COLLECTED_C_COMPILE_FILES)
    tc.files().get(targets.cpp_compile[ActionTypeInfo]).contains_exactly(_COLLECTED_CPP_COMPILE_FILES)

    legacy = convert_toolchain(tc.actual)
    env.expect.that_collection(legacy.features).contains_exactly([
        legacy_feature(
            name = "simple_feature",
            enabled = True,
            flag_sets = [legacy_flag_set(
                actions = ["c_compile"],
                flag_groups = [
                    legacy_flag_group(flags = ["c_compile_args"]),
                ],
            )],
        ),
        legacy_feature(
            name = "compile_feature",
            enabled = False,
            flag_sets = [legacy_flag_set(
                actions = ["c_compile", "cpp_compile"],
                flag_groups = [
                    legacy_flag_group(flags = ["compile_args"]),
                ],
            )],
        ),
        legacy_feature(
            name = "supports_pic",
            enabled = False,
        ),
        legacy_feature(
            name = "implied_by_always_enabled_env_sets",
            enabled = True,
        ),
    ]).in_order()

    exe = tc.tool_map().some().configs().get(
        targets.c_compile[ActionTypeInfo],
    ).actual.exe
    env.expect.that_collection(legacy.action_configs).contains_exactly([
        legacy_action_config(
            action_name = "c_compile",
            enabled = True,
            tools = [legacy_tool(tool = exe)],
            implies = ["supports_pic"],
            flag_sets = [
                legacy_flag_set(
                    flag_groups = [
                        legacy_flag_group(flags = [
                            "--sysroot=" + path_pattern("tests/rule_based_toolchain/testdata"),
                        ]),
                    ],
                ),
                legacy_flag_set(
                    flag_groups = [
                        legacy_flag_group(flags = ["c_compile_args"]),
                    ],
                ),
            ],
        ),
        legacy_action_config(
            action_name = "cpp_compile",
            enabled = True,
            tools = [legacy_tool(tool = exe)],
            implies = [],
            flag_sets = [
                legacy_flag_set(
                    flag_groups = [
                        legacy_flag_group(flags = [
                            "--sysroot=" + path_pattern("tests/rule_based_toolchain/testdata"),
                        ]),
                    ],
                ),
            ],
        ),
    ]).in_order()

def _tool_env_wires_into_toolchain_test(env, targets):
    tc = env.expect.that_target(targets.tool_env_toolchain_config).provider(ToolchainConfigInfo)
    legacy = convert_toolchain(tc.actual)

    env.expect.that_collection(legacy.features).contains_exactly([
        legacy_feature(
            name = "implied_by_always_enabled_env_sets",
            enabled = True,
            env_sets = [
                legacy_env_set(
                    actions = ["c_compile"],
                    env_entries = [
                        legacy_env_entry(key = "STATIC", value = "value"),
                        legacy_env_entry(key = "TOOL_ENV", value = path_pattern("tests/rule_based_toolchain/testdata/file1")),
                        legacy_env_entry(key = "TOOL_ENV_AGAIN", value = path_pattern("tests/rule_based_toolchain/testdata/file1")),
                    ],
                ),
                legacy_env_set(
                    actions = ["c_compile"],
                    env_entries = [
                        legacy_env_entry(key = "FROM_ARGS", value = "args-env"),
                    ],
                ),
            ],
        ),
    ])

def _legacy_tools_produce_tool_paths_test(env, targets):
    tc = env.expect.that_target(
        targets.toolchain_config_with_legacy_tools,
    ).provider(ToolchainConfigInfo)

    legacy = convert_toolchain(tc.actual)
    env.expect.that_collection(legacy.tool_paths).contains_exactly([
        legacy_tool_path(name = "gcov", path = "/usr/bin/gcov"),
    ])

def _expect_rules_based_cc_toolchain_config(env, cc_toolchain_config):
    if bazel_features.cc.supports_starlarkified_toolchains:
        compiler = cc_toolchain_config.compiler
        target_system_name = cc_toolchain_config.target_system_name
        make_variables = [(m.name, m.value) for m in cc_toolchain_config.make_variables]
        tool_paths = [(t.name, t.path) for t in cc_toolchain_config.tool_paths]
    else:
        compiler = cc_toolchain_config.compiler()
        target_system_name = cc_toolchain_config.target_system_name()
        make_variables = cc_toolchain_config.make_variables()
        tool_paths = cc_toolchain_config.tool_paths()

    env.expect.that_str(compiler).equals("rules-based-compiler")
    env.expect.that_str(target_system_name).equals("rules-based-system")
    env.expect.that_collection(make_variables).contains_exactly([
        ("RULES_BASED_VAR", "rules-based-value"),
    ])
    env.expect.that_collection(tool_paths).contains_exactly([
        ("gcov", "/usr/bin/gcov"),
    ])

def _rules_based_cc_toolchain_returns_cc_toolchain_config_info_test(env, targets):
    if not bazel_features.cc.supports_starlarkified_toolchains:
        return

    env.expect.that_target(targets.rules_based_cc_toolchain).has_provider(CcToolchainConfigInfo)
    _expect_rules_based_cc_toolchain_config(
        env,
        targets.rules_based_cc_toolchain[CcToolchainConfigInfo],
    )

def _rules_based_cc_toolchain_generated_config_has_same_values_test(env, targets):
    if bazel_features.cc.supports_starlarkified_toolchains:
        return

    generated_config = targets.rules_based_cc_toolchain_generated_config
    env.expect.that_target(generated_config).has_provider(CcToolchainConfigInfo)
    _expect_rules_based_cc_toolchain_config(
        env,
        generated_config[CcToolchainConfigInfo],
    )

TARGETS = [
    "//tests/rule_based_toolchain/actions:c_compile",
    "//tests/rule_based_toolchain/actions:cpp_compile",
    ":builtin_feature",
    ":compile_tool_map",
    ":collects_files_toolchain_config",
    ":compile_feature",
    ":c_compile_args",
    ":c_compile_tool_map",
    ":tool_env_toolchain_config",
    ":tool_env_tool_map",
    ":c_compile_env_args",
    ":empty_tool_map",
    ":feature_order_toolchain_config",
    ":implies_simple_feature",
    ":legacy_gcov",
    ":order_feature_a",
    ":order_feature_b",
    ":order_feature_c",
    ":order_feature_d",
    ":order_feature_e",
    ":order_features_c_and_a",
    ":overrides_feature",
    ":requires_any_simple_feature",
    ":requires_all_simple_feature",
    ":requires_all_simple_args",
    ":requires_supports_pic_args",
    ":simple_feature",
    ":simple_feature2",
    ":same_feature_name",
    ":rules_based_cc_toolchain",
    ":toolchain_config_with_legacy_tools",
] + ([
    ":rules_based_cc_toolchain_generated_config",
] if not bazel_features.cc.supports_starlarkified_toolchains else [])

# @unsorted-dict-items
TESTS = {
    "empty_toolchain_valid_test": _empty_toolchain_valid_test,
    "missing_tool_map_invalid_test": _missing_tool_map_invalid_test,
    "duplicate_feature_names_fail_validation_test": _duplicate_feature_names_invalid_test,
    "feature_config_implies_missing_feature_invalid_test": _feature_config_implies_missing_feature_invalid_test,
    "feature_missing_requirements_invalid_test": _feature_missing_requirements_invalid_test,
    "args_missing_requirements_invalid_test": _args_missing_requirements_invalid_test,
    "args_requiring_capability_valid_test": _args_requiring_capability_valid_test,
    "feature_order_ignores_enabled_state_test": _feature_order_ignores_enabled_state_test,
    "feature_order_expands_feature_sets_test": _feature_order_expands_feature_sets_test,
    "enabled_only_feature_order_test": _enabled_only_feature_order_test,
    "builtin_feature_order_test": _builtin_feature_order_test,
    "toolchain_config_feature_order_test": _toolchain_config_feature_order_test,
    "toolchain_collects_files_test": _toolchain_collects_files_test,
    "tool_env_wires_into_toolchain_test": _tool_env_wires_into_toolchain_test,
    "legacy_tools_produce_tool_paths_test": _legacy_tools_produce_tool_paths_test,
    "rules_based_cc_toolchain_returns_cc_toolchain_config_info_test": _rules_based_cc_toolchain_returns_cc_toolchain_config_info_test,
    "rules_based_cc_toolchain_generated_config_has_same_values_test": _rules_based_cc_toolchain_generated_config_has_same_values_test,
}
