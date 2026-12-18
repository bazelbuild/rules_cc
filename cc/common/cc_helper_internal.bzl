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
"""
Utility functions for C++ rules that don't depend on cc_common.

Only use those within C++ implementation. The others need to go through cc_common.
"""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("//cc/common:feature_names.bzl", "feature_names")
load("//cc/private:cc_internal.bzl", _cc_internal = "cc_internal")
load("//cc/private:paths.bzl", "is_path_absolute")
load("//cc/private:toolchain_types.bzl", _CC_RUNTIMES_TOOLCHAIN_TYPE = "CC_RUNTIMES_TOOLCHAIN_TYPE", _CC_TOOLCHAIN_TYPE = "CC_TOOLCHAIN_TYPE")
load("//cc/private:visibility.bzl", _CREATE_COMPILE_ACTION_API_ALLOWLISTED_PACKAGES = "CREATE_COMPILE_ACTION_API_ALLOWLISTED_PACKAGES", _PRIVATE_STARLARKIFICATION_ALLOWLIST = "PRIVATE_STARLARKIFICATION_ALLOWLIST", _check_private_api = "check_private_api", _wrap_with_check_private_api = "wrap_with_check_private_api")

check_private_api = _check_private_api
wrap_with_check_private_api = _wrap_with_check_private_api
PRIVATE_STARLARKIFICATION_ALLOWLIST = _PRIVATE_STARLARKIFICATION_ALLOWLIST
CREATE_COMPILE_ACTION_API_ALLOWLISTED_PACKAGES = _CREATE_COMPILE_ACTION_API_ALLOWLISTED_PACKAGES

CPP_SOURCE_TYPE_HEADER = "HEADER"
CPP_SOURCE_TYPE_SOURCE = "SOURCE"
CPP_SOURCE_TYPE_CLIF_INPUT_PROTO = "CLIF_INPUT_PROTO"
CC_RUNTIMES_TOOLCHAIN_TYPE = _CC_RUNTIMES_TOOLCHAIN_TYPE

def get_cc_runtimes(ctx, is_library):
    """Returns the list of C++ runtime dependency targets for the rule.

    Args:
      ctx: The rule context.
      is_library: True if the target being evaluated is a library rule (which
        excludes malloc and link_extra_lib), False otherwise.

    Returns:
      A list of Target objects representing the required runtime libraries.
    """
    runtimes = []

    # Executable builds also include the "malloc" and "link_extra_lib" libraries.
    if not is_library:
        runtimes.append(ctx.attr.link_extra_lib)

        if ctx.fragments.cpp.custom_malloc != None:
            # ctx.attr._default_malloc is set via ctx.fragments.cpp.custom_malloc.
            runtimes.append(ctx.attr._default_malloc)
        else:
            runtimes.append(ctx.attr.malloc)

    cc_runtimes_toolchain = ctx.toolchains[CC_RUNTIMES_TOOLCHAIN_TYPE]

    # All builds include the runtimes from the cc_runtimes_toolchain.
    if cc_runtimes_toolchain:
        runtimes += cc_runtimes_toolchain.cc_runtimes_info.runtimes
    elif hasattr(ctx.attr, "tags") and "__CC_STL__" in ctx.attr.tags:
        # TODO(b/141613846): Remove this workaround.
        pass
    elif getattr(ctx.attr, "_stl", None) != None:
        runtimes.append(ctx.attr._stl)

    return runtimes

def get_cc_runtimes_copts(ctx):
    """Returns the C++ compiler flags required by the C++ runtimes toolchain.

    Args:
      ctx: The rule context.

    Returns:
      A list of command-line compiler option strings from the runtimes toolchain.
    """
    cc_runtimes_toolchain = ctx.toolchains[CC_RUNTIMES_TOOLCHAIN_TYPE]
    return cc_runtimes_toolchain.cc_runtimes_info.copts if cc_runtimes_toolchain else []

