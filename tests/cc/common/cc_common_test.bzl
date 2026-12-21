"""Tests for cc_common APIs"""

load("@bazel_features//:features.bzl", "bazel_features")
load("@rules_testing//lib:analysis_test.bzl", "test_suite")
load("@rules_testing//lib:truth.bzl", "matching")
load("@rules_testing//lib:util.bzl", "TestingAspectInfo", "util")
load("//cc:action_names.bzl", "ACTION_NAMES")
load("//cc:cc_binary.bzl", "cc_binary")
load("//cc:cc_library.bzl", "cc_library")
load("//cc:find_cc_toolchain.bzl", "find_cc_toolchain", "use_cc_toolchain")
load("//cc/common:cc_common.bzl", "cc_common")
load("//cc/common:cc_helper.bzl", "cc_helper")
load("//cc/common:cc_info.bzl", "CcInfo")
load("//cc/private/link:create_extra_link_time_library.bzl", "build_libraries", "create_extra_link_time_libraries", "create_extra_link_time_library", "merge_extra_link_time_libraries")  # buildifier: disable=bzl-visibility
load("//tests/cc/testutil:cc_analysis_test.bzl", "cc_analysis_test")
load("//tests/cc/testutil:cc_info_subject.bzl", "cc_info_subject")

def _test_create_linker_input_tuple_flags(env):
    for flags in [
        ("-framework", "Foo", "-framework", "Bar"),
        [("-framework", "Foo"), ("-framework", "Bar")],
    ]:
        linker_input = cc_common.create_linker_input(owner = env.ctx.label, user_link_flags = flags)
        env.expect.that_collection(linker_input.user_link_flags).contains_exactly(["-framework", "Foo", "-framework", "Bar"]).in_order()

def _def_file_impl(ctx):
    # Call the helper directly so the test also exercises Bazel's native CcToolchainInfo.
    toolchain = find_cc_toolchain(ctx)
    features = cc_common.configure_features(ctx = ctx, cc_toolchain = toolchain)
    out = cc_helper.generate_def_file(
        ctx,
        def_parser = None,
        object_files = [],
        dll_name = "lib.dll",
        cc_toolchain = toolchain,
        feature_configuration = features,
    )
    return [DefaultInfo(files = depset([out]))]

_def_file = rule(
    implementation = _def_file_impl,
    fragments = ["cpp"],
    toolchains = use_cc_toolchain(),
)

def _test_legacy_def_file_inputs(name):
    util.helper_target(_def_file, name = name + "/def")
    cc_analysis_test(
        name = name,
        impl = _test_legacy_def_file_inputs_impl,
        target = name + "/def",
        with_action_configs = [ACTION_NAMES.generate_def_file],
    )

def _test_legacy_def_file_inputs_impl(env, target):
    action = env.expect.that_target(target).action_named("DefParser")
    action.inputs().contains_predicate(matching.file_basename_equals("everything-multilib-src"))

def _test_same_cc_file_twice(name):
    util.helper_target(
        native.filegroup,
        name = name + "/a1",
        srcs = ["a.cc"],
    )
    util.helper_target(
        native.filegroup,
        name = name + "/a2",
        srcs = ["a.cc"],
    )
    util.helper_target(
        cc_library,
        name = name + "/a",
        srcs = [
            name + "/a1",
            name + "/a2",
        ],
    )

    cc_analysis_test(
        name = name,
        impl = _test_same_cc_file_twice_impl,
        target = name + "/a",
        expect_failure = True,
    )

def _test_same_cc_file_twice_impl(env, target):
    expected_msg = "Artifact '{package}/a.cc' is duplicated".format(package = target.label.package)
    env.expect.that_target(target).failures().contains_predicate(
        matching.custom(
            "contains '{}'".format(expected_msg),
            lambda s: expected_msg in s,
        ),
    )

def _test_same_header_file_twice(name):
    util.helper_target(
        native.filegroup,
        name = name + "/a1",
        srcs = ["a.h"],
    )
    util.helper_target(
        native.filegroup,
        name = name + "/a2",
        srcs = ["a.h"],
    )
    util.helper_target(
        cc_library,
        name = name + "/a",
        srcs = [
            "a.cc",
            name + "/a1",
            name + "/a2",
        ],
        features = ["parse_headers"],
    )

    cc_analysis_test(
        name = name,
        impl = _test_same_header_file_twice_impl,
        target = name + "/a",
    )

def _test_same_header_file_twice_impl(env, target):
    env.expect.that_target(target).failures().contains_exactly([])

def _test_isolated_includes(name):
    util.helper_target(
        cc_library,
        name = name + "/bang",
        srcs = ["bang.cc"],
        includes = ["bang_includes"],
    )

    cc_analysis_test(
        name = name,
        impl = _test_isolated_includes_impl,
        target = name + "/bang",
    )

def _test_isolated_includes_impl(env, target):
    # Tests the (immediate) effect of declaring the includes attribute on a
    # cc_library.
    includes_root = target.label.package + "/bang_includes"

    subject = cc_info_subject.from_target(env, target)

    expected_includes = [
        includes_root,
        target[TestingAspectInfo].bin_path + "/" + includes_root,
    ]

    if bazel_features.cc.cc_common_is_in_rules_cc:
        # Relevant: https://github.com/bazelbuild/bazel/pull/25750:
        # "Use includes instead of system_includes for includes attr"
        subject.compilation_context().include_dirs().contains_at_least(expected_includes)
    else:
        subject.compilation_context().system_include_dirs().contains_at_least(expected_includes)

def _no_virtual_includes_impl(env, target):
    subject = cc_info_subject.from_target(env, target)

    # The include dir should be the direct stripped path, not a _virtual_includes path.
    include_dirs = subject.compilation_context().include_dirs()
    include_dirs.contains_none_of(
        [matching.custom(
            "contains '_virtual_includes'",
            lambda s: "_virtual_includes" in s,
        )],
    )

    # The direct public headers should be the original source files, not symlinks.
    direct_public_headers = target[CcInfo].compilation_context.direct_public_headers
    for header in direct_public_headers:
        if "_virtual_includes" in header.path:
            env.expect.meta.add_failure(
                "expected no _virtual_includes in header path",
                "actual: {}".format(header.path),
            )

def _uses_virtual_includes_impl(env, target):
    subject = cc_info_subject.from_target(env, target)

    include_dirs = subject.compilation_context().include_dirs()
    include_dirs.contains_at_least_predicates(
        [matching.custom(
            "contains '_virtual_includes'",
            lambda s: "_virtual_includes" in s,
        )],
    )

def _uses_system_virtual_includes_impl(env, target):
    subject = cc_info_subject.from_target(env, target)
    virtual_includes = matching.custom(
        "contains '_virtual_includes'",
        lambda s: "_virtual_includes" in s,
    )

    subject.compilation_context().system_include_dirs().contains_at_least_predicates([
        virtual_includes,
    ])
    subject.compilation_context().external_include_dirs().contains_none_of([
        virtual_includes,
    ])

def _test_strip_include_prefix_uses_virtual_includes_by_default(name):
    """Tests that strip_include_prefix uses _virtual_includes by default (skip_virtual_includes off)."""
    util.helper_target(
        cc_library,
        name = name + "/lib",
        hdrs = ["v1/foo.h"],
        strip_include_prefix = "v1",
    )

    cc_analysis_test(
        name = name,
        impl = _uses_virtual_includes_impl,
        target = name + "/lib",
    )

def _test_strip_include_prefix_no_virtual_includes_when_enabled(name):
    """Tests that --features=skip_virtual_includes avoids _virtual_includes."""
    util.helper_target(
        cc_library,
        name = name + "/lib",
        hdrs = ["v1/foo.h"],
        strip_include_prefix = "v1",
    )

    cc_analysis_test(
        name = name,
        impl = _no_virtual_includes_impl,
        target = name + "/lib",
        test_features = ["skip_virtual_includes"],
    )

def _test_strip_include_prefix_with_include_prefix_uses_virtual_includes(name):
    """Tests that strip_include_prefix with include_prefix still uses _virtual_includes even when skip is on."""
    util.helper_target(
        cc_library,
        name = name + "/lib",
        hdrs = ["v1/foo.h"],
        strip_include_prefix = "v1",
        include_prefix = "mylib",
    )

    cc_analysis_test(
        name = name,
        impl = _uses_virtual_includes_impl,
        target = name + "/lib",
        test_features = ["skip_virtual_includes"],
    )

def _test_strip_include_prefix_for_public_headers_uses_system_include_paths(name):
    util.helper_target(
        cc_library,
        name = name + "/lib",
        hdrs = ["v1/foo.h"],
        strip_include_prefix = "v1",
    )

    cc_analysis_test(
        name = name,
        impl = _uses_system_virtual_includes_impl,
        target = name + "/lib",
        config_settings = {
            "//command_line_option:features": ["system_include_paths"],
        },
    )

def _test_strip_include_prefix_for_textual_headers_uses_system_include_paths(name):
    util.helper_target(
        cc_library,
        name = name + "/lib",
        strip_include_prefix = "v1",
        textual_hdrs = ["v1/foo.h"],
    )

    cc_analysis_test(
        name = name,
        impl = _uses_system_virtual_includes_impl,
        target = name + "/lib",
        config_settings = {
            "//command_line_option:features": ["system_include_paths"],
        },
    )

def _test_strip_include_prefix_error_not_under_prefix(name):
    """Tests that headers not under strip_include_prefix produce an error."""
    util.helper_target(
        cc_library,
        name = name + "/lib",
        hdrs = ["other/foo.h"],
        strip_include_prefix = "v1",
    )

    cc_analysis_test(
        name = name,
        impl = _test_strip_include_prefix_error_not_under_prefix_impl,
        target = name + "/lib",
        expect_failure = True,
        test_features = ["skip_virtual_includes"],
    )

def _test_strip_include_prefix_error_not_under_prefix_impl(env, target):
    env.expect.that_target(target).failures().contains_predicate(
        matching.custom(
            "contains 'is not under the specified strip prefix'",
            lambda s: "is not under the specified strip prefix" in s,
        ),
    )

def _merge_cc_infos_impl(ctx):
    return [CcInfo(
        compilation_context = cc_common.merge_compilation_contexts(
            compilation_contexts = [dep[CcInfo].compilation_context for dep in ctx.attr.deps],
        ),
    )]

