"""Exercise a runfiles supplier that becomes observable only after merging."""

load("@rules_cc//cc/common:cc_info.bzl", "CcInfo")

# Bazel exposes the native initializer supplier only through rules_python.
# buildifier: disable=bzl-visibility
load("@rules_python//python/private:py_internal.bzl", "py_internal")
load("@rules_runfiles_group//runfiles_group:describe.bzl", "describe")
load("@rules_runfiles_group//runfiles_group:packager.bzl", "packager")

def _impl(ctx):
    # Neither view contains a Python module. Only one will supply __init__.py
    # for the sibling module in the consuming binary.
    plain = ctx.runfiles(files = [ctx.file.src])
    supplier = py_internal.merge_runfiles_with_generated_inits_empty_files_supplier(
        ctx = ctx,
        runfiles = plain,
    )
    if ctx.file.module:
        # The module reaches Go as a default output. Comparing the two
        # unmerged trees would incorrectly discard the foreign group.
        return [DefaultInfo(
            files = depset([ctx.file.module], order = "topological"),
            default_runfiles = supplier.merge(ctx.runfiles(files = [ctx.file.module])),
            data_runfiles = supplier,
        )]
    return [CcInfo(), DefaultInfo(
        files = depset([ctx.file.src]),
        default_runfiles = plain if ctx.attr.in_data else supplier,
        data_runfiles = supplier if ctx.attr.in_data else plain,
    )]

def _describe(target, _ctx):
    return describe.node(add = [
        describe.entry(name = "fixture#default", content = target[DefaultInfo].default_runfiles),
    ])

initializer_describer = describe.make_describer_rule(describe = _describe)

_attrs = {
    "in_data": attr.bool(),
    "module": attr.label(allow_single_file = True),
    "src": attr.label(allow_single_file = True, mandatory = True),
}

initializer_data = rule(
    implementation = _impl,
    attrs = dict(
        _attrs,
        _aspect_rule_hints = attr.label_list(default = [Label("//tests/core/runfiles_group:describe_initializer")]),
        _runfiles_group_attrs = attr.string_list(default = []),
    ),
)

opaque_initializer_data = rule(implementation = _impl, attrs = _attrs)

def _projection_impl(ctx):
    if ctx.attr.root_parent:
        return [DefaultInfo(runfiles = ctx.runfiles(
            symlinks = {"alias/message": ctx.file.module},
            root_symlinks = {ctx.workspace_name + "/alias": ctx.file.directory},
        ))]

    links = {}
    for name in ["bare", "overlay"]:
        links[name + "/plugins"] = ctx.file.directory
        links[name + "/plugins/module.py"] = ctx.file.module
    return [DefaultInfo(runfiles = ctx.runfiles(
        symlinks = links,
        root_symlinks = {ctx.workspace_name + "/overlay/__init__.py": ctx.file.initializer},
    ))]

directory_projection = rule(
    implementation = _projection_impl,
    attrs = {
        "directory": attr.label(allow_single_file = True, mandatory = True),
        "initializer": attr.label(allow_single_file = True),
        "root_parent": attr.bool(),
        "module": attr.label(allow_single_file = True, mandatory = True),
    },
)

def _links(links):
    return sorted([(link.path, link.target_file.path) for link in links.to_list()])

def _test_impl(ctx):
    errors = []
    for binary in ctx.attr.binaries:
        groups = packager.plan(ctx, binary).outputs
        merged = ctx.runfiles().merge_all([packager.runfiles(ctx, group) for group in groups])
        actual = sorted(merged.empty_filenames.to_list())
        default = binary[DefaultInfo].default_runfiles
        expected = sorted(default.empty_filenames.to_list())
        for field in ["symlinks", "root_symlinks"]:
            if _links(getattr(merged, field)) != _links(getattr(default, field)):
                errors.append("%s: grouped %s differ from native runfiles" % (binary.label, field))
        if actual != expected:
            errors.append("%s: expected %s, got %s" % (binary.label, expected, actual))
    return [AnalysisTestResultInfo(success = not errors, message = "\n".join(errors))]

merged_initializers_test = rule(
    implementation = _test_impl,
    attrs = {"binaries": attr.label_list(aspects = [packager.aspect])},
    analysis_test = True,
)