def validate_variables_extension(variables_extension):
    """Validates a user-provided variables_extension and normalizes its values.

    Build variable values are stored as opaque objects and are only converted when the toolchain
    expands them, so unsupported types have to be rejected here, next to the API call that supplied
    them.

    Args:
      variables_extension: (dict[str, str|list[str]|depset[str]]) Additional variables as passed to
        a public cc_common API.

    Returns:
      A dict of build variables with string sequences interned.
    """
    result = {}
    for key, value in variables_extension.items():
        if type(value) == type([]):
            result[key] = _cc_internal.intern_string_sequence_variable_value(value)
        elif type(value) == type(""):
            result[key] = value
        elif type(value) == type(depset()):
            for e in value.to_list():
                if type(e) != type(""):
                    fail("for string_sequence_variables_extension, got element of type " + type(e) + ", want string")
            result[key] = value
        else:
            fail("for variable extension key:" + key + ", got element of type " + type(value) + ", want string")
    return result

def _resolved_cc_toolchain(toolchains):
    if _CC_TOOLCHAIN_TYPE not in toolchains:
        return None
    toolchain_info = toolchains[_CC_TOOLCHAIN_TYPE]
    if hasattr(toolchain_info, "cc_provider_in_toolchain"):
        toolchain_info = getattr(toolchain_info, "cc", toolchain_info)
    return toolchain_info

def check_exec_group_resolved_cc_toolchain(ctx, exec_group, cc_toolchain):
    """Fails unless `exec_group` resolved exactly `cc_toolchain`.

    Actions that run the tools of a C++ toolchain have to run in an exec group that resolved that
    toolchain for its execution platform.

    Args:
      ctx: The rule context.
      exec_group: (str) The name of the exec group the actions run in.
      cc_toolchain: (CcToolchainInfo) The C++ toolchain whose tools the actions run.
    """
    resolved = _resolved_cc_toolchain(ctx.exec_groups[exec_group].toolchains)
    if resolved == None:
        fail("exec group '%s' doesn't resolve a C++ toolchain" % exec_group)
    if resolved == cc_toolchain:
        return
    if resolved._toolchain_label == cc_toolchain._toolchain_label:
        mismatch = "for a different execution platform than the C++ toolchain passed alongside it"
    else:
        mismatch = "%s, but the C++ toolchain passed alongside it is %s" % (resolved._toolchain_label, cc_toolchain._toolchain_label)
    fail(("exec group '{group}' resolved C++ toolchain {mismatch}. Pass the C++ toolchain of the " +
          "exec group instead, for example find_cc_toolchain(ctx, exec_group = \"{group}\").").format(
        group = exec_group,
        mismatch = mismatch,
    ))

def check_bazel_runs_actions_with_cc_toolchain(ctx, exec_group, cc_toolchain, actions_description):
    """Fails if Bazel would run some actions with a different C++ toolchain than the one in `exec_group`.

    Bazel creates LTO backend and linkstamp compile actions in the exec group of the C++ toolchain
    type, so they can't run in another exec group. They can still use the tools of `cc_toolchain`
    if that exec group resolved the same C++ toolchain.

    Args:
      ctx: The rule context.
      exec_group: (str|None) The name of the exec group the caller asked the actions to run in.
      cc_toolchain: (CcToolchainInfo) The C++ toolchain resolved by `exec_group`.
      actions_description: (str) The kind of actions, used in the error message.
    """
    if exec_group == None:
        return
    default_toolchain = _resolved_cc_toolchain(ctx.toolchains)
    if default_toolchain != None and default_toolchain._toolchain_label == cc_toolchain._toolchain_label:
        return
    fail(("{actions} can't run in exec group '{group}', since Bazel runs them in the exec group of " +
          "the C++ toolchain type. That exec group resolved C++ toolchain {default}, but exec group " +
          "'{group}' resolved {toolchain}. Make both exec groups resolve the same C++ toolchain, for " +
          "example with exec_group_compatible_with.").format(
        actions = actions_description,
        group = exec_group,
        default = default_toolchain._toolchain_label if default_toolchain != None else "none",
        toolchain = cc_toolchain._toolchain_label,
    ))

