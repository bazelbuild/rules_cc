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

// Ask for the POSIX declarations (getc_unlocked) that strict ISO C mode
// hides. Must precede the first include.
#if !defined(_WIN32) && !defined(_POSIX_C_SOURCE)
#define _POSIX_C_SOURCE 200809L
#endif

#include "rules_cc/cc/runfiles/runfiles_c.h"

#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "rules_cc/cc/runfiles/runfiles_c_internal.h"

#ifdef _WIN32
#include <windows.h>
#else
#include <sys/stat.h>
#include <sys/types.h>
#endif

#define RF_LINE_INITIAL 8192
#define RF_MANIFEST_INITIAL_CAPACITY 256
#define RF_REPO_MAP_INITIAL_CAPACITY 32

// rf_allocator::malloc backed by libc.
//
// @param ud Ignored.
// @param n Bytes to allocate.
// @return malloc(n).
static void* rf_libc_malloc(void* ud, size_t n) {
  (void)ud;
  return malloc(n);
}
// rf_allocator::realloc backed by libc.
//
// @param ud Ignored.
// @param p Existing allocation, or NULL.
// @param n New size in bytes.
// @return realloc(p, n).
static void* rf_libc_realloc(void* ud, void* p, size_t n) {
  (void)ud;
  return realloc(p, n);
}
// rf_allocator::free backed by libc.
//
// @param ud Ignored.
// @param p Allocation to release, or NULL.
static void rf_libc_free(void* ud, void* p) {
  (void)ud;
  free(p);
}
static const rf_allocator g_libc_allocator = {rf_libc_malloc, rf_libc_realloc,
                                              rf_libc_free, NULL};

// @param a Allocator to dispatch to.
// @param n Bytes to allocate.
// @return New allocation, or NULL on failure.
static void* rf_a_malloc(const rf_allocator* a, size_t n) {
  return a->malloc(a->userdata, n);
}
// @param a Allocator to dispatch to.
// @param p Existing allocation, or NULL.
// @param n New size in bytes.
// @return Resized allocation, or NULL on failure (p stays valid).
static void* rf_a_realloc(const rf_allocator* a, void* p, size_t n) {
  return a->realloc(a->userdata, p, n);
}
// @param a Allocator to dispatch to.
// @param p Allocation to release, or NULL.
static void rf_a_free(const rf_allocator* a, void* p) {
  a->free(a->userdata, p);
}

// @param a Allocator for the copy.
// @param s NUL-terminated string, or NULL.
// @return Copy of s, or NULL if s is NULL or allocation fails.
static char* rf_a_strdup(const rf_allocator* a, const char* s) {
  if (!s) return NULL;
  size_t len = strlen(s);
  char* copy = (char*)rf_a_malloc(a, len + 1);
  if (copy) memcpy(copy, s, len + 1);
  return copy;
}

// @param a Allocator for the copy.
// @param s Source bytes; need not be NUL-terminated.
// @param len Number of bytes to copy.
// @return NUL-terminated copy of the first len bytes of s, or NULL on
//   allocation failure.
static char* rf_a_strdupn(const rf_allocator* a, const char* s, size_t len) {
  char* copy = (char*)rf_a_malloc(a, len + 1);
  if (copy) {
    if (len) memcpy(copy, s, len);
    copy[len] = '\0';
  }
  return copy;
}

// Formats an error message into the caller's buffer, if there is one.
//
// @param err Buffer for the message, or NULL.
// @param err_len Size of err.
// @param fmt printf-style format string.
#if defined(__MINGW_PRINTF_FORMAT)
__attribute__((format(__MINGW_PRINTF_FORMAT, 3, 4)))
#elif defined(__GNUC__)
__attribute__((format(printf, 3, 4)))
#endif
static void rf_set_err(char* err, size_t err_len, const char* fmt, ...) {
  if (!err || err_len == 0) return;
  va_list ap;
  va_start(ap, fmt);
  (void)vsnprintf(err, err_len, fmt, ap);
  va_end(ap);
}

static const char kErrOutOfMemory[] =
    "ERROR: out of memory while loading runfiles";

#ifdef _WIN32
// Converts UTF-8 to UTF-16.
//
// @param utf8 NUL-terminated UTF-8 string, or NULL.
// @param stack_buf Buffer used when the result fits.
// @param stack_cap Capacity of stack_buf in wchar_t.
// @return stack_buf, or a malloc'd buffer the caller frees, or NULL on
//   invalid UTF-8 or allocation failure.
static wchar_t* rf_utf8_to_wide(const char* utf8, wchar_t* stack_buf,
                                size_t stack_cap) {
  if (!utf8) return NULL;
  int n = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, NULL, 0);
  if (n <= 0) return NULL;
  wchar_t* w = ((size_t)n <= stack_cap)
                   ? stack_buf
                   : (wchar_t*)malloc((size_t)n * sizeof(wchar_t));
  if (!w) return NULL;
  if (MultiByteToWideChar(CP_UTF8, 0, utf8, -1, w, n) <= 0) {
    if (w != stack_buf) free(w);
    return NULL;
  }
  return w;
}

// Converts UTF-16 to UTF-8. The heap fallback uses `alloc` because the
// result may be handed to callers of rf_getenv_alloc.
//
// @param wide NUL-terminated UTF-16 string, or NULL.
// @param stack_buf Buffer used when the result fits; may be NULL with
//   stack_cap 0 to force a heap result.
// @param stack_cap Capacity of stack_buf in bytes.
// @param alloc Allocator for the heap fallback, or NULL for libc malloc.
// @return stack_buf, or a buffer the caller frees with alloc, or NULL on
//   invalid input or allocation failure.
static char* rf_wide_to_utf8(const wchar_t* wide, char* stack_buf,
                             size_t stack_cap, const rf_allocator* alloc) {
  if (!wide) return NULL;
  int n = WideCharToMultiByte(CP_UTF8, 0, wide, -1, NULL, 0, NULL, NULL);
  if (n <= 0) return NULL;
  char* s;
  if ((size_t)n <= stack_cap) {
    s = stack_buf;
  } else if (alloc) {
    s = (char*)rf_a_malloc(alloc, (size_t)n);
  } else {
    s = (char*)malloc((size_t)n);
  }
  if (!s) return NULL;
  if (WideCharToMultiByte(CP_UTF8, 0, wide, -1, s, n, NULL, NULL) <= 0) {
    if (s != stack_buf) {
      if (alloc) {
        rf_a_free(alloc, s);
      } else {
        free(s);
      }
    }
    return NULL;
  }
  return s;
}
#endif  // _WIN32

FILE* rf_fopen_utf8(const char* path, const char* mode) {
#ifdef _WIN32
  wchar_t stack_path[1024];
  wchar_t stack_mode[16];
  wchar_t* wpath =
      rf_utf8_to_wide(path, stack_path, sizeof(stack_path) / sizeof(wchar_t));
  if (!wpath) return NULL;
  wchar_t* wmode =
      rf_utf8_to_wide(mode, stack_mode, sizeof(stack_mode) / sizeof(wchar_t));
  FILE* f = wmode ? _wfopen(wpath, wmode) : NULL;
  if (wpath != stack_path) free(wpath);
  if (wmode && wmode != stack_mode) free(wmode);
  return f;
#else
  return fopen(path, mode);
#endif
}

