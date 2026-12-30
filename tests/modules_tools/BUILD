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

load("//cc:cc_test.bzl", "cc_test")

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

_FEATURES = ["-no_exceptions"]

cc_test(
    name = "generate-modmap_test",
    srcs = ["generate-modmap_test.cc"],
    copts = _COPTS,
    features = _FEATURES,
    deps = [
        "//cc/private/modules_tools:generate-modmap-lib",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "aggregate-ddi_test",
    srcs = ["aggregate-ddi_test.cc"],
    copts = _COPTS,
    features = _FEATURES,
    deps = [
        "//cc/private/modules_tools:aggregate-ddi-lib",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "common_test",
    srcs = ["common_test.cc"],
    copts = _COPTS,
    features = _FEATURES,
    deps = [
        "//cc/private/modules_tools:common",
        "@googletest//:gtest_main",
    ],
)

cc_test(
    name = "json_test",
    srcs = ["json_test.cc"],
    copts = _COPTS,
    features = _FEATURES,
    deps = [
        "//cc/private/modules_tools:common",
        "@googletest//:gtest_main",
    ],
)