def get_fdo_build_stamp(cpp_configuration, fdo_context, feature_configuration):
    """Returns the FDO build stamp.

    Args:
      cpp_configuration: The C++ configuration.
      fdo_context: The FDO context.
      feature_configuration: The feature configuration.

    Returns:
      The FDO build stamp string, or None if FDO is not enabled.
    """
    branch_fdo_profile = getattr(fdo_context, "branch_fdo_profile", None)
    if branch_fdo_profile:
        branch_fdo_mode = branch_fdo_profile.branch_fdo_mode
        if branch_fdo_mode == "auto_fdo":
            return "AFDO" if feature_configuration.is_enabled(feature_names.AUTOFDO) else None
        if branch_fdo_mode == "xbinary_fdo":
            return "XFDO" if feature_configuration.is_enabled(feature_names.XBINARYFDO) else None
        if branch_fdo_mode == "llvm_cs_fdo" or cpp_configuration.cs_fdo_instrument():
            return "CSFDO"
    if branch_fdo_profile or cpp_configuration.fdo_instrument():
        return "FDO"
    return None

def get_linkstamp_stamps(
        cc_toolchain,
        feature_configuration,
        target_name,
        build_target,
        additional_linkstamp_defines):
    """Returns a dict of stamps for linkstamp compilation/PostMark.

    Args:
      cc_toolchain: The C++ toolchain provider.
      feature_configuration: The feature configuration.
      target_name: Value for the G3_TARGET_NAME linkstamp define.
      build_target: Value for the G3_BUILD_TARGET linkstamp define.
      additional_linkstamp_defines: A list of additional defines for linkstamp compilation.

    Returns:
      A dictionary of linkstamp defines.
    """
    fdo_build_stamp = get_fdo_build_stamp(
        cc_toolchain._cpp_configuration,
        cc_toolchain._fdo_context,
        feature_configuration,
    )
    stamps = {
        "GPLATFORM": cc_toolchain.toolchain_id,
        # Requested by cc_common.configure_features if coverage is generally enabled. This is
        # checked instead of the feature being enabled so that the define is also correct for
        # toolchains that don't define the feature.
        "BUILD_COVERAGE_ENABLED": "1" if feature_configuration.is_requested(feature_names.COVERAGE_ENABLED) else "0",
        # G3_TARGET_NAME is a C string literal that normally contain the label of the target
        # being linked.  However, they are set differently when using shared native deps. In
        # that case, a single .so file is shared by multiple targets, and its contents cannot
        # depend on which target(s) were specified on the command line.  So in that case we
        # have to use the (obscure) name of the .so file instead, or more precisely the path of
        # the .so file relative to the workspace root.
        "G3_TARGET_NAME": target_name,
        # G3_BUILD_TARGET is a C string literal containing the output of this
        # link.  (An undocumented and untested invariant is that G3_BUILD_TARGET is the
        # location of the executable, either absolutely, or relative to the directory part of
        # BUILD_INFO.)
        "G3_BUILD_TARGET": build_target,
    }
    if fdo_build_stamp:
        stamps["BUILD_FDO_TYPE"] = fdo_build_stamp

    fdo_context = getattr(cc_toolchain, "_fdo_context", None)
    if fdo_context:
        fdo_profile_changelist = getattr(fdo_context, "fdo_profile_changelist", None)
        if fdo_profile_changelist:
            stamps["BUILD_FDO_PROFILE_CHANGELIST"] = fdo_profile_changelist
        memprof_profile_changelist = getattr(fdo_context, "memprof_profile_changelist", None)
        if memprof_profile_changelist:
            stamps["BUILD_MEMPROF_PROFILE_CHANGELIST"] = memprof_profile_changelist

    if feature_configuration.is_enabled(feature_names.THIN_LTO):
        stamps["BUILD_LTO_TYPE"] = "thin"

    if additional_linkstamp_defines:
        for d in additional_linkstamp_defines:
            if "=" in d:
                k, v = d.split("=", 1)
                stamps[k] = v
            else:
                stamps[d] = "1"

    return stamps

