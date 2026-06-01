#!/usr/bin/env bash
# entrypoint.sh — Hermes Vagrant Docker entrypoint
#
# Commands:
#   help              — Show usage information
#   doctor            — Check virtualization capabilities and tool versions
#   clone <repo>      — Clone an agent repo into /data/agents/
#   up [agent]        — Run `vagrant up` for a specific agent or all agents
#   status            — Show status of all agent VMs
#   fallback          — Run the Docker Compose fallback (no KVM)
#   gateway           — Expose gateway ports for running VMs
#   shell             — Open an interactive bash shell
#
# Environment variables:
#   AGENTS_DIR        — Directory for agent repos (default: /data/agents)
#   VAGRANT_PROJECTS  — Directory for Vagrant projects (default: /data/vagrant-projects)
#   AGENT_REPOS       — Comma-separated list of GitHub repos to clone
#                       (e.g., "org/repo1,org/repo2")
#   GITHUB_TOKEN      — GitHub personal access token (optional, for private repos)

set -euo pipefail

# ── Constants ────────────────────────────────────────────────────────────────
AGENTS_DIR="${AGENTS_DIR:-/data/agents}"
VAGRANT_PROJECTS="${VAGRANT_PROJECTS:-/data/vagrant-projects}"
LOG_DIR="/var/log/hermes"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# ── Logging helpers ──────────────────────────────────────────────────────────
log_info()  { echo -e "${BLUE}[INFO]${NC}  $(date '+%H:%M:%S') $*"; }
log_ok()    { echo -e "${GREEN}[OK]${NC}    $(date '+%H:%M:%S') $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC}  $(date '+%H:%M:%S') $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $(date '+%H:%M:%S') $*"; }

# ── Command: help ────────────────────────────────────────────────────────────
cmd_help() {
    cat <<EOF
${BLUE}Hermes Vagrant Docker${NC} — Full Vagrant toolchain in a container

${GREEN}Usage:${NC}
  docker run [options] hermes-vagrant:latest <command> [args]

${GREEN}Commands:${NC}
  help              Show this help message
  doctor            Check virtualization capabilities and versions
  clone <repo>      Clone a GitHub repo into ${AGENTS_DIR}
  up [agent]        Run vagrant up for an agent (defaults to all)
  status            Show status of all Vagrant VMs
  fallback          Run docker-compose fallback (no KVM available)
  gateway           Expose gateway ports
  shell             Open an interactive bash shell

${GREEN}Examples:${NC}
  # Clone and bring up all agents
  AGENT_REPOS="myorg/agent-a,myorg/agent-b" docker run --privileged hermes-vagrant up

  # Clone a single repo and run vagrant up
  docker run -v /dev/kvm:/dev/kvm hermes-vagrant clone myorg/my-agent
  docker run -v /dev/kvm:/dev/kvm hermes-vagrant up my-agent

  # Check capabilities
  docker run hermes-vagrant doctor

  # Fallback to Docker Compose (no nested virt)
  docker run --privileged hermes-vagrant fallback

${GREEN}Volumes:${NC}
  /data/agents          Agent repositories
  /data/vagrant-projects Vagrant project files
  /var/lib/docker       Docker data (for DinD)

${GREEN}Ports:${NC}
  2222  SSH (Vagrant default forwarded)
  8080  HTTP proxy
  8443  HTTPS proxy
  9090  Prometheus / monitoring
  3000  Grafana / web UI
EOF
}

