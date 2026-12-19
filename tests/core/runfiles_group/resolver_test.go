package main

import (
	"io/fs"
	"testing"

	"github.com/bazelbuild/rules_go/go/runfiles"
)

func TestResolverData(t *testing.T) {
	r, err := runfiles.New()
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"message.txt", "run.sh"} {
		contents, err := fs.ReadFile(r, "_main/tests/core/runfiles_group/"+name)
		if err != nil {
			t.Fatal(err)
		}
		if len(contents) == 0 {
			t.Errorf("empty runfile %s", name)
		}
	}
}
