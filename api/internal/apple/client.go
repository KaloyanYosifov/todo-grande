// Package apple connects a user to iCloud Calendar: the sealed app-specific
// password and a small CalDAV client.
package apple

import (
	"bytes"
	"context"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"slices"
	"strings"
	"time"

	"github.com/emersion/go-ical"
	"github.com/google/uuid"
)

const (
	requestTimeout = 20 * time.Second
	maxAnswerBytes = 10 << 20
	utcTimeFormat  = "20060102T150405Z"
)

var (
	// ErrNotFound means the calendar or the event does not exist.
	ErrNotFound = errors.New("icloud: not found")
	// ErrConflict means the event changed after the read (412).
	ErrConflict = errors.New("icloud: the event changed")
	// ErrUnreadable means the server has an event that the app cannot read.
	ErrUnreadable = errors.New("icloud: the event is not readable")
	// ErrTooLarge means the answer is larger than the read limit.
	ErrTooLarge = errors.New("icloud: the answer is too large")
)

// StatusError is a CalDAV answer with an error status.
type StatusError struct {
	Status int
}

func (e *StatusError) Error() string { return fmt.Sprintf("iCloud answered with status %d", e.Status) }

// Temporary reports whether a later try can succeed.
func (e *StatusError) Temporary() bool {
	return e.Status == http.StatusTooManyRequests || e.Status >= 500
}

// Refused reports whether iCloud surely did not do the request. After a lost
// answer or a gateway error it can be done.
func Refused(err error) bool {
	var status *StatusError
	if errors.As(err, &status) {
		return status.Status < 500 || status.Status == http.StatusServiceUnavailable
	}
	return errors.Is(err, ErrRevoked) || errors.Is(err, ErrNotFound) || errors.Is(err, ErrConflict)
}

// Calendar is an event calendar of the user.
type Calendar struct {
	Href  string
	Name  string
	Color string
	// Tag changes when an event of the calendar changes. It can be empty.
	Tag string
}

// Object is one calendar resource: an event and its exceptions.
type Object struct {
	Href string
	ETag string
	// Modified is the time from the server. It can be zero.
	Modified time.Time
	Data     *ical.Calendar
}

// Client is a small CalDAV client. Each href that it returns is an absolute
// URL.
type Client struct {
	base     *url.URL
	user     string
	password string
	http     *http.Client
	// AppCalendar is the only calendar that Put and Delete can change.
	AppCalendar string
}

// NewClient returns a client on the server URL (APPLE_CALDAV_URL).
func NewClient(base, appleID, password string) (*Client, error) {
	u, err := url.Parse(base)
	if err != nil {
		return nil, fmt.Errorf("icloud: base URL: %w", err)
	}
	return &Client{base: u, user: appleID, password: password, http: &http.Client{
		Timeout:       requestTimeout,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}}, nil
}

// resolve returns the absolute URL of an href from an answer. It accepts only
// the configured server and the iCloud hosts, because each request carries
// the password.
func (c *Client) resolve(from *url.URL, href string) (*url.URL, error) {
	u, err := from.Parse(strings.TrimSpace(href))
	if err != nil {
		return nil, fmt.Errorf("icloud: bad href: %w", err)
	}
	if u.Scheme == "https" {
		u.Host = strings.TrimSuffix(u.Host, ":443")
	}
	sameServer := u.Scheme == c.base.Scheme && u.Host == c.base.Host
	icloud := u.Scheme == "https" && u.Port() == "" && strings.HasSuffix(u.Hostname(), ".icloud.com") &&
		strings.HasSuffix(c.base.Hostname(), ".icloud.com")
	if u.User != nil || (!sameServer && !icloud) {
		return nil, fmt.Errorf("icloud: the host %q is not allowed", u.Host)
	}
	// One spelling of the path, so that hrefs compare as strings.
	u.RawPath, u.RawQuery, u.Fragment = "", "", ""
	return u, nil
}

type answer struct {
	url    *url.URL
	header http.Header
	body   []byte
}

