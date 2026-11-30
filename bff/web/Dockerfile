# syntax=docker/dockerfile:1

FROM golang:1.23-alpine AS builder

WORKDIR /app
RUN apk add --no-cache git ca-certificates

COPY go.mod ./
COPY . .

RUN go mod tidy && \
    CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /app/web-bff .

FROM alpine:3.20

RUN apk add --no-cache ca-certificates wget && \
    adduser -D -H appuser

WORKDIR /app
COPY --from=builder /app/web-bff /app/web-bff

USER appuser

EXPOSE 8081

HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --retries=5 \
    CMD wget -qO- http://127.0.0.1:8081/api/health || exit 1

ENTRYPOINT ["/app/web-bff"]