_CC_SOURCE = [".cc", ".cpp", ".cxx", ".c++", ".C", ".cu", ".cl"]
_C_SOURCE = [".c"]
_OBJC_SOURCE = [".m"]
_OBJCPP_SOURCE = [".mm"]
_CLIF_INPUT_PROTO = [".ipb"]
_CLIF_OUTPUT_PROTO = [".opb"]
_CC_HEADER = [".h", ".hh", ".hpp", ".ipp", ".hxx", ".h++", ".inc", ".inl", ".tlh", ".tli", ".H", ".tcc"]
_CC_TEXTUAL_INCLUDE = [".inc"]
_ASSEMBLER_WITH_C_PREPROCESSOR = [".S"]
_ASSEMBLER = [".s", ".asm"]
_ARCHIVE = [".a", ".lib"]
_PIC_ARCHIVE = [".pic.a"]
_ALWAYSLINK_LIBRARY = [".lo"]
_ALWAYSLINK_PIC_LIBRARY = [".pic.lo"]
_SHARED_LIBRARY = [".so", ".dylib", ".dll", ".pyd", ".wasm", ".xll"]
_INTERFACE_SHARED_LIBRARY = [".ifso", ".tbd", ".lib", ".dll.a"]
_OBJECT_FILE = [".o", ".obj"]
_PIC_OBJECT_FILE = [".pic.o"]
_CPP_MODULE = [".pcm", ".gcm", ".ifc"]
_CPP_MODULE_MAP = [".cppmap"]
_CPP_MODULE_INTERFACE = [".cppm", ".ixx", ".ccm", ".cxxm", ".c++m", ".mpp", ".mxx"]
_LTO_INDEXING_OBJECT_FILE = [".indexing.o"]

_CC_AND_OBJC = []
_CC_AND_OBJC.extend(_CC_SOURCE)
_CC_AND_OBJC.extend(_C_SOURCE)
_CC_AND_OBJC.extend(_OBJC_SOURCE)
_CC_AND_OBJC.extend(_OBJCPP_SOURCE)
_CC_AND_OBJC.extend(_CC_HEADER)
_CC_AND_OBJC.extend(_ASSEMBLER)
_CC_AND_OBJC.extend(_ASSEMBLER_WITH_C_PREPROCESSOR)

_CC_AND_OBJC_SOURCE = []
_CC_AND_OBJC_SOURCE.extend(_CC_SOURCE)
_CC_AND_OBJC_SOURCE.extend(_C_SOURCE)
_CC_AND_OBJC_SOURCE.extend(_OBJC_SOURCE)
_CC_AND_OBJC_SOURCE.extend(_OBJCPP_SOURCE)
_CC_AND_OBJC_SOURCE.extend(_ASSEMBLER)
_CC_AND_OBJC_SOURCE.extend(_ASSEMBLER_WITH_C_PREPROCESSOR)

_DISALLOWED_HDRS_FILES = []
_DISALLOWED_HDRS_FILES.extend(_ARCHIVE)
_DISALLOWED_HDRS_FILES.extend(_PIC_ARCHIVE)
_DISALLOWED_HDRS_FILES.extend(_ALWAYSLINK_LIBRARY)
_DISALLOWED_HDRS_FILES.extend(_ALWAYSLINK_PIC_LIBRARY)
_DISALLOWED_HDRS_FILES.extend(_SHARED_LIBRARY)
_DISALLOWED_HDRS_FILES.extend(_INTERFACE_SHARED_LIBRARY)
_DISALLOWED_HDRS_FILES.extend(_OBJECT_FILE)
_DISALLOWED_HDRS_FILES.extend(_PIC_OBJECT_FILE)

