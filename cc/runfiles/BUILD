load("//cc:cc_library.bzl", "cc_library")

licenses(["notice"])

cc_library(
    name = "runfiles",
    srcs = ["runfiles.cc"],
    hdrs = ["runfiles.h"],
    implementation_deps = [
        ":runfiles_c",
        ":runfiles_c_internal",
    ],
    include_prefix = "rules_cc/cc/runfiles",
    strip_include_prefix = ".",
    # The library has no global state, so it is safe to link it into several
    # cc_shared_libraries that end up in the same process.
    tags = ["LINKABLE_MORE_THAN_ONCE"],
    visibility = ["//visibility:public"],
)

cc_library(
    name = "runfiles_c",
    srcs = ["runfiles_c.c"],
    hdrs = ["runfiles_c.h"],
    implementation_deps = [":runfiles_c_internal"],
    include_prefix = "rules_cc/cc/runfiles",
    strip_include_prefix = ".",
    # Like `:runfiles`, which links this in, the library has no global state.
    tags = ["LINKABLE_MORE_THAN_ONCE"],
    visibility = ["//visibility:public"],
)

cc_library(
    name = "runfiles_c_internal",
    hdrs = ["runfiles_c_internal.h"],
    include_prefix = "rules_cc/cc/runfiles",
    strip_include_prefix = ".",
    visibility = ["//cc/runfiles:__pkg__"],
)

filegroup(
    name = "srcs",
    srcs = glob([
        "*.c",
        "*.cc",
        "*.h",
    ]) + [
        "BUILD",
    ],
    visibility = ["//visibility:public"],
)
