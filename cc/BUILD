# Copyright 2019 The Bazel Authors. All rights reserved.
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

load("@bazel_features//:features.bzl", "bazel_features")
load("@bazel_skylib//:bzl_library.bzl", "bzl_library")
load("@bazel_skylib//rules:common_settings.bzl", "bool_flag")
load("//cc/toolchains:cc_toolchain_alias.bzl", "cc_toolchain_alias")
load(":starlark_doc_extract_helper.bzl", "starlark_doc_extract_helper")

package(default_visibility = ["//visibility:public"])

licenses(["notice"])

filegroup(
    name = "all_files_for_testing",
    srcs = glob(["**"]) + [
        "//cc/private/rules_impl:srcs",
        "//cc/private/toolchain:srcs",
    ],
)

exports_files([
    "defs.bzl",
    "action_names.bzl",
    "system_library.bzl",
    "cc_binary.bzl",
    "cc_import.bzl",
    "cc_library.bzl",
    "cc_shared_library.bzl",
    "cc_shared_library_abi.bzl",
    "cc_static_library.bzl",
    "cc_test.bzl",
    "objc_import.bzl",
    "objc_library.bzl",
])

# Bazel versions that forward the toolchain types in @bazel_tools//tools/cpp to
# the targets below get the actual types. On all others, these are aliases of
# the types in @bazel_tools, so that both labels always refer to the same type.

# The toolchain type used to distinguish cc toolchains.
# buildifier: disable=no-effect
toolchain_type(
    name = "toolchain_type",
) if bazel_features.cc._toolchain_type_in_rules_cc else alias(
    # buildifier: disable=duplicated-name
    name = "toolchain_type",
    actual = "@bazel_tools//tools/cpp:toolchain_type",
)

# The toolchain type used for cc runtimes.
#
# @bazel_tools//tools/cpp:cc_runtimes_toolchain_type only exists as of Bazel 9,
# so this is a standalone type on older versions. This is safe since only the
# Starlark implementation of the rules, which older versions don't use,
# requests toolchains of this type.
# buildifier: disable=no-effect
toolchain_type(
    name = "cc_runtimes_toolchain_type",
) if bazel_features.cc._toolchain_type_in_rules_cc or not bazel_features.cc.cc_common_is_in_rules_cc else alias(
    # buildifier: disable=duplicated-name
    name = "cc_runtimes_toolchain_type",
    actual = "@bazel_tools//tools/cpp:cc_runtimes_toolchain_type",
)

# The toolchain type used for cc test runners.
# buildifier: disable=no-effect
toolchain_type(
    name = "test_runner_toolchain_type",
) if bazel_features.cc._toolchain_type_in_rules_cc else alias(
    # buildifier: disable=duplicated-name
    name = "test_runner_toolchain_type",
    actual = "@bazel_tools//tools/cpp:test_runner_toolchain_type",
)

filegroup(
    name = "action_names_test_files",
    testonly = True,
    srcs = [
        "BUILD",
        "action_names.bzl",
    ],
)

filegroup(
    name = "bzl_srcs",
    srcs = glob([
        "**/*.bzl",
    ]) + [
        "//cc/private:bzl_srcs",
    ],
)

filegroup(
    name = "srcs",
    testonly = 1,
    srcs = glob([
        "**/*.bzl",
        "**/BUILD",
    ]) + [
        "//cc/common:srcs",
        "//cc/compiler:srcs",
        "//cc/coverage:srcs",  # copybara-uncomment-this-please
        "//cc/private:srcs",
        "//cc/proto:srcs",
        "//cc/runfiles:srcs",  # copybara-uncomment-this-please
        "//cc/settings:srcs",
        "//cc/toolchains:srcs",
        "@bazel_skylib//:test_deps",
    ],
    visibility = ["//visibility:public"],
)

alias(
    name = "bazel_osx_p4deps",
    testonly = 1,
    actual = ":srcs",
    visibility = ["//visibility:public"],
)

# TODO(aiuto): Find a way to strip this rule from the distribution tarball.
filegroup(
    name = "distribution",
    srcs = glob([
        "**",
    ]),
    visibility = [
        "//distro:__pkg__",
    ],
)

alias(
    name = "find_cc_toolchain_bzl",
    actual = ":find_cc_toolchain",
    deprecation = "Use //cc:find_cc_toolchain instead.",
)

alias(
    name = "action_names_bzl",
    actual = ":action_names",
    deprecation = "Use //cc:action_names instead.",
)

alias(
    name = "cc_toolchain_config_lib_bzl",
    actual = ":cc_toolchain_config_lib",
    deprecation = "Use //cc:cc_toolchain_config_lib instead.",
)

