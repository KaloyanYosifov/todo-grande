package db

import (
	"context"
	"embed"
	"errors"
	"fmt"
	"io/fs"

	"github.com/KaloyanYosifov/go-shares/sharesdb"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/jackc/pgx/v5/stdlib"
	"github.com/pressly/goose/v3"
)

// TableName is the goose version table of the todo-grande migrations. The
// go-shares migrations use their own table.
const TableName = "tg_db_version"

//go:embed all:migrations
var migrationFiles embed.FS

// Migrate applies the go-shares migrations first, then the todo-grande
// migrations, because the app tables refer to the shared users table.
func Migrate(ctx context.Context, pool *pgxpool.Pool) error {
	if err := sharesdb.Migrate(ctx, pool); err != nil {
		return fmt.Errorf("go-shares migrations: %w", err)
	}

	conn := stdlib.OpenDBFromPool(pool)
	defer conn.Close()

	migrations, err := fs.Sub(migrationFiles, "migrations")
	if err != nil {
		return err
	}
	provider, err := goose.NewProvider(goose.DialectPostgres, conn, migrations, goose.WithTableName(TableName))
	if errors.Is(err, goose.ErrNoMigrations) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("create migration provider: %w", err)
	}
	if _, err := provider.Up(ctx); err != nil {
		return fmt.Errorf("apply migrations: %w", err)
	}
	return nil
}
