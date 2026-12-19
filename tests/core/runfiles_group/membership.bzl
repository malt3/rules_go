"""Check the exact contents delivered to the identity packager."""

load("@rules_runfiles_group//runfiles_group:describe.bzl", "describe")
load("@rules_runfiles_group//runfiles_group:packager.bzl", "packager")
load("//go:def.bzl", "GoInfo")

def _path(file):
    return file.path

def _impl(ctx):
    app = ctx.attr.binary
    groups = packager.plan(ctx, app).outputs
    actual = {g.name: sorted(packager.files(g).to_list(), key = _path) for g in groups}
    expected = {
        str(ctx.attr.nested.label): [ctx.attr.nested[DefaultInfo].files_to_run.executable],
        str(app.label): [app[DefaultInfo].files_to_run.executable],
        "rules_go#data": sorted([ctx.file.library, ctx.file.message], key = _path),
    }
    return [AnalysisTestResultInfo(
        success = actual == expected,
        message = "" if actual == expected else "expected %s, got %s" % (expected, actual),
    )]

membership_test = rule(
    implementation = _impl,
    attrs = {
        "binary": attr.label(aspects = [packager.aspect]),
        "library": attr.label(allow_single_file = True),
        "nested": attr.label(),
        "message": attr.label(allow_single_file = True),
    },
    analysis_test = True,
)

def _linked_data_impl(ctx):
    return [DefaultInfo(
        files = depset(ctx.files.outputs, order = "topological"),
        data_runfiles = ctx.runfiles(
            symlinks = {"linked-message": ctx.file.src},
            root_symlinks = {"root-message": ctx.file.src},
        ),
        default_runfiles = ctx.runfiles(files = [ctx.file.default_only]),
    )]

# Simulate a foreign producer whose normal runtime differs from what it
# contributes to a Go data edge.
def _describe_links(target, _ctx):
    return describe.node(add = [
        describe.entry(name = target.label, content = target[DefaultInfo].default_runfiles),
    ])

linked_data_describer = describe.make_describer_rule(describe = _describe_links)

linked_data = rule(
    implementation = _linked_data_impl,
    attrs = {
        "src": attr.label(allow_single_file = True),
        "default_only": attr.label(allow_single_file = True),
        "outputs": attr.label_list(allow_files = True),
        "_aspect_rule_hints": attr.label_list(default = [Label("//tests/core/runfiles_group:describe_links")]),
        "_runfiles_group_attrs": attr.string_list(default = []),
    },
)

def _forward_source_impl(ctx):
    return [ctx.attr.lib[GoInfo]]

forward_source = rule(
    implementation = _forward_source_impl,
    attrs = {"lib": attr.label(providers = [GoInfo])},
)
