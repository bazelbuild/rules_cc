#!/usr/bin/env bash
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

set -euo pipefail

readonly SCRIPT="${TEST_SRCDIR}/${TEST_WORKSPACE}/cc/coverage/collect_cc_coverage.sh"
readonly WORK_DIR="$(mktemp -d "${TEST_TMPDIR:-/tmp}/cc-coverage-args.XXXXXXXX")"
trap 'rm -rf "${WORK_DIR}"' EXIT

mkdir -p "${WORK_DIR}/coverage" "${WORK_DIR}/object files"
readonly OBJECT_WITH_SPACE="${WORK_DIR}/object files/runtime.o"
readonly SECOND_OBJECT="${WORK_DIR}/second.o"
touch "${WORK_DIR}/coverage/coverage.profraw" "${OBJECT_WITH_SPACE}" "${SECOND_OBJECT}"
printf '%s\n' "${OBJECT_WITH_SPACE}" "${SECOND_OBJECT}" > "${WORK_DIR}/runtime_objects_list.txt"
printf '%s\n' "${WORK_DIR}/runtime_objects_list.txt" > "${WORK_DIR}/manifest.txt"

cat > "${WORK_DIR}/llvm-profdata" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$#" -eq 4 && "$1" == merge && "$2" == -output ]]
touch "$3"
EOF

cat > "${WORK_DIR}/llvm-cov" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$@" > "${LLVM_COV_ARGS}"
printf 'TN:\n'
EOF
chmod +x "${WORK_DIR}/llvm-profdata" "${WORK_DIR}/llvm-cov"

COVERAGE_DIR="${WORK_DIR}/coverage" \
COVERAGE_MANIFEST="${WORK_DIR}/manifest.txt" \
GENERATE_LLVM_LCOV=1 \
LLVM_PROFDATA="${WORK_DIR}/llvm-profdata" \
LLVM_COV="${WORK_DIR}/llvm-cov" \
LLVM_COV_ARGS="${WORK_DIR}/llvm-cov.args" \
  bash "${SCRIPT}"

printf '%s\n' \
  export \
  -instr-profile "${WORK_DIR}/coverage/_cc_coverage.dat.data" \
  -format=lcov \
  '-ignore-filename-regex=^/tmp/.+' \
  -object "${OBJECT_WITH_SPACE}" \
  -object "${SECOND_OBJECT}" > "${WORK_DIR}/expected.args"
diff -u "${WORK_DIR}/expected.args" "${WORK_DIR}/llvm-cov.args"

# Check that failures from the coverage tools propagate to the caller.
coverage_dir="${WORK_DIR}/failure-coverage"
root="${WORK_DIR}/root"
manifest="${WORK_DIR}/failure-manifest"
failing_tool="${WORK_DIR}/failing_tool"
mkdir -p "$coverage_dir" "$root"
: > "$manifest"

cat > "$failing_tool" <<'INNER'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then
  echo "gcov (GCC) 8.0.0"
  exit 0
fi
echo "fake coverage tool failed: $1" >&2
exit 1
INNER
chmod +x "$failing_tool"

assert_collection_fails() {
  local expected="$1"
  shift
  local output
  if output="$(env COVERAGE_DIR="$coverage_dir" COVERAGE_MANIFEST="$manifest" \
      "$@" bash "${SCRIPT}" 2>&1)"; then
    echo "Expected coverage collection to fail after $expected failed" >&2
    exit 1
  fi
  if [[ "$output" != *"fake coverage tool failed: $expected"* ]]; then
    echo "Expected $expected failure, got: $output" >&2
    exit 1
  fi
}

touch "$coverage_dir/test.profraw"
assert_collection_fails merge \
    GENERATE_LLVM_LCOV=1 LLVM_PROFDATA="$failing_tool" LLVM_COV=true
assert_collection_fails export \
    GENERATE_LLVM_LCOV=1 LLVM_PROFDATA=true LLVM_COV="$failing_tool"

rm "$coverage_dir/test.profraw"
echo test.gcno > "$manifest"
touch "$root/test.gcno" "$coverage_dir/test.gcda"
assert_collection_fails -i \
    BAZEL_CC_COVERAGE_TOOL=GCOV COVERAGE_GCOV_PATH="$failing_tool" ROOT="$root"
if [[ -L "$coverage_dir/gcov" ]]; then
  echo "The temporary gcov symlink was not removed after failure" >&2
  exit 1
fi