alias(
    name = "repositories_bzl",
    actual = ":repositories",
    deprecation = "Use //cc:repositories instead.",
)

bzl_library(
    name = "repositories",
    srcs = ["repositories.bzl"],
    deps = ["//cc/private/toolchain:cc_configure"],
)

alias(
    name = "defs_bzl",
    actual = ":defs",
    deprecation = "Use //cc:defs instead.",
)

bzl_library(
    name = "defs",
    srcs = ["defs.bzl"],
    deps = [
        ":cc_binary",
        ":cc_import",
        ":cc_library",
        ":cc_shared_library",
        ":cc_test",
        ":objc_import",
        ":objc_library",
        "//cc/common:cc_common",
        "//cc/common:cc_info",
        "//cc/common:debug_package_info",
        "//cc/private/rules_impl:failing_cc_proto_library",
        "//cc/toolchains:cc_flags_supplier",
        "//cc/toolchains:cc_toolchain",
        "//cc/toolchains:cc_toolchain_config_info",
        "//cc/toolchains:cc_toolchain_suite",
        "//cc/toolchains:compiler_flag",
        "//cc/toolchains:fdo_prefetch_hints",
        "//cc/toolchains:fdo_profile",
    ],
)

# Compatibility aggregate for the existing bzl_library label.
bzl_library(
    name = "cc_postmark_bzl",
    deps = [
        ":cc_postmark",
        ":cc_postmark_initializers",
    ],
)

alias(
    name = "build_settings_bzl",
    actual = ":build_settings",
    deprecation = "Use //cc:build_settings instead.",
)

bzl_library(
    name = "build_settings",
    srcs = ["build_settings.bzl"],
    deps = ["@bazel_skylib//rules:common_settings"],
)

bool_flag(
    name = "incompatible_disallow_sdk_frameworks_attributes",
    build_setting_default = False,
    scope = "universal",
)

bool_flag(
    name = "incompatible_strip_executable_safely",
    build_setting_default = False,
    scope = "universal",
)

bool_flag(
    name = "incompatible_objc_alwayslink_by_default",
    build_setting_default = False,
    scope = "universal",
)

bool_flag(
    name = "incompatible_builtin_objc_strip_action",
    build_setting_default = True,
    scope = "universal",
)

bzl_library(
    name = "core_rules",
    deprecation = "Use the individual bzl_library targets instead of this one.",
    deps = [
        ":cc_binary",
        ":cc_import",
        ":cc_library",
        ":cc_shared_library",
        ":cc_static_library",
        ":cc_test",
        ":objc_import",
        ":objc_library",
        # Preserves transitive *_impl / cc_postmark / cc_debug_helper exports
        # for legacy internal callers.
        # "//cc/private/rules_impl:core_rules",  # copybara-comment-this-out-please
    ],
)

bzl_library(
    name = "cc_rules_extension_support",
    srcs = ["cc_rules_extension_support.bzl"],
    deps = ["@cc_compatibility_proxy//:proxy_bzl"],  # copybara-uncomment-this-please
)

cc_toolchain_alias(name = "current_cc_toolchain")

# buildifier: disable=unused-variable
# _unused_optional_current_cc_toolchain = """ # copybara-comment-this-out-please
# Use alias, because it doesn't build on Bazel 6.
alias(
    name = "optional_current_cc_toolchain",
    actual = "//cc/private/bazel7:optional_current_cc_toolchain",
)
# """  # copybara-comment-this-out-please

cc_libc_top_alias(name = "current_libc_top")

filegroup(
    name = "for_bazel_tests",
    testonly = 1,
    srcs = [
        "BUILD",
        ":build_settings_bzl",
        ":core_rules",
        ":find_cc_toolchain_bzl",
        # "//devtools/build_cleaner/skylark:bazel_osx_p4deps",  # copybara-comment-this-out-please
        # "@bazel_features//:test_deps",  # copybara-comment-this-out-please
        "//:for_bazel_tests",
        "//cc/common:srcs",
        # "//cc/google:srcs",  # copybara-comment-this-out-please
        "//cc/private:srcs",
        "@bazel_skylib//:test_deps",
        "@com_google_protobuf//bazel/private:for_bazel_tests",
    ],
    visibility = ["//visibility:public"],
)

# unused target to test that we have the right bzl_library graph
starlark_doc_extract_helper(
    name = "defs_doc_extract",
    src = "defs.bzl",
    visibility = ["//visibility:private"],
    deps = [
        ":defs",
    ],
)

