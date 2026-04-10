# syntax=docker/dockerfile:1

ARG go_version=invalid
ARG registry=docker.io
FROM --platform=$BUILDPLATFORM $registry/golang:$go_version-alpine AS base

RUN apk update && \
    apk --no-cache add ca-certificates curl git tzdata

ARG TARGETOS
ARG TARGETARCH
ENV CGO_ENABLED=0
ENV GOOS=$TARGETOS
ENV GOARCH=$TARGETARCH


FROM base AS build

CMD ["./main"]
WORKDIR /app

COPY . .
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    go build -o main .


# hadolint ignore=DL3007
FROM $registry/alpine:latest AS prod

RUN apk --no-cache add ca-certificates tzdata
CMD ["./main"]
WORKDIR /root
COPY --from=build /app/main .
