# Copyright 2024 The Bazel Authors. All rights reserved.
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
"""Tests for the cc_args rule."""

load("@bazel_skylib//rules/directory:providers.bzl", "DirectoryInfo")
load(
    "//cc:cc_toolchain_config_lib.bzl",
    "env_entry",
    "env_set",
    "flag_group",
    "flag_set",
)
load(
    "//cc/toolchains:cc_toolchain_info.bzl",
    "ActionTypeInfo",
    "ArgsInfo",
    "ArgsListInfo",
)
load(
    "//cc/toolchains/impl:legacy_converter.bzl",
    "convert_args",
)
load(
    "//cc/toolchains/impl:nested_args.bzl",
    "format_dict_values",
)
load("//tests/rule_based_toolchain:generics.bzl", "struct_subject")
load("//tests/rule_based_toolchain:helpers.bzl", "path_pattern")
load(
    "//tests/rule_based_toolchain:subjects.bzl",
    "result_fn_wrapper",
    "subjects",
)

visibility("private")

_SIMPLE_FILES = [
    "tests/rule_based_toolchain/testdata/file1",
    "tests/rule_based_toolchain/testdata/multiple1",
    "tests/rule_based_toolchain/testdata/multiple2",
]
_TOOL_DIRECTORY = "tests/rule_based_toolchain/testdata"
_OVERRIDDEN_MIN_OS = "-mmacosx-version-min=13.0"
_MIN_OS_FLAG = Label("//tests/rule_based_toolchain/args:macos_min_os_flag")

_CONVERTED_ARGS = subjects.struct(
    flag_sets = subjects.collection,
    env_sets = subjects.collection,
)

def _simple_test(env, targets):
    simple = env.expect.that_target(targets.simple).provider(ArgsInfo)
    simple.actions().contains_exactly([
        targets.c_compile.label,
        targets.cpp_compile.label,
    ])
    simple.env().entries().contains_exactly({"BAR": "bar"})
    simple.files().contains_exactly(_SIMPLE_FILES)

    c_compile = env.expect.that_value(targets.simple[ArgsListInfo], factory = subjects.args_by_action).get(
        targets.c_compile[ActionTypeInfo],
    )
    c_compile.args().contains_exactly([targets.simple[ArgsInfo]])
    c_compile.files().contains_exactly(_SIMPLE_FILES)

    converted = env.expect.that_value(
        convert_args(targets.simple[ArgsInfo]),
        factory = _CONVERTED_ARGS,
    )
    converted.env_sets().contains_exactly([env_set(
        actions = ["c_compile", "cpp_compile"],
        env_entries = [env_entry(key = "BAR", value = "bar")],
    )])

    converted.flag_sets().contains_exactly([flag_set(
        actions = ["c_compile", "cpp_compile"],
        flag_groups = [flag_group(flags = ["--foo", "foo"])],
    )])

def _env_only_test(env, targets):
    env_only = env.expect.that_target(targets.env_only).provider(ArgsInfo)
    env_only.actions().contains_exactly([
        targets.c_compile.label,
        targets.cpp_compile.label,
    ])
    env_only.env().entries().contains_exactly({"BAR": "bar"})
    env_only.files().contains_exactly(_SIMPLE_FILES)

    c_compile = env.expect.that_value(targets.simple[ArgsListInfo], factory = subjects.args_by_action).get(
        targets.c_compile[ActionTypeInfo],
    )
    c_compile.files().contains_exactly(_SIMPLE_FILES)

    converted = env.expect.that_value(
        convert_args(targets.env_only[ArgsInfo]),
        factory = _CONVERTED_ARGS,
    )
    converted.env_sets().contains_exactly([env_set(
        actions = ["c_compile", "cpp_compile"],
        env_entries = [env_entry(key = "BAR", value = "bar")],
    )])

    converted.flag_sets().contains_exactly([])

