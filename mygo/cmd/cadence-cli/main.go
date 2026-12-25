package main

import (
	"context"
	"os"
	"os/signal"
	"strings"
	"syscall"

	"cadence/internal/cli"
	"cadence/internal/mcp"
)

func main() {
	if len(os.Args) > 1 && strings.EqualFold(os.Args[1], "mcp") {
		ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
		defer stop()
		os.Exit(mcp.RunCLI(ctx, os.Args[2:], os.Stdin, os.Stdout, os.Stderr))
	}
	cli.RunOS(os.Args[1:])
}
