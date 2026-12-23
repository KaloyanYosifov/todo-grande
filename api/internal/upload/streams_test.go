package upload_test

import (
	"context"
	"os"
	"regexp"
	"slices"
	"testing"

	"go.yaml.in/yaml/v3"

	"github.com/KaloyanYosifov/todo-grande/api/internal/testutil"
)

var serverOnlyTables = []string{
	"google_accounts", "calendar_cursors", "calendar_outbox", "google_oauth_states", "list_invites",
	"users", "invites", "recovery_codes", "refresh_tokens", "deleted_records", "apple_accounts", "apple_outbox",
	"repeat_state",
}

var fromRe = regexp.MustCompile(`(?i)\bFROM\s+([a-z_]+)`)

// TestStreamsCoverPublication checks that each table of the powersync
// publication is the main table of exactly one stream, and that no stream
// reads a server-only table.
func TestStreamsCoverPublication(t *testing.T) {
	raw, err := os.ReadFile("../../../sync/sync-config.yaml")
	if err != nil {
		t.Fatalf("read sync config: %v", err)
	}
	var cfg struct {
		Config struct {
			Edition int `yaml:"edition"`
		} `yaml:"config"`
		Streams map[string]struct {
			AutoSubscribe bool   `yaml:"auto_subscribe"`
			Query         string `yaml:"query"`
		} `yaml:"streams"`
	}
	if err := yaml.Unmarshal(raw, &cfg); err != nil {
		t.Fatalf("parse sync config: %v", err)
	}
	if cfg.Config.Edition != 3 {
		t.Errorf("config.edition = %d, want 3", cfg.Config.Edition)
	}

	mainTables := map[string][]string{}
	for name, s := range cfg.Streams {
		if !s.AutoSubscribe {
			t.Errorf("stream %s has no auto_subscribe", name)
		}
		froms := fromRe.FindAllStringSubmatch(s.Query, -1)
		if len(froms) == 0 {
			t.Errorf("stream %s has no FROM: %q", name, s.Query)
			continue
		}
		mainTables[froms[0][1]] = append(mainTables[froms[0][1]], name)
		for _, m := range froms {
			if slices.Contains(serverOnlyTables, m[1]) {
				t.Errorf("stream %s reads server-only table %s", name, m[1])
			}
		}
	}

	pool := testutil.StartPostgres(t)
	rows, err := pool.Query(context.Background(),
		"SELECT tablename FROM pg_publication_tables WHERE pubname = 'powersync' ORDER BY tablename")
	if err != nil {
		t.Fatalf("query publication: %v", err)
	}
	defer rows.Close()
	var published []string
	for rows.Next() {
		var name string
		if err := rows.Scan(&name); err != nil {
			t.Fatal(err)
		}
		published = append(published, name)
	}
	if err := rows.Err(); err != nil {
		t.Fatal(err)
	}
	if len(published) == 0 {
		t.Fatal("publication powersync has no tables")
	}
	for _, table := range published {
		if got := mainTables[table]; len(got) != 1 {
			t.Errorf("table %s is the main table of streams %v, want exactly one", table, got)
		}
	}
	for table, streams := range mainTables {
		if !slices.Contains(published, table) {
			t.Errorf("streams %v read table %s, which is not in the publication", streams, table)
		}
	}
}
