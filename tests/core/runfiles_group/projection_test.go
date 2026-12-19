package projection

import (
	"errors"
	"io/fs"
	"testing"

	"github.com/bazelbuild/rules_go/go/runfiles"
)

func TestDirectoryProjection(t *testing.T) {
	r, err := runfiles.New()
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"bare", "overlay"} {
		base := "_main/" + name + "/plugins/"
		if _, err := fs.Stat(r, base+"module.py"); err != nil {
			t.Fatal(err)
		}
	}
	// Bazel folds each redundant child into its directory before generating
	// initializers. Only the explicit root link should supply an initializer.
	for _, name := range []string{"bare", "bare/plugins", "overlay/plugins"} {
		path := "_main/" + name + "/__init__.py"
		if _, err := fs.Stat(r, path); !errors.Is(err, fs.ErrNotExist) {
			t.Errorf("stat %s returned %v, want file not found", path, err)
		}
	}
	got, err := fs.ReadFile(r, "_main/overlay/__init__.py")
	if err != nil {
		t.Fatal(err)
	}
	if string(got) != "transitive Go runfile\n" {
		t.Errorf("unexpected root initializer %q", got)
	}
}
