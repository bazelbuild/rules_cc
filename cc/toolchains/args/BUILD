load("@bazel_skylib//:bzl_library.bzl", "bzl_library")
load("//cc/toolchains:feature.bzl", "cc_feature")
load("//cc/toolchains:feature_set.bzl", "cc_feature_set")

package(default_visibility = ["//visibility:public"])

# All of these arguments originate from the legacy features defined in Bazel's Java code:
#     https://github.com/bazelbuild/bazel/blob/master/src/main/java/com/google/devtools/build/lib/rules/cpp/CppActionConfigs.java

# This feature replaces the need for action configs to list legacy features
# in `implies` to produce a working toolchain. The full list is the set of
# features that are implied (enabled) by built-in action  config definitions.
# Note that some other legacy features are still hidden and enabled by default,
# and others exist that are NOT enabled at all by default. As args are built
# out, the `implies` entry should be removed and then moved into `args`.
cc_feature_set(
    name = "experimental_replace_legacy_action_config_features",
    all_of = [
        ":backfill_legacy_args",
        "//cc/toolchains/args/sanitize_pwd:feature",
        "//cc/toolchains/args/archiver_flags:feature",
        "//cc/toolchains/args/pic_flags:feature",
        "//cc/toolchains/args/libraries_to_link:feature",
        "//cc/toolchains/args/linker_param_file:feature",
        "//cc/toolchains/args/preprocessor_defines:feature",
        "//cc/toolchains/args/random_seed:feature",
        "//cc/toolchains/args/runtime_library_search_directories:feature",
        "//cc/toolchains/args/shared_flag:feature",
        "//cc/toolchains/args/strip_debug_symbols:feature",
        "//cc/toolchains/args/strip_flags:feature",
        "//cc/toolchains/args/objc_arc_flags:feature",
        "//cc/toolchains/args/soname_flags:feature",
        "//cc/toolchains/args/static_libgcc:feature",
        "//cc/toolchains/args/include_flags:feature",
        "//cc/toolchains/args/fission_flags:feature",
        "//cc/toolchains/args/link_flags:feature",
        "//cc/toolchains/args/linkstamp_flags:feature",
        "//cc/toolchains/args/library_search_directories:feature",
        "//cc/toolchains/args/dependency_file:feature",
        "//cc/toolchains/args/cpp_modules:feature",

        # NOTE: This should come below default flags so user flags can override them
        "//cc/toolchains/args/compile_flags:feature",

        # NOTE: This should come after user compile flags since some flags need to be added before the input file (e.g., -x lang)
        "//cc/toolchains/args/compiler_input_flags:feature",
        "//cc/toolchains/args/compiler_output_flags:feature",
    ],
)

cc_feature(
    name = "backfill_legacy_args",
    feature_name = "experimental_replace_legacy_action_config_features",
    # TODO: Convert remaining items in this list into their actual args.
    implies = [
        "//cc/toolchains/features/legacy:build_interface_libraries",
        "//cc/toolchains/features/legacy:dynamic_library_linker_tool",
    ],
    visibility = ["//visibility:private"],
)

filegroup(
    name = "srcs",
    srcs = glob(["**"]) + [
        "//cc/toolchains/args/archiver_flags:srcs",
        "//cc/toolchains/args/compile_flags:srcs",
        "//cc/toolchains/args/compiler_input_flags:srcs",
        "//cc/toolchains/args/compiler_output_flags:srcs",
        "//cc/toolchains/args/cpp_modules:srcs",
        "//cc/toolchains/args/def_file:srcs",
        "//cc/toolchains/args/dependency_file:srcs",
        "//cc/toolchains/args/external_include_paths:srcs",
        "//cc/toolchains/args/fission_flags:srcs",
        "//cc/toolchains/args/generate_linkmap:srcs",
        "//cc/toolchains/args/include_flags:srcs",
        "//cc/toolchains/args/layering_check:srcs",
        "//cc/toolchains/args/libraries_to_link:srcs",
        "//cc/toolchains/args/library_search_directories:srcs",
        "//cc/toolchains/args/link_flags:srcs",
        "//cc/toolchains/args/linker_param_file:srcs",
        "//cc/toolchains/args/linkstamp_flags:srcs",
        "//cc/toolchains/args/objc_arc_flags:srcs",
        "//cc/toolchains/args/pic_flags:srcs",
        "//cc/toolchains/args/preprocessor_defines:srcs",
        "//cc/toolchains/args/random_seed:srcs",
        "//cc/toolchains/args/runtime_library_search_directories:srcs",
        "//cc/toolchains/args/sanitize_pwd:srcs",
        "//cc/toolchains/args/shared_flag:srcs",
        "//cc/toolchains/args/soname_flags:srcs",
        "//cc/toolchains/args/static_libgcc:srcs",
        "//cc/toolchains/args/strip_debug_symbols:srcs",
        "//cc/toolchains/args/strip_flags:srcs",
        "//cc/toolchains/args/thin_lto:srcs",
        "//cc/toolchains/args/trace:srcs",
    ],
)

bzl_library(
    name = "sysroot",
    srcs = ["sysroot.bzl"],
    deps = [
        "//cc/toolchains:cc_toolchain_info",
        "//cc/toolchains/impl:args",
        "@bazel_skylib//rules/directory:providers",
    ],
)
