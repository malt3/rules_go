package main

import (
	"fmt"
	"os"

	"example.org/message"
	"github.com/bazelbuild/rules_go/go/runfiles"
)

func main() {
	path, err := runfiles.Rlocation(message.Path)
	if err != nil {
		panic(err)
	}
	contents, err := os.ReadFile(path)
	if err != nil {
		panic(err)
	}
	fmt.Print(string(contents))
}
