load("@bazel_skylib//rules:build_test.bzl", "build_test")
load("@bazel_skylib//rules:write_file.bzl", "write_file")
load("@rules_testing//lib:util.bzl", "util")
load("//cc:action_names.bzl", "ACTION_NAMES")
load("//cc:cc_binary.bzl", "cc_binary")
load("//cc:cc_static_library.bzl", "cc_static_library")
load("//cc/private/toolchain:unix_cc_toolchain_config.bzl", unix_config = "cc_toolchain_config")  # buildifier: disable=bzl-visibility
load("//cc/private/toolchain:windows_cc_toolchain_config.bzl", windows_config = "cc_toolchain_config")  # buildifier: disable=bzl-visibility
load("//cc/toolchains:actions.bzl", "cc_action_type")
load("//cc/toolchains:args.bzl", "cc_args")
load("//cc/toolchains:feature.bzl", "cc_feature")
load("//cc/toolchains:feature_constraint.bzl", "cc_feature_constraint")
load("//cc/toolchains:feature_set.bzl", "cc_feature_set")
load("//cc/toolchains:legacy_tool.bzl", "cc_legacy_tool")
load("//cc/toolchains:make_variable.bzl", "cc_make_variable")
load("//cc/toolchains:tool.bzl", "cc_tool")
load("//cc/toolchains:tool_map.bzl", "cc_tool_map")
load("//cc/toolchains:toolchain.bzl", "cc_toolchain")
load("//cc/toolchains/args:sysroot.bzl", "cc_sysroot")
load("//cc/toolchains/impl:external_feature.bzl", "cc_external_feature")
load("//cc/toolchains/impl:toolchain_config.bzl", "cc_legacy_file_group", "cc_toolchain_config")
load("//tests/rule_based_toolchain:analysis_test_suite.bzl", "analysis_test_suite")
load(":toolchain_config_test.bzl", "TARGETS", "TESTS", "action_files_tests", "action_toolchain", "strip_binary")

util.helper_target(
    cc_feature_set,
    name = "all_simple_features",
    all_of = [
        ":simple_feature",
        "simple_feature2",
    ],
)

util.helper_target(
    cc_external_feature,
    name = "builtin_feature",
    feature_name = "builtin_feature",
    overridable = True,
)

util.helper_target(
    cc_args,
    name = "c_compile_args",
    actions = ["//tests/rule_based_toolchain/actions:c_compile"],
    allowlist_include_directories = ["//tests/rule_based_toolchain/testdata:subdirectory_1"],
    args = ["c_compile_args"],
    data = [
        "//tests/rule_based_toolchain/testdata:file1",
        "//tests/rule_based_toolchain/testdata:subdirectory_1",
    ],
)

util.helper_target(
    cc_args,
    name = "cpp_compile_args",
    actions = ["//tests/rule_based_toolchain/actions:cpp_compile"],
    args = ["cpp_compile_args"],
    env = {"CPP_COMPILE": "1"},
)

util.helper_target(
    cc_args,
    name = "c_compile_env_args",
    actions = ["//tests/rule_based_toolchain/actions:c_compile"],
    env = {"FROM_ARGS": "args-env"},
)

cc_tool(
    name = "c_compile_tool",
    src = "//tests/rule_based_toolchain/testdata:bin_wrapper",
    allowlist_include_directories = ["//tests/rule_based_toolchain/testdata:subdirectory_3"],
    capabilities = ["//cc/toolchains/capabilities:supports_pic"],
    data = ["//tests/rule_based_toolchain/testdata:subdirectory_3"],
)

cc_sysroot(
    name = "sysroot",
    actions = [
        "//cc/toolchains/actions:cpp_compile_actions",
        "//cc/toolchains/actions:c_compile",
        "//cc/toolchains/actions:link_actions",
        "//tests/rule_based_toolchain/actions:c_compile",
        "//tests/rule_based_toolchain/actions:cpp_compile",
    ],
    data = [],
    sysroot = "//tests/rule_based_toolchain/testdata:directory",
)

util.helper_target(
    cc_toolchain_config,
    name = "collects_files_toolchain_config",
    args = [
        ":sysroot",
        ":c_compile_args",
    ],
    enabled_features = [":simple_feature"],
    known_features = [":compile_feature"],
    tool_map = ":compile_tool_map",
)

util.helper_target(
    cc_legacy_file_group,
    name = "collects_files_c_compile",
    actions = ["//tests/rule_based_toolchain/actions:c_compile"],
    config = ":collects_files_toolchain_config",
)

util.helper_target(
    cc_legacy_file_group,
    name = "collects_files_cpp_compile",
    actions = ["//tests/rule_based_toolchain/actions:cpp_compile"],
    config = ":collects_files_toolchain_config",
)

