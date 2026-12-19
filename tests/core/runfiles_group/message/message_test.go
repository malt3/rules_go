package message

import (
	"os"
	"testing"

	"github.com/bazelbuild/rules_go/go/runfiles"
)

func TestEmbeddedData(t *testing.T) {
	for _, name := range []string{Path, "_main/linked-message", "root-message"} {
		path, err := runfiles.Rlocation(name)
		if err != nil {
			t.Fatal(err)
		}
		got, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		if string(got) != "transitive Go runfile\n" {
			t.Fatalf("%s: unexpected message %q", name, got)
		}
	}
}
