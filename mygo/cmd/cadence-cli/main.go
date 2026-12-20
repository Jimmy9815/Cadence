package main

import (
	"os"

	"cadence/internal/cli"
)

func main() {
	cli.RunOS(os.Args[1:])
}