def _env_only_requires_test(env, targets):
    env_only = env.expect.that_target(targets.env_only_requires).provider(ArgsInfo)
    env_only.actions().contains_at_least([
        Label("//cc/toolchains/actions:c_compile"),
        Label("//cc/toolchains/actions:cpp_compile"),
    ])
    env_only.env().entries().contains_exactly(
        {"BAR": "%{dependency_file}"},
    )

    converted = env.expect.that_value(
        convert_args(targets.env_only_requires[ArgsInfo]),
        factory = _CONVERTED_ARGS,
    )

    converted.env_sets().contains_exactly([env_set(
        actions = [
            "assemble",
            "c++-compile",
            "c++-header-parsing",
            "c++-module-codegen",
            "c++-module-compile",
            "c-compile",
            "clif-match",
            "linkstamp-compile",
            "lto-backend",
            "objc++-compile",
            "objc-compile",
            "preprocess-assemble",
        ],
        env_entries = [env_entry(
            key = "BAR",
            value = "%{dependency_file}",
            expand_if_available = "dependency_file",
        )],
    )])

    converted.flag_sets().contains_exactly([])

    void_env_only = env.expect.that_target(targets.env_only_requires_void).provider(ArgsInfo)
    void_env_only.actions().contains_exactly([
        Label("//cc/toolchains/actions:cpp_link_executable"),
    ])
    void_env_only.env().entries().contains_exactly(
        {"STRIP_DEBUG_SYMBOLS": "1"},
    )
    void_env_only.env().requires_not_none().some().equals("strip_debug_symbols")

    converted_void = env.expect.that_value(
        convert_args(targets.env_only_requires_void[ArgsInfo]),
        factory = _CONVERTED_ARGS,
    )

    converted_void.env_sets().contains_exactly([env_set(
        actions = ["c++-link-executable"],
        env_entries = [env_entry(
            key = "STRIP_DEBUG_SYMBOLS",
            value = "1",
            expand_if_available = "strip_debug_symbols",
        )],
    )])

    converted_void.flag_sets().contains_exactly([])

def _with_dir_test(env, targets):
    with_dir = env.expect.that_target(targets.with_dir).provider(ArgsInfo)
    with_dir.allowlist_include_directories().contains_exactly([_TOOL_DIRECTORY])
    with_dir.files().contains_exactly([])

    c_compile = env.expect.that_value(targets.with_dir[ArgsListInfo], factory = subjects.args_by_action).get(
        targets.c_compile[ActionTypeInfo],
    )
    c_compile.files().contains_exactly([])

def _with_dir_and_data_test(env, targets):
    with_dir = env.expect.that_target(targets.with_dir_and_data).provider(ArgsInfo)
    with_dir.allowlist_include_directories().contains_exactly([_TOOL_DIRECTORY])
    with_dir.files().contains_at_least(_SIMPLE_FILES)

    c_compile = env.expect.that_value(targets.with_dir_and_data[ArgsListInfo], factory = subjects.args_by_action).get(
        targets.c_compile[ActionTypeInfo],
    )
    c_compile.files().contains_at_least(_SIMPLE_FILES)

def _directory_format_in_args_test(env, targets):
    dir_args = env.expect.that_target(targets.directory_format_in_args).provider(ArgsInfo)
    dir_args.actions().contains_exactly([
        targets.c_compile.label,
        targets.cpp_compile.label,
    ])

    converted = env.expect.that_value(
        convert_args(targets.directory_format_in_args[ArgsInfo]),
        factory = _CONVERTED_ARGS,
    )
    converted.flag_sets().contains_exactly([flag_set(
        actions = ["c_compile", "cpp_compile"],
        flag_groups = [flag_group(flags = ["-resource-dir=" + path_pattern(targets.directory[DirectoryInfo].path)])],
    )])