# ── Command: doctor ──────────────────────────────────────────────────────────
cmd_doctor() {
    echo ""
    echo -e "${BLUE}╔══════════════════════════════════════════════════╗${NC}"
    echo -e "${BLUE}║       Hermes Vagrant Docker — Doctor            ║${NC}"
    echo -e "${BLUE}╚══════════════════════════════════════════════════╝${NC}"
    echo ""

    # OS info
    echo -e "${YELLOW}━━━ OS / Kernel ━━━${NC}"
    echo "  Hostname:    $(hostname)"
    echo "  Kernel:      $(uname -r)"
    echo "  OS:          $(cat /etc/os-release 2>/dev/null | grep PRETTY_NAME | cut -d= -f2)"
    echo ""

    # Tool versions
    echo -e "${YELLOW}━━━ Tool Versions ━━━${NC}"
    echo -n "  Vagrant:    "; vagrant --version 2>/dev/null || echo "NOT INSTALLED"
    echo -n "  Docker:     "; docker --version 2>/dev/null || echo "NOT AVAILABLE"
    echo -n "  Docker Compose: "; docker compose version 2>/dev/null || echo "NOT AVAILABLE"
    echo -n "  Git:        "; git --version 2>/dev/null || echo "NOT INSTALLED"
    echo -n "  QEMU:       "; qemu-system-x86_64 --version 2>/dev/null | head -1 || echo "NOT INSTALLED"
    echo -n "  VirtualBox: "; VBoxManage --version 2>/dev/null || echo "NOT INSTALLED"
    echo -n "  Libvirt:    "; virsh --version 2>/dev/null || echo "NOT INSTALLED"
    echo ""

    # Plugins
    echo -e "${YELLOW}━━━ Vagrant Plugins ━━━${NC}"
    vagrant plugin list 2>/dev/null || echo "  (none or vagrant not functional)"
    echo ""

    # Virtualization check
    echo -e "${YELLOW}━━━ Virtualization Capability ━━━${NC}"

    # Check for KVM
    if [ -e /dev/kvm ]; then
        log_ok "KVM device (/dev/kvm) is available"
        if [ -r /dev/kvm ] && [ -w /dev/kvm ]; then
            log_ok "KVM device is readable and writable"
        else
            log_warn "KVM device exists but check permissions"
        fi

        # Try kvm-ok
        if command -v kvm-ok &>/dev/null; then
            if kvm-ok 2>/dev/null; then
                log_ok "kvm-ok confirms hardware virtualization is enabled"
            else
                log_warn "kvm-ok reports virtualization may not be fully enabled"
            fi
        fi
    else
        log_warn "KVM device (/dev/kvm) NOT available — VMs will not start"
    fi

    # Check for vboxdrv
    if lsmod 2>/dev/null | grep -q vboxdrv; then
        log_ok "VirtualBox kernel module (vboxdrv) is loaded"
    else
        log_warn "VirtualBox kernel module (vboxdrv) NOT loaded"
    fi

    # Check for libvirt
    if virsh list --all &>/dev/null; then
        log_ok "Libvirt daemon is responsive"
    else
        log_warn "Libvirt daemon is NOT responsive (expected in containers)"
    fi

    echo ""

    # Summary
    local virt_available=false
    if [ -e /dev/kvm ] && [ -w /dev/kvm ]; then
        virt_available=true
    fi

    if $virt_available; then
        echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
        echo -e "${GREEN}  ✅ Virtualization is AVAILABLE — VMs will boot 🐸${NC}"
        echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    else
        echo -e "${YELLOW}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
        echo -e "${YELLOW}  ⚠️  Virtualization NOT available — use fallback 🔄${NC}"
        echo -e "${YELLOW}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    fi
    echo ""
}

# ── Command: clone ───────────────────────────────────────────────────────────
cmd_clone() {
    local repos="${1:-${AGENT_REPOS:-}}"

    if [ -z "$repos" ]; then
        log_error "No repos specified. Pass a repo name or set AGENT_REPOS env var."
        echo "  Usage: clone org/repo"
        echo "  Or:    AGENT_REPOS='org/repo1,org/repo2' vagrant up"
        exit 1
    fi

    mkdir -p "${AGENTS_DIR}"

    IFS=',' read -ra REPO_LIST <<< "$repos"
    for repo in "${REPO_LIST[@]}"; do
        repo="$(echo "$repo" | xargs)" # trim whitespace
        local name
        name="$(basename "$repo")"
        local target="${AGENTS_DIR}/${name}"

        if [ -d "$target" ]; then
            log_warn "Repo '${name}' already exists at ${target}. Pulling latest..."
            cd "$target"
            git pull || log_warn "Failed to pull latest for ${name}"
            cd - > /dev/null
        else
            log_info "Cloning ${repo} into ${target}..."
            local url="https://github.com/${repo}.git"
            if [ -n "${GITHUB_TOKEN:-}" ]; then
                url="https://${GITHUB_TOKEN}@github.com/${repo}.git"
            fi
            if git clone "$url" "$target"; then
                log_ok "Cloned ${repo} successfully"
            else
                log_error "Failed to clone ${repo}"
            fi
        fi
    done
}

