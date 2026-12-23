package google

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"time"

	"golang.org/x/oauth2"
)

var (
	// ErrSyncTokenGone means Google expired the sync token (410). The
	// caller does a full read.
	ErrSyncTokenGone = errors.New("google: sync token is no longer valid")
	// ErrNotFound means the calendar or the event does not exist.
	ErrNotFound = errors.New("google: not found")
	// ErrChanged means the event no longer has the etag of the write.
	ErrChanged = errors.New("google: the event changed")
)

// requestTimeout is the time limit of one request to Google.
var requestTimeout = 20 * time.Second

// APIError is a Calendar API answer with an error status.
type APIError struct {
	Status  int
	Message string
	// Reason is error.errors[0].reason of the answer, for example
	// "rateLimitExceeded".
	Reason string
}

func (e *APIError) Error() string {
	return fmt.Sprintf("google: status %d: %s", e.Status, e.Message)
}

// Temporary reports whether a later try can succeed: 429, 5xx, and a 403
// rate limit.
func (e *APIError) Temporary() bool {
	if e.Status == http.StatusForbidden {
		return e.Reason == "rateLimitExceeded" || e.Reason == "userRateLimitExceeded"
	}
	return e.Status == http.StatusTooManyRequests || e.Status >= 500
}

// EventTime is a date (all-day event) or a dateTime with a time zone.
type EventTime struct {
	Date     string `json:"date,omitempty"`
	DateTime string `json:"dateTime,omitempty"`
	TimeZone string `json:"timeZone,omitempty"`
}

// Reminder is one reminder override.
type Reminder struct {
	Method  string `json:"method"`
	Minutes int    `json:"minutes"`
}

// Reminders are the reminders of an event.
type Reminders struct {
	UseDefault bool       `json:"useDefault"`
	Overrides  []Reminder `json:"overrides"`
}

// Event is a Calendar API event with the fields that the sync uses.
type Event struct {
	ID           string
	Status       string
	Summary      string
	Location     string
	Start        *EventTime
	End          *EventTime
	Updated      time.Time
	Etag         string
	Reminders    *Reminders
	PrivateProps map[string]string
}

type wireEvent struct {
	ID                 string     `json:"id,omitempty"`
	Status             string     `json:"status,omitempty"`
	Summary            string     `json:"summary,omitempty"`
	Location           string     `json:"location,omitempty"`
	Start              *EventTime `json:"start,omitempty"`
	End                *EventTime `json:"end,omitempty"`
	Updated            string     `json:"updated,omitempty"`
	Etag               string     `json:"etag,omitempty"`
	Reminders          *Reminders `json:"reminders,omitempty"`
	ExtendedProperties *struct {
		Private map[string]string `json:"private,omitempty"`
	} `json:"extendedProperties,omitempty"`
}

func (w wireEvent) event() Event {
	e := Event{ID: w.ID, Status: w.Status, Summary: w.Summary, Location: w.Location, Start: w.Start, End: w.End,
		Etag: w.Etag, Reminders: w.Reminders}
	e.Updated, _ = time.Parse(time.RFC3339Nano, w.Updated)
	if w.ExtendedProperties != nil {
		e.PrivateProps = w.ExtendedProperties.Private
	}
	return e
}

// body is the request body of an insert or a patch: the fields that the app
// writes.
func (e Event) body() map[string]any {
	b := map[string]any{"summary": e.Summary}
	if e.Start != nil {
		b["start"] = e.Start
	}
	if e.End != nil {
		b["end"] = e.End
	}
	if e.Reminders != nil {
		b["reminders"] = e.Reminders
	}
	if e.PrivateProps != nil {
		b["extendedProperties"] = map[string]any{"private": e.PrivateProps}
	}
	return b
}

// Calendar is an entry of the user's calendar list.
type Calendar struct {
	ID              string `json:"id"`
	Summary         string `json:"summary"`
	BackgroundColor string `json:"backgroundColor,omitempty"`
	Primary         bool   `json:"primary,omitempty"`
}

// Client is a small REST client for the Calendar API.
type Client struct {
	base string
	http *http.Client
	// Sleep waits before the retry of a 429. Tests replace it.
	Sleep func(time.Duration)
	// PageSize is maxResults of an event list. 0 uses the Google default.
	PageSize int
}

// NewClient returns a client on the API base (GOOGLE_API_BASE) that
// authorizes each call with the token source.
func NewClient(ctx context.Context, base string, ts oauth2.TokenSource) *Client {
	hc := oauth2.NewClient(ctx, ts)
	hc.Timeout = requestTimeout
	return &Client{base: base, http: hc, Sleep: time.Sleep}
}

