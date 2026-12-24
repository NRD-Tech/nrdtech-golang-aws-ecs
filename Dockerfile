# Stage 1: Build the Go binary
FROM golang:1.27.5 AS builder

# Set default build argument for architecture
ARG TARGETARCH=amd64

# Set environment variables for static linking and x86_64 architecture
ENV CGO_ENABLED=0 GOOS=linux GOARCH=$TARGETARCH

WORKDIR /app

# Copy Go modules manifests and download dependencies
COPY go.mod go.sum ./
RUN go mod download

# Copy the source code
COPY . .

# Build a statically linked binary
RUN go build -ldflags="-s -w" -o /main ./cmd/app/main.go

# Stage 2: Create a minimal runtime image
FROM alpine:3.25

RUN apk --no-cache upgrade && \
    apk --no-cache add ca-certificates && \
    addgroup -S app && adduser -S -G app app

COPY --from=builder /main /main
RUN chown app:app /main

USER app

EXPOSE 8080
ENTRYPOINT ["/main"]
