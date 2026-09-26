// Copyright 2026 The Bazel Authors. All rights reserved.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//    http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

/// @file collect_cc_coverage.cc
/// @brief Collects code coverage data for C++ sources after a test has run.
///
/// Bazel's test runner invokes this program once the test exits and expects
/// the report under @c COVERAGE_DIR. It runs on Linux, macOS, and Windows.
///
/// The following environment variables are consumed:
///  - @c COVERAGE_DIR           Directory the test wrote its raw coverage
///                              data to, and where the report is assembled.
///  - @c COVERAGE_MANIFEST      Location of the instrumented file manifest.
///  - @c COVERAGE_GCOV_PATH     Location of @c gcov (set by the TestRunner).
///  - @c COVERAGE_GCOV_OPTIONS  Additional options to pass to @c gcov.
///  - @c ROOT                   Directory from which coverage collection was
///                              invoked (contains @c .gcno files).
///  - @c VERBOSE_COVERAGE       Print debug information when non-empty.
///  - @c LLVM_PROFDATA          Path to @c llvm-profdata.
///  - @c LLVM_COV               Path to @c llvm-cov.
///  - @c GENERATE_LLVM_LCOV     When @c "1", emit lcov instead of profdata.
///  - @c BAZEL_CC_COVERAGE_TOOL The coverage tool to dispatch to. Defaults to
///                              @c GCOV; overridden to @c LLVM_LCOV or
///                              @c PROFDATA when @c *.profraw files are found.

#include <iostream>
#include <string>

#include "cc/coverage/coverage_utils.h"

namespace cov = bazel_coverage;

int main() {
  cov::SetVerbose(cov::HasEnv("VERBOSE_COVERAGE"));

  std::string coverage_dir = cov::RequireEnv("COVERAGE_DIR");

  // LLVM coverage data takes precedence over the configured tool.
  std::string tool = cov::GetEnvOr("BAZEL_CC_COVERAGE_TOOL", "GCOV");
  if (cov::UsesLlvm(coverage_dir)) {
    tool = cov::GetEnvOr("GENERATE_LLVM_LCOV", "") == "1" ? "LLVM_LCOV"
                                                          : "PROFDATA";
  }

  if (cov::HasEnv("VERBOSE_COVERAGE")) {
    // Make a run that produced nothing diagnosable from test.log alone.
    static const char* const kVars[] = {
        "COVERAGE_MANIFEST",  "COVERAGE_GCOV_PATH", "COVERAGE_GCOV_OPTIONS",
        "GENERATE_LLVM_LCOV", "LLVM_COV",           "LLVM_PROFDATA",
        "BAZEL_CC_COVERAGE_TOOL", "ROOT"};
    std::cerr << "collect_cc_coverage: environment\n";
    for (size_t i = 0; i < sizeof(kVars) / sizeof(kVars[0]); ++i) {
      std::cerr << "  " << kVars[i] << '='
                << (cov::HasEnv(kVars[i]) ? cov::GetEnvOr(kVars[i], "")
                                          : "<unset>")
                << '\n';
    }
    std::cerr << "collect_cc_coverage: using " << tool << '\n';
  }

  if (tool == "GCOV") {
    return cov::GcovCoverage(coverage_dir,
                             cov::JoinPath(coverage_dir, "_cc_coverage.gcov"));
  }
  if (tool == "PROFDATA") {
    return cov::LlvmCoverageProfdata(
        coverage_dir, cov::JoinPath(coverage_dir, "_cc_coverage.profdata"));
  }
  if (tool == "LLVM_LCOV") {
    return cov::LlvmCoverageLcov(
        coverage_dir, cov::JoinPath(coverage_dir, "_cc_coverage.dat"));
  }

  std::cerr << "Coverage tool " << tool << " not supported\n";
  return 1;
}
