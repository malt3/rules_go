"""Describe the runfiles of go_binary, go_test, go_library and go_source."""

load("@rules_runfiles_group//runfiles_group:describe.bzl", "describe")
load("//go/private:providers.bzl", "GoArchive", "GoInfo", "GoRuntimeGroupsInfo")
load("//go/private/actions:binary.bzl", "cgo_dynamic_deps")

def _has_content(runfiles):
    return runfiles and (runfiles.files or runfiles.symlinks or runfiles.root_symlinks or runfiles.empty_filenames)

def _embed_runfiles(dep):
    # embed recompiles the source, which a custom rule can extend without
    # changing the archive it forwards. It also inherits the source's cdeps.
    source = dep[GoInfo]
    if source.cgo and not source.mode.pure:
        return source.runfiles.merge_all([d[DefaultInfo].data_runfiles for d in source.cdeps])
    return source.runfiles

def _go_fallback(_ctx, dep):
    content = dep[GoArchive].runfiles
    return describe.entry(name = dep.label, content = content) if _has_content(content) else None

def _embed_fallback(_ctx, dep):
    content = _embed_runfiles(dep)
    return describe.entry(name = dep.label, content = content) if _has_content(content) else None

def _described_go(ctx, dep, *, embed = False):
    # Native libraries and sources describe their Go runtime. Other rules
    # can describe an empty default runtime while supplying Go runfiles.
    if GoRuntimeGroupsInfo in dep:
        return "forward"
    default = dep[DefaultInfo].default_runfiles
    content = _embed_runfiles(dep) if embed else dep[GoArchive].runfiles
    if _has_content(default) and _same_runfiles(ctx, content, default):
        return "forward"
    return describe.entry(name = dep.label, content = content) if _has_content(content) else None

def _described_embed(ctx, dep):
    return _described_go(ctx, dep, embed = True)

def _resolver_entries(source):
    # A resolver may inject deps after the source runfiles were collected.
    # Wait for the final archive selection before claiming their runtime.
    return [
        describe.entry(name = dep.data.label, content = dep.runfiles)
        for dep in source._resolver_deps.values()
        if _has_content(dep.runfiles)
    ] if hasattr(source, "_resolver_deps") else []

def _data_runfiles(_ctx, dep):
    content = dep[DefaultInfo].data_runfiles
    return describe.entry(name = dep.label, content = content) if _has_content(content) else None

def _link_targets(links):
    # Independent paths can arrive in any order and a diamond can repeat a
    # link. Preserve the order of conflicting claims on the same path.
    targets = {}
    for link in links.to_list():
        files = targets.setdefault(link.path, [])
        if not files or files[-1] != link.target_file:
            files.append(link.target_file)
    return targets

def _same_links(a, b):
    return a == b or _link_targets(a) == _link_targets(b)

def _same_files(a, b):
    return a == b or {f: True for f in a.to_list()} == {f: True for f in b.to_list()}

def _same_empty_files(ctx, data, default):
    # A Python initializer supplier can be dormant until a sibling adds a
    # module. Bazel exposes only the generated names, not the supplier.
    a, b = data.empty_filenames, default.empty_filenames
    if a or b:
        return _same_files(a, b)

    # Try a module in a fresh directory. The link is local to this comparison
    # and never enters the returned groups. Root links are applied afterwards.
    files = default.files.to_list()
    links = default.symlinks.to_list()
    src = files[0] if files else (links or default.root_symlinks.to_list())[0].target_file
    names = [f.short_path.split("/", 1)[0] for f in files]
    names.extend([link.path.split("/", 1)[0] for link in links])
    path = max(["_go"] + names) + "_probe/module.py"
    probe = ctx.runfiles(symlinks = {path: src})
    return bool(data.merge(probe).empty_filenames) == bool(default.merge(probe).empty_filenames)

def _same_runfiles(ctx, data, default, outputs = None):
    if data == default:
        return True
    if not data or not (
        _same_links(data.symlinks, default.symlinks) and
        _same_links(data.root_symlinks, default.root_symlinks)
    ):
        return False

    # An output can both supply a missing file and activate or suppress a
    # generated initializer. Compare the trees after installing the outputs.
    if outputs:
        extra = ctx.runfiles(transitive_files = depset(transitive = [outputs]))
        data = data.merge(extra)
        default = default.merge(extra)
    return _same_files(data.files, default.files) and _same_empty_files(ctx, data, default)

def _matches_data(ctx, info):
    # A go_library in data contributes only its export file.
    return _has_content(info.default_runfiles) and _same_runfiles(ctx, info.data_runfiles, info.default_runfiles, info.files)

