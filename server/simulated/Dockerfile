# SPDX-License-Identifier: AGPL-3.0-or-later
# golang:1.27.5-alpine3.24
FROM golang@sha256:73ccbb50bd7aee45389a12248d61e76f144a841429551fd6208201b535b09868 AS build
# The packages of Alpine have no fixed version here. That is accepted for a
# program that only tests use and that never leaves the machine that builds it.
RUN apk add --no-cache build-base
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN go build -tags goolm -o /out/ ./bridge ./talk
# alpine:3.24
FROM alpine@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf
RUN apk add --no-cache ca-certificates curl
COPY --from=build /out/ /usr/bin/
