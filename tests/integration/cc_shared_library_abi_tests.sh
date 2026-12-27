set -euo pipefail

source "$(rlocation rules_cc/tests/test_utils.sh)"
source "$(rlocation rules_cc/tests/unittest.bash)"

function test_cc_library_materialized_as_shared_library() {
  mkdir -p z png app

  cat > z/BUILD << EOF
load("@rules_cc//cc:cc_library.bzl", "cc_library")
load("@rules_cc//cc:cc_shared_library.bzl", "cc_shared_library")
load("@rules_cc//cc:cc_shared_library_abi.bzl", "cc_shared_library_abi")
cc_shared_library_abi(
    name = "z_abi",
    version = "1.3.2",
    version_script = "z.map",
)
cc_library(
    name = "z",
    srcs = ["z.c"],
    hdrs = ["z.h"],
    aspect_hints = [":z_abi"],
    visibility = ["//visibility:public"],
)
cc_shared_library(
    name = "z_csl",
    abi = ":z_abi",
    deps = [":z"],
)
cc_shared_library(
    name = "z_shared",
    library_name = "z",
    version = "1.3.2",
    deps = [":z"],
)
EOF
  cat > z/z.map << EOF
ZLIB_1.2.0 {
  global:
    z_add;
  local:
    *;
};
EOF
  echo "int z_add(int a, int b);" > z/z.h
  cat > z/z.c << EOF
#include "z/z.h"
int z_add(int a, int b) { return a + b; }
EOF

  cat > png/BUILD << EOF
load("@rules_cc//cc:cc_library.bzl", "cc_library")
load("@rules_cc//cc:cc_shared_library_abi.bzl", "cc_shared_library_abi")
cc_shared_library_abi(
    name = "png_abi",
    library_name = "png16",
    soversion = "16",
)
cc_library(
    name = "png",
    srcs = ["png.c"],
    hdrs = ["png.h"],
    aspect_hints = [":png_abi"],
    visibility = ["//visibility:public"],
    deps = ["//z"],
)
EOF
  echo "int png_twice(int a);" > png/png.h
  cat > png/png.c << EOF
#include "png/png.h"
#include "z/z.h"
int png_twice(int a) { return z_add(a, a); }
EOF

  cat > app/BUILD << EOF
load("@rules_cc//cc:cc_binary.bzl", "cc_binary")
cc_binary(
    name = "app",
    srcs = ["main.c"],
    dynamic_deps = ["//png"],
    deps = ["//png"],
)
EOF
  cat > app/main.c << EOF
#include "png/png.h"
int main(void) { return png_twice(21) == 42 ? 0 : 1; }
EOF

  bazel run //app >& "${TEST_log}" || fail "Expected app to run"

  local z_lib="bazel-bin/z/_shared/z/libz.so.1"
  local png_lib="bazel-bin/png/_shared/png/libpng16.so.16"
  local nm_flag="-D"
  local symbol_prefix=""
  if is_darwin; then
    z_lib="bazel-bin/z/_shared/z/libz.1.dylib"
    png_lib="bazel-bin/png/_shared/png/libpng16.16.dylib"
    nm_flag="-g"
    symbol_prefix="_"
  fi
  [[ -f "$z_lib" ]] || fail "$z_lib not found"
  [[ -f "$png_lib" ]] || fail "$png_lib not found"

  if is_darwin; then
    otool -L "$png_lib" | grep -q "@rpath/libz.1.dylib (compatibility version 1.0.0, current version 1.3.2)" \
      || fail "libpng16 doesn't load libz.1.dylib"
  else
    readelf -d "$z_lib" | grep -q "SONAME.*\[libz.so.1\]" || fail "Wrong SONAME of libz"
    readelf -d "$png_lib" | grep -q "NEEDED.*\[libz.so.1\]" || fail "libpng16 doesn't load libz.so.1"
    readelf --dyn-syms "$z_lib" | grep -q "z_add@@ZLIB_1.2.0" || fail "z_add not versioned"
  fi
  nm "$nm_flag" "$png_lib" | grep -q "U ${symbol_prefix}z_add" || fail "z_add not linked dynamically into libpng16"
  nm "$nm_flag" "$png_lib" | grep -q "T ${symbol_prefix}png_twice" || fail "png_twice not exported by libpng16"

  # A cc_shared_library can reuse the ABI, but names the library after itself.
  bazel build //z:z_csl >& "${TEST_log}" || fail "Expected z_csl to build"
  if is_darwin; then
    otool -L bazel-bin/z/libz_csl.1.dylib | grep -q "@rpath/libz_csl.1.dylib (compatibility version 1.0.0, current version 1.3.2)" \
      || fail "Wrong install name of libz_csl"
  else
    readelf -d bazel-bin/z/libz_csl.so.1 | grep -q "SONAME.*\[libz_csl.so.1\]" || fail "Wrong SONAME of libz_csl"
  fi

  # The link name symlink doesn't clash with the cc_library's own lib<name>.so.
  bazel build //z:z_shared --output_groups=+link_name >& "${TEST_log}" || fail "Expected z_shared to build"
  local link_name="bazel-bin/z/_link_name/libz.so"
  local real_name="libz.so.1"
  if is_darwin; then
    link_name="bazel-bin/z/_link_name/libz.dylib"
    real_name="libz.1.dylib"
  fi
  [[ -L "$link_name" ]] || fail "$link_name is not a symlink"
  [[ "$(basename "$(readlink "$link_name")")" == "$real_name" ]] || fail "$link_name doesn't point to $real_name"

  return 0
}

run_suite "Integration tests for cc_library as a shared library"
