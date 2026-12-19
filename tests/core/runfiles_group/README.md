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
