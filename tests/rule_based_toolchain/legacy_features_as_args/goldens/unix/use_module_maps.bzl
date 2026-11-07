# Copyright 2026 The Bazel Authors. All rights reserved.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
"""Expected use_module_maps legacy feature textproto on unix."""

visibility("private")

GOLDEN = """enabled: false
flag_sets {
  actions: "assemble"
  actions: "c++-compile"
  actions: "c++-header-parsing"
  actions: "c++-module-compile"
  actions: "c++-module-deps-scanning"
  actions: "c-compile"
  actions: "clif-match"
  actions: "linkstamp-compile"
  actions: "objc++-compile"
  actions: "objc-compile"
  actions: "preprocess-assemble"
  flag_groups {
    expand_if_available: "dependent_module_map_files"
    flags: "-fmodule-map-file=%{dependent_module_map_files}"
    iterate_over: "dependent_module_map_files"
  }
}
name: "use_module_maps"
requires {
  features: "module_maps"
}
"""
