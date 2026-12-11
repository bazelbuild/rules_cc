load("@bazel_skylib//rules:build_test.bzl", "build_test")
load("@rules_testing//lib:util.bzl", "util")
load("//cc/private/toolchain:unix_cc_toolchain_config.bzl", unix_config = "cc_toolchain_config")  # buildifier: disable=bzl-visibility
load("//cc/private/toolchain:windows_cc_toolchain_config.bzl", windows_config = "cc_toolchain_config")  # buildifier: disable=bzl-visibility
load("//cc/toolchains:args.bzl", "cc_args")
load("//cc/toolchains:args_list.bzl", "cc_args_list")
load("//cc/toolchains:feature.bzl", "cc_feature")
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
load(":toolchain_config_test.bzl", "TARGETS", "TESTS")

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

cc_tool_map(
    name = "sysroot_tool_map",
    tools = {
        "//cc/toolchains/actions:c_compile": "//tests/rule_based_toolchain/testdata:bin_wrapper",
    },
)

cc_toolchain(
    name = "rules_based_cc_toolchain",
    args = [":subdirectory_sysroot"],
    compiler = "rules-based-compiler",
    legacy_tools = [
        ":legacy_gcov",
    ],
    make_variables = [":rules_based_make_variable"],
    sysroot_path = "",
    tags = ["manual"],
    target_system_name = "rules-based-system",
    tool_map = ":sysroot_tool_map",
)

cc_toolchain(
    name = "rules_based_cc_toolchain_without_sysroot",
    tags = ["manual"],
    tool_map = ":empty_tool_map",
)

cc_toolchain(
    name = "rules_based_cc_toolchain_sysroot_path",
    sysroot_path = "/opt/sysroot",
    tags = ["manual"],
    tool_map = ":empty_tool_map",
)

cc_toolchain(
    name = "rules_based_cc_toolchain_relative_sysroot_path",
    args = [":nested_sysroot_args"],
    sysroot_path = "external/sdk/sysroot",
    tags = ["manual"],
    tool_map = ":empty_tool_map",
)

cc_sysroot(
    name = "subdirectory_sysroot",
    args = ["--extra"],
    env = {"SYSROOT": "{sysroot}"},
    sysroot = "//tests/rule_based_toolchain/testdata:subdirectory_1",
)

cc_args_list(
    name = "sysroot_args",
    args = [":subdirectory_sysroot"],
)

cc_args_list(
    name = "nested_sysroot_args",
    args = [":sysroot_args"],
)

cc_feature(
    name = "sysroot_feature",
    args = [":nested_sysroot_args"],
    feature_name = "sysroot_feature",
)

cc_feature_set(
    name = "sysroot_feature_set",
    all_of = [":sysroot_feature"],
)

cc_toolchain(
    name = "rules_based_cc_toolchain_sysroot_args_list",
    args = [":nested_sysroot_args"],
    tags = ["manual"],
    tool_map = ":empty_tool_map",
)

cc_toolchain(
    name = "rules_based_cc_toolchain_sysroot_feature",
    known_features = [":sysroot_feature_set"],
    tags = ["manual"],
    tool_map = ":empty_tool_map",
)

cc_toolchain(
    name = "rules_based_cc_toolchain_sysroot_path_overrides_features",
    args = [":sysroot"],
    known_features = [":sysroot_feature_set"],
    sysroot_path = "/override/sysroot",
    tags = ["manual"],
    tool_map = ":sysroot_tool_map",
)

cc_toolchain(
    name = "rules_based_cc_toolchain_sysroot_without_data",
    args = [":sysroot"],
    tags = ["manual"],
    tool_map = ":sysroot_tool_map",
)

cc_sysroot(
    name = "sysroot_with_custom_data",
    data = ["//tests/rule_based_toolchain/testdata:file2"],
    sysroot = "//tests/rule_based_toolchain/testdata:subdirectory_1",
)

cc_toolchain(
    name = "rules_based_cc_toolchain_sysroot_with_custom_data",
    args = [":sysroot_with_custom_data"],
    tags = ["manual"],
    tool_map = ":sysroot_tool_map",
)

cc_toolchain(
    name = "rules_based_cc_toolchain_sysroot_path_overrides_args",
    args = [":subdirectory_sysroot"],
    sysroot_path = "/override/sysroot",
    tags = ["manual"],
    tool_map = ":sysroot_tool_map",
)

cc_toolchain(
    name = "rules_based_cc_toolchain_sysroot_enabled_feature",
    enabled_features = [":sysroot_feature_set"],
    tags = ["manual"],
    tool_map = ":sysroot_tool_map",
)

cc_toolchain(
    name = "rules_based_cc_toolchain_repeated_sysroot",
    args = [
        ":subdirectory_sysroot",
        ":sysroot_with_custom_data",
    ],
    enabled_features = [":sysroot_feature_set"],
    tags = ["manual"],
    tool_map = ":sysroot_tool_map",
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
