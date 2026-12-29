# Copyright 2023 The Bazel Authors. All rights reserved.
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
"""Compilation helper for C++ rules."""

load("@bazel_features//:features.bzl", "bazel_features")
load("@bazel_skylib//lib:paths.bzl", "paths")
load(
    "//cc/common:cc_helper_internal.bzl",
    "extensions",
    "get_relative_path",
    "package_source_root",
    "repository_exec_path",
)
load("//cc/common:feature_names.bzl", "feature_names")
load("//cc/common:semantics.bzl", "STRIP_INCLUDE_PREFIX_APPLIES_TO_TEXTUAL_HEADERS", "USE_EXEC_ROOT_FOR_VIRTUAL_INCLUDES_SYMLINKS")
load("//cc/private:cc_info.bzl", "create_compilation_context", "create_module_map", "get_module_map_name", "module_map_name_for_label")
load("//cc/private:cc_internal.bzl", _cc_internal = "cc_internal")

_VIRTUAL_INCLUDES_DIR = "_virtual_includes"

def _include_dir(directory, repo_path, sibling_repo_layout):
    if sibling_repo_layout:
        return directory
    else:
        return get_relative_path(directory, repo_path)

_EXTERNAL_REPOSITORY_PREFIXES = ("external/", "../")

def _repo_relative_path(artifact):
    relative_path = artifact.path
    if artifact.is_source:
        if artifact.owner.workspace_root:
            relative_path = "/".join(relative_path.split("/")[2:])
    else:
        relative_path = paths.relativize(relative_path, artifact.root.path)

    if artifact.owner.workspace_root.startswith(_EXTERNAL_REPOSITORY_PREFIXES) and \
       relative_path.startswith("external/"):
        relative_path = "/".join(relative_path.split("/")[2:])

    return relative_path

def _compute_public_headers(
        actions,
        config,
        public_headers_artifacts,
        include_prefix,
        strip_include_prefix,
        label,
        binfiles_dir,
        non_module_map_headers,
        is_sibling_repository_layout,
        shorten_virtual_includes,
        skip_virtual_includes,
        *,
        must_use_strip_prefix = True):
    if include_prefix:
        if not paths.is_normalized(include_prefix, False):
            fail("include prefix should not contain uplevel references: " + include_prefix)
        if paths.is_absolute(include_prefix):
            fail("include prefix should be a relative path: " + include_prefix)

    if strip_include_prefix:
        if not paths.is_normalized(strip_include_prefix, False):
            fail("strip include prefix should not contain uplevel references: " + strip_include_prefix)
        strip_prefix = strip_include_prefix
        if strip_prefix.startswith("//"):
            strip_prefix = strip_prefix[1:]
        if paths.is_absolute(strip_prefix):
            # Very crude way of determining driver length, but the best one at the same time.
            strip_driver_length = 0
            if strip_prefix.startswith("/"):  # Unix
                strip_driver_length = 1
            elif len(strip_prefix) > 1 and strip_prefix[1] == ":":  # Windows
                strip_driver_length = 3
            strip_prefix = strip_prefix[strip_driver_length:]
        else:
            # paths.normalize differs from Java normalize call in a way
            # that if string to be normalized is "." Starlark version returns ".",
            # while Java version returns an empty string "".
            # Because of this if label.package is an empty string and strip_prefix
            # is "." get_relative_path("", ".") returns "." instead of "".
            strip_prefix = get_relative_path(label.package, strip_prefix)
            if strip_prefix == ".":
                strip_prefix = ""

    elif include_prefix:
        strip_prefix = label.package
    else:
        strip_prefix = None

    if strip_prefix and strip_prefix.startswith("/"):
        strip_prefix = strip_prefix[1:]

    if include_prefix and include_prefix.startswith("/"):
        include_prefix = include_prefix[1:]

    if (strip_prefix == None and not include_prefix) or not public_headers_artifacts:
        # If CppOptions.experimentalStarlarkCompiling is enabled, then
        # strip_include_prefix and include_prefix are not None.
        # If the option is disabled, their default values (from CcCompilationHelper) are None.
        #
        # Special case: when "strip_include_prefix = '.'" is set in a target located in
        # workspace/BUILD.bazel, strip_prefix will be "", not None.
        # Thus, we check differently for empty values.
        #
        # If neither strip_include_prefix nor include_prefix is specified,
        # we don't need to create virtual headers, so we return the public headers as-is.
        return struct(
            headers = public_headers_artifacts + non_module_map_headers,
            module_map_headers = public_headers_artifacts,
            virtual_include_path = None,
            virtual_include_symlink_prefix = None,
            virtual_to_original_headers = [],
        )

    # When only stripping, we don't need to use _virtual_include path
    if skip_virtual_includes and strip_prefix and not include_prefix:
        module_map_headers = []
        virtual_to_original_headers_list = []
        include_paths = {}
        for original_header in public_headers_artifacts:
            repo_relative_path = _repo_relative_path(original_header)
            if not repo_relative_path.startswith(strip_prefix):
                if not must_use_strip_prefix:
                    module_map_headers.append(original_header)
                    continue

                fail("header '{}' is not under the specified strip prefix '{}'".format(repo_relative_path, strip_prefix))
            include_path = original_header.root.path
            workspace_root = original_header.owner.workspace_root
            if not include_path:  # this is a source/non-generated file
                include_path = workspace_root
            elif workspace_root.startswith("external/"):
                # in non-sibling repo layout, we need to add workspace root as well
                include_path = include_path + "/" + workspace_root
            include_path = get_relative_path(include_path, strip_prefix)
            include_paths[include_path] = True
            module_map_headers.append(original_header)

        virtual_headers = module_map_headers + non_module_map_headers

        # We can only handle 1 include path. In case there are more, fallback to _virtual_imports.
        if len(include_paths.keys()) == 1:
            return struct(
                headers = virtual_headers,
                module_map_headers = module_map_headers,
                virtual_include_path = include_paths.keys()[0],
                virtual_include_symlink_prefix = None,
                virtual_to_original_headers = virtual_to_original_headers_list,
            )

    module_map_headers = []
    virtual_to_original_headers_list = []
    source_package_path = package_source_root(label.repo_name, label.package, is_sibling_repository_layout)
    if shorten_virtual_includes:
        virtual_include_dir = paths.join(_VIRTUAL_INCLUDES_DIR, "%x" % hash(paths.join(source_package_path, label.name)))
    else:
        virtual_include_dir = paths.join(source_package_path, _VIRTUAL_INCLUDES_DIR, label.name)
    for original_header in public_headers_artifacts:
        repo_relative_path = _repo_relative_path(original_header)
        if not repo_relative_path.startswith(strip_prefix):
            if not must_use_strip_prefix:
                module_map_headers.append(original_header)
                continue

            fail("header '{}' is not under the specified strip prefix '{}'".format(repo_relative_path, strip_prefix))
        include_path = paths.relativize(repo_relative_path, strip_prefix)
        if include_prefix != None:
            include_path = get_relative_path(include_prefix, include_path)

        virtual_header = actions.declare_shareable_artifact(paths.join(virtual_include_dir, include_path))
        actions.symlink(
            output = virtual_header,
            target_file = original_header,
            progress_message = "Symlinking virtual headers for %{label}",
            use_exec_root_for_source = USE_EXEC_ROOT_FOR_VIRTUAL_INCLUDES_SYMLINKS,
        )
        module_map_headers.append(virtual_header)
        if config.coverage_enabled:
            virtual_to_original_headers_list.append((virtual_header.path, original_header.path))

        module_map_headers.append(original_header)

    virtual_headers = module_map_headers + non_module_map_headers
    virtual_include_path = paths.join(binfiles_dir, virtual_include_dir)
    return struct(
        headers = virtual_headers,
        module_map_headers = module_map_headers,
        virtual_include_path = virtual_include_path,
        virtual_include_symlink_prefix = virtual_include_path + "/",
        virtual_to_original_headers = virtual_to_original_headers_list,
    )

