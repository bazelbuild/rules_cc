# Copyright 2024 The Bazel Authors. All rights reserved.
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

load("@bazel_skylib//:bzl_library.bzl", "bzl_library")
load("//cc:cc_binary.bzl", "cc_binary")
load("//cc:cc_library.bzl", "cc_library")
load(":defs.bzl", "declare_modules_tools_routing")

package(default_visibility = ["//cc:__subpackages__"])

licenses(["notice"])

_COPTS = select({
    "//cc/compiler:msvc-cl": [
        "/std:c++17",
        "/EHsc",
    ],
    "//cc/compiler:clang-cl": [
        "/std:c++17",
        "/EHsc",
    ],
    "//conditions:default": [
        "-std=c++17",
        "-fexceptions",
    ],
})

_FEATURES = [
    "-cpp_modules",
    "-no_exceptions",
]

cc_library(
    name = "common",
    srcs = ["common/common.cc"],
    hdrs = [
        "common/common.h",
        "common/json.hpp",
    ],
    copts = _COPTS,
    features = _FEATURES,
    visibility = [
        "//cc/private/modules_tools:__pkg__",
        "//tests/modules_tools:__pkg__",
    ],
)

cc_library(
    name = "aggregate-ddi-lib",
    srcs = ["aggregate-ddi/aggregate-ddi.cc"],
    hdrs = ["aggregate-ddi/aggregate-ddi.h"],
    copts = _COPTS,
    features = _FEATURES,
    visibility = [
        "//cc/private/modules_tools:__pkg__",
        "//tests/modules_tools:__pkg__",
    ],
    deps = [":common"],
)

cc_binary(
    name = "aggregate-ddi",
    srcs = ["aggregate-ddi/main.cc"],
    copts = _COPTS,
    features = _FEATURES,
    linkstatic = True,
    visibility = ["//visibility:public"],
    deps = [":aggregate-ddi-lib"],
)

cc_library(
    name = "generate-modmap-lib",
    srcs = ["generate-modmap/generate-modmap.cc"],
    hdrs = ["generate-modmap/generate-modmap.h"],
    copts = _COPTS,
    features = _FEATURES,
    visibility = [
        "//cc/private/modules_tools:__pkg__",
        "//tests/modules_tools:__pkg__",
    ],
    deps = [":common"],
)

cc_binary(
    name = "generate-modmap",
    srcs = ["generate-modmap/main.cc"],
    copts = _COPTS,
    features = _FEATURES,
    linkstatic = True,
    visibility = ["//visibility:public"],
    deps = [":generate-modmap-lib"],
)

declare_modules_tools_routing(
    name = "modules_tools_enabled",
)

bzl_library(
    name = "defs",
    srcs = ["defs.bzl"],
    deps = ["@bazel_features//:features"],
)

filegroup(
    name = "bzl_srcs",
    srcs = glob(["*.bzl"]),
    visibility = ["//cc/private:__pkg__"],
)

filegroup(
    name = "srcs",
    srcs = glob(["**"]),
    visibility = ["//cc/private:__pkg__"],
)
