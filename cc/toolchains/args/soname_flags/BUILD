load("//cc/toolchains:args.bzl", "cc_args")
load("//cc/toolchains:feature.bzl", "cc_feature")

cc_feature(
    name = "feature",
    args = select({
        "//cc/settings:apple_constraint": [":apple_set_install_name"],
        "@platforms//os:linux": [":set_soname"],
        "//conditions:default": [],
    }),
    feature_name = "set_soname",  # Feature name is important and read by rules_cc
    visibility = ["//visibility:public"],
)

cc_args(
    name = "apple_set_install_name",
    actions = ["//cc/toolchains/actions:dynamic_library_link_actions"],
    args = [
        "-Xlinker",
        "-install_name",
        "-Xlinker",
        "@rpath/{runtime_solib_name}",
    ],
    format = {"runtime_solib_name": "//cc/toolchains/variables:runtime_solib_name"},
    requires_not_none = "//cc/toolchains/variables:runtime_solib_name",
    target_compatible_with = ["//cc/settings:apple_constraint"],
)

alias(
    name = "set_soname_feature",
    actual = ":feature",
    deprecation = "This alias is deprecated. Use :feature instead.",
    visibility = ["//visibility:public"],
)

cc_args(
    name = "set_soname",
    actions = ["//cc/toolchains/actions:dynamic_library_link_actions"],
    args = [
        "-Xlinker",
        "-soname",
        "-Xlinker",
        "{runtime_solib_name}",
    ],
    format = {"runtime_solib_name": "//cc/toolchains/variables:runtime_solib_name"},
    requires_not_none = "//cc/toolchains/variables:runtime_solib_name",
    target_compatible_with = ["@platforms//os:linux"],
    visibility = ["//visibility:public"],
)

filegroup(
    name = "srcs",
    srcs = ["BUILD"],
    visibility = ["//cc/toolchains/args:__pkg__"],
)