def _generates_header_module(feature_configuration, public_headers, private_headers, generate_action):
    return feature_configuration.is_enabled(feature_names.HEADER_MODULES) and \
           (public_headers or private_headers) and \
           generate_action

def _header_module_artifact(actions, label, is_sibling_repository_layout, suffix, extension):
    object_dir = paths.join(paths.join(package_source_root(label.repo_name, label.package, is_sibling_repository_layout), "_objs"), label.name)
    base_name = label.name.split("/")[-1]
    output_path = paths.join(object_dir, base_name + suffix + extension)
    return actions.declare_shareable_artifact(output_path)

def _collect_module_maps(deps, cc_toolchain_compilation_context, additional_cpp_module_maps):
    # TODO(bazel-team): Here we use the implementationDeps to build the dependents of this rule's
    # module map. This is technically incorrect for the following reasons:
    #  - Clang will not issue a layering_check warning if headers from implementation deps are
    #    included from headers of this library.
    #  - If we were to ever build with modules, Clang might store this dependency inside the .pcm
    # It should be evaluated whether this is ok.  If this turned into a problem at some
    # point, we could probably just declare two different modules with different use-declarations
    # in the module map file.
    direct_module_maps = []
    transitive_module_maps = []
    for cc_context in deps:
        if cc_context._module_map != None:
            direct_module_maps.append(cc_context._module_map)
        transitive_module_maps.append(cc_context._exporting_module_maps)

    if cc_toolchain_compilation_context != None and cc_toolchain_compilation_context._module_map != None:
        direct_module_maps.append(cc_toolchain_compilation_context._module_map)

    direct_module_maps.extend(additional_cpp_module_maps)

    return depset(direct = direct_module_maps, transitive = transitive_module_maps)

_ModuleMapInfo = provider(
    doc = "An internal provider for create_module_map_action().",
    fields = [
        "module_map",
        "public_headers",
        "textual_headers",
        "private_headers",
        "public_textual_headers",
        "dependency_module_maps",
        "additional_exported_headers",
        "separate_module_headers",
        "compiled_module",
        "generate_submodules",
        "extern_dependencies",
        "leading_periods",
    ],
)

def _module_map_struct_to_module_map_content(parameters, tree_expander):
    lines = []
    module_map = parameters.module_map
    module_name = get_module_map_name(module_map)
    lines.append("module \"%s\" {" % module_name)
    lines.append("  export *")

    def expanded(artifacts):
        expanded = []
        for artifact in artifacts:
            if artifact.is_directory:
                expanded.extend(tree_expander.expand(artifact))
            else:
                expanded.append(artifact)
        return expanded

    def add_header(path, visibility, can_compile):
        header_line = []
        if parameters.generate_submodules:
            lines.append("  module \"" + path + "\" {")
            lines.append("    export *")
            header_line.append("  ")
        header_line.append("  ")
        if visibility:
            header_line.append(visibility)
            header_line.append(" ")
        should_compile = parameters.compiled_module and not path.endswith(".inc")
        if not can_compile or not should_compile:
            header_line.append("textual ")
        header_line.append("header \"")
        header_line.append(parameters.leading_periods)
        header_line.append(path)
        header_line.append("\"")
        lines.append("".join(header_line))
        if parameters.generate_submodules:
            lines.append("  }")

    added_paths = set()
    for header in expanded(parameters.public_headers):
        if header.path in added_paths:
            continue
        add_header(path = header.path, visibility = "", can_compile = True)
        added_paths.add(header.path)

    for header in expanded(parameters.textual_headers):
        if header.path in added_paths:
            continue
        add_header(path = header.path, visibility = "", can_compile = False)
        added_paths.add(header.path)

    for header in expanded(parameters.private_headers):
        if header.path in added_paths:
            continue
        add_header(path = header.path, visibility = "private", can_compile = True)
        added_paths.add(header.path)

    for header in parameters.separate_module_headers:
        if header.path in added_paths:
            continue
        add_header(path = header.path, visibility = "", can_compile = False)
        added_paths.add(header.path)

    for header in expanded(parameters.public_textual_headers):
        if header.path in added_paths:
            continue
        add_header(path = header.path, visibility = "", can_compile = False)
        added_paths.add(header.path)

    for path in parameters.additional_exported_headers:
        if path in added_paths:
            continue
        add_header(path = path, visibility = "", can_compile = False)
        added_paths.add(path)

    dependency_module_maps = parameters.dependency_module_maps.to_list()
    for dep in dependency_module_maps:
        lines.append("  use \"" + get_module_map_name(dep) + "\"")

    if parameters.separate_module_headers:
        separate_name = module_name + ".sep"
        lines.append("  use \"" + separate_name + "\"")
        lines.append("}")
        lines.append("module \"" + separate_name + "\" {")
        lines.append("  export *")

        added_paths = set()
        for header in parameters.separate_module_headers:
            if header.path in added_paths:
                continue
            add_header(path = header.path, visibility = "", can_compile = True)
            added_paths.add(header.path)

        for dep in dependency_module_maps:
            lines.append("  use \"" + get_module_map_name(dep) + "\"")

    lines.append("}")

    if parameters.extern_dependencies:
        for dep in dependency_module_maps:
            lines.append(
                "extern module \"" + get_module_map_name(dep) + "\" \"" +
                parameters.leading_periods + dep.file.path + "\"",
            )

    return lines

