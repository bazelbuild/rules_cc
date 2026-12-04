load("//cc/toolchains:args.bzl", "cc_args")
load("//cc/toolchains:args_list.bzl", "cc_args_list")
load("//cc/toolchains:feature.bzl", "cc_feature")
load("//cc/toolchains:feature_constraint.bzl", "cc_feature_constraint")
load("//cc/toolchains:nested_args.bzl", "cc_nested_args")
load("//cc/toolchains/args/libraries_to_link/private:library_link_args.bzl", "library_link_args")

package(default_visibility = ["//visibility:private"])

cc_feature(
    name = "feature",
    args = [":libraries_to_link"],
    overrides = "//cc/toolchains/features/legacy:libraries_to_link",
    visibility = ["//visibility:public"],
)

cc_args_list(
    name = "libraries_to_link",
    args = [
        ":thinlto_param_file",
        ":libraries_to_link_with_start_end_lib",
        ":libraries_to_link_without_start_end_lib",
    ],
    visibility = ["//visibility:public"],
)

cc_args(
    name = "thinlto_param_file",
    actions = ["//cc/toolchains/actions:link_actions"],
    args = ["-Wl,@{param_file}"],
    format = {
        "param_file": "//cc/toolchains/variables:thinlto_param_file",
    },
    requires_not_none = "//cc/toolchains/variables:thinlto_param_file",
)

# Object file groups are wrapped in --start-lib/--end-lib only if the linker supports these options.
cc_args(
    name = "libraries_to_link_with_start_end_lib",
    actions = ["//cc/toolchains/actions:link_actions"],
    nested = [":iterate_over_libraries_to_link_with_start_end_lib"],
    requires_any_of = ["//cc/toolchains/capabilities:supports_start_end_lib"],
    requires_not_none = "//cc/toolchains/variables:libraries_to_link",
)

cc_args(
    name = "libraries_to_link_without_start_end_lib",
    actions = ["//cc/toolchains/actions:link_actions"],
    nested = [":iterate_over_libraries_to_link"],
    requires_any_of = [":no_start_end_lib"],
    requires_not_none = "//cc/toolchains/variables:libraries_to_link",
)

cc_feature_constraint(
    name = "no_start_end_lib",
    none_of = ["//cc/toolchains/capabilities:supports_start_end_lib"],
)

cc_nested_args(
    name = "iterate_over_libraries_to_link_with_start_end_lib",
    iterate_over = "//cc/toolchains/variables:libraries_to_link",
    nested = [
        ":optional_object_file_group_start",
        ":single_library_args",
        ":optional_object_file_group_end",
    ],
)

cc_nested_args(
    name = "iterate_over_libraries_to_link",
    iterate_over = "//cc/toolchains/variables:libraries_to_link",
    nested = [":single_library_args"],
)

cc_nested_args(
    name = "optional_object_file_group_start",
    nested = [":start_lib_arg"],
    requires_equal = "//cc/toolchains/variables:libraries_to_link.type",
    requires_equal_value = "object_file_group",
)

cc_nested_args(
    name = "start_lib_arg",
    args = select({
        "@platforms//os:windows": ["-Wl,/start-lib"],
        "//conditions:default": ["-Wl,--start-lib"],
    }),
    requires_false = "//cc/toolchains/variables:libraries_to_link.is_whole_archive",
)

cc_nested_args(
    name = "optional_object_file_group_end",
    nested = [":end_lib_arg"],
    requires_equal = "//cc/toolchains/variables:libraries_to_link.type",
    requires_equal_value = "object_file_group",
)

cc_nested_args(
    name = "end_lib_arg",
    args = select({
        "@platforms//os:windows": ["-Wl,/end-lib"],
        "//conditions:default": ["-Wl,--end-lib"],
    }),
    requires_false = "//cc/toolchains/variables:libraries_to_link.is_whole_archive",
)

cc_nested_args(
    name = "single_library_args",
    nested = select({
        "//cc/settings:apple_constraint": [],
        "//conditions:default": [":optional_whole_archive_start"],
    }) + [
        ":optional_object_file_group",
        ":optional_object_file",
        ":optional_interface_library",
        ":optional_static_library",
        ":optional_dynamic_library",
    ] + select({
        # Apple platforms have a minor nuance where they use the path to the library instead of `-l:{library_name}`.
        "//cc/settings:apple_constraint": [":apple_optional_versioned_dynamic_library"],
        "//conditions:default": [":generic_optional_versioned_dynamic_library"],
    }) + select({
        "//cc/settings:apple_constraint": [],
        "//conditions:default": [":optional_whole_archive_end"],
    }),
)

cc_nested_args(
    name = "optional_whole_archive_start",
    nested = [":whole_archive_start_arg"],
    requires_true = "//cc/toolchains/variables:libraries_to_link.is_whole_archive",
)

cc_nested_args(
    name = "whole_archive_start_arg",
    args = ["-Wl,-whole-archive"],
    requires_equal = "//cc/toolchains/variables:libraries_to_link.type",
    requires_equal_value = "static_library",
)

cc_nested_args(
    name = "optional_whole_archive_end",
    nested = [":whole_archive_end_arg"],
    requires_true = "//cc/toolchains/variables:libraries_to_link.is_whole_archive",
)

cc_nested_args(
    name = "whole_archive_end_arg",
    args = ["-Wl,-no-whole-archive"],
    requires_equal = "//cc/toolchains/variables:libraries_to_link.type",
    requires_equal_value = "static_library",
)

library_link_args(
    name = "optional_object_file_group",
    from_variable = "//cc/toolchains/variables:libraries_to_link.object_files",
    iterate_over_variable = True,
    library_type = "object_file_group",
)

library_link_args(
    name = "optional_object_file",
    from_variable = "//cc/toolchains/variables:libraries_to_link.name",
    library_type = "object_file",
)

library_link_args(
    name = "optional_interface_library",
    from_variable = "//cc/toolchains/variables:libraries_to_link.name",
    library_type = "interface_library",
)

library_link_args(
    name = "optional_static_library",
    from_variable = "//cc/toolchains/variables:libraries_to_link.name",
    library_type = "static_library",
)

cc_nested_args(
    name = "optional_dynamic_library",
    args = ["-l{library}"],
    format = {
        "library": "//cc/toolchains/variables:libraries_to_link.name",
    },
    requires_equal = "//cc/toolchains/variables:libraries_to_link.type",
    requires_equal_value = "dynamic_library",
)

cc_nested_args(
    name = "generic_optional_versioned_dynamic_library",
    args = ["-l:{library_name}"],
    format = {
        "library_name": "//cc/toolchains/variables:libraries_to_link.name",
    },
    requires_equal = "//cc/toolchains/variables:libraries_to_link.type",
    requires_equal_value = "versioned_dynamic_library",
)

cc_nested_args(
    name = "apple_optional_versioned_dynamic_library",
    args = ["{library_path}"],
    format = {
        "library_path": "//cc/toolchains/variables:libraries_to_link.path",
    },
    requires_equal = "//cc/toolchains/variables:libraries_to_link.type",
    requires_equal_value = "versioned_dynamic_library",
)

filegroup(
    name = "srcs",
    srcs = [
        "BUILD",
        "//cc/toolchains/args/libraries_to_link/private:srcs",
    ],
    visibility = ["//cc/toolchains/args:__pkg__"],
)
