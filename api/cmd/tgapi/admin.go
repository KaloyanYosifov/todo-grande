package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/url"
	"os"
	"strings"
	"time"

	"github.com/KaloyanYosifov/go-shares/users"

	"github.com/KaloyanYosifov/todo-grande/api/internal/db"
)

const adminUsage = `usage:
  tgapi admin invite <email> <display name>`

// admin runs an admin subcommand. It reads only DATABASE_URL and PUBLIC_URL.
func admin(args []string, out io.Writer) error {
	if len(args) != 3 || args[0] != "invite" {
		return errors.New(adminUsage)
	}
	email := strings.TrimSpace(args[1])
	displayName := strings.TrimSpace(args[2])
	if email == "" || displayName == "" {
		return errors.New(adminUsage)
	}

	dbURL := os.Getenv("DATABASE_URL")
	if dbURL == "" {
		return errors.New("DATABASE_URL is required")
	}
	publicURL := strings.TrimRight(os.Getenv("PUBLIC_URL"), "/")
	if publicURL == "" {
		return errors.New("PUBLIC_URL is required")
	}

	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()
	pool, err := db.Open(ctx, dbURL)
	if err != nil {
		return err
	}
	defer pool.Close()

	token, err := users.NewStore(pool).CreateInvite(ctx, email, "user", map[string]string{"display_name": displayName})
	if err != nil {
		return err
	}
	fmt.Fprintln(out, inviteURL(publicURL, token))
	return nil
}

func inviteURL(publicURL, token string) string {
	return publicURL + "/#/invite?token=" + url.QueryEscape(token)
}
