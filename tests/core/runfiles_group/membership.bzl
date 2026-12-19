"""Check the exact contents delivered to the identity packager."""

load("@rules_cc//cc/common:cc_info.bzl", "CcInfo")
load("@rules_runfiles_group//runfiles_group:describe.bzl", "describe")
load("@rules_runfiles_group//runfiles_group:packager.bzl", "packager")
load("//go:def.bzl", "GoArchive", "GoInfo", "go_context", "new_go_info")

def group_name(label):
    """Returns the canonical group name for a label in this fixture."""
    return str(Label(label))

def _path(file):
    return file.path

def _impl(ctx):
    groups = packager.plan(ctx, ctx.attr.binary).outputs
    actual = {g.name: sorted(packager.files(g).to_list(), key = _path) for g in groups}
    expected = {name: sorted(dep[DefaultInfo].files.to_list(), key = _path) for name, dep in ctx.attr.expected.items()}
    for group in groups:
        if group.name.startswith("fixture#") and (group.rank != describe.RANK_SHARED_DEPS or group.merge_affinity != "fixture"):
            return [AnalysisTestResultInfo(success = False, message = "lost group metadata: %s" % group)]
    return [AnalysisTestResultInfo(
        success = actual == expected,
        message = "" if actual == expected else "expected %s, got %s" % (expected, actual),
    )]

membership_test = rule(
    implementation = _impl,
    attrs = {
        "binary": attr.label(aspects = [packager.aspect]),
        "expected": attr.string_keyed_label_dict(allow_files = True),
    },
    analysis_test = True,
)

def _grouped_runfiles(ctx, files, omit = None):
    return ctx.runfiles(
        files = [f for f in files if f != omit],
        symlinks = {"links/" + f.basename: f for f in files},
        root_symlinks = {"root-links/" + f.basename: f for f in files},
    )

# The same files and links arrive in different orders, with the first file
# also supplied by another path. Only the extra output needs a new group.
def _grouped_data_impl(ctx):
    omit = ctx.file.first if ctx.attr.first_from_outputs else None
    return [CcInfo(), DefaultInfo(
        files = depset([ctx.file.first, ctx.file.extra]),
        default_runfiles = _grouped_runfiles(ctx, [ctx.file.first, ctx.file.second]),
        data_runfiles = _grouped_runfiles(ctx, [ctx.file.second, ctx.file.first], omit).merge(
            _grouped_runfiles(ctx, [ctx.file.first], omit),
        ),
    )]

def _describe_grouped_data(_target, ctx):
    return describe.node(add = [
        describe.entry(
            name = "fixture#" + name,
            content = _grouped_runfiles(ctx, [getattr(ctx.rule.file, name)]),
            rank = describe.RANK_SHARED_DEPS,
            merge_affinity = "fixture",
        )
        for name in ["first", "second"]
    ])

grouped_data_describer = describe.make_describer_rule(describe = _describe_grouped_data)

grouped_data = rule(
    implementation = _grouped_data_impl,
    attrs = {
        "first": attr.label(allow_single_file = True),
        "first_from_outputs": attr.bool(),
        "second": attr.label(allow_single_file = True),
        "extra": attr.label(allow_single_file = True),
        "_aspect_rule_hints": attr.label_list(default = [Label("//tests/core/runfiles_group:describe_foreign")]),
        "_runfiles_group_attrs": attr.string_list(default = []),
    },
)

def _linked_data_impl(ctx):
    workspace_path = ctx.file.src.short_path if ctx.attr.canonical else "linked-message"
    root_path = ctx.workspace_name + "/" + workspace_path if ctx.attr.canonical else "root-message"
    return [DefaultInfo(
        files = depset(ctx.files.outputs, order = "topological"),
        data_runfiles = ctx.runfiles(
            symlinks = {workspace_path: ctx.file.src},
            root_symlinks = {root_path: ctx.file.src},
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

_LINK_ATTRS = {
    "src": attr.label(allow_single_file = True),
    "canonical": attr.bool(),
    "default_only": attr.label(allow_single_file = True),
    "outputs": attr.label_list(allow_files = True),
}

opaque_linked_data = rule(
    implementation = _linked_data_impl,
    attrs = _LINK_ATTRS,
)

linked_data = rule(
    implementation = _linked_data_impl,
    attrs = dict(
        _LINK_ATTRS,
        _aspect_rule_hints = attr.label_list(default = [Label("//tests/core/runfiles_group:describe_links")]),
        _runfiles_group_attrs = attr.string_list(default = []),
    ),
)

def _forward_source_impl(ctx):
    return [ctx.attr.lib[GoInfo]]

forward_source = rule(
    implementation = _forward_source_impl,
    attrs = {"lib": attr.label(providers = [GoInfo])},
)

def _wrapped_library_impl(ctx):
    lib = ctx.attr.lib
    return [
        (ctx.attr.source or lib)[GoInfo],
        lib[GoArchive],
        DefaultInfo(
            files = depset(ctx.files.payload),
            runfiles = ctx.runfiles(files = ctx.files.payload),
        ),
    ]

# The describer correctly names the wrapper's ordinary runfiles. The
# forwarded Go providers expose a different runtime to deps and embed.
_WRAPPER_ATTRS = {
    "lib": attr.label(providers = [GoInfo, GoArchive]),
    "payload": attr.label(allow_single_file = True),
    "source": attr.label(providers = [GoInfo]),
}

opaque_wrapped_library = rule(
    implementation = _wrapped_library_impl,
    attrs = _WRAPPER_ATTRS,
)

wrapped_library = rule(
    implementation = _wrapped_library_impl,
    attrs = dict(
        _WRAPPER_ATTRS,
        _aspect_rule_hints = attr.label_list(default = [Label("//tests/core/runfiles_group:describe_links")]),
        _runfiles_group_attrs = attr.string_list(default = []),
    ),
)

def _resolve(_go, attr, source, merge):
    if GoArchive in attr.injected:
        source["deps"].append(attr.injected[GoArchive])
    else:
        merge(source, attr.injected)

# This rule owns its GoInfo, but describes only its empty default runtime.
def _custom_source_impl(ctx):
    go = go_context(ctx, maybe_needs_cc_toolchain = False)
    info = new_go_info(go, ctx.attr, resolver = _resolve if ctx.attr.injected else None)
    return [info, DefaultInfo(files = depset(info.srcs))]

custom_source = rule(
    implementation = _custom_source_impl,
    attrs = {
        "data": attr.label_list(allow_files = True),
        "injected": attr.label(providers = [GoInfo]),
        "srcs": attr.label_list(allow_files = True),
        "_go_config": attr.label(default = "//:go_config"),
        "_aspect_rule_hints": attr.label_list(default = [Label("//tests/core/runfiles_group:describe_links")]),
        "_runfiles_group_attrs": attr.string_list(default = []),
    },
    provides = [GoInfo],
    toolchains = ["//go:toolchain"],
)
