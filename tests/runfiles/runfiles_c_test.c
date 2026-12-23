// Copyright 2018 The Bazel Authors. All rights reserved.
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

// The example from docs/runfiles.md, compiled as C and run against a real
// `data` dependency. runfiles_c_test.cc covers the rest of the C API.

#include "rules_cc/cc/runfiles/runfiles_c.h"

#include <stdio.h>
#include <string.h>

int main(int argc, char** argv) {
  if (argc != 2) {
    fprintf(stderr, "usage: %s <rlocationpath>\n", argv[0]);
    return 1;
  }

  char err[256];
  rf_runfiles* rf = rf_create_from_env(/*alloc=*/NULL, argv[0],
                                       SOURCE_REPOSITORY, err, sizeof(err));
  if (!rf) {
    fprintf(stderr, "%s\n", err);
    return 1;
  }

  char buf[4096];
  size_t needed = 0;
  rf_rlocation_status s =
      rf_rlocation(rf, argv[1], /*source_repository=*/NULL, buf, sizeof(buf),
                   &needed);
  rf_free(rf);
  if (s != RF_RLOCATION_OK) {
    fprintf(stderr, "rf_rlocation(\"%s\") returned %d\n", argv[1], (int)s);
    return 1;
  }

  FILE* f = fopen(buf, "r");
  if (!f) {
    fprintf(stderr, "cannot open \"%s\"\n", buf);
    return 1;
  }
  char line[64] = {0};
  char* got = fgets(line, sizeof(line), f);
  fclose(f);

  static const char kExpected[] = "hello from a runfile";
  if (!got || strncmp(line, kExpected, sizeof(kExpected) - 1) != 0) {
    fprintf(stderr, "\"%s\" starts with \"%s\", want \"%s\"\n", buf, line,
            kExpected);
    return 1;
  }
  return 0;
}
