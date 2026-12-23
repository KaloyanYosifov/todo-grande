package testutil

import (
	"context"
	"net/http"
	"net/http/httptest"
	"net/http/httputil"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/moby/moby/api/types/container"
	"github.com/testcontainers/testcontainers-go"
	"github.com/testcontainers/testcontainers-go/wait"
)

// radicaleImage is a CalDAV server. It accepts each user name and password.
const radicaleImage = "ghcr.io/kozea/radicale:3.9.3"

var radicale = sync.OnceValues(func() (*url.URL, error) {
	ctx := context.Background()
	var ctr testcontainers.Container
	var err error
	// A failed start is tried again, as in pgtest.StartPostgres.
	for attempt := 1; attempt <= 3; attempt++ {
		ctr, err = testcontainers.Run(ctx, radicaleImage,
			testcontainers.WithExposedPorts("5232/tcp"),
			testcontainers.WithCmd("--server-hosts", "0.0.0.0:5232", "--auth-type", "none",
				"--storage-filesystem-folder", "/tmp/collections"),
			// The image declares this path as a volume. Without the tmpfs, Docker makes an anonymous one.
			testcontainers.WithTmpfs(map[string]string{"/var/lib/radicale": "rw"}),
			testcontainers.WithHostConfigModifier(func(hc *container.HostConfig) { hc.AutoRemove = true }),
			testcontainers.WithWaitStrategy(wait.ForHTTP("/.web/").WithPort("5232/tcp")),
		)
		if err == nil {
			break
		}
		_ = testcontainers.TerminateContainer(ctr)
		time.Sleep(time.Duration(attempt) * 2 * time.Second)
	}
	if err != nil {
		return nil, err
	}
	endpoint, err := ctr.PortEndpoint(ctx, "5232/tcp", "http")
	if err != nil {
		return nil, err
	}
	return url.Parse(endpoint)
})

// CalDAV is a proxy in front of a real CalDAV server. It stands in for iCloud,
// and the tests make it fail.
type CalDAV struct {
	URL string

	mu        sync.Mutex
	status    int
	dropETag  bool
	putStatus int
	putStored bool
	requests  []string
}

// StartCalDAV returns a new proxy. All tests of a package share one server,
// so each test needs its own user name.
func StartCalDAV(t testing.TB) *CalDAV {
	t.Helper()
	target, err := radicale()
	if err != nil {
		t.Fatalf("start radicale: %v", err)
	}
	c := &CalDAV{}
	proxy := httputil.NewSingleHostReverseProxy(target)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c.mu.Lock()
		c.requests = append(c.requests, r.Method+" "+r.URL.Path)
		status, dropETag, putStatus, putStored := c.status, c.dropETag, c.putStatus, c.putStored
		if r.Method == http.MethodPut {
			c.putStatus = 0
		}
		c.mu.Unlock()
		if status != 0 {
			w.WriteHeader(status)
			return
		}
		if putStatus != 0 && r.Method == http.MethodPut {
			if putStored {
				proxy.ServeHTTP(httptest.NewRecorder(), r)
			}
			w.WriteHeader(putStatus)
			return
		}
		if dropETag && r.Method == http.MethodPut {
			rec := httptest.NewRecorder()
			proxy.ServeHTTP(rec, r)
			w.WriteHeader(rec.Code)
			return
		}
		proxy.ServeHTTP(w, r)
	}))
	t.Cleanup(srv.Close)
	c.URL = srv.URL
	return c
}

// Fail makes each request answer with the status. 0 ends the failure.
func (c *CalDAV) Fail(status int) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.status = status
}

// FailPut makes the next PUT answer with the status. With stored, the server
// stores the event first, as when an answer is lost.
func (c *CalDAV) FailPut(status int, stored bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.putStatus, c.putStored = status, stored
}

// DropETag removes the ETag from each PUT answer.
func (c *CalDAV) DropETag() {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.dropETag = true
}

// Requests returns how many requests with the method the proxy got.
func (c *CalDAV) Requests(method string) int {
	c.mu.Lock()
	defer c.mu.Unlock()
	n := 0
	for _, r := range c.requests {
		if strings.HasPrefix(r, method+" ") {
			n++
		}
	}
	return n
}