// do is doMatch with no etag.
func (c *Client) do(ctx context.Context, method, path string, query url.Values, in, out any) error {
	return c.doMatch(ctx, method, path, "", query, in, out)
}

// doMatch sends one request and decodes the answer into out. With an etag,
// Google does the write only if the event still has it, else ErrChanged. It retries a 429
// once, after Retry-After or 1 s. A longer Retry-After than requestTimeout
// returns the 429, because the outbox has its own waits.
func (c *Client) doMatch(ctx context.Context, method, path, etag string, query url.Values, in, out any) error {
	var raw []byte
	if in != nil {
		var err error
		if raw, err = json.Marshal(in); err != nil {
			return err
		}
	}
	u := c.base + path
	if len(query) > 0 {
		u += "?" + query.Encode()
	}
	for attempt := 0; ; attempt++ {
		req, err := http.NewRequestWithContext(ctx, method, u, bytes.NewReader(raw)) // #nosec G704 -- the base URL comes from the config
		if err != nil {
			return err
		}
		if in != nil {
			req.Header.Set("Content-Type", "application/json")
		}
		if etag != "" {
			req.Header.Set("If-Match", etag)
		}
		resp, err := c.http.Do(req) // #nosec G704 -- the base URL comes from the config
		if err != nil {
			if errors.Is(err, ErrRevoked) {
				return ErrRevoked
			}
			return fmt.Errorf("google: %s %s: %w", method, path, err)
		}
		body, err := io.ReadAll(io.LimitReader(resp.Body, 10<<20))
		_ = resp.Body.Close()
		if err != nil {
			return fmt.Errorf("google: read answer: %w", err)
		}
		if resp.StatusCode == http.StatusTooManyRequests && attempt == 0 {
			wait := time.Second
			if s, err := strconv.Atoi(resp.Header.Get("Retry-After")); err == nil && s >= 0 {
				wait = time.Duration(s) * time.Second
			}
			if wait <= requestTimeout {
				c.Sleep(wait)
				continue
			}
		}
		if resp.StatusCode == http.StatusPreconditionFailed {
			return ErrChanged
		}
		if resp.StatusCode >= 300 {
			return apiError(resp.StatusCode, body)
		}
		if out != nil && len(body) > 0 {
			if err := json.Unmarshal(body, out); err != nil {
				return fmt.Errorf("google: decode answer: %w", err)
			}
		}
		return nil
	}
}

func apiError(status int, body []byte) error {
	var e struct {
		Error struct {
			Message string `json:"message"`
			Errors  []struct {
				Reason string `json:"reason"`
			} `json:"errors"`
		} `json:"error"`
	}
	_ = json.Unmarshal(body, &e)
	msg := e.Error.Message
	if msg == "" {
		msg = http.StatusText(status)
	}
	out := &APIError{Status: status, Message: msg}
	if len(e.Error.Errors) > 0 {
		out.Reason = e.Error.Errors[0].Reason
	}
	return out
}

// ListCalendars returns the calendar list of the user.
func (c *Client) ListCalendars(ctx context.Context) ([]Calendar, error) {
	var out struct {
		Items []Calendar `json:"items"`
	}
	if err := c.do(ctx, http.MethodGet, "/calendar/v3/users/me/calendarList", nil, nil, &out); err != nil {
		return nil, err
	}
	return out.Items, nil
}

// CreateCalendar makes a secondary calendar.
func (c *Client) CreateCalendar(ctx context.Context, summary, timeZone string) (Calendar, error) {
	in := map[string]string{"summary": summary}
	if timeZone != "" {
		in["timeZone"] = timeZone
	}
	var out Calendar
	err := c.do(ctx, http.MethodPost, "/calendar/v3/calendars", nil, in, &out)
	return out, err
}

// GetCalendar returns the calendar, or ErrNotFound.
func (c *Client) GetCalendar(ctx context.Context, id string) (Calendar, error) {
	var out Calendar
	err := c.do(ctx, http.MethodGet, "/calendar/v3/calendars/"+url.PathEscape(id), nil, nil, &out)
	if isStatus(err, http.StatusNotFound, http.StatusGone) {
		return out, ErrNotFound
	}
	return out, err
}

func isStatus(err error, statuses ...int) bool {
	var apiErr *APIError
	if !errors.As(err, &apiErr) {
		return false
	}
	for _, s := range statuses {
		if apiErr.Status == s {
			return true
		}
	}
	return false
}

