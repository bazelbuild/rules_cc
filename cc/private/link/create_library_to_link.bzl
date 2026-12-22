# Copyright 2025 The Bazel Authors. All rights reserved.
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
The cc_common.create_library_to_link function.
"""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("//cc/common:cc_helper_internal.bzl", "is_versioned_shared_library", "path_contains_up_level_references")
load("//cc/common:feature_names.bzl", "feature_names")
load("//cc/private/compile:lto_compilation_context.bzl", _EMPTY_LTO = "EMPTY_LTO_COMPILATION_CONTEXT")
load("//cc/private/link:dynamic_library_symlink.bzl", "dynamic_library_symlink", "dynamic_library_symlink2")
load("//cc/private/link:library_to_link.bzl", _LibraryToLinkInfo = "LibraryToLinkInfo", _make_library_to_link = "make_library_to_link")
load("//cc/private/link:lto_backends.bzl", "create_shared_non_lto_artifacts")

LibraryToLinkInfo = _LibraryToLinkInfo
make_library_to_link = _make_library_to_link

_DYNAMIC_LIBRARY_EXTENSIONS = (".so", ".dylib", ".dll", ".pyd", ".wasm", ".tgt", ".vpi")
_INTERFACE_LIBRARY_EXTENSIONS = (".ifso", ".tbd", ".lib", ".dll.a")
_INTERFACE_OR_DYNAMIC_LIBRARY_EXTENSIONS = _INTERFACE_LIBRARY_EXTENSIONS + (".so", ".dylib")
_STATIC_LIBRARY_EXTENSIONS = (".a", ".lib", ".rlib")
_ALWAYSLINK_STATIC_LIBRARY_EXTENSIONS = _STATIC_LIBRARY_EXTENSIONS + (".lo",)
_STATIC_LIBRARY_EXCLUDED_EXTENSIONS = (".lo.lib", ".if.lib")
_ALWAYSLINK_STATIC_LIBRARY_EXCLUDED_EXTENSIONS = (".pic.lo", ".if.lib")
_PIC_ALWAYSLINK_STATIC_LIBRARY_EXCLUDED_EXTENSIONS = (".if.lib",)

def create_library_to_link(
        *,
        actions,
        feature_configuration = None,
        cc_toolchain = None,
        static_library = None,
        pic_static_library = None,
        dynamic_library = None,
        interface_library = None,
        pic_objects = None,
        objects = None,
        lto_compilation_context = None,
        pic_lto_compilation_context = None,
        alwayslink = False,
        dynamic_library_symlink_path = "",
        interface_library_symlink_path = "",
        must_keep_debug = False):
    """Creates a `LibraryToLink` struct with information for linking a single library.

    Validates the names of all the passed in `File`s.

    Creates a symlink for `dynamic_library` and `interface_library` in `_solib_` directory.

    Args:
        actions: (Actions) `actions` object.
        feature_configuration: (FeatureConfiguration) `feature_configuration` to be queried.
        cc_toolchain: (CcToolchainInfo) CcToolchainInfo provider to be used.
        static_library: (File|None) Static library to be linked.
        pic_static_library: (File|None) PIC static library to be linked.
        dynamic_library: (File|None) Dynamic library to be linked. Always used for runtime and used for
            linking if `interface_library` is not passed.
        interface_library: (File|None) Interface library to be linked.
        pic_objects: (list[File]|None) PIC object files to be linked.
        objects: (list[File]|None)  Non-PIC object files to be linked.
        lto_compilation_context: (LtoCompilationContext) Experimental, do not use.
        pic_lto_compilation_context: (LtoCompilationContext) Experimental, do not use.
        alwayslink: (bool) Whether to link the static library/objects in the --whole_archive block.
        dynamic_library_symlink_path: (str) Override the default path of the dynamic library link
            in the solib directory. Empty string to use the default.
        interface_library_symlink_path: (str) Override the default path of the interface library
            link in the solib directory. Empty string to use the default.
        must_keep_debug: (bool) Experimental, do not use.

    Returns:
        (LibraryToLink)
    """
    errors = []
    _fail = lambda error: errors.append(error)
    _validate_ext = lambda *args, **kwargs: _validate_extension(fail = _fail, *args, **kwargs)

    if dynamic_library_symlink_path:
        _validate_symlink_path("dynamic_library_symlink_path", dynamic_library_symlink_path)
        _validate_ext(
            dynamic_library_symlink_path,
            _DYNAMIC_LIBRARY_EXTENSIONS,
            is_versioned_shared_library,
            empty_ext = True,
        )

    if interface_library_symlink_path:
        _validate_symlink_path("interface_library_symlink_path", interface_library_symlink_path)
        _validate_ext(interface_library_symlink_path, _INTERFACE_LIBRARY_EXTENSIONS)

    if static_library:
        if alwayslink:
            _validate_ext(
                static_library,
                _ALWAYSLINK_STATIC_LIBRARY_EXTENSIONS,
                not_ext = _ALWAYSLINK_STATIC_LIBRARY_EXCLUDED_EXTENSIONS,
                empty_ext = True,
            )
        else:
            _validate_ext(
                static_library,
                _STATIC_LIBRARY_EXTENSIONS,
                not_ext = _STATIC_LIBRARY_EXCLUDED_EXTENSIONS,
                empty_ext = True,
            )

    if pic_static_library:
        if alwayslink:
            # Ideally we'd allow only `.pic.lo` instead of `.lo`, `.pic.a` instead of `.a`, `.lo.lib` instead of `.lib`
            # but in reality pic libs are often called same as no-pic.
            _validate_ext(
                pic_static_library,
                _ALWAYSLINK_STATIC_LIBRARY_EXTENSIONS,
                not_ext = _PIC_ALWAYSLINK_STATIC_LIBRARY_EXCLUDED_EXTENSIONS,
                empty_ext = True,
            )
        else:
            _validate_ext(
                pic_static_library,
                _STATIC_LIBRARY_EXTENSIONS,
                not_ext = _STATIC_LIBRARY_EXCLUDED_EXTENSIONS,
                empty_ext = True,
            )

    if dynamic_library:
        _validate_ext(dynamic_library, _DYNAMIC_LIBRARY_EXTENSIONS, is_versioned_shared_library, empty_ext = True)

    if interface_library:
        _validate_ext(interface_library, _INTERFACE_OR_DYNAMIC_LIBRARY_EXTENSIONS)

    if errors:
        fail("\n".join(errors))

    resolved_symlink_dynamic_library = None
    if dynamic_library:
        if not cc_toolchain:
            fail("If you pass 'dynamic_library', you must also pass a 'cc_toolchain'")
        if not feature_configuration:
            fail("If you pass 'dynamic_library', you must also pass a 'feature_configuration'")
        if not feature_configuration.is_enabled(feature_names.TARGETS_WINDOWS):
            resolved_symlink_dynamic_library = dynamic_library
            if dynamic_library_symlink_path:
                if dynamic_library.short_path.startswith("_solib_"):
                    fail("dynamic_library must not be a symbolic link in the solib directory. Got '%s'" % dynamic_library.short_path)
                dynamic_library = dynamic_library_symlink2(actions, dynamic_library, cc_toolchain._solib_dir, dynamic_library_symlink_path)
            else:
                dynamic_library = dynamic_library_symlink(actions, dynamic_library, cc_toolchain._solib_dir, True, True)

    resolved_symlink_interface_library = None
    if interface_library:
        if not cc_toolchain:
            fail("If you pass 'interface_library', you must also pass a 'cc_toolchain'")
        if not feature_configuration:
            fail("If you pass 'interface_library', you must also pass a 'feature_configuration'")
        if not feature_configuration.is_enabled(feature_names.TARGETS_WINDOWS):
            resolved_symlink_interface_library = interface_library
            if interface_library_symlink_path:
                if interface_library.short_path.startswith("_solib_"):
                    fail("dynamic_library must not be a symbolic link in the solib directory. Got '%s'" % dynamic_library.short_path)
                interface_library = dynamic_library_symlink2(actions, interface_library, cc_toolchain._solib_dir, interface_library_symlink_path)
            else:
                interface_library = dynamic_library_symlink(actions, interface_library, cc_toolchain._solib_dir, True, True)

    identifier = static_library or pic_static_library or dynamic_library or interface_library
    if not identifier:
        fail("Must pass at least one of the following parameters: static_library, pic_static_library, " +
             "dynamic_library and interface_library.")

    library_identifier = identifier.short_path.removesuffix(".pic.a").removesuffix(".nopic.a").removesuffix(".pic.lo")
    library_identifier = paths.replace_extension(library_identifier, "")

    objects = objects or []
    pic_objects = pic_objects or []

    if lto_compilation_context and static_library and objects != None:
        shared_non_lto_backends = create_shared_non_lto_artifacts(
            actions,
            lto_compilation_context,
            False,
            feature_configuration,
            cc_toolchain,
            False,
            objects,
        )
    else:
        shared_non_lto_backends = None

    if pic_lto_compilation_context and pic_static_library and pic_objects != None:
        pic_shared_non_lto_backends = create_shared_non_lto_artifacts(
            actions,
            pic_lto_compilation_context,
            False,
            feature_configuration,
            cc_toolchain,
            True,
            pic_objects,
        )
    else:
        pic_shared_non_lto_backends = None

    lto_compilation_context = lto_compilation_context or _EMPTY_LTO
    pic_lto_compilation_context = pic_lto_compilation_context or _EMPTY_LTO

    disable_whole_archive = bool(
        feature_configuration and
        feature_configuration.is_enabled(feature_names.DISABLE_WHOLE_ARCHIVE_FOR_STATIC_LIB),
    )
    if (static_library or pic_static_library) and alwayslink and disable_whole_archive:
        fail("Attribute alwayslink: alwayslink should not be True for a target" +
             " with the disable_whole_archive_for_static_lib feature enabled.")

    return make_library_to_link(
        static_library = static_library,
        pic_static_library = pic_static_library,
        objects = objects,
        pic_objects = pic_objects,
        dynamic_library = dynamic_library,
        resolved_symlink_dynamic_library = resolved_symlink_dynamic_library,
        interface_library = interface_library,
        resolved_symlink_interface_library = resolved_symlink_interface_library,
        alwayslink = alwayslink,
        _library_identifier = library_identifier,
        _disable_whole_archive = disable_whole_archive,
        _must_keep_debug = must_keep_debug,
        _lto_compilation_context = lto_compilation_context,
        _pic_lto_compilation_context = pic_lto_compilation_context,
        _shared_non_lto_backends = shared_non_lto_backends,
        _pic_shared_non_lto_backends = pic_shared_non_lto_backends,
        _contains_objects = bool(objects) or bool(pic_objects),
    )

# buildifier: disable=name-conventions
_UnboundValueProviderDoNotUse = provider("This provider is used as default value for optional function parameters.", fields = [])
_UNBOUND = _UnboundValueProviderDoNotUse()

def copy_library_to_link(
        library,
        *,
        static_library = _UNBOUND,
        pic_static_library = _UNBOUND,
        dynamic_library = _UNBOUND,
        interface_library = _UNBOUND,
        objects = _UNBOUND,
        pic_objects = _UNBOUND,
        alwayslink = _UNBOUND,
        lto_compilation_context = _UNBOUND,
        pic_lto_compilation_context = _UNBOUND,
        must_keep_debug = _UNBOUND,
        resolved_symlink_dynamic_library = _UNBOUND,
        resolved_symlink_interface_library = _UNBOUND):
    """Creates a copy of an existing `LibraryToLink` with optional overrides."""
    new_objects = objects if objects != _UNBOUND else library.objects
    new_pic_objects = pic_objects if pic_objects != _UNBOUND else library.pic_objects
    return make_library_to_link(
        static_library = static_library if static_library != _UNBOUND else library.static_library,
        pic_static_library = pic_static_library if pic_static_library != _UNBOUND else library.pic_static_library,
        dynamic_library = dynamic_library if dynamic_library != _UNBOUND else library.dynamic_library,
        interface_library = interface_library if interface_library != _UNBOUND else library.interface_library,
        resolved_symlink_dynamic_library = resolved_symlink_dynamic_library if resolved_symlink_dynamic_library != _UNBOUND else library.resolved_symlink_dynamic_library,
        resolved_symlink_interface_library = resolved_symlink_interface_library if resolved_symlink_interface_library != _UNBOUND else library.resolved_symlink_interface_library,
        objects = new_objects,
        pic_objects = new_pic_objects,
        alwayslink = alwayslink if alwayslink != _UNBOUND else library.alwayslink,
        _library_identifier = library._library_identifier,
        _contains_objects = bool(new_objects) or bool(new_pic_objects),
        _disable_whole_archive = library._disable_whole_archive,
        _link_as_archive = library._link_as_archive,
        _must_keep_debug = must_keep_debug if must_keep_debug != _UNBOUND else library._must_keep_debug,
        _lto_compilation_context = lto_compilation_context if lto_compilation_context != _UNBOUND else library._lto_compilation_context,
        _pic_lto_compilation_context = pic_lto_compilation_context if pic_lto_compilation_context != _UNBOUND else library._pic_lto_compilation_context,
        _shared_non_lto_backends = getattr(library, "_shared_non_lto_backends", {}),
        _pic_shared_non_lto_backends = getattr(library, "_pic_shared_non_lto_backends", {}),
    )

def _validate_symlink_path(attr, path):
    if not path or paths.is_absolute(path) or path_contains_up_level_references(path):
        fail("%s must be a relative file path. Got '%s" % (attr, path))

def _validate_extension(path, extensions, func = None, not_ext = (), fail = fail, empty_ext = False):
    path = getattr(path, "basename", path)  # Handle str|File
    path_lower = path.lower()
    if path_lower.endswith(not_ext):
        fail("'%s' does not have any of the allowed extensions %s" % (path, ", ".join(extensions)))
    if path_lower.endswith(extensions):
        return
    if empty_ext:
        _, actual_ext = paths.split_extension(path)
        if actual_ext == "":
            return
    if func and func(struct(basename = path)):
        return
    fail("'%s' does not have any of the allowed extensions %s" % (path, ", ".join(extensions)))
