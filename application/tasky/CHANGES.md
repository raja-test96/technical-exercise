# Changes to upstream Tasky for the Wiz exercise

Functionality is unchanged. Every change is either required by the exercise or fixes a defect
found while building the pipeline.

| Change | File | Why |
|---|---|---|
| Multi-stage Dockerfile: Go 1.27 builder, Alpine 3.24 runtime, non-root UID 10001, `apk upgrade`, `test` target | `Dockerfile` | Original used Go 1.19 and Alpine 3.17.0 (EOL): **2 CRITICAL / 90 HIGH** Trivy findings → **0** |
| `wizexercise.txt` generated at build time (name + commit + build date) | `Dockerfile` | Exercise requirement |
| `dgrijalva/jwt-go` → `golang-jwt/jwt/v4` (drop-in fork) | `auth/auth.go`, `go.mod` | Unmaintained; CVE-2020-26160 |
| Dependency upgrades (gin 1.12, mongo-driver 1.17, x/crypto, x/net, x/text, klauspost/compress, quic-go) | `go.mod`, `go.sum` | govulncheck: **14 reachable vulnerabilities → 0** |
| Mask the password when logging the MongoDB URI | `database/database.go` | Original printed the full `MONGODB_URI` (incl. password) to stdout = pod logs |
| Refuse to start without `SECRET_KEY` | `main.go` | An empty HS256 key lets anyone forge session tokens |
| Re-read `SECRET_KEY` after `.env` is loaded | `main.go` | Package init order read it before `godotenv.Overload()` |
| Guard nil token in `ValidateJWT`; return after 500 in `ValidateSession`; `errors.Is` for signature errors | `auth/auth.go` | Malformed cookie caused a nil-pointer panic; double response write |
| `defer cancel()` immediately after `context.WithTimeout` | `controllers/todoController.go` | `go vet` lostcancel: contexts leaked on early returns |
| `gofmt` | all `.go` | Lets CI enforce formatting |
| Unit tests | `*_test.go` | None existed; cover JWT, session validation, password hashing, auth on todo routes, URI redaction |
| Removed upstream GHCR workflow | `.github/` | Replaced by the repo-level ECR pipeline |

## Known application weaknesses deliberately left in place (documented, not part of W1–W6)

- **IDOR**: todo handlers validate the JWT but never check that `:userid` matches the token's user;
  `GET /todo/:id` has no session check at all.
- Cookies are set without `HttpOnly`, `Secure`, `SameSite`.
- `GetTodo` writes a 500 and then a 200 on lookup errors.
- Struct tags in `models/models.go` use tabs, so the `bson` tags are ignored and fields are stored as
  `name`/`status`/`userid`. Fixing the tags would change the stored schema, so it is left as is
  (`go vet -structtag=false`).
