// Package fake is a fake Google OAuth and Calendar server for the tests and
// the e2e stack. It keeps all data in memory and serves only the parts of the
// API that the api uses, plus control endpoints under /_fake/.
package fake

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
)

// EventTime is the start or the end of an event: a date for an all-day
// event, or a dateTime with a time zone.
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
	Overrides  []Reminder `json:"overrides,omitempty"`
}

// ExtendedProperties holds the private properties of an event.
type ExtendedProperties struct {
	Private map[string]string `json:"private,omitempty"`
}

// Event is a Calendar API event.
type Event struct {
	ID                 string              `json:"id"`
	Status             string              `json:"status"`
	Summary            string              `json:"summary,omitempty"`
	Description        string              `json:"description,omitempty"`
	Location           string              `json:"location,omitempty"`
	Start              *EventTime          `json:"start,omitempty"`
	End                *EventTime          `json:"end,omitempty"`
	Updated            string              `json:"updated"`
	Etag               string              `json:"etag"`
	Reminders          *Reminders          `json:"reminders,omitempty"`
	ExtendedProperties *ExtendedProperties `json:"extendedProperties,omitempty"`
}

// Calendar is an entry of the calendar list.
type Calendar struct {
	ID              string `json:"id"`
	Summary         string `json:"summary"`
	BackgroundColor string `json:"backgroundColor,omitempty"`
	Primary         bool   `json:"primary,omitempty"`
	AccessRole      string `json:"accessRole"`
}

// Options configure the fake.
type Options struct {
	// Now is the clock of the "updated" values. The default is time.Now.
	Now func() time.Time
	// PublicBase resolves a relative redirect_uri. The e2e stack sets it to
	// the host URL of the fake.
	PublicBase string
}

type storedEvent struct {
	Event
	seq int64
}

type calendar struct {
	Calendar
	events map[string]*storedEvent
}

type account struct {
	name      string
	calendars []*calendar
}

func (a *account) calendar(id string) *calendar {
	for _, c := range a.calendars {
		if c.ID == id {
			return c
		}
	}
	return nil
}

// Server is the fake. It implements http.Handler.
type Server struct {
	opts Options
	mux  *http.ServeMux

	mu           sync.Mutex
	accounts     map[string]*account
	codes        map[string]string // auth code to account
	refresh      map[string]string // refresh token to account
	revoked      map[string]bool   // revoked refresh tokens
	access       map[string]string // access token to account
	seq          int64             // change counter, also the etag counter
	epoch        int               // sync tokens of an older epoch are expired
	failLeft     int
	failStatus   int
	failReason   string
	loseInserts  int
	losePatches  int
	accountOrder []string
}