# Check that gcov succeeding without producing output files does not fail
# coverage collection under set -e, and that both .gcov and .gcov.json.gz
# outputs are still collected when produced.
gcov_cwd="${WORK_DIR}/gcov-cwd"
gcov_no_output_coverage="${WORK_DIR}/gcov-no-output-coverage"
gcov_text_coverage="${WORK_DIR}/gcov-text-coverage"
gcov_json_coverage="${WORK_DIR}/gcov-json-coverage"
no_output_gcov="${WORK_DIR}/no_output_gcov"
text_gcov="${WORK_DIR}/text_gcov"
json_gcov="${WORK_DIR}/json_gcov"
mkdir -p "${gcov_cwd}" "${gcov_no_output_coverage}" "${gcov_text_coverage}" "${gcov_json_coverage}"
touch "${gcov_no_output_coverage}/test.gcda" "${gcov_text_coverage}/test.gcda" "${gcov_json_coverage}/test.gcda"

cat > "${no_output_gcov}" <<'INNER'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then
  echo "gcov (GCC) 8.0.0"
  exit 0
fi
exit 0
INNER
chmod +x "${no_output_gcov}"

(
  cd "${gcov_cwd}"
  env COVERAGE_DIR="${gcov_no_output_coverage}" \
      COVERAGE_MANIFEST="${manifest}" \
      BAZEL_CC_COVERAGE_TOOL=GCOV \
      COVERAGE_GCOV_PATH="${no_output_gcov}" \
      ROOT="${root}" \
      bash "${SCRIPT}"
)
if [[ -L "${gcov_no_output_coverage}/gcov" ]]; then
  echo "The temporary gcov symlink was not removed after empty gcov output" >&2
  exit 1
fi

cat > "${text_gcov}" <<'INNER'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then
  echo "gcov (GCC) 8.0.0"
  exit 0
fi
printf 'file:test.cc\n' > test.cc.gcov
INNER
chmod +x "${text_gcov}"

(
  cd "${gcov_cwd}"
  env COVERAGE_DIR="${gcov_text_coverage}" \
      COVERAGE_MANIFEST="${manifest}" \
      BAZEL_CC_COVERAGE_TOOL=GCOV \
      COVERAGE_GCOV_PATH="${text_gcov}" \
      ROOT="${root}" \
      bash "${SCRIPT}"
)
if [[ -e "${gcov_cwd}/test.cc.gcov" ]]; then
  echo "Temporary .gcov file was not removed after collection" >&2
  exit 1
fi
printf 'file:test.cc\n' > "${WORK_DIR}/expected.gcov"
diff -u "${WORK_DIR}/expected.gcov" "${gcov_text_coverage}/_cc_coverage.gcov"

cat > "${json_gcov}" <<'INNER'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then
  echo "gcov (GCC) 9.0.0"
  exit 0
fi
printf 'json-payload\n' > test.cc.gcov.json.gz
INNER
chmod +x "${json_gcov}"

(
  cd "${gcov_cwd}"
  env COVERAGE_DIR="${gcov_json_coverage}" \
      COVERAGE_MANIFEST="${manifest}" \
      BAZEL_CC_COVERAGE_TOOL=GCOV \
      COVERAGE_GCOV_PATH="${json_gcov}" \
      ROOT="${root}" \
      bash "${SCRIPT}"
)
if [[ -e "${gcov_cwd}/test.cc.gcov.json.gz" ]]; then
  echo "Temporary .gcov.json.gz file was not moved after collection" >&2
  exit 1
fi
printf 'json-payload\n' > "${WORK_DIR}/expected.gcov.json.gz"
diff -u "${WORK_DIR}/expected.gcov.json.gz" "${gcov_json_coverage}/test.cc.gcov.json.gz"

# Without any .profraw or .gcda files (e.g. a test that runs no instrumented C++
# code) there is nothing to collect, and the script must succeed even though no
# gcov is configured: COVERAGE_GCOV_PATH is unset here, as it is with a C++
# toolchain that has no gcov.
readonly EMPTY_COVERAGE_DIR="${WORK_DIR}/empty-coverage"
mkdir -p "${EMPTY_COVERAGE_DIR}"
: > "${WORK_DIR}/empty-manifest.txt"

env -u COVERAGE_GCOV_PATH \
COVERAGE_DIR="${EMPTY_COVERAGE_DIR}" \
COVERAGE_MANIFEST="${WORK_DIR}/empty-manifest.txt" \
BAZEL_CC_COVERAGE_TOOL=GCOV \
GENERATE_LLVM_LCOV=1 \
  bash "${SCRIPT}"

if [[ -n "$(ls -A "${EMPTY_COVERAGE_DIR}")" ]]; then
  echo "Expected no coverage output, found:" >&2
  ls -A "${EMPTY_COVERAGE_DIR}" >&2
  exit 1
fi
