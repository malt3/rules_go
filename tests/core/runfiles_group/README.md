# Go runfiles groups

Run the fixture from the rules_go checkout with Bzlmod.

```sh
bazel test //tests/core/runfiles_group:all
bazel run //tests/core/runfiles_group:outer
bazel run //tests/core/runfiles_group:overlap
```

The identity packager checks the files in each group. In `outer`, the nested
`app` keeps its executable group. Both binaries share the `message.txt`
group. The explicit library data edge contributes its export file under
`:lib`. The foreign producer keeps its two named groups, ranks, and merge
affinities. One file arrives via default outputs alone. Only the extra
output goes in `:foreign`. The matching C dependency in `cgo_app`
keeps the same two groups and excludes that extra output.

The analysis tests compare the group union with ordinary runfiles, including
symlinks. They reject overlaps except in fixtures that deliberately supply
the same paths through multiple labels. Those tests check that each label
retains its group for the packager to resolve. They cover repeated binaries
supplied through outputs, data runfiles, or symlinks, as well as C runtime
data inherited through a source-only wrapper.

The embedded Go test reads a workspace symlink and a root symlink at runtime.
The rules supplying these links have different default and data runfiles.
The analysis test checks that the default-only file stays out of the groups.

These tests cover differences between the runfiles a dependency describes
and those that Go actually imports.

- `deps_and_embed_follow_distinct_providers_test` checks described and
  opaque wrappers that extend a source while forwarding an unchanged
  archive. Only the embedded source contributes `run.sh`. The original
  message must be available through both edges.
- `embed_omits_archive_only_data_test` reverses the two providers behind
  a Bazel alias. Only the linked archive contributes `run.sh`.
- `embed_uses_selected_resolver_deps_test` supplies an archive through
  a custom source resolver. Its data survives multiple embedding steps
  unless an earlier dependency selects another archive for that import.
- `test_main_preserves_resolver_data_test` checks the internal test package
  and a linked library. Both Go tests read the two resolver inputs at runtime.
- `resolver_does_not_duplicate_collected_data_test` checks an injected
  archive also present in direct or embedded dependencies. A resolver
  using the merge helper already includes the dependency's runtime.
  Each case must retain one owner for the same contribution.
- `go_edges_use_library_runfiles_test` wraps a Go library in a rule whose
  default runfiles contain a shell script. Both `deps` and `embed` must
  bring in the library's message file and leave the script out.
- `empty_default_wrapper_preserves_go_runfiles_test` uses a wrapper with
  empty default runfiles. Both `deps` and `embed` still need the message
  file from the re-exported Go library.
- `empty_default_source_preserves_go_runfiles_test` embeds a custom
  source rule with its own `GoInfo`. Its Go data belongs under the source
  label even though the describer reports empty default runfiles.
- `data_runfiles_initializers_test` checks the initializer paths after
  merging groups. Only the data runfiles can supply initializers for a
  sibling Python module. This covers described and opaque data and a
  C dependency.
- `default_outputs_preserve_initializers_test` supplies a Python module
  through default outputs. Once that module is included, the trees agree
  and the original group must survive.

The directory projection tests distinguish the mappings that Go passes to
packagers from the paths Bazel materializes. They combine a Python initializer
supplier with a directory and a redundant link to its own child. The groups
must preserve the links and the supplier. At runtime Bazel folds the child
into the directory before generating initializers, then adds the explicit
root link. Only that real initializer should exist.

`obscured_child_claims_test` checks the producer side of a conflicting
directory mapping without a Python supplier. Both declared links must
reach the packager. Bazel resolves the child through the directory.
The archive writer must avoid emitting the hidden file at the same path.

`initializer_preserves_root_prefix_claims_test` checks that an unrelated
synthetic initializer leaves an ambiguous root directory and workspace
child visible to packagers. The archive writer must diagnose that prefix.

The singleton filegroup test sends a library export and a separate data
file through one filegroup. Bazel reports the single output as executable.
Both files must still reach the binary under the filegroup label.
