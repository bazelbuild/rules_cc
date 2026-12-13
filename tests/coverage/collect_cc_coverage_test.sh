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
#
# Drives a coverage collector through the LLVM lcov route against fake
# llvm-profdata and llvm-cov tools, then checks the arguments it passed and the
# report it wrote. The collector is given as the rlocationpath of either
# collect_cc_coverage.sh or the C++ binary, so the same assertions run against
# both and the port cannot drift from the script it replaces.

# --- begin runfiles.bash initialization v4 ---
# Copy-pasted from the Bazel Bash runfiles library v4.
set -uo pipefail; set +e; f=bazel_tools/tools/bash/runfiles/runfiles.bash; _rf_p=; _rf_a=
if [ -n "${AWK:-}" ] || [ "${RULES_SHELL_RUNFILES_USE_AWK:-}" != 0 ]; then _rf_a=1; fi
_rf_d() { [ -f "$1/$f" ] && _rf_p="$1/$f"; }
_rf_m() { [ -f "$1" ] || return 1; if [ -n "$_rf_a" ]; then \
  _rf_p=$(${AWK:-awk} -v k="$f " 'index($0,k)==1{print substr($0,length(k)+1);m=1;exit}END{exit !m}' < "$1" 2>/dev/null); case $? in 0) return;; 1) return 1;; esac; fi; \
  while IFS= read -r _rf_l || [ -n "$_rf_l" ]; do \
  case "$_rf_l" in "$f "*) _rf_p="${_rf_l#"$f "}"; return;; esac; done < "$1"; return 1; }
_rf_d "${RUNFILES_DIR:-/dev/null}" || _rf_m "${RUNFILES_MANIFEST_FILE:-/dev/null}" || \
  _rf_d "$0.runfiles" || _rf_m "$0.runfiles_manifest" || _rf_m "$0.exe.runfiles_manifest" || \
  { echo>&2 "ERROR: cannot find $f"; exit 1; }
# shellcheck disable=SC1090
. "$_rf_p" || { echo>&2 "ERROR: cannot source $_rf_p"; exit 1; }; f=; unset -f _rf_d _rf_m; unset _rf_l _rf_p _rf_a; set -e
# --- end runfiles.bash initialization v4 ---

set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: $0 <rlocationpath of the collector under test>" >&2
  exit 1
fi
readonly COLLECTOR="$(rlocation "$1")"
if [[ ! -x "${COLLECTOR}" ]]; then
  echo "ERROR: collector '$1' not found or not executable at '${COLLECTOR}'" >&2
  exit 1
fi

readonly WORK_DIR="$(mktemp -d "${TEST_TMPDIR:-/tmp}/cc-coverage-args.XXXXXXXX")"
trap 'rm -rf "${WORK_DIR}"' EXIT

mkdir -p "${WORK_DIR}/coverage" "${WORK_DIR}/object files"
readonly OBJECT_WITH_SPACE="${WORK_DIR}/object files/runtime.o"
readonly SECOND_OBJECT="${WORK_DIR}/second.o"
touch "${WORK_DIR}/coverage/coverage.profraw" "${OBJECT_WITH_SPACE}" "${SECOND_OBJECT}"
printf '%s\n' "${OBJECT_WITH_SPACE}" "${SECOND_OBJECT}" > "${WORK_DIR}/runtime_objects_list.txt"
printf '%s\n' \
  "tests/coverage/lib.c" \
  "${WORK_DIR}/runtime_objects_list.txt" > "${WORK_DIR}/manifest.txt"

cat > "${WORK_DIR}/llvm-profdata" <<'PROFDATA'
#!/usr/bin/env bash
set -euo pipefail
[[ "$#" -eq 4 && "$1" == merge && "$2" == -output ]]
touch "$3"
PROFDATA

# Reports the source the way a sandboxed Linux build does, under
# /proc/self/cwd, which both collectors must reduce to the manifest's form.
cat > "${WORK_DIR}/llvm-cov" <<'LLVMCOV'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$@" > "${LLVM_COV_ARGS}"
printf 'TN:\nSF:/proc/self/cwd/tests/coverage/lib.c\nDA:17,1\nend_of_record\n'
LLVMCOV
chmod +x "${WORK_DIR}/llvm-profdata" "${WORK_DIR}/llvm-cov"

COVERAGE_DIR="${WORK_DIR}/coverage" \
COVERAGE_MANIFEST="${WORK_DIR}/manifest.txt" \
GENERATE_LLVM_LCOV=1 \
LLVM_PROFDATA="${WORK_DIR}/llvm-profdata" \
LLVM_COV="${WORK_DIR}/llvm-cov" \
LLVM_COV_ARGS="${WORK_DIR}/llvm-cov.args" \
  "${COLLECTOR}"

printf '%s\n' \
  export \
  -instr-profile "${WORK_DIR}/coverage/_cc_coverage.dat.data" \
  -format=lcov \
  '-ignore-filename-regex=^/tmp/.+' \
  -object "${OBJECT_WITH_SPACE}" \
  -object "${SECOND_OBJECT}" > "${WORK_DIR}/expected.args"
diff -u "${WORK_DIR}/expected.args" "${WORK_DIR}/llvm-cov.args"

printf 'TN:\nSF:tests/coverage/lib.c\nDA:17,1\nend_of_record\n' > "${WORK_DIR}/expected.dat"
diff -u "${WORK_DIR}/expected.dat" "${WORK_DIR}/coverage/_cc_coverage.dat"
