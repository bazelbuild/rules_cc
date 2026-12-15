load("//cc/toolchains:args.bzl", "cc_args")
load("//cc/toolchains:feature.bzl", "cc_feature")
load("//cc/toolchains:feature_constraint.bzl", "cc_feature_constraint")
load("//cc/toolchains:feature_set.bzl", "cc_feature_set")
load("//cc/toolchains:mutually_exclusive_category.bzl", "cc_mutually_exclusive_category")

# Add this set to known_features only. Bazel selects the format for each
# coverage build, even when the same compiler supports both formats.
cc_feature_set(
    name = "feature",
    all_of = [
        ":coverage",
        ":coverage_enabled",
        ":coverage_instrumented",
        ":llvm_coverage_map_format",
        ":gcc_coverage_map_format",
    ],
    visibility = ["//visibility:public"],
)

cc_feature(
    name = "coverage",
    overrides = "//cc/toolchains/features/legacy:coverage",
)

cc_feature(
    name = "coverage_enabled",
    overrides = "//cc/toolchains/features/legacy:coverage_enabled",
)

cc_feature(
    name = "coverage_instrumented",
    overrides = "//cc/toolchains/features/legacy:coverage_instrumented",
)

cc_mutually_exclusive_category(name = "profile")

# Older Bazel versions request coverage without coverage_enabled.
cc_feature_constraint(
    name = "legacy_coverage",
    none_of = [":coverage_enabled"],
)

_COMPILE_ACTIONS = [
    "//cc/toolchains/actions:c_compile",
    "//cc/toolchains/actions:cpp_compile",
    "//cc/toolchains/actions:cpp_module_compile",
    "//cc/toolchains/actions:objc_compile",
    "//cc/toolchains/actions:objcpp_compile",
    "//cc/toolchains/actions:preprocess_assemble",
]

# Excluded targets still need to link the runtime for instrumented dependencies.
_INSTRUMENTATION = [
    ":coverage_instrumented",
    ":legacy_coverage",
]

cc_feature(
    name = "llvm_coverage_map_format",
    args = [
        ":llvm_compile_flags",
        ":llvm_link_flags",
    ],
    mutually_exclusive = [":profile"],
    overrides = "//cc/toolchains/features/legacy:llvm_coverage_map_format",
    requires_any_of = [":coverage"],
)

cc_args(
    name = "llvm_compile_flags",
    actions = _COMPILE_ACTIONS,
    args = [
        "-fprofile-instr-generate",
        "-fcoverage-mapping",
    ],
    requires_any_of = _INSTRUMENTATION,
)

cc_args(
    name = "llvm_link_flags",
    actions = ["//cc/toolchains/actions:link_actions"],
    args = ["-fprofile-instr-generate"],
)

cc_feature(
    name = "gcc_coverage_map_format",
    args = [
        ":gcc_compile_flags",
        ":gcc_link_flags",
    ],
    mutually_exclusive = [":profile"],
    overrides = "//cc/toolchains/features/legacy:gcc_coverage_map_format",
    requires_any_of = [":coverage"],
)

cc_args(
    name = "gcc_compile_flags",
    actions = _COMPILE_ACTIONS,
    args = [
        "-fprofile-arcs",
        "-ftest-coverage",
    ],
    requires_any_of = _INSTRUMENTATION,
    requires_not_none = "//cc/toolchains/variables:gcov_gcno_file",
)

cc_args(
    name = "gcc_link_flags",
    actions = ["//cc/toolchains/actions:link_actions"],
    args = ["--coverage"],
)

filegroup(
    name = "srcs",
    srcs = ["BUILD"],
    visibility = ["//cc/toolchains/args:__pkg__"],
)
