ARG POLICY=manylinux_2_39
ARG BASE_IMAGE_VERSION=${POLICY}
ARG BASE_IMAGE_VERSION=${BASE_IMAGE_VERSION/manylinux_2_35/22.04}
ARG BASE_IMAGE_VERSION=${BASE_IMAGE_VERSION/manylinux_2_39/24.04}

FROM ubuntu:${BASE_IMAGE_VERSION}

ARG DEBIAN_FRONTEND=noninteractive
ARG POLICY
ARG TARGETARCH

RUN rm -f /etc/apt/apt.conf.d/docker-clean; echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' > /etc/apt/apt.conf.d/keep-cache

# Base tools
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked --mount=type=cache,target=/var/lib/apt,sharing=locked <<EOR
#!/bin/bash
set -euxo pipefail

apt-get update
apt-get install --no-install-recommends -y \
    autoconf \
    automake \
    build-essential \
    ca-certificates \
    curl \
    gpg-agent \
    hardlink \
    libtool \
    software-properties-common \
    unzip \
    $(if [ "${TARGETARCH}" = "amd64" ]; then echo "yasm"; fi)
EOR

# git
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked --mount=type=cache,target=/var/lib/apt,sharing=locked <<EOR
#!/bin/bash
set -euxo pipefail

if [ "${TARGETARCH}" != "riscv64" ]; then
  add-apt-repository ppa:git-core/ppa
fi
apt-get update
apt-get install --no-install-recommends -y git
EOR

# Pythons
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked --mount=type=cache,target=/var/lib/apt,sharing=locked <<EOR
#!/bin/bash
set -euxo pipefail

add-apt-repository ppa:mayeut-github/python-$(. /etc/os-release; echo ${UBUNTU_CODENAME})
apt-get update
apt-get install --no-install-recommends -y \
    python3.9-dev python3.9-tk python3.9-venv python3.9-gdbm \
    python3.10-dev python3.10-tk python3.10-venv python3.10-gdbm \
    python3.11-dev python3.11-tk python3.11-venv python3.11-gdbm \
    python3.12-dev python3.12-tk python3.12-venv python3.12-gdbm \
    python3.13-dev python3.13-tk python3.13-venv python3.13-gdbm \
    python3.14-dev python3.14-tk python3.14-venv python3.14-gdbm python3.14-nogil python3.14-tk-nogil python3.14-gdbm-nogil \
    python3.15-dev python3.15-tk python3.15-venv python3.15-gdbm python3.15-nogil python3.15-tk-nogil python3.15-gdbm-nogil
EOR

ARG PLATFORM=${TARGETARCH}
ARG PLATFORM=${PLATFORM/amd64/x86_64}
ARG PLATFORM=${PLATFORM/arm64/aarch64}
ARG PLATFORM=${PLATFORM/arm/armv7l}

ENV AUDITWHEEL_POLICY=${POLICY} AUDITWHEEL_ARCH=${PLATFORM} AUDITWHEEL_PLAT=${POLICY}_${PLATFORM}
ENV PATH=/opt/clang/bin:${PATH}

COPY manylinux/docker/manylinux-entrypoint /usr/local/bin/manylinux-entrypoint
ENTRYPOINT ["manylinux-entrypoint"]

COPY manylinux/docker/vendor /opt/_internal/vendor/
RUN test -f /opt/_internal/vendor/certifi/cacert.pem && ln -s vendor/certifi/cacert.pem /opt/_internal/certs.pem

COPY manylinux/docker/build_scripts /opt/_internal/build_scripts/

RUN --mount=type=cache,target=/var/cache/apt,sharing=locked --mount=type=cache,target=/var/lib/apt,sharing=locked <<EOR
#!/bin/bash
set -euxo pipefail

apt-get update
update-ca-certificates --fresh

VERSIONS="3.9 3.10 3.11 3.12 3.13 3.14 3.14t 3.15 3.15t"

for VERSION in ${VERSIONS}; do
  VERSION_STR=$(python${VERSION} -V)
  VERSION_STR=${VERSION_STR##* }
  if [ "${VERSION: -1}" == "t" ]; then
    VERSION_STR=${VERSION_STR}-nogil
  fi
  python${VERSION} -m venv --without-pip /opt/_internal/cpython-${VERSION_STR}
  # this is a bit hacky to workaround pip patch in finalize inside a venv
  mkdir -p /opt/_internal/cpython-${VERSION_STR}/lib/python${VERSION}/ensurepip/_bundled
  touch /opt/_internal/cpython-${VERSION_STR}/lib/python${VERSION}/ensurepip/__init__.py
done

# overwrite update-system-packages
cat <<'EOF' > /opt/_internal/build_scripts/update-system-packages.sh
#!/bin/bash
set -euxo pipefail
# apt-get update
# apt-get upgrade -y
exit 0
EOF

# used by finalize.sh
export SSL_CERT_FILE=/opt/_internal/certs.pem

manylinux-entrypoint /opt/_internal/build_scripts/finalize.sh pp311-pypy311_pp73 pp311-pypy311_pp80 pp312-pypy312_pp80 pp312-pypy312_pp81

# second part of the hack around pip being patched
for PREFIX in /opt/_internal/cpython-*; do
  rm -rf ${PREFIX}/lib/python*/ensurepip
  PY_VER=$(basename ${PREFIX})
  PY_VER=${PY_VER:8}
  PY_VER=${PY_VER%.*}
  ${PREFIX}/bin/python -m pip install --no-index --find-links=/opt/_internal/pip-wheels/${PY_VER} --force-reinstall pip
done
EOR

COPY manylinux/docker/tests /opt/_internal/tests/
