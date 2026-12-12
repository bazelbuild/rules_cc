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
"""Provides necessary tools to inject rules-based features to legacy toolchains"""

load("//cc/toolchains:cc_toolchain_info.bzl", _FeatureInfo = "FeatureInfo", _FeatureSetInfo = "FeatureSetInfo")
load("//cc/toolchains/impl:legacy_converter.bzl", _convert_feature = "convert_feature")

convert_feature = _convert_feature
FeatureInfo = _FeatureInfo
FeatureSetInfo = _FeatureSetInfo

# Accepted providers for attributes that inject rules-based features. Both
# `cc_feature` and `cc_feature_set` targets may be listed.
INJECTED_FEATURE_PROVIDERS = [[FeatureInfo], [FeatureSetInfo]]

def _collect_features(targets):
    features = {}
    for target in targets:
        if _FeatureSetInfo in target:
            for feature in target[_FeatureSetInfo].features.to_list():
                features[feature.label] = feature
        else:
            feature = target[_FeatureInfo]
            features[feature.label] = feature
    return features

def convert_extra_features(*, enabled, known):
    """Returns legacy feature definitions for the injected feature targets.

    Args:
      enabled: `cc_feature` or `cc_feature_set` targets whose definitions
        should be enabled.
      known: Additional `cc_feature` or `cc_feature_set` targets whose
        definitions should be available.

    Returns:
      The converted definitions, enabled ones first, with duplicates removed.
      External feature targets refer to definitions supplied elsewhere, so they
      do not contribute a definition here.
    """
    enabled_features = _collect_features(enabled)
    all_features = dict(enabled_features)
    for label, feature in _collect_features(known).items():
        all_features.setdefault(label, feature)

    features = []
    for label, feature in all_features.items():
        converted = _convert_feature(feature, enabled = label in enabled_features)
        if converted != None:
            features.append(converted)
    return features
