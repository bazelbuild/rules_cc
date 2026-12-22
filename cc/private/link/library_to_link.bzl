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
"""LibraryToLinkInfo provider and low-level constructors."""

load("//cc/private:cc_internal.bzl", _cc_internal = "cc_internal")

_warning = """ Don't use this field. It's intended for internal use and will be changed or removed
    without warning."""

# A library the user can link to. This is different from a simple linker input in that it also has
# a library identifier.
LibraryToLinkInfo = provider(
    "A library the user can link against.",
    fields = {
        "static_library": "Artifact of static library to be linked.",
        "pic_static_library": "Artifact of pic static library to be linked.",
        "dynamic_library": """Artifact of dynamic library to be linked. Always used for runtime
            and used for linking if `interface_library` is not passed.""",
        "interface_library": "Artifact of interface library to be linked.",
        "resolved_symlink_dynamic_library": """The resolved `Artifact` of the dynamic library
            to be linked if `dynamic_library` is a symlink, otherwise this is None.""",
        "resolved_symlink_interface_library": """The resolved `Artifact` of the interface library
            to be linked if `interface_library` is a symlink, otherwise this is None.""",
        "objects": "List of object files in the library.",
        "pic_objects": "List of pic object files in the library.",
        "alwayslink": "Whether to link the static library/objects in the --whole_archive block.",
        "lto_bitcode_files": "List of LTO bitcode files in the library.",
        "pic_lto_bitcode_files": "List of pic LTO bitcode files in the library.",
        "_library_identifier": _warning,
        "_contains_objects": """
This is essential for start-end library functionality. _contains_objects is False when calling
cc_common.create_library_to_link with empty object files. This signifies to start-end that an
archive needs to be used. On the other hand cc_common.link will set object files to exactly
what's in the archive. Start-end library functionality may correctly expand the object files.
In case they are empty, this means also the archive is empty.""" + _warning,
        "_disable_whole_archive": _warning,
        "_link_as_archive": """
True when the library requested the `link_as_archive` feature. Downstream links then pass the
static archive instead of the object files (no --start-lib/--end-lib), and LTO indexing/backends
skip the library, exactly like a precompiled archive. Debug info (.dwo) routing is unaffected
because it flows through the compilation outputs, not the LibraryToLink. See
docs/features.md#link_as_archive.""" + _warning,
        "_must_keep_debug": """
TODO(b/338618120): This is just needed for Go, do not expose to Starlark and try to remove it.
This was introduced to let a linker input declare that it needs debug info in the executable.
Specifically, this was introduced for linking Go into a C++ binary when using the gccgo compiler.
        """ + _warning,
        "_lto_compilation_context": _warning,
        "_pic_lto_compilation_context": _warning,
        "_shared_non_lto_backends": _warning,
        "_pic_shared_non_lto_backends": _warning,
    },
)

# buildifier: disable=function-docstring-args
# buildifier: disable=function-docstring-return
def make_library_to_link(
        *,
        static_library = None,
        pic_static_library = None,
        dynamic_library = None,
        interface_library = None,
        resolved_symlink_dynamic_library = None,
        resolved_symlink_interface_library = None,
        objects = [],
        pic_objects = [],
        alwayslink = False,
        _library_identifier,
        _contains_objects = False,
        _disable_whole_archive = False,
        _link_as_archive = False,
        _must_keep_debug = False,
        _lto_compilation_context = None,
        _pic_lto_compilation_context = None,
        _shared_non_lto_backends = {},
        _pic_shared_non_lto_backends = {}):
    """Constructs a frozen LibraryToLink."""
    if not (static_library or pic_static_library or dynamic_library or interface_library):
        fail("At least on library artifact must be non null")
    if resolved_symlink_dynamic_library and not dynamic_library:
        fail("resolved_symlink_dynamic_library without dynamic_library")
    if resolved_symlink_interface_library and not interface_library:
        fail("resolved_symlink_interface_library without interface_library")
    return LibraryToLinkInfo(
        static_library = static_library,
        pic_static_library = pic_static_library,
        interface_library = interface_library,
        dynamic_library = dynamic_library,
        resolved_symlink_dynamic_library = resolved_symlink_dynamic_library,
        resolved_symlink_interface_library = resolved_symlink_interface_library,
        objects = _cc_internal.freeze(objects),
        pic_objects = _cc_internal.freeze(pic_objects),
        alwayslink = alwayslink,
        # LTO data duplication is forced by public APIs
        lto_bitcode_files = _cc_internal.freeze(_lto_compilation_context.lto_bitcode_inputs.keys() if _lto_compilation_context else []),
        pic_lto_bitcode_files = _cc_internal.freeze(_pic_lto_compilation_context.lto_bitcode_inputs.keys() if _pic_lto_compilation_context else []),
        _library_identifier = _library_identifier,
        _contains_objects = _contains_objects,
        _must_keep_debug = _must_keep_debug,
        _disable_whole_archive = _disable_whole_archive,
        _link_as_archive = _link_as_archive,
        _lto_compilation_context = _lto_compilation_context,
        _pic_lto_compilation_context = _pic_lto_compilation_context,
        _shared_non_lto_backends = _cc_internal.freeze(_shared_non_lto_backends),
        _pic_shared_non_lto_backends = _cc_internal.freeze(_pic_shared_non_lto_backends),
    )

def with_link_as_archive(library, link_as_archive):
    """Returns a copy of `library` with `_link_as_archive` set. Internal to rules_cc."""
    if library._link_as_archive == link_as_archive:
        return library
    return make_library_to_link(
        static_library = library.static_library,
        pic_static_library = library.pic_static_library,
        dynamic_library = library.dynamic_library,
        interface_library = library.interface_library,
        resolved_symlink_dynamic_library = library.resolved_symlink_dynamic_library,
        resolved_symlink_interface_library = library.resolved_symlink_interface_library,
        objects = library.objects,
        pic_objects = library.pic_objects,
        alwayslink = library.alwayslink,
        _library_identifier = library._library_identifier,
        _contains_objects = library._contains_objects,
        _disable_whole_archive = library._disable_whole_archive,
        _link_as_archive = link_as_archive,
        _must_keep_debug = library._must_keep_debug,
        _lto_compilation_context = library._lto_compilation_context,
        _pic_lto_compilation_context = library._pic_lto_compilation_context,
        _shared_non_lto_backends = getattr(library, "_shared_non_lto_backends", {}),
        _pic_shared_non_lto_backends = getattr(library, "_pic_shared_non_lto_backends", {}),
    )