// New returns a fake with no accounts. An account gets the calendars
// "primary" (Personal) and "work" (Work) at its first sign-in.
func New(opts Options) *Server {
	if opts.Now == nil {
		opts.Now = time.Now
	}
	s := &Server{
		opts:     opts,
		mux:      http.NewServeMux(),
		accounts: map[string]*account{},
		codes:    map[string]string{},
		refresh:  map[string]string{},
		revoked:  map[string]bool{},
		access:   map[string]string{},
	}
	s.mux.HandleFunc("GET /o/oauth2/v2/auth", s.auth)
	s.mux.HandleFunc("POST /token", s.token)

	s.mux.Handle("GET /calendar/v3/users/me/calendarList", s.api(s.calendarList))
	s.mux.Handle("POST /calendar/v3/calendars", s.api(s.insertCalendar))
	s.mux.Handle("GET /calendar/v3/calendars/{cid}", s.api(s.getCalendar))
	s.mux.Handle("GET /calendar/v3/calendars/{cid}/events", s.api(s.listEvents))
	s.mux.Handle("POST /calendar/v3/calendars/{cid}/events", s.api(s.insertEvent))
	s.mux.Handle("GET /calendar/v3/calendars/{cid}/events/{eid}", s.api(s.getEvent))
	s.mux.Handle("PATCH /calendar/v3/calendars/{cid}/events/{eid}", s.api(s.patchEvent))
	s.mux.Handle("DELETE /calendar/v3/calendars/{cid}/events/{eid}", s.api(s.deleteEvent))

	s.mux.HandleFunc("GET /_fake/events/{cid}", s.fakeListEvents)
	s.mux.HandleFunc("POST /_fake/events/{cid}/{eid}", s.fakePatchEvent)
	s.mux.HandleFunc("DELETE /_fake/events/{cid}/{eid}", s.fakeDeleteEvent)
	s.mux.HandleFunc("POST /_fake/revoke/{token}", s.fakeRevoke)
	s.mux.HandleFunc("POST /_fake/revoke-all", s.fakeRevokeAll)
	s.mux.HandleFunc("POST /_fake/expire-tokens", s.fakeExpireTokens)
	s.mux.HandleFunc("POST /_fake/fail/{n}", s.fakeFail)
	s.mux.HandleFunc("POST /_fake/lose-insert/{n}", s.fakeLoseInsert)
	s.mux.HandleFunc("POST /_fake/lose-patch/{n}", s.fakeLosePatch)
	return s
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) { s.mux.ServeHTTP(w, r) }

func randomID() string {
	b := make([]byte, 12)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func apiError(w http.ResponseWriter, status int, msg string) {
	writeJSON(w, status, map[string]any{"error": map[string]any{"code": status, "message": msg}})
}

// accountLocked returns the account with the name and makes it at the first use.
func (s *Server) accountLocked(name string) *account {
	if a, ok := s.accounts[name]; ok {
		return a
	}
	a := &account{name: name, calendars: []*calendar{
		{Calendar: Calendar{ID: "primary", Summary: "Personal", BackgroundColor: "#2E7D32", Primary: true, AccessRole: "owner"}, events: map[string]*storedEvent{}},
		{Calendar: Calendar{ID: "work", Summary: "Work", BackgroundColor: "#1D4F9A", AccessRole: "owner"}, events: map[string]*storedEvent{}},
	}}
	s.accounts[name] = a
	s.accountOrder = append(s.accountOrder, name)
	return a
}

// auth signs in at once. The account is the login_hint, or "default".
func (s *Server) auth(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	redirect, err := url.Parse(q.Get("redirect_uri"))
	if err != nil || q.Get("redirect_uri") == "" {
		http.Error(w, "redirect_uri is required", http.StatusBadRequest)
		return
	}
	if !redirect.IsAbs() && s.opts.PublicBase != "" {
		base, err := url.Parse(s.opts.PublicBase)
		if err == nil {
			redirect = base.ResolveReference(redirect)
		}
	}
	name := q.Get("login_hint")
	if name == "" {
		name = "default"
	}
	code := "code-" + randomID()
	s.mu.Lock()
	s.accountLocked(name)
	s.codes[code] = name
	s.mu.Unlock()

	rq := redirect.Query()
	rq.Set("code", code)
	rq.Set("state", q.Get("state"))
	redirect.RawQuery = rq.Encode()
	http.Redirect(w, r, redirect.String(), http.StatusFound) // #nosec G710 -- the fake sends the browser back to the client redirect_uri
}

func (s *Server) token(w http.ResponseWriter, r *http.Request) {
	if err := r.ParseForm(); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_request"})
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	switch r.PostForm.Get("grant_type") {
	case "authorization_code":
		name, ok := s.codes[r.PostForm.Get("code")]
		if !ok {
			writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_grant"})
			return
		}
		delete(s.codes, r.PostForm.Get("code"))
		refresh := "refresh-" + randomID()
		s.refresh[refresh] = name
		access := "access-" + randomID()
		s.access[access] = name
		writeJSON(w, http.StatusOK, map[string]any{
			"access_token": access, "refresh_token": refresh, "token_type": "Bearer", "expires_in": 3600,
			"scope": r.PostForm.Get("scope"),
		})
	case "refresh_token":
		token := r.PostForm.Get("refresh_token")
		name, ok := s.refresh[token]
		if !ok || s.revoked[token] {
			writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_grant", "error_description": "Token has been expired or revoked."})
			return
		}
		access := "access-" + randomID()
		s.access[access] = name
		writeJSON(w, http.StatusOK, map[string]any{"access_token": access, "token_type": "Bearer", "expires_in": 3600})
	default:
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "unsupported_grant_type"})
	}
}

