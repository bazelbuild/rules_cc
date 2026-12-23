load("@bazel_skylib//rules:common_settings.bzl", "string_flag")
load("@rules_testing//lib:util.bzl", "util")
load("//cc/toolchains:args.bzl", "cc_args")
load("//cc/toolchains/impl:variables.bzl", "cc_variable", "types")
load("//tests/rule_based_toolchain:analysis_test_suite.bzl", "analysis_test_suite")
load("//tests/rule_based_toolchain:testing_rules.bzl", "expect_failure_test")
load(":args_test.bzl", "TARGETS", "TESTS")
load(":make_var_provider.bzl", "make_var_provider")

cc_variable(
    name = "some_variable",
    type = types.string,
)

string_flag(
    name = "macos_min_os_flag",
    build_setting_default = "-mmacosx-version-min=12.0",
)

util.helper_target(
    cc_args,
    name = "simple",
    actions = ["//tests/rule_based_toolchain/actions:all_compile"],
    args = [
        "--foo",
        "foo",
    ],
    data = [
        "//tests/rule_based_toolchain/testdata:file1",
        "//tests/rule_based_toolchain/testdata:multiple",
    ],
    env = {"BAR": "bar"},
)

util.helper_target(
    cc_args,
    name = "env_only",
    actions = ["//tests/rule_based_toolchain/actions:all_compile"],
    data = [
        "//tests/rule_based_toolchain/testdata:file1",
        "//tests/rule_based_toolchain/testdata:multiple",
    ],
    env = {"BAR": "bar"},
)

util.helper_target(
    cc_args,
    name = "env_only_requires",
    actions = ["//cc/toolchains/actions:compile_actions"],
    env = {"BAR": "{dependency_file}"},
    format = {"dependency_file": "//cc/toolchains/variables:dependency_file"},
    requires_not_none = "//cc/toolchains/variables:dependency_file",
)

util.helper_target(
    cc_args,
    name = "env_only_requires_void",
    actions = ["//cc/toolchains/actions:cpp_link_executable"],
    env = {"STRIP_DEBUG_SYMBOLS": "1"},
    requires_not_none = "//cc/toolchains/variables:strip_debug_symbols",
)

util.helper_target(
    cc_args,
    name = "iterate_over_optional",
    actions = ["//cc/toolchains/actions:compile_actions"],
    args = ["{user_compile_flags}"],
    format = {"user_compile_flags": "//cc/toolchains/variables:user_compile_flags"},
    iterate_over = "//cc/toolchains/variables:user_compile_flags",
    requires_not_none = "//cc/toolchains/variables:user_compile_flags",
)

[
    util.helper_target(
        cc_args,
        name = variable,
        actions = [
            "//cc/toolchains/actions:cpp20_module_compile",
            "//cc/toolchains/actions:cpp20_module_codegen",
        ],
        args = [flag + "={path}"],
        format = {"path": "//cc/toolchains/variables:" + variable},
        requires_not_none = "//cc/toolchains/variables:" + variable,
    )
    for variable, flag in [
        ("fdo_instrument_path", "-fprofile-generate"),
        ("cs_fdo_instrument_path", "-fcs-profile-generate"),
        ("fdo_profile_path", "-fprofile-use"),
        ("fdo_prefetch_hints_path", "-prefetch-hints-file"),
    ]
]

util.helper_target(
    cc_args,
    name = "propeller_compile_args",
    actions = [
        "//cc/toolchains/actions:c_compile",
        "//cc/toolchains/actions:cpp_compile",
        "//cc/toolchains/actions:lto_backend",
    ],
    args = ["-fbasic-block-sections=list={profile}"],
    format = {"profile": "//cc/toolchains/variables:propeller_optimize_cc_path"},
    requires_not_none = "//cc/toolchains/variables:propeller_optimize_cc_path",
)

util.helper_target(
    cc_args,
    name = "propeller_link_args",
    actions = ["//cc/toolchains/actions:cpp_link_executable"],
    args = ["-Wl,--symbol-ordering-file={profile}"],
    format = {"profile": "//cc/toolchains/variables:propeller_optimize_ld_path"},
    requires_not_none = "//cc/toolchains/variables:propeller_optimize_ld_path",
)

util.helper_target(
    cc_args,
    name = "build_setting_format",
    actions = ["//tests/rule_based_toolchain/actions:all_compile"],
    args = ["{min_os_flag}"],
    env = {"APPLE_MIN_OS": "{min_os_flag}"},
    format = {"min_os_flag": ":macos_min_os_flag"},
)

