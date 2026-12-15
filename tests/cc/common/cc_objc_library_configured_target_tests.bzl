"""Tests for objc_library."""

load("@bazel_features//:features.bzl", "bazel_features")
load("@rules_testing//lib:analysis_test.bzl", "test_suite")
load("@rules_testing//lib:truth.bzl", "matching")
load("@rules_testing//lib:util.bzl", "util")
load("//cc:action_names.bzl", "ACTION_NAMES")
load("//cc:objc_library.bzl", "objc_library")
load("//cc/common:cc_info.bzl", "CcInfo")
load("//tests/cc/testutil:cc_analysis_test.bzl", "cc_analysis_test")
load("//tests/cc/testutil:cc_info_subject.bzl", "cc_info_subject")
load("//tests/cc/testutil/toolchains:features.bzl", "FEATURE_NAMES")

def _test_objc_data_in_runfiles(name, **kwargs):
    util.helper_target(
        objc_library,
        name = name + "_lib_with_data",
        srcs = ["source.m"],
        hdrs = ["header.h"],
        data = ["data_file.txt"],
        target_compatible_with = ["@platforms//os:macos"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_data_in_runfiles_impl,
        target = name + "_lib_with_data",
        with_action_configs = [ACTION_NAMES.objc_compile],
        config_settings = {
            "//command_line_option:platforms": str(Label("//tests/cc/testutil/toolchains:macos_arm64")),
        },
        **kwargs,
    )

def _test_data_in_runfiles_impl(env, target):
    target = env.expect.that_target(target)
    target.runfiles().contains_predicate(matching.str_endswith("/data_file.txt"))
    target.data_runfiles().contains_predicate(matching.str_endswith("/data_file.txt"))
    target.runfiles().not_contains_predicate(matching.str_endswith(".a"))
    target.data_runfiles().not_contains_predicate(matching.str_endswith(".a"))

def _test_arc_output_directories(name, **kwargs):
    util.helper_target(
        objc_library,
        name = name + "_lib",
        srcs = ["arc_source.m"],
        non_arc_srcs = ["non_arc_source.m"],
        target_compatible_with = ["@platforms//os:macos"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_arc_output_directories_impl,
        target = name + "_lib",
        with_action_configs = [ACTION_NAMES.objc_compile],
        config_settings = {
            "//command_line_option:platforms": str(Label("//tests/cc/testutil/toolchains:macos_arm64")),
        },
        **kwargs,
    )

def _test_arc_output_directories_impl(env, target):
    outputs = [file.short_path for file in target[OutputGroupInfo].compilation_outputs.to_list()]
    env.expect.that_collection(outputs).contains_predicate(matching.custom(
        "contains '/arc/'",
        lambda output: "/arc/" in output,
    ))
    env.expect.that_collection(outputs).contains_predicate(matching.custom(
        "contains '/non_arc/'",
        lambda output: "/non_arc/" in output,
    ))

def _test_arc_only_without_non_arc_srcs(name, **kwargs):
    util.helper_target(
        objc_library,
        name = name + "_lib",
        srcs = ["arc_source.m"],
        hdrs = ["header.h"],
        defines = ["PUBLIC_DEFINE=1"],
        local_defines = ["LOCAL_DEFINE=1"],
        target_compatible_with = ["@platforms//os:macos"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_arc_only_without_non_arc_srcs_impl,
        target = name + "_lib",
        config_settings = {
            "//command_line_option:platforms": str(Label("//tests/cc/testutil/toolchains:macos_arm64")),
        },
        with_action_configs = [
            ACTION_NAMES.objc_compile,
            ACTION_NAMES.cpp_link_static_library,
        ],
        test_features = [FEATURE_NAMES.module_maps],
        **kwargs,
    )

def _test_arc_only_without_non_arc_srcs_impl(env, target):
    output_groups = target[OutputGroupInfo]
    outputs = [file.short_path for file in output_groups.compilation_outputs.to_list()]
    env.expect.that_collection(outputs).contains_predicate(matching.custom(
        "contains '/arc/'",
        lambda output: "/arc/" in output,
    ))
    env.expect.that_collection(outputs).not_contains_predicate(matching.custom(
        "contains '/non_arc/'",
        lambda output: "/non_arc/" in output,
    ))

    prereqs = [file.short_path for file in output_groups.compilation_prerequisites_INTERNAL_.to_list()]
    env.expect.that_collection(prereqs).contains_predicate(matching.str_endswith("/header.h"))
    env.expect.that_collection(prereqs).contains_predicate(matching.str_endswith("/arc_source.m"))
    env.expect.that_bool(hasattr(output_groups, "_hidden_top_level_INTERNAL_")).equals(True)

    cc_info_subject.from_target(env, target).linking_context().static_library_files().contains_predicate(
        matching.all(
            matching.file_basename_contains("lib" + target.label.name + "."),
            matching.file_extension_in(["a", "lo"]),
        ),
    )

    compilation_context = target[CcInfo].compilation_context
    headers = [file.short_path for file in compilation_context.headers.to_list()]
    env.expect.that_collection(headers).contains_predicate(matching.str_endswith("/header.h"))
    env.expect.that_collection(compilation_context.defines.to_list()).contains("PUBLIC_DEFINE=1")
    env.expect.that_collection(compilation_context.defines.to_list()).not_contains("LOCAL_DEFINE=1")
    env.expect.that_collection(compilation_context.local_defines.to_list()).is_empty()
    env.expect.that_bool(compilation_context._module_map == None).equals(True)
    env.expect.that_collection(compilation_context._exporting_module_maps.to_list()).has_size(1)

def _test_header_only_without_non_arc_srcs(name, **kwargs):
    util.helper_target(
        objc_library,
        name = name + "_lib",
        hdrs = ["header.h"],
        defines = ["PUBLIC_DEFINE=1"],
        local_defines = ["LOCAL_DEFINE=1"],
        target_compatible_with = ["@platforms//os:macos"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_header_only_without_non_arc_srcs_impl,
        target = name + "_lib",
        config_settings = {
            "//command_line_option:platforms": str(Label("//tests/cc/testutil/toolchains:macos_arm64")),
        },
        with_action_configs = [ACTION_NAMES.objc_compile],
        test_features = [FEATURE_NAMES.module_maps],
        **kwargs,
    )

def _test_header_only_without_non_arc_srcs_impl(env, target):
    output_groups = target[OutputGroupInfo]
    env.expect.that_collection(output_groups.compilation_outputs.to_list()).is_empty()
    env.expect.that_bool(hasattr(output_groups, "_hidden_top_level_INTERNAL_")).equals(True)

    compilation_context = target[CcInfo].compilation_context
    headers = [file.short_path for file in compilation_context.headers.to_list()]
    env.expect.that_collection(headers).contains_predicate(matching.str_endswith("/header.h"))
    env.expect.that_collection(compilation_context.defines.to_list()).contains("PUBLIC_DEFINE=1")
    env.expect.that_collection(compilation_context.defines.to_list()).not_contains("LOCAL_DEFINE=1")
    env.expect.that_collection(compilation_context.local_defines.to_list()).is_empty()
    env.expect.that_bool(compilation_context._module_map == None).equals(True)
    env.expect.that_collection(compilation_context._exporting_module_maps.to_list()).has_size(1)

def cc_objc_library_configured_target_tests(name):
    test_suite(
        name = name,
        tests = [
            _test_arc_only_without_non_arc_srcs,
            _test_arc_output_directories,
            _test_header_only_without_non_arc_srcs,
            _test_objc_data_in_runfiles,
        ] if bazel_features.cc.cc_common_is_in_rules_cc else [],
    )
