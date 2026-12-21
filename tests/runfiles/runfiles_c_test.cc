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

extern "C" {
#include "rules_cc/cc/runfiles/runfiles_c.h"
}

#ifdef _WIN32
#include <direct.h>
#include <windows.h>
#define mkdir(path, mode) _mkdir(path)
#define rmdir(path) _rmdir(path)
#else
#include <sys/stat.h>
#include <unistd.h>
#endif

#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <memory>
#include <string>
#include <vector>

#include "gtest/gtest.h"

namespace {

#define RUNFILES_C_TEST_TOSTRING_HELPER(x) #x
#define RUNFILES_C_TEST_TOSTRING(x) RUNFILES_C_TEST_TOSTRING_HELPER(x)
#define LINE_AS_STRING() RUNFILES_C_TEST_TOSTRING(__LINE__)

#define ASSERT_TMPDIR(local)                            \
  const char* local##_env = std::getenv("TEST_TMPDIR"); \
  ASSERT_TRUE(local##_env&& local##_env[0]);            \
  const std::string local = local##_env

using std::string;
using std::unique_ptr;
using std::vector;

static rf_runfiles* MakeFromArgv0(const string& argv0, char err[256]) {
  return rf_create(nullptr, argv0.c_str(), "", "", "", err, 256);
}
static rf_runfiles* MakeFromManifest(const string& manifest, char err[256]) {
  return rf_create(nullptr, "", manifest.c_str(), "", "", err, 256);
}

class MockFile {
 public:
  static MockFile* Create(const string& name) {
    return Create(name, vector<string>());
  }

  static MockFile* Create(const string& name, const vector<string>& lines) {
    if (name.find("..") != string::npos || rf_is_absolute(name.c_str())) {
      return nullptr;
    }
    const char* tmp = std::getenv("TEST_TMPDIR");
    if (!tmp || !tmp[0]) return nullptr;
    string root(tmp);
    string path = root + "/" + name;

    string::size_type i = 0;
    while ((i = name.find_first_of('/', i + 1)) != string::npos) {
      string d = root + "/" + name.substr(0, i);
      if (mkdir(d.c_str(), 0777) != 0 && errno != EEXIST) return nullptr;
    }
    std::ofstream stm(path);
    for (const auto& l : lines) stm << l << std::endl;
    return new MockFile(path);
  }

  ~MockFile() { std::remove(path_.c_str()); }
  const string& Path() const { return path_; }
  string DirName() const {
    auto pos = path_.find_last_of('/');
    return pos == string::npos ? "" : path_.substr(0, pos);
  }

 private:
  explicit MockFile(const string& path) : path_(path) {}
  MockFile(const MockFile&) = delete;
  MockFile& operator=(const MockFile&) = delete;
  const string path_;
};

// Returns the resolved path, or "" on NOT_FOUND. Retries once with the
// reported size on BUF_TOO_SMALL; fails the test on any other error.
static string RlocFrom(rf_runfiles* rf, const char* path, const char* sr) {
  char stack[4096];
  size_t needed = 0;
  rf_rlocation_status s =
      rf_rlocation(rf, path, sr, stack, sizeof(stack), &needed);
  if (s == RF_RLOCATION_OK) return string(stack, needed);
  if (s == RF_RLOCATION_BUF_TOO_SMALL) {
    string big(needed + 1, '\0');
    s = rf_rlocation(rf, path, sr, &big[0], big.size(), &needed);
    if (s == RF_RLOCATION_OK) {
      big.resize(needed);
      return big;
    }
  }
  if (s == RF_RLOCATION_INVALID_PATH || s == RF_RLOCATION_ALLOC_FAILED) {
    ADD_FAILURE() << "rf_rlocation error " << s << " for path \"" << path
                  << "\"";
  }
  return "";
}
static string Rloc(rf_runfiles* rf, const char* path) {
  return RlocFrom(rf, path, nullptr);
}

// Sets an environment variable for the lifetime of the object and restores
// the previous value afterwards. An empty value unsets the variable.
class ScopedEnv {
 public:
  ScopedEnv(const char* name, const string& value) : name_(name) {
    const char* old = std::getenv(name);
    if (old) {
      had_old_ = true;
      old_ = old;
    }
    Set(value);
  }
  ~ScopedEnv() { Set(had_old_ ? old_ : string()); }

 private:
  void Set(const string& value) {
#ifdef _WIN32
    _putenv_s(name_, value.c_str());
#else
    if (value.empty()) {
      unsetenv(name_);
    } else {
      setenv(name_, value.c_str(), 1);
    }
#endif
  }
  ScopedEnv(const ScopedEnv&) = delete;
  ScopedEnv& operator=(const ScopedEnv&) = delete;
  const char* const name_;
  bool had_old_ = false;
  string old_;
};

static void ExpectEnvvars(rf_runfiles* rf, const string& expected_manifest,
                          const string& expected_dir) {
  ASSERT_EQ(rf_env_vars_count(), 3);
  EXPECT_STREQ(rf_env_var_key(0), "RUNFILES_MANIFEST_FILE");
  EXPECT_EQ(string(rf_env_var_value(rf, 0)), expected_manifest);
  EXPECT_STREQ(rf_env_var_key(1), "RUNFILES_DIR");
  EXPECT_EQ(string(rf_env_var_value(rf, 1)), expected_dir);
  EXPECT_STREQ(rf_env_var_key(2), "JAVA_RUNFILES");
  EXPECT_EQ(string(rf_env_var_value(rf, 2)), expected_dir);
}

TEST(RunfilesCTest, CreatesFromManifestNextToBinary) {
  unique_ptr<MockFile> mf(MockFile::Create(
      "foo" LINE_AS_STRING() ".runfiles_manifest", {"a/b c/d"}));
  ASSERT_TRUE(mf != nullptr);
  string argv0 = mf->Path().substr(
      0, mf->Path().size() - string(".runfiles_manifest").size());

  char err[256] = {0};
  rf_runfiles* rf = MakeFromArgv0(argv0, err);
  ASSERT_NE(rf, nullptr) << err;
  EXPECT_STREQ(err, "");
  EXPECT_EQ(Rloc(rf, "a/b"), "c/d");
  EXPECT_EQ(Rloc(rf, "unknown"), "");
  ExpectEnvvars(rf, mf->Path(), "");
  rf_free(rf);
}

TEST(RunfilesCTest, CreatesFromManifestInRunfilesDir) {
  unique_ptr<MockFile> mf(MockFile::Create(
      "foo" LINE_AS_STRING() ".runfiles/MANIFEST", {"a/b c/d"}));
  ASSERT_TRUE(mf != nullptr);
  string argv0 = mf->Path().substr(
      0, mf->Path().size() - string(".runfiles/MANIFEST").size());

  char err[256] = {0};
  rf_runfiles* rf = MakeFromArgv0(argv0, err);
  ASSERT_NE(rf, nullptr) << err;
  EXPECT_EQ(Rloc(rf, "a/b"), "c/d");
  EXPECT_EQ(Rloc(rf, "foo"), argv0 + ".runfiles/foo");
  ExpectEnvvars(rf, mf->Path(), argv0 + ".runfiles");
  rf_free(rf);
}

TEST(RunfilesCTest, CreatesFromExplicitPaths) {
  unique_ptr<MockFile> mf(MockFile::Create(
      "foo" LINE_AS_STRING() ".runfiles_manifest", {"a/b c/d"}));
  ASSERT_TRUE(mf != nullptr);

  char err[256] = {0};
  rf_runfiles* rf = MakeFromManifest(mf->Path(), err);
  ASSERT_NE(rf, nullptr) << err;
  EXPECT_EQ(Rloc(rf, "a/b"), "c/d");
  ExpectEnvvars(rf, mf->Path(), "");
  rf_free(rf);
}

TEST(RunfilesCTest, ManifestEscapesAreDecoded) {
  unique_ptr<MockFile> mf(
      MockFile::Create("foo" LINE_AS_STRING() ".runfiles_manifest",
                       {
                           " \\swith\\sspace foo/bar",
                           "no_space value-with-space",
                           " k\\bwith\\bbslash x\\by",
                       }));
  ASSERT_TRUE(mf != nullptr);
  char err[256] = {0};
  rf_runfiles* rf = MakeFromManifest(mf->Path(), err);
  ASSERT_NE(rf, nullptr) << err;
  EXPECT_EQ(Rloc(rf, " with space"), "foo/bar");
  EXPECT_EQ(Rloc(rf, "no_space"), "value-with-space");
  EXPECT_EQ(Rloc(rf, "k\\with\\bslash"), "x\\y");
  rf_free(rf);
}

TEST(RunfilesCTest, RejectsBadPaths) {
  unique_ptr<MockFile> mf(MockFile::Create(
      "foo" LINE_AS_STRING() ".runfiles_manifest", {"a/b c/d"}));
  ASSERT_TRUE(mf != nullptr);
  char err[256] = {0};
  rf_runfiles* rf = MakeFromManifest(mf->Path(), err);
  ASSERT_NE(rf, nullptr) << err;
  char buf[64];
  size_t needed = 0;
  const size_t cap = sizeof(buf);
  EXPECT_EQ(rf_rlocation(rf, "", nullptr, buf, cap, &needed),
            RF_RLOCATION_INVALID_PATH);
  EXPECT_EQ(rf_rlocation(rf, "../x", nullptr, buf, cap, &needed),
            RF_RLOCATION_INVALID_PATH);
  EXPECT_EQ(rf_rlocation(rf, "./x", nullptr, buf, cap, &needed),
            RF_RLOCATION_INVALID_PATH);
  EXPECT_EQ(rf_rlocation(rf, "a/../b", nullptr, buf, cap, &needed),
            RF_RLOCATION_INVALID_PATH);
  EXPECT_EQ(rf_rlocation(rf, "a/./b", nullptr, buf, cap, &needed),
            RF_RLOCATION_INVALID_PATH);
  EXPECT_EQ(rf_rlocation(rf, "a//b", nullptr, buf, cap, &needed),
            RF_RLOCATION_INVALID_PATH);
  EXPECT_EQ(rf_rlocation(rf, "a/.", nullptr, buf, cap, &needed),
            RF_RLOCATION_INVALID_PATH);
  EXPECT_EQ(needed, 0u);
  rf_free(rf);
}

TEST(RunfilesCTest, BackslashIsNotASeparator) {
  unique_ptr<MockFile> mf(
      MockFile::Create("foo" LINE_AS_STRING() ".runfiles_manifest",
                       {"repo/a\\..txt c/d", "a\\..\\b e/f", "g\\\\h i/j"}));
  ASSERT_TRUE(mf != nullptr);
  char err[256] = {0};
  rf_runfiles* rf = MakeFromManifest(mf->Path(), err);
  ASSERT_NE(rf, nullptr) << err;
  EXPECT_EQ(Rloc(rf, "repo/a\\..txt"), "c/d");
  EXPECT_EQ(Rloc(rf, "a\\..\\b"), "e/f");
  EXPECT_EQ(Rloc(rf, "g\\\\h"), "i/j");
  // Well-formed but not in the manifest.
  EXPECT_EQ(Rloc(rf, "..\\x"), "");
  EXPECT_EQ(Rloc(rf, "a\\."), "");
  rf_free(rf);
}

TEST(RunfilesCTest, AbsolutePassthrough) {
  unique_ptr<MockFile> mf(MockFile::Create(
      "foo" LINE_AS_STRING() ".runfiles_manifest", {"a/b c/d"}));
  ASSERT_TRUE(mf != nullptr);
  char err[256] = {0};
  rf_runfiles* rf = MakeFromManifest(mf->Path(), err);
  ASSERT_NE(rf, nullptr) << err;
  EXPECT_EQ(Rloc(rf, "/absolute/path"), "/absolute/path");
  rf_free(rf);
}

TEST(RunfilesCTest, DirectoryBasedNoManifest) {
  ASSERT_TMPDIR(tmp);
  string dir = tmp + "/foo" LINE_AS_STRING() ".runfiles";
  ASSERT_EQ(mkdir(dir.c_str(), 0777), 0);

  char err[256] = {0};
  rf_runfiles* rf =
      rf_create(nullptr, "", "", dir.c_str(), "", err, sizeof(err));
  ASSERT_NE(rf, nullptr) << err;
  EXPECT_EQ(Rloc(rf, "any/file"), dir + "/any/file");
  ExpectEnvvars(rf, "", dir);
  rf_free(rf);
  rmdir(dir.c_str());
}

TEST(RunfilesCTest, FailsWhenNothingFound) {
  char err[256] = {0};
  rf_runfiles* rf = rf_create(nullptr, "", "", "", "", err, sizeof(err));
  EXPECT_EQ(rf, nullptr);
  EXPECT_NE(strstr(err, "cannot find runfiles"), nullptr);
}

TEST(RunfilesCTest, FailsOnBadManifest) {
  unique_ptr<MockFile> mf(MockFile::Create(
      "foo" LINE_AS_STRING() ".runfiles_manifest", {"line_without_space"}));
  ASSERT_TRUE(mf != nullptr);
  char err[256] = {0};
  rf_runfiles* rf = MakeFromManifest(mf->Path(), err);
  EXPECT_EQ(rf, nullptr);
  EXPECT_NE(strstr(err, "bad runfiles manifest"), nullptr);
}

TEST(RunfilesCTest, RlocationOverridesSourceRepo) {
  ASSERT_TMPDIR(tmp);
  const string tag = std::to_string(__LINE__);
  const string mf_name = "foo" + tag + ".runfiles/MANIFEST";
  const string rmap_name = "foo" + tag + ".runfiles/_repo_mapping";
  const string rmap_path = tmp + "/" + rmap_name;

  unique_ptr<MockFile> mf(MockFile::Create(
      mf_name, {"_repo_mapping " + rmap_path,
                "canonical_v1/file resolved/canonical_v1/file"}));
  ASSERT_TRUE(mf != nullptr);
  unique_ptr<MockFile> rmap(
      MockFile::Create(rmap_name, {"src_repo,my_module,canonical_v1"}));
  ASSERT_TRUE(rmap != nullptr);

  string argv0 = mf->Path().substr(
      0, mf->Path().size() - string(".runfiles/MANIFEST").size());
  char err[256] = {0};
  rf_runfiles* rf = MakeFromArgv0(argv0, err);
  ASSERT_NE(rf, nullptr) << err;

  // No mapping from the main repository, so the directory fallback applies.
  EXPECT_EQ(Rloc(rf, "my_module/file"), argv0 + ".runfiles/my_module/file");
  // From src_repo, my_module rewrites to canonical_v1.
  EXPECT_EQ(RlocFrom(rf, "my_module/file", "src_repo"),
            "resolved/canonical_v1/file");
  rf_free(rf);
}

static string BuildRmapPathIn(const string& tmp, const string& tag) {
  return tmp + "/foo" + tag + ".runfiles/_repo_mapping";
}

TEST(RunfilesCTest, RepoMappingFromMain) {
  ASSERT_TMPDIR(tmp);
  const string tag = std::to_string(__LINE__);
  const string mf_name = "foo" + tag + ".runfiles/MANIFEST";
  const string rmap_name = "foo" + tag + ".runfiles/_repo_mapping";
  const string rmap_path = BuildRmapPathIn(tmp, tag);

  unique_ptr<MockFile> mf(MockFile::Create(
      mf_name, {"_repo_mapping " + rmap_path, "config.json config/config.json",
                "protobuf+3.19.2/foo/runfile2 protobuf+3.19.2/foo/runfile2"}));
  ASSERT_TRUE(mf != nullptr);
  unique_ptr<MockFile> rmap(MockFile::Create(
      rmap_name, {",my_module,my_workspace", ",my_protobuf,protobuf+3.19.2",
                  "protobuf+3.19.2,protobuf,protobuf+3.19.2"}));
  ASSERT_TRUE(rmap != nullptr);

  string argv0 = mf->Path().substr(
      0, mf->Path().size() - string(".runfiles/MANIFEST").size());
  char err[256] = {0};
  rf_runfiles* rf = MakeFromArgv0(argv0, err);
  ASSERT_NE(rf, nullptr) << err;

  EXPECT_EQ(Rloc(rf, "my_protobuf/foo/runfile2"),
            "protobuf+3.19.2/foo/runfile2");
  EXPECT_EQ(Rloc(rf, "config.json"), "config/config.json");
  rf_free(rf);
}

TEST(RunfilesCTest, RepoMappingFromOtherRepo) {
  ASSERT_TMPDIR(tmp);
  const string tag = std::to_string(__LINE__);
  const string mf_name = "foo" + tag + ".runfiles/MANIFEST";
  const string rmap_name = "foo" + tag + ".runfiles/_repo_mapping";
  const string rmap_path = BuildRmapPathIn(tmp, tag);

  unique_ptr<MockFile> mf(MockFile::Create(
      mf_name, {"_repo_mapping " + rmap_path,
                "protobuf+3.19.2/foo/runfile2 protobuf+3.19.2/foo/runfile2"}));
  ASSERT_TRUE(mf != nullptr);
  unique_ptr<MockFile> rmap(MockFile::Create(
      rmap_name, {"protobuf+3.19.2,protobuf,protobuf+3.19.2"}));
  ASSERT_TRUE(rmap != nullptr);

  string argv0 = mf->Path().substr(
      0, mf->Path().size() - string(".runfiles/MANIFEST").size());
  char err[256] = {0};
  rf_runfiles* rf = rf_create(nullptr, argv0.c_str(), "", "", "protobuf+3.19.2",
                              err, sizeof(err));
  ASSERT_NE(rf, nullptr) << err;
  EXPECT_EQ(Rloc(rf, "protobuf/foo/runfile2"), "protobuf+3.19.2/foo/runfile2");
  rf_free(rf);
}

TEST(RunfilesCTest, RepoMappingWildcardFromExtensionRepo) {
  ASSERT_TMPDIR(tmp);
  const string tag = std::to_string(__LINE__);
  const string mf_name = "foo" + tag + ".runfiles/MANIFEST";
  const string rmap_name = "foo" + tag + ".runfiles/_repo_mapping";
  const string rmap_path = BuildRmapPathIn(tmp, tag);

  unique_ptr<MockFile> mf(MockFile::Create(
      mf_name, {"_repo_mapping " + rmap_path,
                "my_module++ext+dep1/file/x resolved/dep1/file/x"}));
  ASSERT_TRUE(mf != nullptr);
  unique_ptr<MockFile> rmap(MockFile::Create(
      rmap_name, {"my_module++ext+*,dep,my_module++ext+dep1"}));
  ASSERT_TRUE(rmap != nullptr);

  string argv0 = mf->Path().substr(
      0, mf->Path().size() - string(".runfiles/MANIFEST").size());
  char err[256] = {0};
  rf_runfiles* rf = rf_create(nullptr, argv0.c_str(), "", "",
                              "my_module++ext+other_repo", err, sizeof(err));
  ASSERT_NE(rf, nullptr) << err;
  EXPECT_EQ(Rloc(rf, "dep/file/x"), "resolved/dep1/file/x");
  rf_free(rf);
}

TEST(RunfilesCTest, InvalidRepoMappingRejected) {
  ASSERT_TMPDIR(tmp);
  const string tag = std::to_string(__LINE__);
  const string mf_name = "foo" + tag + ".runfiles/MANIFEST";
  const string rmap_name = "foo" + tag + ".runfiles/_repo_mapping";
  const string rmap_path = BuildRmapPathIn(tmp, tag);

  unique_ptr<MockFile> mf(MockFile::Create(
      mf_name, {"_repo_mapping " + rmap_path, "canonical/file resolved/x"}));
  ASSERT_TRUE(mf != nullptr);
  unique_ptr<MockFile> rmap(
      MockFile::Create(rmap_name, {"only_one_comma,here"}));
  ASSERT_TRUE(rmap != nullptr);

  string argv0 = mf->Path().substr(
      0, mf->Path().size() - string(".runfiles/MANIFEST").size());
  char err[256] = {0};
  rf_runfiles* rf = MakeFromArgv0(argv0, err);
  EXPECT_EQ(rf, nullptr);
  EXPECT_NE(strstr(err, "bad repository mapping"), nullptr);
}

// The prefix lookup must not write to the caller's path.
TEST(RunfilesCTest, PrefixFallbackDoesNotMutatePath) {
  unique_ptr<MockFile> mf(MockFile::Create(
      "foo" LINE_AS_STRING() ".runfiles_manifest", {"a resolved/dir"}));
  ASSERT_TRUE(mf != nullptr);
  string argv0 = mf->Path().substr(
      0, mf->Path().size() - string(".runfiles_manifest").size());

  char err[256] = {0};
  rf_runfiles* rf = MakeFromArgv0(argv0, err);
  ASSERT_NE(rf, nullptr) << err;

  EXPECT_EQ(Rloc(rf, "a/nested/file"), "resolved/dir/nested/file");
  rf_free(rf);
}

struct AllocStats {
  int malloc_count = 0;
  int realloc_count = 0;
  int free_count_nonnull = 0;
};

static void* CountingMalloc(void* ud, size_t n) {
  static_cast<AllocStats*>(ud)->malloc_count++;
  return std::malloc(n);
}
static void* CountingRealloc(void* ud, void* p, size_t n) {
  static_cast<AllocStats*>(ud)->realloc_count++;
  return std::realloc(p, n);
}
static void CountingFree(void* ud, void* p) {
  if (p) static_cast<AllocStats*>(ud)->free_count_nonnull++;
  std::free(p);
}

TEST(RunfilesCTest, CustomAllocatorInvokedByCreateAndFree) {
  AllocStats stats;
  rf_allocator a = {CountingMalloc, CountingRealloc, CountingFree, &stats};

  unique_ptr<MockFile> mf(
      MockFile::Create("foo" LINE_AS_STRING() ".runfiles_manifest",
                       {"a/b c/d", "e/f g/h", "i/j k/l"}));
  ASSERT_TRUE(mf != nullptr);
  char err[256] = {0};
  rf_runfiles* rf =
      rf_create(&a, "", mf->Path().c_str(), "", "", err, sizeof(err));
  ASSERT_NE(rf, nullptr) << err;
  EXPECT_GT(stats.malloc_count, 0);
  EXPECT_EQ(Rloc(rf, "a/b"), "c/d");

  int free_before = stats.free_count_nonnull;
  rf_free(rf);
  EXPECT_GT(stats.free_count_nonnull, free_before);
}

TEST(RunfilesCTest, BufTooSmallReportsRequiredSize) {
  const string big_value = "a-very-long-resolved-path-that-will-not-fit";
  unique_ptr<MockFile> mf(MockFile::Create(
      "foo" LINE_AS_STRING() ".runfiles_manifest", {"a/b " + big_value}));
  ASSERT_TRUE(mf != nullptr);
  char err[256] = {0};
  rf_runfiles* rf = MakeFromManifest(mf->Path(), err);
  ASSERT_NE(rf, nullptr) << err;

  char tiny[8];
  const char sentinel = '\x7f';
  std::memset(tiny, sentinel, sizeof(tiny));
  size_t needed = 0;
  ASSERT_EQ(rf_rlocation(rf, "a/b", nullptr, tiny, sizeof(tiny), &needed),
            RF_RLOCATION_BUF_TOO_SMALL);
  EXPECT_EQ(needed, big_value.size());
  for (char c : tiny) EXPECT_EQ(c, sentinel);

  size_t query_needed = 0;
  ASSERT_EQ(rf_rlocation(rf, "a/b", nullptr, nullptr, 0, &query_needed),
            RF_RLOCATION_BUF_TOO_SMALL);
  EXPECT_EQ(query_needed, big_value.size());

  string sized(needed + 1, '\0');
  ASSERT_EQ(rf_rlocation(rf, "a/b", nullptr, &sized[0], sized.size(), &needed),
            RF_RLOCATION_OK);
  EXPECT_EQ(needed, big_value.size());
  sized.resize(needed);
  EXPECT_EQ(sized, big_value);

  rf_free(rf);
}

TEST(RunfilesCTest, LongResolvedPathViaGrowAndRetry) {
  string big_value(64 * 1024, 'x');
  unique_ptr<MockFile> mf(
      MockFile::Create("foo" LINE_AS_STRING() ".runfiles_manifest",
                       {string("a/b ") + big_value}));
  ASSERT_TRUE(mf != nullptr);
  char err[256] = {0};
  rf_runfiles* rf = MakeFromManifest(mf->Path(), err);
  ASSERT_NE(rf, nullptr) << err;
  EXPECT_EQ(Rloc(rf, "a/b"), big_value);
  rf_free(rf);
}

TEST(RunfilesCTest, IsAbsolute) {
  EXPECT_EQ(rf_is_absolute("/foo"), 1);
  EXPECT_EQ(rf_is_absolute("/foo/bar"), 1);
  EXPECT_EQ(rf_is_absolute("//host/share"), 0);
  EXPECT_EQ(rf_is_absolute("C:\\Windows"), 1);
  EXPECT_EQ(rf_is_absolute("c:/foo"), 1);
  EXPECT_EQ(rf_is_absolute("relative/path"), 0);
  EXPECT_EQ(rf_is_absolute(""), 0);
  EXPECT_EQ(rf_is_absolute(nullptr), 0);
}

TEST(RunfilesCTest, FreeNullIsNoOp) { rf_free(nullptr); }

TEST(RunfilesCTest, EnvVarIndexOutOfRange) {
  unique_ptr<MockFile> mf(MockFile::Create(
      "foo" LINE_AS_STRING() ".runfiles_manifest", {"a/b c/d"}));
  ASSERT_TRUE(mf != nullptr);
  char err[256] = {0};
  rf_runfiles* rf = MakeFromManifest(mf->Path(), err);
  ASSERT_NE(rf, nullptr) << err;
  EXPECT_EQ(rf_env_var_key(-1), nullptr);
  EXPECT_EQ(rf_env_var_key(rf_env_vars_count()), nullptr);
  EXPECT_EQ(rf_env_var_value(rf, -1), nullptr);
  EXPECT_EQ(rf_env_var_value(rf, rf_env_vars_count()), nullptr);
  EXPECT_EQ(rf_env_var_value(nullptr, 0), nullptr);
  rf_free(rf);
}

TEST(RunfilesCTest, CreateFromEnvReadsRunfilesVariables) {
  unique_ptr<MockFile> mf(MockFile::Create(
      "foo" LINE_AS_STRING() ".runfiles_manifest", {"a/b c/d"}));
  ASSERT_TRUE(mf != nullptr);
  ScopedEnv manifest_env("RUNFILES_MANIFEST_FILE", mf->Path());
  ScopedEnv dir_env("RUNFILES_DIR", "");

  char err[256] = {0};
  rf_runfiles* rf = rf_create_from_env(nullptr, "", "", err, sizeof(err));
  ASSERT_NE(rf, nullptr) << err;
  EXPECT_EQ(Rloc(rf, "a/b"), "c/d");
  ExpectEnvvars(rf, mf->Path(), "");
  rf_free(rf);
}

TEST(RunfilesCTest, CreateFromEnvFallsBackToArgv0) {
  unique_ptr<MockFile> mf(MockFile::Create(
      "foo" LINE_AS_STRING() ".runfiles_manifest", {"a/b c/d"}));
  ASSERT_TRUE(mf != nullptr);
  ScopedEnv manifest_env("RUNFILES_MANIFEST_FILE", "");
  ScopedEnv dir_env("RUNFILES_DIR", "");
  const string argv0 = mf->Path().substr(
      0, mf->Path().size() - string(".runfiles_manifest").size());

  char err[256] = {0};
  rf_runfiles* rf =
      rf_create_from_env(nullptr, argv0.c_str(), "", err, sizeof(err));
  ASSERT_NE(rf, nullptr) << err;
  EXPECT_EQ(Rloc(rf, "a/b"), "c/d");
  rf_free(rf);

  rf = rf_create_from_env(nullptr, "", "", err, sizeof(err));
  EXPECT_EQ(rf, nullptr);
  EXPECT_NE(string(err).find("cannot find runfiles"), string::npos) << err;
}

// Allocator that succeeds `remaining` times and then fails every call.
struct AllocBudget {
  int remaining;
};
static void* BudgetMalloc(void* ud, size_t n) {
  AllocBudget* b = static_cast<AllocBudget*>(ud);
  if (b->remaining == 0) return nullptr;
  b->remaining--;
  return std::malloc(n);
}
static void* BudgetRealloc(void* ud, void* p, size_t n) {
  AllocBudget* b = static_cast<AllocBudget*>(ud);
  if (b->remaining == 0) return nullptr;
  b->remaining--;
  return std::realloc(p, n);
}
static void BudgetFree(void* ud, void* p) {
  (void)ud;
  std::free(p);
}

TEST(RunfilesCTest, AllocationFailureAtEveryStepReportsOutOfMemory) {
  const string uid = LINE_AS_STRING();
  unique_ptr<MockFile> rm(MockFile::Create(
      "foo" + uid + ".runfiles/_repo_mapping",
      {",my_module,_main", "protobuf+3.19.2,protobuf,protobuf+3.19.2"}));
  ASSERT_TRUE(rm != nullptr);
  unique_ptr<MockFile> mf(
      MockFile::Create("foo" + uid + ".runfiles/MANIFEST",
                       {"a/b c/d", "_repo_mapping " + rm->Path()}));
  ASSERT_TRUE(mf != nullptr);
  const string dir = mf->DirName();
  const string argv0 = dir.substr(0, dir.size() - string(".runfiles").size());

  // Fail the n-th allocation for every n until creation succeeds; every
  // failure must report out-of-memory.
  bool succeeded = false;
  for (int budget = 0; budget < 1000 && !succeeded; ++budget) {
    AllocBudget state = {budget};
    rf_allocator a = {BudgetMalloc, BudgetRealloc, BudgetFree, &state};
    char err[256] = {0};
    rf_runfiles* rf =
        rf_create(&a, argv0.c_str(), "", "", "", err, sizeof(err));
    if (rf == nullptr) {
      EXPECT_NE(string(err).find("out of memory"), string::npos)
          << "budget " << budget << ": \"" << err << "\"";
      continue;
    }
    state.remaining = 1 << 20;  // Lookups may allocate scratch space.
    EXPECT_EQ(Rloc(rf, "a/b"), "c/d");
    EXPECT_EQ(Rloc(rf, "my_module/x"), dir + "/_main/x");
    rf_free(rf);
    succeeded = true;
  }
  EXPECT_TRUE(succeeded);
}

}  // namespace