extensions = struct(
    CC_SOURCE = _CC_SOURCE,
    C_SOURCE = _C_SOURCE,
    OBJC_SOURCE = _OBJC_SOURCE,
    OBJCPP_SOURCE = _OBJCPP_SOURCE,
    CC_HEADER = _CC_HEADER,
    CC_TEXTUAL_INCLUDE = _CC_TEXTUAL_INCLUDE,
    ASSEMBLER_WITH_C_PREPROCESSOR = _ASSEMBLER_WITH_C_PREPROCESSOR,
    ASSEMBLER = _ASSEMBLER,
    CLIF_INPUT_PROTO = _CLIF_INPUT_PROTO,
    CLIF_OUTPUT_PROTO = _CLIF_OUTPUT_PROTO,
    ARCHIVE = _ARCHIVE,
    PIC_ARCHIVE = _PIC_ARCHIVE,
    ALWAYSLINK_LIBRARY = _ALWAYSLINK_LIBRARY,
    ALWAYSLINK_PIC_LIBRARY = _ALWAYSLINK_PIC_LIBRARY,
    SHARED_LIBRARY = _SHARED_LIBRARY,
    INTERFACE_SHARED_LIBRARY = _INTERFACE_SHARED_LIBRARY,
    OBJECT_FILE = _OBJECT_FILE,
    PIC_OBJECT_FILE = _PIC_OBJECT_FILE,
    CC_AND_OBJC = _CC_AND_OBJC,
    CC_AND_OBJC_SOURCE = _CC_AND_OBJC_SOURCE,
    DISALLOWED_HDRS_FILES = _DISALLOWED_HDRS_FILES,  # Also includes VERSIONED_SHARED_LIBRARY files.
    CPP_MODULE = _CPP_MODULE,
    CPP_MODULE_INTERFACE = _CPP_MODULE_INTERFACE,
    CPP_MODULE_MAP = _CPP_MODULE_MAP,
    LTO_INDEXING_OBJECT_FILE = _LTO_INDEXING_OBJECT_FILE,
)

def _artifact_category_info_init(name, default_prefix, *extensions):
    return {
        "allowed_extensions": extensions,
        "default_extension": extensions[0],
        "default_prefix": default_prefix,
        "name": name,
    }

# buildifier: disable=unused-variable
_ArtifactCategoryInfo, _unused_new_aci = provider(
    """A category of artifacts that are candidate input/output to an action, for
     which the toolchain can select a single artifact.""",
    fields = ["name", "default_prefix", "default_extension", "allowed_extensions"],
    init = _artifact_category_info_init,
)

# TODO: b/433485282 - remove duplicated extensions lists with above constants
_artifact_categories = [
    _ArtifactCategoryInfo("STATIC_LIBRARY", "lib", ".a", ".lib"),
    _ArtifactCategoryInfo("ALWAYSLINK_STATIC_LIBRARY", "lib", ".lo", ".lo.lib"),
    _ArtifactCategoryInfo("DYNAMIC_LIBRARY", "lib", ".so", ".dylib", ".dll", ".pyd", ".wasm", ".xll"),
    _ArtifactCategoryInfo("EXECUTABLE", "", "", ".exe", ".wasm"),
    _ArtifactCategoryInfo("INTERFACE_LIBRARY", "lib", ".ifso", ".tbd", ".if.lib", ".lib"),
    _ArtifactCategoryInfo("PIC_FILE", "", ".pic"),
    _ArtifactCategoryInfo("INCLUDED_FILE_LIST", "", ".d"),
    _ArtifactCategoryInfo("SERIALIZED_DIAGNOSTICS_FILE", "", ".dia"),
    _ArtifactCategoryInfo("OBJECT_FILE", "", ".o", ".obj"),
    _ArtifactCategoryInfo("PIC_OBJECT_FILE", "", ".pic.o"),
    _ArtifactCategoryInfo("CPP_MODULE", "", ".pcm", ".gcm", ".ifc"),
    _ArtifactCategoryInfo("CPP_MODULES_INFO", "", ".CXXModules.json"),
    _ArtifactCategoryInfo("CPP_MODULES_DDI", "", ".ddi"),
    _ArtifactCategoryInfo("CPP_MODULES_MODMAP", "", ".modmap"),
    _ArtifactCategoryInfo("CPP_MODULES_MODMAP_INPUT", "", ".modmap.input"),
    _ArtifactCategoryInfo("GENERATED_ASSEMBLY", "", ".s", ".asm"),
    _ArtifactCategoryInfo("PROCESSED_HEADER", "", ".processed"),
    _ArtifactCategoryInfo("GENERATED_HEADER", "", ".h"),
    _ArtifactCategoryInfo("PREPROCESSED_C_SOURCE", "", ".i"),
    _ArtifactCategoryInfo("PREPROCESSED_CPP_SOURCE", "", ".ii"),
    _ArtifactCategoryInfo("COVERAGE_DATA_FILE", "", ".gcno"),
    # A matched-clif protobuf. Typically in binary format, but could be text
    # depending on the options passed to the clif_matcher.
    _ArtifactCategoryInfo("CLIF_OUTPUT_PROTO", "", ".opb"),
]