func eventsPath(calendarID string) string {
	return "/calendar/v3/calendars/" + url.PathEscape(calendarID) + "/events"
}

// ListEvents returns the events of the calendar and the next sync token.
// With a sync token it returns only the changes, with deleted events as
// status "cancelled", and the time range is not used. It follows pageToken.
func (c *Client) ListEvents(ctx context.Context, calendarID, syncToken string, timeMin, timeMax time.Time) ([]Event, string, error) {
	// A read with a sync token needs the same parameters as the first read,
	// except the time range.
	q := url.Values{"singleEvents": {"true"}}
	if syncToken != "" {
		q.Set("syncToken", syncToken)
	} else {
		if !timeMin.IsZero() {
			q.Set("timeMin", timeMin.UTC().Format(time.RFC3339))
		}
		if !timeMax.IsZero() {
			q.Set("timeMax", timeMax.UTC().Format(time.RFC3339))
		}
	}
	if c.PageSize > 0 {
		q.Set("maxResults", strconv.Itoa(c.PageSize))
	}
	var events []Event
	for {
		var out struct {
			Items         []wireEvent `json:"items"`
			NextPageToken string      `json:"nextPageToken"`
			NextSyncToken string      `json:"nextSyncToken"`
		}
		err := c.do(ctx, http.MethodGet, eventsPath(calendarID), q, nil, &out)
		if isStatus(err, http.StatusGone) {
			return nil, "", ErrSyncTokenGone
		}
		if err != nil {
			return nil, "", err
		}
		for _, w := range out.Items {
			events = append(events, w.event())
		}
		if out.NextPageToken == "" {
			return events, out.NextSyncToken, nil
		}
		q.Set("pageToken", out.NextPageToken)
	}
}

// InsertEvent adds the event to the calendar.
func (c *Client) InsertEvent(ctx context.Context, calendarID string, e Event) (Event, error) {
	var out wireEvent
	if err := c.do(ctx, http.MethodPost, eventsPath(calendarID), nil, e.body(), &out); err != nil {
		return Event{}, err
	}
	return out.event(), nil
}

// GetEvent returns the event. A deleted event can have the status
// "cancelled" or give ErrNotFound.
func (c *Client) GetEvent(ctx context.Context, calendarID, eventID string) (Event, error) {
	var out wireEvent
	err := c.do(ctx, http.MethodGet, eventsPath(calendarID)+"/"+url.PathEscape(eventID), nil, nil, &out)
	if isStatus(err, http.StatusNotFound, http.StatusGone) {
		return Event{}, ErrNotFound
	}
	if err != nil {
		return Event{}, err
	}
	return out.event(), nil
}

// PatchEvent writes the app fields of e to the event. A gone event gives
// ErrNotFound. With an etag, a changed event gives ErrChanged.
func (c *Client) PatchEvent(ctx context.Context, calendarID, eventID, etag string, e Event) (Event, error) {
	var out wireEvent
	err := c.doMatch(ctx, http.MethodPatch, eventsPath(calendarID)+"/"+url.PathEscape(eventID), etag, nil, e.body(), &out)
	if isStatus(err, http.StatusNotFound, http.StatusGone) {
		return Event{}, ErrNotFound
	}
	if err != nil {
		return Event{}, err
	}
	return out.event(), nil
}

// DeleteEvent deletes the event. An event that is already gone is not an
// error. With an etag, a changed event gives ErrChanged.
func (c *Client) DeleteEvent(ctx context.Context, calendarID, eventID, etag string) error {
	err := c.doMatch(ctx, http.MethodDelete, eventsPath(calendarID)+"/"+url.PathEscape(eventID), etag, nil, nil, nil)
	if isStatus(err, http.StatusNotFound, http.StatusGone) {
		return nil
	}
	return err
}

// FindTaskEvent returns the event of the task in the calendar, or
// ErrNotFound. It leaves out cancelled events.
func (c *Client) FindTaskEvent(ctx context.Context, calendarID, taskID string) (Event, error) {
	q := url.Values{"privateExtendedProperty": {TaskPropKey + "=" + taskID}}
	var out struct {
		Items []wireEvent `json:"items"`
	}
	if err := c.do(ctx, http.MethodGet, eventsPath(calendarID), q, nil, &out); err != nil {
		return Event{}, err
	}
	for _, w := range out.Items {
		if w.Status != "cancelled" {
			return w.event(), nil
		}
	}
	return Event{}, ErrNotFound
}