def _described_cdep(ctx, dep):
    info = dep[DefaultInfo]
    if _has_content(info.default_runfiles) and _same_runfiles(ctx, info.data_runfiles, info.default_runfiles):
        return "forward"
    return _data_runfiles(ctx, dep)

def _exact_data(ctx, dep):
    # RRG's built-in synthesis uses default_runfiles. Go's _collect_runfiles
    # takes files and data_runfiles, including links and empty paths.
    info = dep[DefaultInfo]
    if not info.files:
        return _data_runfiles(ctx, dep)
    content = info.files
    if _has_content(info.data_runfiles):
        content = describe.union(ctx, [content, info.data_runfiles])
    return describe.entry(name = dep.label, content = content)

def _extra_outputs(info):
    # on_described can only forward or replace. Account for outputs outside
    # the forwarded groups on the consumer, without inspecting siblings.
    if not info.files:
        return None
    if not info.default_runfiles.files:
        return info.files
    outputs = info.files.to_list()

    # A singleton filegroup marks its output executable without necessarily
    # including it in default runfiles. Only skip the scan when Bazel also
    # created runfiles support for that executable.
    if outputs == [info.files_to_run.executable] and info.files_to_run.runfiles_manifest:
        return None
    missing = {f: True for f in outputs}
    for f in info.default_runfiles.files.to_list():
        missing.pop(f, None)
        if not missing:
            return None
    return depset(missing.keys())

def _opaque_data(ctx, dep):
    info = dep[DefaultInfo]
    if info.files and _matches_data(ctx, info):
        # _additional_outputs contributes the rest under the same label.
        return describe.entry(name = dep.label, content = info.default_runfiles)
    return _exact_data(ctx, dep)

def _described_data(ctx, dep):
    if _matches_data(ctx, dep[DefaultInfo]):
        return "forward"
    return _exact_data(ctx, dep)

def _additional_outputs(ctx, data):
    entries = []
    for dep in data:
        info = dep[DefaultInfo]
        if not _has_content(info.default_runfiles):
            continue
        extra = _extra_outputs(info)
        if extra and _matches_data(ctx, info):
            entries.append(describe.entry(name = dep.label, content = extra))
    return entries

def _describe(target, ctx):
    attrs = ctx.rule.attr
    cdeps = attrs.cdeps if getattr(attrs, "cgo", False) and not target[GoArchive].source.mode.pure else []
    merges = []
    entries = []
    for attr in attrs._runfiles_group_attrs:
        if attr == "data":
            if attrs.data:
                merges.append(describe.merge_from(attr, fallback = _opaque_data, on_described = _described_data))
                entries.extend(_additional_outputs(ctx, attrs.data))
        elif attr == "cdeps":
            if cdeps:
                # cgo_configure takes only data_runfiles, never static archives.
                merges.append(describe.merge_from(attr, fallback = _data_runfiles, on_described = _described_cdep))
        elif attr == "embed":
            merges.append(describe.merge_from(attr, fallback = _embed_fallback, on_described = _described_embed))

            # A source or library may be embedded again with different
            # import overrides. Only finalize its dependencies at compilation.
            if attrs.embed and GoInfo not in target:
                archive = target[GoArchive]
                if hasattr(attrs, "_testmain_additional_deps"):
                    # A go_test compiles its embedded code in the internal
                    # package, then links it from a generated test main.
                    for dep in archive.direct:
                        if dep.data.label == target.label:
                            entries.extend(_resolver_entries(dep.source))
                else:
                    entries.extend(_resolver_entries(archive.source))
        else:
            merges.append(describe.merge_from(attr, fallback = _go_fallback, on_described = _described_go))
            for dep in getattr(attrs, attr):
                if GoRuntimeGroupsInfo in dep:
                    entries.extend(_resolver_entries(dep[GoInfo]))

    executable = target[DefaultInfo].files_to_run.executable
    if executable:
        for lib in cgo_dynamic_deps(target[GoArchive]):
            entries.append(describe.entry(name = lib.owner, content = depset([lib])))
        entries.append(describe.entry(
            name = target.label,
            content = depset([executable]),
            kind = "third_party" if target.label.repo_name else "first_party",
            rank = describe.RANK_EXECUTABLE,
            merge_affinity = "rules_go",
        ))

    return describe.node(
        add = entries,
        merge_from = merges,
        executable_group = target.label if executable else None,
    )

go_describer = describe.make_describer_rule(describe = _describe)
