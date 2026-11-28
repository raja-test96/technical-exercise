package database

import (
	"strings"
	"testing"
)

// Package init calls CreateMongoClient; the driver connects lazily, so tests only
// need MONGODB_URI to be a syntactically valid URI (set in the Dockerfile test stage / CI).

func TestRedactURIHidesPassword(t *testing.T) {
	got := RedactURI("mongodb://tasky:S3cretPass@10.0.1.10:27017/go-mongodb?authSource=admin")
	if strings.Contains(got, "S3cretPass") {
		t.Fatalf("password leaked in %q", got)
	}
	if !strings.Contains(got, "tasky") || !strings.Contains(got, "10.0.1.10:27017") {
		t.Fatalf("expected user and host to remain visible, got %q", got)
	}
}

func TestRedactURIUnparseable(t *testing.T) {
	if got := RedactURI("mongodb://u:p@h1:bad port"); strings.Contains(got, "p@") {
		t.Fatalf("unparseable URI must not be echoed, got %q", got)
	}
}