_merge_cc_infos = rule(
    implementation = _merge_cc_infos_impl,
    attrs = {
        "deps": attr.label_list(providers = [CcInfo]),
    },
)

def _test_direct_virtual_includes_precede_transitive(name):
    """Tests that direct deps' _virtual_includes precede transitive deps' _virtual_includes."""
    util.helper_target(
        cc_library,
        name = name + "/indirect_provider",
        hdrs = ["v1/foo.h"],
        strip_include_prefix = "v1",
        include_prefix = "mylib",
    )
    util.helper_target(
        cc_library,
        name = name + "/middle",
        hdrs = ["middle.h"],
        deps = [name + "/indirect_provider"],
    )
    util.helper_target(
        cc_library,
        name = name + "/direct_provider",
        hdrs = ["v1/foo.h"],
        strip_include_prefix = "v1",
        include_prefix = "mylib",
    )
    util.helper_target(
        cc_library,
        name = name + "/consumer",
        srcs = ["consumer.cc"],
        deps = [
            name + "/middle",
            name + "/direct_provider",
        ],
    )

    cc_analysis_test(
        name = name,
        impl = _test_direct_virtual_includes_precede_transitive_impl,
        target = name + "/consumer",
    )

def _test_direct_virtual_includes_precede_transitive_impl(env, target):
    base = target.label.name[:-len("/consumer")]
    prefix = "_virtual_includes/{}/".format(base)
    direct_suffix = prefix + "direct_provider"
    indirect_suffix = prefix + "indirect_provider"

    virtual_include_dirs = [
        d
        for d in target[CcInfo].compilation_context.includes.to_list()
        if prefix in d
    ]
    env.expect.that_collection(virtual_include_dirs).has_size(2)
    env.expect.that_bool(virtual_include_dirs[0].endswith(direct_suffix)).equals(True)
    env.expect.that_bool(virtual_include_dirs[1].endswith(indirect_suffix)).equals(True)

    files_to_compile = target[OutputGroupInfo].compilation_outputs.to_list()
    env.expect.that_collection(files_to_compile).has_size(1)
    compile_action = env.expect.that_target(target).action_generating(files_to_compile[0].short_path)
    virtual_i_flags = [
        arg
        for arg in compile_action.actual.argv
        if prefix in arg
    ]
    env.expect.that_collection(virtual_i_flags).has_size(2)
    env.expect.that_bool(virtual_i_flags[0].endswith(direct_suffix)).equals(True)
    env.expect.that_bool(virtual_i_flags[1].endswith(indirect_suffix)).equals(True)

def _test_direct_system_virtual_includes_precede_transitive(name):
    """Tests that direct deps' system_includes precede transitive deps' under system_include_paths."""
    util.helper_target(
        cc_library,
        name = name + "/indirect_provider",
        hdrs = ["v1/foo.h"],
        strip_include_prefix = "v1",
        include_prefix = "mylib",
    )
    util.helper_target(
        cc_library,
        name = name + "/middle",
        hdrs = ["middle.h"],
        deps = [name + "/indirect_provider"],
    )
    util.helper_target(
        cc_library,
        name = name + "/direct_provider",
        hdrs = ["v1/foo.h"],
        strip_include_prefix = "v1",
        include_prefix = "mylib",
    )
    util.helper_target(
        cc_library,
        name = name + "/consumer",
        srcs = ["consumer.cc"],
        deps = [
            name + "/middle",
            name + "/direct_provider",
        ],
    )

    cc_analysis_test(
        name = name,
        impl = _test_direct_system_virtual_includes_precede_transitive_impl,
        target = name + "/consumer",
        config_settings = {
            "//command_line_option:features": ["system_include_paths"],
        },
    )

def _test_direct_system_virtual_includes_precede_transitive_impl(env, target):
    base = target.label.name[:-len("/consumer")]
    prefix = "_virtual_includes/{}/".format(base)
    direct_suffix = prefix + "direct_provider"
    indirect_suffix = prefix + "indirect_provider"

    virtual_system_dirs = [
        d
        for d in target[CcInfo].compilation_context.system_includes.to_list()
        if prefix in d
    ]
    env.expect.that_collection(virtual_system_dirs).has_size(2)
    env.expect.that_bool(virtual_system_dirs[0].endswith(direct_suffix)).equals(True)
    env.expect.that_bool(virtual_system_dirs[1].endswith(indirect_suffix)).equals(True)

def _test_direct_virtual_includes_preserve_regular_includes_and_exported_deps(name):
    """Tests that regular includes keep DFS order while exported _virtual_includes precede indirect ones."""
    util.helper_target(
        cc_library,
        name = name + "/transitive_regular",
        hdrs = ["v1/foo.h"],
        includes = ["v1"],
    )
    util.helper_target(
        cc_library,
        name = name + "/indirect_provider",
        hdrs = ["v1/foo.h"],
        strip_include_prefix = "v1",
        include_prefix = "mylib",
    )
    util.helper_target(
        cc_library,
        name = name + "/middle",
        hdrs = ["middle.h"],
        deps = [
            name + "/transitive_regular",
            name + "/indirect_provider",
        ],
    )
    util.helper_target(
        cc_library,
        name = name + "/direct_regular",
        hdrs = ["v2/bar.h"],
        includes = ["v2"],
    )
    util.helper_target(
        cc_library,
        name = name + "/exported_provider",
        hdrs = ["v1/foo.h"],
        strip_include_prefix = "v1",
        include_prefix = "mylib",
    )
    util.helper_target(
        _merge_cc_infos,
        name = name + "/merged_wrapper",
        deps = [name + "/exported_provider"],
    )
    util.helper_target(
        cc_library,
        name = name + "/consumer",
        srcs = ["consumer.cc"],
        deps = [
            name + "/middle",
            name + "/direct_regular",
            name + "/merged_wrapper",
        ],
    )

    cc_analysis_test(
        name = name,
        impl = _test_direct_virtual_includes_preserve_regular_includes_and_exported_deps_impl,
        target = name + "/consumer",
    )

def _test_direct_virtual_includes_preserve_regular_includes_and_exported_deps_impl(env, target):
    base = target.label.name[:-len("/consumer")]
    includes = target[CcInfo].compilation_context.includes.to_list()
    transitive_regular_idx = -1
    direct_regular_idx = -1
    exported_virtual_idx = -1
    indirect_virtual_idx = -1
    for i, d in enumerate(includes):
        if transitive_regular_idx == -1 and d.endswith("/v1"):
            transitive_regular_idx = i
        if direct_regular_idx == -1 and d.endswith("/v2"):
            direct_regular_idx = i
        if exported_virtual_idx == -1 and d.endswith("_virtual_includes/{}/exported_provider".format(base)):
            exported_virtual_idx = i
        if indirect_virtual_idx == -1 and d.endswith("_virtual_includes/{}/indirect_provider".format(base)):
            indirect_virtual_idx = i

    env.expect.that_bool(transitive_regular_idx >= 0).equals(True)
    env.expect.that_bool(direct_regular_idx >= 0).equals(True)
    env.expect.that_bool(exported_virtual_idx >= 0).equals(True)
    env.expect.that_bool(indirect_virtual_idx >= 0).equals(True)

    # Regular includes preserve original DFS order (transitive before later direct, and before virtuals).
    env.expect.that_bool(transitive_regular_idx < exported_virtual_idx).equals(True)
    env.expect.that_bool(transitive_regular_idx < direct_regular_idx).equals(True)

    # Re-exported direct _virtual_includes precede indirect _virtual_includes.
    env.expect.that_bool(exported_virtual_idx < indirect_virtual_idx).equals(True)

def _test_direct_virtual_includes_never_move_behind_regular_includes(name):
    util.helper_target(
        cc_library,
        name = name + "/direct_a_internal",
        hdrs = ["v1/bar.h"],
        includes = ["v1"],
    )
    util.helper_target(
        cc_library,
        name = name + "/direct_a",
        hdrs = ["v1/foo.h"],
        strip_include_prefix = "v1",
        include_prefix = "mylib",
        deps = [name + "/direct_a_internal"],
    )
    util.helper_target(
        cc_library,
        name = name + "/indirect_provider",
        hdrs = ["v2/foo.h"],
        strip_include_prefix = "v2",
        include_prefix = "mylib",
    )
    util.helper_target(
        cc_library,
        name = name + "/middle",
        hdrs = ["middle.h"],
        deps = [
            name + "/direct_a",
            name + "/indirect_provider",
        ],
    )
    util.helper_target(
        cc_library,
        name = name + "/direct_b",
        hdrs = ["v2/bar.h"],
        strip_include_prefix = "v2",
        include_prefix = "other",
    )
    util.helper_target(
        cc_library,
        name = name + "/consumer",
        srcs = ["consumer.cc"],
        deps = [
            name + "/middle",
            name + "/direct_b",
            name + "/direct_a",
        ],
    )

    cc_analysis_test(
        name = name,
        impl = _test_direct_virtual_includes_never_move_behind_regular_includes_impl,
        target = name + "/consumer",
    )

def _test_direct_virtual_includes_never_move_behind_regular_includes_impl(env, target):
    base = target.label.name[:-len("/consumer")]
    includes = target[CcInfo].compilation_context.includes.to_list()
    direct_a_idx = -1
    direct_a_internal_idx = -1
    direct_b_idx = -1
    indirect_idx = -1
    for i, d in enumerate(includes):
        if direct_a_idx == -1 and d.endswith("_virtual_includes/{}/direct_a".format(base)):
            direct_a_idx = i
        if direct_a_internal_idx == -1 and d.endswith("/v1"):
            direct_a_internal_idx = i
        if direct_b_idx == -1 and d.endswith("_virtual_includes/{}/direct_b".format(base)):
            direct_b_idx = i
        if indirect_idx == -1 and d.endswith("_virtual_includes/{}/indirect_provider".format(base)):
            indirect_idx = i

    env.expect.that_bool(direct_a_idx >= 0).equals(True)
    env.expect.that_bool(direct_a_internal_idx >= 0).equals(True)
    env.expect.that_bool(direct_b_idx >= 0).equals(True)
    env.expect.that_bool(indirect_idx >= 0).equals(True)

    # An earlier direct _virtual_includes stays ahead of its own transitive regular includes.
    env.expect.that_bool(direct_a_idx < direct_a_internal_idx).equals(True)

    # Both direct _virtual_includes precede the indirect _virtual_includes.
    env.expect.that_bool(direct_a_idx < indirect_idx).equals(True)
    env.expect.that_bool(direct_b_idx < indirect_idx).equals(True)