def _build_setting_format_test(env, targets):
    build_setting = env.expect.that_target(targets.build_setting_format).provider(ArgsInfo)
    build_setting.actions().contains_exactly([
        targets.c_compile.label,
        targets.cpp_compile.label,
    ])
    build_setting.env().entries().contains_exactly({"APPLE_MIN_OS": "-mmacosx-version-min=12.0"})

    converted = env.expect.that_value(
        convert_args(targets.build_setting_format[ArgsInfo]),
        factory = _CONVERTED_ARGS,
    )
    converted.env_sets().contains_exactly([env_set(
        actions = ["c_compile", "cpp_compile"],
        env_entries = [env_entry(key = "APPLE_MIN_OS", value = "-mmacosx-version-min=12.0")],
    )])
    converted.flag_sets().contains_exactly([flag_set(
        actions = ["c_compile", "cpp_compile"],
        flag_groups = [flag_group(flags = ["-mmacosx-version-min=12.0"])],
    )])

def _build_setting_format_override_test(env, targets):
    build_setting = env.expect.that_target(targets.build_setting_format).provider(ArgsInfo)
    build_setting.actions().contains_exactly([
        targets.c_compile.label,
        targets.cpp_compile.label,
    ])
    build_setting.env().entries().contains_exactly({"APPLE_MIN_OS": _OVERRIDDEN_MIN_OS})

    converted = env.expect.that_value(
        convert_args(targets.build_setting_format[ArgsInfo]),
        factory = _CONVERTED_ARGS,
    )
    converted.env_sets().contains_exactly([env_set(
        actions = ["c_compile", "cpp_compile"],
        env_entries = [env_entry(key = "APPLE_MIN_OS", value = _OVERRIDDEN_MIN_OS)],
    )])
    converted.flag_sets().contains_exactly([flag_set(
        actions = ["c_compile", "cpp_compile"],
        flag_groups = [flag_group(flags = [_OVERRIDDEN_MIN_OS])],
    )])

TARGETS = [
    ":simple",
    ":some_variable",
    ":env_only",
    ":env_only_requires",
    ":env_only_requires_void",
    ":build_setting_format",
    ":with_dir",
    ":with_dir_and_data",
    ":with_make_vars",
    ":with_make_vars_env",
    ":iterate_over_optional",
    ":fdo_instrument_path",
    ":cs_fdo_instrument_path",
    ":fdo_profile_path",
    ":fdo_prefetch_hints_path",
    ":propeller_compile_args",
    ":propeller_link_args",
    ":good_env_format",
    ":good_env_format_optional",
    ":genrule_data_with_env_format",
    ":generated_file",
    ":directory_format_in_args",
    "//tests/rule_based_toolchain/actions:c_compile",
    "//tests/rule_based_toolchain/actions:cpp_compile",
    "//tests/rule_based_toolchain/testdata:directory",
    "//tests/rule_based_toolchain/testdata:subdirectory_1",
    "//tests/rule_based_toolchain/testdata:bin_wrapper",
]

def _format_dict_values(args, format, must_use = [], fail = fail):
    # return the formatted dict as a list because the test framework
    # doesn't appear to support dicts
    formatted, used_items = format_dict_values(args, format, must_use = must_use, fail = fail)
    return struct(
        env = formatted.items(),
        used_items = used_items,
    )

def _expect_that_formatted(env, args, format, must_use = [], expr = None):
    return env.expect.that_value(
        result_fn_wrapper(_format_dict_values)(args, format, must_use = must_use),
        factory = subjects.result(struct_subject(
            env = subjects.collection,
            used_items = subjects.collection,
        )),
        expr = expr or "format_dict_values(%r, %r)" % (args, format),
    )

