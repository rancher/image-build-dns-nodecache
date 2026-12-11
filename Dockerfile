ARG BCI_IMAGE=registry.suse.com/bci/bci-busybox
ARG GO_IMAGE=rancher/hardened-build-base:v1.26.12b2

# Image that provides cross compilation tooling.
FROM --platform=$BUILDPLATFORM rancher/mirrored-tonistiigi-xx:1.6.1 AS xx

FROM --platform=$BUILDPLATFORM ${GO_IMAGE} AS base
COPY --from=xx / /

FROM base AS builder
ARG TARGETPLATFORM
ARG COMMIT
ARG VERSION
ARG K3S_ROOT_VERSION=v0.15.5
RUN export ARCH=$(xx-info arch) &&\
    case "${ARCH}" in \
        amd64)  XTABLES_SHA256="25f72d44c62dcdb371ac2a20d55a8ace73a23f4d3db4416c75dbbb87cf979a41" ;; \
        arm64)  XTABLES_SHA256="81ee07ab669ade92c13b69dd28f75676a1c2ff8a37a2fceed28bb8f1b39226c2" ;; \
        arm)    XTABLES_SHA256="a1f3a94da3f16fbd98f2fe1e3693a1d57ab84acdd0376adcd4ea11248432bbde" ;; \
        *)      echo "No pinned SHA256 for k3s-root-xtables on arch: ${ARCH}" >&2; exit 1 ;; \
    esac &&\
    mkdir -p /opt/xtables/ &&\
    wget -q "https://github.com/rancher/k3s-root/releases/download/${K3S_ROOT_VERSION}/k3s-root-xtables-${ARCH}.tar" -O /opt/xtables/k3s-root-xtables.tar &&\
    echo "${XTABLES_SHA256}  /opt/xtables/k3s-root-xtables.tar" | sha256sum -c -
RUN tar xvf /opt/xtables/k3s-root-xtables.tar -C /opt/xtables

ARG PKG=github.com/kubernetes-sigs/node-local-dns
RUN git clone --depth=1 https://${PKG}.git $GOPATH/src/${PKG}
WORKDIR $GOPATH/src/${PKG}
RUN git fetch --depth=1 origin ${COMMIT} && \
    git checkout ${COMMIT}
COPY go-mod-overrides ./go-mod-overrides
RUN go-mod-replacer -local ./go-mod-overrides
RUN xx-go --wrap &&\
    GO_LDFLAGS="-X ${PKG}/pkg/version.VERSION=${VERSION}" \
    GOFIPS140=v1.26.0 go-build-static.sh -gcflags=-trimpath=${GOPATH}/src -o . ./...
RUN go-assert-static.sh node-cache
RUN go-assert-fips.sh node-cache
RUN install  node-cache /usr/local/bin

#strip needs to run on TARGETPLATFORM, not BUILDPLATFORM
FROM ${GO_IMAGE} AS strip_binary
COPY --from=builder /usr/local/bin/node-cache /node-cache
RUN strip /node-cache

FROM ${BCI_IMAGE}
ARG COMMIT
ARG VERSION
LABEL org.opencontainers.image.revision=${COMMIT} \
    org.opencontainers.image.version=${VERSION}
COPY --from=strip_binary /node-cache /node-cache
COPY --from=builder /opt/xtables/bin/ /usr/sbin/
ENTRYPOINT ["/node-cache"]