def _test_empty_library(name):
    util.helper_target(
        cc_library,
        name = name + "/emptylib",
    )

    cc_analysis_test(
        name = name,
        impl = _test_empty_library_impl,
        target = name + "/emptylib",
    )

def _test_empty_library_impl(env, target):
    # We create .a for empty libraries, for simplicity (in Blaze).
    # But we avoid creating .so files for empty libraries,
    # because those have a potentially significant run-time startup cost.
    # TODO(b/308434150): Adapt above comment and the verifiation below now that
    # b/308434150 is fixes - IIUC.
    linker_inputs = target[CcInfo].linking_context.linker_inputs.to_list()
    for input in linker_inputs:
        for lib in input.libraries:
            if lib.dynamic_library != None:
                env.expect.meta.add_failure(
                    "expected no dynamic library for empty library at runtime",
                    "actual: {}".format(lib.dynamic_library.short_path),
                )

def _test_copts(name):
    util.helper_target(
        cc_library,
        name = name + "/c_lib",
        srcs = ["foo.cc"],
        copts = [
            "-Wmy-warning",
            "-frun-faster",
        ],
    )

    cc_analysis_test(
        name = name,
        impl = _test_copts_impl,
        target = name + "/c_lib",
    )

def _test_copts_impl(env, target):
    files_to_compile = target[OutputGroupInfo].compilation_outputs.to_list()
    env.expect.that_collection(files_to_compile).has_size(1)
    compile_action = env.expect.that_target(target).action_generating(files_to_compile[0].short_path)
    compile_action.argv().contains_at_least([
        "-Wmy-warning",
        "-frun-faster",
    ])

def _test_copts_tokenization(name):
    util.helper_target(
        cc_library,
        name = name + "/c_lib",
        srcs = ["foo.cc"],
        copts = ["-Wmy-warning -frun-faster"],
    )

    cc_analysis_test(
        name = name,
        impl = _test_copts_tokenization_impl,
        target = name + "/c_lib",
    )

def _test_copts_tokenization_impl(env, target):
    files_to_compile = target[OutputGroupInfo].compilation_outputs.to_list()
    env.expect.that_collection(files_to_compile).has_size(1)
    compile_action = env.expect.that_target(target).action_generating(files_to_compile[0].short_path)
    compile_action.argv().contains_at_least([
        "-Wmy-warning",
        "-frun-faster",
    ])

def _test_copts_no_tokenization(name):
    util.helper_target(
        cc_library,
        name = name + "/c_lib",
        srcs = ["foo.cc"],
        copts = ["-Wmy-warning -frun-faster"],
        features = ["no_copts_tokenization"],
    )

    cc_analysis_test(
        name = name,
        impl = _test_copts_no_tokenization_impl,
        target = name + "/c_lib",
    )

def _test_copts_no_tokenization_impl(env, target):
    files_to_compile = target[OutputGroupInfo].compilation_outputs.to_list()
    env.expect.that_collection(files_to_compile).has_size(1)
    compile_action = env.expect.that_target(target).action_generating(files_to_compile[0].short_path)
    compile_action.argv().contains("-Wmy-warning -frun-faster")

def _test_isolated_defines(name):
    util.helper_target(
        cc_library,
        name = name + "/defineslib",
        srcs = ["defines.cc"],
        defines = ["FOO", "BAR"],
    )

    cc_analysis_test(
        name = name,
        impl = _test_isolated_defines_impl,
        target = name + "/defineslib",
    )

def _test_isolated_defines_impl(env, target):
    cc_info_subject.from_target(env, target).compilation_context().defines().contains_exactly([
        "FOO",
        "BAR",
    ]).in_order()

def _test_expanded_defines_against_deps(name):
    util.helper_target(
        cc_library,
        name = name + "/foo",
        srcs = ["foo.cc"],
    )
    util.helper_target(
        cc_library,
        name = name + "/expand_deps",
        srcs = ["defines.cc"],
        deps = [":" + name + "/foo"],
        defines = ["FOO=$(execpath :" + name + "/foo)"],
    )

    cc_analysis_test(
        name = name,
        impl = _test_expanded_defines_against_deps_impl,
        target = name + "/expand_deps",
    )

def _test_expanded_defines_against_deps_impl(env, target):
    bin_path = target[TestingAspectInfo].bin_path
    package = target.label.package
    parts = target.label.name.split("/")
    test_name = parts[0]

    expected = "FOO={bin_path}/{package}/{test_name}/libfoo.a".format(
        bin_path = bin_path,
        package = package,
        test_name = test_name,
    )
    cc_info_subject.from_target(env, target).compilation_context().defines().contains_exactly([expected])

def _test_expanded_defines_against_srcs(name):
    util.helper_target(
        cc_library,
        name = name + "/expand_srcs",
        srcs = ["defines.cc"],
        defines = ["FOO=$(execpath defines.cc)"],
    )

    cc_analysis_test(
        name = name,
        impl = _test_expanded_defines_against_srcs_impl,
        target = name + "/expand_srcs",
    )

def _test_expanded_defines_against_srcs_impl(env, target):
    package = target.label.package
    expected = "FOO={package}/defines.cc".format(package = package)
    cc_info_subject.from_target(env, target).compilation_context().defines().contains_exactly([expected])

def _test_expanded_defines_against_data(name):
    util.helper_target(
        native.filegroup,
        name = name + "/data",
        srcs = ["data_file.txt"],
    )
    util.helper_target(
        cc_library,
        name = name + "/expand_srcs",
        srcs = ["defines.cc"],
        data = [":" + name + "/data"],
        defines = ["FOO=$(execpath :" + name + "/data)"],
    )

    cc_analysis_test(
        name = name,
        impl = _test_expanded_defines_against_data_impl,
        target = name + "/expand_srcs",
    )

def _test_expanded_defines_against_data_impl(env, target):
    package = target.label.package
    expected = "FOO={package}/data_file.txt".format(package = package)
    cc_info_subject.from_target(env, target).compilation_context().defines().contains_exactly([expected])

def _test_expanded_defines_duplicate_targets(name):
    util.helper_target(
        cc_library,
        name = name + "/a",
        srcs = ["foo.cc"],
    )
    util.helper_target(
        cc_library,
        name = name + "/expand_srcs",
        srcs = ["defines.cc"],
        data = [":" + name + "/a"],
        deps = [":" + name + "/a"],
        defines = ["FOO=$(execpath :" + name + "/a)"],
    )

    cc_analysis_test(
        name = name,
        impl = _test_expanded_defines_duplicate_targets_impl,
        target = name + "/expand_srcs",
    )

def _test_expanded_defines_duplicate_targets_impl(env, target):
    bin_path = target[TestingAspectInfo].bin_path
    package = target.label.package
    parts = target.label.name.split("/")
    test_name = parts[0]

    expected = "FOO={bin_path}/{package}/{test_name}/liba.a".format(
        bin_path = bin_path,
        package = package,
        test_name = test_name,
    )
    cc_info_subject.from_target(env, target).compilation_context().defines().contains_exactly([expected])

def _test_start_end_lib(name):
    util.helper_target(
        cc_library,
        name = name + "/lib",
        srcs = ["lib.c"],
    )
    util.helper_target(
        cc_binary,
        name = name + "/bin",
        srcs = ["bin.c"],
        deps = [":" + name + "/lib"],
    )

    cc_analysis_test(
        name = name,
        impl = _test_start_end_lib_impl,
        target = name + "/bin",
        with_features = ["supports_start_end_lib"],
        config_settings = {
            "//command_line_option:start_end_lib": True,
        },
    )

def _test_start_end_lib_impl(env, target):
    executable = target[DefaultInfo].files_to_run.executable
    link_action = env.expect.that_target(target).action_generating(executable.short_path)
    link_action.inputs().not_contains_predicate(matching.file_extension_in(["a", "lib"]))

def _test_temps_with_different_extensions(name):
    util.helper_target(
        cc_library,
        name = name + "/ananas",
        srcs = [
            "1.c",
            "2.cc",
            "3.cpp",
            "4.S",
            "5.h",
            "6.hpp",
            "7.inc",
            "8.inl",
            "9.tlh",
            "A.tli",
        ],
    )

    cc_analysis_test(
        name = name,
        impl = _test_temps_with_different_extensions_impl,
        target = name + "/ananas",
        with_features = ["supports_pic"],
        config_settings = {
            "//command_line_option:save_temps": True,
        },
    )

def _test_temps_with_different_extensions_impl(env, target):
    temps = target[OutputGroupInfo].temp_files_INTERNAL_.to_list()
    env.expect.that_collection(temps).transform(
        desc = "basenames",
        map_each = lambda f: f.basename,
    ).contains_exactly([
        "1.pic.i",
        "1.pic.s",
        "2.pic.ii",
        "2.pic.s",
        "3.pic.ii",
        "3.pic.s",
    ])

def _test_temps_for_cc_with_pic(name):
    util.helper_target(
        cc_library,
        name = name + "/foo",
        srcs = ["foo.cc"],
    )

    cc_analysis_test(
        name = name,
        impl = _test_temps_for_cc_with_pic_impl,
        target = name + "/foo",
        with_features = ["supports_pic"],
        config_settings = {
            "//command_line_option:save_temps": True,
        },
    )

def _test_temps_for_cc_with_pic_impl(env, target):
    temps = target[OutputGroupInfo].temp_files_INTERNAL_.to_list()
    env.expect.that_collection(temps).transform(
        desc = "basenames",
        map_each = lambda f: f.basename,
    ).contains_exactly([
        "foo.pic.ii",
        "foo.pic.s",
    ])

def _test_temps_for_cc_without_pic(name):
    util.helper_target(
        cc_library,
        name = name + "/foo",
        srcs = ["foo.cc"],
    )

    cc_analysis_test(
        name = name,
        impl = _test_temps_for_cc_without_pic_impl,
        target = name + "/foo",
        config_settings = {
            "//command_line_option:save_temps": True,
        },
    )

def _test_temps_for_cc_without_pic_impl(env, target):
    temps = target[OutputGroupInfo].temp_files_INTERNAL_.to_list()
    env.expect.that_collection(temps).transform(
        desc = "basenames",
        map_each = lambda f: f.basename,
    ).contains_exactly([
        "foo.ii",
        "foo.s",
    ])

