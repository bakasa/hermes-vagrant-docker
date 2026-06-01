# hermes-vagrant-docker: Full Vagrant toolchain in a Docker image
# Designed for CI/build environments with nested virt detection and Docker fallback.
#
# Build:  docker build -t hermes-vagrant:latest .
# Run:    docker run --privileged -v /dev/kvm:/dev/kvm hermes-vagrant:latest
#
# Note: Running VirtualBox/QEMU VMs inside Docker requires:
#   - --privileged flag or specific device caps
#   - /dev/kvm mounted for KVM acceleration
#   - Nested virtualization enabled on the host

FROM debian:bookworm-slim

LABEL maintainer="Hermes Agent <hermes@nousresearch.com>"
LABEL description="Docker image with full Vagrant toolchain for CI/build environments"
LABEL version="1.0.0"

# Build args
ARG VAGRANT_VERSION=2.4.7
ARG DOCKER_GID=999

# Environment variables
ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    VAGRANT_DEFAULT_PROVIDER=virtualbox \
    VAGRANT_HOME=/home/vagrant/.vagrant.d \
    AGENTS_DIR=/data/agents \
    VAGRANT_DISABLE_VAGRANTBOX_SHORT_TOKEN=1

# ---- Stage 1: Base system + core packages ----
RUN apt-get update && apt-get install -y --no-install-recommends \
    # Core utilities
    curl \
    wget \
    gnupg \
    apt-transport-https \
    ca-certificates \
    software-properties-common \
    lsb-release \
    # Version control
    git \
    openssh-client \
    openssh-server \
    # Compression / archiving
    unzip \
    zip \
    xz-utils \
    # Networking
    net-tools \
    iproute2 \
    iputils-ping \
    dnsutils \
    # Build essentials (needed for compiling vagrant gems / kernel modules)
    build-essential \
    linux-headers-generic \
    dkms \
    # Libvirt/QEMU support (used as fallback when VirtualBox is unavailable)
    qemu-kvm \
    libvirt-daemon-system \
    libvirt-clients \
    bridge-utils \
    virtinst \
    virt-manager \
    qemu-utils \
    ebtables \
    # CPU detection
    cpu-checker \
    && rm -rf /var/lib/apt/lists/*

# ---- Stage 2: Install HashiCorp Vagrant ----
# Prefer official .deb package; fall back to gem install if package unavailable
RUN set -eux; \
    ARCH=$(dpkg --print-architecture); \
    VAGRANT_PKG="vagrant_${VAGRANT_VERSION}-1_${ARCH}.deb"; \
    VAGRANT_URL="https://releases.hashicorp.com/vagrant/${VAGRANT_VERSION}/${VAGRANT_PKG}"; \
    \
    if curl -fsSL -o /tmp/vagrant.deb "${VAGRANT_URL}"; then \
        dpkg -i /tmp/vagrant.deb || apt-get install -f -y; \
    else \
        echo "[WARN] Vagrant .deb not found at ${VAGRANT_URL}, falling back to gem install"; \
        apt-get update && apt-get install -y --no-install-recommends ruby ruby-dev; \
        gem install vagrant --no-document; \
    fi; \
    rm -f /tmp/vagrant.deb; \
    \
    # Verify installation
    vagrant --version; \
    apt-get clean && rm -rf /var/lib/apt/lists/*

# ---- Stage 3: Install Vagrant plugins ----
# vbguest manages VirtualBox Guest Additions inside VMs
# The vagrant-libvirt plugin provides the libvirt provider (fallback)
RUN vagrant plugin install vagrant-vbguest || true && \
    vagrant plugin install vagrant-libvirt || true && \
    vagrant plugin list

# ---- Stage 4: Install Docker (DinD / Docker client for build contexts) ----
RUN set -eux; \
    # Add Docker's official GPG key
    install -m 0755 -d /etc/apt/keyrings; \
    curl -fsSL https://download.docker.com/linux/debian/gpg \
        | gpg --dearmor -o /etc/apt/keyrings/docker.gpg; \
    chmod a+r /etc/apt/keyrings/docker.gpg; \
    \
    # Add Docker repository
    echo \
        "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
        https://download.docker.com/linux/debian \
        $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
        | tee /etc/apt/sources.list.d/docker.list > /dev/null; \
    \
    apt-get update && apt-get install -y --no-install-recommends \
        docker-ce \
        docker-ce-cli \
        containerd.io \
        docker-buildx-plugin \
        docker-compose-plugin \
    ; \
    rm -rf /var/lib/apt/lists/*; \
    \
    # Verify
    docker --version; \
    docker compose version

# ---- Stage 5: Create non-root 'vagrant' user ----
RUN groupadd -g 1000 vagrant && \
    useradd -m -u 1000 -g vagrant -s /bin/bash vagrant && \
    echo "vagrant ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/vagrant && \
    chmod 0440 /etc/sudoers.d/vagrant

# ---- Stage 6: Create directory structure ----
RUN mkdir -p \
    ${AGENTS_DIR} \
    /data/vagrant-projects \
    /var/run/libvirt \
    /var/log/hermes \
    && chown -R vagrant:vagrant \
    ${AGENTS_DIR} \
    /data/vagrant-projects \
    /home/vagrant

# ---- Stage 7: Copy scripts and entrypoint ----
COPY scripts/ /usr/local/bin/
COPY entrypoint.sh /usr/local/bin/entrypoint.sh

RUN chmod +x /usr/local/bin/entrypoint.sh \
    /usr/local/bin/*.sh

# ---- Stage 8: Kernel module & device setup hints ----
# Load kernel modules if available (best-effort, won't fail build)
RUN set -eux; \
    modprobe kvm 2>/dev/null || echo "[INFO] KVM module not loaded (expected in CI/containers)"; \
    modprobe kvm_intel 2>/dev/null || true; \
    modprobe kvm_amd 2>/dev/null || true; \
    modprobe vboxdrv 2>/dev/null || echo "[INFO] vboxdrv not available (expected in CI/containers)";

# ---- Final: metadata and defaults ----
# Expose common gateway ports (configurable at runtime)
# 2222 - SSH (vagrant default forwarded port)
# 8080 - HTTP proxy
# 8443 - HTTPS proxy
# 9090 - Prometheus / monitoring
# 3000 - Grafana / web UI
EXPOSE 2222 8080 8443 9090 3000

VOLUME ["/data/agents", "/data/vagrant-projects", "/var/lib/docker", "/var/run/libvirt"]

# Health check: ensure vagrant and docker binaries are functional
HEALTHCHECK --interval=30s --timeout=10s --retries=3 \
    CMD vagrant --version && docker --version || exit 1

WORKDIR /data/vagrant-projects

USER vagrant

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["help"]
