# syntax=docker/dockerfile:1.7

ARG GO_VERSION=1.23.6
FROM golang:${GO_VERSION} AS build

ARG GO_VERSION
ARG GIT_REPO=https://github.com/gittower/git-flow-next.git
ARG GIT_REF=main
ARG REQUESTED_REF=main
ARG TARGET_GOOS=windows
ARG TARGET_GOARCH=amd64

ENV GOTOOLCHAIN=local

RUN test "$(go env GOVERSION)" = "go${GO_VERSION}"

RUN apt-get update \
    && apt-get install -y --no-install-recommends git ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /work

# Fetch exactly the requested upstream ref. FETCH_HEAD lets this work with a
# branch, tag, or reachable commit SHA without carrying the whole history.
RUN git init source \
    && cd source \
    && git remote add origin "${GIT_REPO}" \
    && git fetch --depth=1 origin "${GIT_REF}" \
    && git checkout --detach FETCH_HEAD

COPY git-flow-add-preview.patch /work/git-flow-add-preview.patch

WORKDIR /work/source

# Fail closed when upstream changes invalidate our patch.
RUN git apply --check /work/git-flow-add-preview.patch \
    && git apply /work/git-flow-add-preview.patch

# Download dependencies and validate the patched source before producing a
# Windows artifact. Tests execute natively in the Linux build container.
RUN go version \
    && go mod download \
    && go test ./... \
    && go vet ./...

# Cross-compile the validated source for Windows. git-flow-next is pure Go for
# this path, so CGO is deliberately disabled.
RUN mkdir -p /out \
    && CGO_ENABLED=0 GOOS="${TARGET_GOOS}" GOARCH="${TARGET_GOARCH}" \
       go build -trimpath -o /out/git-flow.exe .

# Keep provenance beside the executable. This makes future updates auditable.
RUN { \
      echo "repository=${GIT_REPO}"; \
      echo "requested_ref=${REQUESTED_REF}"; \
      echo "resolved_ref=${GIT_REF}"; \
      echo "upstream_commit=$(git rev-parse HEAD)"; \
      echo "upstream_commit_date=$(git show -s --format=%cI HEAD)"; \
      echo "go_version=$(go env GOVERSION)"; \
      echo "target=${TARGET_GOOS}/${TARGET_GOARCH}"; \
      echo "patch_sha256=$(sha256sum /work/git-flow-add-preview.patch | awk '{print $1}')"; \
    } > /out/build-info.txt \
    && sha256sum /out/git-flow.exe | awk '{print $1 "  git-flow.exe"}' > /out/git-flow.exe.sha256

# BuildKit's local exporter copies this stage directly to the Windows host.
# No runtime image and no persistent container are required.
FROM scratch AS artifact
COPY --from=build /out/ /