util.helper_target(
    cc_args,
    name = "compile_args",
    actions = ["//tests/rule_based_toolchain/actions:all_compile"],
    allowlist_include_directories = ["//tests/rule_based_toolchain/testdata:subdirectory_2"],
    args = ["compile_args"],
    data = [
        "//tests/rule_based_toolchain/testdata:file2",
        "//tests/rule_based_toolchain/testdata:subdirectory_2",
    ],
)

util.helper_target(
    cc_tool_map,
    name = "compile_tool_map",
    tools = {
        "//tests/rule_based_toolchain/actions:c_compile": ":c_compile_tool",
        "//tests/rule_based_toolchain/actions:cpp_compile": "//tests/rule_based_toolchain/tool:wrapped_tool",
    },
)

util.helper_target(
    cc_tool_map,
    name = "tool_env_tool_map",
    tools = {
        "//tests/rule_based_toolchain/actions:c_compile": "//tests/rule_based_toolchain/tool:tool_with_env",
    },
)

util.helper_target(
    cc_feature,
    name = "compile_feature",
    args = [":compile_args"],
    feature_name = "compile_feature",
)

util.helper_target(
    cc_tool_map,
    name = "c_compile_tool_map",
    tools = {
        "//tests/rule_based_toolchain/actions:c_compile": "//tests/rule_based_toolchain/tool:wrapped_tool",
    },
)

util.helper_target(
    cc_tool_map,
    name = "empty_tool_map",
    tools = {},
)

util.helper_target(
    cc_feature,
    name = "implies_simple_feature",
    args = [":c_compile_args"],
    feature_name = "implies",
    implies = [":simple_feature"],
)

util.helper_target(
    cc_feature,
    name = "overrides_feature",
    args = [":c_compile_args"],
    overrides = ":builtin_feature",
)

util.helper_target(
    cc_args,
    name = "requires_all_simple_args",
    actions = ["//tests/rule_based_toolchain/actions:c_compile"],
    args = ["--foo"],
    requires_any_of = [":all_simple_features"],
)

util.helper_target(
    cc_args,
    name = "requires_supports_pic_args",
    actions = ["//tests/rule_based_toolchain/actions:c_compile"],
    args = ["--pic"],
    requires_any_of = ["//cc/toolchains/capabilities:supports_pic"],
)

util.helper_target(
    cc_feature,
    name = "requires_all_simple_feature",
    args = [":c_compile_args"],
    feature_name = "requires_any_simple",
    requires_any_of = [":all_simple_features"],
)

util.helper_target(
    cc_feature,
    name = "requires_any_simple_feature",
    args = [":c_compile_args"],
    feature_name = "requires_any_simple",
    requires_any_of = [
        ":simple_feature",
        ":simple_feature2",
    ],
)

util.helper_target(
    cc_feature,
    name = "same_feature_name",
    args = [":c_compile_args"],
    feature_name = "simple_feature",
    visibility = ["//tests/rule_based_toolchain:__subpackages__"],
)

util.helper_target(
    cc_feature,
    name = "simple_feature",
    args = [":c_compile_args"],
    feature_name = "simple_feature",
)

util.helper_target(
    cc_feature,
    name = "simple_feature2",
    args = [":c_compile_args"],
    feature_name = "simple_feature2",
    visibility = ["//tests/rule_based_toolchain:__subpackages__"],
)

util.helper_target(
    cc_toolchain_config,
    name = "tool_env_toolchain_config",
    args = [":c_compile_env_args"],
    tool_map = ":tool_env_tool_map",
)

cc_legacy_tool(
    name = "legacy_gcov",
    path = "/usr/bin/gcov",
    tool_name = "gcov",
)

cc_make_variable(
    name = "rules_based_make_variable",
    value = "rules-based-value",
    variable_name = "RULES_BASED_VAR",
)

util.helper_target(
    cc_toolchain_config,
    name = "toolchain_config_with_legacy_tools",
    legacy_tools = [
        ":legacy_gcov",
    ],
    tool_map = ":empty_tool_map",
)

cc_toolchain(
    name = "rules_based_cc_toolchain",
    compiler = "rules-based-compiler",
    legacy_tools = [
        ":legacy_gcov",
    ],
    make_variables = [":rules_based_make_variable"],
    tags = ["manual"],
    target_system_name = "rules-based-system",
    tool_map = ":empty_tool_map",
)

alias(
    name = "rules_based_cc_toolchain_generated_config",
    actual = ":_rules_based_cc_toolchain_config",
    tags = ["manual"],
)

util.helper_target(
    unix_config,
    name = "legacy_unix_config",
    abi_libc_version = "local",
    abi_version = "local",
    compiler = "gcc",
    cpu = "k8",
    extra_enabled_features = [":simple_feature"],
    extra_known_features = [":builtin_feature"],
    host_system_name = "local",
    target_libc = "local",
    target_system_name = "local",
    tool_paths = {
        "ar": "/usr/bin/ar",
        "gcc": "/usr/bin/cc",
    },
    toolchain_identifier = "legacy_unix",
)

