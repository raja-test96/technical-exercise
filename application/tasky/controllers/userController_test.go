package controller

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
)

func TestHashAndVerifyPassword(t *testing.T) {
	hash := HashPassword("correct horse")
	if hash == "correct horse" {
		t.Fatal("password must not be stored in clear text")
	}
	if ok, _ := VerifyPassword("correct horse", hash); !ok {
		t.Fatal("correct password must verify")
	}
	if ok, _ := VerifyPassword("wrong", hash); ok {
		t.Fatal("wrong password must not verify")
	}
}

// Protected todo routes must reject requests without a session cookie
// before touching MongoDB.
func TestTodoRoutesRequireSession(t *testing.T) {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.GET("/todos/:userid", GetTodos)
	r.POST("/todo/:userid", AddTodo)
	r.DELETE("/todo/:userid/:id", DeleteTodo)
	r.DELETE("/todos/:userid", ClearAll)

	for _, rt := range []struct{ method, path string }{
		{http.MethodGet, "/todos/u1"},
		{http.MethodPost, "/todo/u1"},
		{http.MethodDelete, "/todo/u1/abc"},
		{http.MethodDelete, "/todos/u1"},
	} {
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest(rt.method, rt.path, nil))
		if w.Code != http.StatusUnauthorized {
			t.Errorf("%s %s: status %d, want 401", rt.method, rt.path, w.Code)
		}
	}
}
