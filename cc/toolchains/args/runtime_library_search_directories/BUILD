load("//cc/toolchains:args.bzl", "cc_args")
load("//cc/toolchains:args_list.bzl", "cc_args_list")
load("//cc/toolchains:feature.bzl", "cc_feature")
load("//cc/toolchains:nested_args.bzl", "cc_nested_args")

package(default_visibility = ["//visibility:private"])

cc_feature(
    name = "feature",
    args = [":runtime_library_search_directories"],
    overrides = "//cc/toolchains/features/legacy:runtime_library_search_directories",
    visibility = ["//visibility:public"],
)

cc_args_list(
    name = "runtime_library_search_directories",
    args = [":runtime_library_search_directories_args"],
    visibility = ["//visibility:public"],
)

cc_args(
    name = "runtime_library_search_directories_args",
    actions = ["//cc/toolchains/actions:link_actions"],
    nested = [":search_dir_args"],
    requires_not_none = "//cc/toolchains/variables:runtime_library_search_directories",
)

cc_nested_args(
    name = "search_dir_args",
    args = [
        "-Xlinker",
        "-rpath",
        "-Xlinker",
    ] + select({
        "//cc/settings:apple_constraint": ["@loader_path/{search_path}"],
        "//conditions:default": ["$ORIGIN/{search_path}"],
    }),
    format = {
        "search_path": "//cc/toolchains/variables:runtime_library_search_directories",
    },
    iterate_over = "//cc/toolchains/variables:runtime_library_search_directories",
)

filegroup(
    name = "srcs",
    srcs = ["BUILD"],
    visibility = ["//cc/toolchains/args:__pkg__"],
)