type apiFunc func(w http.ResponseWriter, r *http.Request, a *account)

// api checks the access token, applies a pending failure and holds the lock.
func (s *Server) api(fn apiFunc) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		s.mu.Lock()
		defer s.mu.Unlock()
		if s.failLeft > 0 {
			s.failLeft--
			if s.failStatus == http.StatusTooManyRequests {
				w.Header().Set("Retry-After", "0")
			}
			if s.failReason != "" {
				writeJSON(w, s.failStatus, map[string]any{"error": map[string]any{"code": s.failStatus, "message": "fake failure",
					"errors": []map[string]string{{"reason": s.failReason, "message": "fake failure"}}}})
				return
			}
			apiError(w, s.failStatus, "fake failure")
			return
		}
		token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		name, known := s.access[token]
		if !ok || !known {
			apiError(w, http.StatusUnauthorized, "invalid credentials")
			return
		}
		fn(w, r, s.accounts[name])
	})
}

func (s *Server) calendarList(w http.ResponseWriter, _ *http.Request, a *account) {
	items := make([]Calendar, 0, len(a.calendars))
	for _, c := range a.calendars {
		items = append(items, c.Calendar)
	}
	writeJSON(w, http.StatusOK, map[string]any{"kind": "calendar#calendarList", "items": items})
}