def _format_dict_values_test(env, targets):
    res = _expect_that_formatted(
        env,
        {"foo": "bar"},
        {},
    ).ok()
    res.env().contains_exactly([
        ("foo", "bar"),
    ])
    res.used_items().contains_exactly([])

    res = _expect_that_formatted(
        env,
        {"foo": "{bar}"},
        {"bar": targets.directory},
    ).ok()
    res.env().contains_exactly([
        ("foo", path_pattern(targets.directory[DirectoryInfo].path)),
    ])
    res.used_items().contains_exactly(["bar"])

    res = _expect_that_formatted(
        env,
        {"foo": "{bar}"},
        {"bar": targets.bin_wrapper},
    ).ok()
    res.env().contains_exactly([
        ("foo", path_pattern(targets.bin_wrapper[DefaultInfo].files.to_list()[0].path)),
    ])
    res.used_items().contains_exactly(["bar"])

    res = _expect_that_formatted(
        env,
        {
            "bat": "{quuz}",
            "baz": "{qux}",
            "foo": "{bar}",
        },
        {
            "bar": targets.directory,
            "quuz": targets.subdirectory_1,
            "qux": targets.bin_wrapper,
        },
    ).ok()
    res.env().contains_exactly([
        ("foo", path_pattern(targets.directory[DirectoryInfo].path)),
        ("baz", path_pattern(targets.bin_wrapper[DefaultInfo].files.to_list()[0].path)),
        ("bat", path_pattern(targets.subdirectory_1[DirectoryInfo].path)),
    ])
    res.used_items().contains_exactly(["bar", "quuz", "qux"])

    _expect_that_formatted(
        env,
        {"foo": "{bar}"},
        {"bar": targets.some_variable},
    ).ok()

    _expect_that_formatted(
        env,
        {"foo": "{bar"},
        {},
    ).err().equals('Unmatched { in "{bar"')

    _expect_that_formatted(
        env,
        {"foo": "bar}"},
        {},
    ).err().equals('Unexpected } in "bar}"')

    _expect_that_formatted(
        env,
        {"foo": "{bar}"},
        {},
    ).err().contains('Unknown variable "bar" in format string "{bar}"')

    _expect_that_formatted(
        env,
        {"foo": "{var} {var}"},
        {"var": targets.directory},
    ).err().contains('"{var} {var}" contained multiple variables')

    _expect_that_formatted(
        env,
        {},
        {"var": targets.some_variable},
        must_use = ["var"],
    ).err().contains('"var" was not used')

def _genrule_data_with_env_format_test(env, targets):
    genrule_args = env.expect.that_target(targets.genrule_data_with_env_format).provider(ArgsInfo)
    genrule_args.actions().contains_exactly([
        targets.c_compile.label,
        targets.cpp_compile.label,
    ])
    genrule_args.env().entries().contains_exactly({
        "GENERATED_PATH": path_pattern(targets.generated_file[DefaultInfo].files.to_list()[0].path),
    })
    genrule_args.files().contains_exactly(["tests/rule_based_toolchain/args/generated_file.txt"])

def _good_env_format_test(env, targets):
    good_env = env.expect.that_target(targets.good_env_format).provider(ArgsInfo)
    good_env.env().entries().contains_exactly({"FOO": "%{gcov_gcno_file}"})

    converted = env.expect.that_value(
        convert_args(targets.good_env_format[ArgsInfo]),
        factory = _CONVERTED_ARGS,
    )
    converted.env_sets().contains_exactly([env_set(
        actions = [
            "assemble",
            "c++-compile",
            "c++-header-parsing",
            "c++-module-codegen",
            "c++-module-compile",
            "c-compile",
            "clif-match",
            "linkstamp-compile",
            "lto-backend",
            "objc++-compile",
            "objc-compile",
            "preprocess-assemble",
        ],
        env_entries = [env_entry(
            key = "FOO",
            value = "%{gcov_gcno_file}",
        )],
    )])

def _with_make_vars_test(env, targets):
    converted = env.expect.that_value(
        convert_args(targets.with_make_vars[ArgsInfo]),
        factory = _CONVERTED_ARGS,
    )
    converted.flag_sets().contains_exactly([flag_set(
        actions = ["c_compile", "cpp_compile"],
        flag_groups = [flag_group(flags = ["--path=/usr/local", "-DFOO"])],
    )])