func (c *Client) do(ctx context.Context, method, target string, header map[string]string, body []byte) (*answer, error) {
	u, err := c.resolve(c.base, target)
	if err != nil {
		return nil, err
	}
	req, err := http.NewRequestWithContext(ctx, method, u.String(), bytes.NewReader(body)) // #nosec G704 -- resolve allows only the CalDAV hosts
	if err != nil {
		return nil, err
	}
	req.SetBasicAuth(c.user, c.password)
	for k, v := range header {
		req.Header.Set(k, v)
	}
	resp, err := c.http.Do(req) // #nosec G704 -- resolve allows only the CalDAV hosts
	if err != nil {
		return nil, fmt.Errorf("icloud: %s: %w", method, err)
	}
	defer func() { _ = resp.Body.Close() }()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, maxAnswerBytes+1))
	if err != nil {
		return nil, fmt.Errorf("icloud: read answer: %w", err)
	}
	if len(raw) > maxAnswerBytes {
		return nil, ErrTooLarge
	}
	switch {
	case resp.StatusCode == http.StatusUnauthorized:
		return nil, ErrRevoked
	case resp.StatusCode == http.StatusNotFound, resp.StatusCode == http.StatusGone:
		return nil, ErrNotFound
	case resp.StatusCode == http.StatusPreconditionFailed:
		return nil, ErrConflict
	case resp.StatusCode >= 300:
		return nil, &StatusError{Status: resp.StatusCode}
	}
	return &answer{url: u, header: resp.Header, body: raw}, nil
}

type hrefProp struct {
	Href string `xml:"DAV: href"`
}

type props struct {
	Principal    hrefProp `xml:"DAV: current-user-principal"`
	HomeSet      hrefProp `xml:"urn:ietf:params:xml:ns:caldav calendar-home-set"`
	ResourceType struct {
		Collection *struct{} `xml:"DAV: collection"`
		Calendar   *struct{} `xml:"urn:ietf:params:xml:ns:caldav calendar"`
	} `xml:"DAV: resourcetype"`
	DisplayName string `xml:"DAV: displayname"`
	CTag        string `xml:"http://calendarserver.org/ns/ getctag"`
	SyncToken   string `xml:"DAV: sync-token"`
	Color       string `xml:"http://apple.com/ns/ical/ calendar-color"`
	Components  struct {
		Comp []struct {
			Name string `xml:"name,attr"`
		} `xml:"urn:ietf:params:xml:ns:caldav comp"`
	} `xml:"urn:ietf:params:xml:ns:caldav supported-calendar-component-set"`
	ETag         string `xml:"DAV: getetag"`
	CalendarData string `xml:"urn:ietf:params:xml:ns:caldav calendar-data"`
}

type multistatus struct {
	XMLName   xml.Name `xml:"DAV: multistatus"`
	Responses []struct {
		Href     string `xml:"DAV: href"`
		Propstat []struct {
			Status string `xml:"DAV: status"`
			Prop   props  `xml:"DAV: prop"`
		} `xml:"DAV: propstat"`
	} `xml:"DAV: response"`
}

type resource struct {
	url   *url.URL
	href  string
	props props
}

const xmlNamespaces = ` xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:cs="http://calendarserver.org/ns/" xmlns:a="http://apple.com/ns/ical/"`

// query sends a PROPFIND or a REPORT and returns the resources with the
// properties that the server found.
func (c *Client) query(ctx context.Context, method, target, depth, body string) ([]resource, error) {
	ans, err := c.do(ctx, method, target, map[string]string{
		"Depth": depth, "Content-Type": "application/xml; charset=utf-8",
	}, []byte(xml.Header+body))
	if err != nil {
		return nil, err
	}
	var ms multistatus
	if err := xml.Unmarshal(ans.body, &ms); err != nil {
		return nil, fmt.Errorf("icloud: decode answer: %w", err)
	}
	out := make([]resource, 0, len(ms.Responses))
	for _, r := range ms.Responses {
		for _, ps := range r.Propstat {
			if !strings.Contains(ps.Status, " 200") {
				continue
			}
			u, err := c.resolve(ans.url, r.Href)
			if err != nil {
				return nil, err
			}
			out = append(out, resource{url: ans.url, href: u.String(), props: ps.Prop})
		}
	}
	return out, nil
}