func (s *Server) insertCalendar(w http.ResponseWriter, r *http.Request, a *account) {
	var body struct {
		Summary  string `json:"summary"`
		TimeZone string `json:"timeZone"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil || body.Summary == "" {
		apiError(w, http.StatusBadRequest, "summary is required")
		return
	}
	c := &calendar{Calendar: Calendar{ID: randomID() + "@group.calendar.google.com", Summary: body.Summary, AccessRole: "owner"},
		events: map[string]*storedEvent{}}
	a.calendars = append(a.calendars, c)
	writeJSON(w, http.StatusOK, map[string]any{"id": c.ID, "summary": c.Summary, "timeZone": body.TimeZone})
}

func (s *Server) getCalendar(w http.ResponseWriter, r *http.Request, a *account) {
	c := a.calendar(r.PathValue("cid"))
	if c == nil {
		apiError(w, http.StatusNotFound, "Not Found")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"id": c.ID, "summary": c.Summary})
}

// syncToken encodes the epoch and the change counter.
func (s *Server) syncTokenLocked() string {
	return fmt.Sprintf("e%d-%d", s.epoch, s.seq)
}

func (s *Server) parseSyncToken(token string) (int64, bool) {
	var epoch int
	var seq int64
	if _, err := fmt.Sscanf(token, "e%d-%d", &epoch, &seq); err != nil || epoch != s.epoch {
		return 0, false
	}
	return seq, true
}

func parseEventTime(t *EventTime) (time.Time, bool) {
	if t == nil {
		return time.Time{}, false
	}
	if t.DateTime != "" {
		v, err := time.Parse(time.RFC3339, t.DateTime)
		return v, err == nil
	}
	v, err := time.Parse(time.DateOnly, t.Date)
	return v, err == nil
}

func (s *Server) listEvents(w http.ResponseWriter, r *http.Request, a *account) {
	c := a.calendar(r.PathValue("cid"))
	if c == nil {
		apiError(w, http.StatusNotFound, "Not Found")
		return
	}
	q := r.URL.Query()
	var since int64 = -1
	if tok := q.Get("syncToken"); tok != "" {
		seq, ok := s.parseSyncToken(tok)
		if !ok {
			apiError(w, http.StatusGone, "Sync token is no longer valid, a full sync is required.")
			return
		}
		since = seq
	}
	propKey, propValue, hasProp := strings.Cut(q.Get("privateExtendedProperty"), "=")
	var timeMin, timeMax time.Time
	if since < 0 {
		timeMin, _ = time.Parse(time.RFC3339, q.Get("timeMin"))
		timeMax, _ = time.Parse(time.RFC3339, q.Get("timeMax"))
	}

	var items []*storedEvent
	for _, e := range c.events {
		if hasProp && (e.ExtendedProperties == nil || e.ExtendedProperties.Private[propKey] != propValue) {
			continue
		}
		switch {
		case since >= 0:
			if e.seq <= since {
				continue
			}
		case e.Status == "cancelled" && q.Get("showDeleted") != "true":
			continue
		default:
			start, okStart := parseEventTime(e.Start)
			end, okEnd := parseEventTime(e.End)
			if okEnd && !timeMin.IsZero() && !end.After(timeMin) {
				continue
			}
			if okStart && !timeMax.IsZero() && !start.Before(timeMax) {
				continue
			}
		}
		items = append(items, e)
	}
	slices.SortFunc(items, func(x, y *storedEvent) int { return int(x.seq - y.seq) })

	pageSize := 250
	if v, err := strconv.Atoi(q.Get("maxResults")); err == nil && v > 0 {
		pageSize = v
	}
	offset, _ := strconv.Atoi(q.Get("pageToken"))
	offset = min(max(offset, 0), len(items))
	end := min(offset+pageSize, len(items))
	page := make([]Event, 0, end-offset)
	for _, e := range items[offset:end] {
		page = append(page, e.Event)
	}
	resp := map[string]any{"kind": "calendar#events", "items": page}
	if end < len(items) {
		resp["nextPageToken"] = strconv.Itoa(end)
	} else {
		resp["nextSyncToken"] = s.syncTokenLocked()
	}
	writeJSON(w, http.StatusOK, resp)
}

// touchLocked gives the event a new etag, updated time and change number.
func (s *Server) touchLocked(e *storedEvent) {
	s.seq++
	e.seq = s.seq
	e.Etag = fmt.Sprintf(`"%d"`, s.seq)
	e.Updated = s.opts.Now().UTC().Format(time.RFC3339Nano)
}

func (s *Server) insertEvent(w http.ResponseWriter, r *http.Request, a *account) {
	c := a.calendar(r.PathValue("cid"))
	if c == nil {
		apiError(w, http.StatusNotFound, "Not Found")
		return
	}
	var ev Event
	if err := json.NewDecoder(r.Body).Decode(&ev); err != nil {
		apiError(w, http.StatusBadRequest, "invalid event: "+err.Error())
		return
	}
	if ev.Start == nil || ev.End == nil {
		apiError(w, http.StatusBadRequest, "Missing time.")
		return
	}
	if ev.ID == "" {
		ev.ID = randomID()
	}
	ev.Status = "confirmed"
	e := &storedEvent{Event: ev}
	s.touchLocked(e)
	c.events[ev.ID] = e
	if s.loseInserts > 0 {
		s.loseInserts--
		apiError(w, http.StatusServiceUnavailable, "fake lost answer")
		return
	}
	writeJSON(w, http.StatusOK, e.Event)
}

func (s *Server) findLocked(a *account, cid, eid string) (*storedEvent, int) {
	c := a.calendar(cid)
	if c == nil {
		return nil, http.StatusNotFound
	}
	e, ok := c.events[eid]
	if !ok {
		return nil, http.StatusNotFound
	}
	if e.Status == "cancelled" {
		return e, http.StatusGone
	}
	return e, http.StatusOK
}

func (s *Server) getEvent(w http.ResponseWriter, r *http.Request, a *account) {
	e, status := s.findLocked(a, r.PathValue("cid"), r.PathValue("eid"))
	if e == nil {
		apiError(w, status, "Not Found")
		return
	}
	writeJSON(w, http.StatusOK, e.Event)
}

// mergeFields sets the fields of the patch object on the stored object, as
// Google does for a nested object in a patch.
func mergeFields(stored, patch json.RawMessage) (json.RawMessage, error) {
	var s, p map[string]json.RawMessage
	if err := json.Unmarshal(patch, &p); err != nil || p == nil {
		return patch, err
	}
	if len(stored) == 0 {
		return patch, nil
	}
	if err := json.Unmarshal(stored, &s); err != nil {
		return nil, err
	}
	if s == nil {
		return patch, nil
	}
	for k, v := range p {
		s[k] = v
	}
	return json.Marshal(s)
}

// patchLocked merges the top-level fields of patch into the event. It merges
// the fields of reminders one at a time.
func (s *Server) patchLocked(e *storedEvent, patch map[string]json.RawMessage) error {
	raw, err := json.Marshal(e.Event)
	if err != nil {
		return err
	}
	var merged map[string]json.RawMessage
	if err := json.Unmarshal(raw, &merged); err != nil {
		return err
	}
	for k, v := range patch {
		switch k {
		case "id", "etag", "updated", "status":
			continue
		case "reminders":
			v, err = mergeFields(merged[k], v)
			if err != nil {
				return err
			}
		}
		merged[k] = v
	}
	raw, err = json.Marshal(merged)
	if err != nil {
		return err
	}
	var ev Event
	if err := json.Unmarshal(raw, &ev); err != nil {
		return err
	}
	e.Event = ev
	s.touchLocked(e)
	return nil
}

func (s *Server) patchEvent(w http.ResponseWriter, r *http.Request, a *account) {
	e, status := s.findLocked(a, r.PathValue("cid"), r.PathValue("eid"))
	if status != http.StatusOK {
		apiError(w, status, "Not Found")
		return
	}
	if !matches(r, e) {
		apiError(w, http.StatusPreconditionFailed, "Precondition Failed")
		return
	}
	var patch map[string]json.RawMessage
	if err := json.NewDecoder(r.Body).Decode(&patch); err != nil {
		apiError(w, http.StatusBadRequest, "invalid patch: "+err.Error())
		return
	}
	if err := s.patchLocked(e, patch); err != nil {
		apiError(w, http.StatusBadRequest, "invalid patch: "+err.Error())
		return
	}
	if s.losePatches > 0 {
		s.losePatches--
		apiError(w, http.StatusServiceUnavailable, "fake lost answer")
		return
	}
	writeJSON(w, http.StatusOK, e.Event)
}

// matches checks the If-Match header against the etag of the event.
func matches(r *http.Request, e *storedEvent) bool {
	etag := r.Header.Get("If-Match")
	return etag == "" || etag == "*" || etag == e.Etag
}

func (s *Server) deleteEvent(w http.ResponseWriter, r *http.Request, a *account) {
	e, status := s.findLocked(a, r.PathValue("cid"), r.PathValue("eid"))
	if status != http.StatusOK {
		apiError(w, status, "Resource has been deleted")
		return
	}
	if !matches(r, e) {
		apiError(w, http.StatusPreconditionFailed, "Precondition Failed")
		return
	}
	e.Status = "cancelled"
	s.touchLocked(e)
	w.WriteHeader(http.StatusNoContent)
}

// fakeFindLocked returns the event with the id in each account that
// has the calendar. The control endpoints act like the user in Google.
func (s *Server) fakeFindLocked(cid, eid string) []*storedEvent {
	var out []*storedEvent
	for _, name := range s.accountOrder {
		if c := s.accounts[name].calendar(cid); c != nil {
			if e, ok := c.events[eid]; ok && e.Status != "cancelled" {
				out = append(out, e)
			}
		}
	}
	return out
}

// fakeListEvents returns the events of the calendar id in all accounts,
// with no auth. Cancelled events are left out.
func (s *Server) fakeListEvents(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	defer s.mu.Unlock()
	items := []Event{}
	for _, name := range s.accountOrder {
		c := s.accounts[name].calendar(r.PathValue("cid"))
		if c == nil {
			continue
		}
		for _, e := range c.events {
			if e.Status != "cancelled" {
				items = append(items, e.Event)
			}
		}
	}
	slices.SortFunc(items, func(x, y Event) int { return strings.Compare(x.Etag, y.Etag) })
	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}

func (s *Server) fakePatchEvent(w http.ResponseWriter, r *http.Request) {
	var patch map[string]json.RawMessage
	if err := json.NewDecoder(r.Body).Decode(&patch); err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	found := s.fakeFindLocked(r.PathValue("cid"), r.PathValue("eid"))
	if len(found) == 0 {
		http.NotFound(w, r)
		return
	}
	for _, e := range found {
		if err := s.patchLocked(e, patch); err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
	}
	writeJSON(w, http.StatusOK, found[0].Event)
}

func (s *Server) fakeDeleteEvent(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	defer s.mu.Unlock()
	found := s.fakeFindLocked(r.PathValue("cid"), r.PathValue("eid"))
	if len(found) == 0 {
		http.NotFound(w, r)
		return
	}
	for _, e := range found {
		e.Status = "cancelled"
		s.touchLocked(e)
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) fakeRevoke(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.revoked[r.PathValue("token")] = true
	w.WriteHeader(http.StatusNoContent)
}

// fakeRevokeAll revokes every refresh token and drops every access token, as
// when the user removes the app access in the Google account.
func (s *Server) fakeRevokeAll(w http.ResponseWriter, _ *http.Request) {
	s.mu.Lock()
	defer s.mu.Unlock()
	for token := range s.refresh {
		s.revoked[token] = true
	}
	clear(s.access)
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) fakeExpireTokens(w http.ResponseWriter, _ *http.Request) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.epoch++
	w.WriteHeader(http.StatusNoContent)
}

// fakeFail makes the next n API calls fail with 429, or with the status in
// the query parameter "status". The query parameter "reason" adds
// error.errors[0].reason to the answer, as the Calendar API does.
func (s *Server) fakeFail(w http.ResponseWriter, r *http.Request) {
	n, err := strconv.Atoi(r.PathValue("n"))
	if err != nil || n < 0 {
		http.Error(w, "n must be a number", http.StatusBadRequest)
		return
	}
	status := http.StatusTooManyRequests
	if v := r.URL.Query().Get("status"); v != "" {
		if status, err = strconv.Atoi(v); err != nil || status < 400 || status > 599 {
			http.Error(w, "status must be 4xx or 5xx", http.StatusBadRequest)
			return
		}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.failLeft, s.failStatus, s.failReason = n, status, r.URL.Query().Get("reason")
	w.WriteHeader(http.StatusNoContent)
}

// fakeLosePatch makes the next n event patches change the event and answer
// 503.
func (s *Server) fakeLosePatch(w http.ResponseWriter, r *http.Request) {
	n, err := strconv.Atoi(r.PathValue("n"))
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.losePatches = n
	w.WriteHeader(http.StatusNoContent)
}

// fakeLoseInsert makes the next n event inserts store the event and answer
// 503, as when the answer is lost on the way back.
func (s *Server) fakeLoseInsert(w http.ResponseWriter, r *http.Request) {
	n, err := strconv.Atoi(r.PathValue("n"))
	if err != nil || n < 0 {
		http.Error(w, "n must be a number", http.StatusBadRequest)
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.loseInserts = n
	w.WriteHeader(http.StatusNoContent)
}