def _create_module_map_action(
        actions,
        module_map,
        private_headers,
        public_headers,
        textual_headers,
        public_textual_headers,
        dependency_module_maps,
        additional_exported_headers,
        separate_module_headers,
        compiled_module,
        module_map_home_is_cwd,
        generate_submodules,
        extern_dependencies,
        execution_requirements):
    content = actions.args()
    content.set_param_file_format("multiline")
    segments_to_exec_path = module_map.file.path.count("/")
    leading_periods = "" if module_map_home_is_cwd else "../" * segments_to_exec_path
    public_headers = _cc_internal.freeze(public_headers)
    private_headers = _cc_internal.freeze(private_headers)
    public_textual_headers = _cc_internal.freeze(public_textual_headers)
    additional_exported_headers = _cc_internal.freeze(additional_exported_headers)
    separate_module_headers = _cc_internal.freeze(separate_module_headers)
    data_struct = _ModuleMapInfo(
        module_map = module_map,
        public_headers = public_headers,
        textual_headers = textual_headers,
        private_headers = private_headers,
        public_textual_headers = public_textual_headers,
        dependency_module_maps = dependency_module_maps,
        additional_exported_headers = additional_exported_headers,
        separate_module_headers = separate_module_headers,
        compiled_module = compiled_module,
        generate_submodules = generate_submodules,
        extern_dependencies = extern_dependencies,
        leading_periods = leading_periods,
    )
    content.add_all([data_struct], map_each = _module_map_struct_to_module_map_content)

    # We need to add all tree artifacts to the args object directly so we they can be
    # expanded in the _module_map_struct_to_module_map_content callback function.
    # We don't want to do anything with them at this point, so the map_each callback should be a
    # simple null function.
    tree_artifacts = [h for h in private_headers if h.is_directory]
    tree_artifacts += [h for h in public_headers if h.is_directory]
    tree_artifacts += [h for h in textual_headers if h.is_directory]
    tree_artifacts += [h for h in public_textual_headers if h.is_directory]
    content.add_all(tree_artifacts, map_each = lambda x: None, allow_closure = True)

    write_kwargs = {}
    if execution_requirements:
        write_kwargs["execution_requirements"] = execution_requirements
    actions.write(module_map.file, content = content, is_executable = True, mnemonic = "CppModuleMap", **write_kwargs)

def _non_source_rel_path(hdr):
    # Derived File paths are normalized as `<root.path>/<rel_path>`; slicing
    # avoids `paths.relativize`, which splits and normalizes both paths on
    # every header.
    root_path = hdr.root.path
    return hdr.path[len(root_path) + 1:] if root_path else hdr.path

def _non_source_rel_dir(hdr):
    rel_path = _non_source_rel_path(hdr)
    slash = rel_path.rfind("/")
    return rel_path[:slash] if slash != -1 else ""

def _join_root_path(root_path, rel_dir):
    if not rel_dir or rel_dir == ".":
        return root_path
    return root_path + "/" + rel_dir if root_path else rel_dir

def _hdr_exec_prefix(hdr, sibling_repo_layout):
    if sibling_repo_layout and hdr.owner and hdr.owner.workspace_name:
        return repository_exec_path(hdr.owner.workspace_name, True)
    return ""

def _has_foreign_dep_root(deps, repo_path, bin_include_dir, gen_include_dir):
    """Returns True if any dep may originate from an output root other than this target's.

    Even when all of this target's own headers live in `(binfiles_dir, genfiles_dir)`,
    a dependency evaluated in another root can declare `includes` that only carry
    that foreign root's prefix. Checking each dep's small `quote_includes` depset
    lets single-root targets skip scanning transitive `includes` / `system_includes`.
    """

    # create_compilation_context normalizes "" to "." via paths.normalize.
    norm_repo_path = repo_path or "."
    for d in deps:
        if d.external_includes:
            return True
        if not d.quote_includes:
            # Conservative fallback for raw `create_compilation_context` deps
            # that omit `quote_includes`.
            if d.includes or d.system_includes or d.headers:
                return True
            continue
        for q in d.quote_includes.to_list():
            if q != norm_repo_path and q != bin_include_dir and q != gen_include_dir:
                return True
    return False

def _gendir_include_dirs_from_flags(user_compile_flags, cxx_flags, conly_flags, binfiles_dir, genfiles_dir):
    """Extracts root-relative include directories from `-I`/`-iquote`/`-isystem` flags under `binfiles_dir`/`genfiles_dir`."""
    if not binfiles_dir and not genfiles_dir:
        return None
    check_gen = bool(genfiles_dir) and genfiles_dir != binfiles_dir
    dirs = None
    for flags in (user_compile_flags, cxx_flags, conly_flags):
        if not flags:
            continue
        has_root = False
        for flag in flags:
            if (binfiles_dir and binfiles_dir in flag) or (check_gen and genfiles_dir in flag):
                has_root = True
                break
        if not has_root:
            continue
        num_flags = len(flags)
        roots = (binfiles_dir, genfiles_dir) if check_gen else (binfiles_dir,)
        for i, flag in enumerate(flags):
            val = None
            for prefix in ("-isystem", "-iquote", "-I"):
                if flag == prefix and i + 1 < num_flags:
                    val = flags[i + 1].strip()
                    break
                if flag.startswith(prefix) and len(flag) > len(prefix):
                    val = flag[len(prefix):].strip()
                    break
            if val != None:
                for root in roots:
                    if not root:
                        continue
                    if val == root:
                        if dirs == None:
                            dirs = {}
                        dirs[""] = True
                        break
                    if val.startswith(root + "/"):
                        rel = paths.normalize(val[len(root) + 1:])
                        if rel == ".":
                            rel = ""
                        elif rel == ".." or rel.startswith("../"):
                            break
                        if dirs == None:
                            dirs = {}
                        dirs[rel] = True
                        break
    return dirs

def _is_virtual_include_header(hdr):
    short_path = hdr.short_path
    return (
        short_path.startswith(_VIRTUAL_INCLUDES_DIR + "/") or
        ("/" + _VIRTUAL_INCLUDES_DIR + "/") in short_path
    )

def _collect_dep_non_source_headers(deps, binfiles_dir, genfiles_dir):
    headers = []
    foreign_headers = []
    for d in deps:
        for hdr in d.direct_public_headers:
            if not hdr.is_source and not _is_virtual_include_header(hdr):
                headers.append(hdr)
                r = hdr.root.path
                if r != binfiles_dir and r != genfiles_dir:
                    foreign_headers.append(hdr)
        if d.direct_private_headers:
            for hdr in d.direct_private_headers:
                if not hdr.is_source and not _is_virtual_include_header(hdr):
                    headers.append(hdr)
                    r = hdr.root.path
                    if r != binfiles_dir and r != genfiles_dir:
                        foreign_headers.append(hdr)
        if d.direct_textual_headers:
            for hdr in d.direct_textual_headers:
                if not hdr.is_source and not _is_virtual_include_header(hdr):
                    headers.append(hdr)
                    r = hdr.root.path
                    if r != binfiles_dir and r != genfiles_dir:
                        foreign_headers.append(hdr)
    return headers, foreign_headers

def _collect_inc_list(direct_dirs, transitive_depsets):
    if not transitive_depsets:
        return direct_dirs
    if not direct_dirs and len(transitive_depsets) == 1:
        return transitive_depsets[0].to_list()
    return depset(
        direct = direct_dirs,
        transitive = transitive_depsets,
    ).to_list()

def _collect_dir_set(direct_dirs, transitive_depsets):
    if not direct_dirs and not transitive_depsets:
        return {}
    return {inc: True for inc in _collect_inc_list(direct_dirs, transitive_depsets)}