func (c *Client) propfind(ctx context.Context, target, depth, props string) ([]resource, error) {
	return c.query(ctx, "PROPFIND", target, depth,
		`<d:propfind`+xmlNamespaces+`><d:prop>`+props+`</d:prop></d:propfind>`)
}

// Home logs in and returns the URL of the collection of the user's calendars.
func (c *Client) Home(ctx context.Context) (string, error) {
	find := func(target, prop string, pick func(props) string) (string, error) {
		found, err := c.propfind(ctx, target, "0", prop)
		if err != nil {
			return "", err
		}
		for _, r := range found {
			if href := pick(r.props); href != "" {
				u, err := c.resolve(r.url, href)
				if err != nil {
					return "", err
				}
				return u.String(), nil
			}
		}
		return "", fmt.Errorf("icloud: no %s in the answer", prop)
	}
	principal, err := find(c.base.JoinPath("/").String(), "<d:current-user-principal/>",
		func(p props) string { return p.Principal.Href })
	if err != nil {
		return "", err
	}
	return find(principal, "<c:calendar-home-set/>", func(p props) string { return p.HomeSet.Href })
}

// Calendars returns the event calendars in the home collection.
func (c *Client) Calendars(ctx context.Context, home string) ([]Calendar, error) {
	found, err := c.propfind(ctx, home, "1",
		`<d:resourcetype/><d:displayname/><cs:getctag/><d:sync-token/><a:calendar-color/><c:supported-calendar-component-set/>`)
	if err != nil {
		return nil, err
	}
	var out []Calendar
	for _, r := range found {
		p := r.props
		if p.ResourceType.Calendar == nil {
			continue
		}
		// A reminders list is a calendar with only VTODO.
		if comps := p.Components.Comp; len(comps) > 0 {
			hasEvents := false
			for _, comp := range comps {
				hasEvents = hasEvents || strings.EqualFold(comp.Name, ical.CompEvent)
			}
			if !hasEvents {
				continue
			}
		}
		cal := Calendar{Href: r.href, Name: p.DisplayName, Color: shortColor(p.Color), Tag: p.CTag}
		if cal.Tag == "" {
			cal.Tag = p.SyncToken
		}
		out = append(out, cal)
	}
	return out, nil
}

// shortColor turns #RRGGBBAA into #RRGGBB. Another format gives "".
func shortColor(color string) string {
	color = strings.TrimSpace(color)
	if len(color) != 7 && len(color) != 9 || color[0] != '#' {
		return ""
	}
	for _, r := range color[1:] {
		if !strings.ContainsRune("0123456789abcdefABCDEF", r) {
			return ""
		}
	}
	return color[:7]
}

// CalendarExists reports whether the calendar is on the server.
func (c *Client) CalendarExists(ctx context.Context, href string) (bool, error) {
	_, err := c.propfind(ctx, href, "0", "<d:resourcetype/>")
	if errors.Is(err, ErrNotFound) {
		return false, nil
	}
	return err == nil, err
}

// CreateCalendar makes an event calendar in the home collection and returns
// its href.
func (c *Client) CreateCalendar(ctx context.Context, home, name string) (string, error) {
	u, err := c.resolve(c.base, home)
	if err != nil {
		return "", err
	}
	href := strings.TrimSuffix(u.String(), "/") + "/" + uuid.NewString() + "/"
	var escaped bytes.Buffer
	if err := xml.EscapeText(&escaped, []byte(name)); err != nil {
		return "", err
	}
	_, err = c.do(ctx, "MKCALENDAR", href, map[string]string{"Content-Type": "application/xml; charset=utf-8"},
		[]byte(xml.Header+`<c:mkcalendar`+xmlNamespaces+`><d:set><d:prop><d:displayname>`+escaped.String()+
			`</d:displayname><c:supported-calendar-component-set><c:comp name="VEVENT"/></c:supported-calendar-component-set>`+
			`</d:prop></d:set></c:mkcalendar>`))
	return href, err
}