util.helper_target(
    cc_args,
    name = "with_dir",
    actions = ["//tests/rule_based_toolchain/actions:all_compile"],
    allowlist_include_directories = ["//tests/rule_based_toolchain/testdata:directory"],
    args = ["--secret-builtin-include-dir"],
)

util.helper_target(
    cc_args,
    name = "with_dir_and_data",
    actions = ["//tests/rule_based_toolchain/actions:all_compile"],
    allowlist_include_directories = ["//tests/rule_based_toolchain/testdata:directory"],
    args = ["--secret-builtin-include-dir"],
    data = ["//tests/rule_based_toolchain/testdata:directory"],
)

util.helper_target(
    cc_args,
    name = "good_env_format",
    actions = ["//cc/toolchains/actions:compile_actions"],
    env = {"FOO": "{gcov_gcno_file}"},
    format = {"gcov_gcno_file": "//cc/toolchains/variables:gcov_gcno_file"},
)

util.helper_target(
    cc_args,
    name = "good_env_format_optional",
    actions = ["//cc/toolchains/actions:compile_actions"],
    env = {"FOO": "{dependency_file}"},
    format = {"dependency_file": "//cc/toolchains/variables:dependency_file"},
    requires_not_none = "//cc/toolchains/variables:dependency_file",
)

util.helper_target(
    cc_args,
    name = "bad_env_format_list",
    actions = ["//cc/toolchains/actions:source_compile_actions"],
    env = {"FOO": "{preprocessor_defines}"},
    format = {"preprocessor_defines": "//cc/toolchains/variables:preprocessor_defines"},
    tags = ["manual"],
)

expect_failure_test(
    name = "bad_env_format_list_test",
    failure_message = "format only works on string, file, or directory type variables, but preprocessor_defines has type List[string]",
    target = ":bad_env_format_list",
)

util.helper_target(
    cc_args,
    name = "bad_env_format_optional",
    actions = ["//cc/toolchains/actions:compile_actions"],
    env = {"FOO": "{user_compile_flags}"},
    format = {"user_compile_flags": "//cc/toolchains/variables:user_compile_flags"},
    tags = ["manual"],
)

expect_failure_test(
    name = "bad_env_format_optional_test",
    failure_message = "format only works on string, file, or directory type variables, but user_compile_flags has type List[string]",
    target = ":bad_env_format_optional",
)

util.helper_target(
    cc_args,
    name = "bad_env_format_wrong_action",
    actions = ["//cc/toolchains/actions:compile_actions"],
    env = {"FOO": "{runtime_solib_name}"},
    format = {"runtime_solib_name": "//cc/toolchains/variables:runtime_solib_name"},
    tags = ["manual"],
)

expect_failure_test(
    name = "bad_env_format_wrong_action_test",
    failure_message = "runtime_solib_name is inaccessible from the action",
    target = ":bad_env_format_wrong_action",
)

genrule(
    name = "generated_file",
    outs = ["generated_file.txt"],
    cmd = "echo 'generated content' > $@",
)

util.helper_target(
    cc_args,
    name = "genrule_data_with_env_format",
    actions = ["//tests/rule_based_toolchain/actions:all_compile"],
    data = [":generated_file"],
    env = {"GENERATED_PATH": "{generated_file}"},
    format = {"generated_file": ":generated_file"},
)

util.helper_target(
    cc_args,
    name = "directory_format_in_args",
    actions = ["//tests/rule_based_toolchain/actions:all_compile"],
    args = ["-resource-dir={resource_dir}"],
    data = ["//tests/rule_based_toolchain/testdata:directory"],
    format = {"resource_dir": "//tests/rule_based_toolchain/testdata:directory"},
)

make_var_provider(
    name = "make_vars",
    variables = {
        "MY_PATH": "/usr/local",
        "MY_FLAG": "-DFOO",
    },
)

util.helper_target(
    cc_args,
    name = "with_make_vars",
    actions = ["//tests/rule_based_toolchain/actions:all_compile"],
    args = [
        "--path={MY_PATH}",
        "{MY_FLAG}",
    ],
    toolchains = [":make_vars"],
)

util.helper_target(
    cc_args,
    name = "with_make_vars_env",
    actions = ["//tests/rule_based_toolchain/actions:all_compile"],
    args = ["--foo"],
    env = {"MY_ENV": "{MY_PATH}/bin"},
    toolchains = [":make_vars"],
)

analysis_test_suite(
    name = "test_suite",
    targets = TARGETS,
    tests = TESTS,
)
