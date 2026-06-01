# Hermes Vagrant Docker

A Docker image containing the full **Vagrant** toolchain — designed for CI/build environments with **smart nested virtualization detection** and a **Docker Compose fallback** for hosts without KVM (e.g., Railway, Heroku, cloud containers).

## Architecture

```
┌─────────────────────────────────────────────────────┐
│                     Host Machine                     │
│                                                      │
│  ┌────────────────────────────────────────────────┐  │
│  │          hermes-vagrant container              │  │
│  │                                                │  │
│  │  ┌──────────┐  ┌─────────┐  ┌──────────────┐  │  │
│  │  │ Vagrant  │  │ Docker  │  │  QEMU/KVM    │  │  │
│  │  │ (Ruby)   │  │ Engine  │  │  Libvirt     │  │  │
│  │  └────┬─────┘  └────┬────┘  └──────┬───────┘  │  │
│  │       │              │              │          │  │
│  │       ▼              ▼              ▼          │  │
│  │  ┌──────────────────────────────────────────┐ │  │
│  │  │          VirtualBox / QEMU VMs           │ │  │
│  │  │     (nested virtualization required)     │ │  │
│  │  └──────────────────────────────────────────┘ │  │
│  └────────────────────────────────────────────────┘  │
│                                                      │
│  If no KVM available → Docker Compose Fallback       │
│  ┌────────────────────────────────────────────────┐  │
│  │    Agent A (container)  │  Agent B (container) │  │
│  └────────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────┘
```

## Quick Start

### Build the image

```bash
docker build -t hermes-vagrant:latest .
```

### Check virtualization capability

```bash
docker run --rm hermes-vagrant doctor
```

### With KVM available (local dev)

```bash
# Clone repos and bring up Vagrant VMs
docker run --rm --privileged \
  -v /dev/kvm:/dev/kvm \
  -e AGENT_REPOS="myorg/agent-a,myorg/agent-b" \
  -p 2222:2222 -p 8080:8080 \
  hermes-vagrant up
```

### Without KVM (cloud / Railway / CI)

```bash
# Automatically detects missing KVM and falls back to Docker Compose
docker run --rm --privileged \
  hermes-vagrant fallback

# Or use docker compose directly
docker compose --profile fallback up -d
```

### Interactive shell

```bash
docker run -it --rm --privileged \
  -v /dev/kvm:/dev/kvm \
  hermes-vagrant shell
```

## Commands

| Command   | Description                                              |
|-----------|----------------------------------------------------------|
| `help`    | Show usage information                                   |
| `doctor`  | Check virtualization capabilities and tool versions      |
| `clone`   | Clone agent repos from GitHub into `/data/agents/`       |
| `up`      | Run `vagrant up` for specified agent(s)                  |
| `status`  | Show status of all Vagrant VMs                           |
| `fallback`| Run Docker Compose fallback (no KVM required)             |
| `gateway` | Configure gateway port forwarding                        |
| `shell`   | Open interactive bash shell                              |

## Environment Variables

| Variable           | Default              | Description                           |
|--------------------|----------------------|---------------------------------------|
| `AGENTS_DIR`       | `/data/agents`       | Directory for agent repositories      |
| `VAGRANT_PROJECTS` | `/data/vagrant-projects` | Vagrant project files             |
| `AGENT_REPOS`      | (empty)              | Comma-separated GitHub repos to clone |
| `GITHUB_TOKEN`     | (empty)              | GitHub PAT for private repos          |
| `COMPOSE_PROJECT_NAME` | `hermes-agents`  | Docker Compose project name        |

## Virtualization Detection

The `doctor` command checks:

1. **`/dev/kvm`** — KVM device exists and is readable/writable
2. **`vboxdrv` module** — VirtualBox kernel module loaded
3. **libvirt daemon** — Responsive and functional

If KVM is available → VMs run normally via Vagrant.
If not → automatically falls back to Docker Compose.

```bash
# Check as JSON
docker run --rm hermes-vagrant bash -c "/usr/local/bin/test-nested-virt.sh --json"
```

## Docker Compose Fallback

When running on hosts without nested virtualization (Railway, Fly.io, cloud CI):

```bash
# Start agent containers directly
docker compose --profile fallback up -d

# With monitoring stack
docker compose --profile fallback --profile monitoring up -d
```

### Ports Exposed

| Port  | Purpose                |
|-------|------------------------|
| 2222  | Vagrant SSH            |
| 8080  | HTTP proxy             |
| 8443  | HTTPS proxy            |
| 9090  | Prometheus / monitoring|
| 3000  | Grafana / web UI       |

## Project Structure

```
hermes-vagrant-docker/
├── Dockerfile                    # Main Docker image definition
├── entrypoint.sh                 # CLI entrypoint with all commands
├── docker-compose.yml            # Multi-service orchestration
├── README.md                     # This file
├── .gitignore
└── scripts/
    ├── test-nested-virt.sh      # Virtualization capability checker
    └── fallback-docker.sh       # Docker Compose fallback handler
```

## License

MIT