// deleteCalendar removes a calendar that this client made and nothing uses.
func (c *Client) deleteCalendar(ctx context.Context, href string) error {
	_, err := c.do(ctx, http.MethodDelete, href, nil, nil)
	if errors.Is(err, ErrNotFound) {
		return nil
	}
	return err
}

// ETags returns the etag of each event of the calendar by href.
func (c *Client) ETags(ctx context.Context, calendar string) (map[string]string, error) {
	found, err := c.propfind(ctx, calendar, "1", "<d:resourcetype/><d:getetag/>")
	if err != nil {
		return nil, err
	}
	out := map[string]string{}
	for _, r := range found {
		if r.props.ResourceType.Collection == nil && r.props.ETag != "" {
			out[r.href] = r.props.ETag
		}
	}
	return out, nil
}

// Events returns the events of the calendar from start to end. The server
// expands a recurring event into its instances.
func (c *Client) Events(ctx context.Context, calendar string, start, end time.Time) ([]Object, error) {
	period := ` start="` + start.UTC().Format(utcTimeFormat) + `" end="` + end.UTC().Format(utcTimeFormat) + `"/>`
	found, err := c.query(ctx, "REPORT", calendar, "1",
		`<c:calendar-query`+xmlNamespaces+`><d:prop><d:getetag/><c:calendar-data><c:expand`+period+
			`</c:calendar-data></d:prop><c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VEVENT">`+
			`<c:time-range`+period+`</c:comp-filter></c:comp-filter></c:filter></c:calendar-query>`)
	if err != nil {
		return nil, err
	}
	out := make([]Object, 0, len(found))
	for _, r := range found {
		// One event that cannot be read does not hide the other events.
		data, err := ical.NewDecoder(strings.NewReader(r.props.CalendarData)).Decode()
		if err != nil {
			continue
		}
		out = append(out, Object{Href: r.href, ETag: r.props.ETag, Data: data})
	}
	return out, nil
}

// Get returns one event.
func (c *Client) Get(ctx context.Context, href string) (*Object, error) {
	ans, err := c.do(ctx, http.MethodGet, href, nil, nil)
	if err != nil {
		return nil, err
	}
	data, err := ical.NewDecoder(bytes.NewReader(ans.body)).Decode()
	if err != nil {
		return nil, fmt.Errorf("%w: %w", ErrUnreadable, err)
	}
	obj := &Object{Href: ans.url.String(), ETag: ans.header.Get("ETag"), Data: data}
	obj.Modified, _ = http.ParseTime(ans.header.Get("Last-Modified"))
	return obj, nil
}

func (c *Client) checkWritable(href string) error {
	dir, file := href, ""
	if i := strings.LastIndexByte(href, '/'); i >= 0 {
		dir, file = href[:i+1], href[i+1:]
	}
	if c.AppCalendar == "" || dir != c.AppCalendar || file == "" || slices.Contains([]string{".", ".."}, file) {
		return errors.New("icloud: a write outside the app calendar is not allowed")
	}
	return nil
}

// Put writes an event and returns its new etag. With an empty etag it makes a
// new event. ErrConflict means that the event exists or changed.
func (c *Client) Put(ctx context.Context, href, etag string, data []byte) (string, error) {
	if err := c.checkWritable(href); err != nil {
		return "", err
	}
	header := map[string]string{"Content-Type": "text/calendar; charset=utf-8"}
	if etag == "" {
		header["If-None-Match"] = "*"
	} else {
		header["If-Match"] = etag
	}
	ans, err := c.do(ctx, http.MethodPut, href, header, data)
	if err != nil {
		return "", err
	}
	if tag := ans.header.Get("ETag"); tag != "" {
		return tag, nil
	}
	// The server can omit the etag when it changed the stored event.
	obj, err := c.Get(ctx, href)
	if err != nil {
		return "", err
	}
	return obj.ETag, nil
}

// Delete deletes the event. An event that is already gone is not an error.
func (c *Client) Delete(ctx context.Context, href string) error {
	if err := c.checkWritable(href); err != nil {
		return err
	}
	_, err := c.do(ctx, http.MethodDelete, href, nil, nil)
	if errors.Is(err, ErrNotFound) {
		return nil
	}
	return err
}