def _collect_public_include_sets(
        external,
        system_include_paths_requested,
        external_include_dirs,
        system_include_dirs,
        include_dirs,
        deps):
    if external:
        ext_transitive = (
            [d.external_includes for d in deps if d.external_includes] +
            [d.system_includes for d in deps if d.system_includes] +
            [d.includes for d in deps if d.includes]
        )
        return _collect_dir_set(external_include_dirs, ext_transitive), {}, {}

    ext_set = _collect_dir_set(
        external_include_dirs,
        [d.external_includes for d in deps if d.external_includes],
    )
    if system_include_paths_requested:
        sys_transitive = (
            [d.system_includes for d in deps if d.system_includes] +
            [d.includes for d in deps if d.includes]
        )
        return ext_set, _collect_dir_set(system_include_dirs + include_dirs, sys_transitive), {}

    sys_set = _collect_dir_set(
        system_include_dirs,
        [d.system_includes for d in deps if d.system_includes],
    )
    inc_set = _collect_dir_set(
        include_dirs,
        [d.includes for d in deps if d.includes],
    )
    return ext_set, sys_set, inc_set

def _build_header_queries(headers, sibling_repo_layout):
    """Indexes unique ancestor directories of `headers` for fast include-dir matching.

    Instead of hashing every transitive include dir into a large Starlark dict on
    each target, we index only the unique ancestor directories of `headers`
    (deduplicated by `hdr.dirname`, keyed separately for tree artifacts) and scan
    flattened include-dir lists against this small dict.
    """
    wanted_dirs = {}
    tree_headers = []
    seen_keys = {}
    for hdr in headers:
        exec_prefix = _hdr_exec_prefix(hdr, sibling_repo_layout)
        if hdr.is_directory:
            dedup_key = ("D", hdr.path, exec_prefix)
        elif exec_prefix:
            dedup_key = (hdr.dirname, exec_prefix)
        else:
            dedup_key = hdr.dirname
        if dedup_key in seen_keys:
            continue
        seen_keys[dedup_key] = True

        root_path = hdr.root.path
        rel_path = _non_source_rel_path(hdr)
        if exec_prefix:
            wanted_dirs.setdefault(exec_prefix, []).append((root_path, ""))
        else:
            wanted_dirs.setdefault("", []).append((root_path, ""))
            wanted_dirs.setdefault(".", []).append((root_path, ""))
        if hdr.is_directory:
            tree_headers.append((root_path, rel_path, exec_prefix))

        cur = rel_path
        for _ in range(cur.count("/")):
            cur = cur[:cur.rfind("/")]
            key = get_relative_path(exec_prefix, cur) if exec_prefix else cur
            wanted_dirs.setdefault(key, []).append((root_path, cur))
    return wanted_dirs, tree_headers

def _find_missing_root_dirs(wanted_dirs, tree_headers, inc_list):
    """Returns a dict of root-prefixed include dirs matching `wanted_dirs`/`tree_headers` absent from `inc_list`."""
    if not inc_list:
        return None
    needed = None
    if tree_headers:
        tree_specs = []
        for root_path, rel_path, exec_prefix in tree_headers:
            if exec_prefix:
                tree_exec = get_relative_path(exec_prefix, rel_path)
                tree_specs.append((root_path, tree_exec, tree_exec + "/", exec_prefix))
            else:
                tree_specs.append((root_path, rel_path, rel_path + "/", ""))
        for inc in inc_list:
            if inc in wanted_dirs:
                if needed == None:
                    needed = {}
                for root_path, rel_dir in wanted_dirs[inc]:
                    needed[_join_root_path(root_path, rel_dir)] = True
            if inc:
                for root_path, tree_path, tree_slash, exec_prefix in tree_specs:
                    if inc == tree_path or inc.startswith(tree_slash):
                        if needed == None:
                            needed = {}
                        if exec_prefix:
                            needed[get_relative_path(root_path, paths.relativize(inc, exec_prefix))] = True
                        else:
                            needed[_join_root_path(root_path, inc)] = True
    else:
        for inc in inc_list:
            if inc in wanted_dirs:
                if needed == None:
                    needed = {}
                for root_path, rel_dir in wanted_dirs[inc]:
                    needed[_join_root_path(root_path, rel_dir)] = True
    if needed == None:
        return None
    for inc in inc_list:
        if inc in needed:
            needed.pop(inc)
            if not needed:
                return None
    return needed

def _propagate_public_categories(
        headers,
        sibling_repo_layout,
        external,
        system_include_paths_requested,
        deps,
        external_include_dirs,
        system_include_dirs,
        include_dirs,
        local_headers,
        local_inc_set):
    """Appends missing cross-root dirs to the matching include category lists."""
    if not headers:
        return
    wanted_dirs, tree_headers = _build_header_queries(headers, sibling_repo_layout)

    if external:
        ext_transitive = (
            [d.external_includes for d in deps if d.external_includes] +
            [d.system_includes for d in deps if d.system_includes] +
            [d.includes for d in deps if d.includes]
        )
        missing = _find_missing_root_dirs(
            wanted_dirs,
            tree_headers,
            _collect_inc_list(external_include_dirs, ext_transitive),
        )
        if missing:
            external_include_dirs.extend(missing.keys())
    else:
        ext_transitive = [d.external_includes for d in deps if d.external_includes]
        if external_include_dirs or ext_transitive:
            missing = _find_missing_root_dirs(
                wanted_dirs,
                tree_headers,
                _collect_inc_list(external_include_dirs, ext_transitive),
            )
            if missing:
                external_include_dirs.extend(missing.keys())

        if system_include_paths_requested:
            sys_transitive = (
                [d.system_includes for d in deps if d.system_includes] +
                [d.includes for d in deps if d.includes]
            )
            sys_direct = system_include_dirs + include_dirs if include_dirs else system_include_dirs
            if sys_direct or sys_transitive:
                missing = _find_missing_root_dirs(
                    wanted_dirs,
                    tree_headers,
                    _collect_inc_list(sys_direct, sys_transitive),
                )
                if missing:
                    system_include_dirs.extend(missing.keys())
        else:
            sys_transitive = [d.system_includes for d in deps if d.system_includes]
            if system_include_dirs or sys_transitive:
                missing = _find_missing_root_dirs(
                    wanted_dirs,
                    tree_headers,
                    _collect_inc_list(system_include_dirs, sys_transitive),
                )
                if missing:
                    system_include_dirs.extend(missing.keys())

            inc_transitive = [d.includes for d in deps if d.includes]
            if include_dirs or inc_transitive:
                missing = _find_missing_root_dirs(
                    wanted_dirs,
                    tree_headers,
                    _collect_inc_list(include_dirs, inc_transitive),
                )
                if missing:
                    include_dirs.extend(missing.keys())

    if local_inc_set and local_headers:
        if local_headers == headers:
            local_wanted, local_trees = wanted_dirs, tree_headers
        else:
            local_wanted, local_trees = _build_header_queries(local_headers, sibling_repo_layout)
        missing_local = _find_missing_root_dirs(local_wanted, local_trees, local_inc_set.keys())
        if missing_local:
            local_inc_set.update(missing_local)

