package main

import (
	"flag"
	"io/fs"
	"log"
	"net/http"
	"os"
	"path/filepath"

	"cadence/internal/api"
	"cadence/internal/prefs"
	"cadence/internal/service"
	"cadence/internal/store"
)

func main() {
	addr := flag.String("addr", "127.0.0.1:8787", "HTTP listen address")
	dbPath := flag.String("db", "", "SQLite database path")
	webDir := flag.String("web", "dist", "Static web build directory")
	flag.Parse()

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

	srv := api.NewServer(svc, staticFS)
	log.Printf("Cadence server listening on http://%s (db: %s)", *addr, db.Path())
	if err := http.ListenAndServe(*addr, srv); err != nil {
		log.Fatal(err)
	}
}