artifact_category_names = struct(**{ac.name: ac.name for ac in _artifact_categories})

output_subdirectories = struct(
    OBJS = "_objs",
    PIC_OBJS = "_pic_objs",
    DOTD_FILES = "_dotd",
    PIC_DOTD_FILES = "_pic_dotd",
    DIA_FILES = "_dia",
    PIC_DIA_FILES = "_pic_dia",
)

def should_create_per_object_debug_info(feature_configuration, cpp_configuration):
    return cpp_configuration.fission_active_for_current_compilation_mode() and \
           feature_configuration.is_enabled(feature_names.PER_OBJECT_DEBUG_INFO)

def is_versioned_shared_library_extension_valid(shared_library_name):
    """Validates the name against the regex "^.+\\.((so)|(dylib))(\\.\\d\\w*)+$",

    Args:
        shared_library_name: (str) the name to validate

    Returns:
        (bool)
    """

    # must match VERSIONED_SHARED_LIBRARY.
    for ext in (".so.", ".dylib."):
        name, _, version = shared_library_name.rpartition(ext)
        if name and version:
            version_parts = version.split(".")
            for part in version_parts:
                if not part[0].isdigit():
                    return False
                for c in part[1:].elems():
                    if not (c.isalnum() or c == "_"):
                        return False
            return True
    return False

def _is_repository_main(repository):
    return repository == ""

def package_source_root(repository, package, sibling_repository_layout):
    """
    Determines the source root for a given repository and package.

    Args:
      repository: The repository to get the source root for.
      package: The package to get the source root for.
      sibling_repository_layout: Whether the repository layout is a sibling repository layout.

    Returns:
      The source root for the given repository and package.
    """
    if _is_repository_main(repository) or sibling_repository_layout:
        return package
    if repository.startswith("@"):
        repository = repository[1:]
    return get_relative_path(get_relative_path("external", repository), package)

def repository_exec_path(repository, sibling_repository_layout):
    """
    Determines the exec path for a given repository.

    Args:
      repository: The repository to get the exec path for.
      sibling_repository_layout: Whether the repository layout is a sibling repository layout.

    Returns:
      The exec path for the given repository.
    """
    if _is_repository_main(repository):
        return ""
    prefix = "external"
    if sibling_repository_layout:
        prefix = ".."
    if repository.startswith("@"):
        repository = repository[1:]
    return get_relative_path(prefix, repository)

def is_stamping_enabled(ctx):
    """Returns the tri-state of whether to encode build information into the binary.

    Args:
        ctx: The rule context.

    Returns:
        (int) Possible values are:
        1: Always stamp the build information into the binary, even in [--nostamp][stamp] builds.
        This setting should be avoided, since it potentially kills remote caching for the binary and
        any downstream actions that depend on it.
        0: Always replace build information by constant values. This gives good build result caching.
        -1: Embedding of build information is controlled by the [--[no]stamp][stamp] flag.
    """
    if ctx.configuration.is_tool_configuration():
        return 0
    stamp = 0
    if hasattr(ctx.attr, "stamp"):
        stamp = ctx.attr.stamp
    return stamp