def _propagate_copts_include_dirs(declared_headers, deps, binfiles_dir, genfiles_dir, copts_inc_set, local_inc_set):
    all_headers = depset(direct = declared_headers, transitive = [d.headers for d in deps]).to_list()
    copts_has_root = "" in copts_inc_set or "." in copts_inc_set
    seen_keys = {}
    for hdr in all_headers:
        if type(hdr) != "File" or hdr.is_source:
            continue
        root_path = hdr.root.path
        if root_path == binfiles_dir or root_path == genfiles_dir:
            continue
        dedup_key = ("D", hdr.path) if hdr.is_directory else hdr.dirname
        if dedup_key in seen_keys:
            continue
        seen_keys[dedup_key] = True
        rel_path = _non_source_rel_path(hdr)
        if copts_has_root:
            local_inc_set[root_path] = True
        if hdr.is_directory:
            rel_slash = rel_path + "/"
            for inc in copts_inc_set:
                if inc and (inc == rel_path or inc.startswith(rel_slash)):
                    local_inc_set[_join_root_path(root_path, inc)] = True
        cur = rel_path
        for _ in range(cur.count("/")):
            cur = cur[:cur.rfind("/")]
            if cur in copts_inc_set:
                local_inc_set[_join_root_path(root_path, cur)] = True

def _in_any_set(key, ext_set, sys_set, inc_set):
    return key in ext_set or key in sys_set or key in inc_set

def _has_multiple_roots(header_lists, compiled_gen_srcs):
    first_root = None
    for headers in header_lists:
        for hdr in headers:
            if not hdr.is_directory:
                r = hdr.root.path
                if first_root == None:
                    first_root = r
                elif r != first_root:
                    return True
    for f in compiled_gen_srcs:
        r = f.root.path
        if first_root == None:
            first_root = r
        elif r != first_root:
            return True
    return False

def _multi_root_sibling_quote_dirs(
        label,
        sibling_repo_layout,
        compiled_gen_srcs,
        header_lists,
        external,
        system_include_paths_requested,
        external_include_dirs,
        system_include_dirs,
        include_dirs,
        deps):
    """Returns `<root>/<dir>` quote dirs when multiple output roots emit files into the same directory."""
    if not _has_multiple_roots(header_lists, compiled_gen_srcs):
        return []
    compiled_gen_src_dirs = {
        (f.owner.workspace_name if f.owner else "", _non_source_rel_dir(f)): True
        for f in compiled_gen_srcs
    }
    own_package_key = (
        label.workspace_name,
        package_source_root(label.workspace_name, label.package, sibling_repo_layout),
    )
    roots_by_dir = {}
    for files in header_lists + (compiled_gen_srcs,):
        for hdr in files:
            if hdr.is_directory:
                continue
            key = (
                hdr.owner.workspace_name if hdr.owner else "",
                _non_source_rel_dir(hdr),
            )
            if key != own_package_key and key not in compiled_gen_src_dirs:
                continue
            roots_by_dir.setdefault(key, {})[hdr.root.path] = True

    ext_set = None
    sys_set = None
    inc_set = None
    quote_dirs = []
    for (hdr_repo_name, rel_dir), roots in roots_by_dir.items():
        if len(roots) > 1:
            if ext_set == None:
                ext_set, sys_set, inc_set = _collect_public_include_sets(
                    external,
                    system_include_paths_requested,
                    external_include_dirs,
                    system_include_dirs,
                    include_dirs,
                    deps,
                )
            exec_prefix = repository_exec_path(hdr_repo_name, True) if sibling_repo_layout and hdr_repo_name else ""
            exec_rel_dir = get_relative_path(exec_prefix, rel_dir) if exec_prefix else (rel_dir or ".")
            if (
                not _in_any_set(exec_rel_dir, ext_set, sys_set, inc_set) and
                (exec_prefix or rel_dir or not _in_any_set("", ext_set, sys_set, inc_set))
            ):
                for root in roots:
                    hdr_dir = _join_root_path(root, rel_dir)
                    if not _in_any_set(hdr_dir, ext_set, sys_set, inc_set):
                        quote_dirs.append(hdr_dir)
    return quote_dirs

