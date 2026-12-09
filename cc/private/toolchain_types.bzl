# Copyright 2026 The Bazel Authors. All rights reserved.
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
"""The C++ toolchain types that aren't aliases.

Depending on the Bazel version, either the types in //cc or those in
@bazel_tools//tools/cpp are aliases (see //cc:BUILD). A toolchain can be looked
up by the actual type no matter which label the rule requested it with, but
by an alias only if the rule used that alias.
"""

load("@bazel_features//:features.bzl", "bazel_features")

visibility("//cc/...")

# Keep in sync with //cc:BUILD.
CC_TOOLCHAIN_TYPE = Label("//cc:toolchain_type") if bazel_features.cc._toolchain_type_in_rules_cc else Label("@bazel_tools//tools/cpp:toolchain_type")
CC_RUNTIMES_TOOLCHAIN_TYPE = Label("//cc:cc_runtimes_toolchain_type") if bazel_features.cc._toolchain_type_in_rules_cc or not bazel_features.cc.cc_common_is_in_rules_cc else Label("@bazel_tools//tools/cpp:cc_runtimes_toolchain_type")
CC_TEST_RUNNER_TOOLCHAIN_TYPE = Label("//cc:test_runner_toolchain_type") if bazel_features.cc._toolchain_type_in_rules_cc else Label("@bazel_tools//tools/cpp:test_runner_toolchain_type")