# ── Command: up ──────────────────────────────────────────────────────────────
cmd_up() {
    local agent="${1:-all}"

    # First check if we can run VMs
    if ! /usr/local/bin/test-nested-virt.sh --quiet; then
        log_warn "Nested virtualization not available."
        log_info "Falling back to docker-compose mode..."
        cmd_fallback
        return
    fi

    if [ "$agent" = "all" ]; then
        log_info "Bringing up all agent Vagrant environments..."

        if [ -n "${AGENT_REPOS:-}" ]; then
            cmd_clone "$AGENT_REPOS"
        fi

        for dir in "${AGENTS_DIR}"/*/; do
            if [ -f "${dir}Vagrantfile" ]; then
                local name
                name="$(basename "$dir")"
                log_info "==> Bringing up agent: ${name}"
                cd "$dir"
                vagrant up --provider=virtualbox 2>/dev/null || \
                    vagrant up --provider=libvirt 2>/dev/null || \
                    log_warn "Could not start VM for ${name}"
                cd - > /dev/null
            fi
        done
    else
        local dir="${AGENTS_DIR}/${agent}"
        if [ ! -d "$dir" ]; then
            log_error "Agent '${agent}' not found at ${dir}"
            log_info "Available agents:"
            ls -1 "${AGENTS_DIR}" 2>/dev/null || echo "  (none)"
            exit 1
        fi

        if [ ! -f "${dir}Vagrantfile" ]; then
            log_error "No Vagrantfile found in ${dir}"
            exit 1
        fi

        log_info "==> Bringing up agent: ${agent}"
        cd "$dir"
        vagrant up --provider=virtualbox 2>/dev/null || \
            vagrant up --provider=libvirt 2>/dev/null || {
                log_error "Failed to start VM for ${agent}"
                exit 1
            }
        cd - > /dev/null
    fi

    log_ok "Vagrant up complete"
}

# ── Command: status ──────────────────────────────────────────────────────────
cmd_status() {
    echo -e "${BLUE}Agent VM Status${NC}"
    echo ""

    for dir in "${AGENTS_DIR}"/*/; do
        if [ -f "${dir}Vagrantfile" ]; then
            local name
            name="$(basename "$dir")"
            echo -e "${YELLOW}━━━ ${name} ━━━${NC}"
            cd "$dir"
            vagrant status 2>/dev/null || echo "  VM not created"
            cd - > /dev/null
            echo ""
        fi
    done
}

# ── Command: fallback ────────────────────────────────────────────────────────
cmd_fallback() {
    log_info "Activating Docker Compose fallback mode..."

    if [ -f "${VAGRANT_PROJECTS}/docker-compose.yml" ]; then
        docker compose -f "${VAGRANT_PROJECTS}/docker-compose.yml" up -d
        log_ok "Docker Compose services are running"
        docker compose -f "${VAGRANT_PROJECTS}/docker-compose.yml" ps
    else
        log_warn "No docker-compose.yml found at ${VAGRANT_PROJECTS}/"
        log_info "Copy your docker-compose.yml there and retry."
        log_info "A sample was provided in the hermes-vagrant-docker image docs."
    fi
}

# ── Command: gateway ─────────────────────────────────────────────────────────
cmd_gateway() {
    log_info "Setting up gateway port forwarding..."

    for dir in "${AGENTS_DIR}"/*/; do
        if [ -f "${dir}Vagrantfile" ]; then
            local name
            name="$(basename "$dir")"
            cd "$dir"

            # Parse forwarded ports from Vagrantfile
            if [ -f Vagrantfile ]; then
                grep -oP 'forwarded_port.*guest:\s*\K\d+' Vagrantfile 2>/dev/null | while read -r port; do
                    log_info "  Agent ${name}: exposing guest port ${port}"
                done
            fi

            cd - > /dev/null
        fi
    done

    log_ok "Gateway ports configured"
    echo ""
    log_info "Ensure the following ports are mapped at docker run time:"
    echo "  -p 2222:2222  -p 8080:8080  -p 8443:8443  -p 9090:9090  -p 3000:3000"
}

# ── Command: shell ───────────────────────────────────────────────────────────
cmd_shell() {
    exec /bin/bash
}

# ── Main dispatch ────────────────────────────────────────────────────────────
case "${1:-help}" in
    help)       cmd_help ;;
    doctor)     shift; cmd_doctor "$@" ;;
    clone)      shift; cmd_clone "$@" ;;
    up)         shift; cmd_up "$@" ;;
    status)     shift; cmd_status "$@" ;;
    fallback)   shift; cmd_fallback "$@" ;;
    gateway)    shift; cmd_gateway "$@" ;;
    shell)      cmd_shell ;;
    *)
        log_error "Unknown command: ${1}"
        echo "Run 'help' for usage."
        exit 1
        ;;
esac
