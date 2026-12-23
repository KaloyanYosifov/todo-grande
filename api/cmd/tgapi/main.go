// Command tgapi is the Todo Grande api: serve and migrate.
package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"sync"
	"syscall"
	"time"
	// The api image has no zone files. The calendar pushes need the user time zones.
	_ "time/tzdata"

	"github.com/KaloyanYosifov/todo-grande/api/internal/config"
	"github.com/KaloyanYosifov/todo-grande/api/internal/db"
	"github.com/KaloyanYosifov/todo-grande/api/internal/httpserver"
)

const usage = "usage: tgapi <serve|migrate>"

func main() {
	logger := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	if len(os.Args) < 2 {
		fmt.Fprintln(os.Stderr, usage)
		os.Exit(2)
	}

	var err error
	switch os.Args[1] {
	case "serve":
		err = serve(logger)
	case "migrate":
		err = migrate()
	default:
		fmt.Fprintln(os.Stderr, usage)
		os.Exit(2)
	}
	if err != nil {
		logger.Error("command failed", "command", os.Args[1], "error", err)
		os.Exit(1)
	}
}

func migrate() error {
	url := os.Getenv("DATABASE_URL")
	if url == "" {
		return errors.New("DATABASE_URL is required")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	pool, err := db.Open(ctx, url)
	if err != nil {
		return err
	}
	defer pool.Close()
	return db.Migrate(ctx, pool)
}

func serve(logger *slog.Logger) error {
	cfg, err := config.Load(os.Getenv)
	if err != nil {
		return err
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	pool, err := db.Open(ctx, cfg.DatabaseURL)
	if err != nil {
		return err
	}
	defer pool.Close()
	poller := httpserver.Poller(cfg, logger, pool)
	applePoller := httpserver.ApplePoller(cfg, logger, pool)
	srv, err := httpserver.New(cfg, logger, pool, poller, applePoller)
	if err != nil {
		return err
	}

	// The calendar workers stop when serve returns, before the pool closes.
	workerCtx, stopWorkers := context.WithCancel(ctx)
	var workers sync.WaitGroup
	defer func() {
		stopWorkers()
		workers.Wait()
	}()
	workers.Go(func() { httpserver.Pusher(cfg, logger, pool).Run(workerCtx, 2*time.Second) })
	workers.Go(func() { poller.Run(workerCtx, cfg.GooglePollInterval) })
	workers.Go(func() { httpserver.ApplePusher(cfg, logger, pool).Run(workerCtx, 2*time.Second) })
	workers.Go(func() { applePoller.Run(workerCtx, cfg.ApplePollInterval) })
	workers.Go(func() { httpserver.RepeatMaker(logger, pool).Run(workerCtx, 2*time.Second) })

	errCh := make(chan error, 1)
	go func() {
		logger.Info("listening", "addr", srv.Addr)
		errCh <- srv.ListenAndServe()
	}()

	select {
	case err := <-errCh:
		return err
	case <-ctx.Done():
	}

	shutdownCtx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	if err := srv.Shutdown(shutdownCtx); err != nil {
		return err
	}
	if err := <-errCh; !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}