int rf_is_absolute(const char* path) {
  if (!path || !path[0]) return 0;
  char c = path[0];
  if (c == '/') return path[1] != '/';
  if (((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')) && path[1] == ':' &&
      (path[2] == '\\' || path[2] == '/'))
    return 1;
  return 0;
}

int rf_is_readable_file(const char* path) {
  FILE* f = rf_fopen_utf8(path, "r");
  if (f) {
    fclose(f);
    return 1;
  }
  return 0;
}

int rf_is_directory(const char* path) {
#ifdef _WIN32
  wchar_t stack[1024];
  wchar_t* wpath =
      rf_utf8_to_wide(path, stack, sizeof(stack) / sizeof(wchar_t));
  if (!wpath) return 0;  // OOM or bad UTF-8: treat as not-a-directory
  DWORD attrs = GetFileAttributesW(wpath);
  if (wpath != stack) free(wpath);
  return (attrs != INVALID_FILE_ATTRIBUTES) &&
         (attrs & FILE_ATTRIBUTE_DIRECTORY);
#else
  struct stat buf;
  return stat(path, &buf) == 0 && S_ISDIR(buf.st_mode);
#endif
}

rf_status rf_getenv_alloc(const struct rf_allocator* alloc, const char* name,
                          char** out) {
  if (!alloc) alloc = &g_libc_allocator;
  *out = NULL;
#ifdef _WIN32
  // Env-var names are ASCII, so widening each byte yields UTF-16.
  wchar_t wname[128];
  size_t i;
  for (i = 0; name[i] && i < sizeof(wname) / sizeof(wchar_t) - 1; i++) {
    wname[i] = (wchar_t)(unsigned char)name[i];
  }
  if (name[i]) return RF_OK;  // name too long for the stack buffer: unset
  wname[i] = L'\0';

  DWORD wsize = GetEnvironmentVariableW(wname, NULL, 0);
  if (wsize == 0) return RF_OK;

  wchar_t stack_val[1024];
  wchar_t* wval = stack_val;
  if ((size_t)wsize > sizeof(stack_val) / sizeof(wchar_t)) {
    wval = (wchar_t*)rf_a_malloc(alloc, (size_t)wsize * sizeof(wchar_t));
    if (!wval) return RF_ERR_ALLOC;
  }
  DWORD written = GetEnvironmentVariableW(wname, wval, wsize);
  rf_status status = RF_OK;
  if (written > 0 && written < wsize) {
    // NULL stack buffer forces heap allocation via alloc.
    *out = rf_wide_to_utf8(wval, NULL, 0, alloc);
    if (!*out) status = RF_ERR_ALLOC;
  }
  if (wval != stack_val) rf_a_free(alloc, wval);
  return status;
#else
  const char* v = getenv(name);
  if (!v) return RF_OK;
  *out = rf_a_strdup(alloc, v);
  return *out ? RF_OK : RF_ERR_ALLOC;
#endif
}

int rf_path_is_rlocation_valid(const char* path) {
  if (!path || !path[0]) return 0;
  size_t len = strlen(path);
  // `\` counts as a separator on every platform so that Windows-style
  // traversal is rejected everywhere.
#define RF_IS_SEP(c) ((c) == '/' || (c) == '\\')
  // starts with "../" or "..\\"
  if (len >= 3 && path[0] == '.' && path[1] == '.' && RF_IS_SEP(path[2]))
    return 0;
  // starts with "./" or ".\\"
  if (len >= 2 && path[0] == '.' && RF_IS_SEP(path[1])) return 0;
  // ends with "/." or "\\."
  if (len >= 2 && RF_IS_SEP(path[len - 2]) && path[len - 1] == '.') return 0;
  // contains "/..", "/./", or "//" (and their backslash variants)
  for (size_t i = 0; i + 1 < len; i++) {
    if (RF_IS_SEP(path[i])) {
      if (RF_IS_SEP(path[i + 1])) return 0;
      if (i + 2 < len && path[i + 1] == '.' && path[i + 2] == '.') return 0;
      if (i + 2 < len && path[i + 1] == '.' && RF_IS_SEP(path[i + 2])) return 0;
    }
  }
#undef RF_IS_SEP
  return 1;
}

size_t rf_unescape_into(const char* in, size_t in_len, char* out) {
  size_t j = 0;
  for (size_t i = 0; i < in_len; ++i) {
    if (in[i] == '\\' && i + 1 < in_len) {
      switch (in[i + 1]) {
        case 's':
          out[j++] = ' ';
          ++i;
          break;
        case 'n':
          out[j++] = '\n';
          ++i;
          break;
        case 'b':
          out[j++] = '\\';
          ++i;
          break;
        default:
          out[j++] = in[i];
          out[j++] = in[i + 1];
          ++i;
          break;
      }
    } else {
      out[j++] = in[i];
    }
  }
  out[j] = '\0';
  return j;
}

static const char kRunfilesSlashManifest[] = ".runfiles/MANIFEST";
static const char kRunfilesDir[] = ".runfiles";
static const char kRunfilesManifest[] = ".runfiles_manifest";
static const char kSlashManifest[] = "/MANIFEST";
static const char kUnderscoreManifest[] = "_manifest";

// Grows a buffer, doubling its capacity until it fits.
//
// @param buf In/out buffer; unchanged on failure.
// @param cap In/out capacity in bytes; unchanged on failure.
// @param need Required capacity in bytes, including the NUL.
// @param alloc Allocator for realloc.
// @return 1 on success, 0 on allocation failure or if the capacity would
//   overflow.
static int rf_buf_grow(char** buf, size_t* cap, size_t need,
                       const rf_allocator* alloc) {
  if (*cap >= need) return 1;
  size_t nc = *cap ? *cap : 128;
  while (nc < need) {
    if (nc > SIZE_MAX / 2) return 0;
    nc *= 2;
  }
  char* np = (char*)rf_a_realloc(alloc, *buf, nc);
  if (!np) return 0;
  *buf = np;
  *cap = nc;
  return 1;
}

// Copies a string into a growable buffer.
//
// @param buf In/out buffer.
// @param cap In/out capacity in bytes.
// @param alloc Allocator for growth.
// @param s NUL-terminated string to copy.
// @return 1 on success, 0 on allocation failure.
static int rf_buf_assign(char** buf, size_t* cap, const rf_allocator* alloc,
                         const char* s) {
  size_t l = strlen(s);
  if (!rf_buf_grow(buf, cap, l + 1, alloc)) return 0;
  memcpy(*buf, s, l + 1);
  return 1;
}

// Writes the concatenation a + b into a growable buffer.
//
// @param buf In/out buffer; must not alias a or b.
// @param cap In/out capacity in bytes.
// @param alloc Allocator for growth.
// @param a First NUL-terminated string.
// @param b Second NUL-terminated string.
// @return 1 on success, 0 on allocation failure.
static int rf_buf_join2(char** buf, size_t* cap, const rf_allocator* alloc,
                        const char* a, const char* b) {
  size_t la = strlen(a);
  size_t lb = strlen(b);
  if (!rf_buf_grow(buf, cap, la + lb + 1, alloc)) return 0;
  memcpy(*buf, a, la);
  memcpy(*buf + la, b, lb);
  (*buf)[la + lb] = '\0';
  return 1;
}

// @param buf Buffer with capacity greater than new_len.
// @param new_len Length to truncate to.
static void rf_buf_truncate(char* buf, size_t new_len) { buf[new_len] = '\0'; }

#define RF_IS_FILE(path)                                           \
  (is_readable_file ? is_readable_file(predicate_userdata, (path)) \
                    : rf_is_readable_file(path))
#define RF_IS_DIR(path)                                    \
  (is_directory ? is_directory(predicate_userdata, (path)) \
                : rf_is_directory(path))

// Body of rf_paths_from operating on caller-owned scratch buffers. On
// success, ownership of each found buffer moves to *out_manifest /
// *out_directory and the scratch pointer is set to NULL; the caller frees
// whatever remains in *mf_buf / *dir_buf.
//
// @param argv0 `argv[0]`, or NULL/"" if unknown.
// @param runfiles_manifest_file Candidate manifest path; may be NULL/"".
// @param runfiles_dir Candidate directory; may be NULL/"".
// @param is_readable_file Manifest check, or NULL for rf_is_readable_file.
// @param is_directory Directory check, or NULL for rf_is_directory.
// @param predicate_userdata Passed to both predicates.
// @param alloc Allocator for the scratch buffers.
// @param mf_buf In/out manifest scratch buffer.
// @param mf_cap In/out capacity of *mf_buf.
// @param dir_buf In/out directory scratch buffer.
// @param dir_cap In/out capacity of *dir_buf.
// @param out_manifest Receives the manifest path if found.
// @param out_directory Receives the directory if found.
// @return RF_OK if at least one output was set; RF_ERR_NOT_FOUND if neither
//   was found; RF_ERR_ALLOC on allocation failure.
static rf_status rf_paths_from_body(
    const char* argv0, const char* runfiles_manifest_file,
    const char* runfiles_dir, rf_predicate is_readable_file,
    rf_predicate is_directory, void* predicate_userdata,
    const rf_allocator* alloc, char** mf_buf, size_t* mf_cap, char** dir_buf,
    size_t* dir_cap, char** out_manifest, char** out_directory) {
  const char* mf_in = runfiles_manifest_file ? runfiles_manifest_file : "";
  const char* dir_in = runfiles_dir ? runfiles_dir : "";

  if (!rf_buf_assign(mf_buf, mf_cap, alloc, mf_in)) return RF_ERR_ALLOC;
  if (!rf_buf_assign(dir_buf, dir_cap, alloc, dir_in)) return RF_ERR_ALLOC;

  int mf_valid = (*mf_buf)[0] && RF_IS_FILE(*mf_buf);
  int dir_valid = (*dir_buf)[0] && RF_IS_DIR(*dir_buf);

  if (argv0 && argv0[0] && !mf_valid && !dir_valid) {
    // argv0.runfiles/MANIFEST + argv0.runfiles
    if (!rf_buf_join2(mf_buf, mf_cap, alloc, argv0, kRunfilesSlashManifest))
      return RF_ERR_ALLOC;
    if (!rf_buf_join2(dir_buf, dir_cap, alloc, argv0, kRunfilesDir))
      return RF_ERR_ALLOC;
    mf_valid = RF_IS_FILE(*mf_buf);
    dir_valid = RF_IS_DIR(*dir_buf);
    if (!mf_valid) {
      if (!rf_buf_join2(mf_buf, mf_cap, alloc, argv0, kRunfilesManifest))
        return RF_ERR_ALLOC;
      mf_valid = RF_IS_FILE(*mf_buf);
    }
  }

  if (!mf_valid && !dir_valid) return RF_ERR_NOT_FOUND;

  if (!mf_valid) {
    // Try dir + "/MANIFEST" then dir + "_manifest".
    if (!rf_buf_join2(mf_buf, mf_cap, alloc, *dir_buf, kSlashManifest))
      return RF_ERR_ALLOC;
    mf_valid = RF_IS_FILE(*mf_buf);
    if (!mf_valid) {
      if (!rf_buf_join2(mf_buf, mf_cap, alloc, *dir_buf, kUnderscoreManifest))
        return RF_ERR_ALLOC;
      mf_valid = RF_IS_FILE(*mf_buf);
    }
  }

  if (!dir_valid) {
    // Strip the 9-byte "_manifest" or "/MANIFEST" suffix.
    size_t mf_len = strlen(*mf_buf);
    const size_t kStripLen = 9;
    const size_t kRunfilesManifestLen = sizeof(kRunfilesManifest) - 1;
    const size_t kSlashManifestLen = sizeof(kSlashManifest) - 1;
    int matches =
        (mf_len >= kRunfilesManifestLen &&
         strcmp(*mf_buf + mf_len - kRunfilesManifestLen, kRunfilesManifest) ==
             0) ||
        (mf_len >= kSlashManifestLen &&
         strcmp(*mf_buf + mf_len - kSlashManifestLen, kSlashManifest) == 0);
    if (matches) {
      if (!rf_buf_grow(dir_buf, dir_cap, mf_len - kStripLen + 1, alloc))
        return RF_ERR_ALLOC;
      memcpy(*dir_buf, *mf_buf, mf_len - kStripLen);
      rf_buf_truncate(*dir_buf, mf_len - kStripLen);
      dir_valid = RF_IS_DIR(*dir_buf);
    }
  }

  // Hand ownership of the valid buffers to the caller. The invalid
  // one (and any buffer we allocated but didn't use) stays in
  // *mf_buf / *dir_buf for the wrapper to free.
  if (mf_valid) {
    *out_manifest = *mf_buf;
    *mf_buf = NULL;
  }
  if (dir_valid) {
    *out_directory = *dir_buf;
    *dir_buf = NULL;
  }
  return RF_OK;
}

rf_status rf_paths_from(const char* argv0, const char* runfiles_manifest_file,
                        const char* runfiles_dir,
                        rf_predicate is_readable_file,
                        rf_predicate is_directory, void* predicate_userdata,
                        const struct rf_allocator* alloc, char** out_manifest,
                        char** out_directory) {
  *out_manifest = NULL;
  *out_directory = NULL;
  if (!alloc) alloc = &g_libc_allocator;

  char* mf_buf = NULL;
  size_t mf_cap = 0;
  char* dir_buf = NULL;
  size_t dir_cap = 0;
  rf_status status = rf_paths_from_body(
      argv0, runfiles_manifest_file, runfiles_dir, is_readable_file,
      is_directory, predicate_userdata, alloc, &mf_buf, &mf_cap, &dir_buf,
      &dir_cap, out_manifest, out_directory);
  rf_a_free(alloc, mf_buf);
  rf_a_free(alloc, dir_buf);
  return status;
}
#undef RF_IS_FILE
#undef RF_IS_DIR

// Reads one line, growing the buffer as needed. Only a trailing '\n' is
// stripped; on Windows the stream's text mode already folds "\r\n" into
// "\n".
//
// @param f Stream to read from; private to the parser.
// @param line_buf In/out buffer; NUL-terminated on success.
// @param line_cap In/out capacity of *line_buf.
// @param a Allocator for growth.
// @param out_len Receives the line length without the trailing '\n'.
// @param at_eof Receives 1 if nothing was read because the stream is at end
//   of file, else 0.
// @return RF_OK; RF_ERR_IO on a read error; RF_ERR_ALLOC on allocation
//   failure or if the line is too long to buffer.
static rf_status rf_read_line(FILE* f, char** line_buf, size_t* line_cap,
                              const rf_allocator* a, size_t* out_len,
                              int* at_eof) {
// The FILE* is private to the parser, so the unlocked getc is safe where
// one is available.
#if defined(_MSC_VER)
#define RF_GETC(fp) _getc_nolock(fp)
#elif !defined(_WIN32) && !defined(__CYGWIN__)
#define RF_GETC(fp) getc_unlocked(fp)
#else
#define RF_GETC(fp) getc(fp)
#endif
  size_t used = 0;
  *out_len = 0;
  *at_eof = 0;
  for (;;) {
    // Need room for one more byte plus a NUL terminator.
    if (used + 2 >= *line_cap) {
      if (*line_cap > SIZE_MAX / 2) return RF_ERR_ALLOC;
      size_t new_cap = *line_cap ? *line_cap * 2 : RF_LINE_INITIAL;
      char* np = (char*)rf_a_realloc(a, *line_buf, new_cap);
      if (!np) return RF_ERR_ALLOC;
      *line_buf = np;
      *line_cap = new_cap;
    }
    int ch = RF_GETC(f);
    if (ch == EOF) {
      if (ferror(f)) return RF_ERR_IO;
      if (used == 0) {
        *at_eof = 1;
        return RF_OK;
      }
      break;
    }
    (*line_buf)[used++] = (char)ch;
    if (ch == '\n') break;
  }
  if (used > 0 && (*line_buf)[used - 1] == '\n') used--;
  (*line_buf)[used] = '\0';
  *out_len = used;
  return RF_OK;
#undef RF_GETC
}

rf_status rf_manifest_split_line(const char* line, size_t line_len,
                                 size_t line_index, const char* path_for_err,
                                 size_t* key_off, size_t* key_len,
                                 size_t* val_off, size_t* val_len,
                                 int* needs_unescape, char* error_buf,
                                 size_t error_buf_len) {
  // " escaped_key escaped_value"  -> needs_unescape=1
  // "raw_key raw_value"           -> needs_unescape=0
  int escaped = (line_len > 0 && line[0] == ' ');
  size_t head_off = escaped ? 1 : 0;
  const char* head = line + head_off;
  size_t head_len = line_len - head_off;
  const char* space = (const char*)memchr(head, ' ', head_len);
  if (!space) {
    rf_set_err(
        error_buf, error_buf_len,
        "ERROR: bad runfiles manifest entry in \"%s\" line #%zu: \"%.*s\"",
        path_for_err ? path_for_err : "?", line_index, (int)line_len, line);
    return RF_ERR_FORMAT;
  }
  *key_off = head_off;
  *key_len = (size_t)(space - head);
  *val_off = head_off + *key_len + 1;
  *val_len = line_len - *val_off;
  *needs_unescape = escaped;
  return RF_OK;
}

rf_status rf_repo_mapping_split_line(const char* line, size_t line_len,
                                     size_t line_index,
                                     const char* path_for_err, size_t* src_off,
                                     size_t* src_len, size_t* ta_off,
                                     size_t* ta_len, size_t* tgt_off,
                                     size_t* tgt_len, char* error_buf,
                                     size_t error_buf_len) {
  const char* first = (const char*)memchr(line, ',', line_len);
  const char* second = NULL;
  if (first) {
    size_t after_first = (size_t)(first - line) + 1;
    second =
        (const char*)memchr(line + after_first, ',', line_len - after_first);
  }
  if (!first || !second) {
    rf_set_err(
        error_buf, error_buf_len,
        "ERROR: bad repository mapping entry in \"%s\" line #%zu: \"%.*s\"",
        path_for_err ? path_for_err : "?", line_index, (int)line_len, line);
    return RF_ERR_FORMAT;
  }
  *src_off = 0;
  *src_len = (size_t)(first - line);
  *ta_off = *src_len + 1;
  *ta_len = (size_t)(second - (first + 1));
  *tgt_off = *ta_off + *ta_len + 1;
  *tgt_len = line_len - *tgt_off;
  return RF_OK;
}

// Parses a manifest, calling on_entry for each line until a blank line or
// EOF.
//
// @param path UTF-8 manifest path.
// @param on_entry Receives each unescaped key/value; the pointers are only
//   valid during the call. Returning non-zero aborts the parse.
// @param userdata Passed to on_entry.
// @param error_buf Optional buffer for the error message.
// @param error_buf_len Size of error_buf.
// @param a Allocator for the line and unescape scratch buffers.
// @return RF_OK; RF_ERR_IO if the file cannot be opened or read;
//   RF_ERR_FORMAT on a malformed line; RF_ERR_ALLOC on allocation failure;
//   RF_ERR_CALLBACK if on_entry returned non-zero.
static rf_status rf_parse_manifest_into(
    const char* path,
    int (*on_entry)(void* userdata, const char* key, size_t key_len,
                    const char* value, size_t value_len),
    void* userdata, char* error_buf, size_t error_buf_len,
    const rf_allocator* a) {
  FILE* f = rf_fopen_utf8(path, "r");
  if (!f) {
    rf_set_err(error_buf, error_buf_len,
               "ERROR: cannot open runfiles manifest \"%s\"", path);
    return RF_ERR_IO;
  }

  char* line = NULL;
  size_t line_cap = 0;
  char* scratch = NULL;
  size_t scratch_cap = 0;
  rf_status status = RF_OK;
  size_t line_count = 0;

  for (;;) {
    size_t len = 0;
    int at_eof = 0;
    status = rf_read_line(f, &line, &line_cap, a, &len, &at_eof);
    if (status == RF_ERR_IO) {
      rf_set_err(error_buf, error_buf_len,
                 "ERROR: I/O error reading manifest \"%s\"", path);
      break;
    }
    if (status != RF_OK || at_eof) break;
    line_count++;
    if (len == 0) break;

    size_t key_off, key_len, val_off, val_len;
    int needs_unescape;
    status = rf_manifest_split_line(line, len, line_count, path,
                                    &key_off, &key_len, &val_off, &val_len,
                                    &needs_unescape, error_buf, error_buf_len);
    if (status != RF_OK) break;

    int abort;
    if (needs_unescape) {
      size_t need = key_len + 1 + val_len + 1;
      if (need > scratch_cap) {
        char* np = (char*)rf_a_realloc(a, scratch, need);
        if (!np) {
          status = RF_ERR_ALLOC;
          break;
        }
        scratch = np;
        scratch_cap = need;
      }
      size_t kn = rf_unescape_into(line + key_off, key_len, scratch);
      size_t vn = rf_unescape_into(line + val_off, val_len, scratch + kn + 1);
      abort = on_entry(userdata, scratch, kn, scratch + kn + 1, vn);
    } else {
      abort =
          on_entry(userdata, line + key_off, key_len, line + val_off, val_len);
    }
    if (abort != 0) {
      status = RF_ERR_CALLBACK;
      break;
    }
  }

  rf_a_free(a, scratch);
  rf_a_free(a, line);
  fclose(f);
  return status;
}

// Parses a `_repo_mapping` file, calling on_entry for each line until a
// blank line or EOF. A missing file is not an error.
//
// @param path UTF-8 file path.
// @param on_entry Receives each entry's fields; the pointers are only valid
//   during the call. Returning non-zero aborts the parse.
// @param userdata Passed to on_entry.
// @param error_buf Optional buffer for the error message.
// @param error_buf_len Size of error_buf.
// @param a Allocator for the line buffer.
// @return RF_OK, including when the file does not exist; RF_ERR_IO on a
//   read error; RF_ERR_FORMAT on a malformed line; RF_ERR_ALLOC on
//   allocation failure; RF_ERR_CALLBACK if on_entry returned non-zero.
static rf_status rf_parse_repo_mapping_into(
    const char* path,
    int (*on_entry)(void* userdata, const char* target_apparent,
                    size_t target_apparent_len, const char* source,
                    size_t source_len, const char* target, size_t target_len),
    void* userdata, char* error_buf, size_t error_buf_len,
    const rf_allocator* a) {
  FILE* f = rf_fopen_utf8(path, "r");
  if (!f) return RF_OK;

  char* line = NULL;
  size_t line_cap = 0;
  rf_status status = RF_OK;
  size_t line_count = 0;

  for (;;) {
    size_t len = 0;
    int at_eof = 0;
    status = rf_read_line(f, &line, &line_cap, a, &len, &at_eof);
    if (status == RF_ERR_IO) {
      rf_set_err(error_buf, error_buf_len,
                 "ERROR: I/O error reading repo mapping \"%s\"", path);
      break;
    }
    if (status != RF_OK || at_eof) break;
    line_count++;
    if (len == 0) break;

    size_t src_off, src_len, ta_off, ta_len, tgt_off, tgt_len;
    status = rf_repo_mapping_split_line(
        line, len, line_count, path, &src_off, &src_len, &ta_off,
        &ta_len, &tgt_off, &tgt_len, error_buf, error_buf_len);
    if (status != RF_OK) break;

    if (on_entry(userdata, line + ta_off, ta_len, line + src_off, src_len,
                 line + tgt_off, tgt_len) != 0) {
      status = RF_ERR_CALLBACK;
      break;
    }
  }

  rf_a_free(a, line);
  fclose(f);
  return status;
}

// Entries are sorted by (target_apparent, source_repo). `*` sorts before
// every valid repo-name character, so a wildcard entry such as
// ("dep", "ext+*") is the floor of every ("dep", "ext+<anything>") lookup.
typedef struct {
  char* target_apparent;
  size_t ta_len;
  char* source_repo;
  size_t sr_len;
  char* value;
  size_t value_len;
} rf_repo_entry;

// key_len cached so binary search doesn't strlen on every probe.
typedef struct {
  char* key;
  size_t key_len;
  char* value;
} rf_manifest_entry;

struct rf_runfiles {
  rf_allocator alloc;

  char* directory;
  char* manifest_file;
  char* source_repository;

  rf_manifest_entry* manifest;
  size_t manifest_count;
  size_t manifest_capacity;

  rf_repo_entry* repo_map;
  size_t repo_map_count;
  size_t repo_map_capacity;
};

// qsort comparator ordering rf_manifest_entry by key bytes, then length.
//
// @param a Pointer to an rf_manifest_entry.
// @param b Pointer to an rf_manifest_entry.
// @return Negative, zero, or positive as a's key sorts before, equal to, or
//   after b's.
static int rf_manifest_qsort_cmp(const void* a, const void* b) {
  const rf_manifest_entry* ea = (const rf_manifest_entry*)a;
  const rf_manifest_entry* eb = (const rf_manifest_entry*)b;
  size_t n = ea->key_len < eb->key_len ? ea->key_len : eb->key_len;
  int c = n ? memcmp(ea->key, eb->key, n) : 0;
  if (c != 0) return c;
  if (ea->key_len < eb->key_len) return -1;
  if (ea->key_len > eb->key_len) return 1;
  return 0;
}

// Compares two (target_apparent, source_repo) keys lexicographically.
//
// @param ta_a First key's target_apparent bytes.
// @param ta_a_len Length of ta_a.
// @param sr_a First key's source_repo bytes.
// @param sr_a_len Length of sr_a.
// @param ta_b Second key's target_apparent bytes.
// @param ta_b_len Length of ta_b.
// @param sr_b Second key's source_repo bytes.
// @param sr_b_len Length of sr_b.
// @return Negative, zero, or positive as the first key sorts before, equal
//   to, or after the second.
static int rf_repo_key_cmp(const char* ta_a, size_t ta_a_len, const char* sr_a,
                           size_t sr_a_len, const char* ta_b, size_t ta_b_len,
                           const char* sr_b, size_t sr_b_len) {
  size_t nt = ta_a_len < ta_b_len ? ta_a_len : ta_b_len;
  int cmp = nt ? memcmp(ta_a, ta_b, nt) : 0;
  if (cmp != 0) return cmp;
  if (ta_a_len != ta_b_len) return ta_a_len < ta_b_len ? -1 : 1;

  size_t ns = sr_a_len < sr_b_len ? sr_a_len : sr_b_len;
  cmp = ns ? memcmp(sr_a, sr_b, ns) : 0;
  if (cmp != 0) return cmp;
  if (sr_a_len != sr_b_len) return sr_a_len < sr_b_len ? -1 : 1;
  return 0;
}

// qsort comparator for rf_repo_entry using rf_repo_key_cmp.
//
// @param a Pointer to an rf_repo_entry.
// @param b Pointer to an rf_repo_entry.
// @return Negative, zero, or positive as a sorts before, equal to, or after
//   b.
static int rf_repo_qsort_cmp(const void* a, const void* b) {
  const rf_repo_entry* ea = (const rf_repo_entry*)a;
  const rf_repo_entry* eb = (const rf_repo_entry*)b;
  return rf_repo_key_cmp(ea->target_apparent, ea->ta_len, ea->source_repo,
                         ea->sr_len, eb->target_apparent, eb->ta_len,
                         eb->source_repo, eb->sr_len);
}

// rf_parse_manifest_into callback that appends an entry to the handle.
//
// @param userdata The rf_runfiles being built.
// @param key Unescaped key bytes.
// @param klen Length of key.
// @param value Unescaped value bytes.
// @param vlen Length of value.
// @return 0 on success, 1 on allocation failure.
static int rf_build_manifest_cb(void* userdata, const char* key, size_t klen,
                                const char* value, size_t vlen) {
  rf_runfiles* rf = (rf_runfiles*)userdata;
  const rf_allocator* a = &rf->alloc;

  if (rf->manifest_count >= rf->manifest_capacity) {
    if (rf->manifest_capacity > SIZE_MAX / 2 / sizeof(rf_manifest_entry))
      return 1;
    size_t nc = rf->manifest_capacity ? rf->manifest_capacity * 2
                                      : RF_MANIFEST_INITIAL_CAPACITY;
    rf_manifest_entry* nr = (rf_manifest_entry*)rf_a_realloc(
        a, rf->manifest, sizeof(rf_manifest_entry) * nc);
    if (!nr) return 1;
    rf->manifest = nr;
    rf->manifest_capacity = nc;
  }
  char* kk = rf_a_strdupn(a, key, klen);
  char* vv = rf_a_strdupn(a, value, vlen);
  if (!kk || !vv) {
    rf_a_free(a, kk);
    rf_a_free(a, vv);
    return 1;
  }
  rf_manifest_entry* e = &rf->manifest[rf->manifest_count++];
  e->key = kk;
  e->key_len = klen;
  e->value = vv;
  return 0;
}

// rf_parse_repo_mapping_into callback that appends an entry to the handle.
//
// @param userdata The rf_runfiles being built.
// @param ta Apparent target repository name bytes.
// @param ta_len Length of ta.
// @param src Source repository name bytes; may end in '*'.
// @param src_len Length of src.
// @param tgt Canonical target repository name bytes.
// @param tgt_len Length of tgt.
// @return 0 on success, 1 on allocation failure.
static int rf_build_repo_map_cb(void* userdata, const char* ta, size_t ta_len,
                                const char* src, size_t src_len,
                                const char* tgt, size_t tgt_len) {
  rf_runfiles* rf = (rf_runfiles*)userdata;
  const rf_allocator* a = &rf->alloc;

  if (rf->repo_map_count >= rf->repo_map_capacity) {
    if (rf->repo_map_capacity > SIZE_MAX / 2 / sizeof(rf_repo_entry)) return 1;
    size_t nc = rf->repo_map_capacity ? rf->repo_map_capacity * 2
                                      : RF_REPO_MAP_INITIAL_CAPACITY;
    rf_repo_entry* nr = (rf_repo_entry*)rf_a_realloc(
        a, rf->repo_map, sizeof(rf_repo_entry) * nc);
    if (!nr) return 1;
    rf->repo_map = nr;
    rf->repo_map_capacity = nc;
  }

  char* ta_copy = rf_a_strdupn(a, ta, ta_len);
  char* sr_copy = rf_a_strdupn(a, src, src_len);
  char* vv = rf_a_strdupn(a, tgt, tgt_len);
  if (!ta_copy || !sr_copy || !vv) {
    rf_a_free(a, ta_copy);
    rf_a_free(a, sr_copy);
    rf_a_free(a, vv);
    return 1;
  }

  rf_repo_entry* e = &rf->repo_map[rf->repo_map_count++];
  e->target_apparent = ta_copy;
  e->ta_len = ta_len;
  e->source_repo = sr_copy;
  e->sr_len = src_len;
  e->value = vv;
  e->value_len = tgt_len;
  return 0;
}

// Binary search of the sorted manifest.
//
// @param rf Handle whose manifest to search.
// @param path Bytes to match; not NUL-terminated at prefix_len.
// @param prefix_len Number of leading bytes of path that form the key.
// @return The entry whose key equals the prefix, or NULL.
static const rf_manifest_entry* rf_bsearch_manifest_prefix(
    const rf_runfiles* rf, const char* path, size_t prefix_len) {
  size_t lo = 0, hi = rf->manifest_count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    const rf_manifest_entry* e = &rf->manifest[mid];
    size_t n = e->key_len < prefix_len ? e->key_len : prefix_len;
    int cmp = n ? memcmp(e->key, path, n) : 0;
    if (cmp == 0)
      cmp = (e->key_len < prefix_len) ? -1 : (e->key_len > prefix_len) ? 1 : 0;
    if (cmp == 0) return e;
    if (cmp < 0)
      lo = mid + 1;
    else
      hi = mid;
  }
  return NULL;
}

// Manifest and directory lookup without validation or repo mapping.
//
// @param rf Handle to look up in.
// @param path NUL-terminated runfiles-root-relative path.
// @param buf Receives the NUL-terminated result when it fits.
// @param buf_cap Size of buf.
// @param needed Receives the result length excluding the NUL, or 0 if not
//   found.
// @return 1 if found and written; 0 if not found; -1 if buf is too small
//   (buf untouched, *needed set).
static int rf_rlocation_unchecked(const rf_runfiles* rf, const char* path,
                                  char* buf, size_t buf_cap, size_t* needed) {
  *needed = 0;
  size_t path_len = strlen(path);

  const rf_manifest_entry* hit =
      rf_bsearch_manifest_prefix(rf, path, path_len);
  if (hit) {
    const char* v = hit->value;
    size_t vlen = strlen(v);
    *needed = vlen;
    if (vlen + 1 > buf_cap) return -1;
    memcpy(buf, v, vlen + 1);
    return 1;
  }

  // A file under a directory that is itself a runfile is not listed;
  // find the longest listed ancestor and append the remainder.
  if (rf->manifest_count > 0) {
    size_t prefix_end = path_len;
    while (prefix_end > 0) {
      size_t i = prefix_end;
      while (i > 0 && path[i - 1] != '/') i--;
      if (i == 0) break;
      prefix_end = i - 1;

      const rf_manifest_entry* ancestor =
          rf_bsearch_manifest_prefix(rf, path, prefix_end);
      if (ancestor) {
        const char* v = ancestor->value;
        size_t vlen = strlen(v);
        size_t rem_len = path_len - prefix_end - 1;
        size_t total = vlen + 1 + rem_len;
        *needed = total;
        if (total + 1 > buf_cap) return -1;
        memcpy(buf, v, vlen);
        buf[vlen] = '/';
        memcpy(buf + vlen + 1, path + prefix_end + 1, rem_len);
        buf[total] = '\0';
        return 1;
      }
    }
  }

  if (rf->directory && rf->directory[0]) {
    size_t dlen = strlen(rf->directory);
    size_t total = dlen + 1 + path_len;
    *needed = total;
    if (total + 1 > buf_cap) return -1;
    memcpy(buf, rf->directory, dlen);
    buf[dlen] = '/';
    memcpy(buf + dlen + 1, path, path_len + 1);
    return 1;
  }
  return 0;
}

// rf_rlocation_unchecked on the concatenation prefix + suffix.
//
// @param rf Handle to look up in.
// @param prefix First part of the path; not NUL-terminated.
// @param prefix_len Length of prefix.
// @param suffix Second part of the path; not NUL-terminated.
// @param suffix_len Length of suffix.
// @param buf Receives the NUL-terminated result when it fits.
// @param buf_cap Size of buf.
// @param needed Receives the result length excluding the NUL.
// @return As rf_rlocation_unchecked, or -2 if the scratch allocation fails.
static int rf_rlocation_unchecked_join(const rf_runfiles* rf,
                                       const char* prefix, size_t prefix_len,
                                       const char* suffix, size_t suffix_len,
                                       char* buf, size_t buf_cap,
                                       size_t* needed) {
  const rf_allocator* a = &rf->alloc;
  *needed = 0;
  size_t total = prefix_len + suffix_len;
  char* key = (char*)rf_a_malloc(a, total + 1);
  if (!key) return -2;
  memcpy(key, prefix, prefix_len);
  if (suffix_len) memcpy(key + prefix_len, suffix, suffix_len);
  key[total] = '\0';
  int r = rf_rlocation_unchecked(rf, key, buf, buf_cap, needed);
  rf_a_free(a, key);
  return r;
}

// Frees a handle in any state of construction.
//
// @param rf Handle to free, or NULL for a no-op.
static void rf_free_impl(rf_runfiles* rf) {
  if (!rf) return;
  // Copy the allocator out before rf itself is freed.
  rf_allocator a = rf->alloc;
  rf_a_free(&a, rf->directory);
  rf_a_free(&a, rf->manifest_file);
  rf_a_free(&a, rf->source_repository);
  for (size_t i = 0; i < rf->manifest_count; i++) {
    rf_a_free(&a, rf->manifest[i].key);
    rf_a_free(&a, rf->manifest[i].value);
  }
  rf_a_free(&a, rf->manifest);
  for (size_t i = 0; i < rf->repo_map_count; i++) {
    rf_a_free(&a, rf->repo_map[i].target_apparent);
    rf_a_free(&a, rf->repo_map[i].source_repo);
    rf_a_free(&a, rf->repo_map[i].value);
  }
  rf_a_free(&a, rf->repo_map);
  rf_a_free(&a, rf);
}

rf_runfiles* rf_create(const rf_allocator* alloc, const char* argv0,
                       const char* manifest, const char* dir,
                       const char* source_repo, char* err, size_t err_len) {
  if (!alloc) alloc = &g_libc_allocator;
  if (!argv0) argv0 = "";

  char* resolved_manifest = NULL;
  char* resolved_directory = NULL;
  rf_status s = rf_paths_from(argv0, manifest, dir, NULL, NULL, NULL, alloc,
                              &resolved_manifest, &resolved_directory);
  if (s == RF_ERR_ALLOC) {
    rf_set_err(err, err_len, "%s", kErrOutOfMemory);
    return NULL;
  }
  if (s != RF_OK) {
    rf_set_err(err, err_len, "ERROR: cannot find runfiles (argv0=\"%s\")",
               argv0);
    return NULL;
  }

  rf_runfiles* rf = (rf_runfiles*)rf_a_malloc(alloc, sizeof(rf_runfiles));
  if (!rf) {
    rf_a_free(alloc, resolved_manifest);
    rf_a_free(alloc, resolved_directory);
    rf_set_err(err, err_len, "%s", kErrOutOfMemory);
    return NULL;
  }
  memset(rf, 0, sizeof(*rf));
  rf->alloc = *alloc;

  // The handle takes ownership of the resolved paths. A path that was not
  // found is stored as "" so that rf_env_var_value never returns NULL.
  rf->manifest_file =
      resolved_manifest ? resolved_manifest : rf_a_strdup(alloc, "");
  rf->directory =
      resolved_directory ? resolved_directory : rf_a_strdup(alloc, "");
  rf->source_repository = rf_a_strdup(alloc, source_repo ? source_repo : "");
  if (!rf->manifest_file || !rf->directory || !rf->source_repository) {
    rf_set_err(err, err_len, "%s", kErrOutOfMemory);
    rf_free_impl(rf);
    return NULL;
  }

  if (rf->manifest_file[0]) {
    s = rf_parse_manifest_into(rf->manifest_file, rf_build_manifest_cb, rf,
                               err, err_len, alloc);
    if (s != RF_OK) {
      // RF_ERR_IO and RF_ERR_FORMAT have already written their message.
      if (s == RF_ERR_ALLOC || s == RF_ERR_CALLBACK)
        rf_set_err(err, err_len, "%s", kErrOutOfMemory);
      rf_free_impl(rf);
      return NULL;
    }
    // Bazel writes every runfiles path exactly once, so the lookup does not
    // depend on the sort being stable.
    if (rf->manifest_count > 1)
      qsort(rf->manifest, rf->manifest_count, sizeof(rf_manifest_entry),
            rf_manifest_qsort_cmp);
  }

  {
    char stack_buf[4096];
    char* heap_buf = NULL;
    char* buf = stack_buf;
    size_t cap = sizeof(stack_buf);
    size_t needed = 0;
    int r = rf_rlocation_unchecked(rf, "_repo_mapping", buf, cap, &needed);
    if (r == -1) {
      heap_buf = (char*)rf_a_malloc(alloc, needed + 1);
      if (!heap_buf) {
        rf_set_err(err, err_len, "%s", kErrOutOfMemory);
        rf_free_impl(rf);
        return NULL;
      }
      buf = heap_buf;
      cap = needed + 1;
      r = rf_rlocation_unchecked(rf, "_repo_mapping", buf, cap, &needed);
    }
    if (r == 1 && buf[0]) {
      s = rf_parse_repo_mapping_into(buf, rf_build_repo_map_cb, rf, err,
                                     err_len, alloc);
      if (s != RF_OK) {
        if (s == RF_ERR_ALLOC || s == RF_ERR_CALLBACK)
          rf_set_err(err, err_len, "%s", kErrOutOfMemory);
        rf_a_free(alloc, heap_buf);
        rf_free_impl(rf);
        return NULL;
      }
      if (rf->repo_map_count > 1)
        qsort(rf->repo_map, rf->repo_map_count, sizeof(rf_repo_entry),
              rf_repo_qsort_cmp);
    }
    rf_a_free(alloc, heap_buf);
  }

  return rf;
}

// Shared body of rf_create_from_env and rf_create_for_test: reads two
// environment variables and hands them to rf_create. An unset variable
// reads as "".
//
// @param alloc Allocator, or NULL for libc.
// @param argv0 argv[0], or "" if unknown.
// @param manifest_var Name of the variable holding the manifest path.
// @param dir_var Name of the variable holding the runfiles directory.
// @param source_repo Default source repository.
// @param err Optional buffer for the error message.
// @param err_len Size of err.
// @return As rf_create.
static rf_runfiles* rf_create_from_vars(const rf_allocator* alloc,
                                        const char* argv0,
                                        const char* manifest_var,
                                        const char* dir_var,
                                        const char* source_repo, char* err,
                                        size_t err_len) {
  if (!alloc) alloc = &g_libc_allocator;
  char* mf = NULL;
  char* dir = NULL;
  if (rf_getenv_alloc(alloc, manifest_var, &mf) != RF_OK ||
      rf_getenv_alloc(alloc, dir_var, &dir) != RF_OK) {
    rf_a_free(alloc, mf);
    rf_set_err(err, err_len, "%s", kErrOutOfMemory);
    return NULL;
  }
  rf_runfiles* r = rf_create(alloc, argv0, mf ? mf : "", dir ? dir : "",
                             source_repo, err, err_len);
  rf_a_free(alloc, mf);
  rf_a_free(alloc, dir);
  return r;
}

rf_runfiles* rf_create_from_env(const rf_allocator* alloc, const char* argv0,
                                const char* source_repo, char* err,
                                size_t err_len) {
  return rf_create_from_vars(alloc, argv0, "RUNFILES_MANIFEST_FILE",
                             "RUNFILES_DIR", source_repo, err, err_len);
}

rf_runfiles* rf_create_for_test(const rf_allocator* alloc,
                                const char* source_repo, char* err,
                                size_t err_len) {
  return rf_create_from_vars(alloc, "", "RUNFILES_MANIFEST_FILE",
                             "TEST_SRCDIR", source_repo, err, err_len);
}

void rf_free(rf_runfiles* rf) { rf_free_impl(rf); }

// Compares an entry against a lookup key.
//
// @param e Entry to compare.
// @param target_apparent Lookup key's apparent repository name bytes.
// @param ta_len Length of target_apparent.
// @param source_repo Lookup key's source repository name bytes.
// @param sr_len Length of source_repo.
// @return Negative, zero, or positive as e sorts before, equal to, or after
//   the key.
static int rf_cmp_lookup_key(const rf_repo_entry* e,
                             const char* target_apparent, size_t ta_len,
                             const char* source_repo, size_t sr_len) {
  return rf_repo_key_cmp(e->target_apparent, e->ta_len, e->source_repo,
                         e->sr_len, target_apparent, ta_len, source_repo,
                         sr_len);
}

// Binary search of the sorted repo map.
//
// @param rf Handle whose repo map to search.
// @param target_apparent Lookup key's apparent repository name bytes.
// @param ta_len Length of target_apparent.
// @param source_repo Lookup key's source repository name bytes.
// @param sr_len Length of source_repo.
// @return Index of the first entry greater than the key, or repo_map_count
//   if there is none.
static size_t rf_rm_upper_bound(const rf_runfiles* rf,
                                const char* target_apparent, size_t ta_len,
                                const char* source_repo, size_t sr_len) {
  size_t lo = 0, hi = rf->repo_map_count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    int cmp = rf_cmp_lookup_key(&rf->repo_map[mid], target_apparent, ta_len,
                                source_repo, sr_len);
    if (cmp <= 0)
      lo = mid + 1;
    else
      hi = mid;
  }
  return lo;
}