def _add_cross_root_include_dirs(
        label,
        binfiles_dir,
        genfiles_dir,
        repo_path,
        bin_include_dir,
        gen_include_dir,
        sibling_repo_layout,
        external,
        system_include_paths_requested,
        declared_headers,
        pre_virtual_own_header_lists,
        virtual_include_symlink_prefix,
        compiled_gen_srcs,
        user_compile_flags,
        cxx_flags,
        conly_flags,
        deps,
        implementation_deps,
        quote_include_dirs,
        external_include_dirs,
        system_include_dirs,
        include_dirs,
        local_includes):
    """Propagates include search paths across output roots when dependencies are trimmed."""
    quote_inc_set = None
    external_inc_set = None
    own_non_source_headers = []
    foreign_own_headers = []
    has_foreign_own = False
    for hdr in declared_headers:
        if type(hdr) == "File" and not hdr.is_source:
            r = hdr.root.path
            is_foreign = r != binfiles_dir and r != genfiles_dir
            if is_foreign:
                has_foreign_own = True
                hdr_root = _include_dir(r, repo_path, sibling_repo_layout)
                if external:
                    if external_inc_set == None:
                        external_inc_set = {d: True for d in external_include_dirs}
                    if hdr_root not in external_inc_set:
                        external_inc_set[hdr_root] = True
                        external_include_dirs.append(hdr_root)
                else:
                    if quote_inc_set == None:
                        quote_inc_set = {d: True for d in quote_include_dirs}
                    quote_inc_set[hdr_root] = True

            # Skip only virtual-include symlinks generated by _compute_public_headers
            # for this target; custom rules can legitimately stage foreign-root
            # headers under _virtual_includes/.
            if not (virtual_include_symlink_prefix and not is_foreign and hdr.path.startswith(virtual_include_symlink_prefix)):
                own_non_source_headers.append(hdr)
                if is_foreign:
                    foreign_own_headers.append(hdr)

    dep_non_source_headers, foreign_dep_headers = _collect_dep_non_source_headers(deps, binfiles_dir, genfiles_dir)
    copts_inc_set = _gendir_include_dirs_from_flags(
        user_compile_flags,
        cxx_flags,
        conly_flags,
        binfiles_dir,
        genfiles_dir,
    ) if (user_compile_flags or cxx_flags or conly_flags) else None

    own_pre_virtual = []
    for hdr_list in pre_virtual_own_header_lists:
        for hdr in hdr_list:
            if type(hdr) == "File" and not hdr.is_source:
                own_pre_virtual.append(hdr)

    # Pure-source fast path: when neither this target nor its direct deps have
    # any non-source headers, compiled generated srcs, or bin/genfiles-root
    # include flags in compile flags, skip quote_includes checks and list/dict
    # copies.
    if (
        not has_foreign_own and
        not own_non_source_headers and
        not dep_non_source_headers and
        not own_pre_virtual and
        not compiled_gen_srcs and
        not copts_inc_set
    ):
        main_result = struct(
            quote_include_dirs = quote_include_dirs,
            external_include_dirs = external_include_dirs,
            system_include_dirs = system_include_dirs,
            include_dirs = include_dirs,
            local_includes = local_includes,
        )
        if not implementation_deps:
            return main_result, None
        impl_dep_non_source_headers, foreign_impl_headers = _collect_dep_non_source_headers(
            implementation_deps,
            binfiles_dir,
            genfiles_dir,
        )
        if not impl_dep_non_source_headers:
            return main_result, main_result
    else:
        impl_dep_non_source_headers = None
        foreign_impl_headers = None

    has_foreign_main_dep = _has_foreign_dep_root(deps, repo_path, bin_include_dir, gen_include_dir)
    main_non_source_headers = own_non_source_headers + dep_non_source_headers
    foreign_main_headers = foreign_own_headers + foreign_dep_headers
    main_headers_to_propagate = main_non_source_headers if has_foreign_main_dep else foreign_main_headers
    local_inc_set = {inc: True for inc in local_includes} if local_includes else {}

    if main_headers_to_propagate:
        _propagate_public_categories(
            main_headers_to_propagate,
            sibling_repo_layout,
            external,
            system_include_paths_requested,
            deps,
            external_include_dirs,
            system_include_dirs,
            include_dirs,
            main_headers_to_propagate,
            local_inc_set,
        )
        if external:
            external_inc_set = None

    if copts_inc_set and not implementation_deps and (has_foreign_own or has_foreign_main_dep):
        _propagate_copts_include_dirs(
            declared_headers,
            deps,
            binfiles_dir,
            genfiles_dir,
            copts_inc_set,
            local_inc_set,
        )

    for hdr_dir in _multi_root_sibling_quote_dirs(
        label,
        sibling_repo_layout,
        compiled_gen_srcs,
        (own_pre_virtual, dep_non_source_headers),
        external,
        system_include_paths_requested,
        external_include_dirs,
        system_include_dirs,
        include_dirs,
        deps,
    ):
        if external:
            if external_inc_set == None:
                external_inc_set = {d: True for d in external_include_dirs}
            if hdr_dir not in external_inc_set:
                external_inc_set[hdr_dir] = True
                external_include_dirs.append(hdr_dir)
        else:
            if quote_inc_set == None:
                quote_inc_set = {d: True for d in quote_include_dirs}
            quote_inc_set[hdr_dir] = True

    main_result = struct(
        quote_include_dirs = quote_inc_set.keys() if quote_inc_set != None else quote_include_dirs,
        external_include_dirs = external_include_dirs,
        system_include_dirs = system_include_dirs,
        include_dirs = include_dirs,
        local_includes = local_inc_set.keys() if local_inc_set else local_includes,
    )
    if not implementation_deps:
        return main_result, None

    if impl_dep_non_source_headers == None:
        impl_dep_non_source_headers, foreign_impl_headers = _collect_dep_non_source_headers(
            implementation_deps,
            binfiles_dir,
            genfiles_dir,
        )
    has_foreign_impl_dep = _has_foreign_dep_root(
        implementation_deps,
        repo_path,
        bin_include_dir,
        gen_include_dir,
    )
    main_headers_for_impl = main_non_source_headers if has_foreign_impl_dep else foreign_main_headers
    impl_headers_for_impl = (
        impl_dep_non_source_headers if (has_foreign_main_dep or has_foreign_impl_dep) else foreign_impl_headers
    )
    impl_needs_copts = bool(copts_inc_set) and (has_foreign_own or has_foreign_main_dep or has_foreign_impl_dep)
    if not main_headers_for_impl and not impl_headers_for_impl and not impl_needs_copts and not impl_dep_non_source_headers:
        return main_result, main_result

    impl_quote_inc_set = dict(quote_inc_set) if quote_inc_set != None else None
    impl_external_include_dirs = list(external_include_dirs)
    impl_external_inc_set = dict(external_inc_set) if external_inc_set != None else None
    impl_system_include_dirs = list(system_include_dirs)
    impl_include_dirs = list(include_dirs)
    impl_local_inc_set = dict(local_inc_set)
    all_deps = deps + implementation_deps

    if main_headers_for_impl or impl_headers_for_impl:
        _propagate_public_categories(
            main_headers_for_impl + impl_headers_for_impl,
            sibling_repo_layout,
            external,
            system_include_paths_requested,
            all_deps,
            impl_external_include_dirs,
            impl_system_include_dirs,
            impl_include_dirs,
            impl_headers_for_impl,
            impl_local_inc_set,
        )
        if external:
            impl_external_inc_set = None

    if impl_needs_copts:
        _propagate_copts_include_dirs(
            declared_headers,
            all_deps,
            binfiles_dir,
            genfiles_dir,
            copts_inc_set,
            impl_local_inc_set,
        )

    if impl_dep_non_source_headers:
        for hdr_dir in _multi_root_sibling_quote_dirs(
            label,
            sibling_repo_layout,
            compiled_gen_srcs,
            (own_pre_virtual, dep_non_source_headers, impl_dep_non_source_headers),
            external,
            system_include_paths_requested,
            impl_external_include_dirs,
            impl_system_include_dirs,
            impl_include_dirs,
            all_deps,
        ):
            if external:
                if impl_external_inc_set == None:
                    impl_external_inc_set = {d: True for d in impl_external_include_dirs}
                if hdr_dir not in impl_external_inc_set:
                    impl_external_inc_set[hdr_dir] = True
                    impl_external_include_dirs.append(hdr_dir)
            else:
                if impl_quote_inc_set == None:
                    impl_quote_inc_set = {d: True for d in main_result.quote_include_dirs}
                impl_quote_inc_set[hdr_dir] = True

    impl_result = struct(
        quote_include_dirs = impl_quote_inc_set.keys() if impl_quote_inc_set != None else main_result.quote_include_dirs,
        external_include_dirs = impl_external_include_dirs,
        system_include_dirs = impl_system_include_dirs,
        include_dirs = impl_include_dirs,
        local_includes = impl_local_inc_set.keys() if impl_local_inc_set else local_includes,
    )
    return main_result, impl_result

