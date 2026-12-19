# Go runfiles groups

Run the fixture from the rules_go checkout with Bzlmod.

```sh
bazel test //tests/core/runfiles_group:all
bazel run //tests/core/runfiles_group:outer
bazel run //tests/core/runfiles_group:overlap
```

The identity packager checks that `outer` and its nested `app` each own
their executable. Both read the same message. The shared data group contains
one copy of the message and the export file for the explicit library data edge.

The analysis tests compare the union of groups with ordinary runfiles and
reject overlaps. They cover a filegroup re-exporting a nested binary, C
runtime data inherited through a source-only wrapper, and an alias to a
foreign rule with ordered outputs and different default and data runfiles.
The Go test also reads a workspace symlink and a root symlink at runtime.
