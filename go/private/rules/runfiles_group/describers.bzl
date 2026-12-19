"""Describe the runfiles of go_binary, go_test, go_library and go_source."""

load("@rules_runfiles_group//runfiles_group:describe.bzl", "describe")
load("//go/private:providers.bzl", "GoArchive", "GoInfo")
load("//go/private/actions:binary.bzl", "cgo_dynamic_deps")

def _has_content(runfiles):
    return runfiles and (runfiles.files or runfiles.symlinks or runfiles.root_symlinks or runfiles.empty_filenames)

def _go_fallback(_ctx, dep):
    # Custom Go producers without a describer contribute runtime files only.
    if GoArchive in dep:
        content = dep[GoArchive].runfiles
    else:
        # A source-only wrapper can be embedded without ever building its
        # own archive. The embedding rule compiles its inherited cdeps.
        source = dep[GoInfo]
        content = source.runfiles
        if source.cgo and not source.mode.pure:
            content = content.merge_all([d[DefaultInfo].data_runfiles for d in source.cdeps])
    return describe.entry(name = dep.label, content = content) if _has_content(content) else None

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

def _matches_runfiles(info, include_outputs = False):
    data = info.data_runfiles
    default = info.default_runfiles

    # A go_library describes its transitive Go runtime, but in data it
    # contributes only its export file. Never forward an empty default view.
    if not _has_content(default):
        return False
    if data == default:
        return True
    if not data or not (
        _same_links(data.symlinks, default.symlinks) and
        _same_links(data.root_symlinks, default.root_symlinks) and
        _same_files(data.empty_filenames, default.empty_filenames)
    ):
        return False

    # Legacy producers may include an output in default_runfiles and
    # rely on the consumer to supply it through DefaultInfo.files in data.
    # Comparing the two unions is safe only on edges that import outputs.
    if include_outputs and info.files:
        return _same_files(
            depset(transitive = [data.files, info.files]),
            depset(transitive = [default.files, info.files]),
        )
    return _same_files(data.files, default.files)

def _described_cdep(ctx, dep):
    if _matches_runfiles(dep[DefaultInfo]):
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
    if outputs == [info.files_to_run.executable]:
        # Bazel includes the executable in the default runfiles.
        return None
    missing = {f: True for f in outputs}
    for f in info.default_runfiles.files.to_list():
        missing.pop(f, None)
        if not missing:
            return None
    return depset(missing.keys())

def _opaque_data(ctx, dep):
    info = dep[DefaultInfo]
    if info.files and _matches_runfiles(info, include_outputs = True):
        # _additional_outputs contributes the rest under the same label.
        return describe.entry(name = dep.label, content = info.default_runfiles)
    return _exact_data(ctx, dep)

def _described_data(ctx, dep):
    if _matches_runfiles(dep[DefaultInfo], include_outputs = True):
        return "forward"
    return _exact_data(ctx, dep)

def _additional_outputs(data):
    entries = []
    for dep in data:
        info = dep[DefaultInfo]
        if not _has_content(info.default_runfiles):
            continue
        extra = _extra_outputs(info)
        if extra and _matches_runfiles(info, include_outputs = True):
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
                entries.extend(_additional_outputs(attrs.data))
        elif attr == "cdeps":
            if cdeps:
                # cgo_configure takes only data_runfiles, never static archives.
                merges.append(describe.merge_from(attr, fallback = _data_runfiles, on_described = _described_cdep))
        else:
            merges.append(describe.merge_from(attr, fallback = _go_fallback))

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
