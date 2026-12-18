load("//cc/toolchains:args.bzl", "cc_args")
load("//cc/toolchains:feature.bzl", "cc_feature")
load("//cc/toolchains:nested_args.bzl", "cc_nested_args")

cc_feature(
    name = "feature",
    args = [
        ":flags",
        ":module_interface_args",
        ":module_compile_only",
        ":source_file",
    ],
    overrides = "//cc/toolchains/features/legacy:compiler_input_flags",
    visibility = ["//visibility:public"],
)

cc_args(
    name = "flags",
    actions = ["//cc/toolchains/actions:compile_actions_without_header_parsing"],
    nested = [":unless_preprocessing"],
    requires_not_none = "//cc/toolchains/variables:source_file",
)

cc_nested_args(
    name = "unless_preprocessing",
    nested = [":unless_emitting_assembly"],
    requires_none = "//cc/toolchains/variables:output_preprocess_file",
)

cc_nested_args(
    name = "unless_emitting_assembly",
    args = ["-c"],
    requires_none = "//cc/toolchains/variables:output_assembly_file",
)

# A C++20 module interface unit compiles as one whatever its extension. `-x`
# only applies to the inputs after it, so it goes right before the source.
cc_args(
    name = "module_interface_args",
    actions = ["//cc/toolchains/actions:cpp20_module_compile"],
    args = [
        "-x",
        "c++-module",
    ],
    requires_not_none = "//cc/toolchains/variables:source_file",
)

cc_args(
    name = "module_compile_only",
    actions = ["//cc/toolchains/actions:cpp20_module_actions"],
    args = ["-c"],
    requires_not_none = "//cc/toolchains/variables:source_file",
)

cc_args(
    name = "source_file",
    actions = [
        "//cc/toolchains/actions:compile_actions",
        "//cc/toolchains/actions:cpp20_module_actions",
    ],
    args = ["{source_file}"],
    format = {"source_file": "//cc/toolchains/variables:source_file"},
    requires_not_none = "//cc/toolchains/variables:source_file",
)

filegroup(
    name = "srcs",
    srcs = ["BUILD"],
    visibility = ["//cc/toolchains/args:__pkg__"],
)