util.helper_target(
    windows_config,
    name = "legacy_windows_config",
    compiler = "msvc-cl",
    cpu = "x64_windows",
    extra_enabled_features = [
        ":builtin_feature",
        ":simple_feature",
    ],
    extra_known_features = [":simple_feature2"],
    toolchain_identifier = "legacy_windows",
)

build_test(
    name = "legacy_external_features_test",
    targets = [
        ":legacy_unix_config",
        ":legacy_windows_config",
    ],
)

analysis_test_suite(
    name = "test_suite",
    targets = TARGETS,
    tests = TESTS,
)

cc_tool_map(
    name = "action_tools",
    tools = {
        "//cc/toolchains/actions:ar_actions": "//tests/rule_based_toolchain/testdata:bin_wrapper",
        "//cc/toolchains/actions:c_compile": "c_compile_tool",
        "//cc/toolchains/actions:link_actions": "//tests/rule_based_toolchain/testdata:bin_wrapper",
        "//cc/toolchains/actions:lto_backend": "//tests/rule_based_toolchain/testdata:bin_wrapper",
        "//cc/toolchains/actions:strip": "//tests/rule_based_toolchain/testdata:bin_wrapper",
        "//cc/toolchains/actions:validate_static_library": "//tests/rule_based_toolchain/testdata:bin_wrapper",
    },
)

cc_action_type(
    name = "other_link_label",
    action_name = ACTION_NAMES.cpp_link_executable,
)

cc_args(
    name = "enabled_args",
    actions = [
        "other_link_label",
        "//cc/toolchains/actions:cpp_link_static_library",
    ],
    args = ["--enabled"],
    data = ["//tests/rule_based_toolchain/testdata:file1"],
    requires_any_of = [
        "simple_feature2",
        "simple_feature",
    ],
)

cc_feature_constraint(
    name = "unless_simple",
    none_of = ["simple_feature"],
)

cc_args(
    name = "disabled_args",
    actions = [
        "//cc/toolchains/actions:cpp_link_executable",
        "//cc/toolchains/actions:cpp_link_static_library",
        "//cc/toolchains/actions:lto_backend",
        "//cc/toolchains/actions:strip",
    ],
    args = ["--disabled"],
    data = ["//tests/rule_based_toolchain/testdata:file2"],
    requires_any_of = ["unless_simple"],
)

cc_args(
    name = "other_action",
    actions = [
        "//cc/toolchains/actions:cpp_link_dynamic_library",
        "//cc/toolchains/actions:lto_backend",
        "//cc/toolchains/actions:strip",
        "//cc/toolchains/actions:validate_static_library",
    ],
    data = ["//tests/rule_based_toolchain/testdata:multiple1"],
)

cc_args(
    name = "feature_inputs",
    actions = ["//cc/toolchains/actions:cpp_link_executable"],
    data = [
        "//tests/rule_based_toolchain/testdata:file1",
        "//tests/rule_based_toolchain/testdata:multiple2",
    ],
    requires_any_of = [
        "simple_feature2",
        "simple_feature",
    ],
)

cc_feature(
    name = "optional_owner",
    args = ["feature_inputs"],
    feature_name = "optional_owner",
)

cc_feature(
    name = "supports_start_end_lib",
    feature_name = "supports_start_end_lib",
)

write_file(
    name = "backend_support",
    out = "backend.txt",
    content = [],
)

action_toolchain(
    name = "action_toolchain",
    args = [
        "enabled_args",
        "disabled_args",
        "other_action",
    ],
    compiler_files_without_includes = "backend_support",
    enabled_features = [
        "implies_simple_feature",
        "supports_start_end_lib",
        "//cc/toolchains/args/thin_lto:feature",
    ],
    known_features = [
        "simple_feature",
        "simple_feature2",
        "optional_owner",
    ],
    tags = ["manual"],
    tool_map = "action_tools",
)

toolchain(
    name = "action_registration",
    toolchain = "action_toolchain",
    toolchain_type = "//cc:toolchain_type",
)

write_file(
    name = "source",
    out = "source.c",
    content = ["int main(void) { return 0; }"],
)

util.helper_target(
    cc_binary,
    name = "link_target",
    srcs = ["source.c"],
)

util.helper_target(
    cc_binary,
    name = "link_with_owner",
    srcs = ["source.c"],
    features = ["optional_owner"],
)

util.helper_target(
    cc_static_library,
    name = "archive_target",
)

util.helper_target(
    strip_binary,
    name = "strip_target",
    src = "source.c",
)

action_files_tests()
