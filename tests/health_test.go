package tests

import (
	"net/http"
	"os"
	"testing"
)

const localURL = "http://localhost:8888"

func TestHealthEndpoint(t *testing.T) {
	serviceURL := os.Getenv("SERVICE_URL")
	if serviceURL == "" {
		serviceURL = localURL
	}

	tests := []struct {
		name   string
		path   string
		status int
	}{
		{
			name:   "Health check returns 200",
			path:   "/health",
			status: http.StatusOK,
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			res, err := http.Get(serviceURL + tt.path) //nolint:gosec // no SSRF problem
			if err != nil {
				t.Fatalf("request failed: %v", err)
			}

			if got, want := res.StatusCode, tt.status; got != want {
				t.Errorf("unexpected status code: got %d, want %d", got, want)
			}
		})
	}
}