def _test_temps_for_c_with_pic(name):
    util.helper_target(
        cc_library,
        name = name + "/csrc",
        srcs = ["foo.c"],
    )

    cc_analysis_test(
        name = name,
        impl = _test_temps_for_c_with_pic_impl,
        target = name + "/csrc",
        with_features = ["supports_pic"],
        config_settings = {
            "//command_line_option:save_temps": True,
        },
    )

def _test_temps_for_c_with_pic_impl(env, target):
    temps = target[OutputGroupInfo].temp_files_INTERNAL_.to_list()
    env.expect.that_collection(temps).transform(
        desc = "basenames",
        map_each = lambda f: f.basename,
    ).contains_exactly([
        "foo.pic.i",
        "foo.pic.s",
    ])

def _test_temps_for_c_without_pic(name):
    util.helper_target(
        cc_library,
        name = name + "/csrc",
        srcs = ["foo.c"],
    )

    cc_analysis_test(
        name = name,
        impl = _test_temps_for_c_without_pic_impl,
        target = name + "/csrc",
        config_settings = {
            "//command_line_option:save_temps": True,
        },
    )

def _test_temps_for_c_without_pic_impl(env, target):
    temps = target[OutputGroupInfo].temp_files_INTERNAL_.to_list()
    env.expect.that_collection(temps).transform(
        desc = "basenames",
        map_each = lambda f: f.basename,
    ).contains_exactly([
        "foo.i",
        "foo.s",
    ])

def _test_library_in_hdrs(name):
    util.helper_target(
        cc_library,
        name = name + "/b",
        srcs = ["b.cc"],
    )
    util.helper_target(
        cc_library,
        name = name + "/a",
        srcs = ["a.cc"],
        hdrs = [name + "/b"],
    )

    cc_analysis_test(
        name = name,
        impl = _test_library_in_hdrs_impl,
        target = name + "/a",
    )

def _test_library_in_hdrs_impl(env, target):
    env.expect.that_target(target).failures().contains_exactly([])

def _direct_headers_only_impl(ctx):
    return [CcInfo(compilation_context = cc_common.create_compilation_context(
        direct_public_headers = ctx.files.public_hdrs,
        direct_private_headers = ctx.files.private_hdrs,
        direct_textual_headers = ctx.files.textual_hdrs,
    ))]

_direct_headers_only = rule(
    implementation = _direct_headers_only_impl,
    attrs = {
        "private_hdrs": attr.label_list(allow_files = True),
        "public_hdrs": attr.label_list(allow_files = True),
        "textual_hdrs": attr.label_list(allow_files = True),
    },
)

def _test_create_compilation_context_headers_contain_direct_headers(name):
    util.helper_target(
        _direct_headers_only,
        name = name + "/dep",
        public_hdrs = ["public.h"],
        private_hdrs = ["private.h"],
        textual_hdrs = ["textual.h"],
    )
    util.helper_target(
        cc_library,
        name = name + "/lib",
        srcs = ["lib.cc"],
        deps = [name + "/dep"],
    )

    cc_analysis_test(
        name = name,
        impl = _test_create_compilation_context_headers_contain_direct_headers_impl,
        target = name + "/lib",
    )

def _test_create_compilation_context_headers_contain_direct_headers_impl(env, target):
    headers = [f.basename for f in target[CcInfo].compilation_context.headers.to_list()]
    env.expect.that_collection(headers).contains_at_least(["public.h", "private.h", "textual.h"])

def _test_alwayslink_yields_lo(name):
    util.helper_target(
        cc_library,
        name = name + "/always_link",
        alwayslink = True,
        srcs = ["always_link.cc"],
    )

    cc_analysis_test(
        name = name,
        impl = _test_alwayslink_yields_lo_impl,
        target = name + "/always_link",
    )

def _test_alwayslink_yields_lo_impl(env, target):
    files = [f.basename for f in target[DefaultInfo].files.to_list()]
    env.expect.that_collection(files).contains("libalways_link.lo")

# buildifier: disable=provider-params
_ExtraLinkTimeLibraryTestInfo = provider(fields = ["stamp_infos"])

def _build_extra_link_time_library(_ctx, _static_mode, _for_dynamic_library, inputs):
    return struct(
        linker_input = depset(),
        runtime_library = depset(),
        additional_stamp_info = inputs.to_list(),
    )

def _top_level_extra_link_time_library_impl(ctx):
    first = create_extra_link_time_library(
        build_library_func = _build_extra_link_time_library,
        inputs = depset(["first"]),
    )
    second = create_extra_link_time_library(
        build_library_func = _build_extra_link_time_library,
        inputs = depset(["second"]),
    )
    libraries = merge_extra_link_time_libraries([
        create_extra_link_time_libraries(first),
        create_extra_link_time_libraries(second),
    ])
    result = build_libraries(libraries.libraries, ctx, False, False)
    return [_ExtraLinkTimeLibraryTestInfo(stamp_infos = result.additional_stamp_infos)]

_top_level_extra_link_time_library = rule(
    implementation = _top_level_extra_link_time_library_impl,
)

def _nested_extra_link_time_library_impl(ctx):
    def nested_build_library(_ctx, _static_mode, _for_dynamic_library):
        # buildifier: disable=rule-impl-returns
        return struct(
            linker_input = depset(),
            runtime_library = depset(),
        )

    library = create_extra_link_time_library(
        build_library_func = nested_build_library,
    )
    build_libraries([library], ctx, False, False)
    return []

_nested_extra_link_time_library = rule(
    implementation = _nested_extra_link_time_library_impl,
)

def _invalid_extra_link_time_library_impl(ctx):
    create_extra_link_time_library(build_library_func = struct if ctx.attr.builtin else None)
    return []

_invalid_extra_link_time_library = rule(
    implementation = _invalid_extra_link_time_library_impl,
    attrs = {"builtin": attr.bool()},
)

def _test_top_level_extra_link_time_library(name):
    util.helper_target(
        _top_level_extra_link_time_library,
        name = name + "/library",
    )
    cc_analysis_test(
        name = name,
        impl = _test_top_level_extra_link_time_library_impl,
        target = name + "/library",
    )

def _test_top_level_extra_link_time_library_impl(env, target):
    env.expect.that_target(target).failures().contains_exactly([])
    stamp_infos = target[_ExtraLinkTimeLibraryTestInfo].stamp_infos
    env.expect.that_collection(stamp_infos).has_size(1)
    env.expect.that_collection(stamp_infos[0]).contains_exactly(["first", "second"])

def _test_nested_extra_link_time_library(name):
    util.helper_target(
        _nested_extra_link_time_library,
        name = name + "/library",
    )
    cc_analysis_test(
        name = name,
        impl = _test_nested_extra_link_time_library_impl,
        target = name + "/library",
        expect_failure = True,
    )

def _test_nested_extra_link_time_library_impl(env, target):
    env.expect.that_target(target).failures().contains_predicate(
        matching.custom(
            "contains 'must be declared by a top-level def statement'",
            lambda message: "must be declared by a top-level def statement" in message,
        ),
    )

def _test_builtin_extra_link_time_library(name):
    util.helper_target(
        _invalid_extra_link_time_library,
        name = name + "/library",
        builtin = True,
    )
    cc_analysis_test(
        name = name,
        impl = _test_invalid_extra_link_time_library_impl,
        target = name + "/library",
        expect_failure = True,
    )

def _test_none_extra_link_time_library(name):
    util.helper_target(
        _invalid_extra_link_time_library,
        name = name + "/library",
    )
    cc_analysis_test(
        name = name,
        impl = _test_invalid_extra_link_time_library_impl,
        target = name + "/library",
        expect_failure = True,
    )

def _test_invalid_extra_link_time_library_impl(env, target):
    env.expect.that_target(target).failures().contains_predicate(
        matching.custom(
            "contains 'build_library_func must be a Starlark function'",
            lambda message: "build_library_func must be a Starlark function" in message,
        ),
    )

def _cross_root_transition_impl(_settings, _attr):
    return {"//command_line_option:copt": ["-DCROSS_ROOT_TEST"]}

_cross_root_transition = transition(
    implementation = _cross_root_transition_impl,
    inputs = [],
    outputs = ["//command_line_option:copt"],
)

def _apply_cross_root_transition_impl(ctx):
    files = [dep[DefaultInfo].files for dep in ctx.attr.deps]
    providers = [DefaultInfo(files = depset(transitive = files))]
    cc_infos = [dep[CcInfo] for dep in ctx.attr.deps if CcInfo in dep]
    if cc_infos:
        providers.append(cc_common.merge_cc_infos(direct_cc_infos = cc_infos))
    return providers

_apply_cross_root_transition = rule(
    implementation = _apply_cross_root_transition_impl,
    attrs = {
        "deps": attr.label_list(cfg = _cross_root_transition),
    },
)

def _gen_file_impl(ctx):
    if ctx.attr.is_directory:
        out = ctx.actions.declare_directory(ctx.attr.out)
        ctx.actions.run_shell(
            outputs = [out],
            command = "mkdir -p " + out.path,
            mnemonic = "CcCommonTestGenDir",
        )
    else:
        out = ctx.actions.declare_file(ctx.attr.out)
        ctx.actions.write(out, "")
    return [DefaultInfo(files = depset([out]))]

_gen_file = rule(
    implementation = _gen_file_impl,
    attrs = {
        "out": attr.string(mandatory = True),
        "is_directory": attr.bool(default = False),
    },
)

def _find_header_root(env, target, suffix):
    matches = [
        h.root.path
        for h in target[CcInfo].compilation_context.headers.to_list()
        if h.short_path.endswith(suffix)
    ]
    env.expect.that_collection(matches).has_size(1)
    return matches[0]

