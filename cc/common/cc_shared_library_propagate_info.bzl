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
"""CcSharedLibraryPropagateInfo provider."""

CcSharedLibraryPropagateInfo = provider(
    doc = """
    Marker provider instructing `cc_shared_library`'s graph traversal aspect to
    propagate through targets of a rule that does not itself provide `CcInfo`.

    Use this on language-agnostic rules (such as `proto_library`) when
    C++-generating aspects (such as `cc_proto_library` or `upb_*_proto_library`)
    attach to those targets. Keeping this separate from
    `CcSharedLibraryHintInfo` allows those aspects to provide
    `CcSharedLibraryHintInfo` (for custom `owners` or `attributes`) without
    causing a duplicate-provider error.
    """,
    fields = {},
)