// @param r Return value of rf_rlocation_unchecked or
//   rf_rlocation_unchecked_join.
// @return The corresponding public status.
static rf_rlocation_status rf_map_unchecked_status(int r) {
  switch (r) {
    case 1:
      return RF_RLOCATION_OK;
    case 0:
      return RF_RLOCATION_NOT_FOUND;
    case -1:
      return RF_RLOCATION_BUF_TOO_SMALL;
    default:
      return RF_RLOCATION_ALLOC_FAILED;
  }
}

rf_rlocation_status rf_rlocation(const rf_runfiles* rf, const char* path,
                                 const char* source_repository, char* buf,
                                 size_t buf_cap, size_t* needed) {
  size_t local_needed = 0;
  if (!needed) needed = &local_needed;
  *needed = 0;

  if (!rf || !path) return RF_RLOCATION_INVALID_PATH;
  if (!rf_path_is_rlocation_valid(path)) return RF_RLOCATION_INVALID_PATH;

  if (rf_is_absolute(path)) {
    size_t plen = strlen(path);
    *needed = plen;
    if (plen + 1 > buf_cap) return RF_RLOCATION_BUF_TOO_SMALL;
    memcpy(buf, path, plen + 1);
    return RF_RLOCATION_OK;
  }

  const char* sr =
      source_repository ? source_repository : rf->source_repository;
  size_t sr_len = strlen(sr);

  const char* slash = strchr(path, '/');
  if (!slash || rf->repo_map_count == 0) {
    return rf_map_unchecked_status(
        rf_rlocation_unchecked(rf, path, buf, buf_cap, needed));
  }

  size_t first_slash = (size_t)(slash - path);
  size_t ub = rf_rm_upper_bound(rf, path, first_slash, sr, sr_len);
  // The floor is the largest entry <= the lookup key. When every entry is
  // greater, the first entry is still checked because it may be a wildcard
  // for this target_apparent.
  size_t floor = (ub == 0) ? 0 : ub - 1;
  const rf_repo_entry* e = &rf->repo_map[floor];
  int cmp = rf_cmp_lookup_key(e, path, first_slash, sr, sr_len);
  const char* suffix = path + first_slash;
  size_t suffix_len = strlen(suffix);
  // A wildcard entry matches when its target_apparent equals ours, its
  // source_repo ends in '*', and ours starts with the part before the '*'.
  int wildcard_match = e->ta_len == first_slash &&
                       memcmp(e->target_apparent, path, first_slash) == 0 &&
                       e->sr_len > 0 && e->source_repo[e->sr_len - 1] == '*' &&
                       e->sr_len - 1 <= sr_len &&
                       memcmp(e->source_repo, sr, e->sr_len - 1) == 0;
  int r;
  if (cmp == 0 || wildcard_match) {
    r = rf_rlocation_unchecked_join(rf, e->value, e->value_len, suffix,
                                    suffix_len, buf, buf_cap, needed);
  } else {
    r = rf_rlocation_unchecked(rf, path, buf, buf_cap, needed);
  }
  return rf_map_unchecked_status(r);
}

// JAVA_RUNFILES duplicates RUNFILES_DIR for the Java launcher.
static const char* const kRfEnvKeys[RF_NUM_ENV_VARS] = {
    "RUNFILES_MANIFEST_FILE", "RUNFILES_DIR", "JAVA_RUNFILES"};

int rf_env_vars_count(void) { return RF_NUM_ENV_VARS; }

const char* rf_env_var_key(int index) {
  if (index < 0 || index >= RF_NUM_ENV_VARS) return NULL;
  return kRfEnvKeys[index];
}

const char* rf_env_var_value(const rf_runfiles* rf, int index) {
  if (!rf || index < 0 || index >= RF_NUM_ENV_VARS) return NULL;
  return (index == 0) ? rf->manifest_file : rf->directory;
}
