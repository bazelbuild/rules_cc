#
# To use this add the features to your toolchain:
#
# enabled_features = [
#     "@rules_cc//cc/toolchains/args/layering_check:module_maps",
# ],
# known_features = [
#     "@rules_cc//cc/toolchains/args/layering_check:known_features",
# ],
#
# And make sure you have 'module_map' set to a module map file that contains
# all your toolchain and sysroot files:
#
# module_map = ":builtin_module_map",
#

load("//cc/toolchains:actions.bzl", "cc_action_type_set")
load("//cc/toolchains:args.bzl", "cc_args")
load("//cc/toolchains:feature.bzl", "cc_feature")
load("//cc/toolchains:feature_set.bzl", "cc_feature_set")

package(default_visibility = ["//visibility:public"])

cc_feature_set(
    name = "known_features",
    all_of = [
        ":generate_submodules",
        ":layering_check",
        ":module_map_home_cwd",
        ":module_map_without_extern_module",
        ":use_module_maps",
    ],
)

cc_feature(
    name = "generate_submodules",
    feature_name = "generate_submodules",
)

cc_feature(
    name = "module_map_home_cwd",
    feature_name = "module_map_home_cwd",
)

cc_feature(
    name = "module_map_without_extern_module",
    feature_name = "module_map_without_extern_module",
)

cc_feature(
    name = "module_maps",
    feature_name = "module_maps",
)

cc_feature(
    name = "use_module_maps",
    args = [
        ":dependent_module_map_files_args",
    ],
    feature_name = "use_module_maps",
    requires_any_of = [":module_maps"],
)

cc_feature(
    name = "layering_check",
    args = [
        ":layering_check_args",
        ":module_map_file_args",
        ":module_name_args",
    ],
    feature_name = "layering_check",
    implies = [":use_module_maps"],
)

# Source compiles, except C++20 module compiles: there `-fmodule-name` would
# rename the module, so the dependency scan checks their includes instead.
# `source_compile_actions` already leaves out `lto_backend`, whose input is LLVM
# IR, so these flags would only make backend actions that Bazel shares between
# targets conflict, and `cpp_module_codegen`, which doesn't preprocess.
cc_action_type_set(
    name = "layering_check_actions",
    actions = ["//cc/toolchains/actions:source_compile_actions"],
    excludes = ["//cc/toolchains/actions:cpp20_module_compile"],
    visibility = ["//visibility:private"],
)

cc_args(
    name = "layering_check_args",
    actions = [":layering_check_actions"],
    args = [
        "-fmodules-strict-decluse",
        "-Wprivate-header",
    ],
)

cc_args(
    name = "module_name_args",
    actions = [":layering_check_actions"],
    args = select({
        "//cc/settings:apple_constraint": ["-Xclang"],
        "//conditions:default": [],
    }) + ["-fmodule-name={module_name}"],
    format = {
        "module_name": "//cc/toolchains/variables:module_name",
    },
    requires_not_none = "//cc/toolchains/variables:module_name",
)

cc_args(
    name = "module_map_file_args",
    actions = [":layering_check_actions"],
    args = select({
        "//cc/settings:apple_constraint": ["-Xclang"],
        "//conditions:default": [],
    }) + ["-fmodule-map-file={module_map_file}"],
    format = {
        "module_map_file": "//cc/toolchains/variables:module_map_file",
    },
    requires_not_none = "//cc/toolchains/variables:module_map_file",
)

cc_args(
    name = "dependent_module_map_files_args",
    actions = [":layering_check_actions"],
    args = select({
        "//cc/settings:apple_constraint": ["-Xclang"],
        "//conditions:default": [],
    }) + [
        "-fmodule-map-file={dependent_module_map_files}",
    ],
    format = {
        "dependent_module_map_files": "//cc/toolchains/variables:dependent_module_map_files",
    },
    iterate_over = "//cc/toolchains/variables:dependent_module_map_files",
    requires_not_none = "//cc/toolchains/variables:dependent_module_map_files",
)

filegroup(
    name = "srcs",
    srcs = ["BUILD"],
    visibility = ["//cc/toolchains/args:__pkg__"],
)
