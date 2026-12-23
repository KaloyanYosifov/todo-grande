package google

import "time"

// SetRequestTimeout sets the time limit of a request and returns a function
// that restores it.
func SetRequestTimeout(d time.Duration) func() {
	old := requestTimeout
	requestTimeout = d
	return func() { requestTimeout = old }
}
