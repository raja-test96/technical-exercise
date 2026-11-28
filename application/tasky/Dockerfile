# syntax=docker/dockerfile:1

############################
# Stage 1: build the binary
############################
FROM golang:1.27-alpine AS build
WORKDIR /src
# Download modules first so this layer is cached between source changes.
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 GOOS=linux GOARCH=amd64 \
    go build -trimpath -ldflags="-s -w" -o /out/tasky .

############################
# Stage 2 (optional target): unit tests + vet
#   docker build --target test .
# -structtag=false: models.go uses tab-separated struct tags (upstream quirk the
# data layout depends on), which vet would otherwise flag.
############################
FROM build AS test
ENV MONGODB_URI=mongodb://127.0.0.1:27017 SECRET_KEY=unit-test-key
RUN go vet -structtag=false ./... && CGO_ENABLED=0 go test -count=1 ./...

############################
# Stage 3: minimal runtime image
############################
FROM alpine:3.24 AS release

# Build metadata written into wizexercise.txt (required by the exercise).
ARG WIZ_NAME="Raja"
ARG GIT_SHA="unknown"
ARG BUILD_DATE="unknown"

# Patch OS packages and create an unprivileged user.
RUN apk upgrade --no-cache \
 && addgroup -S -g 10001 tasky \
 && adduser -S -D -H -u 10001 -G tasky tasky

WORKDIR /app
COPY --from=build /out/tasky ./tasky
COPY --from=build /src/assets ./assets

# wizexercise.txt is generated during the image build, so it is baked into an image layer.
RUN printf '%s\n' \
      "Name: ${WIZ_NAME}" \
      "Exercise: Wiz Technical Exercise v4" \
      "Application: Tasky (Go + MongoDB) on Amazon EKS" \
      "Git commit: ${GIT_SHA}" \
      "Image build date (UTC): ${BUILD_DATE}" \
      > /app/wizexercise.txt \
 && chmod 0444 /app/wizexercise.txt

ENV GIN_MODE=release
USER 10001:10001
EXPOSE 8080
ENTRYPOINT ["/app/tasky"]
