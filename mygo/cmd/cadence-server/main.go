package main

import (
	"context"
	"flag"
	"io/fs"
	"log"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"

	"cadence/internal/api"
	"cadence/internal/prefs"
	"cadence/internal/service"
	"cadence/internal/store"
)

func main() {
	addr := flag.String("addr", "127.0.0.1:8787", "HTTP listen address")
	dbPath := flag.String("db", "", "SQLite database path")
	webDir := flag.String("web", "dist", "Static web build directory")
	token := flag.String("token", os.Getenv("CADENCE_API_TOKEN"), "Bearer token required for API requests (env: CADENCE_API_TOKEN)")
	corsOrigins := flag.String("cors-origins", os.Getenv("CADENCE_CORS_ORIGINS"), "Comma-separated allowed CORS origins (env: CADENCE_CORS_ORIGINS)")
	allowInsecure := flag.Bool("allow-insecure-no-auth", false, "Allow binding non-loopback address without --token")
	flag.Parse()

	if !api.IsLoopbackListenAddr(*addr) && strings.TrimSpace(*token) == "" && !*allowInsecure {
		log.Fatalf("refusing to listen on non-loopback address %q without --token (set CADENCE_API_TOKEN or pass --allow-insecure-no-auth)", *addr)
	}

	db, err := store.Open(*dbPath)
	if err != nil {
		log.Fatalf("open db: %v", err)
	}
	defer db.Close()

	prefStore, err := prefs.Open("")
	if err != nil {
		log.Fatalf("open prefs: %v", err)
	}

	svc := service.New(db, prefStore)
	var staticFS fs.FS
	if _, err := os.Stat(filepath.Join(*webDir, "index.html")); err == nil {
		staticFS = os.DirFS(*webDir)
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	srv := api.NewServerWithOptions(svc, staticFS, api.ServerOptions{
		Token:          *token,
		AllowedOrigins: api.ParseOrigins(*corsOrigins),
	})
	srv.StartExternalWatcher(ctx)

	log.Printf("Cadence server listening on http://%s (db: %s, auth: %v)", *addr, db.Path(), strings.TrimSpace(*token) != "")
	if err := api.ListenAndServe(ctx, *addr, srv); err != nil {
		log.Fatal(err)
	}
}