def should_stamp(ctx):
    """Returns whether stamping should actually be performed based on stamp attribute and config.

    Unlike is_stamping_enabled, this takes into account the --[no]stamp Blaze flag, so the return value is a boolean, not a tri-state.

    Args:
        ctx: The rule context.

    Returns:
        true if stamping should be performed, false otherwise.
    """
    stamping_tri_state = is_stamping_enabled(ctx)
    return False if ctx.configuration.is_tool_configuration() else (
        stamping_tri_state == 1 or (stamping_tri_state == -1 and ctx.configuration.stamp_binaries())
    )

def is_shared_library(file):
    return file.extension in ["so", "dylib", "dll", "pyd", "wasm", "tgt", "vpi", "xll"]

def is_versioned_shared_library(file):
    # Because regex matching can be slow, we first do a quick check for ".so." and ".dylib."
    # substring before risking the full-on regex match. This should eliminate the performance
    # hit on practically every non-qualifying file type.
    if ".so." not in file.basename and ".dylib." not in file.basename:
        return False
    return is_versioned_shared_library_extension_valid(file.basename)

def use_pic_for_binaries(cpp_config, feature_configuration):
    """
    Returns whether binaries must be compiled with position independent code.
    """
    return cpp_config.force_pic() or (
        feature_configuration.is_enabled(feature_names.SUPPORTS_PIC) and
        (cpp_config.compilation_mode() != "opt" or feature_configuration.is_enabled(feature_names.PREFER_PIC_FOR_OPT_BINARIES))
    )

def use_pic_for_dynamic_libs(cpp_config, feature_configuration):
    """Determines if we should apply -fPIC for this rule's C++ compilations.

    This determination is
    generally made by the global C++ configuration settings "needsPic" and "usePicForBinaries".
    However, an individual rule may override these settings by applying -fPIC" to its "nocopts"
    attribute. This allows incompatible rules to "opt out" of global PIC settings (see bug:
    "Provide a way to turn off -fPIC for targets that can't be built that way").

    Returns:
       true if this rule's compilations should apply -fPIC, false otherwise
    """
    return (cpp_config.force_pic() or
            feature_configuration.is_enabled(feature_names.SUPPORTS_PIC))

def get_relative_path(path_a, path_b):
    if is_path_absolute(path_b):
        return path_b
    return paths.normalize(paths.join(path_a, path_b))

def path_contains_up_level_references(path):
    return path.startswith("..") and (len(path) == 2 or path[2] == "/")

def root_relative_path(file):
    """Returns the path of `file` relative to its root.

    A Starlark implementation of `Artifact.getRootRelativePath()`.

    Args:
        file: (File) The file to get the root-relative path for.

    Returns:
        (str) The root-relative path of the file.
    """

    # This function matches Bazel's Artifact.getRootRelativePath() implementation bug-for-bug,
    # including the surprising behavior that the result starts with "external/<repo>/" for external
    # source files, but not for external generated files.
    if not file.is_source:
        # https://github.com/bazelbuild/bazel/blob/795af54db5c348af5ca8b2961a982b399206ea20/src/main/java/com/google/devtools/build/lib/actions/Artifact.java#L310
        return file.path[len(file.root.path) + 1:]

    # https://github.com/bazelbuild/bazel/blob/795af54db5c348af5ca8b2961a982b399206ea20/src/main/java/com/google/devtools/build/lib/actions/Artifact.java#L786
    short_path = file.short_path
    if not short_path.startswith("../"):
        return short_path

    # This is a file in an external repo, skip over the repo name.
    return short_path[short_path.index("/", 3) + 1:]