def _init_cc_compilation_context(
        # DO NOT use ctx, this is a temporary placeholder
        # to avoid adding a new field to CcCompilationHelper.
        # Once compile is in Starlark we can directly pass in actions here.
        ctx,
        binfiles_dir,
        genfiles_dir,
        label,
        config,
        quote_include_dirs,
        framework_include_dirs,
        system_include_dirs,
        include_dirs,
        local_includes,
        feature_configuration,
        public_headers_artifacts,
        include_prefix,
        strip_include_prefix,
        non_module_map_headers,
        cc_toolchain_compilation_context,
        defines,
        local_defines,
        public_textual_headers,
        private_headers_artifacts,
        additional_inputs,
        separate_module_headers,
        generate_module_map,
        generate_pic_action,
        generate_no_pic_action,
        module_map,
        additional_exported_headers,
        deps,
        implementation_deps,
        additional_cpp_module_maps,
        compiled_gen_srcs = (),
        user_compile_flags = (),
        cxx_flags = (),
        conly_flags = ()):
    # Single usage of ctx.
    actions = ctx.actions

    # Setup the include path; local include directories come before those inherited from deps or
    # from the toolchain; in case of aliasing (same include file found on different entries),
    # prefer the local include rather than the inherited one.
    # Add in the roots for well-formed include names for source files and
    # generated files. It is important that the execRoot (EMPTY_FRAGMENT) comes
    # before the genfilesFragment to preferably pick up source files. Otherwise
    # we might pick up stale generated files.
    sibling_repo_layout = config.is_sibling_repository_layout()
    repo_name = label.repo_name
    repo_path = repository_exec_path(repo_name, sibling_repo_layout)
    gen_include_dir = _include_dir(genfiles_dir, repo_path, sibling_repo_layout)
    bin_include_dir = _include_dir(binfiles_dir, repo_path, sibling_repo_layout)
    quote_include_dirs_for_context = [repo_path, gen_include_dir, bin_include_dir] + quote_include_dirs
    external = repo_name != "" and feature_configuration.is_enabled(feature_names.EXTERNAL_INCLUDE_PATHS)
    shorten_virtual_includes = feature_configuration.is_enabled(feature_names.SHORTEN_VIRTUAL_INCLUDES)
    skip_virtual_includes = feature_configuration.is_enabled(feature_names.SKIP_VIRTUAL_INCLUDES)
    external_include_dirs = []
    declared_include_srcs = []

    if not external and feature_configuration.is_requested(feature_names.SYSTEM_INCLUDE_PATHS):
        system_include_dirs_for_context = system_include_dirs + include_dirs
        include_dirs_for_context = []
    elif not external:
        system_include_dirs_for_context = list(system_include_dirs)
        include_dirs_for_context = list(include_dirs)
    else:
        # Do not add include dirs directly to the regular compilation context; all public search
        # paths for external repositories are reclassified as external includes.
        quote_include_dirs_for_context = []
        system_include_dirs_for_context = []
        include_dirs_for_context = []

        external_include_dirs.append(repo_path)
        external_include_dirs.append(gen_include_dir)
        external_include_dirs.append(bin_include_dir)
        external_include_dirs.extend(quote_include_dirs)
        external_include_dirs.extend(system_include_dirs)
        external_include_dirs.extend(include_dirs)

    public_headers = _compute_public_headers(
        actions,
        config,
        public_headers_artifacts,
        include_prefix,
        strip_include_prefix,
        label,
        binfiles_dir,
        non_module_map_headers,
        sibling_repo_layout,
        shorten_virtual_includes,
        skip_virtual_includes,
    )
    if public_headers.virtual_include_path:
        if external:
            external_include_dirs.append(public_headers.virtual_include_path)
        elif feature_configuration.is_requested(feature_names.SYSTEM_INCLUDE_PATHS):
            system_include_dirs_for_context.append(public_headers.virtual_include_path)
        else:
            include_dirs_for_context.append(public_headers.virtual_include_path)

    textual_headers = _compute_public_headers(
        actions,
        config,
        public_textual_headers,
        include_prefix,
        strip_include_prefix if STRIP_INCLUDE_PREFIX_APPLIES_TO_TEXTUAL_HEADERS else None,
        label,
        binfiles_dir,
        non_module_map_headers,
        sibling_repo_layout,
        shorten_virtual_includes,
        skip_virtual_includes,
        must_use_strip_prefix = False,
    )
    if textual_headers.virtual_include_path:
        if external:
            external_include_dirs.append(textual_headers.virtual_include_path)
        elif feature_configuration.is_requested(feature_names.SYSTEM_INCLUDE_PATHS):
            system_include_dirs_for_context.append(textual_headers.virtual_include_path)
        else:
            include_dirs_for_context.append(textual_headers.virtual_include_path)

    if config.coverage_enabled:
        # Populate the map only when code coverage collection is enabled, to report the actual
        # source file name in the coverage output file.
        virtual_to_original_headers = public_headers.virtual_to_original_headers + textual_headers.virtual_to_original_headers
    else:
        virtual_to_original_headers = []

    declared_include_srcs.extend(public_headers.headers)
    declared_include_srcs.extend(textual_headers.headers)
    declared_include_srcs.extend(private_headers_artifacts)
    declared_include_srcs.extend(additional_inputs)

    main_cross_root, impl_cross_root = _add_cross_root_include_dirs(
        label = label,
        binfiles_dir = binfiles_dir,
        genfiles_dir = genfiles_dir,
        repo_path = repo_path,
        bin_include_dir = bin_include_dir,
        gen_include_dir = gen_include_dir,
        sibling_repo_layout = sibling_repo_layout,
        external = external,
        system_include_paths_requested = feature_configuration.is_requested(feature_names.SYSTEM_INCLUDE_PATHS),
        declared_headers = declared_include_srcs + separate_module_headers if separate_module_headers else declared_include_srcs,
        pre_virtual_own_header_lists = (public_headers_artifacts, private_headers_artifacts, public_textual_headers),
        virtual_include_symlink_prefix = (
            public_headers.virtual_include_symlink_prefix or
            textual_headers.virtual_include_symlink_prefix
        ),
        compiled_gen_srcs = compiled_gen_srcs,
        user_compile_flags = user_compile_flags,
        cxx_flags = cxx_flags,
        conly_flags = conly_flags,
        deps = deps,
        implementation_deps = implementation_deps,
        quote_include_dirs = quote_include_dirs_for_context,
        external_include_dirs = external_include_dirs,
        system_include_dirs = system_include_dirs_for_context,
        include_dirs = include_dirs_for_context,
        local_includes = local_includes,
    )

    generates_pic_header_module = _generates_header_module(feature_configuration, public_headers_artifacts, private_headers_artifacts, generate_pic_action)
    generates_no_pic_header_module = _generates_header_module(feature_configuration, public_headers_artifacts, private_headers_artifacts, generate_no_pic_action)
    if separate_module_headers:
        if not (feature_configuration.is_enabled(feature_names.MODULE_MAPS) and
                generate_module_map and
                (generates_pic_header_module or generates_no_pic_header_module)):
            fail("Should use separate headers only when building modules: " + label.name)

    separate_public_headers = _compute_public_headers(
        actions,
        config,
        separate_module_headers,
        include_prefix,
        strip_include_prefix,
        label,
        binfiles_dir,
        non_module_map_headers,
        sibling_repo_layout,
        shorten_virtual_includes,
        skip_virtual_includes,
    )

    separate_module = None
    separate_pic_module = None
    pic_header_module = None
    header_module = None
    if feature_configuration.is_enabled(feature_names.MODULE_MAPS):
        if not module_map:
            file = actions.declare_file(label.name + ".cppmap")

            # If compile() is called with a name that differs from the
            # declaring target's name (e.g. by an aspect), the module name
            # cannot be derived from the file's owner and has to be stored
            # explicitly.
            name = None if file.owner == label else module_map_name_for_label(label)
            module_map = create_module_map(file = file, name = name)

        # There are different modes for module compilation:
        # 1. We create the module map and compile the module so that libraries depending on us can
        #    use the resulting module artifacts in their compilation (compiled is true).
        # 2. We create the module map so that libraries depending on us will include the headers
        #    textually (compiled is false).
        if generate_module_map:
            compiled = feature_configuration.is_enabled(feature_names.HEADER_MODULES) or \
                       feature_configuration.is_enabled(feature_names.COMPILE_ALL_MODULES)

            if feature_configuration.is_enabled(feature_names.ONLY_DOTH_HEADERS_IN_MODULE_MAPS):
                public_headers_for_module_map_action = [header for header in public_headers.module_map_headers if (header.is_directory or header.extension == "h")]
                textual_headers_for_module_map_action = [header for header in textual_headers.module_map_headers if (header.is_directory or header.extension == "h")]
            else:
                public_headers_for_module_map_action = public_headers.module_map_headers
                textual_headers_for_module_map_action = textual_headers.module_map_headers

            private_headers_for_module_map_action = private_headers_artifacts
            if feature_configuration.is_enabled(feature_names.EXCLUDE_PRIVATE_HEADERS_IN_MODULE_MAPS):
                private_headers_for_module_map_action = []
            dependency_module_maps = _collect_module_maps(deps + implementation_deps, cc_toolchain_compilation_context, additional_cpp_module_maps)
            _create_module_map_action(
                actions = actions,
                module_map = module_map,
                public_headers = public_headers_for_module_map_action,
                textual_headers = textual_headers_for_module_map_action,
                public_textual_headers = public_textual_headers,
                separate_module_headers = separate_public_headers.module_map_headers,
                dependency_module_maps = dependency_module_maps,
                private_headers = private_headers_for_module_map_action,
                additional_exported_headers = additional_exported_headers,
                compiled_module = compiled,
                module_map_home_is_cwd = feature_configuration.is_enabled(feature_names.MODULE_MAP_HOME_CWD),
                generate_submodules = feature_configuration.is_enabled(feature_names.GENERATE_SUBMODULES),
                extern_dependencies = not feature_configuration.is_enabled(feature_names.MODULE_MAP_WITHOUT_EXTERN_MODULE),
                # A module map names files by the paths that the compiles reading it see.
                execution_requirements = get_path_mapping_requirements(feature_configuration),
            )

        if generates_pic_header_module:
            pic_header_module = _header_module_artifact(
                actions,
                label,
                sibling_repo_layout,
                "",
                ".pic.pcm",
            )
        if generates_no_pic_header_module:
            header_module = _header_module_artifact(
                actions,
                label,
                sibling_repo_layout,
                "",
                ".pcm",
            )
        if separate_module_headers:
            declared_include_srcs.extend(separate_public_headers.headers)
            if generates_no_pic_header_module:
                separate_module = _header_module_artifact(
                    actions,
                    label,
                    sibling_repo_layout,
                    ".sep",
                    ".pcm",
                )
            if generates_pic_header_module:
                separate_pic_module = _header_module_artifact(
                    actions,
                    label,
                    sibling_repo_layout,
                    ".sep",
                    ".pic.pcm",
                )

    else:
        # Do not set module map related attributes.
        module_map = None

    dependent_cc_compilation_contexts = []
    if cc_toolchain_compilation_context != None:
        dependent_cc_compilation_contexts.append(cc_toolchain_compilation_context)
    dependent_cc_compilation_contexts.extend(deps)

    main_context = create_compilation_context(
        quote_includes = depset(main_cross_root.quote_include_dirs),
        framework_includes = depset(framework_include_dirs),
        external_includes = depset(main_cross_root.external_include_dirs),
        system_includes = depset(main_cross_root.system_include_dirs),
        includes = depset(main_cross_root.include_dirs),
        local_includes = depset(main_cross_root.local_includes),
        virtual_to_original_headers = depset(virtual_to_original_headers),
        dependent_cc_compilation_contexts = dependent_cc_compilation_contexts,
        non_code_inputs = additional_inputs,
        defines = depset(defines),
        local_defines = depset(local_defines),
        headers = depset(declared_include_srcs),
        direct_public_headers = public_headers.headers,
        direct_private_headers = private_headers_artifacts,
        direct_textual_headers = textual_headers.headers,
        module_map = module_map,
        pic_header_module = pic_header_module,
        header_module = header_module,
        separate_module_headers = separate_public_headers.headers,
        separate_module = separate_module,
        separate_pic_module = separate_pic_module,
        add_public_headers_to_modular_headers = False,
        exported_dependent_cc_compilation_contexts = [],
    )
    implementation_deps_context = None
    if implementation_deps:
        implementation_deps_context = create_compilation_context(
            quote_includes = depset(impl_cross_root.quote_include_dirs),
            framework_includes = depset(framework_include_dirs),
            external_includes = depset(impl_cross_root.external_include_dirs),
            system_includes = depset(impl_cross_root.system_include_dirs),
            includes = depset(impl_cross_root.include_dirs),
            local_includes = depset(impl_cross_root.local_includes),
            virtual_to_original_headers = depset(virtual_to_original_headers),
            dependent_cc_compilation_contexts = dependent_cc_compilation_contexts + implementation_deps,
            non_code_inputs = additional_inputs,
            defines = depset(defines),
            local_defines = depset(local_defines),
            headers = depset(declared_include_srcs),
            direct_public_headers = public_headers.headers,
            direct_private_headers = private_headers_artifacts,
            direct_textual_headers = textual_headers.headers,
            module_map = module_map,
            pic_header_module = pic_header_module,
            header_module = header_module,
            separate_module_headers = separate_public_headers.headers,
            separate_module = separate_module,
            separate_pic_module = separate_pic_module,
            add_public_headers_to_modular_headers = False,
            exported_dependent_cc_compilation_contexts = [],
        )

    return main_context, implementation_deps_context

