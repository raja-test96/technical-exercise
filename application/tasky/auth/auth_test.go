package auth

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
)

func TestGenerateAndValidateJWT(t *testing.T) {
	SECRET_KEY = "unit-test-key"
	tokenString, err, exp := GenerateJWT("user-123")
	if err != nil {
		t.Fatalf("GenerateJWT returned error: %v", err)
	}
	if exp.IsZero() {
		t.Fatal("expected a non-zero expiry")
	}
	tkn, err := ValidateJWT(tokenString)
	if err != nil || !tkn.Valid {
		t.Fatalf("expected valid token, got valid=%v err=%v", tkn.Valid, err)
	}
	if c, ok := tkn.Claims.(*Claims); !ok || c.Username != "user-123" {
		t.Fatalf("unexpected claims: %#v", tkn.Claims)
	}
}

func TestValidateJWTRejectsWrongKey(t *testing.T) {
	SECRET_KEY = "key-a"
	tokenString, _, _ := GenerateJWT("user-123")
	SECRET_KEY = "key-b"
	if tkn, err := ValidateJWT(tokenString); err == nil || tkn.Valid {
		t.Fatal("token signed with another key must be rejected")
	}
}

func TestValidateJWTMalformedDoesNotPanic(t *testing.T) {
	SECRET_KEY = "unit-test-key"
	if _, err := ValidateJWT("not-a-jwt"); err == nil {
		t.Fatal("malformed token must return an error")
	}
}

func TestValidateSession(t *testing.T) {
	gin.SetMode(gin.TestMode)
	SECRET_KEY = "unit-test-key"
	good, _, _ := GenerateJWT("user-123")

	cases := []struct {
		name   string
		cookie string
		want   bool
		status int
	}{
		{"no cookie", "", false, http.StatusUnauthorized},
		{"malformed cookie", "garbage", false, http.StatusInternalServerError},
		{"valid cookie", good, true, http.StatusOK},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			w := httptest.NewRecorder()
			c, _ := gin.CreateTestContext(w)
			req := httptest.NewRequest(http.MethodGet, "/", nil)
			if tc.cookie != "" {
				req.AddCookie(&http.Cookie{Name: "token", Value: tc.cookie})
			}
			c.Request = req
			if got := ValidateSession(c); got != tc.want {
				t.Fatalf("ValidateSession = %v, want %v", got, tc.want)
			}
			if w.Code != tc.status {
				t.Fatalf("status = %d, want %d", w.Code, tc.status)
			}
		})
	}
}