def _test_cross_root_quote_includes(name):
    util.helper_target(
        _gen_file,
        name = name + "/gen_hdr",
        out = name + "/sub/gen.h",
    )
    util.helper_target(
        _apply_cross_root_transition,
        name = name + "/transitioned_hdr",
        deps = [":" + name + "/gen_hdr"],
    )
    util.helper_target(
        cc_library,
        name = name + "/lib",
        hdrs = [":" + name + "/transitioned_hdr"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_cross_root_quote_includes_impl,
        target = name + "/lib",
    )

def _test_cross_root_quote_includes_impl(env, target):
    bin_path = target[TestingAspectInfo].bin_path
    other_root = _find_header_root(env, target, "/sub/gen.h")
    env.expect.that_str(other_root).not_equals(bin_path)
    cc_info_subject.from_target(env, target).compilation_context().quote_include_dirs().contains_at_least([
        ".",
        bin_path,
        other_root,
    ]).in_order()

def _test_cross_root_includes_matches_ancestor_and_tree_artifact(name):
    util.helper_target(
        _gen_file,
        name = name + "/gen_hdr",
        out = name + "/sub/gen.h",
    )
    util.helper_target(
        _gen_file,
        name = name + "/gen_tree",
        out = name + "/tree_dir",
        is_directory = True,
    )
    util.helper_target(
        cc_library,
        name = name + "/dep",
        hdrs = [
            ":" + name + "/gen_hdr",
            ":" + name + "/gen_tree",
        ],
    )
    util.helper_target(
        _apply_cross_root_transition,
        name = name + "/transitioned_dep",
        deps = [":" + name + "/dep"],
    )
    util.helper_target(
        cc_library,
        name = name + "/consumer",
        includes = [
            name + "/sub",
            name + "/tree_dir/nested",
        ],
        deps = [":" + name + "/transitioned_dep"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_cross_root_includes_matches_ancestor_and_tree_artifact_impl,
        target = name + "/consumer",
    )

def _test_cross_root_includes_matches_ancestor_and_tree_artifact_impl(env, target):
    bin_path = target[TestingAspectInfo].bin_path
    other_root = _find_header_root(env, target, "/sub/gen.h")
    env.expect.that_str(other_root).not_equals(bin_path)
    pkg = target.label.package
    test_name = target.label.name.split("/")[0]
    cc_info_subject.from_target(env, target).compilation_context().include_dirs().contains_at_least([
        "{}/{}/{}/sub".format(other_root, pkg, test_name),
        "{}/{}/{}/tree_dir/nested".format(other_root, pkg, test_name),
    ])

def _test_cross_root_includes_with_system_include_paths(name):
    util.helper_target(
        _gen_file,
        name = name + "/gen_hdr",
        out = name + "/sub/gen.h",
    )
    util.helper_target(
        cc_library,
        name = name + "/dep",
        hdrs = [":" + name + "/gen_hdr"],
    )
    util.helper_target(
        _apply_cross_root_transition,
        name = name + "/transitioned_dep",
        deps = [":" + name + "/dep"],
    )
    util.helper_target(
        cc_library,
        name = name + "/consumer",
        includes = [name + "/sub"],
        deps = [":" + name + "/transitioned_dep"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_cross_root_includes_with_system_include_paths_impl,
        target = name + "/consumer",
        config_settings = {
            "//command_line_option:features": ["system_include_paths"],
        },
    )

def _test_cross_root_includes_with_system_include_paths_impl(env, target):
    bin_path = target[TestingAspectInfo].bin_path
    other_root = _find_header_root(env, target, "/sub/gen.h")
    env.expect.that_str(other_root).not_equals(bin_path)
    pkg = target.label.package
    test_name = target.label.name.split("/")[0]
    expected_dir = "{}/{}/{}/sub".format(other_root, pkg, test_name)
    subject = cc_info_subject.from_target(env, target).compilation_context()
    subject.system_include_dirs().contains(expected_dir)
    subject.include_dirs().not_contains(expected_dir)

def _test_cross_root_local_includes_does_not_leak(name):
    util.helper_target(
        _gen_file,
        name = name + "/gen_hdr",
        out = name + "/sub/gen.h",
    )
    util.helper_target(
        cc_library,
        name = name + "/dep",
        hdrs = [":" + name + "/gen_hdr"],
    )
    util.helper_target(
        _apply_cross_root_transition,
        name = name + "/transitioned_dep",
        deps = [":" + name + "/dep"],
    )
    util.helper_target(
        cc_library,
        name = name + "/middle",
        srcs = ["foo.cc"],
        local_includes = [name + "/sub"],
        deps = [":" + name + "/transitioned_dep"],
    )
    util.helper_target(
        cc_library,
        name = name + "/downstream",
        srcs = ["foo.cc"],
        deps = [":" + name + "/middle"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_cross_root_local_includes_does_not_leak_impl,
        targets = {
            "middle": name + "/middle",
            "downstream": name + "/downstream",
        },
    )

def _test_cross_root_local_includes_does_not_leak_impl(env, targets):
    middle = targets.middle
    downstream = targets.downstream
    bin_path = downstream[TestingAspectInfo].bin_path
    other_root = _find_header_root(env, middle, "/sub/gen.h")
    env.expect.that_str(other_root).not_equals(bin_path)
    pkg = downstream.label.package
    test_name = downstream.label.name.split("/")[0]
    expected_dir = "{}/{}/{}/sub".format(other_root, pkg, test_name)

    middle_objs = middle[OutputGroupInfo].compilation_outputs.to_list()
    env.expect.that_collection(middle_objs).has_size(1)
    middle_compile = env.expect.that_target(middle).action_generating(middle_objs[0].short_path)
    middle_compile.argv().contains("-I" + expected_dir)

    downstream_cc = cc_info_subject.from_target(env, downstream).compilation_context()
    downstream_cc.include_dirs().not_contains(expected_dir)
    downstream_cc.system_include_dirs().not_contains(expected_dir)
    downstream_cc.quote_include_dirs().not_contains(expected_dir)
    downstream_objs = downstream[OutputGroupInfo].compilation_outputs.to_list()
    env.expect.that_collection(downstream_objs).has_size(1)
    downstream_compile = env.expect.that_target(downstream).action_generating(downstream_objs[0].short_path)
    downstream_compile.argv().not_contains("-I" + expected_dir)

def _test_cross_root_copts_gendir_includes_local_and_impl_deps(name):
    pkg = native.package_name()
    util.helper_target(
        _gen_file,
        name = name + "/gen_hdr1",
        out = name + "/sub1/gen1.h",
    )
    util.helper_target(
        _gen_file,
        name = name + "/gen_hdr2",
        out = name + "/sub2/gen2.h",
    )
    util.helper_target(
        _gen_file,
        name = name + "/gen_hdr3",
        out = name + "/sub3/gen3.h",
    )
    util.helper_target(
        cc_library,
        name = name + "/dep_leaf",
        hdrs = [":" + name + "/gen_hdr1"],
    )
    util.helper_target(
        _apply_cross_root_transition,
        name = name + "/transitioned_dep_leaf",
        deps = [":" + name + "/dep_leaf"],
    )
    util.helper_target(
        cc_library,
        name = name + "/dep_mid",
        deps = [":" + name + "/transitioned_dep_leaf"],
    )
    util.helper_target(
        cc_library,
        name = name + "/impl_leaf",
        hdrs = [
            ":" + name + "/gen_hdr2",
            ":" + name + "/gen_hdr3",
        ],
    )
    util.helper_target(
        _apply_cross_root_transition,
        name = name + "/transitioned_impl_leaf",
        deps = [":" + name + "/impl_leaf"],
    )
    util.helper_target(
        cc_library,
        name = name + "/consumer",
        srcs = ["foo.cc"],
        copts = [
            "-I$(GENDIR)/{}/{}/sub1".format(pkg, name),
            "-iquote",
            "$(BINDIR)/{}/{}/sub2".format(pkg, name),
            "-isystem$(GENDIR)/{}/{}/sub3".format(pkg, name),
        ],
        deps = [":" + name + "/dep_mid"],
        implementation_deps = [":" + name + "/transitioned_impl_leaf"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_cross_root_copts_gendir_includes_local_and_impl_deps_impl,
        target = name + "/consumer",
    )

def _test_cross_root_copts_gendir_includes_local_and_impl_deps_impl(env, target):
    bin_path = target[TestingAspectInfo].bin_path
    other_root = _find_header_root(env, target, "/sub1/gen1.h")
    env.expect.that_str(other_root).not_equals(bin_path)
    pkg = target.label.package
    test_name = target.label.name.split("/")[0]
    expected_dirs = [
        "{}/{}/{}/sub1".format(other_root, pkg, test_name),
        "{}/{}/{}/sub2".format(other_root, pkg, test_name),
        "{}/{}/{}/sub3".format(other_root, pkg, test_name),
    ]

    files_to_compile = target[OutputGroupInfo].compilation_outputs.to_list()
    env.expect.that_collection(files_to_compile).has_size(1)
    compile_action = env.expect.that_target(target).action_generating(files_to_compile[0].short_path)
    compile_action.argv().contains_at_least(["-I" + d for d in expected_dirs])

    subject = cc_info_subject.from_target(env, target).compilation_context()
    for d in expected_dirs:
        subject.include_dirs().not_contains(d)
        subject.system_include_dirs().not_contains(d)
        subject.quote_include_dirs().not_contains(d)

def _test_cross_root_multi_root_sibling_quote_dirs(name):
    util.helper_target(
        _gen_file,
        name = name + "/gen_cc",
        out = name + "/sib/gen.cc",
    )
    util.helper_target(
        _gen_file,
        name = name + "/gen_h",
        out = name + "/sib/gen.h",
    )
    util.helper_target(
        _apply_cross_root_transition,
        name = name + "/transitioned_gen_h",
        deps = [":" + name + "/gen_h"],
    )
    util.helper_target(
        cc_library,
        name = name + "/lib",
        srcs = [":" + name + "/gen_cc"],
        hdrs = [":" + name + "/transitioned_gen_h"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_cross_root_multi_root_sibling_quote_dirs_impl,
        target = name + "/lib",
    )

def _test_cross_root_multi_root_sibling_quote_dirs_impl(env, target):
    bin_path = target[TestingAspectInfo].bin_path
    other_root = _find_header_root(env, target, "/sib/gen.h")
    env.expect.that_str(other_root).not_equals(bin_path)
    pkg = target.label.package
    test_name = target.label.name.split("/")[0]
    cc_info_subject.from_target(env, target).compilation_context().quote_include_dirs().contains_at_least([
        "{}/{}/{}/sib".format(bin_path, pkg, test_name),
        "{}/{}/{}/sib".format(other_root, pkg, test_name),
    ])

def _test_single_root_sibling_does_not_add_package_quote_dir(name):
    util.helper_target(
        _gen_file,
        name = name + "/gen_cc",
        out = name + "/sib/gen.cc",
    )
    util.helper_target(
        _gen_file,
        name = name + "/gen_h",
        out = name + "/sib/gen.h",
    )
    util.helper_target(
        cc_library,
        name = name + "/lib",
        srcs = [":" + name + "/gen_cc"],
        hdrs = [":" + name + "/gen_h"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_single_root_sibling_does_not_add_package_quote_dir_impl,
        target = name + "/lib",
    )

def _test_single_root_sibling_does_not_add_package_quote_dir_impl(env, target):
    bin_path = target[TestingAspectInfo].bin_path
    pkg = target.label.package
    test_name = target.label.name.split("/")[0]
    cc_info_subject.from_target(env, target).compilation_context().quote_include_dirs().not_contains(
        "{}/{}/{}/sib".format(bin_path, pkg, test_name),
    )

def _test_same_root_does_not_add_extra_include_dirs(name):
    pkg = native.package_name()
    util.helper_target(_gen_file, name = name + "/gen_cc", out = name + "/sib/gen.cc")
    util.helper_target(_gen_file, name = name + "/gen_h", out = name + "/sib/gen.h")
    util.helper_target(_gen_file, name = name + "/sub_h", out = name + "/sub/sub.h")
    util.helper_target(_gen_file, name = name + "/dep_h", out = name + "/dep_sub/dep.h")
    util.helper_target(_gen_file, name = name + "/local_h", out = name + "/local_sub/local.h")
    util.helper_target(_gen_file, name = name + "/copt_h", out = name + "/copt_sub/copt.h")
    util.helper_target(_gen_file, name = name + "/copt_quote_h", out = name + "/copt_quote/q.h")
    util.helper_target(
        cc_library,
        name = name + "/dep",
        hdrs = [":" + name + "/dep_h"],
        includes = [name + "/dep_sub"],
    )
    util.helper_target(
        cc_library,
        name = name + "/impl_dep",
        hdrs = [
            ":" + name + "/copt_h",
            ":" + name + "/copt_quote_h",
        ],
    )
    util.helper_target(
        cc_library,
        name = name + "/consumer",
        srcs = [":" + name + "/gen_cc"],
        hdrs = [
            ":" + name + "/gen_h",
            ":" + name + "/sub_h",
            ":" + name + "/local_h",
        ],
        includes = [name + "/sub"],
        local_includes = [name + "/local_sub"],
        copts = [
            "-I$(GENDIR)/{}/{}/copt_sub".format(pkg, name),
            "-iquote",
            "$(BINDIR)/{}/{}/copt_quote".format(pkg, name),
        ],
        deps = [":" + name + "/dep"],
        implementation_deps = [":" + name + "/impl_dep"],
    )
    util.helper_target(
        cc_library,
        name = name + "/baseline",
    )
    cc_analysis_test(
        name = name,
        impl = _test_same_root_does_not_add_extra_include_dirs_impl,
        targets = {
            "baseline": name + "/baseline",
            "consumer": name + "/consumer",
        },
    )

def _test_same_root_does_not_add_extra_include_dirs_impl(env, targets):
    baseline = targets.baseline
    consumer = targets.consumer
    bin_path = consumer[TestingAspectInfo].bin_path
    gen_path = consumer[TestingAspectInfo].vars["GENDIR"]
    pkg = consumer.label.package
    test_name = consumer.label.name.split("/")[0]
    base = "{}/{}".format(pkg, test_name)

    def _root_variants(rel_dir):
        if gen_path == bin_path:
            return [rel_dir, "{}/{}".format(bin_path, rel_dir)]
        return [
            rel_dir,
            "{}/{}".format(gen_path, rel_dir),
            "{}/{}".format(bin_path, rel_dir),
        ]

    expected_include_dirs = _root_variants(base + "/sub") + _root_variants(base + "/dep_sub")
    expected_local_include_dirs = _root_variants(base + "/local_sub")

    baseline_cc = baseline[CcInfo].compilation_context
    consumer_cc = consumer[CcInfo].compilation_context
    baseline_quote_dirs = baseline_cc.quote_includes.to_list()
    baseline_include_dirs = baseline_cc.includes.to_list()
    baseline_system_dirs = baseline_cc.system_includes.to_list()
    baseline_external_dirs = baseline_cc.external_includes.to_list()
    baseline_headers = {h: True for h in baseline_cc.headers.to_list()}

    env.expect.that_collection(consumer_cc.quote_includes.to_list()).contains_exactly(baseline_quote_dirs)
    env.expect.that_collection(consumer_cc.includes.to_list()).contains_exactly(
        expected_include_dirs + baseline_include_dirs,
    )
    env.expect.that_collection(consumer_cc.system_includes.to_list()).contains_exactly(baseline_system_dirs)
    env.expect.that_collection(consumer_cc.external_includes.to_list()).contains_exactly(baseline_external_dirs)

    added_headers = [h.short_path for h in consumer_cc.headers.to_list() if h not in baseline_headers]
    env.expect.that_collection(added_headers).contains_exactly([
        "{}/sib/gen.h".format(base),
        "{}/sub/sub.h".format(base),
        "{}/local_sub/local.h".format(base),
        "{}/dep_sub/dep.h".format(base),
    ])

    files_to_compile = consumer[OutputGroupInfo].compilation_outputs.to_list()
    env.expect.that_collection(files_to_compile).has_size(1)
    argv = env.expect.that_target(consumer).action_generating(files_to_compile[0].short_path).actual.argv

    iquote_dirs = []
    i_dirs = []
    for idx, arg in enumerate(argv):
        if arg == "-iquote" and idx + 1 < len(argv):
            iquote_dirs.append(argv[idx + 1])
        elif arg.startswith("-I") and len(arg) > 2:
            i_dirs.append(arg[2:])

    env.expect.that_collection(iquote_dirs).contains_exactly(
        baseline_quote_dirs + ["{}/{}/copt_quote".format(bin_path, base)],
    )
    env.expect.that_collection(i_dirs).contains_exactly(
        expected_include_dirs + baseline_include_dirs + expected_local_include_dirs + ["{}/{}/copt_sub".format(gen_path, base)],
    )

def _custom_system_includes_lib_impl(ctx):
    cc_toolchain = find_cc_toolchain(ctx)
    feature_configuration = cc_common.configure_features(
        ctx = ctx,
        cc_toolchain = cc_toolchain,
        requested_features = ctx.features,
        unsupported_features = ctx.disabled_features,
    )
    compilation_context, _ = cc_common.compile(
        name = ctx.label.name,
        actions = ctx.actions,
        feature_configuration = feature_configuration,
        cc_toolchain = cc_toolchain,
        public_hdrs = ctx.files.hdrs,
        includes = ctx.attr.includes,
        system_includes = ctx.attr.system_includes,
        compilation_contexts = [dep[CcInfo].compilation_context for dep in ctx.attr.deps],
    )
    return [CcInfo(compilation_context = compilation_context)]

_custom_system_includes_lib = rule(
    implementation = _custom_system_includes_lib_impl,
    attrs = {
        "hdrs": attr.label_list(allow_files = True),
        "includes": attr.string_list(),
        "system_includes": attr.string_list(),
        "deps": attr.label_list(providers = [CcInfo]),
    },
    fragments = ["cpp"],
    toolchains = use_cc_toolchain(),
)

def _test_cross_root_system_includes_preserved_without_feature(name):
    pkg = native.package_name()
    util.helper_target(
        _gen_file,
        name = name + "/sys_hdr",
        out = name + "/sys_sub/sys.h",
    )
    util.helper_target(
        _gen_file,
        name = name + "/inc_hdr",
        out = name + "/inc_sub/inc.h",
    )
    util.helper_target(
        cc_library,
        name = name + "/dep",
        hdrs = [
            ":" + name + "/sys_hdr",
            ":" + name + "/inc_hdr",
        ],
    )
    util.helper_target(
        _apply_cross_root_transition,
        name = name + "/transitioned_dep",
        deps = [":" + name + "/dep"],
    )
    util.helper_target(
        _custom_system_includes_lib,
        name = name + "/consumer",
        system_includes = ["{}/{}/sys_sub".format(pkg, name)],
        includes = ["{}/{}/inc_sub".format(pkg, name)],
        deps = [":" + name + "/transitioned_dep"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_cross_root_system_includes_preserved_without_feature_impl,
        target = name + "/consumer",
    )

def _test_cross_root_system_includes_preserved_without_feature_impl(env, target):
    bin_path = target[TestingAspectInfo].bin_path
    other_root = _find_header_root(env, target, "/sys_sub/sys.h")
    env.expect.that_str(other_root).not_equals(bin_path)
    pkg = target.label.package
    test_name = target.label.name.split("/")[0]
    expected_sys_dir = "{}/{}/{}/sys_sub".format(other_root, pkg, test_name)
    expected_inc_dir = "{}/{}/{}/inc_sub".format(other_root, pkg, test_name)
    subject = cc_info_subject.from_target(env, target).compilation_context()
    subject.system_include_dirs().contains(expected_sys_dir)
    subject.include_dirs().not_contains(expected_sys_dir)
    subject.include_dirs().contains(expected_inc_dir)
    subject.system_include_dirs().not_contains(expected_inc_dir)

def _test_cross_root_implementation_deps_do_not_leak(name):
    util.helper_target(
        _gen_file,
        name = name + "/gen_cc",
        out = name + "/sib/gen.cc",
    )
    util.helper_target(
        _gen_file,
        name = name + "/impl_hdr",
        out = name + "/impl_sub/impl.h",
    )
    util.helper_target(
        _gen_file,
        name = name + "/impl_sib_hdr",
        out = name + "/sib/impl_sib.h",
    )
    util.helper_target(
        _gen_file,
        name = name + "/own_hdr",
        out = name + "/from_impl_inc/own.h",
    )
    util.helper_target(
        cc_library,
        name = name + "/impl_dep",
        hdrs = [
            ":" + name + "/impl_hdr",
            ":" + name + "/impl_sib_hdr",
        ],
    )
    util.helper_target(
        _apply_cross_root_transition,
        name = name + "/transitioned_impl_dep",
        deps = [":" + name + "/impl_dep"],
    )
    util.helper_target(
        cc_library,
        name = name + "/impl_inc_dep",
        includes = [name + "/from_impl_inc"],
    )
    util.helper_target(
        _apply_cross_root_transition,
        name = name + "/transitioned_own_hdr",
        deps = [":" + name + "/own_hdr"],
    )
    util.helper_target(
        cc_library,
        name = name + "/middle",
        srcs = [":" + name + "/gen_cc"],
        hdrs = [":" + name + "/transitioned_own_hdr"],
        includes = [name + "/impl_sub"],
        implementation_deps = [
            ":" + name + "/transitioned_impl_dep",
            ":" + name + "/impl_inc_dep",
        ],
    )
    util.helper_target(
        cc_library,
        name = name + "/downstream",
        srcs = ["foo.cc"],
        deps = [":" + name + "/middle"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_cross_root_implementation_deps_do_not_leak_impl,
        targets = {
            "middle": name + "/middle",
            "downstream": name + "/downstream",
        },
    )

def _test_cross_root_implementation_deps_do_not_leak_impl(env, targets):
    middle = targets.middle
    downstream = targets.downstream
    bin_path = middle[TestingAspectInfo].bin_path
    other_root = _find_header_root(env, middle, "/from_impl_inc/own.h")
    env.expect.that_str(other_root).not_equals(bin_path)
    pkg = middle.label.package
    test_name = middle.label.name.split("/")[0]
    base = "{}/{}".format(pkg, test_name)
    expected_impl_sub = "{}/{}/impl_sub".format(other_root, base)
    expected_from_impl_inc = "{}/{}/from_impl_inc".format(other_root, base)
    expected_bin_sib = "{}/{}/sib".format(bin_path, base)
    expected_other_sib = "{}/{}/sib".format(other_root, base)

    middle_objs = middle[OutputGroupInfo].compilation_outputs.to_list()
    env.expect.that_collection(middle_objs).has_size(1)
    middle_compile = env.expect.that_target(middle).action_generating(middle_objs[0].short_path)
    middle_compile.argv().contains_at_least([
        "-I" + expected_impl_sub,
        "-I" + expected_from_impl_inc,
    ])
    middle_iquotes = [
        middle_compile.actual.argv[idx + 1]
        for idx, arg in enumerate(middle_compile.actual.argv)
        if arg == "-iquote" and idx + 1 < len(middle_compile.actual.argv)
    ]
    env.expect.that_collection(middle_iquotes).contains_at_least([
        expected_bin_sib,
        expected_other_sib,
    ])

    leaked_dirs = [
        expected_impl_sub,
        expected_from_impl_inc,
        expected_bin_sib,
        expected_other_sib,
    ]
    for target in (middle, downstream):
        cc_subject = cc_info_subject.from_target(env, target).compilation_context()
        for d in leaked_dirs:
            cc_subject.include_dirs().not_contains(d)
            cc_subject.system_include_dirs().not_contains(d)
            cc_subject.quote_include_dirs().not_contains(d)

    downstream_objs = downstream[OutputGroupInfo].compilation_outputs.to_list()
    env.expect.that_collection(downstream_objs).has_size(1)
    downstream_compile = env.expect.that_target(downstream).action_generating(downstream_objs[0].short_path)
    downstream_compile.argv().not_contains("-I" + expected_impl_sub)
    downstream_compile.argv().not_contains("-I" + expected_from_impl_inc)
    downstream_iquotes = [
        downstream_compile.actual.argv[idx + 1]
        for idx, arg in enumerate(downstream_compile.actual.argv)
        if arg == "-iquote" and idx + 1 < len(downstream_compile.actual.argv)
    ]
    env.expect.that_collection(downstream_iquotes).not_contains(expected_bin_sib)
    env.expect.that_collection(downstream_iquotes).not_contains(expected_other_sib)

def _test_cross_root_foreign_dep_includes_with_same_root_header(name):
    util.helper_target(
        _gen_file,
        name = name + "/own_pub_hdr",
        out = name + "/pub_sub/own_pub.h",
    )
    util.helper_target(
        _gen_file,
        name = name + "/own_impl_hdr",
        out = name + "/impl_sub/own_impl.h",
    )
    util.helper_target(
        cc_library,
        name = name + "/pub_inc_dep",
        includes = [name + "/pub_sub"],
    )
    util.helper_target(
        _apply_cross_root_transition,
        name = name + "/transitioned_pub_inc_dep",
        deps = [":" + name + "/pub_inc_dep"],
    )
    util.helper_target(
        cc_library,
        name = name + "/impl_inc_dep",
        includes = [name + "/impl_sub"],
    )
    util.helper_target(
        _apply_cross_root_transition,
        name = name + "/transitioned_impl_inc_dep",
        deps = [":" + name + "/impl_inc_dep"],
    )
    util.helper_target(
        cc_library,
        name = name + "/middle",
        srcs = ["foo.cc"],
        hdrs = [
            ":" + name + "/own_pub_hdr",
            ":" + name + "/own_impl_hdr",
        ],
        deps = [":" + name + "/transitioned_pub_inc_dep"],
        implementation_deps = [":" + name + "/transitioned_impl_inc_dep"],
    )
    util.helper_target(
        cc_library,
        name = name + "/downstream",
        srcs = ["foo.cc"],
        deps = [":" + name + "/middle"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_cross_root_foreign_dep_includes_with_same_root_header_impl,
        targets = {
            "middle": name + "/middle",
            "downstream": name + "/downstream",
        },
    )

def _test_cross_root_foreign_dep_includes_with_same_root_header_impl(env, targets):
    middle = targets.middle
    downstream = targets.downstream
    bin_path = middle[TestingAspectInfo].bin_path
    env.expect.that_str(_find_header_root(env, middle, "/pub_sub/own_pub.h")).equals(bin_path)
    env.expect.that_str(_find_header_root(env, middle, "/impl_sub/own_impl.h")).equals(bin_path)
    pkg = middle.label.package
    test_name = middle.label.name.split("/")[0]
    base = "{}/{}".format(pkg, test_name)
    expected_pub_dir = "{}/{}/pub_sub".format(bin_path, base)
    expected_impl_dir = "{}/{}/impl_sub".format(bin_path, base)

    middle_cc = cc_info_subject.from_target(env, middle).compilation_context()
    middle_cc.include_dirs().contains(expected_pub_dir)
    middle_cc.include_dirs().not_contains(expected_impl_dir)

    middle_objs = middle[OutputGroupInfo].compilation_outputs.to_list()
    env.expect.that_collection(middle_objs).has_size(1)
    middle_compile = env.expect.that_target(middle).action_generating(middle_objs[0].short_path)
    middle_compile.argv().contains_at_least([
        "-I" + expected_pub_dir,
        "-I" + expected_impl_dir,
    ])

    downstream_cc = cc_info_subject.from_target(env, downstream).compilation_context()
    downstream_cc.include_dirs().contains(expected_pub_dir)
    downstream_cc.include_dirs().not_contains(expected_impl_dir)
    downstream_objs = downstream[OutputGroupInfo].compilation_outputs.to_list()
    env.expect.that_collection(downstream_objs).has_size(1)
    downstream_compile = env.expect.that_target(downstream).action_generating(downstream_objs[0].short_path)
    downstream_compile.argv().not_contains("-I" + expected_impl_dir)

def _test_cross_root_cxxopts_and_conlyopts_gendir_includes(name):
    pkg = native.package_name()
    util.helper_target(
        _gen_file,
        name = name + "/cxx_hdr",
        out = name + "/cxx_sub/cxx.h",
    )
    util.helper_target(
        _gen_file,
        name = name + "/c_hdr",
        out = name + "/c_sub/c.h",
    )
    util.helper_target(
        cc_library,
        name = name + "/dep_leaf",
        hdrs = [
            ":" + name + "/cxx_hdr",
            ":" + name + "/c_hdr",
        ],
    )
    util.helper_target(
        _apply_cross_root_transition,
        name = name + "/transitioned_dep_leaf",
        deps = [":" + name + "/dep_leaf"],
    )
    util.helper_target(
        cc_library,
        name = name + "/dep_mid",
        deps = [":" + name + "/transitioned_dep_leaf"],
    )
    util.helper_target(
        cc_library,
        name = name + "/consumer",
        srcs = ["foo.cc"],
        cxxopts = ["-I$(GENDIR)/{}/{}/cxx_sub".format(pkg, name)],
        conlyopts = [
            "-iquote",
            "$(BINDIR)/{}/{}/c_sub".format(pkg, name),
        ],
        deps = [":" + name + "/dep_mid"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_cross_root_cxxopts_and_conlyopts_gendir_includes_impl,
        target = name + "/consumer",
    )

def _test_cross_root_cxxopts_and_conlyopts_gendir_includes_impl(env, target):
    bin_path = target[TestingAspectInfo].bin_path
    other_root = _find_header_root(env, target, "/cxx_sub/cxx.h")
    env.expect.that_str(other_root).not_equals(bin_path)
    pkg = target.label.package
    test_name = target.label.name.split("/")[0]
    expected_dirs = [
        "{}/{}/{}/cxx_sub".format(other_root, pkg, test_name),
        "{}/{}/{}/c_sub".format(other_root, pkg, test_name),
    ]

    files_to_compile = target[OutputGroupInfo].compilation_outputs.to_list()
    env.expect.that_collection(files_to_compile).has_size(1)
    compile_action = env.expect.that_target(target).action_generating(files_to_compile[0].short_path)
    compile_action.argv().contains_at_least(["-I" + d for d in expected_dirs])

    subject = cc_info_subject.from_target(env, target).compilation_context()
    for d in expected_dirs:
        subject.include_dirs().not_contains(d)
        subject.system_include_dirs().not_contains(d)
        subject.quote_include_dirs().not_contains(d)

def _custom_compile_lib_impl(ctx):
    cc_toolchain = find_cc_toolchain(ctx)
    feature_configuration = cc_common.configure_features(
        ctx = ctx,
        cc_toolchain = cc_toolchain,
        requested_features = ctx.features,
        unsupported_features = ctx.disabled_features,
    )
    subs = {
        "__BIN__": ctx.bin_dir.path,
        "__GEN__": ctx.genfiles_dir.path,
    }

    def _expand_flags(flags):
        result = []
        for f in flags:
            for k, v in subs.items():
                f = f.replace(k, v)
            result.append(f)
        return result

    compilation_context, compilation_outputs = cc_common.compile(
        name = ctx.label.name,
        actions = ctx.actions,
        feature_configuration = feature_configuration,
        cc_toolchain = cc_toolchain,
        srcs = ctx.files.input_srcs,
        public_hdrs = ctx.files.input_hdrs,
        user_compile_flags = _expand_flags(ctx.attr.extra_user_flags),
        cxx_flags = _expand_flags(ctx.attr.extra_cxx_flags),
        conly_flags = _expand_flags(ctx.attr.extra_conly_flags),
        compilation_contexts = [dep[CcInfo].compilation_context for dep in ctx.attr.deps],
    )
    objs = compilation_outputs.pic_objects if compilation_outputs.pic_objects else compilation_outputs.objects
    return [
        CcInfo(compilation_context = compilation_context),
        OutputGroupInfo(compilation_outputs = depset(objs)),
    ]

_custom_compile_lib = rule(
    implementation = _custom_compile_lib_impl,
    attrs = {
        "input_srcs": attr.label_list(allow_files = True),
        "input_hdrs": attr.label_list(allow_files = True),
        "extra_user_flags": attr.string_list(),
        "extra_cxx_flags": attr.string_list(),
        "extra_conly_flags": attr.string_list(),
        "deps": attr.label_list(providers = [CcInfo]),
    },
    fragments = ["cpp"],
    toolchains = use_cc_toolchain(),
)

def _test_cross_root_custom_compile_flags_without_copts_attr(name):
    pkg = native.package_name()
    util.helper_target(_gen_file, name = name + "/u_hdr", out = name + "/u_sub/u.h")
    util.helper_target(_gen_file, name = name + "/x_hdr", out = name + "/x_sub/x.h")
    util.helper_target(_gen_file, name = name + "/c_hdr", out = name + "/c_sub/c.h")
    util.helper_target(
        cc_library,
        name = name + "/dep_leaf",
        hdrs = [
            ":" + name + "/u_hdr",
            ":" + name + "/x_hdr",
            ":" + name + "/c_hdr",
        ],
    )
    util.helper_target(
        _apply_cross_root_transition,
        name = name + "/transitioned_dep",
        deps = [":" + name + "/dep_leaf"],
    )
    util.helper_target(
        _custom_compile_lib,
        name = name + "/consumer",
        input_srcs = ["foo.cc"],
        extra_user_flags = ["-I__GEN__/{}/{}/u_sub".format(pkg, name)],
        extra_cxx_flags = ["-isystem__BIN__/{}/{}/x_sub".format(pkg, name)],
        extra_conly_flags = [
            "-iquote",
            "__BIN__/{}/{}/c_sub".format(pkg, name),
        ],
        deps = [":" + name + "/transitioned_dep"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_cross_root_custom_compile_flags_without_copts_attr_impl,
        target = name + "/consumer",
    )

def _test_cross_root_custom_compile_flags_without_copts_attr_impl(env, target):
    bin_path = target[TestingAspectInfo].bin_path
    other_root = _find_header_root(env, target, "/u_sub/u.h")
    env.expect.that_str(other_root).not_equals(bin_path)
    pkg = target.label.package
    test_name = target.label.name.split("/")[0]
    expected_dirs = [
        "{}/{}/{}/u_sub".format(other_root, pkg, test_name),
        "{}/{}/{}/x_sub".format(other_root, pkg, test_name),
        "{}/{}/{}/c_sub".format(other_root, pkg, test_name),
    ]

    files_to_compile = target[OutputGroupInfo].compilation_outputs.to_list()
    env.expect.that_collection(files_to_compile).has_size(1)
    compile_action = env.expect.that_target(target).action_generating(files_to_compile[0].short_path)
    compile_action.argv().contains_at_least(["-I" + d for d in expected_dirs])

    subject = cc_info_subject.from_target(env, target).compilation_context()
    for d in expected_dirs:
        subject.include_dirs().not_contains(d)
        subject.system_include_dirs().not_contains(d)
        subject.quote_include_dirs().not_contains(d)

def _test_cross_root_multi_root_sibling_asm_quote_dirs(name):
    util.helper_target(
        _gen_file,
        name = name + "/gen_asm",
        out = name + "/sib/gen.S",
    )
    util.helper_target(
        _gen_file,
        name = name + "/gen_h",
        out = name + "/sib/gen.h",
    )
    util.helper_target(
        _apply_cross_root_transition,
        name = name + "/transitioned_gen_h",
        deps = [":" + name + "/gen_h"],
    )
    util.helper_target(
        cc_library,
        name = name + "/lib",
        srcs = [":" + name + "/gen_asm"],
        hdrs = [":" + name + "/transitioned_gen_h"],
    )
    util.helper_target(
        _custom_compile_lib,
        name = name + "/custom_lib",
        input_srcs = [":" + name + "/gen_asm"],
        input_hdrs = [":" + name + "/transitioned_gen_h"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_cross_root_multi_root_sibling_asm_quote_dirs_impl,
        targets = {
            "lib": name + "/lib",
            "custom_lib": name + "/custom_lib",
        },
    )

def _test_cross_root_multi_root_sibling_asm_quote_dirs_impl(env, targets):
    for target in (targets.lib, targets.custom_lib):
        bin_path = target[TestingAspectInfo].bin_path
        other_root = _find_header_root(env, target, "/sib/gen.h")
        env.expect.that_str(other_root).not_equals(bin_path)
        pkg = target.label.package
        test_name = target.label.name.split("/")[0]
        cc_info_subject.from_target(env, target).compilation_context().quote_include_dirs().contains_at_least([
            "{}/{}/{}/sib".format(bin_path, pkg, test_name),
            "{}/{}/{}/sib".format(other_root, pkg, test_name),
        ])

def _test_cross_root_custom_rule_virtual_includes_header(name):
    util.helper_target(
        _gen_file,
        name = name + "/staged_hdr",
        out = name + "/_virtual_includes/_stage/inc/staged.h",
    )
    util.helper_target(
        _apply_cross_root_transition,
        name = name + "/transitioned_staged_hdr",
        deps = [":" + name + "/staged_hdr"],
    )
    util.helper_target(
        cc_library,
        name = name + "/staged_lib",
        textual_hdrs = [":" + name + "/transitioned_staged_hdr"],
        includes = [
            name + "/_virtual_includes/_stage",
            name + "/_virtual_includes/_stage/inc",
        ],
    )
    util.helper_target(
        cc_library,
        name = name + "/consumer",
        srcs = ["foo.cc"],
        deps = [":" + name + "/staged_lib"],
    )
    cc_analysis_test(
        name = name,
        impl = _test_cross_root_custom_rule_virtual_includes_header_impl,
        targets = {
            "staged_lib": name + "/staged_lib",
            "consumer": name + "/consumer",
        },
    )

def _test_cross_root_custom_rule_virtual_includes_header_impl(env, targets):
    staged_lib = targets.staged_lib
    consumer = targets.consumer
    bin_path = staged_lib[TestingAspectInfo].bin_path
    other_root = _find_header_root(env, staged_lib, "/_virtual_includes/_stage/inc/staged.h")
    env.expect.that_str(other_root).not_equals(bin_path)
    pkg = staged_lib.label.package
    test_name = staged_lib.label.name.split("/")[0]
    expected_dirs = [
        "{}/{}/{}/_virtual_includes/_stage".format(other_root, pkg, test_name),
        "{}/{}/{}/_virtual_includes/_stage/inc".format(other_root, pkg, test_name),
    ]

    cc_info_subject.from_target(env, staged_lib).compilation_context().include_dirs().contains_at_least(expected_dirs)
    consumer_objs = consumer[OutputGroupInfo].compilation_outputs.to_list()
    env.expect.that_collection(consumer_objs).has_size(1)
    consumer_compile = env.expect.that_target(consumer).action_generating(consumer_objs[0].short_path)
    consumer_compile.argv().contains_at_least(["-I" + d for d in expected_dirs])

def cc_common_tests(name):
    tests = [
        _test_legacy_def_file_inputs,
        _test_same_cc_file_twice,
        _test_same_header_file_twice,
        _test_isolated_includes,
        _test_empty_library,
        _test_copts,
        _test_copts_tokenization,
        _test_copts_no_tokenization,
        _test_isolated_defines,
        _test_expanded_defines_against_deps,
        _test_expanded_defines_against_srcs,
        _test_expanded_defines_against_data,
        _test_expanded_defines_duplicate_targets,
        _test_start_end_lib,
        _test_temps_with_different_extensions,
        _test_temps_for_cc_with_pic,
        _test_temps_for_cc_without_pic,
        _test_temps_for_c_with_pic,
        _test_temps_for_c_without_pic,
        _test_library_in_hdrs,
        _test_alwayslink_yields_lo,
    ]
    if bazel_features.cc.cc_common_is_in_rules_cc:
        tests.extend([
            _test_top_level_extra_link_time_library,
            _test_nested_extra_link_time_library,
            _test_builtin_extra_link_time_library,
            _test_none_extra_link_time_library,
            _test_strip_include_prefix_uses_virtual_includes_by_default,
            _test_strip_include_prefix_no_virtual_includes_when_enabled,
            _test_strip_include_prefix_with_include_prefix_uses_virtual_includes,
            _test_strip_include_prefix_for_public_headers_uses_system_include_paths,
            _test_strip_include_prefix_for_textual_headers_uses_system_include_paths,
            _test_strip_include_prefix_error_not_under_prefix,
            _test_cross_root_quote_includes,
            _test_cross_root_includes_matches_ancestor_and_tree_artifact,
            _test_cross_root_includes_with_system_include_paths,
            _test_cross_root_system_includes_preserved_without_feature,
            _test_cross_root_local_includes_does_not_leak,
            _test_cross_root_implementation_deps_do_not_leak,
            _test_cross_root_foreign_dep_includes_with_same_root_header,
            _test_cross_root_custom_rule_virtual_includes_header,
            _test_cross_root_copts_gendir_includes_local_and_impl_deps,
            _test_cross_root_cxxopts_and_conlyopts_gendir_includes,
            _test_cross_root_custom_compile_flags_without_copts_attr,
            _test_cross_root_multi_root_sibling_quote_dirs,
            _test_cross_root_multi_root_sibling_asm_quote_dirs,
            _test_single_root_sibling_does_not_add_package_quote_dir,
            _test_same_root_does_not_add_extra_include_dirs,
            _test_create_compilation_context_headers_contain_direct_headers,
            _test_direct_virtual_includes_precede_transitive,
            _test_direct_system_virtual_includes_precede_transitive,
            _test_direct_virtual_includes_preserve_regular_includes_and_exported_deps,
            _test_direct_virtual_includes_never_move_behind_regular_includes,
        ])
    test_suite(
        name = name,
        basic_tests = [_test_create_linker_input_tuple_flags],
        tests = tests,
    )