def _with_make_vars_env_test(env, targets):
    make_vars_env = env.expect.that_target(targets.with_make_vars_env).provider(ArgsInfo)
    make_vars_env.env().entries().contains_exactly({"MY_ENV": "/usr/local/bin"})

def _good_env_format_optional_test(env, targets):
    """Test that env formatting works with optional types."""
    good_env_optional = env.expect.that_target(targets.good_env_format_optional).provider(ArgsInfo)
    good_env_optional.env().entries().contains_exactly({"FOO": "%{dependency_file}"})

    converted = env.expect.that_value(
        convert_args(targets.good_env_format_optional[ArgsInfo]),
        factory = _CONVERTED_ARGS,
    )
    converted.env_sets().contains_exactly([env_set(
        actions = [
            "assemble",
            "c++-compile",
            "c++-header-parsing",
            "c++-module-codegen",
            "c++-module-compile",
            "c-compile",
            "clif-match",
            "linkstamp-compile",
            "lto-backend",
            "objc++-compile",
            "objc-compile",
            "preprocess-assemble",
        ],
        env_entries = [env_entry(
            key = "FOO",
            value = "%{dependency_file}",
            expand_if_available = "dependency_file",
        )],
    )])

def _cpp20_module_fdo_args_test(env, targets):
    for target in [
        targets.fdo_instrument_path,
        targets.cs_fdo_instrument_path,
        targets.fdo_profile_path,
        targets.fdo_prefetch_hints_path,
    ]:
        flag_sets = convert_args(target[ArgsInfo]).flag_sets
        env.expect.that_collection(flag_sets[0].actions).contains_exactly([
            "c++20-module-compile",
            "c++20-module-codegen",
        ])
        env.expect.that_str(flag_sets[0].flag_groups[0].expand_if_available).equals(target.label.name)

def _propeller_profile_args_test(env, targets):
    compile_args = env.expect.that_value(
        convert_args(targets.propeller_compile_args[ArgsInfo]),
        factory = _CONVERTED_ARGS,
    )
    compile_args.flag_sets().contains_exactly([flag_set(
        actions = ["c++-compile", "c-compile", "lto-backend"],
        flag_groups = [flag_group(
            flags = ["-fbasic-block-sections=list=%{propeller_optimize_cc_path}"],
            expand_if_available = "propeller_optimize_cc_path",
        )],
    )])

    link_args = env.expect.that_value(
        convert_args(targets.propeller_link_args[ArgsInfo]),
        factory = _CONVERTED_ARGS,
    )
    link_args.flag_sets().contains_exactly([flag_set(
        actions = ["c++-link-executable"],
        flag_groups = [flag_group(
            flags = ["-Wl,--symbol-ordering-file=%{propeller_optimize_ld_path}"],
            expand_if_available = "propeller_optimize_ld_path",
        )],
    )])

# @unsorted-dict-items
TESTS = {
    "simple_test": _simple_test,
    "format_dict_values_test": _format_dict_values_test,
    "env_only_test": _env_only_test,
    "env_only_requires_test": _env_only_requires_test,
    "with_dir_test": _with_dir_test,
    "with_dir_and_data_test": _with_dir_and_data_test,
    "genrule_data_with_env_format_test": _genrule_data_with_env_format_test,
    "directory_format_in_args_test": _directory_format_in_args_test,
    "build_setting_format_test": _build_setting_format_test,
    "build_setting_format_override_test": struct(
        impl = _build_setting_format_override_test,
        config_settings = {str(_MIN_OS_FLAG): _OVERRIDDEN_MIN_OS},
    ),
    "good_env_format_test": _good_env_format_test,
    "good_env_format_optional_test": _good_env_format_optional_test,
    "cpp20_module_fdo_args_test": _cpp20_module_fdo_args_test,
    "propeller_profile_args_test": _propeller_profile_args_test,
    "with_make_vars_test": _with_make_vars_test,
    "with_make_vars_env_test": _with_make_vars_env_test,
}