bzl_library(
    name = "cc_binary",
    srcs = ["cc_binary.bzl"],
    deps = [
        # "//devtools/build_cleaner/skylark:build_defs_lib",  # copybara-comment-this-out-please
        # "//cc/private/rules_impl:cc_binary",  # copybara-comment-this-out-please
        "@cc_compatibility_proxy//:proxy_bzl",  # copybara-uncomment-this-please
    ],
)

bzl_library(
    name = "cc_import",
    srcs = ["cc_import.bzl"],
    # deps = ["//cc/private/rules_impl:cc_import"],  # copybara-comment-this-out-please
    deps = ["@cc_compatibility_proxy//:proxy_bzl"],  # copybara-uncomment-this-please
)

bzl_library(
    name = "cc_library",
    srcs = ["cc_library.bzl"],
    deps = [
        # "//devtools/build_cleaner/skylark:build_defs_lib",  # copybara-comment-this-out-please
        # "//cc/private/rules_impl:cc_library",  # copybara-comment-this-out-please
        "@cc_compatibility_proxy//:proxy_bzl",  # copybara-uncomment-this-please
    ],
)

bzl_library(
    name = "cc_shared_library",
    srcs = ["cc_shared_library.bzl"],
    # deps = ["//cc/private/rules_impl:cc_shared_library"],  # copybara-comment-this-out-please
    deps = ["@cc_compatibility_proxy//:proxy_bzl"],  # copybara-uncomment-this-please
)

bzl_library(
    name = "cc_shared_library_abi",
    srcs = ["cc_shared_library_abi.bzl"],
    deps = ["//cc/private/rules_impl:shared_library_abi"],
)

bzl_library(
    name = "cc_static_library",
    srcs = ["cc_static_library.bzl"],
    # deps = ["//cc/private/rules_impl:cc_static_library"],  # copybara-comment-this-out-please
    deps = ["@cc_compatibility_proxy//:proxy_bzl"],  # copybara-uncomment-this-please
)

bzl_library(
    name = "cc_test",
    srcs = ["cc_test.bzl"],  # keep
    deps = [
        # "//devtools/build_cleaner/skylark:build_defs_lib",  # copybara-comment-this-out-please
        # "//cc/private/rules_impl:cc_test",  # copybara-comment-this-out-please
        "@cc_compatibility_proxy//:proxy_bzl",  # copybara-uncomment-this-please
    ],
)

bzl_library(
    name = "extensions",
    srcs = ["extensions.bzl"],
    deps = [
        "//cc/private/toolchain:cc_configure",
        "@bazel_features//:features",
        "@bazel_features//private:bzl_files",  # copybara-uncomment-this-please
    ],
)

bzl_library(
    name = "find_cc_toolchain",
    srcs = ["find_cc_toolchain.bzl"],
    deps = [
        ":use_cc_toolchain",
        "//cc/common:cc_common",
    ],
)

bzl_library(
    name = "objc_import",
    srcs = ["objc_import.bzl"],
    # deps = ["//cc/private/rules_impl:objc_import"],  # copybara-comment-this-out-please
    deps = ["@cc_compatibility_proxy//:proxy_bzl"],  # copybara-uncomment-this-please
)

bzl_library(
    name = "objc_library",
    srcs = ["objc_library.bzl"],
    deps = [
        # "//devtools/build_cleaner/skylark:build_defs_lib",  # copybara-comment-this-out-please
        # "//cc/private/rules_impl:objc_library",  # copybara-comment-this-out-please
        # "//cc/private/rules_impl:objc_semantics",  # copybara-comment-this-out-please
        "@cc_compatibility_proxy//:proxy_bzl",  # copybara-uncomment-this-please
    ],
)

bzl_library(
    name = "toolchain_utils",
    srcs = ["toolchain_utils.bzl"],
    deps = [":find_cc_toolchain"],
)

bzl_library(
    name = "action_names",
    srcs = ["action_names.bzl"],
)

bzl_library(
    name = "cc_postmark",
    srcs = ["cc_postmark.bzl"],
)

bzl_library(
    name = "cc_postmark_initializers",
    srcs = ["cc_postmark_initializers.bzl"],
)

bzl_library(
    name = "cc_toolchain_config_lib",
    srcs = ["cc_toolchain_config_lib.bzl"],
)

bzl_library(
    name = "starlark_doc_extract_helper",
    srcs = ["starlark_doc_extract_helper.bzl"],
)

bzl_library(
    name = "system_library",
    srcs = ["system_library.bzl"],
)

bzl_library(
    name = "use_cc_toolchain",
    srcs = ["use_cc_toolchain.bzl"],
    deps = ["//cc/private:toolchain_types"],
)
