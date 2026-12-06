// Command fakegoogle serves the fake Google OAuth and Calendar server on
// :8099 for the e2e stack. PUBLIC_BASE is the URL of the fake as the browser
// sees it.
package main

import (
	"log/slog"
	"net/http"
	"os"
	"time"

	"github.com/KaloyanYosifov/todo-grande/api/internal/google/fake"
)

func main() {
	logger := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	addr := os.Getenv("LISTEN_ADDR")
	if addr == "" {
		addr = ":8099"
	}
	srv := &http.Server{
		Addr:              addr,
		Handler:           fake.New(fake.Options{PublicBase: os.Getenv("PUBLIC_BASE")}),
		ReadHeaderTimeout: 5 * time.Second,
	}
	logger.Info("fakegoogle listening", "addr", addr, "public_base", os.Getenv("PUBLIC_BASE"))
	if err := srv.ListenAndServe(); err != nil {
		logger.Error("fakegoogle stopped", "error", err)
		os.Exit(1)
	}
}
