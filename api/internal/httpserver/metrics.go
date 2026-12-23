package httpserver

import (
	"fmt"
	"net/http"
	"slices"
	"strconv"
	"strings"
	"sync"
)

// The counters of the api, in the Prometheus text format on /metrics.
var (
	UploadRejects = NewCounterVec("todo_upload_rejects_total",
		"Upload ops that the server rejected, by code.", "code")
	GoogleSyncFailures = NewCounterVec("todo_google_sync_failures_total",
		"Failed Google Calendar sync steps, by kind.", "kind")
	GooglePushes = NewCounterVec("todo_google_pushes_total",
		"Task changes pushed to Google Calendar.")
	AppleSyncFailures = NewCounterVec("todo_apple_sync_failures_total",
		"Failed Apple Calendar sync steps, by kind.", "kind")
	ApplePushes = NewCounterVec("todo_apple_pushes_total",
		"Task changes pushed to Apple Calendar.")
	RepeatRuns = NewCounterVec("todo_repeat_runs_total",
		"Runs of the repeat maker.")
	RepeatFailures = NewCounterVec("todo_repeat_failures_total",
		"Repeats whose next tasks could not be made.")
)

func init() {
	GooglePushes.Init()
	ApplePushes.Init()
	RepeatRuns.Init()
	RepeatFailures.Init()
}

// CounterVec is a counter with one value for each combination of label values.
type CounterVec struct {
	name   string
	help   string
	labels []string

	mu     sync.Mutex
	counts map[string]uint64
}

var (
	registryMu sync.Mutex
	registry   []*CounterVec
)

// NewCounterVec makes a counter and adds it to the output of MetricsHandler.
func NewCounterVec(name, help string, labels ...string) *CounterVec {
	c := &CounterVec{name: name, help: help, labels: labels, counts: map[string]uint64{}}
	registryMu.Lock()
	registry = append(registry, c)
	registryMu.Unlock()
	return c
}

// Init shows the series with the value 0, so that the first Inc is an increase.
func (c *CounterVec) Init(values ...string) { c.add(values, 0) }

// Inc adds 1 to the series of values.
func (c *CounterVec) Inc(values ...string) { c.add(values, 1) }

// Value returns the count of the series of values.
func (c *CounterVec) Value(values ...string) uint64 {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.counts[c.key(values)]
}

func (c *CounterVec) add(values []string, n uint64) {
	k := c.key(values)
	c.mu.Lock()
	c.counts[k] += n
	c.mu.Unlock()
}

func (c *CounterVec) key(values []string) string {
	if len(values) != len(c.labels) {
		panic(fmt.Sprintf("metrics: %s has %d labels, got %d values", c.name, len(c.labels), len(values)))
	}
	pairs := make([]string, len(values))
	for i, v := range values {
		pairs[i] = c.labels[i] + "=" + strconv.Quote(v)
	}
	return strings.Join(pairs, ",")
}

func (c *CounterVec) write(b *strings.Builder) {
	c.mu.Lock()
	defer c.mu.Unlock()
	fmt.Fprintf(b, "# HELP %s %s\n# TYPE %s counter\n", c.name, c.help, c.name)
	keys := make([]string, 0, len(c.counts))
	for k := range c.counts {
		keys = append(keys, k)
	}
	slices.Sort(keys)
	for _, k := range keys {
		if k == "" {
			fmt.Fprintf(b, "%s %d\n", c.name, c.counts[k])
			continue
		}
		fmt.Fprintf(b, "%s{%s} %d\n", c.name, k, c.counts[k])
	}
}

// MetricsHandler serves all counters.
func MetricsHandler() http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var b strings.Builder
		registryMu.Lock()
		for _, c := range registry {
			c.write(&b)
		}
		registryMu.Unlock()
		w.Header().Set("Content-Type", "text/plain; version=0.0.4; charset=utf-8")
		_, _ = w.Write([]byte(b.String()))
	})
}