# buildifier: disable=function-docstring
def dotd_files_enabled(language, cpp_configuration, feature_configuration):
    # TODO: b/396122076 - migrate callers of cc_common.compile() to request the
    #  right fragment(s) and drop this API from cpp_semantics
    if language == None or language == "cpp":
        enabled_in_config = cpp_configuration.should_generate_dotd_files()
    else:  # objc
        enabled_in_config = cpp_configuration.objc_should_generate_dotd_files()
    return (
        enabled_in_config and
        not feature_configuration.is_enabled(feature_names.PARSE_SHOWINCLUDES) and
        not feature_configuration.is_enabled(feature_names.NO_DOTD_FILE)
    )

# buildifier: disable=function-docstring
def serialized_diagnostics_file_enabled(feature_configuration):
    return feature_configuration.is_enabled(feature_names.SERIALIZED_DIAGNOSTICS_FILE)

def get_path_mapping_requirements(feature_configuration):
    """Returns the execution requirements that cpp_compile_path_mapping adds to non-compile actions.

    create_cc_toolchain_config_info adds them to the compiles under the same conditions.
    """
    if (feature_configuration.is_enabled(feature_names.CPP_COMPILE_PATH_MAPPING) and
        bazel_features.rules.write_action_has_execution_requirements):
        return {"supports-path-mapping": ""}
    return {}

cc_compilation_helper = struct(
    init_cc_compilation_context = _init_cc_compilation_context,
)

# buildifier: disable=function-docstring
def use_dotd_file(feature_configuration, source_file):
    extension = "." + source_file.extension if source_file.extension else ""
    header_discover_required = extension not in (extensions.ASSEMBLER + extensions.CPP_MODULE)
    use_header_modules = (
        feature_configuration.is_enabled(feature_names.USE_HEADER_MODULES) and
        extension in (extensions.CC_SOURCE + extensions.CC_HEADER + extensions.CPP_MODULE_MAP)
    )
    return header_discover_required and not use_header_modules
