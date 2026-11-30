# syntax=docker/dockerfile:1

FROM golang:1.23-alpine AS builder

WORKDIR /app
RUN apk add --no-cache ca-certificates

COPY go.mod ./
COPY . .

RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /app/mobile-bff .

FROM alpine:3.20

RUN apk add --no-cache ca-certificates wget && \
    adduser -D -H appuser

WORKDIR /app
COPY --from=builder /app/mobile-bff /app/mobile-bff

USER appuser

EXPOSE 8082

HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --retries=5 \
    CMD wget -qO- http://127.0.0.1:8082/api/health || exit 1

ENTRYPOINT ["/app/mobile-bff"]
