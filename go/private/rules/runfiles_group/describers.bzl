"""Describe the runfiles of go_binary, go_test, go_library and go_source."""

load("@rules_runfiles_group//runfiles_group:describe.bzl", "describe")
load("//go/private:providers.bzl", "GoArchive", "GoInfo")
load("//go/private/actions:binary.bzl", "cgo_dynamic_deps")

def _runtime_data(content):
    # A file can arrive directly, through a filegroup, and via cgo. Use one
    # group so Bazel can union these paths without flattening the runfiles.
    return describe.entry(
        name = "rules_go#data",
        content = content,
        rank = describe.RANK_SHARED_DEPS,
        merge_affinity = "rules_go",
    )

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
    return _runtime_data(content) if _has_content(content) else None

def _cdep(_ctx, dep):
    # cgo_configure collects data_runfiles only, never static archives.
    content = dep[DefaultInfo].data_runfiles
    return _runtime_data(content) if _has_content(content) else None

def _data(ctx, dep):
    # Match _collect_runfiles: files (including a go_library's export) plus
    # data_runfiles. A foreign describer may describe default_runfiles instead.
    info = dep[DefaultInfo]
    if _has_content(info.data_runfiles):
        return _runtime_data(describe.union(ctx, [info.files, info.data_runfiles]))
    return _runtime_data(info.files) if info.files else None

def _described_data(ctx, dep):
    # Nested Go executables describe exactly what they supply on a data edge.
    if GoArchive in dep and dep[DefaultInfo].files_to_run.executable:
        return "forward"
    return _data(ctx, dep)

def _merge_data(deps):
    # A filegroup may re-export a nested executable also listed directly.
    # In that case keep this data list together: forwarding the nested
    # group as well would package the executable twice. Inspect only direct
    # outputs, and only for lists containing a Go executable.
    nested = {
        dep[DefaultInfo].files_to_run.executable: True
        for dep in deps
        if GoArchive in dep and dep[DefaultInfo].files_to_run.executable
    }
    if nested:
        for dep in deps:
            if GoArchive not in dep:
                for f in dep[DefaultInfo].files.to_list():
                    if f in nested:
                        return describe.merge_from("data", fallback = _data, on_described = _data)
    return describe.merge_from("data", fallback = _data, on_described = _described_data)

def _describe(target, ctx):
    merges = []
    for attr in ctx.rule.attr._runfiles_group_attrs:
        if attr == "data":
            merges.append(_merge_data(ctx.rule.attr.data))
        elif attr == "cdeps":
            if ctx.rule.attr.cgo and not target[GoArchive].source.mode.pure:
                merges.append(describe.merge_from(attr, fallback = _cdep, on_described = _cdep))
        else:
            merges.append(describe.merge_from(attr, fallback = _go_fallback))

    entries = []
    executable = target[DefaultInfo].files_to_run.executable
    if executable:
        shared = cgo_dynamic_deps(target[GoArchive])
        if shared:
            entries.append(_runtime_data(depset(shared)))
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
